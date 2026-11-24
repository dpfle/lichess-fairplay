# Lichess fair-play research

Stages: **WRANGLE** = data processing (outcome-free unless marked), **DESCRIBE** = descriptive summaries,
**INFER** = models and estimation ([`R/study1/`](R/study1/README.md); built and checked on simulated data only, it runs after the outcome pull in the [plan](docs/analysis_plan.md)). Run order: [`pipeline/README.md`](pipeline/README.md).

| Path | Stage | What |
|---|---|---|
| [`docs/analysis_plan.md`](docs/analysis_plan.md) | spec for all stages | Study 1 pre-registered analysis plan (v1.0, frozen) |
| [`studies/retention/`](studies/retention/README.md) | spec + WRANGLE, DESCRIBE, INFER | Study 2: does early adversity reduce retention? Pre-registered plan ([`analysis_plan.md`](studies/retention/analysis_plan.md)) and its R/DuckDB code |
| [`studies/precision/`](studies/precision/README.md) | spec (simulation, no outcomes) | Study 1 precision analysis: why a three-month cohort is enough, and how many heterogeneity cells it supports (plan §3.3, §8.6) |
| [`docs/data_facts.md`](docs/data_facts.md) | WRANGLE (reference) | Verified facts about the dumps, the users API and the rating system |
| [`docs/landscape.md`](docs/landscape.md) | none (background) | Research landscape for Lichess fair play |
| [`docs/prevention_valuation.md`](docs/prevention_valuation.md) | none (background) | Why prevention vs detection matters, with sourced figures ([`R/prevention_calculator.R`](R/prevention_calculator.R)) |
| [`docs/plan_checks.md`](docs/plan_checks.md) | DESCRIBE | Outcome-free live checks of the open analysis-plan decisions ([`tools/plan_checks/`](tools/plan_checks/)) |
| [`pipeline/`](pipeline/README.md) | WRANGLE, DESCRIBE (report.md) | Study 1 steps 1-3: PGN header extraction, new-account cohort, early-adversity exposure (outcome-free) |
| [`R/study1/`](R/study1/README.md) | INFER | Study 1 models, R1-R11 robustness, §7 natural experiment and §10 detection-bias analysis in R; sim check with known truth ([`sim_check.md`](R/study1/sim_check.md)) |
| [`panel/`](panel/README.md) | WRANGLE (outcome data) | Ban-status panel: scheduled snapshots of ToS/closed status, interval-censored flag times (design: [`docs/ban_panel.md`](docs/ban_panel.md)) |
| [`studies/round_numbers/`](studies/round_numbers/README.md) | DESCRIBE | Side study: players stop ~14% more often right after their rating crosses a multiple of 100 (dumps only, no outcomes) |
| [`tools/verify_facts.py`](tools/verify_facts.py) | DESCRIBE | Small live checks of dump format and API response shape |
| [`tools/engine_ranks.py`](tools/engine_ranks.py) | WRANGLE (+ DESCRIBE summary) | Per-move Stockfish rank among the top 5 lines and eval distance from the best move (centipawns and expected score), at a fixed node budget, for a focal player and their opponents (the plan's engine-proxy substudy, §11; settings in [`docs/engine_settings.md`](docs/engine_settings.md), budget check [`tools/engine_calibrate.py`](tools/engine_calibrate.py)) |
| [`studies/self_report_start/`](studies/self_report_start/README.md) | INFER (simulation), DESCRIBE (calibration) | Follow-up Study E: how much early adversity a Chess.com-style self-reported start would remove, calibrated on outcome-free 2025-06 data; feeds `R/prevention_calculator.R` |
| [`paper/`](paper/README.md) | REPORT | The write-up: one LaTeX paper for the thesis, with every result exported from the study outputs by `paper/R/export_results.R` (placeholders until the INFER runs exist) |

**AI assistance.** David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content.
