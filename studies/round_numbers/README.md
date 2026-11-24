# Round numbers as goals: do Lichess players stop right after crossing a multiple of 100?

**Stage: DESCRIBE.** A side study, separate from Study 1. It uses no ban, `tosViolation` or API data, only the public game dumps. No individual player is named anywhere: players are hashed in the prep step and the outputs are aggregates.

**Headline.** Yes, clearly. After a rated lobby game that lifts a player's rating across a multiple of 100 (say 1696 to 1703), the chance that the player ends the session rises by **3.6 to 3.7 percentage points**, from a baseline of about 27%, so about **14% more stopping**. The same estimator at non-round thresholds gives estimates with an SD of 0.25 pp, so the round-number effect is about **14 placebo SDs** out. A loss that drops a player below a multiple of 100 does the opposite: they keep playing more (**−1.2 to −1.3 pp**, about 8 placebo SDs), which looks like chasing to get back over. The effect is still there at a 6-hour horizon (**+2.2 pp on a 12% base, about 18% relative**), so these are ended sessions, not short pauses. The held-out September slice and the larger October slice agree to within one standard error. The sign and significance hold for every definition of "session over" from a 5-minute break to 24 hours (§3.5).

**Scope.** The outcome is *session stopping*: did the player stop playing for now, right after this game? It is not retention or churn. Even the 12-hour and 24-hour versions in §3.5 measure stopping for the day, not leaving Lichess.

This is the chess version of Pope & Simonsohn's round-number goals (baseball batting averages, SAT retakes) and of Allen et al.'s marathon finishing times: a round number works as a reference point, people push to reach it and stop once they have.

## Contents

