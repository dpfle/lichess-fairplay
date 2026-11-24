-- WRANGLE. Study 2 (retention) analysis tables. Plan: studies/retention/analysis_plan.md (§3, §4, §7, §8.1).
--
-- Run by R/01_wrangle.R (and by tests/test_wrangle.py on synthetic data). The dollar-brace placeholders are
-- substituted before execution:
--   ${games_glob}      stage-1 Parquet, e.g. data/games/month=*/games.parquet
--   ${tau}             end of follow-up, e.g. 2025-08-01 00:00:00 (start of the month after the last dump)
--   ${K}               primary K, used for the mirror and flow (10); ret_landmark keeps every K
--   ${landmark_days}   keep landmark rows with game K within this many days of game 1 (21, so the
--                      S6 limits 7/14/21 can be applied in R; primary 14 is applied in R)
--   ${mirror_N}        Study 1 mirror (S8): N (primary 20)
--   ${mirror_days}     game N within this many days (primary 30)
--   ${jmax}            person-game rows for games 1..jmax (primary 15, the games with API sources)
-- The Study 1 database must be attached read-only as s1. Nothing here reads the users API or any
-- ban flag. Only new tables in the current (retention) database are written.

-- ---------------------------------------------------------------- base cohort (plan §3.1)
CREATE OR REPLACE TABLE ret_base AS
SELECT a.cohort_month, a.player, a.g1_ts AS t1, a.g1_elo, a.g1_opp_elo,
       a.g1_opp_elo - 1500 AS z1,
       1.0 - a.g1_score AS d1,
       a.g1_colour, a.g1_tc_base, a.g1_tc_inc, a.g1_event_kind,
       a.g1_hour_utc, a.g1_isodow, a.start_status, a.n_games,
       g.game_id AS g1_game_id, gs.source AS g1_source
FROM s1.accounts a
JOIN s1.accounts_flags f USING (cohort_month, player)
LEFT JOIN s1.games_seq g ON g.cohort_month = a.cohort_month AND g.player = a.player AND g.idx = 1
LEFT JOIN (SELECT DISTINCT game_id, source FROM s1.game_sources) gs ON gs.game_id = g.game_id
WHERE f.e2_new_account AND f.e2b_first_game_is_perf AND f.e3b_start_check
  AND f.e4_not_bot AND f.e4b_not_excluded
  AND a.g1_ts IS NOT NULL;

-- ---------------------------------------------------------------- activity after game 1 (plan §4)
-- Completed rated standard games in any speed, vs anyone, strictly after t1 and before tau.
CREATE OR REPLACE TEMP VIEW g_all AS
SELECT ts, perf, white, black, result
FROM read_parquet('${games_glob}', hive_partitioning = true, union_by_name = true)
WHERE result IN ('1-0', '0-1', '1/2-1/2') AND ts < TIMESTAMP '${tau}';

CREATE OR REPLACE TABLE ret_act AS
WITH s AS (
  SELECT white AS player, ts, perf FROM g_all
  UNION ALL
  SELECT black AS player, ts, perf FROM g_all
)
SELECT b.player, s.ts, s.perf
FROM s JOIN ret_base b ON b.player = s.player
WHERE s.ts > b.t1;

-- ---------------------------------------------------------------- account-level outcomes
CREATE OR REPLACE TEMP TABLE out_win AS
SELECT b.player,
  count(*) FILTER (WHERE a.ts <= b.t1 + INTERVAL 7 DAY) > 0 AS y7_any,
  count(*) FILTER (WHERE a.ts >= b.t1 + INTERVAL 30 DAY AND a.ts < b.t1 + INTERVAL 60 DAY) > 0 AS y30_any,
  count(*) FILTER (WHERE a.ts >= b.t1 + INTERVAL 30 DAY AND a.ts < b.t1 + INTERVAL 60 DAY
                   AND a.perf = 'Rapid') > 0 AS y30r_any,
  count(*) FILTER (WHERE a.ts >= b.t1 + INTERVAL 60 DAY AND a.ts < b.t1 + INTERVAL 90 DAY) > 0 AS y60_any,
  count(*) FILTER (WHERE a.ts >= b.t1 + INTERVAL 90 DAY AND a.ts < b.t1 + INTERVAL 120 DAY) > 0 AS y90_any,
  count(*) FILTER (WHERE a.ts < b.t1 + INTERVAL 60 DAY) AS g60_n,
  count(a.ts) AS n_after
FROM ret_base b LEFT JOIN ret_act a USING (player)
GROUP BY b.player;

-- time to first 30-day lapse (plan §0, T): the first game (game 1 included) followed by more
-- than 30 days without a rated game; confirmable only if ts + 30 d <= tau.
CREATE OR REPLACE TEMP TABLE timeline AS
SELECT player, ts, lead(ts) OVER (PARTITION BY player ORDER BY ts) AS next_ts
FROM (SELECT player, t1 AS ts FROM ret_base UNION ALL SELECT player, ts FROM ret_act);

CREATE OR REPLACE TEMP TABLE lapse AS
SELECT player, min(ts) AS lapse_ts
FROM timeline
WHERE (next_ts IS NULL AND ts + INTERVAL 30 DAY <= TIMESTAMP '${tau}')
   OR (next_ts IS NOT NULL AND next_ts > ts + INTERVAL 30 DAY)
GROUP BY player;

