"""Stage: WRANGLE (data collection; reads ban outcomes, blinded by default).

Derive interval-censored event times from the snapshot panel.

Notation: for each account the event time T lies in (L, R].
  L = last pull at which the account was seen in the "before" state
  R = first pull at which it was seen in the "after" state
  R is NULL for right-censored accounts (event not seen by the last pull).
  For left-censored accounts (already in the "after" state at the first pull),
  L is the account's createdAt when known, else NULL.

This maps directly onto survival::Surv(L, R, type = "interval2") in R
(convert times to days since a common origin, NA for NULL), and onto
icenReg::ic_sp / ic_par.

Outputs (Parquet, in derived_dir):
  transitions.parquet  every change of status between consecutive pulls
  events.parquet       one row per account with the interval for:
                         - tos     : first ToS flag, seen on an open account.
                                     Right-censored at the last pull where the
                                     account was open and unflagged, so closure
                                     acts as censoring (cause-specific hazard).
                         - closed  : first pull at which the account is closed.
                         - exit    : first departure from "open", with its type
                                     (tos / closed / missing), for competing-risk
                                     models. A closure seen without a prior flag
                                     may hide a flag (closed accounts never show
                                     tosViolation); exit_type = 'closed' means
                                     "closed, flag status unknown".
                       plus reversals (flag removed, account reopened) and the
                       rated game counts at L and R, which bound how many games
                       were played before the event.
"""

from __future__ import annotations

from pathlib import Path

import duckdb

GAMES_EXPR = "coalesce(bullet_games,0)+coalesce(blitz_games,0)+coalesce(rapid_games,0)+coalesce(classical_games,0)"

