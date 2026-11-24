# pipeline/: Study 1 steps 1-3 (headers → cohort → exposure)

Outcome-free tooling for [Study 1](../docs/analysis_plan.md): extract PGN headers
from the monthly dumps, build the cohort of true new rapid accounts, and compute
early-adversity exposures with settled-rating and activity covariates.
**Nothing here reads the users API or any ban flag**, and the dump's own
detection signal (`Termination "Rules infraction"`) is dropped from game
sequences and masked in every output until the plan is tagged `prereg-v1.0`.

**Stage map.** Every script and doc in the repo opens with a one-line stage label:
**WRANGLE** (data processing, outcome-free), **DESCRIBE** (descriptive summaries)
or **INFER** (models and estimation). Steps 1-3 below are all WRANGLE. Run order:

| Order | Command | File | Stage | Writes |
|---|---|---|---|---|
| 1 | `python -m fairplay extract` | `fairplay/extract.py` (+ `pgn_headers.awk`) | WRANGLE | `data/games/month=YYYY-MM/games.parquet` (+ `manifest.json`) |
| 2 | `python -m fairplay cohort` | `fairplay/cohort.py` (+ `glicko2.py`) | WRANGLE | `data/study1/<run>/study1.duckdb`, `*.parquet`, `manifest.json` |
| 2 | (same command) | `fairplay/report.py` | DESCRIBE | `data/study1/<run>/report.md` (count tables) |
| 3 | `python -m fairplay sources` | `fairplay/sources.py` | WRANGLE | `data/study1/game_sources/game_sources.parquet` |
| 4 | `python -m fairplay cohort` again | `fairplay/cohort.py` | WRANGLE | the same tables, with the source-based columns filled |
| 5 | not built yet | R scripts | INFER | models from [plan](../docs/analysis_plan.md) §8 onward, run only after outcomes are pulled |


Facts this code relies on are cited by their ids in
[`docs/data_facts.md`](../docs/data_facts.md) (D11 = games out of order in a
file, D18 = rated games without RatingDiff, R1 = every perf starts at 1500, …).

---

## Contents

