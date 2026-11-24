"""Stage: WRANGLE (data processing, outcome-free). Run order: extract, cohort, sources, then cohort again.

Steps 2-3: new-account cohort, first-K exposure, settled rating, activity.

Reads stage-1 Parquet for the cohort month(s) plus lookback and follow-up
months, and writes one DuckDB database (plus Parquet copies of each table) to
``[data].out_dir``. All logic is SQL run by DuckDB so it scales to full months
on one machine; the same tables open directly from R with duckdb or arrow.

No outcome data is read or computed here. "Rules infraction" terminations are
dropped from game sequences and masked in every written table by default
(see ``[blind]`` and ``[exposure].drop_rules_infraction_games`` in the config).

Tables (one row per ...):
  accounts      candidate account x cohort month: eligibility flags, first-game
                facts, start check, settled ratings S_N, activity, timing
  exposure      account x K: primary and secondary exposures, screens
  games_seq     account x game index (first max_games_kept rated rapid games),
                for accounts whose first rapid game was at 1500
  primary_cohort  view: steps 2-6 passed, joined to exposure at K_primary
  flow          cohort month x eligibility step: counts
  diag_*        outcome-free diagnostics (rating-diff decay, chain breaks,
                survival to N, pairing-offset balance)
"""
from __future__ import annotations

import argparse
import re
import sys
import time
import tomllib
from pathlib import Path

from . import common

# --------------------------------------------------------------------------- #
# config


def load_config(path: Path, overrides: dict | None = None) -> dict:
    cfg = tomllib.loads(Path(path).read_text())
    for k, v in (overrides or {}).items():
        sec, key = k.split(".", 1)
        cfg.setdefault(sec, {})[key] = v
    c, e = cfg["cohort"], cfg["exposure"]
    for m in c["months"]:
        common.parse_month(m)
    if not re.fullmatch(r"[A-Za-z]+", c["perf"]):
        raise ValueError("cohort.perf must be a single word such as Rapid")
    if e["K_primary"] not in e["K"] or e["N_primary"] not in e["N"]:
        raise ValueError("K_primary / N_primary must be in the K / N grids")
    for r in c["results"]:
        if r not in ("1-0", "0-1", "1/2-1/2"):
            raise ValueError(f"unexpected result {r!r}")
    return cfg


def months_needed(cfg) -> dict[str, list[str]]:
    c = cfg["cohort"]
    out = {}
    for m in c["months"]:
        out[m] = [common.add_months(m, k) for k in range(-c["lookback_months"], c["followup_months"] + 1)]
    return out


def ints(xs) -> str:
    return ", ".join(str(int(x)) for x in xs)


def strs(xs) -> str:
    return ", ".join("'" + str(x).replace("'", "''") + "'" for x in xs)


# --------------------------------------------------------------------------- #
# SQL


def sql_sides(files: list[str]) -> str:
    flist = strs(files)
    cols = "game_id, ts, file_seq, perf, event_kind, tc_base, tc_inc, plies, result, termination"
    return f"""
CREATE OR REPLACE VIEW games AS
  SELECT * FROM read_parquet([{flist}], hive_partitioning = true, union_by_name = true);
CREATE OR REPLACE VIEW sides AS
  SELECT {cols}, white AS player, black AS opp, white_elo AS elo, black_elo AS opp_elo,
         white_diff AS diff, white_title AS title, black_title AS opp_title, 'white' AS colour,
         CASE result WHEN '1-0' THEN 1.0 WHEN '0-1' THEN 0.0 WHEN '1/2-1/2' THEN 0.5 END AS score
  FROM games WHERE white IS NOT NULL AND white <> '?'
  UNION ALL
  SELECT {cols}, black AS player, white AS opp, black_elo AS elo, white_elo AS opp_elo,
         black_diff AS diff, black_title AS title, white_title AS opp_title, 'black' AS colour,
         CASE result WHEN '1-0' THEN 0.0 WHEN '0-1' THEN 1.0 WHEN '1/2-1/2' THEN 0.5 END AS score
  FROM games WHERE black IS NOT NULL AND black <> '?';
"""


