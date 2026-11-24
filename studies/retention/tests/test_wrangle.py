"""WRANGLE test. Runs studies/retention/sql/wrangle.sql on a hand-built miniature Study 1 database
and game Parquet, and checks every outcome definition against values worked out by hand.

    python -m pytest -q studies/retention/tests      (needs duckdb + pyarrow, as for pipeline/)

R's duckdb package runs the same SQL file through R/01_wrangle.R; this test exists because the
SQL is the part most likely to be subtly wrong (windows, censoring, ASOF join).
"""
from __future__ import annotations

import datetime as dt
from pathlib import Path

import duckdb
import pyarrow as pa
import pyarrow.parquet as pq
import pytest

SQL = Path(__file__).resolve().parents[1] / "sql" / "wrangle.sql"
T0 = dt.datetime(2025, 5, 10, 12, 0, 0)
TAU = "2025-08-01 00:00:00"


def d(days: float) -> dt.datetime:
    return T0 + dt.timedelta(days=days)


def render(sql: str, **kw) -> str:
    for k, v in kw.items():
        sql = sql.replace("${" + k + "}", str(v))
    assert "${" not in sql, "unsubstituted placeholder"
    return sql


@pytest.fixture()
def db(tmp_path: Path):
    # --- games Parquet: player 'a' (retained), 'b' (quits after game 1), 'c' (blitz only later),
    #     'e' (late start, censored windows), 'x' (not in base: fails start check)
    rows = []

    def game(ts, white, black, perf="Rapid", result="1-0"):
        rows.append(dict(ts=ts, perf=perf, white=white, black=black, result=result, game_id=f"g{len(rows)}"))

    game(d(0), "a", "o1")                       # a game 1
    game(d(0.01), "a", "o2", result="0-1")      # a game 2 (same day)
    game(d(3), "o3", "a", perf="Blitz")         # within 7 days, any speed
    game(d(45), "a", "o4")                      # in [30, 60)
    game(d(70), "a", "o5", result="*")          # unfinished: does not count
    game(d(95), "a", "o6", perf="Blitz")        # in [90, 120) but window ends after tau? 10 May + 120 d = 7 Sep > tau -> NA
    game(d(0), "b", "o7", result="0-1")         # b game 1, then nothing
    game(d(0), "c", "o8")                       # c game 1
    game(d(40), "c", "o9", perf="Blitz")        # active at 30 but not in rapid
    game(dt.datetime(2025, 5, 31, 23, 0), "e", "o10")   # e game 1, late May
    game(dt.datetime(2025, 7, 30, 12, 0), "e", "o11")   # day 59.5 -> in [30, 60)
    game(d(1), "x", "o12")
    for k in range(5):
        game(d(20 * k), "f", f"of{k}")       # f: game 1 then every 20 days to day 80
    tbl = pa.Table.from_pylist(rows)
    gdir = tmp_path / "games" / "month=2025-05"
    gdir.mkdir(parents=True)
    pq.write_table(tbl, gdir / "games.parquet")

    con = duckdb.connect(str(tmp_path / "s1.duckdb"))
    con.execute("""
      CREATE TABLE accounts (cohort_month VARCHAR, player VARCHAR, g1_ts TIMESTAMP, g1_elo INT, g1_opp_elo INT,
        g1_score DOUBLE, g1_colour VARCHAR, g1_tc_base INT, g1_tc_inc INT, g1_event_kind VARCHAR,
        g1_hour_utc BIGINT, g1_isodow BIGINT, start_status VARCHAR, n_games BIGINT);
      CREATE TABLE accounts_flags (cohort_month VARCHAR, player VARCHAR, e2_new_account BOOLEAN,
        e2b_first_game_is_perf BOOLEAN, e3b_start_check BOOLEAN, e4_not_bot BOOLEAN, e4b_not_excluded BOOLEAN);
      CREATE TABLE games_seq (cohort_month VARCHAR, player VARCHAR, idx BIGINT, game_id VARCHAR, ts TIMESTAMP,
        elo INT, opp_elo INT, score DOUBLE, event_kind VARCHAR, rating_after INT);
      CREATE TABLE game_sources (game_id VARCHAR, source VARCHAR);
      CREATE TABLE exposure (cohort_month VARCHAR, player VARCHAR, K INT, A_points_dropped DOUBLE,
        A_expected_minus_actual DOUBLE, A_losses BIGINT, rating_after_K INT, Z_mean_offset_pool DOUBLE,
        Z_mean_offset DOUBLE, arena_share DOUBLE, swiss_share DOUBLE, non_pool_share DOUBLE, modal_tc VARCHAR,
        rc_flag BOOLEAN, sandbag_flag BOOLEAN, ts_game_K TIMESTAMP);
    """)
    acc = [("a", d(0), 1620, 1.0, 2), ("b", d(0), 1380, 0.0, 1), ("c", d(0), 1500, 1.0, 1),
           ("e", dt.datetime(2025, 5, 31, 23, 0), 1450, 1.0, 1), ("x", d(1), 1500, 1.0, 1), ("f", d(0), 1500, 1.0, 5)]
    for p, ts, opp, sc, n in acc:
        con.execute("INSERT INTO accounts VALUES ('2025-05', ?, ?, 1500, ?, ?, 'white', 600, 0, 'game', 12, 6, 'ok', ?)",
                    [p, ts, opp, sc, n])
        ok = p != "x"
        con.execute("INSERT INTO accounts_flags VALUES ('2025-05', ?, true, true, ?, true, true)", [p, ok])
    con.execute("INSERT INTO games_seq VALUES "
                "('2025-05','a',1,'ga1',?,1500,1620,1.0,'game',1740),"
                "('2025-05','a',2,'ga2',?,1740,1700,0.0,'game',1600),"
                "('2025-05','b',1,'gb1',?,1500,1380,0.0,'game',1260),"
                "('2025-05','c',1,'gc1',?,1500,1500,1.0,'game',1740),"
                "('2025-05','e',1,'ge1',?,1500,1450,1.0,'game',1740)",
                [d(0), d(0.01), d(0), d(0), dt.datetime(2025, 5, 31, 23, 0)])
    con.execute("INSERT INTO game_sources VALUES ('ga1','pool'),('gb1','pool'),('gc1','lobby')")
    con.execute("INSERT INTO exposure VALUES ('2025-05','a',2,0.5,0.1,1,1600,40.0,40.0,0,0,0,'600+0',false,false,?)",
                [d(0.01)])
    con.close()

    ret = duckdb.connect(str(tmp_path / "ret.duckdb"))
    ret.execute(f"ATTACH '{tmp_path / 's1.duckdb'}' AS s1 (READ_ONLY)")
    ret.execute(render(SQL.read_text(), games_glob=str(tmp_path / "games" / "month=*" / "games.parquet"),
                       tau=TAU, K=2, landmark_days=21, mirror_N=20, mirror_days=30, jmax=15))
    yield ret
    ret.close()


