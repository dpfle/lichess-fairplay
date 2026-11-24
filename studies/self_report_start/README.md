# Self-reported starting ratings: how much early adversity would they remove?

> **Stage: INFER (simulation)**, calibrated on **DESCRIBE**-stage, outcome-free summaries.
> Reads no ban, ToS or closure outcome. Follow-up "Study E" in `docs/landscape.md`;
> it supplies the `share_removed` input of `R/prevention_calculator.R`.

**Headline.** In a simulation calibrated on 214 real new Lichess rapid players, a Chess.com-style
self-reported start (four levels; players overrate themselves by 100 points on average and 20%
skip the question) cuts the share of new players **crushed in their first 10 games** (7 or more of
10 points dropped) from **32% to 25%**, a **23% cut (assumption interval −7% to 53%)**, and
removes **24% (−9% to 53%) of the excess early adversity** that a correctly rated start would
avoid. How honestly people answer decides almost everything: calibrated answers would remove 62%,
and strong overconfidence can make things worse than today. A plain lower default for everyone
(1250) removes more of the newcomer's excess (47%, 29% to 59%) but doubles the easy wins strong
newcomers take off established players. With an *illustrative* Study 1 effect of OR 1.10 per
point of $A$, the base-case self-report would prevent **2.7% (−1.2% to 6.3%)** of reachable
new-account cheating, about 590 flags and 29,000 games against a cheater a year on Lichess. The
link from adversity to cheating is Study 1's job and is not estimated here.

## Contents