def sql_month(cfg, M: str) -> str:
    """SQL for one cohort month; creates/extends the persistent tables."""
    c, e, s, b = cfg["cohort"], cfg["exposure"], cfg["screens"], cfg["blind"]
    lb0 = common.month_start(common.add_months(M, -c["lookback_months"]))
    m0, m1 = common.month_start(M), common.month_start(common.add_months(M, 1))
    dl = common.month_start(common.add_months(M, c["followup_months"] + 1))
    perf = c["perf"]
    res = strs(c["results"])
    q = 173.7178
    tol = int(c["start_check_tolerance"])
    maxd = float(c["start_check_max_delta"])
    Ks, Ns = e["K"], e["N"]
    keep = max(int(e["max_games_kept"]), max(Ns), max(Ks) + int(e["settled_offset"]))
    drop_bot = "AND coalesce(opp_title, '') <> 'BOT'" if c["drop_bot_opponent_games"] else ""
    drop_ri = "AND coalesce(termination, '') <> 'Rules infraction'" if e["drop_rules_infraction_games"] else ""
    min_plies = int(e.get("min_plies_played", 0))
    term_out = ("CASE WHEN termination = 'Rules infraction' THEN 'masked' ELSE termination END"
                if b["mask_rules_infraction"] else "termination")
    sk = int(e["settled_offset"])
    act = int(e["activity_days"])
    start_r = int(c["start_rating"])
    own_rd = ", ".join(str(float(x)) for x in c["start_check_own_rd"])
    s_sel = ", ".join(f"q.S{n}, coalesce(q.reached_N{n}, false) AS reached_N{n}" for n in Ns)
    n_prim = int(e["N_primary"])
    sb_plies, sb_min = int(s["sandbag_max_plies"]), int(s["sandbag_min_losses"])
    rc_s, rc_r = float(s["rc_score_min"]), int(s["rc_rating_after_K_min"])
    rcs_s, rcs_r = float(s["rc_strict_score_min"]), int(s["rc_strict_rating_after_K_min"])
    rca_r = int(s.get("rc_alt_rating_after_K_min", rc_r))
    sb_loss = "AND (diff < 0 OR diff IS NULL)" if s.get("sandbag_rating_losing_only", True) else ""
    k_max = max(Ks) + sk
    s_cols = ",\n       ".join(
        f"max(rating_after) FILTER (WHERE idx = {n}) AS S{n},\n       (max(idx) >= {n}) AS reached_N{n}" for n in Ns)
    return f"""
-- ===== cohort month {M}: lookback [{lb0}, {m0}), month [{m0}, {m1}), deadline {dl}

-- step 1a: anyone seen in the lookback window, any perf, any result
CREATE OR REPLACE TEMP TABLE lb AS
SELECT player, bool_or(perf = '{perf}') AS lb_perf
FROM sides WHERE ts >= TIMESTAMP '{lb0}' AND ts < TIMESTAMP '{m0}'
GROUP BY player;

-- step 1b: completed games in M, per player
CREATE OR REPLACE TEMP TABLE mstats AS
SELECT player,
       min(ts) AS first_ts,
       arg_min(perf, struct_pack(t := ts, g := game_id)) AS first_perf,
       min(struct_pack(t := ts, g := game_id)) FILTER (WHERE perf = '{perf}') AS first_key,
       count(*) FILTER (WHERE perf = '{perf}') AS n_perf_M,
       bool_or(coalesce(title, '') = 'BOT') AS is_bot
FROM sides
WHERE ts >= TIMESTAMP '{m0}' AND ts < TIMESTAMP '{m1}' AND result IN ({res})
GROUP BY player
HAVING count(*) FILTER (WHERE perf = '{perf}') > 0;

-- candidates: first {perf} game ever observed falls in M
CREATE OR REPLACE TEMP TABLE cand AS
SELECT m.*, (lb.player IS NOT NULL) AS seen_lookback
FROM mstats m LEFT JOIN lb USING (player)
WHERE NOT coalesce(lb.lb_perf, false);

CREATE OR REPLACE TEMP TABLE nonperf_before AS
SELECT s.player, count(*) AS n
FROM sides s JOIN cand c USING (player)
WHERE s.ts >= TIMESTAMP '{m0}' AND s.ts < TIMESTAMP '{m1}' AND s.result IN ({res})
  AND s.perf <> '{perf}' AND struct_pack(t := s.ts, g := s.game_id) < c.first_key
GROUP BY s.player;

-- all completed {perf} games of candidates up to the deadline, in play order
CREATE OR REPLACE TEMP TABLE seq_all AS
SELECT *,
       row_number() OVER w AS raw_idx,
       coalesce(elo + diff, lead(elo) OVER w, elo) AS rating_after,
       (diff IS NULL) AS diff_missing,
       elo - lag(elo + diff) OVER w AS chain_gap,
       (ts = lag(ts) OVER w) AS ts_tie
FROM sides
WHERE player IN (SELECT player FROM cand)
  AND perf = '{perf}' AND result IN ({res})
  AND ts >= TIMESTAMP '{m0}' AND ts < TIMESTAMP '{dl}'
  AND (plies IS NULL OR plies >= {min_plies})   -- no-show forfeits are not played games
WINDOW w AS (PARTITION BY player ORDER BY ts, game_id);

-- analysis sequence: BOT-opponent (and, by default, rules-infraction) games removed
-- (plan §3.2 "which games count": >= {min_plies} plies, not "Rules infraction", not vs a BOT;
--  games without RatingDiff are kept and flagged)
CREATE OR REPLACE TEMP TABLE seq AS
SELECT * REPLACE (elo - lag(elo + diff) OVER w2 AS chain_gap, (ts = lag(ts) OVER w2) AS ts_tie),
       row_number() OVER w2 AS idx
FROM seq_all WHERE true {drop_bot} {drop_ri}
WINDOW w2 AS (PARTITION BY player ORDER BY raw_idx);

-- step 3: start check on the first counted {perf} game (plan §3.4 step 3)
CREATE OR REPLACE TEMP TABLE first_game AS
SELECT player, ts AS g1_ts, elo AS g1_elo, diff AS g1_diff, opp_elo AS g1_opp_elo, colour AS g1_colour,
       score AS g1_score, event_kind AS g1_event_kind, tc_base AS g1_tc_base, tc_inc AS g1_tc_inc,
       raw_idx > 1 AS g1_after_dropped_games
FROM seq WHERE idx = 1;

CREATE OR REPLACE TEMP TABLE start_band AS
WITH grid AS (
  SELECT * FROM (VALUES (45.0), (60.0), (80.0), (110.0), (150.0), (200.0), (300.0), (500.0)) o(opp_rd)
  CROSS JOIN (VALUES (-11.78), (0.0), (11.78)) a(adj)
  CROSS JOIN (SELECT unnest([{own_rd}]) AS own_rd)
), x AS (
  SELECT f.player, f.g1_score AS sc,
         pow(own_rd / {q}, 2) + pow(0.09, 2) AS phis2,
         (f.g1_opp_elo + adj - 1500.0) / {q} AS muj,
         1.0 / sqrt(1.0 + 3.0 * pow(opp_rd / {q}, 2) / pow(pi(), 2)) AS g
  FROM first_game f CROSS JOIN grid
  WHERE f.g1_opp_elo IS NOT NULL
), y AS (
  SELECT player, sc, phis2, g, 1.0 / (1.0 + exp(g * muj)) AS ex FROM x
), z AS (
  SELECT player,
         greatest(-{maxd}, least({maxd},
           {q} * (1.0 / (1.0 / phis2 + g * g * ex * (1.0 - ex))) * g * (sc - ex))) AS d
  FROM y
)
SELECT player, floor(min(d)) - {tol} AS start_lo, ceil(max(d)) + {tol} AS start_hi
FROM z GROUP BY player;

-- activity: completed games in all perfs during [first game, +{act} d)
CREATE OR REPLACE TEMP TABLE activity AS
SELECT s.player,
       count(*) AS activity_all,
       count(*) FILTER (WHERE s.perf = '{perf}') AS activity_perf
FROM sides s JOIN cand c USING (player)
WHERE s.result IN ({res}) AND s.ts >= c.first_ts AND s.ts < c.first_ts + INTERVAL {act} DAY
GROUP BY s.player;

CREATE OR REPLACE TEMP TABLE seq_summary AS
SELECT player,
       max(idx) AS n_games,
       {s_cols}
FROM seq GROUP BY player;

CREATE OR REPLACE TEMP TABLE raw_summary AS
SELECT player, count(*) AS n_games_raw,
       count(*) FILTER (WHERE coalesce(opp_title, '') = 'BOT') AS n_bot_opp_games,
       count(*) FILTER (WHERE diff_missing) AS n_diff_missing
FROM seq_all GROUP BY player;

INSERT INTO accounts
SELECT '{M}' AS cohort_month, c.player,
       c.first_ts, c.first_perf, coalesce(nb.n, 0) AS n_nonperf_before_first_perf,
       c.seen_lookback, c.is_bot, c.n_perf_M,
       f.g1_ts, f.g1_elo, f.g1_diff, f.g1_opp_elo, f.g1_colour, f.g1_score, f.g1_event_kind,
       f.g1_tc_base, f.g1_tc_inc, f.g1_after_dropped_games,
       sb.start_lo, sb.start_hi,
       CASE WHEN f.g1_elo IS DISTINCT FROM {start_r} THEN 'not_{start_r}'
            WHEN f.g1_diff IS NULL THEN 'no_diff'
            WHEN f.g1_diff BETWEEN sb.start_lo AND sb.start_hi THEN 'ok'
            ELSE 'fail' END AS start_status,
       hour(f.g1_ts) AS g1_hour_utc, isodow(f.g1_ts) AS g1_isodow,
       coalesce(a.activity_all, 0) AS activity_all, coalesce(a.activity_perf, 0) AS activity_perf,
       (c.first_ts + INTERVAL {act} DAY <= TIMESTAMP '{dl}') AS activity_window_complete,
       coalesce(r.n_games_raw, 0) AS n_games_raw, coalesce(r.n_bot_opp_games, 0) AS n_bot_opp_games,
       coalesce(r.n_diff_missing, 0) AS n_diff_missing,
       coalesce(q.n_games, 0) AS n_games,
       {s_sel}
FROM cand c
LEFT JOIN nonperf_before nb USING (player)
LEFT JOIN first_game f USING (player)
LEFT JOIN start_band sb USING (player)
LEFT JOIN activity a USING (player)
LEFT JOIN raw_summary r USING (player)
LEFT JOIN seq_summary q USING (player);

-- stage 3: exposure for every candidate with >= K games, for each K in the grid
INSERT INTO exposure
WITH ks AS (SELECT unnest([{ints(Ks)}]) AS K),
s AS (
  SELECT q.*, (score = 0.0)::INT AS loss,
         1.0 / (1.0 + pow(10.0, -(elo - opp_elo) / 400.0)) AS e_elo,
         idx - row_number() OVER (PARTITION BY player, (score = 0.0) ORDER BY idx) AS run_grp
  FROM (SELECT q.*, gs.source FROM seq q LEFT JOIN game_sources gs ON gs.game_id = q.game_id) q
  WHERE idx <= {k_max}
),
w AS (SELECT s.*, ks.K FROM s JOIN ks ON s.idx <= ks.K),
streak AS (
  SELECT player, K, max(n) AS longest_loss_streak FROM (
    SELECT player, K, run_grp, count(*) AS n FROM w WHERE loss = 1 GROUP BY player, K, run_grp
  ) GROUP BY player, K
),
tc AS (
  SELECT player, K, tc FROM (
    SELECT player, K, tc_base || '+' || tc_inc AS tc, count(*) AS n FROM w GROUP BY ALL
  ) QUALIFY row_number() OVER (PARTITION BY player, K ORDER BY n DESC, tc) = 1
),
agg AS (
  SELECT player, K, count(*) AS n_in_window,
         sum(1.0 - score) AS A_points_dropped,
         sum(e_elo - score) AS A_expected_minus_actual,
         sum(loss) AS A_losses,
         avg(score) AS score_K,
         avg(opp_elo) AS mean_opp_elo_K,
         avg(opp_elo - elo) AS Z_mean_offset,
         max(opp_elo - elo) FILTER (WHERE idx = 1) AS Z1_offset_game1,
         arg_min(opp_elo - elo, idx) FILTER (WHERE event_kind = 'game') AS Z1_offset_first_lobby,
         min(idx) FILTER (WHERE event_kind = 'game') AS idx_first_lobby,
         avg((event_kind <> 'game')::INT) AS tournament_share,
         avg((event_kind = 'tournament')::INT) AS arena_share,
         avg((event_kind = 'swiss')::INT) AS swiss_share,
         count(source) AS n_source_known_K,
         avg((source <> 'pool')::INT) AS non_pool_share,
         max(opp_elo - elo) FILTER (WHERE idx = 1 AND source = 'pool') AS Z1_offset_game1_pool,
         avg(opp_elo - elo) FILTER (WHERE source = 'pool') AS Z_mean_offset_pool,
         max(rating_after) FILTER (WHERE idx = K) AS rating_after_K,
         count(*) FILTER (WHERE diff_missing) AS n_diff_missing_K,
         count(plies) AS n_plies_known_K,
         count(*) FILTER (WHERE loss = 1 {sb_loss} AND (plies <= {sb_plies}
                                              OR termination = 'Abandoned')) AS n_short_losses_K,
         max(ts) FILTER (WHERE idx = K) AS ts_game_K
  FROM w GROUP BY player, K
  HAVING count(*) = K
),
sk AS (
  SELECT s.player, ks.K, s.rating_after AS S_K_plus_{sk}
  FROM s JOIN ks ON s.idx = ks.K + {sk}
)
SELECT '{M}' AS cohort_month, agg.player, agg.K,
       agg.A_points_dropped, agg.A_expected_minus_actual, agg.A_losses,
       agg.mean_opp_elo_K - acc.S{n_prim} AS A_opp_minus_settled,
       coalesce(streak.longest_loss_streak, 0) AS A_longest_loss_streak,
       agg.score_K, agg.mean_opp_elo_K, agg.Z_mean_offset, agg.Z1_offset_game1,
       agg.Z1_offset_first_lobby, agg.idx_first_lobby, agg.tournament_share, agg.arena_share, agg.swiss_share,
       agg.n_source_known_K, agg.non_pool_share, agg.Z1_offset_game1_pool, agg.Z_mean_offset_pool,
       tc.tc AS modal_tc,
       agg.rating_after_K, sk.S_K_plus_{sk}, agg.n_diff_missing_K, agg.n_plies_known_K, agg.n_short_losses_K,
       (agg.score_K >= {rc_s} OR agg.rating_after_K >= {rc_r}) AS rc_flag,
       (agg.score_K >= {rc_s} OR agg.rating_after_K >= {rca_r}) AS rc_flag_alt,
       (agg.score_K >= {rcs_s} OR agg.rating_after_K >= {rcs_r}) AS rc_flag_strict,
       (agg.n_short_losses_K >= {sb_min}) AS sandbag_flag,
       agg.ts_game_K
FROM agg
JOIN accounts acc ON acc.player = agg.player AND acc.cohort_month = '{M}'
LEFT JOIN streak ON streak.player = agg.player AND streak.K = agg.K
LEFT JOIN tc ON tc.player = agg.player AND tc.K = agg.K
LEFT JOIN sk ON sk.player = agg.player AND sk.K = agg.K;

INSERT INTO games_seq
SELECT '{M}' AS cohort_month, player, idx, raw_idx, game_id, ts, colour, opp, elo, opp_elo, diff,
       rating_after, score, result, {term_out} AS termination, event_kind, tc_base, tc_inc, plies,
       chain_gap, ts_tie
FROM seq WHERE idx <= {keep}
  AND player IN (SELECT player FROM first_game WHERE g1_elo = {start_r});  -- rapid perf untouched at game 1

-- rating-chain diagnostics over candidates' counted games (plan §3.2)
INSERT INTO diag_chain
SELECT '{M}' AS cohort_month, least(idx, 51) AS idx_capped,
       count(*) AS games,
       count(*) FILTER (WHERE chain_gap IS NOT NULL) AS checkable,
       count(*) FILTER (WHERE chain_gap <> 0) AS chain_breaks,
       count(*) FILTER (WHERE ts_tie) AS ts_ties,
       count(*) FILTER (WHERE diff_missing) AS diff_missing
FROM seq GROUP BY ALL;

-- record the month in the flow table
INSERT INTO flow_raw SELECT '{M}', (SELECT count(*) FROM mstats), (SELECT count(*) FROM cand);
"""


