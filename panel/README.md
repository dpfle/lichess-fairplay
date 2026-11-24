# banpanel: repeated ban-status snapshots

> **Stage: WRANGLE (outcome data).** Collects ban outcomes; summaries stay blinded by default.

`banpanel` polls the Lichess users API for a fixed list of accounts on a schedule and
turns the snapshots into **interval-censored** times to a ToS flag and to account closure.
The API reports flags but no ban dates. Repeated pulls give bounds instead: last seen clean,
first seen flagged. The design argument (cadence, sample size, threats) is in
[`docs/ban_panel.md`](../docs/ban_panel.md).

## Contents

- [Install (Debian)](#install-debian)
- [Use](#use)
  - [Live smoke test (do this first)](#live-smoke-test-do-this-first)
  - [Blinding](#blinding)
- [Cron (recommended cadence: twice weekly, then weekly)](#cron-recommended-cadence-twice-weekly-then-weekly)
- [What gets written](#what-gets-written)
- [Reading it in R](#reading-it-in-r)

## Install (Debian)

```bash
cd ~/lichess-fairplay
python3 -m venv .venv                     # Python >= 3.11 (tomllib)
.venv/bin/pip install -r panel/requirements.txt
.venv/bin/python -m pytest -q panel/tests # 7 tests, uses a local fake server, no network
```

Create a personal API token at <https://lichess.org/account/oauth/token> **with no scopes
ticked**. A token raises the bulk-lookup budget about 2.5x. Keep it out of the repo:

```bash
mkdir -p ~/.config/lichess && chmod 700 ~/.config/lichess
printf '%s' 'lip_xxxxxxxx' > ~/.config/lichess/token && chmod 600 ~/.config/lichess/token
```

Then set `token_file = "~/.config/lichess/token"` in `panel/config.toml`, or export
`LICHESS_TOKEN`. Also put a contact in `user_agent`, because Lichess asks API clients for one.

## Use

All commands run from the repository root with `PYTHONPATH=panel`
(or `cd panel` first).

```bash
export PYTHONPATH=panel; PY=.venv/bin/python

# 1. seed the panel (immutable; a new label for every addition)
$PY -m banpanel seed data/panel/seed/candidates_2026-10.csv \
    --label 2026-10-rapid-new --note "lichess_db_standard_rated_2026-10, seed_from_pgn min-diff 100"

# 2. dry run: batches, pacing, expected duration. Sends no requests
$PY -m banpanel plan

# 3. take one snapshot (what cron runs)
$PY -m banpanel pull
#    if it stops (network, repeated 429s), resume the same run:
$PY -m banpanel pull --resume 20261127T090000Z

# 4. derive transitions and interval-censored events
$PY -m banpanel diff        # -> data/panel/derived/{events,transitions}.parquet

$PY -m banpanel status      # seeds and runs from the manifest; never shows outcomes
$PY -m banpanel rebuild     # regenerate snapshot Parquet from the raw cache
```

### Live smoke test (do this first)

Passed live on 2026-11-24 (Python 3.13, duckdb 2.0.1, anonymous) with the five accounts
below: four returned as `open`, `no-such-user-zz9` omitted by the API and recorded as
`missing`, a second pull and `--resume` worked, and `status` was fixed for DuckDB 2.x.
Re-run it on your machine before the first real pull. `config.smoke.toml` keeps everything under
`cache/panel-smoke/` (git-ignored) and is not blinded:

```bash
printf 'thibault\nmaia1\nmaia5\nDrNykterstein\nno-such-user-zz9\n' > /tmp/smoke.txt
C="--config panel/config.smoke.toml"
$PY -m banpanel $C seed /tmp/smoke.txt --label smoke
$PY -m banpanel $C pull && $PY -m banpanel $C diff && $PY -m banpanel $C summary
zcat cache/panel-smoke/raw/*/batch_00001.json.gz | python3 -m json.tool | head -40
```

Expect `no-such-user-zz9` to come back as `missing` and the other four as returned
(unknown ids are omitted rather than returned as errors; confirmed live 2026-11-24).

### Blinding

`[privacy].blind = true` (default) means no command prints status tallies (open / tos /
closed), and the manifest does not record how many accounts were returned. Pulling the
panel therefore does not unblind any analysis before its plan is frozen. `summary --unblind`
prints tallies per run. Use it only after the relevant pre-registration tag exists.

## Cron (recommended cadence: twice weekly, then weekly)

`crontab -e` on the Debian machine (times are local):

```cron
# Lichess ban-status panel: Mon + Thu 04:17 for the first 12 weeks
17 4 * * 1,4  cd $HOME/lichess-fairplay && PYTHONPATH=panel .venv/bin/python -m banpanel pull >> logs/banpanel.log 2>&1
# after 12 weeks, replace the line above with Mondays only:
# 17 4 * * 1  cd $HOME/lichess-fairplay && PYTHONPATH=panel .venv/bin/python -m banpanel pull >> logs/banpanel.log 2>&1
```

Create `logs/` once (`mkdir -p logs`; it is git-ignored). A lock file stops overlapping
runs. If the machine is off at 04:17 the run is skipped, which only widens one interval
(the analysis uses actual pull timestamps, not the schedule). To catch up after downtime,
use a systemd user timer with `Persistent=true` instead of cron.

## What gets written

| Path | Content | In git? |
|---|---|---|
| `cache/panel/<run_id>/batch_NNNNN.json.gz` | raw response + requested ids, request/receive times, HTTP attempts. Source of truth | no |
| `data/panel/snapshots/run_<run_id>.parquet` | one row per requested id per run (see below) | no |
| `data/panel/seed/seed_<label>.parquet` | seeded ids, label, source file SHA-256 | no |
| `data/panel/derived/events.parquet` | one row per account: intervals for first flag, closure, first exit | no |
| `data/panel/derived/transitions.parquet` | every status change between consecutive pulls | no |
| `data/panel/manifest.jsonl` | one line per seed/run: times, counts, config hash, git commit, package versions | **yes** |

Snapshot columns: `run_id, batch, requested_at, pulled_at, user_id, username, status
(open | tos | closed | missing), returned, disabled, tos_violation, created_at, seen_at,
play_time_total, title, verified, patron` and `{bullet,blitz,rapid,classical,correspondence}_
{games,rating,rd,prov}`. The game counts let you measure play between pulls (exposure to
detection).

`events.parquet` gives, for each outcome `tos`, `closed` and `exit` (first departure from
open, with `exit_type`), the triple `*_L`, `*_R`, `*_censoring` (`interval | left | right`),
where the event time lies in `(L, R]` and `R` is NULL if not yet seen. For `tos`, closure
censors: an account closed without a seen flag is right-censored at its last open pull.
`exit_type = 'closed'` means "closed, flag status unknown", because a closed account never
shows `tosViolation`.

## Reading it in R

```r
library(duckdb); library(dplyr); library(survival)
con <- dbConnect(duckdb())
ev  <- dbGetQuery(con, "SELECT * FROM read_parquet('data/panel/derived/events.parquet')")
origin <- min(ev$first_pull)
d <- \(t) as.numeric(difftime(t, origin, units = "days"))
ev <- ev |> mutate(L = d(tos_L), R = if_else(is.na(tos_R), NA_real_, d(tos_R)))
s  <- with(ev, Surv(L, R, type = "interval2"))   # NA R = right-censored
# e.g. icenReg::ic_sp(s ~ adversity, data = ev) once covariates are joined from the cohort
```
