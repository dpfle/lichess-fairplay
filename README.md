# Lichess fair-play research

| Path | What |
|---|---|
| [`docs/analysis_plan.md`](docs/analysis_plan.md) | Study 1 pre-registered analysis plan (v1.0, frozen) |
| [`docs/data_facts.md`](docs/data_facts.md) | Verified facts about the dumps, the users API and the rating system |
| [`docs/landscape.md`](docs/landscape.md) | Research landscape for Lichess fair play |
| [`docs/prevention_valuation.md`](docs/prevention_valuation.md) | Why prevention vs detection matters, with sourced figures ([`R/prevention_calculator.R`](R/prevention_calculator.R)) |
| [`docs/plan_checks.md`](docs/plan_checks.md) | Outcome-free live checks of the open analysis-plan decisions ([`tools/plan_checks/`](tools/plan_checks/)) |
| [`pipeline/`](pipeline/README.md) | Study 1 stages 1-3: PGN header extraction, new-account cohort, early-adversity exposure (outcome-free) |
| [`panel/`](panel/README.md) | Ban-status panel: scheduled snapshots of ToS/closed status, interval-censored flag times (design: [`docs/ban_panel.md`](docs/ban_panel.md)) |
| [`tools/verify_facts.py`](tools/verify_facts.py) | Small live checks of dump format and API response shape |
| [`tools/engine_ranks.py`](tools/engine_ranks.py) | Per-move Stockfish MultiPV rank and centipawn loss for a focal player and their opponents (basis for the plan's engine-proxy substudy, §11) |