SQL_CREATE = """
CREATE OR REPLACE TABLE accounts (
  cohort_month VARCHAR, player VARCHAR, first_ts TIMESTAMP, first_perf VARCHAR,
  n_nonperf_before_first_perf BIGINT, seen_lookback BOOLEAN, is_bot BOOLEAN, n_perf_M BIGINT,
  g1_ts TIMESTAMP, g1_elo INTEGER, g1_diff INTEGER, g1_opp_elo INTEGER, g1_colour VARCHAR,
  g1_score DOUBLE, g1_event_kind VARCHAR, g1_tc_base INTEGER, g1_tc_inc INTEGER, g1_after_dropped_games BOOLEAN,
  start_lo DOUBLE, start_hi DOUBLE, start_status VARCHAR,
  g1_hour_utc BIGINT, g1_isodow BIGINT,
  activity_all BIGINT, activity_perf BIGINT, activity_window_complete BOOLEAN,
  n_games_raw BIGINT, n_bot_opp_games BIGINT, n_diff_missing BIGINT, n_games BIGINT,
  {S_COLS}
);
CREATE OR REPLACE TABLE exposure (
  cohort_month VARCHAR, player VARCHAR, K INTEGER,
  A_points_dropped DOUBLE, A_expected_minus_actual DOUBLE, A_losses BIGINT,
  A_opp_minus_settled DOUBLE, A_longest_loss_streak BIGINT,
  score_K DOUBLE, mean_opp_elo_K DOUBLE, Z_mean_offset DOUBLE, Z1_offset_game1 INTEGER,
  Z1_offset_first_lobby INTEGER, idx_first_lobby BIGINT, tournament_share DOUBLE,
  arena_share DOUBLE, swiss_share DOUBLE, n_source_known_K BIGINT, non_pool_share DOUBLE,
  Z1_offset_game1_pool INTEGER, Z_mean_offset_pool DOUBLE, modal_tc VARCHAR,
  rating_after_K INTEGER, S_K_plus_{SK} INTEGER, n_diff_missing_K BIGINT, n_plies_known_K BIGINT,
  n_short_losses_K BIGINT, rc_flag BOOLEAN, rc_flag_alt BOOLEAN, rc_flag_strict BOOLEAN, sandbag_flag BOOLEAN,
  ts_game_K TIMESTAMP
);
CREATE OR REPLACE TABLE games_seq (
  cohort_month VARCHAR, player VARCHAR, idx BIGINT, raw_idx BIGINT, game_id VARCHAR, ts TIMESTAMP,
  colour VARCHAR, opp VARCHAR, elo INTEGER, opp_elo INTEGER, diff INTEGER, rating_after INTEGER,
  score DOUBLE, result VARCHAR, termination VARCHAR, event_kind VARCHAR, tc_base INTEGER,
  tc_inc INTEGER, plies INTEGER, chain_gap INTEGER, ts_tie BOOLEAN
);
CREATE OR REPLACE TABLE diag_chain (
  cohort_month VARCHAR, idx_capped BIGINT, games BIGINT, checkable BIGINT, chain_breaks BIGINT,
  ts_ties BIGINT, diff_missing BIGINT
);
CREATE OR REPLACE TABLE flow_raw (cohort_month VARCHAR, n_perf_players_M BIGINT, n_first_perf_in_M BIGINT);
"""


