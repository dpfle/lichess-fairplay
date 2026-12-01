# studies/retention/: Study 2, early adversity and retention

**Stage map.** Plan: [`analysis_plan.md`](analysis_plan.md) (pre-registration, tag `retention-prereg-v1.0`).
Does a rough start on a new account (the fixed 1500 start) make players stop playing? The primary
design uses Lichess's own randomised pairing rating as a natural experiment on the strength of a
new player's first opponent (plan §6). Study 1's exposure $A$ enters through a landmark at game 10 (plan §7).

| Order | Command (from the repo root) | File | Stage | Writes (under `data/retention/cohort_2025-03_05/`) |
|---|---|---|---|---|
| 1 | `Rscript studies/retention/R/01_wrangle.R` | `R/01_wrangle.R` + `sql/wrangle.sql` | WRANGLE | `retention.duckdb`, `ret_*.parquet`, `manifest_wrangle.json` |
| 2 | `Rscript studies/retention/R/02_describe.R` | `R/02_describe.R` | DESCRIBE | `describe_outcome_free.md`; after the tag also `describe_outcomes.md` |
| 3 | `Rscript studies/retention/R/03_infer.R` | `R/03_infer.R` | INFER | `results/`: `estimates.csv`, `results.md`, two spec-curve PNGs, `sessionInfo.txt`, `manifest_infer.json` |

Library code: `R/retention_lib.R` (estimators: OLS/2SLS with HC2, clustered CR1, logit AME, mixture
check, E-value) and `R/retention_run.R` (which model goes with which plan section). Config: `R/config.R`.

**Blinding (plan §11).** Step 1 computes outcome columns but never summarises them. Step 2's
outcome-free file can be read before the tag. Outcome descriptives and every model refuse to run
unless the tag `retention-prereg-v1.0` exists in your local clone.

## Handoff for David (Debian)

Inputs are the Study 1 outputs you are already producing; nothing in `pipeline/` changed.

```bash
cd ~/git/lichess-fairplay
git switch main && git pull

# 0. Freeze the plan (once). The tag covers the plan and this code.
git tag -a retention-prereg-v1.0 <merge-commit> -m "Study 2 retention plan v1.0"
git push origin retention-prereg-v1.0

# R packages (CRAN): DBI, duckdb, jsonlite, dplyr, sandwich, survival, testthat, readr
Rscript -e 'install.packages(c("DBI","duckdb","jsonlite","dplyr","sandwich","survival","testthat","readr"))'

# 1. Tests: simulated data (~15 s), then SQL + end-to-end on the pipeline's synthetic world (~10 s)
Rscript studies/retention/tests/test_sim.R
PYTHONPATH=pipeline python -m pytest -q studies/retention/tests

# 2. After Study 1's `cohort` pass 2 (game sources filled):
Rscript studies/retention/R/01_wrangle.R
Rscript studies/retention/R/02_describe.R
less data/retention/cohort_2025-03_05/describe_outcome_free.md   # check the first stage F and Z1 balance first

# 3. Only then:
Rscript studies/retention/R/03_infer.R
```

**Dumps.** Through 2025-07 (your current run) is enough for the primary outcome (active on days
30-60) for all three cohort months. Extracting **2025-08 and 2025-09** as well adds the 60- and 90-day
outcomes and the Study 1 mirror (S8) for every account; `01_wrangle.R` picks up whatever contiguous months are under
`data/games/` and sets the end of follow-up from the last one. As of 2026-12-01 they are not being
extracted (plan §13.2): the 60- and 90-day outcomes run on the accounts fully covered by 2025-07, and
if the two dumps are added later, those analyses are re-run as pre-specified whatever the 30-day result.

**S2 (bans as a competing exit)** waits for Study 1's outcome pull. Put a CSV with columns
`player,status` (`open_clean`, `open_tos`, `closed`, `not_returned`) at the path in
`cfg$study1_status` and re-run step 3.

## What was tested, and what was not

- `tests/test_wrangle.py`: every outcome definition (windows, censoring at the end of follow-up, speed
  switching, the first-lapse time, quitting after game j) checked against hand-worked values on a
  miniature database.
- `tests/test_sim.R`: the estimators recover known effects in simulated data: the reduced form, the
  IV (while a naive regression on the game-1 loss is shown to be confounded by skill), the logit
  AME, the untrusted-component mixture check, the test's size under the null, the landmark IV, and
  the game-by-game reduced form.
- `tests/test_end_to_end.py`: the unchanged pipeline builds a Study 1 database from its synthetic
  world, `wrangle.sql` runs on it, and every R runner runs on the result. This checks that the column
  names and types match between the SQL and R.
- **Not tested here:** the R `duckdb` connection code in `01_wrangle.R` and `load.R` (the cloud
  machine cannot install R's duckdb package), and runtime on full months. The SQL itself is the same
  file the tests run. Expect `01_wrangle.R` to take minutes: it reads every game in every month once,
  keeping only cohort players.
- No real-data slice was run: a slice covers only the first hours of a month, so it has no 30-day
  follow-up, and the synthetic end-to-end test checks the plumbing better.

**AI assistance.** David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content. The design choices made under David's delegation are listed in plan §12.