- [0. Notation](#0-notation)
- [1. Question](#1-question)
- [2. Model](#2-model)
- [3. Calibration](#3-calibration)
- [4. Policies compared](#4-policies-compared)
- [5. Results](#5-results)
- [6. Link to the prevention valuation](#6-link-to-the-prevention-valuation)
- [7. What is assumed](#7-what-is-assumed)
- [8. Limitations](#8-limitations)
- [9. Reproduce](#9-reproduce)
- [10. Handoff: what to do next locally](#10-handoff-what-to-do-next-locally)

## 0. Notation

Greek letters are latent (true) quantities; Latin letters are what Lichess displays or what
the PGN/API records. So $\eta_i$ is a player's true strength, and $R_{ij}$ is the rating
Lichess shows, which is our noisy, lagging proxy for it. $\theta$ keeps its meaning from the
analysis plan (Study 1's log odds ratio), which is why true strength is $\eta$ and not $\theta$.
In the R code, the true-strength vector is `eta`.

| Symbol | Meaning |
|---|---|
| $i$, $j$ | New player; their $j$-th rated rapid game (rating-updating games only, as in plan §3.2) |
| $\eta_i$ | **True strength**: the rating player $i$ would settle at among established players (latent) |
| $R_{ij}$, $\mathrm{RD}_{ij}$ | Displayed rating and rating deviation *after* game $j$ (observed rating; RD is not in the PGN) |
| $R_{i0}$, $\mathrm{RD}_{i0}$ | Starting rating and RD. Status quo: 1500 and 500 |
| $v_i$ | Virtual rating used to pair game 1. Status quo: 1450 (data_facts P2) |
| $X_{ij}$ | Pairing rating drawn for a provisional player: $N(c, (\kappa \cdot 0.3\,\mathrm{RD})^2)$ truncated to $c \pm \mathrm{RD}$, with $c = v_i$ for $j=1$, else $R_{i,j-1}$ |
| $R^{o}_{ij}$, $\eta^{o}_{ij}$ | Opponent's displayed rating $X + \gamma(1500 - X) + N(0, \sigma_m^2)$ and true strength $R^o + N(0, \sigma_o^2)$ |
| $p_{ij}$ | True expected score, $\mathrm{logit}^{-1}\{(\eta_i - \eta^o_{ij} \pm 11.8)/173.7\}$ ($\pm$ = colour) |
| $O_{ij}$ | Result (1, ½, 0). Draw probability $d_0 \cdot 4p(1-p)$, so $E[O_{ij}] = p_{ij}$ |
| $K$, $N$ | Early window ($K=10$, grid 5/15) and settling game ($N=20$), as in the plan |
| $A_i$ | **Exposure as in the plan (§4)**: points dropped in the first $K$ games, $\sum_{j\le K}(1-O_{ij})$ |
| $\bar{A}_i$ | **Expected points dropped**, $\sum_{j\le K}(1-p_{ij})$: $A_i$ without the result noise ("expected losses") |
| $\mathrm{crushed}_i$ | $1\{A_i \ge 7\}$ at $K=10$: a binary "rough start" |
| $E^{+}$, $E^{-}$ | **Excess adversity** $\mathrm{mean}_i\,(\bar A_i - \bar A_i^{\text{oracle}})_+$ and **easy-win deficit** $\mathrm{mean}_i\,(\bar A_i^{\text{oracle}} - \bar A_i)_+$, same players and random stream under each policy |
| $T_i$ | **Convergence time**: first game $j$ with $\lvert R_{ij} - \eta_i \rvert \le 100$ |
| $\sigma_m, \kappa, \gamma$ | Pool matching slack, realised/nominal spread of the pairing draw, pull of opponents toward the middle of the pool (fitted) |
| $\sigma_o, \mathrm{RD}^o, d_0, u$ | Opponent mis-rating SD, opponent RD, draw rate, share of "untrusted" new accounts (assumed, varied) |
| $a_1..a_4$ | Self-report level anchors: 800, 1100, 1500, 1900 |
| $\lambda, b, \sigma_r$ | Self-assessment slope, bias and noise: the player's guess is $1500 + \lambda(\eta_i - 1500) + b + N(0,\sigma_r^2)$, and they pick the nearest anchor |
| $s_{\text{skip}}, s_{\text{sb}}$ | Share who skip the question (get 1500), share who pick the lowest level whatever their strength (sandbaggers) |
| $\theta$ | Study 1's primary estimand: log odds ratio of a flag per point of $A$ (plan §1). Not estimated here |
| $\rho$ | Relative cut in cheating among reachable accounts, the calculator's input |

## 1. Question

Every new Lichess account starts each perf at 1500 with RD 500 (data_facts R1), and its first
pool game is paired as a virtual 1450 (P2). Most new players are weaker than that, so their first
games are mismatches until the rating falls to where they belong. Chess.com instead asks new
players to pick a level. If Lichess did the same, **how much of that early adversity would go
away**, measured the way Study 1 measures it ($A$, points dropped in the first $K=10$ games), as
expected points dropped $\bar A$, and as convergence time $T$?

This is the first link of the pitch only: start rule → early adversity. Whether early adversity
causes cheating is Study 1's question ($\theta$), and nothing here estimates it.

## 2. Model

A Monte Carlo of each new player's first 50 rated rapid games (`R/simulate.R`), with Lichess's
rules as read from the source and recorded in `docs/data_facts.md`:

- **Rating update** (`R/glicko2.R`): Glicko-2 as in scalachess `RatingCalculator` and lila
  `Glicko.scala`: one game per rating period, $\tau = 0.75$, colour advantage 11.78 points,
  rating floor 400, RD clamped to [45, 500], volatility capped at 0.1, at most 700 points per
  game. Check: replaying the 4,280 observed games of the 214 calibration accounts that reach 20
  games, starting each at 1500/500 and feeding the observed opponents, colours and results,
  reproduces the observed rating after each game to a **median error of 9 points at game 1
  (against a median change of 240) and 2–4 points from game 3 on**
  (`results/calibration_replay_check.csv`). The residual comes from the unknown opponent RD.
- **Pairing**: pool games follow P1–P3 (provisional players get a random pairing rating; the
  first game is centred on the virtual 1450; a share $u$ of "untrusted" accounts is paired 100
  lower with half the spread). The opponent found is pulled toward the middle of the pool
  ($\gamma$) with matching slack $\sigma_m$, and the realised spread of the draw is $\kappa$ times
  the nominal $0.3\,\mathrm{RD}$. A share $q_{np} = 17\%$ of games are not pool games (arena,
  swiss, seeks, friends; the API `source` field in the calibration sample), and their opponents
  are spread far more widely: SD 290 around the player's own rating, against 60–120 for pool games.
- **Results**: Bradley–Terry on true strengths on the Glicko scale, with a small draw rate.
- **Start rules** (§4) change only $R_{i0}$, $\mathrm{RD}_{i0}$ and $v_i$.

All policies are run on the same simulated players with the same random stream (common random
numbers), so the policy contrasts carry little Monte Carlo noise.

## 3. Calibration

**Data (outcome-free).** 1,200 accounts sampled at random (seed 20261124) from the 1,805 fresh
rapid starters (first rapid game at 1500 with $\lvert$RatingDiff$\rvert \ge 100$) in the first
400 MB of the **2025-06** dump, a month Study 1 already excluded because the plan checks saw
its closure status. One `/api/games/user` call each (rated games 2025-03-01 to 2025-09-01).
No `/api/users` call, no ToS field. 108 returned 404 (closed), 416 had played before June or
started in another perf, and **676 are new and rapid-first**; 311 reach 10 rated rapid games
and **214 reach 20**, Study 1's eligibility rule. The fit uses those 214 (4,280 games).

**Fit.** Simulated minimum distance (`R/calibrate.R`): 22 summaries of the status-quo first 20
games (mean score by game block, mean rating after games 1/3/5/10/20, deciles of the rating
after game 20, SD of the opponent offset by game block, mean offset by own rating band), weighted
by inverse bootstrap variance, matched by Nelder–Mead with common random numbers.

| Parameter | Fitted | What it says |
|---|---|---|
| $\eta$: mean, SD, skew shape | **1,250**, **397**, 0.37 | The typical new player who sticks to 20 games is 250 points weaker than the 1500 start; a quarter are below ~990 |
| $\kappa$ | 0.91 | Pool pairing spread is close to the nominal $0.3\,\mathrm{RD}$ |
| $\sigma_m$ | 34 | Pool matching slack |
| $\gamma$ | 0.07 | Opponents found sit 7% of the way toward 1500 |

All 22 targets are within 2.3 bootstrap SEs except one (mean offset for players rated
1100–1499: −9 observed, +5 simulated; `results/calibration_fit_vs_observed.csv`).
**Checks not used in the fit** (`results/calibration_checks.csv`): mean $A$ 5.85 observed vs
5.78 simulated; SD of $A$ 1.94 vs 1.87; first-game opponent offset −53 vs −47 (the virtual-1450
rule predicts about −50); median $\lvert$RatingDiff$\rvert$ at games 1/3/10/20 of 240/101/35/18
vs 221/102/36/21. The one clear miss is $\mathrm{sd}(A \mid R_{20})$, 1.38 vs 1.09 (§8).

## 4. Policies compared

| Policy | Start $R_{i0}$ | RD | First pairing $v_i$ |
|---|---|---|---|
| `status_quo` | 1500 | 500 | 1450 |
| `fixed_median` | the median new player's strength, rounded to 50 (one number for everyone) | 500 | start − 50 |
| `self_report` | nearest of 800 / 1100 / 1500 / 1900 to the player's own guess; $\lambda=0.7$, $b=+100$, $\sigma_r=200$, 20% skip (get 1500), 2% sandbag (pick 800) | 500 | start − 50 |
| `self_report_median_default` | as `self_report`, but skippers get the `fixed_median` start | 500 | start − 50 |
| `self_report_rd350` | as `self_report`, with starting RD 350 (a "more confident" start) | 350 | start − 50 |
| `self_report_honest` | calibrated guesses: $\lambda = 1$, $b = 0$, $\sigma_r = 150$, nobody skips or sandbags | 500 | start − 50 |
| `oracle` | true strength $\eta_i$: the best any start rule could do while keeping RD 500 | 500 | $\eta_i$ |

The anchors are a Lichess-scale reading of Chess.com's levels (New / Beginner / Intermediate /
Advanced at 400 / 800 / 1200 / 1800 there; Lichess rapid runs a few hundred points higher at the
low end). They are an assumption; the handoff lists a grid over them as a next step.
The base-case self-assessment ($\lambda = 0.7$, $b = +100$: weak players overrate themselves,
strong players underrate) follows the general self-assessment literature, not any chess data;
it is the single most influential assumption (§5.3).

## 5. Results

### 5.1 Base case (100,000 simulated players, `results/policies_base.csv`)

| Policy | Mean $A$ | Crushed ($A \ge 7$) | Excess adversity $E^+$ | Easy-win deficit $E^-$ | Lopsided vs newcomer / vs opponent, first 20 games | Convergence $T$, mean (median) | RMSE of $R_{10}$ |
|---|---|---|---|---|---|---|---|
| `status_quo` | 5.78 | **32.4%** | 0.97 | 0.33 | 1.56 / 0.56 | 6.8 (3) | 134 |
| `fixed_median` (1250) | 5.02 | 19.4% | 0.53 | **0.64** | 0.89 / **0.95** | 6.0 (3) | 126 |
| `self_report` | 5.55 | **24.5%** | 0.73 | 0.32 | 1.07 / 0.52 | 5.4 (2) | 121 |
| `self_report_median_default` | 5.39 | 21.8% | 0.64 | 0.38 | 0.93 / 0.60 | 5.2 (2) | 119 |
| `self_report_rd350` | 5.66 | 28.1% | 0.84 | 0.32 | 1.09 / 0.48 | 5.7 (3) | 121 |
| `self_report_honest` | 5.10 | 12.1% | 0.37 | 0.40 | 0.62 / 0.55 | 4.4 (2) | 112 |
| `oracle` | 5.14 | 9.8% | 0 | 0 | 0.55 / 0.46 | 4.9 (3) | 110 |

"Lopsided" = a game the newcomer's true expected score puts below 0.1 (against them) or above
0.9 (against their established opponent). A correctly rated start still leaves 9.8% of players
"crushed" through luck alone, which is the floor any start rule faces.

**Why the mean of $A$ barely moves.** $A$ is two-sided. A wrong start hurts weak players (too
many losses) and flatters strong ones (too many wins), and a better start moves both toward
about $K/2$. Under the status quo the mean of $A$ is 6.4 for players below 1500 and 3.9 above;
self-report moves them to 6.0 and 4.4. The mismatch, not the average, is what a start rule
fixes, so the headline uses the crushed share and the excess adversity $E^+$. One more number
for Study 1: true strength explains **66%** of the variance of $A$ under the status quo
($R^2$ of $A$ on a spline in $\eta$). That is the deterministic part that conditioning on $S$
removes, so Study 1 identifies its effect from the remaining third.

**Who benefits** (`results/policies_by_band.csv`). Players truly below 1000 are 26% of the
eligible population. Under the status quo **79%** of them are crushed, they drop 7.7 points of
10 and meet 3.9 lopsided games in their first 20. Self-report brings that to 51%, 6.7 points and
2.0 games; an honest self-report to 25%, 5.8 and 0.9. The oracle still leaves 19%.

**Three design lessons.**

1. **Self-assessment quality decides it.** `self_report_honest` removes 62% of the excess
   adversity, the base case 25%. Each extra 100 points of average overstatement costs about 13
   points of that share, and each 0.1 off the slope $\lambda$ about 5 (regression over the
   assumption draws).
2. **A lower RD makes it worse.** Starting a self-reported rating at RD 350 slows the correction
   of wrong picks: 28% crushed against 24.5% with RD 500. Keep RD 500.
3. **A plain lower default is a strong competitor, with a cost.** Starting everyone at the median
   new player's strength (1250) removes more of the newcomer's excess (45%) than the base-case
   self-report, but it hands the mismatch to established players: the easy-win deficit doubles
   (0.33 to 0.64), and newcomers truly at 1700+ win 3.5 lopsided games of their first 20 against
   2.0 today. Self-report does not: its $E^-$ stays near today's (median 0.36 against 0.33 over the
   assumption draws) and is below the fixed default's in every draw.
   Combining them (self-report, with skippers at 1250) is the best of the realistic options here.

### 5.2 Convergence

Mean games until the rating is within 100 points of true strength fall from 6.8 to 5.4 with
self-report (4.4 honest; 4.9 for the oracle, whose RD-500 start still swings early). The median
is already 2–3 games under every rule, because RD 500 moves ratings fast: the gain is in the
tail of players who start far from 1500. RMSE of the rating after game 10 falls from 134 to 121.

### 5.3 Over the assumptions (400 draws × 20,000 players, `results/assumption_summary.csv`)

Median and 2.5–97.5% range over the draws in §7. These are **assumption intervals**, not
confidence intervals: they show how much the answer depends on what we had to assume.

| Quantity | Status quo | Self-report | Relative cut |
|---|---|---|---|
| Crushed share | 31.7% (23.9 to 41.6) | | **22.8% (−6.5% to 52.7%)** |
| Excess adversity $E^+$ removed | | | **23.7% (−8.8% to 52.9%)** |
| Mean $A$ among players below 1500 | | | 7.4% (0.1% to 15.1%) |
| Mean $A$, everyone | | | 4.4% (−2.5% to 10.9%) |
| Lopsided games against the newcomer (first 20) | 1.56 (1.14 to 2.23) | 1.16 (0.73 to 1.76) | |
| Convergence $T$, mean games | 6.5 (5.6 to 7.9) | 5.5 (4.6 to 6.6) | |
| `fixed_median`: excess adversity removed | | | 46.8% (29.2% to 59.1%) |

In 10% of the draws self-report makes things *worse* than today. Those are the draws with strong
overconfidence and many skippers. Self-report beats the lower fixed default on the newcomer's
side in only 10% of the draws, mostly those with near-unbiased, well-sorted guesses (in those
draws the median $b$ is −13 and the median $\lambda$ 0.90).

**What drives the range** (`results/assumption_drivers.csv`, standardised coefficients for the
share of $E^+$ removed): self-assessment bias $b$ −0.71, slope $\lambda$ +0.54, skip share −0.23,
true-strength mean shift −0.20, noise $\sigma_r$ −0.17. Everything about the opponent pool, draws
and untrusted pairing is below 0.03. So the uncertainty is almost entirely about **how people
answer the question**, which a Chess.com data pull or a small Lichess A/B test of the sign-up
question could measure directly. The rating mechanics are not the weak point.

### 5.4 Side finding: crushed starters stop playing (DESCRIBE)

Among the 408 new rapid-first accounts with at least 5 rated rapid games
(`R/describe_retention.R`, `results/retention_by_A5.csv`), the share that goes on to 20 games is
52% for those who dropped at most 1.5 points of their first 5, 59% for 2–3.5, and **42% for
4–5**. Adjusting for the rating after game 5 with a spline, the odds of reaching 20 games fall by
a factor of 0.73 per point dropped (Wald 95% 0.56 to 0.97). This is descriptive only. Strength and
interest drive both, the rating after game 5 is itself a function of those results, and closed
accounts are missing. It does point to a second, retention benefit of a better start, and it
means Study 1's $N=20$ eligibility rule selects on early adversity (plan §9 already reports
survival to $N$ by $A$).

## 6. Link to the prevention valuation

`R/link_valuation.R` sources `R/prevention_calculator.R` and feeds it the simulation. The odds
ratios are **placeholders until Study 1 reports**; the simulation supplies only the start → $A$
link, and the plan's transfer assumption (§1) carries it to cheating.

**Route 1, g-computation (recommended).** If the log-odds of being flagged rise by $\theta$ per
point of $A$, the policy cuts a rare outcome by
$\rho = 1 - E[e^{\theta A^{\text{self-report}}}] / E[e^{\theta A^{\text{status quo}}}]$, over
the whole simulated distribution of $A$. Per year for Lichess, at the calculator's default inputs
(`results/valuation_route1.csv`):

| OR per point of $A$ (illustrative) | $\rho$, median (assumption interval) | Flags avoided | Games vs a cheater avoided | Moderator hours |
|---|---|---|---|---|
| 1.05 | 1.3% (−0.7% to 3.1%) | 290 | 14,000 | 58 |
| 1.10 | 2.7% (−1.2% to 6.3%) | 590 | 29,000 | 120 |
| 1.20 | 5.6% (−2.0% to 12.6%) | 1,210 | 61,000 | 250 |

**Route 2, the calculator's `policy_reduction()`** with a binary rough start (crushed): exposed
share $p = 0.317$ and `share_removed` $= 0.228$ (the relative cut in the crushed share, −0.065 to
0.527) from the simulation. With the doc's worked-example RR of 1.20 (1.05 to 1.38) that gives
$\rho$ = 1.4% (0.4% to 2.5% over the RR interval alone), about 290 flags and 15,000 games a year
(`results/valuation_route2.csv`). Route 2 is cruder: it ignores how far below the threshold the
policy moves people. Use Route 1 with Study 1's $\hat\theta$ and its interval when it exists.

**What changes in `docs/prevention_valuation.md`.** Its worked example assumed a policy that
"removes half the excess adversity". The simulation says about a quarter for a realistic
self-report (−9% to 53%), about 60% for an honest one, and about 45% for a lower fixed default.
The doc is left unchanged here; the handoff lists the edit.

## 7. What is assumed

| Input | Base | Range in §5.3 | Basis |
|---|---|---|---|
| Rating rules (start, RD, $\tau$, caps, colour) | Lichess source | fixed | **[V]** data_facts R1–R4; replay check §2 |
| Pairing rules (random draw, virtual 1450, untrusted −100) | Lichess source | fixed | **[V]** data_facts P1–P3 |
| True strength $\eta$: skew-normal | fitted | 32 bootstrap refits | calibrated, §3 |
| Pool pairing $\sigma_m, \kappa, \gamma$ | fitted | bootstrap | calibrated, §3 |
| Non-pool share and spread $q_{np}, \sigma_{np}$ | 17%, 290 | fixed | **[measured]** calibration sample |
| Opponent mis-rating $\sigma_o$ | 50 | 25–100 | ASSUMPTION |
| Opponent RD in the update | 60 | 45–110 | ASSUMPTION (replay check fits 60 for established opponents) |
| Draw rate $d_0$ | 0.06 | 0.03–0.09 | ASSUMPTION |
| Untrusted share $u$ | 10% | 0–20% | ASSUMPTION (Lichess does not publish it) |
| Self-assessment slope $\lambda$ | 0.7 | 0.4–1 | ASSUMPTION |
| Self-assessment bias $b$ | +100 | −50 to +250 | ASSUMPTION |
| Self-assessment noise $\sigma_r$ | 200 | 100–350 | ASSUMPTION |
| Skip share $s_{\text{skip}}$ | 20% | 0–40% | ASSUMPTION |
| Sandbag share $s_{\text{sb}}$ | 2% | 0–5% | ASSUMPTION |
| Anchors | 800/1100/1500/1900 | fixed | ASSUMPTION (Chess.com levels, Lichess scale) |

The Monte Carlo varies the ASSUMPTION rows independently and uniformly over their ranges, and
draws the calibrated rows from their bootstrap refits; 400 draws of 20,000 players. The
calibration holds $\sigma_o$, $\mathrm{RD}^o$, $d_0$ and $u$ at their base values, so varying them
afterwards without refitting widens the intervals slightly; that is deliberate.

## 8. Limitations

- **Calibration population.** Accounts that reach 20 rated rapid games within three months (Study
  1's eligible population). Players who quit earlier are not in the fit; if the policy keeps
  more of them playing (§5.4 suggests crushed starters quit more), the benefit is understated.
- **Closed accounts are missing.** 108 of the 1,200 sampled accounts (9%) returned 404 (closed),
  so the calibration sample under-represents accounts that were later closed, including cheaters.
  The sample is from 2025-06, which Study 1 had already excluded because the plan checks saw its
  closure status, so this pull reveals no new outcome information about any cohort month.
- **Small sample.** 214 accounts reach 20 games. The intervals carry this through the bootstrap.
- **Within-skill noise is too small in the simulation.** $\mathrm{sd}(A \mid R_{20})$ is 1.38
  observed against 1.09 simulated: real early games have more luck (or more variation in
  opponents, tilt, learning) than the model. The policy contrasts are about the *systematic*
  part, which the model fits (mean and SD of $A$ match), so this matters little for the headline
  but it means the simulation is not a good tool for Study 1's power calculations.
- **Static strength.** $\eta_i$ does not change over 50 games. Beginners improve; a self-reported
  start that is right at game 1 could be too low by game 30.
- **Opponents are established players.** Pool opponents are drawn as established, correctly
  rated players. In reality some are other provisional players, often overrated themselves.
- **No behavioural response.** Who skips, who sandbags and who overrates are fixed shares. A
  self-report option invites **sandbagging** (picking the lowest level to farm wins), which is
  itself a fair-play problem: the `lop_opp` column counts the lopsided games it inflicts on
  established players.
- **Untrusted pairing** is applied while an account has at most 10 losses; the real rule also has
  a 15-day and a trust-signal component (P3), not modelled.
- **The transfer assumption** (plan §1) is needed to carry the result to cheating: adversity from
  a badly set start acts like the adversity from pairing luck that Study 1 measures.

## 9. Reproduce

From the repo root, on Debian with R ≥ 4.3 (base R plus `splines`, `parallel`) and Python 3 with
`zstandard`:

```bash
bash studies/self_report_start/run_all.sh
```

| Step | Script | Stage | Time (4 cores) |
|---|---|---|---|
| 1 | `calib/pull_calibration.py` — sample 1,200 fresh rapid starters from the first 400 MB of the 2025-06 dump (seed 20261124), one `/api/games/user` call each; raw NDJSON cached in `data/selfreport/cache/` (gitignored, holds usernames) | WRANGLE | ~45 min (Lichess rate) |
| 2 | `calib/flatten_calibration.py` — new, rapid-first accounts; one row per rating-updating rapid game; no identifiers | WRANGLE | seconds |
| 3 | `R/calibrate.R` — targets, simulated minimum-distance fit, 32 bootstrap refits, checks | DESCRIBE + INFER | ~10 min |
| 4 | `R/describe_retention.R` — reach-20 share by early adversity | DESCRIBE | seconds |
| 5 | `R/run_policies.R` — base case (100,000 players) and 400 assumption draws | INFER | ~5 min |
| 6 | `R/link_valuation.R` — the calculator's inputs and outputs | INFER | seconds |

Recorded: `calib/manifest_pull.json` (dump month, byte range, sample size, seed, pull time),
`calib/flatten_counts.json`, the SHA-256 of `sequences.csv` below, and `results/sessionInfo_*.txt`.
Every number in this README is in a CSV under `results/`.

The SHA-256 of the flattened calibration file used for every number here
(`data/selfreport/sequences.csv`, 18,468 rows, pulled 2026-11-24 13:24–14:10 UTC) is
`de5f901de02322bb05b98a6437e430060293ebc25d98d0bcb48bd56a7887087b`. A re-pull will differ
slightly (accounts closed since then return 404).

## 10. Handoff: what to do next locally

Ordered by value. None needs the cloud; all run on David's machine with `run_all.sh` as the base.

1. **Measure the self-assessment, since it drives everything (§5.3).** Two outcome-free routes:
   (a) a small Lichess forum/Discord survey or A/B of the sign-up question ("pick your level",
   then compare with the rating after 20 games); (b) published or scraped Chess.com level picks
   against later ratings, if any exist. Either pins down $\lambda$, $b$ and the skip share and
   collapses most of the interval.
2. **Grid over the anchors and the number of levels.** `start_self_report(anchors = …)` takes any
   vector; try 3 to 6 levels and a lower bottom level (600). Cheap: edit `ANCHORS` in
   `R/run_policies.R`.
3. **Bigger calibration sample.** `pull_calibration.py --n 1805` uses every starter in the slice;
   `--bytes 1200000000` triples the slice. More accounts would tighten the true-strength fit and
   the retention table. About 1 hour per 1,500 accounts at Lichess's rate.
4. **Learning.** Let $\eta_i$ drift upward over the first 50 games (e.g. +5 per game for weak
   players) and check whether a self-reported start that is right at game 1 becomes too low.
5. **Provisional opponents.** Draw a share of pool opponents as other new players (overrated
   themselves). Expected to reduce adversity under every rule, roughly equally.
6. **Update `docs/prevention_valuation.md`**: replace "removes half the excess adversity" in the
   worked example with the §6 numbers and link this README. Left for a separate small PR so this
   one only adds a folder.
7. **When Study 1 reports**, run Route 1 of `R/link_valuation.R` with $\hat\theta$ and its
   interval instead of the placeholder odds ratios (add a `c(est, lo, hi)` vector and propagate
   it jointly with the assumption draws).

**AI assistance.** David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content.