- [0. Notation](#0-notation)
- [1. Data](#1-data)
- [2. Design](#2-design)
- [3. Results](#3-results)
- [4. What a partial slice can and cannot show](#4-what-a-partial-slice-can-and-cannot-show)
- [5. Why this matters for fair play](#5-why-this-matters-for-fair-play)
- [6. Reproduce and scale up](#6-reproduce-and-scale-up)
- [7. Files](#7-files)

## 0. Notation

| Symbol | Meaning | Where |
|---|---|---|
| $r$ | pre-game rating in that speed, as written in the PGN (`WhiteElo`/`BlackElo`) | §2 |
| $\Delta$ | rating change from the game (`RatingDiff`), an integer | §2 |
| $r^{+} = r + \Delta$ | post-game rating, the number the player sees after the game | §2 |
| $o$ | threshold offset; thresholds are $100k + o$. $o = 0$ is the round-number set | §2, §3.2 |
| $\tau$ | the threshold nearest to $r$ for a given $o$ | §2 |
| $U$ | crossing indicator. Up: $r < \tau \le r^{+}$. Down: $r^{+} < \tau \le r$ | §2 |
| $S$ | stop indicator: 1 if the player's next game of any speed starts more than $\bar d + g$ after this game started, or never within the slice | §2 |
| $g$ | break length in the stop rule; main spec $g = 20$ min, swept from 0 to 24 h in §3.5 | §2, §3.5 |
| $\bar d$ | a generous game length, $2\thinspace(\text{base} + 40 \cdot \text{increment})$ seconds | §2 |
| $h$ | local window: only rows with $\lvert r - \tau \rvert \le h = 25$ enter the comparison | §2 |
| $c$ | stratum: (speed, $\Delta$, game score, $\tau$) | §2 |
| $\theta_o$ | effect of crossing on $P(S = 1)$ at offset $o$ (average effect on the crossers) | §2, §3 |
| $\rho$ | residue of a rating to the nearest multiple of 100, in $[-50, 49]$; $\rho = 0$ is exactly on a multiple | §3.3 |
| $B$ | bunching: excess (or missing) session-final ratings in a residue window, relative to a smooth counterfactual | §3.3 |

Notation notes: $r^{+}$ is what the player sees on screen after the game. Hats mark estimates. All effects are on the probability scale, in percentage points (pp) unless marked relative.

## 1. Data

Byte-capped slices of the standard rated dumps from database.lichess.org, read with the repo's own `python -m fairplay extract --month M --mb N` (unchanged). Every slice starts at the beginning of its month.

| Slice | Role | Compressed bytes read | Games | Time covered (UTC) | SHA-256 of the bytes read |
|---|---|---|---|---|---|
| 2026-10, first 120 MB | development (spec chosen here) | 120,000,000 | 370,142 | Oct 1, 00:00 to 05:10 | `f5e65d16e92350b5…` |
| 2026-09, first 1.5 GB | held-out confirmation | 1,500,000,000 | 4,596,934 | Sep 1, 00:00 to Sep 2, 14:35 | `a597cc9f2820c9cc…` |
| 2026-10, first 2.5 GB | replication (contains the dev slice, about 5% of it) | 2,500,000,000 | 7,643,770 | Oct 1, 00:00 to Oct 3, 14:16 | `d2df511c19ea28d8…` |

The end time is the 99.9th percentile of game start times, because a byte-capped slice has a ragged tail. Full hashes are in each run's `*.manifest.json`, which `run_prep.py` copies next to its CSV. Pulled 2026-11-24.

Analysis rows are player-games that meet all of these:

- Bullet, blitz, rapid or classical lobby/pool games. Arena and Swiss games are a secondary check, because pairing there is not a free choice.
- A rating update happened, with $1 \le \lvert\Delta\rvert \le 20$. The cap removes most provisional games, where $\Delta$ is large.
- No BOT on either side.
- Pre-game rating outside 1400 to 1600. New accounts all start at 1500, which piles up games near the 1500 threshold for reasons that have nothing to do with goals.
- The follow-up window ends before the slice does (right-censoring).

That gives 6.24M rows (556k players) for September and 10.44M rows (683k players) for October. As a check on the data, the next same-speed game's pre-game rating equals $r^{+}$ in 99.8% of cases.

## 2. Design

**Estimand.** $\theta_0$ is the effect, on the crossers, of crossing a multiple of 100 on the probability of stopping.

**Identification.** Take a gain of $\Delta$ in a given speed, with a given score, near threshold $\tau$. Whether that gain crosses $\tau$ depends only on whether $r \in [\tau - \Delta, \tau - 1]$. Compare crossers with non-crossers in the same stratum $c$ whose $r$ lies within $h = 25$ of $\tau$. The identifying assumption: without round-number salience, $P(S = 1)$ is smooth in $r$ over a 50-point window. Losses work the same way, with $U$ meaning $r^{+} < \tau \le r$.

**Estimator.**

$$\hat\theta_o = \frac{1}{N_1} \sum_c n_{1c} \left( \bar S_{1c} - \bar S_{0c} \right), \qquad N_1 = \sum_c n_{1c},$$

over strata that have both crossers ($n_{1c}$, mean $\bar S_{1c}$) and non-crossers ($n_{0c}$, mean $\bar S_{0c}$). This is linear in the $S_i$, so its player-clustered (CR0, $G/(G-1)$) variance is $\sum_g \bigl( \sum_{i \in g} a_i e_i \bigr)^2$. Here $a_i$ is the row's weight in $\hat\theta_o$ and $e_i$ is its residual from its stratum-by-arm mean. That is the cluster-robust sandwich for the regression with stratum-by-arm fixed effects.

**Placebo thresholds.** The estimator is re-run at every offset $o = 0, \dots, 99$. Offsets 26 to 74 (excluding 50) have windows that contain no multiple of 100, so they give an empirical null: how large $\hat\theta$ gets at arbitrary thresholds once rating trends, win streaks and the like are included. This null is conservative, because offsets near 50 pick up a small half-round effect (§3.2), which inflates its SD. The rank-based p-value has a floor of $1/49 \approx 0.02$, so the z-score against the placebo distribution is the more informative number.

**Bunching.** This is the Chetty et al. (2011) style counterfactual. Count session-final ratings by residue $\rho$, fit a cubic in $\rho$ excluding $\rho \in [-10, 14]$, and read the excess above the threshold, $B_{+}$ for $\rho \in [0, 14]$, and the missing mass below, $B_{-}$ for $\rho \in [-10, -1]$. Both are in units of one counterfactual bin. The 95% intervals come from 200 player-level Poisson bootstraps.

**Pre-specification, stated exactly.** The choices above (filters, $h$, the stop rule with $g = 20$ min and the 60-min alternative, the placebo set, the bunching window) were written into `analysis.R` before any outcome was computed on any data. The first outcome numbers came from the 120 MB dev slice at about 13:25 UTC on 2026-11-24. The spec was committed at 13:28 (`c0cbc47`), so the commit came *after* those dev numbers had been seen, and there is no timestamp that proves the choice was made blind. Between the dev run and the commit, the only changes were two added outputs: the 6-hour outcome and the arena check. None of the choices above changed. The September and October runs came after the commit. $g = 20$ min is a convention, an inactivity cutoff of the kind used for web-analytics sessions, and nothing in the data picked it. Since that choice can't be proven blind, §3.5 reports the estimate at every $g$ from 0 to 24 h. Later commits changed figure styling, added the player-subsample option to `run_prep.py`, and added the §3.5 sensitivity analysis.

## 3. Results

### 3.1 Main estimates

All rows are lobby/pool games at $o = 0$. "Base" is the counterfactual stop rate of the crossers.

| Outcome | Direction | 2026-09 held-out: $\hat\theta$ (SE), pp | base | relative | 2026-10 replication: $\hat\theta$ (SE), pp | base | relative |
|---|---|---|---|---|---|---|---|
| stop, 20-min break | up | **+3.74** (0.12) | 26.8% | +14% | **+3.61** (0.09) | 26.8% | +13% |
| stop, 20-min break | down | **−1.21** (0.12) | 32.4% | −4% | **−1.31** (0.09) | 32.3% | −4% |
| stop, 60-min break | up | +3.31 (0.11) | 21.2% | +16% | +3.12 (0.08) | 21.4% | +15% |
| stop, 60-min break | down | −0.95 (0.11) | 26.0% | −4% | −1.05 (0.09) | 26.2% | −4% |
| no game for 6 h | up | +2.28 (0.10) | 12.1% | +19% | +2.17 (0.07) | 12.4% | +18% |
| no game for 6 h | down | −0.62 (0.10) | 14.9% | −4% | −0.61 (0.07) | 15.3% | −4% |
| half-round ($o = 50$) | up | +0.79 (0.11) | 27.1% | +3% | +0.88 (0.09) | 26.9% | +3% |
| half-round ($o = 50$) | down | −0.14 (0.12) | 32.9% | −0.4% | −0.31 (0.09) | 32.8% | −1% |

Treated rows: 185k up and 183k down crossings (Sep), and 314k and 310k (Oct).

![Stop rate by post-game residue, October](results/2026-10/fig1_stop_by_residue.png)

Figure 1 (October; September looks the same). The stop rate after a gain jumps by about 5 to 6 pp exactly at the multiple of 100 and decays over the next ~6 points, which is the typical size of $\Delta$. Just below the threshold, stopping dips. Players who are a few points short keep playing. After a loss, players who land just below a multiple of 100 also stop less: they go back for it.

### 3.2 Placebo thresholds

| | 2026-09 | 2026-10 |
|---|---|---|
| up: $\hat\theta_0$ vs placebo mean (SD) | 3.74 vs 0.14 (0.26) pp, z = 13.7 | 3.61 vs 0.13 (0.25) pp, z = 13.8 |
| down: $\hat\theta_0$ vs placebo mean (SD) | −1.21 vs 0.00 (0.15) pp, z = −8.2 | −1.31 vs 0.02 (0.16) pp, z = −8.4 |
| rank p, two-sided (floor 0.02) | 0.02 both | 0.02 both |

![Crossing effect at every offset](results/2026-10/fig2_placebo_offsets.png)

Figure 2. The round-number estimate (blue) sits far above every placebo offset. Offsets close to 0 or 100 are contaminated by design: their ±25 windows contain the real threshold, so they echo the effect, positively above it and negatively below it. The smooth fade shows the effect is local to the round number. The small bump at $o = 50$ (orange) is a real half-round effect, about a quarter the size.

### 3.3 Bunching of where sessions end

| | 2026-09 | 2026-10 |
|---|---|---|
| excess just above, $\hat B_{+}$ ($\rho \in [0, 14]$), counterfactual bins [95% CI] | 0.56 [0.45, 0.67] | 0.58 [0.50, 0.67] |
| as % of the counterfactual mass in $[0, 14]$ | 3.7% [3.0, 4.5] | 3.9% [3.3, 4.4] |
| missing just below, $\hat B_{-}$ ($\rho \in [-10, -1]$) | −0.55 [−0.62, −0.47] | −0.50 [−0.55, −0.44] |
| session-final ratings counted | 1.81M | 3.02M |

![Bunching of session-final ratings](results/2026-10/fig3_bunching.png)

Figure 3. Sessions end about 7% more often in the first five points above a multiple of 100 than the smooth fit predicts, and 3 to 7% less often in the ten points below. Excess and deficit are about equal in size. Players are not playing more or less overall, they are moving where they stop to just past the threshold.

### 3.4 Heterogeneity (crossing up, 20-min stop, pp, SE)

| Group | 2026-09 | 2026-10 |
|---|---|---|
| multiples of 1000 (1000, 2000, …) | +4.5 (0.3) | +4.4 (0.3) |
| x500 (in practice mostly 2500; 1500 is excluded) | +10.0 (1.1) | +8.9 (0.9) |
| other multiples of 100 | +3.5 (0.1) | +3.4 (0.1) |
| post-game rating < 1200 | +1.9 (0.3) | +1.5 (0.2) |
| 1200 to 1999 | +2.9 (0.2) | +2.9 (0.1) |
| ≥ 2000 | +6.2 (0.2) | +5.9 (0.2) |
| bullet / blitz / rapid | +4.2 / +3.5 / +3.3 | +4.2 / +3.5 / +2.8 |
| arena games (secondary; leaving the arena) | +0.9 (0.3) | +1.4 (0.2) |

The effect grows steeply with rating: players rated 2000 and up react to hundreds three to four times as much as players under 1200. Bigger milestones (2000, 2500) matter more. In arenas, where play continues automatically, the effect nearly vanishes, but leaving after dropping below a hundred is still less likely (−1.6 / −1.7 pp). Full tables, including the down direction, are in `results/*/att_heterogeneity.csv`.

### 3.5 Sensitivity to the stop definition

**How "session over" is defined.** A game counts as the player's last when their next game starts more than $\bar d + g$ after this one started. $\bar d = 2\thinspace(\text{base} + 40 \cdot \text{increment})$ is a generous allowance for the game itself. $g$ is the break. Because $g$ is a free choice (§2), `gap_sensitivity.R` re-runs the exact estimator from `analysis.R` at $g \in \lbrace 0, 5, 10, 20, 30, 60, 120, 360, 720, 1440 \rbrace$ minutes, and reports every value.

**Censoring.** A 24-hour break is only observable for games played at least 24 h (plus $\bar d$ and 10 min) before the slice's end. The curve below therefore uses one common sample for all $g$: the rows whose 24-hour window is fully observed. Differences along the curve then come only from the definition. That sample is smaller: about 66k up-crossings in September (the slice's first ~14 h) and 195k in October (the first ~38 h). `gap_sensitivity.csv` also has an "own" version, where each $g$ keeps every row whose own window is observed. It gives the same picture. Each $g$ also gets its own placebo SD, from 12 placebo offsets (26, 30, …, 74 without 50).

Crossing up, common 24-h sample, pp (SE), relative to the crossers' base, and z against the placebo offsets:

| $g$ | 2026-09: $\hat\theta_0$ | base | rel. | z | 2026-10: $\hat\theta_0$ | base | rel. | z |
|---|---|---|---|---|---|---|---|---|
| 0 | +2.65 (0.21) | 55.8% | +5% | 10.7 | +2.55 (0.12) | 55.2% | +5% | 12.1 |
| 5 min | +3.98 (0.21) | 32.7% | +12% | 12.7 | +3.95 (0.12) | 32.6% | +12% | 13.4 |
| 10 min | +3.87 (0.20) | 30.0% | +13% | 13.5 | +3.82 (0.12) | 30.0% | +13% | 14.8 |
| **20 min (main)** | **+3.57 (0.19)** | 27.0% | +13% | 13.7 | **+3.54 (0.12)** | 27.1% | +13% | 14.9 |
| 30 min | +3.41 (0.19) | 25.0% | +14% | 13.8 | +3.44 (0.11) | 25.1% | +14% | 14.8 |
| 1 h | +3.14 (0.18) | 21.2% | +15% | 16.1 | +3.09 (0.11) | 21.5% | +14% | 16.8 |
| 2 h | +2.66 (0.17) | 17.0% | +16% | 12.0 | +2.67 (0.10) | 17.6% | +15% | 16.0 |
| 6 h | +1.82 (0.14) | 10.7% | +17% | 12.1 | +2.08 (0.09) | 12.0% | +17% | 16.6 |
| 12 h | +1.26 (0.12) | 7.4% | +17% | 12.3 | +1.56 (0.07) | 8.6% | +18% | 15.9 |
| 24 h | +0.64 (0.09) | 3.7% | +17% | 7.7 | +0.78 (0.05) | 4.3% | +18% | 12.3 |

Crossing down, same sample: −1.25, −1.54, −1.36, **−1.18**, −1.04, −0.81, −0.61, −0.50, −0.25, −0.18 pp (Sep) and −1.05, −1.49, −1.47, **−1.31**, −1.23, −1.06, −0.92, −0.60, −0.40, −0.17 pp (Oct), in the same order of $g$. That is −2% relative at $g = 0$ and −3% to −4% for every $g \ge 5$ min. The z-scores run from −2.7 to −7.0 (Sep) and −3.4 to −9.3 (Oct).

![Sensitivity to the stop definition](results/fig4_gap_sensitivity.png)

Figure 4 shows how much the choice of $g$ can move the result:

- **The sign never changes, and every estimate is clearly separated from the placebo offsets.** Crossing up: z from 7.7 to 16.8. Crossing down: |z| from 2.7 to 9.3.
- **The absolute effect depends on $g$, because the base rate does.** Longer breaks are rarer (56% of games count as a "stop" at $g = 0$, 4% at 24 h), so the pp effect shrinks.
- **On the relative scale, the main spec is one of the more conservative choices.** The relative effect is flat or rising: +12% at 5 min, +13% at 20 min, +17–18% at 6 to 24 h. Picking $g$ to maximise the headline would have meant reporting +4.0 pp at 5 min, or +18% at 24 h.
- **$g = 0$ is the one clearly misspecified point.** With no break allowed, an ordinary pause between games (finding an opponent, a short rest) counts as stopping. Most "stops" are then misclassified, which dilutes the effect towards zero.

A second family drops the game-length allowance and uses the raw gap between game starts, $G \in \lbrace 30, 60, 120, 360, 720, 1440 \rbrace$ min. It gives nearly the same numbers: up +3.44, +3.26, +2.73, +1.84, +1.26, +0.65 pp (Sep) and +3.49, +3.14, +2.72, +2.09, +1.55, +0.78 pp (Oct). So $\bar d$ is not doing the work either.

## 4. What a partial slice can and cannot show

- **Can:** within-player, game-level stopping decisions. Each slice holds 1.5 to 2.5 days of complete play, so the 20-min and 60-min session outcomes are well observed. The 6-hour outcome loses the last 6 hours of each slice to censoring, and is handled per row.
- **Cannot:** monthly or long-run behaviour, such as whether a player who stops at 1803 comes back the next week, or whether the effect changes their long-run activity or rating. Each slice also covers only the first days of a month, with the weekday and time-of-day mix that implies (both 1 Sep and 1 Oct 2026 are weekdays). Two different months agreeing to one SE makes a slice artefact unlikely, but the full-month runs in §6 are the real check.
- **Stopping is inferred**, from the gap to the player's next game start (sensitivity in §3.5). PGN headers carry a start time but no end time, so $\bar d$ is a generous allowance for game length. Misclassification is non-differential with respect to crossing. It could only matter through the game's length, which is held fixed within a stratum through speed (time control varies a little within a speed).
- **Causal reading.** Under the smoothness assumption, $\hat\theta_0$ is the effect of seeing the rating land on the other side of a round number. Streaks, tilt and fatigue are smooth in $r$, and the placebo offsets bound how much they can produce (SD 0.25 pp). What the design cannot separate is *why* a round number matters: a goal reached, a natural stopping cue, or avoiding the risk of falling back below. The chasing result after down-crossings and the dip just below the threshold both point to goals, as with marathon runners.
- **Provisional ratings** are not flagged in the dumps. The $\lvert\Delta\rvert \le 20$ cap and the 1400 to 1600 exclusion remove most of them, not all.

The references are cited from memory and not re-checked in this session: Pope & Simonsohn (2011), *Psychological Science*; Allen, Dechow, Pope & Wu (2017), *Management Science*; Chetty, Friedman, Olsen & Pistaferri (2011), *QJE*; Kleven (2016), *Annual Review of Economics*.

## 5. Why this matters for fair play

If round numbers are goals, the pressure to reach one is highest just below it. That gives a testable, pre-registrable fair-play question for later: are engine-assisted games (or later bans) concentrated in games played a few points below a multiple of 100, compared with games just above? That needs outcome data, so the rule from the main study applies: write the analysis plan before looking. This study supplies the behavioural baseline, a measurable goal-gradient in ordinary play, without touching any outcome.

## 6. Reproduce and scale up

From the repo root on Debian, with the pipeline's editable install and R with `data.table`:

```bash
# 1. a slice (or reuse a full month already extracted to data/games/month=YYYY-MM)
python -m fairplay extract --month 2026-09 --mb 1500 --out-root data/rn_slices

# 2. prep: one row per player-game, written to CSV (about 8 s per 1.5 GB slice)
python studies/round_numbers/run_prep.py data/rn_slices/month=2026-09 out/round_numbers/2026-09.csv

# 3. analysis: tables, figures and results.json (a few minutes for 6M rows with 200 bootstraps)
Rscript studies/round_numbers/analysis.R out/round_numbers/2026-09.csv out/round_numbers/2026-09 "2026-09 first 1.5 GB" 200
```

For a **full month** (the months David already extracted, 2024-12 to 2025-07), subsample players so the CSV fits in R memory. The third argument keeps 1 in K players by hash, with all of their games:

```bash
python studies/round_numbers/run_prep.py data/games/month=2025-03 out/round_numbers/2025-03_k10.csv 10
Rscript studies/round_numbers/analysis.R out/round_numbers/2025-03_k10.csv out/round_numbers/2025-03_k10 "2025-03 full, 1 in 10 players" 200
```

Worthwhile next runs:

1. Full months across 2024-12 to 2025-07, for stability over time and a check on weekend vs weekday composition.
2. A return-time analysis on full months: do players who stop just above a threshold come back later than other stoppers?
3. A per-player version that uses each player's own number of crossings, to see whether a minority of goal-setters drives the effect.

## 7. Files

| File | What |
|---|---|
| `prep.sql` | DuckDB SQL: player-game rows, gap to next game, censoring margin |
| `run_prep.py` | runs `prep.sql` on one extract slice, with optional player subsampling |
| `analysis.R` | estimator, placebo offsets, heterogeneity, bunching, figures (base R + data.table) |
| `gap_sensitivity.R`, `gap_plot.R` | §3.5: the same estimator over stop definitions from 0 to 24 h, and Figure 4 |
| `results/2026-09/`, `results/2026-10/` | `results.json`, CSV tables (including `gap_sensitivity.csv`), figures, manifests for each slice |

**AI assistance.** David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content.
