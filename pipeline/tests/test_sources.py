"""fairplay sources against a local mock of /api/games/export/_ids (no network)."""
import http.server
import json
import threading
from pathlib import Path

import pyarrow as pa
import pyarrow.parquet as pq
import pyarrow.parquet  # noqa: F401
import pytest

from fairplay import sources


class Mock(http.server.BaseHTTPRequestHandler):
    calls = []
    fail_first_with_429 = True

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        ids = body.split(",")
        Mock.calls.append({"path": self.path, "ids": ids, "accept": self.headers.get("Accept")})
        if Mock.fail_first_with_429:
            Mock.fail_first_with_429 = False
            self.send_response(429)
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        self.end_headers()
        for i in ids:
            if i == "gone0000":
                continue                      # an id the API does not return
            g = {"id": i, "rated": True, "speed": "rapid", "createdAt": 1740787200000,
                 "source": "pool" if i < "m" else "lobby",
                 "players": {"white": {"user": {"name": "someone", "id": "someone"}}}}
            self.wfile.write((json.dumps(g) + "\n").encode())

    def log_message(self, *a):
        pass


@pytest.fixture()
def server():
    srv = http.server.HTTPServer(("127.0.0.1", 0), Mock)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    yield f"http://127.0.0.1:{srv.server_port}/api/games/export/_ids"
    srv.shutdown()


def make_run(run: Path):
    run.mkdir(parents=True)
    ids = [f"a{i:07d}" for i in range(5)] + [f"z{i:07d}" for i in range(4)] + ["gone0000"]
    gs = pa.table({"cohort_month": ["2025-03"] * 10, "player": ["p1"] * 5 + ["p2"] * 4 + ["p1"],
                   "idx": [1, 2, 3, 4, 5, 1, 2, 3, 20, 6], "game_id": ids})
    pq.write_table(gs, run / "games_seq.parquet")
    fl = pa.table({"cohort_month": ["2025-03"] * 2, "player": ["p1", "p2"],
                   "e2_new_account": [True, True], "e2b_first_game_is_perf": [True, True],
                   "e3b_start_check": [True, True], "e4_not_bot": [True, True], "e4b_not_excluded": [True, True]})
    pq.write_table(fl, run / "accounts_flags.parquet")


def test_sources_pull(tmp_path, server):
    make_run(tmp_path / "run")
    cfg = {"data": {"out_dir": str(tmp_path / "run")},
           "sources": {"endpoint": server, "K": 15, "batch_size": 4, "pause_s": 0, "retry_429_s": 0,
                       "cache_dir": str(tmp_path / "cache"), "out_file": str(tmp_path / "gs" / "game_sources.parquet")}}
    m = sources.run(cfg)
    # idx 20 is beyond K=15, so 9 ids are selected, in 3 batches of <= 4; one 429 retried
    assert m["ids_selected"] == 9 and m["batches_total"] == 3 and m["complete"]
    assert m["games_returned"] == 8 and m["ids_not_returned"] == 1
    assert Mock.calls[0]["accept"] == "application/x-ndjson" and "moves=false" in Mock.calls[0]["path"]
    t = pq.read_table(tmp_path / "gs" / "game_sources.parquet").to_pydict()
    assert "players" not in t and set(t["source"]) == {"pool", "lobby"}
    # resumable: a second run makes no requests
    n = len(Mock.calls)
    m2 = sources.run(cfg)
    assert len(Mock.calls) == n and m2["batches_from_cache"] == 3
