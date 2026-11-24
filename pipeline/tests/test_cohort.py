"""End-to-end on a synthetic world with known truth (tests/synth.py). NOT real data."""
import json
import random
from pathlib import Path

import duckdb
import pytest

from fairplay import cohort, glicko2
from fairplay.extract import run_extract
from synth import simulate, write_months

CONFIG = Path(__file__).resolve().parents[1] / "config" / "study1.toml"


@pytest.fixture(scope="module")
def world(tmp_path_factory):
    tmp = tmp_path_factory.mktemp("world")
    by_month, truth = simulate(cohort_month="2025-03", lookback=1, followup=2, n_established=300, n_new=300)
    for m, p in write_months(by_month, tmp / "dumps").items():
        run_extract(m, tmp / "games", file=p, skip_published_hash=True)
    cfg = cohort.load_config(CONFIG, {"data.games_root": str(tmp / "games"), "cohort.lookback_months": 1,
                                      "data.temp_dir": str(tmp / "duck")})
    man = cohort.build(cfg, out_dir=tmp / "out")
    con = duckdb.connect(man["outputs"]["duckdb"], read_only=True)
    con.execute("CREATE TEMP TABLE truth AS SELECT * FROM (VALUES "
                + ",".join(f"('{k}','{v}')" for k, v in truth.items()) + ") t(player, kind)")
    return {"con": con, "truth": truth, "by_month": by_month, "cfg": cfg, "manifest": man}


def q(con, sql):
    return con.execute(sql).fetchall()


def test_new_account_rules(world):
    con = world["con"]
    rows = dict(q(con, """
        SELECT kind, count(*) FILTER (WHERE f.e2_new_account AND f.e2b_first_game_is_perf AND f.e3b_start_check)
        FROM accounts_flags f JOIN truth USING (player) GROUP BY kind"""))
    assert rows["dormant_blitz"] == 0          # seen in lookback in another perf
    assert rows["new_blitz_first"] <= 1        # first game blitz (1 allowed: its blitz game may be aborted)
    assert rows["dormant_1500"] == 0           # rapid 1500 with low RD fails the RD-500 start check
    assert rows["new"] >= 0.95 * q(con, "SELECT count(*) FROM truth JOIN accounts USING (player) WHERE kind='new'")[0][0]
    # nobody outside the simulated newcomers is in the primary cohort
    assert q(con, "SELECT count(*) FROM primary_cohort LEFT JOIN truth USING (player) WHERE kind IS NULL")[0][0] == 0


def test_screens(world):
    con = world["con"]
    eng = q(con, "SELECT bool_and(rc_flag) FROM exposure JOIN truth USING (player) WHERE kind='engine' AND K=10")[0][0]
    assert eng is True
    sb = q(con, "SELECT bool_and(sandbag_flag) FROM exposure JOIN truth USING (player) WHERE kind='sandbagger' AND K=5")[0][0]
    assert sb is True
    assert q(con, "SELECT count(*) FROM primary_cohort JOIN truth USING (player) WHERE kind='engine'")[0][0] == 0


def test_bot_games_dropped_and_order(world):
    con = world["con"]
    assert q(con, "SELECT count(*) FROM games_seq WHERE opp = 'somebot'")[0][0] == 0
    assert q(con, "SELECT count(*) FROM (SELECT ts < lag(ts) OVER (PARTITION BY player ORDER BY idx) AS bad FROM games_seq) WHERE bad")[0][0] == 0
    # the synthetic dumps are written with out-of-order batches, like the real exporter (D11)
    files = world["manifest"]["inputs"]
    assert all(v["rows"] > 0 for v in files.values())