def sql_post(cfg) -> str:
    """Eligibility flags, flow counts and outcome-free diagnostics (all months)."""
    c, e = cfg["cohort"], cfg["exposure"]
    K, N = e["K_primary"], e["N_primary"]
    start_ok = "start_status = 'ok'" + (" OR start_status = 'no_diff'" if c["keep_missing_diff_first_game"] else "")
    not_bot = "NOT is_bot" if c["exclude_bot_accounts"] else "true"
    perf = c["perf"]
    start_r = int(c["start_rating"])
    p_reach = ", ".join(f"avg(b.reached_N{n}::INT) AS p_reach_N{n}" for n in e["N"])
    kept_note = " (missing diff kept)" if c["keep_missing_diff_first_game"] else ""
    return f"""
CREATE OR REPLACE TABLE accounts_flags AS
SELECT a.cohort_month, a.player,
       NOT a.seen_lookback AS e2_new_account,
       a.first_perf = '{perf}' AS e2b_first_game_is_perf,
       a.start_status IN ('ok', 'no_diff', 'fail') AS e3a_start_at_{start_r},
       ({start_ok}) AS e3b_start_check,
       ({not_bot}) AS e4_not_bot,
       a.player NOT IN (SELECT player FROM excluded_players) AS e4b_not_excluded,
       x.player IS NOT NULL AS e5a_reached_K{K},
       a.reached_N{N} AS e5b_reached_N{N},
       coalesce(NOT x.rc_flag, false) AS e6_not_reverse_causation,
       coalesce(x.sandbag_flag, false) AS e7_sandbag_flag
FROM accounts a
LEFT JOIN exposure x ON x.player = a.player AND x.cohort_month = a.cohort_month AND x.K = {K};

CREATE OR REPLACE TABLE flow AS
WITH f AS (SELECT * FROM accounts_flags),
steps AS (
  SELECT cohort_month,
    count(*) AS s1b,
    count(*) FILTER (WHERE e2_new_account) AS s2,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf) AS s2b,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf AND e3a_start_at_{start_r}) AS s3a,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf AND e3b_start_check) AS s3b,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf AND e3b_start_check AND e4_not_bot AND e4b_not_excluded) AS s4,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf AND e3b_start_check AND e4_not_bot AND e4b_not_excluded
                     AND e5a_reached_K{K}) AS s5a,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf AND e3b_start_check AND e4_not_bot AND e4b_not_excluded
                     AND e5b_reached_N{N}) AS s5b,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf AND e3b_start_check AND e4_not_bot AND e4b_not_excluded
                     AND e5b_reached_N{N} AND e6_not_reverse_causation) AS s6,
    count(*) FILTER (WHERE e2_new_account AND e2b_first_game_is_perf AND e3b_start_check AND e4_not_bot AND e4b_not_excluded
                     AND e5b_reached_N{N} AND e6_not_reverse_causation AND e7_sandbag_flag) AS s7
  FROM f GROUP BY cohort_month
)
SELECT cohort_month, step, label, n FROM (
  SELECT cohort_month, 1 AS step, 'played >= 1 completed rated {perf} game in M' AS label, n_perf_players_M AS n FROM flow_raw
  UNION ALL SELECT cohort_month, 2, 'first {perf} game observed falls in M (no {perf} in lookback)', s1b FROM steps
  UNION ALL SELECT cohort_month, 3, 'step 2: no rated game in any perf in lookback (new account)', s2 FROM steps
  UNION ALL SELECT cohort_month, 4, 'step 2: first observed completed game is {perf}', s2b FROM steps
  UNION ALL SELECT cohort_month, 5, 'step 3a: first {perf} game pre-game rating = {start_r}', s3a FROM steps
  UNION ALL SELECT cohort_month, 6, 'step 3b: first-game RatingDiff consistent with RD 500{kept_note}', s3b FROM steps
  UNION ALL SELECT cohort_month, 7, 'step 4: not a BOT account (and not in the excluded-names list)', s4 FROM steps
  UNION ALL SELECT cohort_month, 8, 'step 5a: >= K={K} {perf} games by deadline (exposure defined)', s5a FROM steps
  UNION ALL SELECT cohort_month, 9, 'step 5b: >= N={N} {perf} games by deadline', s5b FROM steps
  UNION ALL SELECT cohort_month, 10, 'step 6: not reverse-causation flagged (primary cohort)', s6 FROM steps
  UNION ALL SELECT cohort_month, 11, 'step 7: of which sandbagging-screen flagged (kept)', s7 FROM steps
)
ORDER BY cohort_month, step;

-- primary analysis set
CREATE OR REPLACE VIEW primary_cohort AS
SELECT a.*, x.* EXCLUDE (cohort_month, player)
FROM accounts a
JOIN accounts_flags f USING (cohort_month, player)
JOIN exposure x ON x.player = a.player AND x.cohort_month = a.cohort_month AND x.K = {K}
WHERE f.e2_new_account AND f.e2b_first_game_is_perf AND f.e3b_start_check AND f.e4_not_bot AND f.e4b_not_excluded
  AND f.e5b_reached_N{N} AND f.e6_not_reverse_causation;

-- accounts passing steps 2-4 (the base for survival and decay diagnostics)
CREATE OR REPLACE TEMP VIEW base AS
SELECT a.* FROM accounts a JOIN accounts_flags f USING (cohort_month, player)
WHERE f.e2_new_account AND f.e2b_first_game_is_perf AND f.e3b_start_check AND f.e4_not_bot AND f.e4b_not_excluded;

-- |RatingDiff| decay by game index (choice of K, plan §4)
CREATE OR REPLACE TABLE diag_diff_decay AS
SELECT g.cohort_month, g.idx, count(*) AS games, count(g.diff) AS with_diff,
       quantile_cont(abs(g.diff), 0.5) AS median_abs_diff,
       quantile_cont(abs(g.diff), 0.9) AS p90_abs_diff,
       avg(g.rating_after - 1500) AS mean_rating_change_from_1500
FROM games_seq g JOIN base b USING (cohort_month, player)
GROUP BY ALL ORDER BY g.cohort_month, g.idx;

-- survival to N by primary exposure and rating after game K (plan §9 "Selection on N")
CREATE OR REPLACE TABLE diag_survival AS
SELECT b.cohort_month, x.K,
       CASE WHEN x.A_points_dropped <= x.K / 3.0 THEN 'A low (<= K/3)'
            WHEN x.A_points_dropped <= 2 * x.K / 3.0 THEN 'A mid'
            ELSE 'A high (> 2K/3)' END AS A_band,
       CASE WHEN x.rating_after_K < 1200 THEN '<1200' WHEN x.rating_after_K < 1500 THEN '1200-1499'
            ELSE '>=1500' END AS rating_K_band,
       count(*) AS accounts,
       {p_reach}
FROM base b JOIN exposure x USING (cohort_month, player)
GROUP BY ALL ORDER BY ALL;

-- pairing-offset balance by start time (plan §7 step 1, descriptive)
CREATE OR REPLACE TABLE diag_balance AS
SELECT b.cohort_month, (b.g1_hour_utc // 4) * 4 AS hour_block_utc, b.g1_isodow >= 6 AS weekend,
       count(*) AS accounts, avg(x.Z1_offset_game1) AS mean_Z1, stddev_samp(x.Z1_offset_game1) AS sd_Z1,
       count(x.Z1_offset_game1_pool) AS n_pool_game1, avg(x.Z1_offset_game1_pool) AS mean_Z1_pool,
       stddev_samp(x.Z1_offset_game1_pool) AS sd_Z1_pool,
       avg(x.Z_mean_offset) AS mean_Z
FROM base b JOIN exposure x USING (cohort_month, player)
WHERE x.K = {K}
GROUP BY ALL ORDER BY ALL;
"""


