-- Stage: DESCRIBE (prep). Round-number side study. Outcome-free: no ban or API data.
--
-- Input : one headers-only Parquet slice written by `python -m fairplay extract`.
-- Output: one row per (player, rated game) with the player's pre-game rating, rating
--         change, result and the gap to that player's next game of any speed.
--
-- `${PARQUET}`, `${OUT}` and `${PLAYER_FILTER}` are replaced textually by run_prep.py.
-- Everything else is plain DuckDB SQL, so it also runs from R via DBI + duckdb.

-- 1. Long format: one row per player per game. Correspondence is dropped because those
--    games start asynchronously and say nothing about whether someone keeps playing.
CREATE OR REPLACE TEMP TABLE pg AS
WITH g AS (
  SELECT * FROM read_parquet('${PARQUET}') WHERE perf <> 'Correspondence'
)
SELECT game_id, file_seq, ts, perf, event_kind, tc_base, tc_inc,
       white AS player, white_elo AS pre, white_diff AS diff, white_title AS title,
       black_title AS opp_title, black_elo AS opp_pre,
       CASE result WHEN '1-0' THEN 1.0 WHEN '0-1' THEN 0.0 WHEN '1/2-1/2' THEN 0.5 END AS score
FROM g
UNION ALL
SELECT game_id, file_seq, ts, perf, event_kind, tc_base, tc_inc,
       black, black_elo, black_diff, black_title,
       white_title, white_elo,
       CASE result WHEN '1-0' THEN 0.0 WHEN '0-1' THEN 1.0 WHEN '1/2-1/2' THEN 0.5 END
FROM g;

-- 2. Each player's next game (any speed, any event) and next game in the same speed.
--    Dumps are not strictly time-ordered, so order by start time, then file position.
CREATE OR REPLACE TEMP TABLE nx AS
SELECT *,
       lead(ts)  OVER (PARTITION BY player ORDER BY ts, file_seq)       AS next_ts,
       lead(pre) OVER (PARTITION BY player, perf ORDER BY ts, file_seq) AS next_pre_same_perf
FROM pg
WHERE ${PLAYER_FILTER};   -- TRUE, or a hash-based player subsample (keeps all of a player's games)

-- 3. The slice's effective end. A byte-capped slice has a ragged tail (late async
--    batches), so use the 99.9th percentile of start times rather than the maximum.
CREATE OR REPLACE TEMP TABLE t_end AS
SELECT quantile_cont(epoch(ts), 0.999) AS t_end FROM pg;

-- 4. Analysis rows: the four standard speeds, a rating update happened, no BOT on
--    either side. est_dur is a generous game length, 2 * (base + 40 * increment).
COPY (
  SELECT hash(player)                                        AS pid,
         CASE perf WHEN 'Bullet' THEN 1 WHEN 'Blitz' THEN 2
                   WHEN 'Rapid' THEN 3 WHEN 'Classical' THEN 4 END AS perf,
         CASE event_kind WHEN 'game' THEN 1 WHEN 'tournament' THEN 2
                         WHEN 'swiss' THEN 3 ELSE 9 END       AS kind,
         pre, diff, score, opp_pre,
         2 * (tc_base + 40 * tc_inc)                         AS est_dur,
         CAST(epoch(next_ts) - epoch(ts) AS INTEGER)         AS gap_s,
         CAST((SELECT t_end FROM t_end) - epoch(ts) AS INTEGER) AS to_end_s,
         CASE WHEN next_pre_same_perf IS NULL THEN NULL
              ELSE (next_pre_same_perf = pre + diff)::INTEGER END AS cons,
         CAST(hour(ts) AS INTEGER)                           AS hour_utc
  FROM nx
  WHERE perf IN ('Bullet', 'Blitz', 'Rapid', 'Classical')
    AND diff IS NOT NULL AND pre IS NOT NULL AND score IS NOT NULL
    AND coalesce(title, '') <> 'BOT' AND coalesce(opp_title, '') <> 'BOT'
) TO '${OUT}' (FORMAT csv, HEADER true);
