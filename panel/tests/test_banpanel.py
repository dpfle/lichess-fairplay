"""End-to-end tests against a local fake of POST /api/users.

The fake mimics what lila's source does (Api.usersByIds + user.JsonView):
closed accounts -> {id, username, disabled: true}; marked open accounts carry
tosViolation: true; unknown ids are omitted; at most 300 ids are read.
"""

from __future__ import annotations

import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from types import SimpleNamespace
from urllib.parse import parse_qs, urlparse

import duckdb
import pytest

from banpanel.api import UsersClient
from banpanel.cli import cmd_diff, cmd_pull, cmd_seed, cmd_status, cmd_summary
from banpanel.config import load_config
from banpanel.store import classify, normalise_id


class FakeLichess:
    def __init__(self):
        self.state: dict[str, str] = {}  # id -> open / tos / closed (absent = does not exist)
        self.fail_next: list[int] = []  # status codes to return before succeeding
        self.requests: list[dict] = []

    def user_json(self, uid: str) -> dict | None:
        st = self.state.get(uid)
        if st is None:
            return None
        name = uid.capitalize()
        if st == "closed":
            return {"id": uid, "username": name, "disabled": True}
        u = {"id": uid, "username": name, "createdAt": 1761955200000, "seenAt": 1763500000000,
             "playTime": {"total": 3600, "tv": 0},
             "perfs": {"rapid": {"games": 25, "rating": 1320, "rd": 80, "prog": -10},
                       "blitz": {"games": 3, "rating": 1450, "rd": 260, "prog": 0, "prov": True}}}
        if st == "tos":
            u["tosViolation"] = True
        return u


@pytest.fixture
def fake():
    fl = FakeLichess()

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do_POST(self):
            body = self.rfile.read(int(self.headers["Content-Length"])).decode()
            q = parse_qs(urlparse(self.path).query)
            fl.requests.append({"path": urlparse(self.path).path, "query": q, "body": body,
                                "ua": self.headers.get("User-Agent"),
                                "auth": self.headers.get("Authorization")})
            if fl.fail_next:
                code = fl.fail_next.pop(0)
                self.send_response(code)
                self.end_headers()
                self.wfile.write(b'{"error":"Too many requests"}')
                return
            ids = [s.strip().lower() for s in body.replace("\n", "").split(",")][:300]
            out = [u for u in (fl.user_json(i) for i in ids) if u is not None]
            data = json.dumps(out).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(data)

    srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    fl.url = f"http://127.0.0.1:{srv.server_address[1]}"
    yield fl
    srv.shutdown()


@pytest.fixture
def cfg(tmp_path, fake, monkeypatch):
    monkeypatch.delenv("LICHESS_TOKEN", raising=False)
    toml = tmp_path / "config.toml"
    toml.write_text(f"""
[paths]
seed_dir = "data/panel/seed"
snapshot_dir = "data/panel/snapshots"
derived_dir = "data/panel/derived"
cache_dir = "cache/panel"
manifest = "data/panel/manifest.jsonl"
lock_file = "cache/panel/.lock"
[api]
base_url = "{fake.url}"
user_agent = "banpanel-test"
token_env = "LICHESS_TOKEN"
batch_size = 3
profile = false
timeout_s = 5
[rate]
users_per_10min_auth = 9000
users_per_10min_anon = 3600
users_per_day_auth = 140000
users_per_day_anon = 55000
min_interval_s = 0
backoff_initial_s = 1
backoff_max_s = 2
max_retries = 3
[privacy]
blind = true
""")
    return load_config(toml, root=tmp_path)


def client(cfg):
    sleeps = []
    c = UsersClient(cfg, sleep=sleeps.append, log=lambda m: None)
    c.sleeps = sleeps
    return c


def seed(cfg, tmp_path, names, label="t1"):
    f = tmp_path / f"{label}.txt"
    f.write_text("username\n" + "\n".join(names) + "\n")
    cmd_seed(cfg, SimpleNamespace(file=str(f), label=label, note="test"))


