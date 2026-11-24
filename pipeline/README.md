# pipeline/: Study 1 stages 1-3 (headers → cohort → exposure)

Outcome-free tooling for [Study 1](../docs/analysis_plan.md): extract PGN headers
from the monthly dumps, build the cohort of true new rapid accounts, and compute
early-adversity exposures with settled-rating and activity covariates.
**Nothing here reads the users API or any ban flag**, and the dump's own
detection signal (`Termination "Rules infraction"`) is dropped from game
sequences and masked in every output until the plan is tagged `prereg-v1.0`.

```
stage 1  python -m fairplay extract   one dump month  -> data/games/month=YYYY-MM/games.parquet (+ manifest.json)
stage 2-3 python -m fairplay cohort   config (TOML)   -> data/study1/<run>/study1.duckdb, *.parquet, report.md, manifest.json
```

Facts this code relies on are cited by their ids in
[`docs/data_facts.md`](../docs/data_facts.md) (D11 = games out of order in a
file, D18 = rated games without RatingDiff, R1 = every perf starts at 1500, …).

---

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
python -m pytest -q pipeline/tests      # expect: 14 passed (13 without gawk: the awk test runs once per awk found)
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

### 2. Full months for the primary cohort (2025-03, lookback 2024-12..2025-02, follow-up 2025-04..05)

Download once (resumable), then extract 3 months at a time. `extract` checks
the SHA-256 of every byte it reads against the published list and refuses to
write the Parquet on a mismatch.

```bash
mkdir -p data/dumps
months="2024-12 2025-01 2025-02 2025-03 2025-04 2025-05"
for m in $months; do
  curl -fL -C - -o "data/dumps/lichess_db_standard_rated_${m}.pgn.zst" \
    "https://database.lichess.org/standard/lichess_db_standard_rated_${m}.pgn.zst"
done
curl -fsS -o data/dumps/sha256sums.txt https://database.lichess.org/standard/sha256sums.txt

printf '%s\n' $months | xargs -P 3 -I{} \
  python -m fairplay extract --month {} \
    --file data/dumps/lichess_db_standard_rated_{}.pgn.zst \
    --sha256sums data/dumps/sha256sums.txt

python -m fairplay cohort --config pipeline/config/study1.toml
less data/study1/cohort_2025-03/report.md
```

No room for ~180 GB of dumps? Drop `--file`/`--sha256sums` and `extract`
streams straight from database.lichess.org (hash still checked, but a dropped
connection means starting that month again):
`printf '%s\n' $months | xargs -P 3 -I{} python -m fairplay extract --month {}`.

Then commit the manifests (they are the only files under `data/` that git tracks):

```bash
git add data/games/*/manifest.json data/study1/*/manifest.json
git commit -m "Record stage 1-3 manifests for cohort 2025-03"
git push
```

### 3. Read the tables in R

