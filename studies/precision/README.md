# Study 1 precision: why three cohort months are enough

> **Stage: spec** (design-stage simulation). Reads **no** outcome data for the cohort. Supports
> the dated clarification and amendment of 2026-11-24 in the Study 1 plan
> ([`docs/analysis_plan.md`](../../docs/analysis_plan.md) §3.3, §8.5, §8.6, §15.2) and the
> paper's "Why three months" paragraph (`paper/sections/data.tex`).

**Headline.** Three cohort months are enough for every Study 1 estimate that more data could help. With about 79k accounts open at $T$ and an observed flag rate of 1%, the primary model detects an OR of **1.08 per game-point** (80% power, one-sided 0.025), and an OR of 1.10 with 96% power (74% at a 0.5% flag rate). Past three months, sampling error stops mattering: with the plan's prior on detection bias, $\log r \sim N(0, 0.1^2)$, the 95% half-width is ±0.202 at three months and ±0.198 at twelve, **2% narrower for four times the data**. The natural experiment is underpowered at any feasible window (MDE 1.44 at three months, 1.20 at twelve; about 43 months to detect 1.10). A Monte Carlo check with the plan's own estimators confirms the approximation (within 3%) and shows the exact detection-bias correction costs at most 2% in SD. For §8.6, about 14 equal moderator cells are estimable on their own at a 1% flag rate.

## Contents

