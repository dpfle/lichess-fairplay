#!/usr/bin/env bash
# Stage: WRANGLE -> DESCRIBE -> INFER (simulation). Run from the repo root:
#   bash studies/self_report_start/run_all.sh
# Steps 1-2 need network access to database.lichess.org and lichess.org
# (one /api/games/user call per sampled account, ~45 min). Skip them if
# data/selfreport/sequences.csv already exists.
set -euo pipefail
OUT=data/selfreport
S=studies/self_report_start
if [ ! -f "$OUT/sequences.csv" ]; then
  python3 -I $S/calib/pull_calibration.py --out $OUT --n 1200 --bytes 400000000
  python3 -I $S/calib/flatten_calibration.py $OUT
fi
Rscript $S/R/calibrate.R "$OUT/sequences.csv" 32      # ~10 min on 4 cores
Rscript $S/R/describe_retention.R "$OUT/sequences.csv"
Rscript $S/R/run_policies.R 100000 400 20000          # ~5 min on 4 cores
Rscript $S/R/link_valuation.R