```r
library(DBI); library(duckdb); library(dplyr)
run <- "data/study1/cohort_2025-03"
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

## Stage 1: `fairplay extract`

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

## Stages 2-3: `fairplay cohort`

All logic is DuckDB SQL (`fairplay/cohort.py`), so it runs out-of-core on full
months. A scale test on 80M synthetic games (four 20M-game months) took 24 s
with 7.1 GB peak RSS at `memory_limit = 10GB`. The real primary run reads six
~95M-game months, so expect several minutes; DuckDB spills to `temp_dir`
beyond the memory limit.

Config: [`config/study1.toml`](config/study1.toml) (primary) and
[`config/smoke.toml`](config/smoke.toml). K, N, months, lookback, follow-up,
screens and thresholds are all there.

### Cohort rules (plan §3.4), in order

| Flow step | Rule | Implementation |
|---|---|---|
| 1 | Played ≥ 1 completed rated rapid game in M | `result` ∈ {1-0, 0-1, ½-½}; `*` never counts as played (D12) |
| 2 | First rapid game falls in M | no rapid row of any result in the lookback months |
| 3 | **New account**: no rated game in *any* perf in the lookback | any row, any result, any perf, in M−3..M−1 |
| 4 | First observed completed game is rapid | otherwise `n_nonperf_before_first_perf` > 0 (kept for R7) |
| 5 | First rapid game's pre-game rating is 1500 | `start_status` ≠ `not_1500` |
| 6 | RatingDiff of that game fits a fresh 1500 / RD 500 rating | Glicko-2 band below; missing diff kept as `no_diff` (configurable) |
| 7 | Not a BOT account | `BlackTitle`/`WhiteTitle` = BOT on any of its games in M |
| 8, 9 | ≥ K, ≥ N rapid games by the deadline (end of M+2) | after removing BOT-opponent games |
| 10 | Not reverse-causation flagged | score in first K ≥ 0.9 or rating after game K ≥ 1900 |
| 11 | Sandbagging screen (flag only) | ≥ 3 losses in first K ending within 10 plies or `Abandoned` |

**Ordering.** Each account's games are ordered by `(ts, game_id)` (D11: the
file itself is out of order, 342 inversions in 20 MB of 2026-10). The report
counts same-second ties within an account's sequence and **rating-chain
breaks** (pre-game rating ≠ previous game's rating + RatingDiff), which flag
ordering errors, rating refunds, or games missing from the dumps.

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
| `Z_mean_offset`, `Z1_offset_game1`, `Z1_offset_first_lobby` | pairing offsets for §7 (opponent − own pre-game rating) |
| `score_K`, `rating_after_K`, `S_K_plus_5`, `tournament_share`, `modal_tc` | screens and covariates |
| `rc_flag`, `rc_flag_strict`, `sandbag_flag` | steps 6-7 and R3 |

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

## Choices that need David's sign-off before the freeze

1. **Rules-infraction games are dropped from exposure windows**
   (`drop_rules_infraction_games = true`). In such a game the detected player
   loses (D19), so counting it would add a loss to exactly the accounts that are
   later flagged: outcome leaking into exposure. Proposed as a plan amendment.
2. **"New" means unseen for 3 months.** A player dormant for longer who never
   played rapid passes as new. `lookback_months` can be raised as a sensitivity
   run (more months to extract).
3. **Deleted accounts.** Players named `?` are dropped. If deleted accounts are
   anonymised in the dumps (D14, unverified), they leave the cohort, which is
   selection on something close to the outcome. The live smoke test found no
   `?` players in 835,703 games of 2025, so the rule removes nothing there. How
   deleted accounts appear (D14) is still unknown.
4. **Start-check calibration** (above) and keeping first games with no
   RatingDiff (`keep_missing_diff_first_game = true`, since D18 says boosting
   detection removes diffs on exactly the accounts the sandbagging screen
   targets).
5. **Activity window** starts at the account's first completed game in any perf
   (for the primary cohort, that is rapid game 1).
6. **No-show forfeits are not played games** (`min_plies_played = 2`, new after
   the live smoke test). Most first games without a RatingDiff were Swiss
   no-shows: "Time forfeit" with 0-1 plies and no rating change. Counted, they
   would be game 1 (skipping the start check) and a loss in A for a game the
   player never played. Lichess also skips the rating update below 2 plies
   outside tournaments (D18).
7. **Overlapping games bend the rating chain.** Games are ordered by start
   time, but ratings update when a game ends. A player who starts a Swiss round
   while a casual game is still running gets a pre-game rating that misses the
   first game's result. The smoke test found chain breaks in 2.6% of candidate
   games, against 24% for casual → Swiss and 1% for casual → casual. Per-game
   diffs are right. `S_N` (= rating before game N + its diff) can be off by
   one game's change for such accounts. Not corrected; `chain_gap` is kept per
   game in `games_seq` if a sensitivity check is wanted.

## Layout

```
pipeline/
  fairplay/extract.py       stage 1 (CLI: python -m fairplay extract)
  fairplay/pgn_headers.awk  header parser (POSIX awk)
  fairplay/cohort.py        stages 2-3 SQL (CLI: python -m fairplay cohort)
  fairplay/report.py        Markdown count tables
  fairplay/glicko2.py       Glicko-2 one-game update (start band test, synthetic data)
  fairplay/common.py        months, versions, manifests
  config/study1.toml        primary run
  config/smoke.toml         slice smoke test
  tests/                    pytest; tests/synth.py generates synthetic dumps (not real data)
```