def pull(cfg, c, resume=None):
    return cmd_pull(cfg, SimpleNamespace(resume=resume, limit=None), client=c)


def test_normalise_and_classify():
    assert normalise_id(" DrNykterstein ") == "drnykterstein"
    assert normalise_id("bad name") is None
    assert normalise_id("-x") is None
    assert classify(None) == "missing"
    assert classify({"id": "a", "disabled": True}) == "closed"
    assert classify({"id": "a", "tosViolation": True}) == "tos"
    assert classify({"id": "a"}) == "open"


def test_full_cycle(cfg, fake, tmp_path):
    users = ["alice", "bob", "carol", "dave", "erin", "frank", "ghost"]
    seed(cfg, tmp_path, ["Alice", "bob", "BOB", "carol", "dave", "erin", "frank", "ghost", "not valid!"])
    fake.state = {"alice": "open", "bob": "open", "carol": "open", "dave": "tos",
                  "erin": "open", "frank": "closed"}  # ghost does not exist
    c = client(cfg)

    # week 0, with a 429 on the first request to exercise the back-off
    fake.fail_next = [429]
    assert pull(cfg, c) == 0
    assert c.sleeps and c.sleeps[0] >= 1  # backed off before retrying
    assert all(r["ua"] == "banpanel-test" for r in fake.requests)
    assert all(r["query"]["profile"] == ["false"] for r in fake.requests)
    assert all(len(r["body"].split(",")) <= 3 for r in fake.requests)

    # week 1: bob flagged, carol closes, erin flagged
    fake.state.update(bob="tos", carol="closed", erin="tos")
    assert pull(cfg, c) == 0
    # week 2: erin closes after her flag; bob's flag is removed on appeal
    fake.state.update(erin="closed", bob="open")
    assert pull(cfg, c) == 0

    cmd_diff(cfg, SimpleNamespace())
    assert cmd_status(cfg, SimpleNamespace()) == 0  # regression: `at` is reserved in DuckDB 2.x
    con = duckdb.connect()
    ev = {r[0]: r for r in con.execute(
        "SELECT user_id, tos_censoring, tos_L IS NULL, tos_R IS NULL, closed_censoring, exit_type, "
        "exit_censoring, tos_cleared, closed_prev_status, status_first, n_pulls "
        f"FROM read_parquet('{cfg.derived_dir}/events.parquet')").fetchall()}
    assert set(ev) == set(users)
    assert ev["alice"][1:4] == ("right", False, True)          # never flagged: (last open, inf)
    assert ev["bob"][1] == "interval" and ev["bob"][7] is True  # flagged then cleared
    assert ev["dave"][1] == "left" and ev["dave"][2] is False   # flagged at first pull: L = createdAt
    assert ev["carol"][1] == "right" and ev["carol"][4] == "interval" and ev["carol"][5] == "closed"
    assert ev["erin"][1] == "interval" and ev["erin"][5] == "tos" and ev["erin"][8] == "tos"
    assert ev["frank"][4] == "left" and ev["frank"][2] is True  # closed before panel; no createdAt
    assert ev["ghost"][9] == "missing"
    assert ev["alice"][10] == 3

    # interval bounds are actual pull times of consecutive runs
    runs = sorted(con.execute(
        f"SELECT DISTINCT epoch_ms(pulled_at) FROM read_parquet('{cfg.snapshot_dir}/*.parquet') "
        "WHERE user_id = 'bob'").fetchall())
    L, R = con.execute(f"SELECT epoch_ms(tos_L), epoch_ms(tos_R) FROM read_parquet('{cfg.derived_dir}/events.parquet') "
                       "WHERE user_id = 'bob'").fetchone()
    assert (L, R) == (runs[0][0], runs[1][0])

    tr = con.execute(f"SELECT user_id, from_status, to_status FROM "
                     f"read_parquet('{cfg.derived_dir}/transitions.parquet') ORDER BY user_id, t_right").fetchall()
    assert ("bob", "open", "tos") in tr and ("bob", "tos", "open") in tr
    assert ("erin", "tos", "closed") in tr

    man = [json.loads(line) for line in cfg.manifest.read_text().splitlines()]
    assert [m["kind"] for m in man] == ["seed", "run", "run", "run"]
    assert man[0]["n_added"] == 7 and man[0]["n_invalid"] == 1 and man[0]["n_duplicates_in_file"] == 1
    assert all("n_returned" not in m for m in man[1:])  # blind: no outcome-adjacent counts
    assert man[1]["packages"]["duckdb"]


