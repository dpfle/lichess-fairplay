# Study 1 INFER stage (R)

Stage: **INFER**. This directory holds the models and estimation for Study 1, written to the frozen plan [`docs/analysis_plan.md`](../../docs/analysis_plan.md) v1.0 (`prereg-v1.0`). It reads the outcome-free tables that `pipeline/` writes, plus one outcome pull from the users API. **No real outcome has been read.** Everything here has only been run on simulated data with a known truth ([`sim_check.md`](sim_check.md)).

## Contents

- [Notation](#notation)
- [Files](#files)
- [How to run](#how-to-run)
- [Plan section to code](#plan-section-to-code)
- [Implementation notes](#implementation-notes)
- [Sim check](#sim-check)
- [Handoff and TODO](#handoff-and-todo)

## Notation

The symbols follow plan §0. Only the ones used here are listed.

| Symbol | Meaning |
|---|---|
| $A$ | Early adversity: points dropped in the first $K=10$ counted games (column `A_points_dropped`) |
| $S$ | Settled rating, the rating after game $N=20$ (`S20`); a proxy for true skill |
| $X$ | Other covariates: activity, time control, hour, weekday, arena, swiss and non-pool shares, cohort month |
| $C$ | **True** cheating (never observed; known only in the simulation) |
| $Y^{\ast}$ | **Observed** ToS flag at the pull date $T$. The star marks the observed proxy of $C$ |
| $p(x)$ | $P(C=1 \mid x)$, the true-cheating probability given the covariates |
| $q(x)$ | $P(Y^{\ast}=1 \mid x)$, the observed-flag probability |
| $\mathrm{Se}(A)$ | Sensitivity, $P(Y^{\ast}=1 \mid C=1, A)$, modelled as $\mathrm{Se}_0 \thinspace r^{A}$ |
| $\mathrm{Sp}$ | Specificity, $P(Y^{\ast}=0 \mid C=0)$; $f_p = 1-\mathrm{Sp}$ is the false-flag rate |
| $\theta$ | Log odds ratio of the outcome per extra point of $A$, given $S$ and $X$ |
| $\theta_{\text{obs}}$, $\theta_{\text{true}}$ | $\theta$ for $Y^{\ast}$ (what the primary model estimates), and for $C$ |
| $\theta^{\ast}_{\text{obs}}$, $\theta^{\ast}_{C}$ | Sim check only: **pseudo-true** values, the limits the fitted model converges to (here the star means "population limit", as the sim-check tables label it) |
| $Z^{(1)}$ | Pairing offset in game 1 when it came from the pool (`Z1_offset_game1_pool`), the §7 instrument |
| $c$, $k$ | R6 closure sensitivity: the flag rate among closed accounts is $c \cdot \hat p_{\text{open}}(A) \cdot k^{A-\bar A}$ |

The misclassification model behind §10 is $q(x) = \mathrm{Se}(A) \thinspace p(x) + f_p \thinspace (1 - p(x))$. When flags are rare this gives $\theta_{\text{obs}} \approx \theta_{\text{true}} + \log r$. Why $\mathrm{Se}$ might depend on $A$, in either direction, is in plan §10, "Intuition (heuristic, not observed)". It is intuition only, and the evidence is TBD.

## Files

| File | What |
|---|---|
| [`infer_lib.R`](infer_lib.R) | All functions: reading the tables, the analysis set, the design matrix, fits, effect sizes, R1-R11 helpers, §7 and §10 |
| [`run_infer.R`](run_infer.R) | Command-line driver: runs every pre-registered analysis and writes tables, figures, `results.md`, `manifest.json` and `sessionInfo.txt` |
| [`simulate.R`](simulate.R) | Simulated pipeline tables and outcome pull from a model with a known truth (test fixture) |
| [`sim_check.R`](sim_check.R) | Estimator check: pseudo-true targets, a small Monte Carlo study, one end-to-end run. Writes [`sim_check.md`](sim_check.md) and [`sim_results/`](sim_results/) |
| `sessionInfo_sim_check.txt` | Package versions of the sim-check run |

## How to run

Packages: `splines`, `sandwich`, `nnet`, `ggplot2`, `jsonlite`, `readr`, plus `DBI` and `duckdb` (or `arrow`) to read the pipeline output. On Debian: `sudo apt install r-cran-sandwich r-cran-ggplot2 r-cran-jsonlite r-cran-readr r-cran-dbi` and `install.packages("duckdb")`. Run everything from the repo root.

```sh
# 1. Check the estimators on simulated data (about 15 min on one core; --quick takes about 3)
Rscript R/study1/sim_check.R

# 2. After the outcome pull (plan §6.1), run every pre-registered analysis
Rscript R/study1/run_infer.R \
  --run data/study1/cohort_2025-03_05 \
  --outcomes data/outcomes/pull_T.parquet \
  --out results/study1
# optional: --outcomes2 <T+3 pull> (R8), --run-r7 <pipeline run with lookback_months = 6> (R7),
#           --B 2000 --M 50 --B-cf 200 (plan defaults), --fast (smoke run)
```

**Outcome file.** Either the ban-panel snapshot rows (`user_id`, `status` in open / tos / closed / missing, `pulled_at`), or any CSV or Parquet file with `player` and `outcome` (open_clean / open_tos / closed / not_returned). Cohort accounts missing from the file are coded `not_returned`, with a warning.

**Input tables.** `run_infer.R` reads `accounts`, `accounts_flags` and `exposure`, plus the rules-infraction rows of `games_seq`. It tries `study1.duckdb` first, then the Parquet copies, then CSV (the simulation writes CSV). The analysis set is rebuilt from these tables, not taken from the `primary_cohort` view, because R2, R3 and R7 need other $K$, $N$ and screen settings. At $K=10$, $N=20$ it matches the view's filter exactly.

## Plan section to code

| Plan | Function | Output file |
|---|---|---|
| §3.4 eligibility, R2, R3, R7 variants | `build_set()` | |
| §8.1 primary model, HC0 | `design()`, `fit_logit()`, `fit_primary()` | `primary.csv` |
| §8.2 OR per point and per SD, one-sided bound; g-computation RD with bootstrap | `fit_primary()`, `gcomp_rd()` | `primary.csv`, `gcomp.csv` |
| §8.3 dose-response | `dose_response()` | `dose.csv`, `dose_response.png` |
| §8.4 rating-band effect modification | `effect_modification()` | `effect_mod.csv` |
| §6.1 multinomial with `closed` as its own level | `multinomial_fit()` | `multinomial.csv` |
| §7 balance, first stage, reduced form, 2SLS, control function | `natural_experiment()` | `ne_balance.csv`, `ne_estimates.csv` |
| R1-R5, R7, R8, R11 and the specification curve | `variant_fit()` in `run_infer.R` | `robustness.csv`, `spec_curve.png` |
| R6 closure tipping grid (MI) and extremes | `closure_mi()` | `r6_closure.csv`, `r6_extremes.csv` |
| R9 E-values | `evalues()` | `r9_evalue.csv` |
| R10 rules-infraction counts (descriptive) | `rules_infraction_table()` | `r10_rules_infraction.csv` |
| R11 untrusted-pairing mixture | `untrusted_mixture()` | `r11_mixture.csv` |
| §10 deterministic shift and tipping points | `bias_shift()` | `bias_shift.csv`, `bias_tipping.csv` |
| §10 exact version | `bias_exact()`, `fit_misclass()` | `bias_exact.csv` |
| §10 probabilistic version | `bias_probabilistic()` | `bias_prob.csv` |

## Implementation notes

These are choices the plan leaves open. None of them changes the design.

1. **Cyclic hour term.** The plan's `ns(hour, 3, cyclic)` is implemented as three periodic Fourier terms, $\sin(2\pi h/24)$, $\cos(2\pi h/24)$ and $\sin(4\pi h/24)$. That is a smooth periodic basis with 3 df, and it needs no extra package.
2. **HC0 variance** is computed directly from the scores. `sim_check.R` checks it against `sandwich::vcovHC(type = "HC0")`.
3. **g-computation** is done by hand (set $A$ to its 25th and 75th percentiles, average the predicted risks), not with `marginaleffects`. The quantity is the same. The bootstrap refits the model on each resample with the spline knots held fixed.
4. **Spline knots** are fixed at quantiles of each eligible set, open and closed accounts together, before the outcome is joined. Each R2, R3 and R7 variant gets its own knots, also outcome-free.
5. **§10 exact version.** The plan says to weight flagged cases by $1/\mathrm{Se}(A_i)$ and refit. That weighting is reported (`method = "weight 1/Se"`), but it is a rare-outcome approximation and cannot handle $\mathrm{Sp} < 1$. The exact record-level correction is also reported (`method = "ML"`): the maximum-likelihood fit of $q(x) = \mathrm{Se}(A)\thinspace p(x) + f_p(1-p(x))$ with $\mathrm{Se}$ and $f_p$ fixed, with a sandwich variance. It is the only one of the two that is exactly unbiased in the sim check. Grid points where $\mathrm{Se}_0 r^{A}$ would exceed 1 inside the observed range of $A$ are skipped.
6. **§10 probabilistic version.** Draws are $\hat\theta + \mathrm{SE}\cdot z - \log r$, with $\log r \sim N(0, 0.1^2)$ by default. Under the rare-outcome form $\mathrm{Se}_0$ drops out, so its prior is recorded but has no effect. If the §11 substudy estimates $r$, pass its mean and SD as `logr_mu` and `logr_sd`.
7. **R6.** Each imputation draws the open-account model's coefficients from their sampling distribution (proper MI), imputes flags for `closed` and `not_returned`, refits on all accounts, and pools with Rubin's rules.
8. **R9.** The E-value treats the OR as a risk ratio when the flag rate is under 15%, and uses $\sqrt{\mathrm{OR}}$ otherwise. It is reported per game-point and for the IQR contrast.
9. **R10** uses `games_seq`, which holds only the first 60 games of each account. Losses that ended "Rules infraction" after game $K$ and before the end of month $M+2$ are counted. Detections after game 60 are missed, and the table says so.
10. **R11.** A two-component normal mixture is fitted by EM to $Z^{(1)}$, after residualising on time control and hour. It reports whether the low component looks like the untrusted rule (a shift between −160 and −40, weight over 1%). It always refits without accounts whose posterior for the low component exceeds 0.5.
11. **R1 units.** Each R1 estimate is per unit of its own measure: per game-point for the points-based measures, per loss for `A_losses`, per rating point for `A_opp_minus_settled` (so its OR sits near 1 on the specification curve), and per game for `A_longest_loss_streak`.
12. **Missing share covariates.** If `fairplay sources` has not filled `non_pool_share`, the column is set to 0 with a warning, so it drops out of the model. Run `sources` before INFER.

## Sim check

[`sim_check.md`](sim_check.md) has the full tables. The simulation uses $\theta_{\text{true}} = 0.10$ per game-point, $\mathrm{Se}(A) = 0.5 \cdot 1.05^{A}$ and $1-\mathrm{Sp} = 10^{-4}$. Closure there depends on $A$ only, and 5% of accounts are untrusted and paired about 100 points lower. The primary estimator converges to $\theta^{\ast}_{\text{obs}} \approx \theta_{\text{true}} + \log r$, as §10 predicts. The exact correction at the true $(\mathrm{Se}_0, r, \mathrm{Sp})$ recovers $\theta_{\text{true}}$, and the oracle fit on $C$ recovers $\theta^{\ast}_{C}$. Each part of the pipeline runs end to end: R6 at $c=1, k=1$ agrees with the primary estimate, and the R11 mixture finds the −100 component.

## Handoff and TODO

Built in a cloud session on 2026-11-24, tested on simulated data only.

- [ ] **Read test on real tables.** Reading `study1.duckdb` with R `duckdb`, and the Parquet copies with `arrow`, has not been run: neither package could be installed in the cloud container. Once the cohort run is done, check `tabs <- read_run("data/study1/cohort_2025-03_05", with_games_seq = FALSE)`, then `d <- build_set(tabs); nrow(d)`. That count should equal `SELECT count(*) FROM primary_cohort`.
- [ ] **Outcome-free §7 balance before the pull.** `natural_experiment(d, make_spec(d), y = NULL)` returns only the balance table. It needs no outcome, so it can run now.
- [ ] **Full sim check locally.** Run `Rscript R/study1/sim_check.R` with the defaults (40 replicates) and commit the refreshed `sim_check.md` if it differs.
- [ ] **renv.** Package versions are recorded through `sessionInfo()` (as plan §8.1 asks) and in `manifest.json`. For a lockfile, run `renv::init(bare = TRUE); renv::snapshot()` on the Debian machine.
- [ ] After the pull: run `run_infer.R` with the plan defaults (`--B 2000 --M 50`), and commit `results/study1/` with its `manifest.json` and `sessionInfo.txt`.
- [ ] §11 engine substudy: not built here. Its estimate of $r$ feeds `bias_probabilistic(logr_mu =, logr_sd =)`.

**AI assistance.** David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content.