- [Commands for David (Debian, from the repo root)](#commands-for-david-debian-from-the-repo-root)
  - [0. Set up and run the tests (synthetic data, a few seconds)](#0-set-up-and-run-the-tests-synthetic-data-a-few-seconds)
  - [1. Smoke test on real slices (about 1 minute, about 270 MB downloaded)](#1-smoke-test-on-real-slices-about-1-minute-about-270-mb-downloaded)
  - [2. Full months for the primary cohort (2025-03 to 2025-05 pooled; dumps 2024-12 to 2025-07, plan §3.3)](#2-full-months-for-the-primary-cohort-2025-03-to-2025-05-pooled-dumps-2024-12-to-2025-07-plan-33)
  - [3. Read the tables in R](#3-read-the-tables-in-r)
- [Step 1: fairplay extract](#step-1-fairplay-extract)
  - [Why mawk + pyarrow (tool choice)](#why-mawk--pyarrow-tool-choice)
- [Steps 2-3: fairplay cohort](#steps-2-3-fairplay-cohort)
  - [Which games count (plan §3.2, D10)](#which-games-count-plan-32-d10)
  - [Cohort rules (plan §3.4), in order](#cohort-rules-plan-34-in-order)
  - [Exposures (exposure, one row per account × K, plan §4)](#exposures-exposure-one-row-per-account--k-plan-4)
  - [Tables written](#tables-written)
- [Design notes (all fixed by plan v1.0, prereg-v1.0)](#design-notes-all-fixed-by-plan-v10-prereg-v10)
- [Layout](#layout)

## Commands for David (Debian, from the repo root)

### 0. Set up and run the tests (synthetic data, a few seconds)

```bash
cd ~/git/lichess-fairplay
git fetch origin
git switch claude/project-thread-34o5i5
sudo apt install zstd mawk              # mawk is Debian's default awk; listed to be sure
python3 -m venv .venv && . .venv/bin/activate
pip install -r pipeline/requirements.txt
pip install -e pipeline
python -m pytest -q pipeline/tests      # expect: 17 passed (16 without gawk: the awk test runs once per awk found)
```

### 1. Smoke test on real slices (about 1 minute, about 270 MB downloaded)

This is the real-data check the cloud session could not do (it cannot reach
`database.lichess.org`). A slice is only the first hours of a month, so the
counts are a plumbing check, not estimates.

```bash
python -m fairplay extract --month 2025-02 --mb 50
python -m fairplay extract --month 2025-03 --mb 200
python -m fairplay extract --month 2025-04 --mb 20
python -m fairplay cohort --config pipeline/config/smoke.toml
cat data/games_slice/month=2025-03/manifest.json
cat data/study1/smoke/report.md
```

Paste the last two outputs into the thread. Things to look at: `start_status`
counts (a large `fail` share means the Glicko-2 start band needs calibrating),
the chain-break rate, and the |RatingDiff| decay table.

### 2. Full months for the primary cohort (2025-03 to 2025-05 pooled; dumps 2024-12 to 2025-07, plan §3.3)

Download once (resumable), then extract 3 months at a time. `extract` checks
the SHA-256 of every byte it reads against the published list and refuses to
write the Parquet on a mismatch.

The download is the slow part. One connection to database.lichess.org gives
about 2-3 MB/s (2025-02 slice: 50 MB in 26 s, about 6k games/s, against
83k games/s for `extract` on a local file), so the loop below runs 4 months at
a time: about 250 GB in roughly 7-8 hours. Re-run the same command to resume.

```bash
mkdir -p data/dumps
months="2024-12 2025-01 2025-02 2025-03 2025-04 2025-05 2025-06 2025-07"
printf '%s\n' $months | xargs -P 4 -I{} \
  curl -fsSL -C - -o "data/dumps/lichess_db_standard_rated_{}.pgn.zst" \
    "https://database.lichess.org/standard/lichess_db_standard_rated_{}.pgn.zst"
curl -fsS -o data/dumps/sha256sums.txt https://database.lichess.org/standard/sha256sums.txt

printf '%s\n' $months | xargs -P 3 -I{} \
  python -m fairplay extract --month {} \
    --file data/dumps/lichess_db_standard_rated_{}.pgn.zst \
    --sha256sums data/dumps/sha256sums.txt

python -m fairplay cohort --config pipeline/config/study1.toml     # pass 1
python -m fairplay sources --config pipeline/config/study1.toml    # API game sources, ~3,000 requests, overnight
python -m fairplay cohort --config pipeline/config/study1.toml     # pass 2: fills the pool-only columns
less data/study1/cohort_2025-03_05/report.md
```

2025-06 and 2025-07 are read only as follow-up months (games 1..N of the
May cohort). 2025-06 is never a cohort month (plan §3.3). Put the 2025-06
plan-check sample (`data/apisample_users.csv`, from `tools/plan_checks/`)
where the config expects it so those names are dropped if they appear; the
manifest records whether the file was found.

`sources` asks `POST /api/games/export/_ids` for the `source` of the first 15
counted games of every account passing steps 2-4. It never calls
`/api/games/user` (which would reveal closures, plan §12). It sends one request
at a time, waits a minute after any HTTP 429, caches every response under
`cache/game_sources/`, and resumes where it stopped if interrupted. Try it
first with `--limit-batches 3`. `export LICHESS_TOKEN=...` (no scopes needed)
is optional.

No room for ~250 GB of dumps? Drop `--file`/`--sha256sums` and `extract`
streams straight from database.lichess.org (hash still checked, but a dropped
connection means starting that month again):
`printf '%s\n' $months | xargs -P 3 -I{} python -m fairplay extract --month {}`.

Then commit the manifests (they are the only files under `data/` that git tracks):

```bash
git add data/games/*/manifest.json data/study1/*/manifest.json
git commit -m "Record stage 1-3 manifests for cohort 2025-03 to 2025-05"
git push
```

### 3. Read the tables in R

```r
library(DBI); library(duckdb); library(dplyr)
run <- "data/study1/cohort_2025-03_05"
con <- dbConnect(duckdb(), file.path(run, "study1.duckdb"), read_only = TRUE)
tbl(con, "flow") |> collect()
pc  <- tbl(con, "primary_cohort") |> collect()       # one row per account, exposures at K = 10
# Or, version-independent: arrow::read_parquet(file.path(run, "primary_cohort.parquet"))
dbDisconnect(con, shutdown = TRUE)
```

If your R `duckdb` package is much older than the Python one used to write the
file (2.0.1), it may refuse the database file. The Parquet copies of every
table always work.

---

## Step 1: `fairplay extract`

```
local .pgn.zst or HTTPS ─► Python reader thread (SHA-256 on the fly) ─► zstd -dc ─► mawk -f pgn_headers.awk ─► pyarrow CSV stream ─► Parquet (zstd)
```

* **Keeps every game, every perf.** New-account detection needs all speeds
  (R1: each perf starts at 1500 separately), and activity counts all speeds.
* **Columns:** `file_seq` (position in the dump), `game_id` (Site), `ts` (UTC
  creation time, D10), `perf`, `event_kind` (game / tournament / swiss / simul),
  `event_rated`, `tournament_id`, `white`, `black` (lower-cased ids, N3),
  `white_elo`, `black_elo`, `white_diff`, `black_diff` (NULL when absent, D18),
  `white_title`, `black_title`, `result`, `termination`, `tc_base`, `tc_inc`,
  `plies`. Hive partition column `month` is added on read.
* **Plies** are counted from movetext for rapid games only (`--plies rapid`,
  default): with clocks every ply carries one `{…}` comment; without clocks,
  SAN tokens are counted. Needed for the sandbagging screen (plan D5).
* **Slices** (`--mb`) go to `data/games_slice/` and are marked
  `complete_file: false`; their last game is always dropped (it may be cut).
* **Manifest** next to the Parquet: source path/URL, bytes read, computed and
  published SHA-256 and whether they match, git commit (and dirty flag),
  Python/pyarrow/duckdb/zstd/awk versions, run times, and outcome-free counts
  (games by perf and event kind, missing RatingDiff, unfinished results,
  file-order timestamp inversions). No termination breakdown is recorded.

### Why mawk + pyarrow (tool choice)

Benchmarks in the cloud session (4 vCPU), on 400,000 synthetic games written in
the dump's exact layout (1.0 GB uncompressed, about 2.5 KB per game, close to
the real ~2.2 KB implied by D5/D6):

| Step | Time | Note |
|---|---|---|
| `mawk -f pgn_headers.awk` alone (headers + rapid plies) | 3.0 s | the bottleneck |
| `gawk` on the same script | 7.2 s | 2.4× slower than mawk; output identical |
| minimal pure-Python bytes parser (no Arrow, no ply count) | 3.9 s | slower even before doing all the work |
| `grep` prefilter of header lines | 1.0 s | saves little once plies need movetext, so not used |
| **full `extract`** (zstd + SHA-256 + mawk + Arrow + Parquet) | **4.8 s** | ≈ 83,000 games/s, one core for awk |

At that rate a ~95M-game month (D5) takes about **20 minutes** on one core, and
months run in parallel (`xargs -P`). mawk is in Debian's base install, needs no
compiler, and its output is byte-identical to gawk's (tested). Arrow does the
type conversion and Parquet writing in C++. A compiled PGN tool (pgn-extract,
a Rust crate) would parse movetext we don't need and add a build dependency.
A live smoke test on real 2025 slices (2026-11-24, another cloud session with
access) measured about 85,000 games/s for zstd + mawk, matching the synthetic
benchmark. Streaming from database.lichess.org was network-bound there
(about 12.5 MB/s), so downloading first with `--file` is usually faster.

Parquet is about 25 bytes per game (synthetic), so about 2.5 GB per month.

## Steps 2-3: `fairplay cohort`

All logic is DuckDB SQL (`fairplay/cohort.py`), so it runs out-of-core on full
months. A scale test on 80M synthetic games (four 20M-game months) took 24 s
with 7.1 GB peak RSS at `memory_limit = 10GB`. The real primary run reads six
~95M-game months, so expect several minutes; DuckDB spills to `temp_dir`
beyond the memory limit.

Config: [`config/study1.toml`](config/study1.toml) (primary) and
[`config/smoke.toml`](config/smoke.toml). K, N, months, lookback, follow-up,
screens and thresholds are all there.

### Which games count (plan §3.2, D10)

A game is counted as game j = 1, 2, … only if it is a rated rapid game with a
decisive or drawn result, **at least 2 plies were played** (Swiss no-show
forfeits are not played games), it **did not end "Rules infraction"** (the
detected player loses such a game, so counting it would leak the outcome into
the exposure), and the opponent is not a BOT. Games without a RatingDiff are
**kept and flagged** (`diff` NULL, `n_diff_missing*`). Game 1 is the first
counted game: the start check (steps 5-6) is run on it.

### Cohort rules (plan §3.4), in order

| Flow step | Rule | Implementation |
|---|---|---|
| 1 | Played ≥ 1 completed rated rapid game in M | `result` ∈ {1-0, 0-1, ½-½}; `*` never counts as played (D12) |
| 2 | First rapid game falls in M | no rapid row of any result in the lookback months |
| 3 | **New account**: no rated game in *any* perf in the lookback | any row, any result, any perf, in M−3..M−1 |
| 4 | First observed completed game is rapid | otherwise `n_nonperf_before_first_perf` > 0 (kept for R7) |
| 5 | First counted rapid game's pre-game rating is 1500 | `start_status` ≠ `not_1500` |
| 6 | RatingDiff of that game fits a fresh 1500 / RD 500 rating | Glicko-2 band below; missing diff kept as `no_diff` (configurable) |
| 7 | Not a BOT account; not in the plan-check sample | `BlackTitle`/`WhiteTitle` = BOT on any of its games in M; `exclude_players_file` |
| 8, 9 | ≥ K, ≥ N counted rapid games by the deadline (end of M+2) | |
| 10 | Not reverse-causation flagged | score in first K ≥ 0.9 or rating after game K ≥ **2100** (D3); `rc_flag_alt` = 1900 and `rc_flag_strict` = 0.8/1800 for R3 |
| 11 | Sandbagging screen (flag only) | ≥ 3 rating-losing losses (RatingDiff < 0, or missing) in the first K ending within 10 plies or `Abandoned` |

**Ordering.** Each account's games are ordered by `(ts, game_id)` (D11: the
file itself is out of order, 342 inversions in 20 MB of 2026-10). The report
counts same-second ties within an account's counted games and **rating-chain
breaks** (pre-game rating ≠ previous counted game's rating + RatingDiff), which
flag ordering errors, overlapping games, rating refunds, or dropped games.

**Missing RatingDiff (D18).** Such games still count as played. The rating
after a game is `elo + diff`, else the next game's pre-game rating, else the
pre-game rating (counted in `n_diff_missing*`).

**Start band.** For the first game: Glicko-2 change for a player at 1500,
RD ∈ {500, 550}, volatility 0.09, against the observed opponent rating ± the
11.78 colour advantage (R4), over opponent RD ∈ {45, …, 500}, capped at ±700,
widened by 3 points. This approximates lila's implementation (it is not a
port). In the live smoke test, 87% of 1,417 first games at 1500 were `ok`,
8% `no_diff` and 4.6% `fail`. True fresh starts cluster tightly (−242 for a loss
and +245 for a win against a 1500 opponent), and the fails were real non-new
accounts: mostly established players sitting at 1500 (|diff| ≤ 10). Only 2 of 65
were near a band edge, so the band needs no widening. Watch the fail share on
full months.

### Exposures (`exposure`, one row per account × K, plan §4)

| Column | Definition |
|---|---|
| `A_points_dropped` | **primary**: Σ (1 − score) over games 1..K |
| `A_expected_minus_actual` | Σ (E − score), E = Elo-logistic from pre-game ratings (no RD; approximation) |
| `A_losses` | number of losses |
| `A_opp_minus_settled` | mean opponent rating − S at N_primary |
| `A_longest_loss_streak` | longest run of losses within games 1..K |
| `Z_mean_offset`, `Z1_offset_game1`, `Z1_offset_first_lobby` | pairing offsets (opponent − own pre-game rating), all games |
| `Z1_offset_game1_pool`, `Z_mean_offset_pool` | **§7 primary and sensitivity instruments**: game 1 only if its API source is `pool`; mean over pool games (NULL until `sources` has run) |
| `arena_share`, `swiss_share`, `non_pool_share`, `n_source_known_K` | covariates (plan §5, D9): arena and swiss from `Event`, non-pool from API `source` |
| `score_K`, `rating_after_K`, `S_K_plus_5`, `modal_tc` | screens and covariates (`tournament_share` = arena + swiss, kept for reference) |
| `rc_flag`, `rc_flag_alt`, `rc_flag_strict`, `sandbag_flag` | steps 6-7 and R3 |

Account-level covariates (`accounts`): `S15`, `S20`, `S30`, `S50` (rating after
game N) with `reached_N*`, `activity_all` / `activity_perf` (completed games in
the 30 days from the first game), `g1_hour_utc`, `g1_isodow`, first-game
facts, and every eligibility input.

### Tables written

`accounts`, `accounts_flags`, `exposure`, `games_seq` (first 60 games of
accounts whose first rapid game was at 1500), `flow`, `primary_cohort` (view;
Parquet copy too), `diag_chain`, `diag_diff_decay`, `diag_survival`,
`diag_balance`. `report.md` renders them as Markdown; `manifest.json` records
the config, input-month hashes and completeness, versions, git commit and
timings, and `outcome_data_read: false`.

## Design notes (all fixed by plan v1.0, `prereg-v1.0`)

The game-counting rules, the 2100 screen, the sandbagging rule, the arena and
swiss shares and the pool-only instrument above are pre-registered (plan §3.2,
§3.4, §5, §7, §14). Remaining caveats, documented rather than corrected:

1. **"New" means unseen for 3 months** in any perf. A longer-dormant player
   who never played rapid passes as new. R7 reruns with `lookback_months = 6`.
2. **Deleted accounts.** Players named `?` are dropped (D11). The live smoke
   test found none in 835,703 games of 2025. How deleted accounts appear is
   still unverified.
3. **Start band** approximates lila's Glicko-2 (not a port). In the live smoke
   test the fails were real non-new accounts and only 2 of 65 sat near an edge.
4. **Activity window** starts at the account's first completed game in any
   perf (for the primary cohort, rapid game 1).
5. **Overlapping games bend the rating chain.** Games are ordered by start
   time, but ratings update when a game ends, so a Swiss round started while a
   casual game was running misses that game's result in its pre-game rating
   (smoke test: chain breaks in 2.6% of candidate games). Per-game diffs are
   right; `S_N` can be off by one game's change. `chain_gap` is kept per game.

## Layout

```
pipeline/
  fairplay/extract.py       step 1 (CLI: python -m fairplay extract)
  fairplay/pgn_headers.awk  header parser (POSIX awk)
  fairplay/cohort.py        steps 2-3 SQL (CLI: python -m fairplay cohort)
  fairplay/sources.py       API game sources (CLI: python -m fairplay sources)
  fairplay/report.py        Markdown count tables
  fairplay/glicko2.py       Glicko-2 one-game update (start band test, synthetic data)
  fairplay/common.py        months, versions, manifests
  config/study1.toml        primary run
  config/smoke.toml         slice smoke test
  tests/                    pytest; tests/synth.py generates synthetic dumps (not real data)
```