def test_resume_after_exhausted_retries(cfg, fake, tmp_path):
    seed(cfg, tmp_path, ["a1", "a2", "a3", "a4", "a5", "a6", "a7"])
    fake.state = {f"a{i}": "open" for i in range(1, 8)}
    c = client(cfg)
    # batch 1 succeeds, batch 2 fails 3 times (max_retries) -> incomplete run
    fake.fail_next = []
    orig = c.fetch
    calls = {"n": 0}

    def flaky(ids):
        calls["n"] += 1
        if calls["n"] == 2:
            fake.fail_next = [503, 503, 503]
        return orig(ids)

    c.fetch = flaky
    assert pull(cfg, c) == 2
    run_id = [p.name for p in cfg.cache_dir.iterdir() if p.is_dir()][0]
    assert len(list((cfg.cache_dir / run_id).glob("batch_*.json.gz"))) == 1
    c.fetch = orig
    n_before = len(fake.requests)
    assert pull(cfg, c, resume=run_id) == 0
    assert len(fake.requests) - n_before == 2  # only the two missing batches
    n = duckdb.connect().execute(
        f"SELECT count(*) FROM read_parquet('{cfg.snapshot_dir}/run_{run_id}.parquet')").fetchone()[0]
    assert n == 7


def test_seed_is_immutable_and_deduplicated(cfg, tmp_path):
    seed(cfg, tmp_path, ["x1", "x2"], label="s1")
    with pytest.raises(SystemExit):
        seed(cfg, tmp_path, ["x3"], label="s1")
    seed(cfg, tmp_path, ["x2", "x3"], label="s2")
    man = [json.loads(line) for line in cfg.manifest.read_text().splitlines()]
    assert man[-1]["n_added"] == 1 and man[-1]["n_already_seeded"] == 1


def test_summary_refuses_when_blind(cfg):
    with pytest.raises(SystemExit):
        cmd_summary(cfg, SimpleNamespace(unblind=False))


def test_pacing_respects_budget(cfg):
    c = client(cfg)
    # anonymous: 3600 users / 10 min -> 300-user batches every 50 s
    assert c.interval_for(300) == pytest.approx(50.0)


def test_seed_from_pgn_signature():
    from banpanel.seed_from_pgn import candidates, is_rapid
    pgn = """[Event "Rated Rapid game"]
[White "NewKid"]
[Black "Regular"]
[UTCDate "2026.10.03"]
[UTCTime "12:00:00"]
[WhiteElo "1500"]
[BlackElo "1510"]
[WhiteRatingDiff "-212"]
[BlackRatingDiff "+4"]
[TimeControl "600+0"]

1. e4 e5 0-1

[Event "Rated Blitz game"]
[White "Other"]
[Black "Blitzer"]
[WhiteElo "1500"]
[BlackElo "1500"]
[WhiteRatingDiff "-190"]
[BlackRatingDiff "+190"]
[TimeControl "180+2"]

[Event "Rated Rapid tournament https://lichess.org/tournament/x"]
[White "Steady1500"]
[Black "SomeBot"]
[BlackTitle "BOT"]
[WhiteElo "1500"]
[BlackElo "1500"]
[WhiteRatingDiff "+6"]
[BlackRatingDiff "-180"]
[TimeControl "300+5"]
"""
    got = list(candidates(pgn.splitlines()))
    assert got == [("NewKid", "2026.10.03 12:00:00", 1500, -212)]
    assert is_rapid("600+0") and is_rapid("300+5") and not is_rapid("180+2") and not is_rapid("1500+0")