SQL = f"""
CREATE OR REPLACE TEMP VIEW snap AS
SELECT user_id, run_id, pulled_at, status, created_at, rapid_games,
       {GAMES_EXPR} AS games_total,
       row_number() OVER (PARTITION BY user_id ORDER BY pulled_at) AS k
FROM read_parquet(__FILES__, union_by_name = true);

CREATE OR REPLACE TEMP VIEW trans AS
SELECT * FROM (
  SELECT user_id,
         lag(status)      OVER w AS from_status,
         status                  AS to_status,
         lag(pulled_at)   OVER w AS t_left,
         pulled_at               AS t_right,
         lag(run_id)      OVER w AS run_left,
         run_id                  AS run_right,
         lag(games_total) OVER w AS games_total_left,
         games_total             AS games_total_right,
         lag(rapid_games) OVER w AS rapid_games_left,
         rapid_games             AS rapid_games_right
  FROM snap WINDOW w AS (PARTITION BY user_id ORDER BY pulled_at)
) WHERE from_status IS NOT NULL AND from_status <> to_status;

CREATE OR REPLACE TEMP VIEW base AS
SELECT user_id,
       min(pulled_at) AS first_pull,
       max(pulled_at) AS last_pull,
       count(*)       AS n_pulls,
       max(created_at) AS created_at,
       arg_min(status, pulled_at) AS status_first,
       arg_max(status, pulled_at) AS status_last,
       min(pulled_at) FILTER (WHERE status = 'tos')    AS tos_right,
       min(pulled_at) FILTER (WHERE status = 'closed') AS closed_right,
       min(pulled_at) FILTER (WHERE status <> 'open')  AS exit_right,
       max(pulled_at) FILTER (WHERE status = 'open')   AS last_open
FROM snap GROUP BY user_id;

CREATE OR REPLACE TEMP VIEW ev AS
SELECT b.*,
  -- ToS flag
  (SELECT max(s.pulled_at) FROM snap s WHERE s.user_id = b.user_id AND s.status = 'open'
     AND s.pulled_at < b.tos_right) AS tos_open_before,
  -- closure
  (SELECT max(s.pulled_at) FROM snap s WHERE s.user_id = b.user_id AND s.status IN ('open','tos')
     AND s.pulled_at < b.closed_right) AS closed_open_before,
  (SELECT arg_max(s.status, s.pulled_at) FROM snap s WHERE s.user_id = b.user_id
     AND s.pulled_at < b.closed_right) AS closed_prev_status,
  -- first exit from open
  (SELECT max(s.pulled_at) FROM snap s WHERE s.user_id = b.user_id AND s.status = 'open'
     AND s.pulled_at < b.exit_right) AS exit_open_before,
  (SELECT s.status FROM snap s WHERE s.user_id = b.user_id AND s.pulled_at = b.exit_right LIMIT 1)
     AS exit_type
FROM base b;

CREATE OR REPLACE TEMP VIEW events AS
SELECT e.user_id, e.created_at, e.first_pull, e.last_pull, e.n_pulls,
       e.status_first, e.status_last,
       -- tos ------------------------------------------------------------
       CASE WHEN e.tos_right IS NULL THEN e.last_open
            WHEN e.tos_open_before IS NULL THEN e.created_at
            ELSE e.tos_open_before END                                  AS tos_L,
       e.tos_right                                                      AS tos_R,
       CASE WHEN e.tos_right IS NULL THEN 'right'
            WHEN e.tos_open_before IS NULL THEN 'left'
            ELSE 'interval' END                                         AS tos_censoring,
       -- closed ---------------------------------------------------------
       CASE WHEN e.closed_right IS NULL THEN e.last_pull
            WHEN e.closed_open_before IS NULL THEN e.created_at
            ELSE e.closed_open_before END                               AS closed_L,
       e.closed_right                                                   AS closed_R,
       CASE WHEN e.closed_right IS NULL THEN 'right'
            WHEN e.closed_open_before IS NULL THEN 'left'
            ELSE 'interval' END                                         AS closed_censoring,
       e.closed_prev_status,
       -- first exit from open (competing risks) --------------------------
       CASE WHEN e.exit_right IS NULL THEN e.last_open
            WHEN e.exit_open_before IS NULL THEN e.created_at
            ELSE e.exit_open_before END                                 AS exit_L,
       e.exit_right                                                     AS exit_R,
       coalesce(e.exit_type, 'none')                                    AS exit_type,
       CASE WHEN e.exit_right IS NULL THEN 'right'
            WHEN e.exit_open_before IS NULL THEN 'left'
            ELSE 'interval' END                                         AS exit_censoring,
       -- reversals --------------------------------------------------------
       EXISTS (SELECT 1 FROM trans t WHERE t.user_id = e.user_id
               AND t.from_status = 'tos' AND t.to_status = 'open')       AS tos_cleared,
       EXISTS (SELECT 1 FROM trans t WHERE t.user_id = e.user_id
               AND t.from_status = 'closed' AND t.to_status IN ('open','tos')) AS reopened,
       -- game counts bracketing the first flag ----------------------------
       (SELECT s.games_total FROM snap s WHERE s.user_id = e.user_id
          AND s.pulled_at = e.tos_open_before LIMIT 1)                  AS tos_games_total_L,
       (SELECT s.games_total FROM snap s WHERE s.user_id = e.user_id
          AND s.pulled_at = e.tos_right LIMIT 1)                        AS tos_games_total_R,
       (SELECT s.rapid_games FROM snap s WHERE s.user_id = e.user_id
          AND s.pulled_at = e.tos_open_before LIMIT 1)                  AS tos_rapid_games_L,
       (SELECT s.rapid_games FROM snap s WHERE s.user_id = e.user_id
          AND s.pulled_at = e.tos_right LIMIT 1)                        AS tos_rapid_games_R
FROM ev e;
"""


def derive(snapshot_dir: Path, derived_dir: Path) -> dict[str, int]:
    files = sorted(str(f) for f in snapshot_dir.glob("run_*.parquet"))
    if not files:
        raise FileNotFoundError(f"no snapshots in {snapshot_dir}")
    derived_dir.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect()
    con.execute("SET TimeZone = 'UTC'")
    lit = "[" + ", ".join("'" + f.replace("'", "''") + "'" for f in files) + "]"
    for stmt in [s for s in SQL.split(";") if s.strip()]:
        con.execute(stmt.replace("__FILES__", lit))
    counts = {}
    for name, order in (("transitions", "user_id, t_right"), ("events", "user_id")):
        out = derived_dir / f"{name}.parquet"
        tmp = out.with_suffix(".tmp.parquet")
        con.execute(f"COPY (SELECT * FROM {'trans' if name == 'transitions' else 'events'} "
                    f"ORDER BY {order}) TO '{tmp}' (FORMAT parquet, COMPRESSION zstd)")
        tmp.replace(out)
        counts[name] = con.execute(f"SELECT count(*) FROM read_parquet('{out}')").fetchone()[0]
    counts["snapshot_files"] = len(files)
    return counts