def test_exposure_matches_hand_computation(world):
    """Recompute A, A_a, A_b, streak, Z1, S20 from the generator's own game dicts."""
    con, truth = world["con"], world["truth"]
    games = [g for gl in world["by_month"].values() for g in gl]
    deadline = "2025.06.01"
    exp = {r[0]: r[1:] for r in q(con, """
        SELECT player, A_points_dropped, A_expected_minus_actual, A_losses, A_longest_loss_streak,
               Z1_offset_game1, rating_after_K FROM exposure WHERE K = 10""")}
    pc = {r[0]: r[1] for r in q(con, "SELECT player, S20 FROM accounts WHERE reached_N20")}
    rng = random.Random(3)
    checked = 0
    for pid in rng.sample(sorted(p for p, k in truth.items() if k == "new" and p in exp), 25):
        mine = []
        for g in games:
            if "Rapid" not in g["Event"] or g["Result"] == "*" or g["UTCDate"] >= deadline:
                continue
            if g["_moves"] in ("1-0", "0-1", "1/2-1/2"):      # 0-ply no-show forfeit
                continue
            side = "White" if g["White"].lower() == pid else ("Black" if g["Black"].lower() == pid else None)
            if side is None:
                continue
            other = "Black" if side == "White" else "White"
            if g.get(f"{other}Title") == "BOT":
                continue
            sc = {"1-0": 1.0, "0-1": 0.0, "1/2-1/2": 0.5}[g["Result"]]
            sc = sc if side == "White" else 1 - sc
            d = g.get(f"{side}RatingDiff")
            mine.append((g["UTCDate"] + g["UTCTime"], g["Site"][-8:], sc, int(g[f"{side}Elo"]), int(g[f"{other}Elo"]),
                         int(d) if d else None))
        mine.sort()
        first = mine[:10]
        A = sum(1 - x[2] for x in first)
        Aa = sum(glicko2.expected_score_elo(x[3], x[4]) - x[2] for x in first)
        Ab = sum(x[2] == 0 for x in first)
        streak = best = 0
        for x in first:
            streak = streak + 1 if x[2] == 0 else 0
            best = max(best, streak)
        got = exp[pid]
        assert got[0] == pytest.approx(A) and got[1] == pytest.approx(Aa) and got[2] == Ab and got[3] == best
        assert got[4] == first[0][4] - 1500
        if first[-1][5] is not None:
            assert got[5] == first[-1][3] + first[-1][5]
        if pid in pc and mine[19][5] is not None:
            assert pc[pid] == mine[19][3] + mine[19][5]
        checked += 1
    assert checked == 25


def test_start_band_contains_glicko_update(world):
    """The SQL start band must contain the Python Glicko-2 update for opponent RDs on its grid."""
    con = world["con"]
    rows = q(con, "SELECT g1_opp_elo, g1_score, start_lo, start_hi FROM accounts WHERE start_status IN ('ok','fail')")
    for opp, sc, lo, hi in rows[:100]:
        for rd in (45, 80, 150, 300, 500):
            r, _, _ = glicko2.update(1500, 500, 0.09, opp, rd, sc)
            assert lo <= round(r) - 1500 <= hi


def test_no_outcome_columns(world):
    con = world["con"]
    cols = {r[0].lower() for t in cohort.TABLES for r in con.execute(f"DESCRIBE {t}").fetchall()}
    import re
    bad = [c for c in cols if re.search(r"(^|_)(tos|tosviolation|disabled|banned|ban|closed|marked)($|_)", c)]
    assert not bad, bad
    assert q(con, "SELECT count(*) FROM games_seq WHERE termination = 'Rules infraction'")[0][0] == 0
    assert world["manifest"]["outcome_data_read"] is False


def test_flow_is_monotone(world):
    con = world["con"]
    ns = [r[0] for r in q(con, "SELECT n FROM flow WHERE step <= 10 ORDER BY step")]
    assert all(a >= b for a, b in zip(ns, ns[1:])), ns


def test_noshow_forfeits_not_counted(world):
    con = world["con"]
    assert q(con, "SELECT count(*) FROM games_seq WHERE plies < 2")[0][0] == 0
    # accounts whose first rapid game was a no-show still get a proper start check on their next game
    noshow_ids = {g["White"].lower() for gl in world["by_month"].values() for g in gl
                  if g["Event"].startswith("Rapid swiss") and g["_moves"] == "0-1"}
    assert noshow_ids
    st = dict(q(con, "SELECT start_status, count(*) FROM accounts WHERE player IN ("
                + ",".join(f"'{p}'" for p in noshow_ids) + ") GROUP BY 1"))
    assert st.get("ok", 0) >= 0.9 * sum(st.values()), st
