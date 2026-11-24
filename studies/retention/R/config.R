# WRANGLE (config). Configuration for Study 2 (retention). Paths are relative to the repo root; run the scripts from there.
# Plan: studies/retention/analysis_plan.md. Edit here, not in the scripts.
cfg <- list(
  study1_db = "data/study1/cohort_2025-03_05/study1.duckdb",  # written by `python -m fairplay cohort` (pass 2)
  games_root = "data/games",                                  # stage-1 Parquet: month=YYYY-MM/games.parquet
  out_dir = "data/retention/cohort_2025-03_05",
  K = 10,                    # landmark K (plan §7)
  landmark_days = 14,        # primary landmark limit (RD4)
  landmark_days_max = 21,    # kept in the table for S6
  mirror_N = 20, mirror_days = 30,   # S8
  jmax = 15,                 # person-game rows: games with API sources (plan §8.1)
  study1_status = "",        # S2 only: CSV with columns player,status from Study 1's outcome pull
  duckdb_memory_limit = "10GB", duckdb_threads = 4, temp_dir = "data/tmp/duckdb"
)
