# Engine settings for the Study 1 engine-proxy substudy

This is the full specification behind the 2026-11-24 amendment to the Study 1 plan (`docs/analysis_plan.md`, §15.2), which replaces the engine settings in §11 and decision D6. It was written before any cohort outcome was accessed and before any cohort game was analysed by an engine. Code: [`tools/engine_ranks.py`](../tools/engine_ranks.py) (per-move analysis) and [`tools/engine_calibrate.py`](../tools/engine_calibrate.py) (timing and stability check).

## Contents

- [0. Notation](#0-notation)
- [1. What changed](#1-what-changed)
- [2. Settings](#2-settings)
- [3. Per-move quantities](#3-per-move-quantities)
- [4. Account and window summaries](#4-account-and-window-summaries)
- [5. Pre-run check on David's machine](#5-pre-run-check-on-davids-machine)
- [6. Smoke test (cloud, out-of-cohort games)](#6-smoke-test-cloud-out-of-cohort-games)
- [7. Verified and unverified facts](#7-verified-and-unverified-facts)

## 0. Notation

Subscript $t$ indexes an analysed position, that is, one move by one player. All evaluations are from the point of view of the player to move.

| Symbol | Meaning |
|---|---|
| $B$ | Node budget per position: $B = 1{,}000{,}000$ |
| $\ell = 1,\dots,5$ | Engine line (MultiPV index), best first |
| $c_{t\ell}$ | Eval of line $\ell$, in centipawns, clipped to $[-1000, 1000]$; a mate score counts as $\pm 1000$ |
| $c^{\text{pl}}_t$ | The same for the move actually played |
| $Q_t$ | Rank of the played move: $Q_t = \ell$ if it is line $\ell$, and $Q_t = \text{out}$ if it is not among the 5 lines |
| $W(c)$ | Expected score of the mover at eval $c$: $W(c) = 1/(1+e^{-0.00368208\thinspace c})$, which is Lichess's win-percent curve divided by 100 |
| $\delta_t$ | Eval distance from the best move, in centipawns: $c_{t1} - c^{\text{pl}}_t$ (with the floor in §3) |
| $\delta^{W}_t$ | The same distance in expected-score units: $W(c_{t1}) - W(c^{\text{pl}}_t)$ |

*(Notation notes: $c$ is always the clipped eval, so $\delta$ and $\delta^{W}$ are bounded: $\delta \le 2000$ and $\delta^{W} < 1$. The superscript $W$ marks the expected-score scale; it is not a power.)*

## 1. What changed

| | Frozen plan (`prereg-v1.0`) | Now |
|---|---|---|
| Search limit | Fixed depth (D6: depth 18) | Fixed node budget, $B = 1{,}000{,}000$ per position |
| MultiPV | 3 (D6) | 5 |
| Recorded per move | Engine rank and centipawn loss | Rank among the top 5 or "out", eval of each of the 5 lines, eval distance from the best move in centipawns and in expected-score units, mate scores explicitly |
| Hash | Cleared per position | Unchanged, and the size is now fixed at 64 MB |
| Build identity | Stockfish build and `bench` node count recorded (§12) | Unchanged, now written automatically to a manifest with the binary's SHA-256 |
| Unchanged | About 300 accounts, windows E and L, first 10 plies skipped, informative positions $\lvert c_{t1}\rvert \le 300$, proxies $J$ and $\Pi$ | |

The code before this change used fixed depth 20 with MultiPV 5, so the code and the frozen plan already disagreed on MultiPV. Both now follow this document.

## 2. Settings

| Setting | Value | Why |
|---|---|---|
| Search limit | $B = 1{,}000{,}000$ nodes per position | A node budget is close to a time budget, which is the naive "how hard did the engine think" measure, but without machine dependence: the same build, settings and position give the same search on any machine. 1,000,000 nodes is also what Lichess's own server analysis spends per move when a player requests computer analysis of a game (§7), so it is the analysis a Lichess player is used to seeing. With MultiPV 5 the budget is shared across five lines, so each line is searched less deeply than in Lichess's single-line analysis |
| MultiPV | 5 | Five lines is the most that the Lichess analysis board shows without a bespoke tool, and (per a Chess.com help article) the most Chess.com's analysis board shows (§7). The top 5 is therefore what a casual cheater can see. Requested by David |
| Threads | 1 | Multi-threaded search is not deterministic |
| Hash | 64 MB | The hash size changes the search, so it is fixed. 64 MB is ample for 1M nodes and keeps memory low with many workers |
| Clearing | `ucinewgame` before every position | Each row is then a function of (position, build, settings) only: it does not depend on how many workers ran or in what order positions were searched. Clearing once per game would make results depend on search order |
| Engine build | Stockfish 19, as in the plan. David's build reports itself as `Stockfish 19 by the Stockfish developers (see AUTHORS file)` (checked 2026-12-01, §7). Each run's manifest records the UCI engine name, the binary's SHA-256 and the `bench` node count, which pin the exact build | |
| Unchanged from §11 | First 10 plies skipped in summaries; a position is informative if it has more than one legal move and $\lvert c_{t1}\rvert \le 300$ | |

## 3. Per-move quantities

For every position with more than one legal move, one search at $B$ nodes with MultiPV 5 returns up to 5 lines (fewer when there are fewer legal moves).

- **Rank** $Q_t$: the line number of the played move, or "out" if it is not among the 5. In `ranks.csv` this is `rank` (1 to 5, empty for out) and `in_top5` (0 or 1).
- **Line evals**: `cp_1`…`cp_5` and `mate_1`…`mate_5`, unclipped, so the whole top-5 profile is kept. This is what separates a position where line 2 is already a blunder from one where all five lines are about equal.
- **Mate scores** are recorded explicitly as signed moves to mate (`mate_ℓ`, `played_mate`; positive means the mover mates) and are never folded into the centipawn columns.
- **Eval distance**: $\delta_t = c_{t1} - c^{\text{pl}}_t$ in centipawns (`cp_loss`) and $\delta^{W}_t = W(c_{t1}) - W(c^{\text{pl}}_t)$ in expected-score units (`es_loss`). Both use Lichess's conventions for clipping and mates (§7). The expected-score version is included because a centipawn gap means little in a won or lost position: dropping from +900 to +700 changes nothing, while dropping from +100 to −100 changes the likely result. (Suggested addition, not part of David's spec.)
- **Played move outside the top 5**: the played move is searched on its own (`searchmoves`, same budget, cleared hash) to get $c^{\text{pl}}_t$. Its distance is floored at line 5's distance, $\delta_t \ge c_{t1} - c_{t5}$ (and likewise for $\delta^{W}$), because the main search placed it below line 5.
- **Forced moves** (one legal move) are not searched: $Q_t = 1$, $\delta_t = \delta^{W}_t = 0$, evals empty. They are never informative.
- Also recorded: the nodes actually searched (`nodes_searched`, which Stockfish overshoots by a few hundred), the gap between lines 1 and 2, and the number of lines within 50 cp of the best.

## 4. Account and window summaries

Per account and window (E = games $1..K$, L = games $K+1..N$), over informative positions:

- top-1 match rate, $P(Q=1)$; this is the rate behind the plan's proxies $J$ and $\Pi$, which are unchanged;
- top-5 rate, $P(Q \ne \text{out})$;
- ACPL, the mean of $\delta$, and the mean of $\delta^{W}$;
- Lichess-style accuracy: the mean over moves of Lichess's per-move accuracy formula applied to $100\thinspace\delta^{W}_t$ (`AccuracyPercent.scala`). Lichess's game-level weighting is not reproduced.

## 5. Pre-run check on David's machine

Before the substudy run, on a few out-of-cohort games (for example 20 games from a 2026 dump, which cannot contain cohort games):

```
python3 -I tools/engine_calibrate.py sample.pgn /path/to/stockfish --games 20 --workers 4 --out calibration.csv
```

It reports the seconds per position at 1,000,000 nodes, the projected CPU-hours for about 290k positions (§11), and stability against a 4,000,000-node reference: the share of informative positions where the played move keeps the same rank, the share where the best move is the same, and the mean absolute change in $\delta$. Stability depends only on the build and the positions; timing is the only machine-dependent number.

**Rule.** Keep $B = 1{,}000{,}000$. If the projected wall-clock time on David's machine (CPU-hours divided by workers) is impractical, David decides before the run whether to accept it or halve the budget to 500,000; that choice is logged as a further amendment. The calibration table and the manifest are committed with the substudy output.

## 6. Smoke test (cloud, out-of-cohort games)

Run 2026-11-24 in the cloud container with **Stockfish 18** (official release `sf_18`, `stockfish-ubuntu-x86-64-avx2`, `bench` 2,050,811 nodes), python-chess 1.11.2, on anonymised games from the 2013-01 dump (out of cohort by twelve years).

- **Determinism:** 3 games, 212 positions at 200,000 nodes. The output with 1 worker and with 4 workers is byte-identical.
- **Unit tests:** `python3 -m pytest tools/tests` checks the clipping, mate and expected-score conventions against Lichess's formulas; with `STOCKFISH=/path/to/stockfish` it also checks that repeated searches give identical rows.
- **Calibration preview** (4 games; this container's CPU, 4 workers; only the stability columns carry over to David's machine, and only for the same build):

| Nodes | Seconds per position | Projected CPU-hours (290k positions) | Same played-move rank as reference | Same best move | Mean abs. diff. in cp_loss |
|---:|---:|---:|---:|---:|---:|
| 1,000,000 | 1.59 | 128 | 77.1% | 80.5% | 8.2 cp |
| 4,000,000 | 6.20 | 500 | (reference) | (reference) | (reference) |

245 positions after ply 10 from 4 games; the stability columns use the 118 informative ones. Reading: at 1M nodes the best move matches the 4M search in about 4 of 5 positions, and the played move's rank matches in about 3 of 4. The rank changes are mostly swaps among near-equal lines: in 24 of the 27 positions where the rank changes, $\delta$ changes by 30 cp or less (median 8 cp). Over all informative positions, $\delta$ moves by 8 cp on average. This is the case for recording the distance as well as the rank. This is a tiny sample on a slower CPU (bench about 730k nodes/s per thread), so the 128 CPU-hours is an upper guide only. David's §5 run with his build replaces it.

## 7. Verified and unverified facts

| Fact | Status | Source |
|---|---|---|
| Lichess's analysis board allows at most 5 lines ("Multiple lines" slider, `const max = 5`) | Verified in source | lila `eb024cba`, [`ui/lib/src/ceval/view/settings.ts` L92-L111](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/ui/lib/src/ceval/view/settings.ts#L92-L111) |
| Chess.com's analysis board shows up to 5 lines (3 by default) | **Unverified** in the product; stated in a Chess.com article, not in an official help-centre page | [chess.com/article/view/how-to-use-chess-engine](https://www.chess.com/article/view/how-to-use-chess-engine) |
| Lichess server analysis uses a fixed node budget: 1,000,000 nodes per move for requested game analysis, 300,000 for its automatic cheat-screening analysis, 5,000,000 for official broadcasts | Verified in source | lila `eb024cba`, [`modules/fishnet/src/main/Work.scala` L72-L76](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/fishnet/src/main/Work.scala#L72-L76) |
| Lichess clips centipawn evals at ±1000, counts a mate as ±1000, and maps evals to win percent by $50 + 50\thinspace(2/(1+e^{-0.00368208\thinspace c}) - 1)$ | Verified in source | scalachess `176d2f7`, [`core/src/main/scala/eval.scala`](https://github.com/lichess-org/scalachess/blob/176d2f70958dd1caa3d9f5bc3bade71b7ebfd311/core/src/main/scala/eval.scala) |
| Per-move accuracy formula $103.1668\thinspace e^{-0.04354\thinspace d} - 3.1669 + 1$, capped to $[0,100]$, where $d$ is the drop in win percent | Verified in source | lila `eb024cba`, [`modules/analyse/src/main/AccuracyPercent.scala`](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/analyse/src/main/AccuracyPercent.scala) |
| Single-threaded Stockfish with a node limit, fixed hash and a cleared hash gives identical results on repeated runs | Verified for Stockfish 18 in the smoke test (§6) | this document |
| The engine is Stockfish 19 | **Resolved 2026-12-01.** David's local binary prints `Stockfish 19 by the Stockfish developers (see AUTHORS file)` on start-up, a release name rather than a `dev-` build string, so the plan's "Stockfish 19" stands and no amendment is needed. (On 2026-11-24 the `sf_19` release download URLs returned 404 and Lichess's fishnet at `eb024cba` listed only `sf18`, `sf17_1` and `sf16`; Lichess's own server analysis may therefore use an older version than ours.) The binary's SHA-256 and `bench` signature in each run manifest identify the exact build | David's terminal output, 2026-12-01; release URLs checked 2026-11-24; `JsonApi.scala` L153-L157 |