- [0. Notation](#0-notation)
- [1. Question](#1-question)
- [2. Inputs (all outcome-free)](#2-inputs-all-outcome-free)
- [3. Method](#3-method)
- [4. Results](#4-results)
- [5. Heterogeneity: how many cells are estimable](#5-heterogeneity-how-many-cells-are-estimable)
- [6. Secondary exposure: rating lost](#6-secondary-exposure-rating-lost)
- [7. Why rapid](#7-why-rapid)
- [8. What is assumed or unverified](#8-what-is-assumed-or-unverified)
- [9. Reproduce](#9-reproduce)

## 0. Notation

Symbols keep their meaning from the Study 1 plan (§0 there).

| Symbol | Meaning |
|---|---|
| $\theta$ | Primary estimand: log-OR of a flag ($Y^{\ast}$) per game-point of early adversity $A$ ($K=10$), given $S$ and $X$ |
| $n$ | Accounts in the primary model: eligible × kept by the reverse-causation cut × open at $T$ |
| $p$ | **Observed** flag rate among open accounts (not the true cheating rate; $p = \mathrm{Se} \cdot P(C=1)$ when $\mathrm{Sp}=1$) |
| $\sigma_{A\mid S}$ | SD of $A$ given the settled rating $S$ (1.38, plan checks) |
| $\mathrm{SE}$ | $[n\thinspace p(1-p)\thinspace\sigma^2_{A\mid S}]^{-1/2}$, the rare-outcome information approximation of plan §8.5 |
| MDE | Minimum detectable OR per point, $\exp\lbrace(z_{0.975}+z_{0.8})\thinspace\mathrm{SE}\rbrace$: 80% power, one-sided $\alpha=0.025$ |
| $Z^{(1)}$, $\pi$ | First-game pairing offset (hundreds of points); first stage $dA/dZ^{(1)}$ given $S$ |
| $r$, $\omega$ | Detection ratio per point ($\mathrm{Se}(A)=\mathrm{Se}_0 r^A$) and the SD of the plan's prior $\log r \sim N(0, \omega^2)$, $\omega = 0.1$ |

*Notation choice:* $p$ is deliberately the *observed* rate, because only detected flags carry
information about $\theta$; a correction with known $\mathrm{Se}$ does not create events.

## 1. Question

David asked whether the docs justify the three-month cohort window, and why three months should
be strong enough. Plan §3.3 already gave two reasons (one pairing regime after January 2025;
about 18 months of detection time before $T$), and §8.5 a small MDE table. Missing were: the
precision after the §10 detection-bias corrections, the natural experiment's precision, and why
*more* months would not help.

## 2. Inputs (all outcome-free)

`results/inputs.csv` lists each with its source; V = measured outcome-free, A = assumption.

| Input | Value | Source |
|---|---|---|
| Eligible accounts per month | 26k–34k (mid 30k) | V: `docs/plan_checks.md` item 4 |
| Kept by the reverse-causation cut | 97.5% | V: plan_checks item 6 |
| Open at $T$ | 90% | V: 10% of non-cohort 2025-06 starters unavailable (plan_checks item 2) |
| $\sigma_{A\mid S}$ | 1.38 | V: plan_checks item 1 (163 accounts) |
| Flag rate among open accounts | 3 of 262 = 1.1% (exact 95% CI 0.2%–3.3%) | V, **out of cohort**: 2025-06 starters, all of them, not only those reaching $N=20$; already seen in the plan checks |
| SD of $Z^{(1)}$ | 1.47 hundred points | V: plan §7 item 6 (2025-03 slice, exposure only) |
| Pool share of first games | 79% | V: share of first-10 games with `source = pool` (proxy) |
| First stage $\pi$, IQR of $A$ | 0.21 points per 100; 2.5 points | A: calibrated pairing simulator (`studies/self_report_start`, fitted to outcome-free sequences) |
| Prior SD of $\log r$ | 0.10 | V: plan §10 |

The flag rate is grid-searched over 0.5%–3% rather than fixed, because persisters play more and are
plausibly flagged more often than all starters.

## 3. Method

1. **Analytic grid** (`R/precision.R`): SE, 95% half-width and MDE of $\hat\theta$ for 1, 2, 3, 6
   and 12 months and $p \in \lbrace 0.5, 1, 2, 3\rbrace\%$; the total half-width once the §10
   prior is added, $1.96\sqrt{\mathrm{SE}^2+\omega^2}$; and the natural experiment's SE by the
   Wald approximation $\mathrm{SE}(\hat\gamma_{\text{RF}})/\pi$.
2. **Monte Carlo check** at the three-month $n$ (300 replicates): cohorts drawn from the
   calibrated simulator (true strength, Glicko-2 updates, Lichess pairing), true cheating from an
   invented logit with OR 1.10 per point, detection $\mathrm{Se}(A) = 0.4\thinspace r^{A-5}$ for
   $r \in \lbrace 1, 1.1, 1.2\rbrace$. Fitted with the plan's own estimators from
   `R/study1/infer_lib.R`: the uncorrected logit, the exact ML correction with $\mathrm{Se}$ known,
   1/Se case weights, and the reduced form over the first stage.

## 4. Results

**Analytic grid at $p = 1\%$** (`results/precision_grid.csv`; other $p$ there too):

| Months | $n$ open | MDE OR | 95% half-width, sampling | 95% half-width, with $\log r$ prior | IV MDE OR | First-stage $F$ |
|---|---|---|---|---|---|---|
| 1 | 26,325 | 1.13 | 0.088 | 0.214 | 1.87 | ~1,100 |
| 2 | 52,650 | 1.09 | 0.062 | 0.205 | 1.56 | ~2,200 |
| 3 | 78,975 | 1.08 | 0.051 | 0.202 | 1.44 | ~3,400 |
| 6 | 157,950 | 1.05 | 0.036 | 0.199 | 1.29 | ~6,700 |
| 12 | 315,900 | 1.04 | 0.025 | 0.197 | 1.20 | ~13,000 |

At the low projection (26k a month) the three-month MDE is still 1.08. MDE at three months by flag rate: 1.11 (0.5%), 1.08 (1%), 1.05 (2%). Across the IQR of $A$ (2.5 points, simulated), the three-month MDE at 1% is 1.20.

**Monte Carlo** (`results/mc_summary.csv`; 300 replicates, $n$ = 78,975, about 840–1,140 flags each, true OR 1.10):

| Method | $r$ = 1: mean $\hat\theta$ / SD | $r$ = 1.1 | $r$ = 1.2 | SD vs uncorrected |
|---|---|---|---|---|
| Uncorrected logit | 0.100 / 0.032 | 0.199 / 0.030 | 0.288 / 0.028 | 1 |
| Exact ML, Se known | 0.102 / 0.033 | 0.104 / 0.030 | 0.103 / 0.028 | ≤ 1.02 |
| 1/Se weights | 0.100 / 0.032 | 0.104 / 0.030 | 0.106 / 0.030 | ≤ 1.07 |
| IV (reduced form / first stage) | 0.116 / 0.088 | 0.222 / 0.083 | 0.317 / 0.076 | about 2.7 |

True $\theta$ = 0.095. Read-outs: (i) the analytic SE matched the empirical SD (0.0318 against 0.032 at $r=1$, using the simulator's own $\sigma_{A\mid S}$ of 1.09); (ii) the uncorrected estimate absorbs $\log r$ as §10 says, and the exact correction removes it at almost no cost in precision; (iii) **the IV absorbs $\log r$ too**, so it is no remedy for detection bias, and it carries a small upward bias here (0.116 against 0.095, from the logit ratio approximation). The real-data IV is noisier than the simulated one, because the observed $\sigma_{A\mid S}$ (1.38) is larger than the simulator's.

**Why not more months.** Every extra month costs about 30 GB and half a day of download, earlier months mix pairing regimes (plan §3.3), and 2025-06 cannot be used. More months would shrink only the sampling part of an interval that the detection prior already dominates. What would narrow it is an estimate of $r$ (the engine substudy, plan §11). Generalisation is a question for a separately pre-registered replication on a later window.

## 5. Heterogeneity: how many cells are estimable

`R/cells.R` (results in `cells.csv`, `moderator_levels.csv`) applies the same approximation to
cells of the plan §8.6 moderators. A cell is *estimable on its own* if its slope SE is at most
0.10, the prior SD of $\log r$: a slope less precise than the detection uncertainty adds nothing
by itself. At three months:

| $p$ | Equal cells estimable on their own |
|---|---|
| 0.5% | 7 |
| 1% | 14 |
| 2% | 29 |

At $p = 1\%$: rating bands (simulated shares 44%, 29%, 27%) SE 0.04–0.05; a quarter-share time-control
or return-gap level 0.05; a 10% untrusted share 0.08 (0.12 at 5%, not estimable alone); the
difference between two third-share levels 0.06. The full 3 × 4 × 2 × 4 = 96-cell cross has about 8
flags and SE 0.25 per cell, so it enters the §8.6 model only through partial pooling.

## 6. Secondary exposure: rating lost

Plan §4 (amendment 2026-11-24) adds $A^{(r)} = 1500 - R^{+}_{iK}$, the rating lost over the first $K$ games, in hundreds of points. Its estimand (b) is the effect given $A$. From the calibrated simulator (`results/rating_change.csv`): SD of $A^{(r)}$ 3.5 hundred points, correlation with $A$ 0.82, residual SD given $A$ 2.0, and given $A$ and $S$ 0.80. So $\mathrm{SE}(b) \approx \mathrm{SE}(\hat\theta)\thinspace\sigma_{A\mid S}/0.80$: 0.045 per 100 points at $p = 1\%$ (MDE OR 1.13), 0.063 at 0.5% (MDE 1.19). The simulator's $\sigma_{A\mid S}$ is smaller than the observed one, so the real residual SD may be larger, and (b) more precise. The cohort run can check this outcome-free.

## 7. Why rapid

`tc_share.awk` (results in `results/tc_share_2025-06.tsv`, provenance in `results/tc_share_2025-06_manifest.json`) reads the headers of the first 1.95 GB of the 2025-06 dump, which is out of cohort: 5.98M games, 2025-06-01 00:00 to 2025-06-02 22:45 UTC. A *likely new account* is one where every perf it plays in the slice is fresh, meaning its first rated game in that perf starts at 1500 and moves at least 100 points. Accounts are counted if they first appear in the first 12 hours, with 34 hours of follow-up.

| Pool | All rated games | First game of the 3,263 likely new accounts | Reached 10 games in that pool (529) | Reached 20 (236) |
|---|---|---|---|---|
| Rapid | 14.7% | **37.8%** | 32.1% | 24.6% |
| Blitz | 46.4% | 34.5% | **42.9%** | **44.9%** |
| Bullet | 37.0% | 20.3% | 24.0% | 29.7% |
| Classical | 0.6% | 5.3% | 0.4% | 0 |
| Other (ultrabullet, correspondence) | 1.3% | 2.0% | 0.6% | 0.8% |

So the claim that rapid is the most-played pool for new accounts holds only for the **first game**, narrowly (difference from blitz about 2 SE). It is false for overall play, and for newcomers who reach 10 or 20 games within 34 hours. That horizon favours fast pools: 20 rapid games take several hours, 20 blitz games about two. Caveats: this is one half-day (a Sunday, UTC), and the new-account rule can admit an established account that only plays perfs it never played before, which is not checkable from headers.

## 8. What is assumed or unverified

- **The flag rate among persisters is unknown.** The only outcome-free anchor is 3 of 262 out-of-cohort starters, so results are given over a grid.
- **The first stage is simulated.** $\pi$ comes from the calibrated simulator, not from data. It can be checked outcome-free on the real cohort (the first stage $A \sim Z^{(1)} + f(S) + X$ uses no outcome) before the pull.
- **The approximation ignores covariates beyond $S$.** They are pre-exposure and nearly orthogonal to $A$ given $S$; the Monte Carlo sandwich SEs agree with the formula.
- **The untrusted share is unpublished** (5%–10% assumed in §5).
- The flag model in the Monte Carlo (OR 1.10, $\mathrm{Se}$ 0.4 at $A = 5$) is invented; only ratios of SDs are used from it.

## 9. Reproduce

From the repo root, with base R and `splines` (R 4.3.3 here; see `results/sessionInfo.txt`):

```sh
Rscript studies/precision/R/precision.R 300   # about 25 min on one core
Rscript studies/precision/R/cells.R            # seconds (cells, rating lost)
# time-control shares: about 2 GB of the 2025-06 dump, 5 to 10 min
curl -sS -r 0-1951166463 -o slice.pgn.zst https://database.lichess.org/standard/lichess_db_standard_rated_2025-06.pgn.zst
zstd -dc slice.pgn.zst 2>/dev/null | LC_ALL=C mawk -v plies=none -v final=0 -f pipeline/fairplay/pgn_headers.awk \
  | LC_ALL=C sort -t"$(printf '\t')" -k3,3 -k2,2 \
  | LC_ALL=C mawk -v entry=12 -v follow=34 -f studies/precision/tc_share.awk
make -C paper                                  # picks up studies/precision/results
```

Seeds are fixed in the scripts (20261124, 7, 11).

**AI assistance.** David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content.