def row(con, p):
    cur = con.execute("SELECT * FROM ret_accounts WHERE player = ?", [p])
    cols = [c[0] for c in cur.description]
    r = cur.fetchone()
    return None if r is None else dict(zip(cols, r))


def test_base_excludes_failed_start_check(db):
    assert row(db, "x") is None
    assert db.execute("SELECT count(*) FROM ret_base").fetchone()[0] == 5


def test_retained_player(db):
    a = row(db, "a")
    assert a["z1"] == 120 and a["d1"] == 0.0 and a["g1_source"] == "pool"
    assert a["y7"] == 1 and a["y30"] == 1 and a["y30_rapid"] == 1
    assert a["y60"] is None                   # [60, 90) d ends 2025-08-08 > tau
    assert a["y90"] is None
    assert a["g60"] == 3                      # games at +0.01 d, +3 d, +45 d
    # first lapse: game at +3 d is followed by 42 days without play
    assert a["lapse_event"] == 1 and a["lapse_days"] == pytest.approx(3.0)


def test_quitter(db):
    b = row(db, "b")
    assert b["d1"] == 1.0 and b["z1"] == -120
    assert (b["y7"], b["y30"], b["g60"]) == (0, 0, 0)
    assert b["lapse_event"] == 1 and b["lapse_days"] == pytest.approx(0.0)


def test_speed_switcher(db):
    c = row(db, "c")
    assert c["y30"] == 1 and c["y30_rapid"] == 0 and c["g1_source"] == "lobby"


def test_late_start_censoring(db):
    e = row(db, "e")
    assert e["y30"] == 1                      # 2025-07-30 is day 59.5, window ends 2025-07-30 23:00 <= tau
    assert e["y60"] is None
    # game 1 is followed by 59.5 days without play: a lapse at time zero, even though e comes back
    assert e["lapse_event"] == 1 and e["lapse_days"] == pytest.approx(0.0)
    assert e["g1_source"] is None


def test_lapse_censored(db):
    f = row(db, "f")
    # plays every 20 days up to day 80; no 30-day gap is confirmable before tau -> censored at tau - 30 d
    assert f["lapse_event"] == 0
    exp = (dt.datetime(2025, 7, 2) - T0).total_seconds() / 86400
    assert f["lapse_days"] == pytest.approx(exp)
    assert f["n_after"] == 4


def test_person_game_quit_flags(db):
    q = dict(db.execute("SELECT game_id, q FROM ret_games").fetchall())
    assert q["ga1"] == 0          # next game 0.01 d later
    assert q["ga2"] == 0          # next game at +3 d
    assert q["gb1"] == 1          # nothing after
    assert q["ge1"] == 1          # next game 59.5 days later: no game within 30 days
    z = dict(db.execute("SELECT game_id, z_j FROM ret_games").fetchall())
    assert z["ga2"] == -40


def test_landmark(db):
    lm = db.execute("SELECT player, A, R_K, days_to_K FROM ret_landmark WHERE K = 2").fetchall()
    assert len(lm) == 1 and lm[0][0] == "a" and lm[0][1] == 0.5 and lm[0][2] == 1600