CREATE OR REPLACE TABLE ret_accounts AS
SELECT b.*,
  -- a window's outcome is defined only if the whole window ends by tau (plan §3.3)
  CASE WHEN b.t1 + INTERVAL 7 DAY   <= TIMESTAMP '${tau}' THEN o.y7_any::INT END  AS y7,
  CASE WHEN b.t1 + INTERVAL 60 DAY  <= TIMESTAMP '${tau}' THEN o.y30_any::INT END AS y30,
  CASE WHEN b.t1 + INTERVAL 60 DAY  <= TIMESTAMP '${tau}' THEN o.y30r_any::INT END AS y30_rapid,
  CASE WHEN b.t1 + INTERVAL 90 DAY  <= TIMESTAMP '${tau}' THEN o.y60_any::INT END AS y60,
  CASE WHEN b.t1 + INTERVAL 120 DAY <= TIMESTAMP '${tau}' THEN o.y90_any::INT END AS y90,
  CASE WHEN b.t1 + INTERVAL 60 DAY  <= TIMESTAMP '${tau}' THEN o.g60_n END        AS g60,
  o.n_after,
  CASE WHEN l.lapse_ts IS NOT NULL THEN 1 ELSE 0 END AS lapse_event,
  epoch(coalesce(l.lapse_ts, TIMESTAMP '${tau}' - INTERVAL 30 DAY) - b.t1) / 86400.0 AS lapse_days,
  -- calendar week of game 1 (design covariate W)
  strftime(date_trunc('week', b.t1), '%Y-%m-%d') AS g1_week
FROM ret_base b
JOIN out_win o USING (player)
LEFT JOIN lapse l USING (player);

-- ---------------------------------------------------------------- landmark set (plan §3.1, §7)
CREATE OR REPLACE TABLE ret_landmark AS
SELECT r.*, x.K,
       x.A_points_dropped AS A, x.A_expected_minus_actual, x.A_losses,
       x.rating_after_K AS R_K, x.Z_mean_offset_pool AS z_pool, x.Z_mean_offset AS z_all,
       x.arena_share, x.swiss_share, x.non_pool_share, x.modal_tc,
       x.rc_flag, x.sandbag_flag, x.ts_game_K,
       epoch(x.ts_game_K - r.t1) / 86400.0 AS days_to_K
FROM ret_accounts r
JOIN s1.exposure x ON x.cohort_month = r.cohort_month AND x.player = r.player
WHERE x.ts_game_K <= r.t1 + INTERVAL ${landmark_days} DAY;

-- Study 1 mirror (S8): settled rating S_N, game N within mirror_days of game 1
CREATE OR REPLACE TABLE ret_mirror AS
SELECT l.*, g.rating_after AS S_N, epoch(g.ts - l.t1) / 86400.0 AS days_to_N
FROM ret_landmark l
JOIN s1.games_seq g ON g.cohort_month = l.cohort_month AND g.player = l.player AND g.idx = ${mirror_N}
WHERE l.K = ${K} AND g.ts <= l.t1 + INTERVAL ${mirror_days} DAY;

-- ---------------------------------------------------------------- person-game rows (plan §8.1)
-- Q = 1 if no rated game in any speed within 30 days after game j; defined if ts + 30 d <= tau.
CREATE OR REPLACE TEMP TABLE pg AS
SELECT g.cohort_month, g.player, g.idx AS j, g.game_id, g.ts, g.elo, g.opp_elo,
       g.opp_elo - g.elo AS z_j, 1.0 - g.score AS d_j, g.event_kind, gs.source
FROM s1.games_seq g
JOIN ret_base b ON b.cohort_month = g.cohort_month AND b.player = g.player
LEFT JOIN (SELECT DISTINCT game_id, source FROM s1.game_sources) gs ON gs.game_id = g.game_id
WHERE g.idx <= ${jmax};

CREATE OR REPLACE TABLE ret_games AS
SELECT p.*, a.ts AS next_ts,
       CASE WHEN p.ts + INTERVAL 30 DAY <= TIMESTAMP '${tau}'
            THEN (a.ts IS NULL OR a.ts > p.ts + INTERVAL 30 DAY)::INT END AS q
FROM pg p
ASOF LEFT JOIN ret_act a ON a.player = p.player AND a.ts > p.ts;

-- ---------------------------------------------------------------- flow counts (outcome-free)
CREATE OR REPLACE TABLE ret_flow AS
SELECT cohort_month, 1 AS step, 'base cohort B (Study 1 steps 1-4)' AS label, count(*) AS n FROM ret_base GROUP BY ALL
UNION ALL SELECT cohort_month, 2, 'P: game 1 source = pool', count(*) FROM ret_base WHERE g1_source = 'pool' GROUP BY ALL
UNION ALL SELECT cohort_month, 3, 'game 1 source unknown (sources not pulled?)', count(*) FROM ret_base WHERE g1_source IS NULL GROUP BY ALL
UNION ALL SELECT cohort_month, 4, 'L: reached K=${K} within ${landmark_days} days', count(*) FROM ret_landmark WHERE K = ${K} GROUP BY ALL
UNION ALL SELECT cohort_month, 5, 'L: of which not reverse-causation flagged', count(*) FROM ret_landmark WHERE K = ${K} AND NOT rc_flag GROUP BY ALL
UNION ALL SELECT cohort_month, 6, 'mirror: reached N within mirror days', count(*) FROM ret_mirror GROUP BY ALL
ORDER BY cohort_month, step;