TABLES = ["accounts", "accounts_flags", "exposure", "games_seq", "flow", "primary_cohort",
          "diag_chain", "diag_diff_decay", "diag_survival", "diag_balance"]


def build(cfg: dict, config_path: str | None = None, out_dir: Path | None = None) -> dict:
    import duckdb

    d = cfg["data"]
    out = Path(out_dir or d["out_dir"])
    out.mkdir(parents=True, exist_ok=True)
    db_path = out / "study1.duckdb"
    if db_path.exists():
        db_path.unlink()
    games_root = Path(d["games_root"])
    need = months_needed(cfg)
    all_months = sorted({m for ms in need.values() for m in ms})
    files, missing, inputs = [], [], {}
    for m in all_months:
        f = games_root / f"month={m}" / "games.parquet"
        if f.exists():
            files.append(str(f))
            man = f.parent / "manifest.json"
            if man.exists():
                import json
                mj = json.loads(man.read_text())
                inputs[m] = {k: mj["source"].get(k) for k in
                             ("file", "url", "complete_file", "sha256_of_bytes_read", "sha256_published",
                              "sha256_verified", "compressed_bytes_read")}
                inputs[m]["rows"] = mj.get("rows")
                inputs[m]["extract_git"] = mj["run"]["git"]
            else:
                inputs[m] = {"manifest": None}
        else:
            missing.append(m)
    if missing and not d.get("allow_missing_months", False):
        sys.exit(f"missing stage-1 months under {games_root}: {missing}. Extract them first, "
                 f"or set data.allow_missing_months = true for a smoke test.")
    if not files:
        sys.exit("no input months found")
    incomplete = [m for m, v in inputs.items() if v.get("complete_file") is False]

    t0 = time.time()
    con = duckdb.connect(str(db_path))
    tmp = Path(d.get("temp_dir", "data/tmp/duckdb"))
    tmp.mkdir(parents=True, exist_ok=True)
    con.execute(f"SET memory_limit = '{d.get('duckdb_memory_limit', '8GB')}'")
    con.execute(f"SET threads = {int(d.get('duckdb_threads', 4))}")
    con.execute(f"SET temp_directory = '{tmp}'")
    con.execute("SET preserve_insertion_order = false")
    e = cfg["exposure"]
    s_cols = ", ".join(f"S{n} INTEGER, reached_N{n} BOOLEAN" for n in e["N"])
    con.execute(SQL_CREATE.replace("{S_COLS}", s_cols).replace("{SK}", str(int(e["settled_offset"]))))
    con.execute(sql_sides(files))
    # optional inputs: names to exclude (plan §3.3), API game sources (plan §5, §7)
    extra = {}
    xf = d.get("exclude_players_file") or ""
    if xf and Path(xf).exists():
        names = sorted({ln.strip().lower() for ln in Path(xf).read_text().splitlines() if ln.strip()})
        extra["exclude_players_file"] = {"path": xf, "sha256": common.sha256_file(Path(xf)), "names": len(names)}
    else:
        names = []
        extra["exclude_players_file"] = {"path": xf or None, "found": False}
    con.execute("CREATE OR REPLACE TABLE excluded_players (player VARCHAR)")
    if names:
        con.executemany("INSERT INTO excluded_players VALUES (?)", [(n,) for n in names])
    gsf = d.get("game_sources") or ""
    if gsf and Path(gsf).exists():
        con.execute(f"CREATE OR REPLACE TABLE game_sources AS SELECT DISTINCT game_id, source "
                    f"FROM read_parquet('{gsf}')")
        extra["game_sources"] = {"path": gsf, "sha256": common.sha256_file(Path(gsf)),
                                 "rows": con.execute("SELECT count(*) FROM game_sources").fetchone()[0]}
    else:
        con.execute("CREATE OR REPLACE TABLE game_sources (game_id VARCHAR, source VARCHAR)")
        extra["game_sources"] = {"path": gsf or None, "found": False}
    timings = {}
    for M in cfg["cohort"]["months"]:
        t = time.time()
        con.execute(sql_month(cfg, M))
        timings[M] = round(time.time() - t, 1)
    con.execute(sql_post(cfg))
    con.execute("DROP VIEW IF EXISTS sides; DROP VIEW IF EXISTS games;")
    for tname in TABLES:
        con.execute(f"COPY {tname} TO '{out / (tname + '.parquet')}' (FORMAT parquet, COMPRESSION zstd)")
    counts = {t: con.execute(f"SELECT count(*) FROM {t}").fetchone()[0] for t in TABLES}
    from . import report
    rep = report.render(con, cfg, inputs, missing, incomplete)
    con.close()
    (out / "report.md").write_text(rep)
    manifest = {
        "stage": "cohort+exposure",
        "config_path": config_path,
        "config": cfg,
        "months_needed": need,
        "inputs": inputs,
        "missing_months": missing,
        "incomplete_inputs": incomplete,
        "optional_inputs": extra,
        "outputs": {"duckdb": str(db_path), "tables": counts, "report": str(out / "report.md")},
        "outcome_data_read": False,
        "run": {"finished_utc": common.now_utc(), "elapsed_s": round(time.time() - t0, 1),
                "per_month_s": timings, "argv": sys.argv, "git": common.git_state()},
        "versions": common.versions(),
    }
    common.write_json(out / "manifest.json", manifest)
    return manifest


def main(argv=None):
    p = argparse.ArgumentParser(prog="python -m fairplay cohort", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--config", default="pipeline/config/study1.toml")
    p.add_argument("--out-dir", type=Path, help="override [data].out_dir")
    p.add_argument("--games-root", help="override [data].games_root")
    p.add_argument("--months", help="override [cohort].months, comma-separated")
    p.add_argument("--allow-missing-months", action="store_true")
    a = p.parse_args(argv)
    ov = {}
    if a.games_root:
        ov["data.games_root"] = a.games_root
    if a.months:
        ov["cohort.months"] = a.months.split(",")
    if a.allow_missing_months:
        ov["data.allow_missing_months"] = True
    cfg = load_config(Path(a.config), ov)
    m = build(cfg, a.config, a.out_dir)
    print(f"wrote {m['outputs']['duckdb']} ({m['run']['elapsed_s']} s); report: {m['outputs']['report']}",
          file=sys.stderr)


if __name__ == "__main__":
    main()
