# Study 1 analysis plan (pre-registration)

**Question.** Does a rough start on a new Lichess account (everyone starts at 1500) raise the probability that the account is later caught cheating?

*"Later" (clarification added 2026-11-24, §15.2):* the account carries the `tosViolation` flag at the single outcome pull date $T$ (to be determined: the date the bulk pull actually runs, recorded in the pull manifest; amendment 2026-12-01), at least 18 months after the last cohort month. The API gives no ban date, so this means "flagged at some point before $T$" (§1, §5 "Fixed follow-up", §6).

| | |
|---|---|
| Version | **1.0, frozen 2026-11-24** (git tag `prereg-v1.0`) |
| Status | **Frozen.** David signed off on every decision in §14 on 2026-11-24, before any outcome data for the cohort was accessed. Any change from here on goes in §15.2 with a date and a reason, and is reported as a deviation. |
| Facts this plan relies on | Facts confirmed by the verification thread (lila source at `eb024cba` and the API spec) are marked **[V]**; details and links are in `docs/data_facts.md`. Facts still unchecked are marked **[PV]** (pending verification). Both are listed in §13. |
| Decisions | §14 records each decision as adopted. |
| AI assistance | David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content. |

---

## Contents

- [0. Notation](#0-notation)
- [1. Estimand](#1-estimand)
- [2. Hypothesis and test](#2-hypothesis-and-test)
- [3. Data and cohort](#3-data-and-cohort)
  - [3.1 Sources](#31-sources)
  - [3.2 Time control](#32-time-control)
  - [3.3 Cohort window](#33-cohort-window)
  - [3.4 Eligibility, in order (counts reported at each step)](#34-eligibility-in-order-counts-reported-at-each-step)
- [4. Exposure](#4-exposure)
- [5. Adjustment set](#5-adjustment-set)
- [6. Outcome coding](#6-outcome-coding)
  - [6.1 API outcome (primary)](#61-api-outcome-primary)
  - [6.2 Dump-based secondary outcome: rules infraction](#62-dump-based-secondary-outcome-rules-infraction)
- [7. Natural experiment: opponent strength as near-random](#7-natural-experiment-opponent-strength-as-near-random)
- [8. Models](#8-models)
  - [8.1 Primary model](#81-primary-model)
  - [8.2 Effect sizes reported](#82-effect-sizes-reported)
  - [8.3 Dose–response (exploratory)](#83-doseresponse-exploratory)
  - [8.4 Effect modification (pre-specified secondary)](#84-effect-modification-pre-specified-secondary)
  - [8.5 Precision (illustrative; base rates are assumptions, not data)](#85-precision-illustrative-base-rates-are-assumptions-not-data)
  - [8.6 Heterogeneity (pre-specified secondary; added by amendment 2026-11-24)](#86-heterogeneity-pre-specified-secondary-added-by-amendment-2026-11-24)
- [9. Robustness and sensitivity (all reported, none confirmatory)](#9-robustness-and-sensitivity-all-reported-none-confirmatory)
- [10. Quantitative bias analysis: detection that depends on exposure](#10-quantitative-bias-analysis-detection-that-depends-on-exposure)
- [11. Engine-proxy substudy (small subsample)](#11-engine-proxy-substudy-small-subsample)
- [12. Procedure and reproducibility](#12-procedure-and-reproducibility)
- [13. Facts](#13-facts)
- [14. Decisions (all adopted; signed off by David on 2026-11-24)](#14-decisions-all-adopted-signed-off-by-david-on-2026-11-24)
- [15. Changes](#15-changes)
  - [15.1 Changelog before the freeze](#151-changelog-before-the-freeze)
  - [15.2 Amendments after the freeze (prereg-v1.0)](#152-amendments-after-the-freeze-prereg-v10)
- [16. Caveats for the write-up](#16-caveats-for-the-write-up)

## 0. Notation

Look up any symbol here first. The definitions aim to make the equations readable, not to be fully rigorous; the section named in the last column has the details. Subscript $i$ indexes accounts and $j$ indexes an account's counted games (§3.2) in time order.

**Indices, windows and sizes**

| Symbol | Meaning | Where |
|---|---|---|
| $i$, $j$ | Account; the $j$-th counted rated rapid game of an account | §3.2 |
| $K$ | Length of the "early" window: the first $K$ counted games (primary $K=10$) | §4 |
| $N$ | Minimum number of counted games for inclusion; settled rating is read at game $N$ (primary $N=20$) | §3.4, §5 |
| $M$ | Cohort month (2025-03, 2025-04 or 2025-05) | §3.3 |
| $T$ | **Date of the ban-status pull**: the single bulk users-API lookup of every cohort account, which records flagged, closed or clean. To be determined: $T$ is the date the bulk pull actually runs, recorded in the pull manifest (amendment 2026-12-01, replacing the fixed 2026-12-01 of 2026-11-24) | §1, §6, §12 |
| $n$ | Number of eligible accounts | §8.5 |

**Game-level quantities (from PGN headers)**

| Symbol | Meaning | Where |
|---|---|---|
| $R_{ij}$, $R^{o}_{ij}$ | Pre-game rating of the account, and of its opponent, in game $j$ | §4 |
| $O_{ij}$ | Score of the account in game $j$: 1 win, 1/2 draw, 0 loss | §4 |
| $E_{ij}$ | Elo-logistic expected score from the two pre-game ratings | §4 |

**Account-level variables**

| Symbol | Meaning | Where |
|---|---|---|
| $A_i$ | **Exposure: early adversity** = points dropped in the first $K$ games, $\sum_{j \le K} (1 - O_{ij})$. One unit is one extra loss | §4 |
| $A^{(a)}, A^{(b)}, A^{(c)}, A^{(s)}$ | Secondary adversity measures: expected minus actual score; number of losses; mean opponent rating minus $S$; longest losing streak | §4 |
| $A^{(r)}$ | Secondary (amendment 2026-11-24): rating lost over the first $K$ games, $1500 - R^{+}_{iK}$, in hundreds of points | §4 |
| $\bar A$ | Cohort mean of $A$ | §9 (R6) |
| $S_i$ | **Settled rating**: rapid rating after game $N$; a proxy for true skill | §5 |
| $X_i$ | All other adjustment covariates: 30-day activity, time control, hour and weekday of game 1, arena, swiss and non-pool shares, cohort month | §5 |
| $C_i$ | **True cheating** indicator (1 = the account cheated). Never observed. This is the ground truth: $P(C=1 \mid \cdot)$ is the quantity we would like to know | §1 |
| $Y^{\ast}_i$ | **Observed outcome**: 1 if the account carries the `tosViolation` flag at $T$. It is an error-prone measurement of $C_i$, and it can be seen only for accounts still open at $T$. *(Star convention, as in the misclassification literature: the star marks the **observed surrogate**, not the truth. So $P(Y^{\ast}=1 \mid \cdot)$ is the rate of observed flags, the thing we can estimate, and $P(C=1 \mid \cdot)$ is the ground truth. Every equation with $Y^{\ast}$ is about detection, and $\mathrm{Se}$ and $\mathrm{Sp}$ connect the two.)* | §1, §6 |
| $Y^{RI}_i$ | 1 if the account lost a game that ended "Rules infraction" after game $K$ (descriptive only) | §6.2 |
| $Z_i$, $Z^{(1)}_i$ | Pairing offset (opponent rating minus own rating): averaged over the first $K$ pool games, and in game 1 only. This is the natural-experiment variable | §4, §7 |
| $J_i$, $\Pi_i$ | Engine substudy: change in top-1 engine match rate from the early window (E) to the later window (L); and an indicator that the later-window match rate exceeds the 99th percentile of rating-matched opponents | §11 |
| $Q_t$, $\delta_t$, $\delta^{W}_t$ | Engine substudy (amendment 2026-11-24), per move $t$: rank of the played move among the 5 engine lines (1 to 5, or out), and its eval distance from the best move in centipawns and in expected-score units | §11 |

**Detection model**

All of these are conditional on $A=a$, $S=s$, $X=x$; the condition is written out once here and abbreviated elsewhere.

| Symbol | Meaning | Where |
|---|---|---|
| $\mathrm{Se}(a,s,x)$ | **Sensitivity** of Lichess detection: $P(Y^{\ast}=1 \mid C=1, A=a, S=s, X=x)$, the probability that a cheater gets flagged | §1, §10 |
| $\mathrm{Sp}(a,s,x)$ | **Specificity**: $P(Y^{\ast}=0 \mid C=0, A=a, S=s, X=x)$, the probability that a non-cheater is *not* flagged. So $1-\mathrm{Sp}$ is the false-flag rate. §1 and §10 take it as constant, and set it to 1 in the primary bias analysis | §1, §10 |
| $\mathrm{Se}_0$ | Baseline sensitivity, at $A = 0$ | §10 |
| $r$ | Detection ratio: the multiplicative change in $\mathrm{Se}$ per extra point of $A$, so $\mathrm{Se}(A) = \mathrm{Se}_0 \cdot r^{A}$ | §10 |
| $r^{\ast}$, $r^{\ast}_{\text{CI}}$ | Tipping points: the value of $r$ that makes the point estimate, or the one-sided confidence bound, reach the null | §10 |
| $c$, $k$ | Closure sensitivity: the flag rate among closed accounts is $c$ times the open-account rate, with slope multiplier $k$ per point of $A$ | §9 (R6) |

The §1 identity is the law of total probability over the unobserved $C$, with everything conditional on $(A,S,X)$:

$$
P(Y^{\ast}=1 \mid A,S,X) = \underbrace{P(Y^{\ast}=1 \mid C=1,A,S,X)}_{\mathrm{Se}} \cdot P(C=1 \mid A,S,X) + \underbrace{P(Y^{\ast}=1 \mid C=0,A,S,X)}_{1-\mathrm{Sp}} \cdot P(C=0 \mid A,S,X).
$$

**Estimands and model terms**

| Symbol | Meaning | Where |
|---|---|---|
| $\theta$ | **Primary estimand**: the log odds ratio of $Y^{\ast}=1$ per extra point of $A$, conditional on $S$ and $X$ | §1, §8.1 |
| $\theta_{\text{obs}}$, $\theta_{\text{true}}$ | $\theta$ for detected cheating ($Y^{\ast}$), and for true cheating ($C$); $\theta_{\text{obs}} \approx \theta_{\text{true}} + \log r$ | §10 |
| $H_0$, $H_1$, $\alpha$ | $\theta \le 0$ against $\theta > 0$, at one-sided level $\alpha = 0.025$ | §2 |
| $\text{ns}(\cdot, d)$ | Natural cubic spline with $d$ degrees of freedom | §8.1 |
| $\beta_0, \gamma, \delta, \eta, \lambda$ | Nuisance coefficients in the primary model (intercept; time control; weekday; arena, swiss and non-pool shares; cohort month) | §8.1 |
| $p$, $\hat p_{\text{open}}(A)$ | Base rate of flags (assumed, for the precision table); fitted flag probability among open accounts | §8.5, §9 |
| $\sigma_{A \mid S}$ | Standard deviation of $A$ given $S$ (1.38 at $K=10$) | §8.5 |
| IQR | Interquartile range of $A$; $r^{\text{IQR}}$ is the detection ratio between the 75th and 25th percentiles | §10 |
| $m$, $\ell_m(i)$ | A heterogeneity moderator (band, time control, trust, return gap) and account $i$'s level of it | §8.6 |
| $b_{m,\ell}$, $\omega_m$ | Deviation of the $A$ slope in level $\ell$ of moderator $m$ from $\theta$, and the SD of those deviations (partial pooling) | §8.6 |
| $\theta_{m,\ell}$ | Level-specific slope, $\theta + b_{m,\ell}$ | §8.6 |
| $G_i$ | Return gap: time from the start of game $K$ to the start of game $K+1$ | §8.6 |

## 1. Estimand

Let $A_i$ be early adversity for account $i$ over its first $K$ rated rapid games (§4), $S_i$ its settled rating (§5), and $X_i$ the other adjustment covariates. $Y^{\ast}_i \in \lbrace 0,1 \rbrace$ indicates that the account carries the Lichess `tosViolation` flag at the outcome pull date $T$. That flag means an engine mark *or* a boost mark **[V]**, so it is a measure of detected rule-breaking, not specifically of engine use (§6). It can be observed only for accounts that are still open at $T$ **[V]**.

**Primary estimand: the effect of early adversity on *detected* cheating.** The population is new rapid accounts that reached $N$ rated rapid games and are still open at $T$. Settled rating and activity are held fixed:

$$
\theta = \log \frac{\text{odds}(Y^{\ast}=1 \mid A=a+1, S, X)}{\text{odds}(Y^{\ast}=1 \mid A=a, S, X)},
$$

reported as an odds ratio per one additional game-point dropped in the first $K$ games. A marginal (standardised) risk difference between the 75th and 25th percentiles of $A$ is reported next to it (§8).

Every result in every table and figure is labelled **"detected cheating (ToS flag)"**, never "cheating". The relation to true cheating $C$ is

$$
P(Y^{\ast}=1 \mid A, S, X) = P(C=1 \mid A, S, X)\cdot \mathrm{Se}(A, S, X) + P(C=0 \mid A,S,X)\cdot(1-\mathrm{Sp}),
$$

and §10 deals with the fact that the detection sensitivity $\mathrm{Se}$ probably depends on $A$.

**What the within-rating contrast does and does not answer.** The design feature that motivates the study (a weak player starting at 1500) gives an amount of adversity that is mostly a deterministic function of true skill. Holding $S$ fixed removes that part by construction. What is identified is the effect of *extra* adversity among players of the same eventual strength: the luck of who they were paired with and how those games went. Carrying that over to the policy question ("what if weak players could start at 1000?") needs an extra assumption: the effect of a unit of adversity is the same whether it comes from luck or from a high starting rating. The write-up states this assumption and reports the effect by rating band (§8.4), because the hypothesis is really about weak players.

## 2. Hypothesis and test

- $H_0: \theta \le 0$ against $H_1: \theta > 0$, one-sided, $\alpha = 0.025$ (see §14, D4).
- This is the **only confirmatory test**. Everything else in this plan is estimation with intervals and is labelled exploratory or sensitivity.
- A null or negative estimate is reported with the same prominence as a positive one. "Not significant" is not reported as "no effect": the interval is the result.

## 3. Data and cohort

### 3.1 Sources
- **Games:** Lichess open database, standard chess, monthly `.pgn.zst` dumps **[PV: URL pattern, size, header set]**. Headers only, streamed with `zstdcat` and filtered in a single pass. The exceptions are a ply count (§3.4, D5) and the movetext of the small engine subsample (§11).
- **Outcome:** the Lichess users API, `POST /api/users`, bulk lookup by username **[V]**. The quota is about 180k ids per day with a token and about 60k without **[V]**, so a cohort of around 100k can be pulled in a day. There is a single pull at date $T$; every raw response is cached to `cache/` and the pull date is recorded.
- **Game metadata:** `POST /api/games/export/_ids` (up to 300 game ids per request) returns each game's `source` (pool, lobby, friend, arena, swiss, …) **[V: live check]**. It returns games of closed accounts too, with no closure or mark signal, so it is outcome-blind. It is used for the first $K$ games of every cohort account. That is about 900k games and roughly 3,000 requests, one overnight run.
- **Secondary, timestamped detection signal:** the PGN header `Termination = "Rules infraction"`. It means Lichess's client-side cheat self-report ended the game **[V]**. It comes from the dumps, not the API, so it is available for closed accounts and carries a date (§6.2). It is very rare: 1 in 60,978 games in the live sample **[V]**.

### 3.2 Time control
Rapid only. The source file is the rated-games dump, so every game in it is rated. A game is rapid if its `Event` contains "Rapid": "Rated Rapid game", "Rated Rapid tournament <url>", or "Rapid swiss <url>". Swiss events carry no "Rated" prefix **[V: live check, 2026-10 dump, 20 MB]**. A cross-check against `TimeControl` found no speed mismatches in that sample **[V]**. `TimeControl` (e.g. `600+0`, `900+10`) is kept as a covariate, because different pools have different rating mixes.

*Why rapid (clarification added 2026-11-24, §15.2; design unchanged).* Rapid comes from David's design brief, and this plan gave no reason for it. An outcome-free header check on the first 47 hours of the out-of-cohort 2025-06 dump (`studies/precision/`, "Why rapid") found 3,263 likely new accounts (every perf they played was fresh) in the first 12 hours. Their first rated game was rapid for 38%, blitz 35%, bullet 20% and classical 5%. Rapid carries only 15% of all rated games (blitz 46%, bullet 37%). Among those who played 10 games in their first pool within 34 hours, blitz led (43% blitz, 32% rapid), and also at 20 games (45% blitz, 30% bullet, 25% rapid). That short horizon favours fast time controls. So rapid is the commonest *first* pool, but not the most-played one. Because §3.4 step 2 requires a rapid first game, the cohort covers about that 38% of new accounts. Blitz-first accounts are the natural pre-registered replication.

**Game order.** Games are not strictly in time order within a dump: the 20 MB sample had 342 inversions **[V]**. "First $K$" is therefore defined by sorting each account's games on (`UTCDate`, `UTCTime`, game id from `Site`). As a check, the pre-game rating of game $j+1$ should equal the pre-game rating of game $j$ plus its RatingDiff; the share of accounts that break this chain is reported.

**Which games count (game indexing).** A game counts toward $j = 1, 2, \dots$ if it meets three conditions. First, it is a rated rapid game with a decisive or drawn result. Second, it has **at least 2 plies played**: Swiss no-show forfeits ("Time forfeit" with 0–1 plies and no rating change) are not played games, and outside tournaments Lichess itself skips the rating update below 2 plies **[V: D18; pipeline smoke test]**. Third, it **did not end "Rules infraction"**: in such a game the detected player loses (data_facts D19), so counting it would leak the outcome into the exposure. Games that pass all three but lack `RatingDiff` are **kept and flagged**. About 0.3% of all games lack it **[V]**, and among them are games that Lichess's boosting detection left unrated, which is exactly the signal the sandbagging screen looks for (D18). The rating-chain check above is reported for counted games.

### 3.3 Cohort window
- **Cohort months, fixed in advance: 2025-03, 2025-04 and 2025-05, pooled** (D1). All three months come after the 2025-01 pairing changes, so every first game falls under a single pairing regime **[V]**:
  - since 2025-01-17, a first pool game uses a virtual pairing rating of 1450;
  - since 2025-01-22, "untrusted" new users (VPN or proxy, suspicious user agent) are paired 100 points lower, with half the spread (§7).

  An outcome-free live check projects about 26k–34k eligible accounts per month, roughly 80k–100k pooled. That figure comes from 145k–190k rapid starters × 60% new and rapid-first × 29% reaching $N=20$ **[V: `docs/plan_checks.md`]**. A single month would sit right at a count trigger, so all three months are fixed now, with cohort month as a covariate. The last cohort month ends at least 18 months before $T$, which gives detection time to accrue. **2025-06 is never used as a cohort month**: its closure status was seen in the plan checks. As a further safeguard, usernames sampled in those checks are dropped from the cohort if they appear in it.
- **Why three months is enough (clarification added 2026-11-24, §15.2; design unchanged).** An outcome-free precision analysis (`studies/precision/`, inputs listed there) gives, for the projected three-month cohort of about 79k accounts open at $T$ and an observed flag rate of 1%: a minimum detectable OR of 1.08 per point (80% power, one-sided 0.025), and a 95% half-width of ±0.051 on the log-OR scale. Once the §10 prior $\log r \sim N(0, 0.1^2)$ is included, the half-width is ±0.202, and twelve months would narrow it only to ±0.198 (2% narrower). Past three months, the binding uncertainty is detection, which more months of the same data do not reduce; only the engine substudy (§11) can narrow $r$. The natural experiment (§7) is underpowered at any feasible window (MDE OR 1.44 at three months, 1.20 at twelve; about 43 months to detect OR 1.10), which is why it is a supporting check. Earlier months would mix pairing regimes, and each extra month costs about 30 GB and half a day of download. Generalisation is a question for a separately pre-registered replication on a later window, not for a longer one.
- **Lookback months** 2024-12 to 2025-02 for the 2025-03 cohort, and the 3 months before each later cohort month: used only to exclude accounts that were already active.
- **Follow-up months** $M+1, M+2$: used to complete the first $N$ games and the activity window. An account whose $N$-th game falls after $M+2$ is not eligible. In all, the pipeline needs the dumps for 2024-12 to 2025-07: 8 months, about 250 GB compressed, one header pass each.

### 3.4 Eligibility, in order (counts reported at each step)
1. The username plays at least one rated rapid game in month $M$.
2. **True new account:** no rated game in *any* time control in the lookback months, and the account's first observed rated game is rapid. This step defines "new". Ratings are kept per perf, and *every* perf starts at 1500 **[V]**, so a first rapid game at 1500 does not show the account is new. API `createdAt` is not used: it is missing for closed accounts **[V]**, so using it would select on the outcome.
3. **Provisional-start check:** the pre-game rapid rating in the first counted rapid game is exactly 1500 (RD 500, volatility 0.09 since 2020-09 **[V]**), and that game's absolute RatingDiff is consistent with RD 500. This checks that the rapid perf was untouched; it says nothing about whether the account is new. The check is needed: in the live sample, some players first seen at 1500 had RatingDiffs of ±1 to ±5, meaning established ratings that happened to sit at 1500, while others had ±170 to ±390, as RD 500 implies **[V]**. Pre-specified rule: that game's RatingDiff must fall inside the Glicko-2 interval for a fresh 1500/RD 500 rating, over a grid of unknown opponent RDs, widened by 3 points (the pipeline's `start_check`). As a simple description, true fresh starts move by about ±240 against a 1500 opponent. If the first counted game lacks a RatingDiff, the account is kept and flagged, and excluding such accounts is a sensitivity analysis (R7). Accounts that fail it are counted and dropped.
4. **Human and not a BOT:** the account carries no `BOT` title. Games against BOT opponents are dropped before the games are counted.
5. **Reached $N$ rated rapid games** within $M..M+2$ (primary $N=20$).
6. **Reverse-causation exclusion (primary analysis, D3):** drop accounts whose first $K$ games already look engine-like: score $\ge 0.9$, or rapid rating after game $K \ge 2100$. Together these remove about 2–3% of accounts. The 1900 cut first proposed would remove 9.4%: the 90th percentile of rating after game 10 is 1882, so it mostly drops strong genuine newcomers **[V: live check]**. Results are shown with and without this step, and with the 1900 and 0.8/1800 rules (R3).
7. **Sandbagging screen (D5):** flag accounts with $\ge 3$ losses among their first $K$ counted games that ended within 10 plies or by `Abandoned`. Losses with a missing RatingDiff are included, since boost detection removes the diff (D18). The live check projects about 3% of accounts flagged at $K=10$ **[V]**. The ToS flag includes boost marks **[V]**, so this is a first-order threat. Flagged accounts stay in the primary analysis, and the estimate excluding them (R4) is reported right next to the primary estimate.

Usernames are lower-cased before joins. `/api/users` is case-insensitive and removes duplicates **[V]**; whether a name can be reused after closure is still **[PV]**.

## 4. Exposure

Define these for account $i$'s first $K$ rated rapid games $j = 1..K$, using the pre-game ratings in the headers ($R_{ij}$ for the account, $R^{o}_{ij}$ for the opponent) and the score $O_{ij} \in \lbrace 0, \tfrac12, 1 \rbrace$.

**Primary, fixed now:** points dropped
$$A_i = \sum_{j=1}^{K} (1 - O_{ij}) \in [0, K].$$
One unit is one extra loss, or two extra draws. This is the most direct measure of "getting crushed", it is what the player experiences, and it does not depend on any model.

*Why not David's candidate (a) as primary.* Actual minus expected score, $\sum_j (O_{ij} - E_{ij})$ with $E_{ij}$ from displayed ratings, has a floor problem in exactly the population the hypothesis is about. Take a true-900 player whose rating still reads 1500. They score about 0 whoever they play, so their shortfall is about $E_{ij}$, and that is *smaller* against stronger opponents. Measure (a) therefore ranks some of the most-crushed accounts as the least adverse. It is kept as a secondary measure.

**Secondary measures (robustness, each reported with its own interval):**
- $A^{(a)}$: expected minus actual score, $\sum_j (E_{ij} - O_{ij})$, with Elo-logistic $E_{ij} = [1 + 10^{-(R_{ij}-R^{o}_{ij})/400}]^{-1}$. The Glicko-2 expectation also needs opponent RDs, which the headers do not carry **[PV]**, so the Elo-logistic form is an approximation and is labelled as one.
- $A^{(b)}$: number of losses in the first $K$ games.
- $A^{(c)}$: mean opponent rating minus settled rating, $\bar R^{o}_{i,1:K} - S_i$. Caveat: early winners climb and meet stronger opponents, so early cheaters look *more* adverse on (c), which biases it in the hypothesised direction. Interpret with care.
- $A^{(s)}$: longest losing streak within the first $K$ (exploratory).
- $A^{(r)}$ (*added by amendment 2026-11-24, secondary*): **rating lost** over the first $K$ games, $1500 - R_{iK}^{+}$ in hundreds of points, with $R_{iK}^{+}$ the rating after game $K$. It is motivated by salience, since a new player sees a large red rating loss straight away. Two estimands, both in the §8.1 model: (a) its marginal association, with $A^{(r)}$ in place of $A$; and (b) its effect **given $A$**, with both in the model. Estimand (b) is the effect of losing more rating for the same score. Given $A$ and $S$, that variation comes from who the opponents were, which is partly random pairing (§7), and from the order of results (early losses cost more while RD is high). Precision (`studies/precision/results/rating_change.csv`, simulated): corr($A^{(r)}$, $A$) is about 0.82, but its SD given $A$ and $S$ is still about 0.8 hundred points, so (b) has SE ≈ 0.045 per 100 points at a 1% flag rate (MDE OR ≈ 1.13 per 100 points; 1.19 at 0.5%). It is estimable. Caveat for (b): with $S$ fixed, a larger loss by game $K$ means a larger climb in games $K+1..N$, which early cheating would also produce, so (b) is also reported with $S$ measured at game $K+5$, as in R5. *Interpretation:* $A$ and (b) are two distinct, both plausible mechanisms: how often a newcomer loses (a losing run feels bad even when the total drop is modest) and how large the displayed drop is (the salience of a big red number). They point to different fixes. Frequency points to better initial matching, such as a self-reported start; salience points to how provisional ratings and their changes are displayed. Both are reported with intervals, and neither is picked as the winner.

**Natural-experiment variable (§7):** pairing offset $Z_i = \frac{1}{K}\sum_j (R^{o}_{ij} - R_{ij})$, plus its cleanest version $Z^{(1)}_i = R^{o}_{i1} - 1500$ (the first-game opponent, when every account is at 1500).

*Context, not data:* according to Lichess's own commit `0a26cc6d`, new players score 0.37 on average in their first rapid game, about −47 Elo **[V]**. In the 2025-03 live slice, starters scored 0.316 in their first game **[V]**, which fits the virtual-1450 regime. So the typical first game is already a mild mismatch.

**Choice of $K$.** Primary $K = 10$, with $K \in \lbrace 5, 10, 15 \rbrace$ as the sensitivity grid. Reason: with RD starting at 500 **[V]**, the rating moves quickly. Live check **[V]**: every account is still provisional (RD $\ge 110$) at game 10, falling to 49% at game 12 and 8% at game 20. Median absolute RatingDiff is 236 at game 1, 37 at game 10 and 18 at game 20. So $K=10$ is exactly the provisional window, and the rating has largely settled by $N=20$. Survival among new rapid-first accounts: 39% reach 10 games, 29% reach 20 and 17% reach 50. $N=50$ keeps about 60% of the $N=20$ sample.

## 5. Adjustment set

| Variable | Definition | Role and caveat |
|---|---|---|
| $S$, settled rating | Rapid rating after game $N$ (pre-game rating plus RatingDiff of game $N$) | Separates a rough start from simply being weak; the analysis is meaningless without it. **Post-exposure:** adversity could change learning, and later cheating inflates $S$, which shrinks the apparent mismatch for cheaters. Sensitivity: $S$ measured at game $K+5$ (less cheating-inflated, noisier). |
| Activity | Rated games in *all* time controls during days $[0, 30)$ from the first game, log-transformed | More games give more chances to be detected. A fixed 30-day window keeps it comparable across accounts. Also post-exposure (crushed players may quit or play more), so it is shown with and without. |
| Time control | Modal `TimeControl` over the first $K$ games (top 3 levels plus "other") | Pools differ. |
| Start timing | Hour-of-day (UTC) and day-of-week of game 1 | Pool composition; needed for §7. |
| Arena share, swiss share | Fractions of the first $K$ games played in arenas and in swiss events, as two separate covariates (from `Event`) **[V]** | Each pairs differently from the pool; swiss also differs from arena, since it pairs by score and includes many club and school events. Together they make up about 11% of first-10 games (5.8% arena, 4.4% swiss) **[V: live check]**. |
| Non-pool share | Fraction of the first $K$ games whose API `source` is not `pool` (§7) | Seeks and friend games are self-selected. |
| Cohort month | 2025-03, 2025-04 or 2025-05, as a factor | Detection time and pool differences by month. |

**Marked-pool pairing.** Marked players are paired only with other marked players **[V]**. An account marked before game $N$ therefore plays its later games, including the one that sets $S$, against a different pool. This is expected to be rare by game 20 and is not corrected. As an exploratory check, the share of an account's opponents who are themselves flagged is used to roughly date when it was marked.

**Fixed follow-up.** Taking every account from one cohort month and pulling all outcomes on one date $T$ gives each account roughly the same time at risk of detection, within one month. The API gives no ban date **[V]**, so $Y^{\ast}$ means "flagged at some point before $T$". That includes flags for behaviour long after the first $K$ games, which can only dilute an early-adversity effect. The write-up says this.

## 6. Outcome coding

### 6.1 API outcome (primary)

For a closed account, `/api/users` returns only `{id, username, disabled: true}`, with no `tosViolation` field **[V]**. That changes what can be observed. David's three-level coding (open / closed-no-ToS / ToS) becomes these four observed levels:

| Code | Definition |
|---|---|
| `open_clean` | Returned, not `disabled`, `tosViolation` absent or false |
| `open_tos` | Returned, not `disabled`, `tosViolation: true` |
| `closed` | Returned with `disabled: true`. **ToS status cannot be observed.** This mixes self-closed clean players, self-closed flagged players, and any closures by Lichess. |
| `not_returned` | In the cohort but missing from the response (deleted or erased) **[PV: how erasure appears]** |

- **Primary contrast:** `open_tos` against `open_clean`. This conditions on still being open at $T$, which comes after the exposure. If crushed cheaters are more or less likely to close their accounts after being marked, the primary estimate is biased, and the bounds below show by how much.
- **Kept as its own category:** following David's instruction, `closed` is not dropped. A multinomial logit with `open_clean` as the reference reports the `closed` and `open_tos` adversity coefficients side by side. This is descriptive: does the closed group pattern with the flagged accounts, with the clean ones, or neither?
- **Bounding analysis (R6):** the primary model is refit with `closed` and `not_returned` (i) all recoded as flagged and (ii) all recoded as clean. Under the assumption that closure is unrelated to being flagged, these two fits bound the open-and-closed estimand. That assumption is not testable.
- **The ToS flag is wider than engine use [V].** It covers boost marks as well as engine marks. Sandbagging (deliberate early losses followed by a climb) looks exactly like "crushed, then cheated". §3.4 step 7 and §11 deal with this.
- **Marks can be reversed [V].** $Y^{\ast}$ is the flag *as it stands at $T$*, after any reversals.

### 6.2 Dump-based secondary outcome: rules infraction

$Y^{RI}_i = 1$ if any of account $i$'s rated games in the follow-up window (after game $K$, up to the end of month $M+2$) ends with `Termination = "Rules infraction"` and the account is the side the result went against **[PV: whether the losing side is always the detected player]**. This outcome has two things the API flag lacks:

- it is defined the same way for open and closed accounts, so closure does not select it;
- it has a date, so detections inside the first $K$ games can be excluded, and reverse causation is handled by design.

**Descriptive only (D8).** The live sample had 1 such game in 60,978 **[V]**, far too few events to model. Its counts by adversity tertile are reported, and nothing more is done with it. It covers one detection channel only, and that channel's sensitivity is unknown. **It is not tabulated before the freeze:** the header extractor writes `Termination`, but no count or rate of it is computed until after `prereg-v1.0`.

## 7. Natural experiment: opponent strength as near-random

Idea: within a rating band and time control, how strong a new player's first opponents are depends partly on who is in the pool when they press "play".

**Verified mechanism [V].** Since 2020-10, a provisional pool player (RD $\ge 110$) gets a random *pairing* rating, drawn from $N(r, (0.3\thinspace \mathrm{RD})^2)$ and truncated to $\pm\mathrm{RD}$. In other words, Lichess randomises part of the opponent offset itself, which strengthens the case for the instrument. Two things dilute it:

- pool games and self-chosen custom-seek games cannot be told apart in the PGN [V], so $Z$ mixes random pairings with chosen ones;
- since 2025-01-22, **"untrusted" new users are paired 100 lower with half the spread [V]**. "Untrusted" (VPN, proxy, suspicious user agent) very likely correlates with cheating. This violates both ignorability and exclusion.

The untrusted rule biases things in a known direction. Untrusted accounts get weaker opponents (lower $Z$, lower $A$) and are probably flagged more often. That biases both the reduced form and $\hat\theta$ *downward*, against $H_1$. It is reported as a known conservative bias, not corrected. As an exploratory check, fit a two-component mixture to $Z^{(1)}$ given time control and hour. A component shifted by about −100 points would show the untrusted rule in the data. The analysis is then repeated with the accounts that most likely belong to that component excluded.

1. **Balance (outcome-free, reported before the freeze):** regress $Z$ and $Z^{(1)}$ on hour, day of week, time control, arena share, swiss share and non-pool share. Report the joint $F$ statistic and the partial $R^2$, then check $Z$ against $S$ given those covariates. An instrument that is as good as random should have small partial $R^2$. If $Z$ strongly predicts $S$, it is not as good as random, and §7 is reported as descriptive only. Caveat: the pre-treatment covariates available from headers are thin, so balance on them is necessary but far from sufficient.
2. **First stage:** $A \sim Z + f(S) + X$. Report $F$; a value below 10 means a weak instrument, and the IV estimate is then not interpreted.
3. **Reduced form:** logit $Y^{\ast} \sim Z + f(S) + X$ (one-sided, same direction as $\theta$).
4. **IV estimate:** 2SLS on the linear-probability scale (risk difference per game-point), plus a control-function logit. Both are reported with robust intervals.
5. **Threats to exclusion, stated not solved:** (i) stronger opponents may be more likely to *report* the account, which affects detection directly; (ii) losing to an opponent who was themselves cheating; (iii) friend challenges and custom seeks, which are not random and cannot be told apart from pool games in the headers. They can be told apart through the API `source` field **[V]**: in first-10 games it reads pool 79%, lobby 8%, arena 6%, swiss 4%, friend 3%. This threat is largely handled by restricting to `source = pool`; (iv) the untrusted-user pairing rule described above. For (ii), an optional exploratory step pulls the ToS status of the account's first-$K$ opponents and re-estimates with losses to flagged opponents removed.
6. Primary version of $Z$: $Z^{(1)}$ for accounts whose first counted game has `source = pool`, because it is free of feedback from the account's own results. $Z$ over the account's `pool` games among the first $K$ is the sensitivity version. For reference, the live 2025-03 slice had a first-game offset with mean −48, median −32 and SD 147 among non-tournament games, consistent with the virtual-1450 rule. At $n \approx 2{,}100$ no −100 untrusted component was visible, so the mixture check needs the full cohort **[V]**.

## 8. Models

### 8.1 Primary model
On the eligible cohort with outcome `open_tos` or `open_clean`:

$$
\mathrm{logit} P(Y^{\ast}=1) = \beta_0 + \theta A + \text{ns}(S, 4) + \text{ns}(\log \text{activity}, 3) + \gamma^\top \text{TC} + \text{ns}(\text{hour}, 3,\ \text{cyclic}) + \delta^\top \text{weekday} + \eta^\top (\text{arena, swiss, non-pool share}) + \lambda^\top \text{cohort month}.
$$

- `ns(·, df)` is a natural cubic spline with knots at fixed quantiles of the eligible cohort, computed before any outcome is joined.
- $A$ enters linearly for the confirmatory test. Standard errors are HC0 sandwich; accounts are treated as independent.
- Software: R `glm`, `splines::ns`, `sandwich`, `marginaleffects`; versions recorded in `sessionInfo()` output committed alongside the results.

### 8.2 Effect sizes reported
- $\hat\theta$ with a one-sided 97.5% lower bound and a two-sided 95% CI, as an OR per game-point and per SD of $A$.
- **Marginal risk difference** by g-computation: average predicted $P(Y^{\ast}=1)$ with $A$ set to its 75th against its 25th percentile, with a nonparametric bootstrap 95% CI (2,000 resamples, account-level).
- Absolute risks at those two percentiles, so the RD can be read against a base rate.

### 8.3 Dose–response (exploratory)
Replace the linear $A$ with `ns(A, 3)` and plot the standardised risk curve with a pointwise band.

### 8.4 Effect modification (pre-specified secondary)
Fit $A \times$ rating band, with bands $S < 1200$, $1200 \le S < 1500$, $S \ge 1500$, and report $\theta$ within each band. The hypothesis predicts the effect is concentrated in the lowest band. A test of heterogeneity is reported, but it is not confirmatory.

### 8.5 Precision (illustrative; base rates are assumptions, not data)
$\mathrm{SE}(\hat\theta) \approx [n\thinspace p(1-p)\thinspace \sigma^2_{A\mid S}]^{-1/2}$, with $\sigma_{A\mid S} = 1.38$ points at $K=10$ (live check; the unconditional SD is 2.14 **[V]**). The table gives the minimum detectable OR per point at 80% power and one-sided $\alpha = 0.025$:

| $n$ eligible | $p = 0.005$ | $p = 0.02$ |
|---|---|---|
| 10,000 | 1.33 | 1.16 |
| 30,000 | 1.18 | 1.09 |
| 100,000 | 1.10 | 1.05 |

With the projected 80k–100k pooled accounts (§3.3), an OR of about 1.1 per point is detectable even at a 0.5% flag rate.

*Clarification added 2026-11-24 (§15.2):* the full precision analysis, including the bias-corrected and natural-experiment estimates, a Monte Carlo check of this approximation, and the number of moderator cells §8.6 can support, is in `studies/precision/` and summarised in §3.3. It uses outcome-free inputs only and changes nothing above. A Monte Carlo check (300 replicates, the plan's own estimators on cohorts from the calibrated pairing simulator) matched this approximation to within 3%, and the exact §10 correction widened the sampling SD by at most 2% (1/Se weights: 7%).

### 8.6 Heterogeneity (pre-specified secondary; added by amendment 2026-11-24)

**Status.** Secondary, not confirmatory: the confirmatory test stays §2 with the §8.1 model, unchanged. This section is fixed before any outcome is computed, so that if the pooled $\theta$ is null or marginal, a heterogeneous effect can be reported as pre-specified rather than found after the fact. §8.4 is kept and becomes the band row of the fixed-interaction check below.

**Moderators.** Four, each coded on the eligible cohort before outcomes are joined:

| $m$ | Moderator | Levels | Timing | Prediction |
|---|---|---|---|---|
| band | Settled rating band (§8.4) | $S<1200$, $1200 \le S < 1500$, $S \ge 1500$ | Adjustment variable | $\theta$ largest for $S<1200$ (as §8.4) |
| tc | Time control | The §8.1 coding: the 3 commonest modal time controls, plus other | Chosen by the player, before exposure | None |
| trust | Likely untrusted | R11 mixture posterior > 0.5 for the shifted (−100) component, against the rest | Set at sign-up, before exposure; *estimated*, so level differences are attenuated | None. If the R11 mixture does not separate a shifted component, this moderator is not analysed, and that is reported |
| gap | Return gap $G_i$ | < 1 h (same session), 1–24 h, 1–7 d, > 7 d | **After exposure**: $A$ can change $G$, so level slopes describe heterogeneity among players who came back that fast; they are not causal moderation | None (fast return after a crushing could mean tilt; slow return, cooling off) |

**Model.** A Bayesian hierarchical logit on the §8.1 population, adjustment set and outcome:
$$
\mathrm{logit} P(Y^{\ast}_i=1) = [\text{§8.1 predictor}] + \sum_m b_{m,\ell_m(i)} A_i + b_{\text{cell}(i)} A_i + \sum_{m \in \lbrace \text{trust, gap} \rbrace} a_{m,\ell_m(i)} + a_{\text{cell}(i)},
$$
with $b_{m,\ell} \sim N(0, \omega_m^2)$ and $b_{\text{cell}} \sim N(0, \omega_{\text{cell}}^2)$ over the full cross of the four moderators (3 × 4 × 2 × 4 = 96 cells), and random intercepts $a$ for terms not already in the §8.1 predictor. Priors: $\theta \sim N(0, 0.5^2)$; $\omega_m, \omega_{\text{cell}} \sim$ half-$N(0, 0.1^2)$ (a between-level SD of 0.1 log-OR per point is large); intercept SDs half-$N(0,1)$; other coefficients $N(0, 2.5^2)$. Software: `brms` (Stan), 4 chains of 2,000 post-warmup draws; convergence needs $\hat R < 1.01$ and bulk ESS > 400, and otherwise is reported as failed, leaving only the fixed-interaction check. The level-specific slope is $\theta_{m,\ell} = \theta + b_{m,\ell}$.

**Reported, for every level (no selection):** the posterior median and 95% interval of $\theta_{m,\ell}$ and $P(\theta_{m,\ell} > 0)$; the posteriors of $\omega_m$ and $\omega_{\text{cell}}$; a shrinkage plot. Cells appear only in a figure. Checks: for each moderator separately, the §8.1 glm with a fixed $A \times m$ interaction (HC0) and a Wald test of equal slopes; and `lme4::glmer` with the same random slopes. **Bias per level:** detection may differ by moderator (by time control, say), so the §10 tipping points $r^{\ast}$ and $r^{\ast}_{\text{CI}}$ are reported for each level.

**What the sample supports** (`studies/precision/results/cells.csv` and `moderator_levels.csv`; outcome-free). Call a level estimable on its own if its slope SE is at most 0.10, the SD of the §10 prior on $\log r$: a less precise slope adds nothing beyond the detection uncertainty. With about 79k open accounts and an observed flag rate of 1%, up to **14 equal cells** are estimable on their own (7 at 0.5%, 29 at 2%). So every main-effect level is: SE 0.04–0.05 for the bands (simulated shares 44%, 29%, 27%), about 0.05 for a quarter-share time-control or gap level, and 0.08 for a 10% untrusted share (0.12 at 5%, which would not be). A difference between two levels with a third of the sample each has SE 0.06. The 96-cell cross is not estimable on its own (about 8 events and SE 0.25 per cell), and enters only through partial pooling; no single cell is interpreted.

**Write-up rule, fixed now.** The paper may lead with a heterogeneous effect for moderator $m$ (in the abstract and headline) only if all three hold: (1) $P(\omega_m > 0.05 \mid \text{data}) \ge 0.9$, against a prior probability of 0.62; (2) the fixed-interaction Wald test for $m$ has $p < 0.0125$ (0.05 over four moderators); (3) at least one level's 95% interval for $\theta_{m,\ell}$ excludes 0. The pooled $\theta$ and the confirmatory test are still reported first in the results, and a level's tipping point is always shown next to its estimate. A lead on the gap moderator is worded descriptively, because the gap comes after exposure. If no moderator meets the rule, the heterogeneity results are reported as secondary.

## 9. Robustness and sensitivity (all reported, none confirmatory)

| # | Variation | Purpose |
|---|---|---|
| R1 | Secondary exposures $A^{(a)}, A^{(b)}, A^{(c)}, A^{(s)}$ | Exposure definition |
| R2 | $K \in \lbrace 5,10,15 \rbrace$ × $N \in \lbrace 15, 20, 30, 50 \rbrace$ with $N \ge K+5$; $S$ re-measured at game $N$ | Selection on $N$ (below) and window choice |
| R3 | Without the reverse-causation exclusion (step 6); with the rating cut at 1900; with stricter thresholds (score $\ge 0.8$, rating $\ge 1800$, which removes about 19%) | Reverse causation |
| R4 | Excluding sandbagging-screen accounts (step 7) | Boost and sandbag marks |
| R5 | $S$ measured at game $K+5$; activity omitted | Post-exposure adjustment |
| R6 | **Closure tipping point (main closure sensitivity):** impute flags for `closed` and `not_returned` accounts with $P(\text{flag} \mid A, \text{closed}) = c \cdot \hat p_{\text{open}}(A) \cdot k^{A-\bar A}$, over $c \in \lbrace 0.5, 1, 2, 5 \rbrace$ and $k \in \lbrace 0.8, 1, 1.25 \rbrace$. Each setting uses multiple imputation (50 draws) and estimates $\theta$ over all accounts, open and closed, reporting the $(c, k)$ at which $\theta$ reaches 0. The §11 proxy among closed accounts informs which $c$ is plausible. Also reported: the all-flagged and all-clean extremes, and the multinomial model with `closed` as its own level | Closure hides the ToS flag. About 10% of new accounts are closed (non-cohort 2025-06 estimate **[V]**), so the extremes alone are uninformative |
| R7 | Relax step 2 (allow prior non-rapid games); exclude accounts whose first counted game lacks a RatingDiff; lookback 6 months instead of 3 | Cohort definition |
| R8 | Second outcome pull at $T + 3$ months, same model. If the ban-status panel tracker (PR #5) is polling the cohort by $T$, its $T+3$ wave is this pull, so there is a single definition | Detection lag, and marks reversed |
| R9 | E-value (VanderWeele & Ding) for $\hat\theta$ and its CI bound | Unmeasured confounding |
| R10 | Rules-infraction counts by adversity tertile (§6.2), descriptive only | Dated detection, no selection on closure |
| R11 | Excluding the likely untrusted-pairing component (§7) | Untrusted-user pairing rule |

**Selection on $N$.** Requiring $N$ games conditions on survival, which comes after the exposure: crushed players quit, and quitting may be related to an unmeasured propensity to cheat ($A \to$ survive $\leftarrow U \to Y$). This cannot be fixed by weighting, because $S$ is undefined for quitters. The plan is to make the dependence visible. (i) Before the freeze and without outcomes, report the probability of reaching $N$ as a function of $A$ and the provisional rating at game $K$. (ii) Report $\hat\theta$ across the $N$ grid (R2). A steady trend in $\hat\theta$ with $N$ is itself a finding and gets discussed rather than averaged away.

**Specification display.** All R1 to R7 and R11 estimates go in a single specification-curve figure, with the primary estimate marked.

## 10. Quantitative bias analysis: detection that depends on exposure

**Model.** Take $\mathrm{Sp} = 1$ (no false flags) for the primary bias analysis, and let detection sensitivity depend on adversity:
$$\mathrm{Se}(A) = \mathrm{Se}_0 \thinspace  r^{A},$$
where $r$ is the multiplicative change in the probability that a cheater is caught, per extra game-point dropped early. The Kaladin argument (a sharp break from one's own baseline is easier to flag) suggests $r > 1$. Because flags are rare, $\theta_{\text{obs}} \approx \theta_{\text{true}} + \log r$.

> **Intuition (heuristic, not observed). Added 2026-11-24 as a presentation-only clarification (§15.2).** These are reasons to expect $\mathrm{Se}$ to depend on $A$. None of them is a verified mechanism, and the evidence is TBD (§11 estimates $r$).
> 1. *$\mathrm{Se}$ may rise with $A$ ($r > 1$).* A crushed player sits at a low rating. If they then cheat, their results jump sharply: they beat much stronger players and climb hundreds of points quickly. That is exactly the anomaly detection systems and opponent reports catch. Someone who started fine and cheats at 1500 looks less out of place. That alone would create more flags among crushed players with no difference in actual cheating.
> 2. *$\mathrm{Se}$ may fall with $A$ ($r < 1$).* Low-rated pools may get less scrutiny, with fewer reports and less engine review. How Lichess prioritises review is **unverified**.
> 3. *The direction is unknown,* which is why this section bounds the bias over a range of $r$ rather than correcting it. The deterministic grid below covers $r \ge 1$, the direction that would inflate $\hat\theta$. The probabilistic prior $\log r \sim N(0, 0.1^2)$ is symmetric, so it also allows $r < 1$.

**Deterministic analysis (primary bias analysis).**
- Report $\theta_{\text{true}} = \hat\theta - \log r$ with its CI shifted by the same amount, over $r \in \lbrace 1, 1.02, 1.05, 1.1, 1.2, 1.3, 1.5 \rbrace$ per point. Each $r$ is also shown as the implied ratio between the 75th and 25th adversity percentiles, $r^{\text{IQR}}$, which is easier to judge.
- **Tipping points:** $r^{\ast} = e^{\hat\theta}$ makes the point estimate vanish, and $r^{\ast}_{\text{CI}} = e^{\hat\theta_{\text{lower}}}$ makes the one-sided bound reach the null. The headline sentence of the paper has this form: "a detection advantage of $r^{\ast\thinspace \text{IQR}}$ for high- over low-adversity cheaters would fully explain the association."

**Exact version (not relying on rarity).** Record-level correction: weight observed `open_tos` cases by $1/\mathrm{Se}(A_i)$ and refit, over a grid of $\mathrm{Se}_0 \in \lbrace 0.1, 0.3, 0.5, 0.8 \rbrace$. Also include a small false-positive rate, $1-\mathrm{Sp} \in \lbrace 0, 10^{-4}, 10^{-3} \rbrace$.

*Clarified by amendment 2026-12-01 (§15.2), before any outcome data:* "exact" means **maximum likelihood with the misclassification built into the likelihood**, not a closed-form or plug-in back-correction. With $\pi(A,S,X) = P(C=1 \mid A,S,X) = \operatorname{expit}(\theta_{\text{true}} A + \ldots)$, the primary model's linear predictor, the observed-data likelihood uses the §0 identity
$$
P(Y^{\ast}=1 \mid A,S,X) = \mathrm{Se}(A)\thinspace \pi(A,S,X) + (1-\mathrm{Sp})\thinspace \lbrace 1-\pi(A,S,X) \rbrace, \qquad \mathrm{Se}(A) = \mathrm{Se}_0\thinspace r^{A},
$$
with $(\mathrm{Se}_0, r, \mathrm{Sp})$ fixed at each grid point and $\theta_{\text{true}}$ and the other coefficients estimated by maximising it; standard errors are sandwich (robust) from the observed-data scores. Grid: $\mathrm{Se}_0 \in \lbrace 0.1, 0.3, 0.5, 0.8 \rbrace$, $r \in \lbrace 1, 1.05, 1.1, 1.2 \rbrace$, $1-\mathrm{Sp} \in \lbrace 0, 10^{-4}, 10^{-3} \rbrace$. A grid point is skipped when $\mathrm{Se}_0\thinspace r^{A} > 1$ for some observed $A$, because $\mathrm{Se}$ must stay a probability. The $1/\mathrm{Se}(A_i)$ case-weighting in the paragraph above is *not* the exact version: it reweights the flagged cases but leaves the unflagged accounts, which include the undetected cheaters, as they are, so it relies on rarity too. It is reported beside the ML estimates for comparison only ($\mathrm{Sp} = 1$), and the ML estimates are the §10 exact correction.

**Probabilistic version (secondary).** Monte Carlo with priors on $(\log r, \mathrm{Se}_0)$. The prior on $\log r$ is taken from the engine substudy's estimate (§11, analysis iii) if that estimate is precise enough. Otherwise it is a pre-specified wide prior, $\log r \sim N(0, 0.1^2)$, which is agnostic about direction. Report the median and the 2.5% and 97.5% simulation intervals, including random error.

## 11. Engine-proxy substudy (small subsample)

**Purpose.** Build a cheating proxy that does not depend on Lichess's detection, and use it to (i) check whether adversity predicts the proxy the way it predicts flags, (ii) check the proxy against flags, and (iii) estimate $r$ directly.

**Sample.** About 300 accounts (D6), drawn after the outcome pull from a design fixed now: stratified random sampling over adversity tertile × outcome (`open_tos`, `open_clean`, `closed`), with `open_tos` oversampled to about one third of the sample. Sampling weights are recorded, and population-level estimates are design-weighted.

**Games and metrics.** For each sampled account, take games $1..K$ (window E, early) and games $K+1..N$ (window L, later) from the dump movetext. Per move, compute engine rank and centipawn loss for the account *and* its opponents, using an adapted `engine_ranks.py`. Settings: Stockfish 19, fixed depth (D6), `Threads=1`, hash cleared per position, first 10 plies skipped, evaluations clipped at ±300 cp (the script's existing constants). Per account and window, compute top-1 match rate, ACPL, and Lichess-style accuracy.

*Engine settings amended 2026-11-24 (§15.2), before any outcome or engine data:* the settings in the paragraph above are replaced by a fixed budget of 1,000,000 nodes per position, MultiPV 5, `Threads=1`, Hash 64 MB, hash cleared per position. Per move, record the played move's rank among the 5 lines (1 to 5, or outside the top 5) and its eval distance from the best move, $\delta$ in centipawns and $\delta^{W}$ in expected-score units, with mate scores kept explicitly. Full specification: `docs/engine_settings.md`.

**Proxy.** Define:
- $J_i$ = change in top-1 match rate from window E to window L;
- $\Pi_i = 1$ if the window-L top-1 match rate is above the 99th percentile of opponents in the same games within ±100 rating points.

The opponents are the reference group, as in the single-account study.

**Analyses.**
1. $J$ and $\Pi$ regressed on $A$ plus `ns(S)`. Same sign and similar magnitude as $\hat\theta$? Reported with intervals; expected to be imprecise.
2. Proxy validity: $P(\Pi=1)$ among `open_tos` accounts against $P(\Pi=1)$ among `open_clean` accounts. The proxy rate among `closed` accounts gives a rough read on how many hidden flagged accounts that group contains, which feeds the R6 bounds.
3. **Estimate of $r$:** among $\Pi=1$ accounts, the flag rate in high-adversity against low-adversity tertiles. This feeds §10.

**Budget.** About 300 accounts × 20 games × 2 sides × about 24.5 analysed plies (mean game length 58.7 plies, less the 10 skipped) is about 290k positions **[V: live check]**. That is of the order of 100 CPU-hours at depth 18 with MultiPV 3 **[rough; benchmark 1,000 positions on David's machine first]**. The script still has to be tested against real Stockfish (so far it has only been run against a fake engine), and it needs a per-account summarise mode.

*Amended 2026-11-24 (§15.2):* the runtime is checked at 1,000,000 nodes on David's machine with `tools/engine_calibrate.py` before the run (`docs/engine_settings.md` §5). The script now runs against real Stockfish (smoke test in that document).

## 12. Procedure and reproducibility

1. **Outcome-free stages:** header extraction, cohort, exposure, and covariates. At each stage, David sees counts and intermediate tables, including the §3.4 flow counts, the distribution of $A$, the absolute RatingDiff decay plot, the survival-to-$N$ curve, and the §7 balance tables.
   **Outcome-blindness rule:** cohort-side data comes only from the dumps and `POST /api/games/export/_ids`. `/api/games/user` is never called on cohort accounts, because it returns 404 for closed accounts and so reveals the outcome **[V]**.
2. Amendments to this plan made in light of those outcome-free checks are logged in §15, then the plan is tagged `prereg-v1.0`.
3. **Outcome pull:** every username is pulled on one date $T$, the date the pull actually runs, recorded in the pull manifest (amendment 2026-12-01); raw JSON is cached and not inspected until the models run. Testing the pull code uses usernames from *outside* the cohort (for example, a different month), and test output is checked for schema only.
4. Models are run once as specified. Every deviation is reported in a "Deviations from pre-registration" section of the write-up.
5. **Recorded:** dump months and SHA-256 hashes, extractor git commit, Python and R package versions, Stockfish build and `bench` node count, API pull timestamps, and the random seeds used for sampling and bootstrap.

## 13. Facts

**Verified [V]** by the verification thread from lila source (`eb024cba`) and the API spec. Links are in `docs/data_facts.md`.

1. `tosViolation` means an engine mark or a boost mark. Marks can be reversed.
2. A closed account returns only `{id, username, disabled: true}`: no `tosViolation`, `createdAt` or perfs.
3. Ratings are per perf. Each perf starts at 1500 with RD 500 and volatility 0.09 (since 2020-09; before that RD 350 and volatility 0.06).
4. Pairing: since 2020-10, provisional pool players (RD $\ge 110$) get a random pairing rating $\sim N(r, (0.3\thinspace \mathrm{RD})^2)$, truncated to $\pm\mathrm{RD}$. The first pool game uses a virtual 1460 since 2024-11, and 1450 since 2025-01-17. Untrusted new users have been paired 100 lower with half the spread since 2025-01-22. Pool and custom-seek games cannot be told apart in the PGN.
5. New players score 0.37 on average in their first rapid game (lila commit `0a26cc6d`).
6. Marked players are paired only with other marked players.
7. `Termination = "Rules infraction"` means client-side self-report cheat detection ended the game. The API gives no ban date.
8. `/api/users` quota: about 180k ids per day with a token, about 60k without.
9. Live (David's machine, 2026-11-24; `docs/plan_checks.md`): closed accounts return only `{id, username, disabled}`, and `tosViolation` is present only when true. Ids that don't exist are dropped silently. `/api/users` is case-insensitive and removes duplicates. The header set and Event wording are as described in §3.2. Provisional status lasts through game 10 for all accounts. `/api/games/export/_ids` returns `source` and works blindly for closed accounts.

**Pending verification [PV]:**

1. Bulk endpoint behaviour on 429.
2. Whether a username can be reused after closure.
3. Whether, in a "Rules infraction" game, the losing side is always the detected player.
4. Whether games without a RatingDiff never change the rating (checked by the rating chain in §3.2).

## 14. Decisions (all adopted; signed off by David on 2026-11-24)

| | Decision | Adopted |
|---|---|---|
| D1 | Cohort month(s) and lookback | Pool 2025-03 to 2025-05, fixed in advance: one month projects to about 30k, right at the old trigger. 3-month lookback; dumps 2024-12 to 2025-07 |
| D0 | Primary outcome contrast | `open_tos` against `open_clean` among accounts open at $T$; `closed` kept as its own level, with the R6 closure tipping point as the main closure sensitivity |
| D2 | Primary exposure | Points dropped $A$, rather than actual-minus-expected, because of the floor problem in §4. $K=10$ and $N=20$, with the R2 grid |
| D3 | Reverse-causation exclusion in the primary analysis or only as sensitivity | In the primary analysis, with score $\ge 0.9$ or rating after $K \ge 2100$ (about 2–3% excluded). It selects on early-game variables, not on the outcome, and removes a known bias toward the null; results are shown both ways |
| D4 | One-sided $\alpha$ | 0.025, so the confirmatory decision matches a two-sided 95% CI excluding 1 |
| D5 | Count plies from movetext (no move parsing) for the sandbagging screen | Yes: about 10.5k games/s, about 3 h per month on one core. Count only rating-losing games |
| D6 | Engine substudy size and depth | About 300 accounts, depth 18, MultiPV 3, after a benchmark. *Amended 2026-11-24 (§15.2): 1,000,000 nodes per position instead of a fixed depth, and MultiPV 5* |
| D7 | Second outcome pull at $T+3$ months | Yes. It is cheap and shows detection lag; it can be the panel tracker's $T+3$ wave |
| D10 | Which games count | At least 2 plies played (Swiss no-shows excluded); "Rules infraction" games dropped from exposure windows; games without a RatingDiff kept and flagged (§3.2) |
| D11 | Deleted accounts | Players named `?` are dropped. None appeared in 835,703 games from 2025 in the pipeline smoke test, so the rule removes nothing in practice. How deleted accounts appear is still [PV] |
| D9 | Tournament games in the first $K$ | Include arena and swiss games, with arena share and swiss share as two separate covariates; the natural experiment uses `source = pool` games only |
| D8 | Status of the rules-infraction outcome $Y^{RI}$ | Descriptive only: 1 in 61k games in the live sample, far too few events to model |

## 15. Changes

### 15.1 Changelog before the freeze

| Date | Section | Change | Reason | Before or after outcome access |
|---|---|---|---|---|
| 2026-11-24 | §1, 3, 6, 7, 9, 13, 14 | v0.2: four observed outcome levels (closed accounts hide the ToS flag); cohort no earlier than 2025-02; untrusted-pairing bias added; rules-infraction secondary outcome added | Verified facts from the data and API verification thread | Before (no outcome data accessed) |
| 2026-11-24 | §3.2, 3.4 | Rapid classification includes swiss events; first $K$ ordered by UTC timestamp; fallback for missing RatingDiff; RatingDiff cut for the provisional check | David's live dump and API check | Before (no outcome data accessed) |
| 2026-11-24 | §3–5, 7, 8.5, 9, 11–14 | Cohort pooled 2025-03 to 2025-05; reverse-causation rating cut 2100; games indexed over rating-updating games; separate arena and swiss shares; API `source` used for the natural experiment; closure tipping-point analysis; rules-infraction outcome descriptive only; $\sigma_{A\mid S}=1.38$; outcome-blindness rule | Outcome-free plan checks (`docs/plan_checks.md`) | Before (no cohort outcome data accessed) |
| 2026-11-24 | header, §3.2, 3.4, 9, 14 | **v1.0 freeze.** Game-counting rule from the pipeline smoke test (2 or more plies; "Rules infraction" games out of exposure; missing-diff games kept and flagged); the start check uses the Glicko-2 interval; the sandbagging screen counts losses with a missing diff; decisions D0, D10 and D11 recorded; David's sign-off and the AI-assistance note | Pipeline smoke test (PR #8) and David's sign-off | Before (no cohort outcome data accessed) |

### 15.2 Amendments after the freeze (`prereg-v1.0`)

| Date | Section | Change | Reason | Outcome data accessed before the change? |
|---|---|---|---|---|
| 2026-11-24 | §1, 3.2, 7, 8.5, 9–11 | **Typographical erratum, rendering only; meaning unchanged.** Changed LaTeX that GitHub's math renderer mangles, because Markdown consumes the backslash before punctuation, or reads `*` as emphasis: `\{ \}` became `\lbrace \rbrace`, `\,` became `\thinspace`, `\;` became `\ `, `^*` became `^{\ast}`, and the §8.5 column headers `0.5\%`/`2\%` became `0.005`/`0.02`. Reported by David. | Display bug | No (no cohort outcome data accessed) |
| 2026-11-24 | new §0, §1 | **Clarification, presentation only; design unchanged.** Added a §0 notation table that defines every symbol, with explicit definitions of $\mathrm{Se}$ and $\mathrm{Sp}$ and the total-probability identity behind the §1 equation. Removed the leftover spacing commands around "+" in the §1 equation. Requested by David. | Readability | No (no cohort outcome data accessed) |
| 2026-11-24 | §0 | **Clarification, presentation only.** Added a note on the star convention ($Y^{\ast}$ is observed, $C$ is the truth). Requested by David. | Readability | No (no cohort outcome data accessed) |
| 2026-11-24 | top | **Presentation only.** Added a linked table of contents. Requested by David. | Navigation | No (no cohort outcome data accessed) |
| 2026-11-24 | header | **Wording only; design unchanged.** Reworded the AI-assistance row to the repository-wide disclosure, which describes David's role more accurately. Requested by David. | Accuracy of the disclosure | No (no cohort outcome data accessed) |
| 2026-11-24 | §10 | **Clarification, presentation only; design unchanged.** Added an "Intuition (heuristic, not observed)" box on why $\mathrm{Se}$ may rise or fall with $A$. Requested by David. | Readability | No (no cohort outcome data accessed) |
| 2026-11-24 | top | **Clarification, presentation only.** Defined "later" in the opening question (flag status at the pull date $T$), pointing to §1, §5 and §6. Requested by David. | Readability | No (no cohort outcome data accessed) |
| 2026-11-24 | §3.2, 3.3, 8.5 | **Clarification; design unchanged.** Added the outcome-free time-control check behind "rapid only" (§3.2), and the justification for a three-month window, from an outcome-free precision analysis (`studies/precision/`): minimum detectable effects for the primary, bias-corrected and natural-experiment estimates by number of months, with a Monte Carlo check. Inputs: the projected cohort counts and $\sigma_{A\mid S}$ from `docs/plan_checks.md`, the flag rate among open non-cohort 2025-06 starters seen there (3 of 262), and the calibrated pairing simulator of `studies/self_report_start`. Requested by David. | Document why three months is enough | No (no cohort outcome data accessed) |
| 2026-11-24 | §0, 9 (R8), 12 | **Amendment: fixed the pull date** $T$ = 2026-12-01, so R8's second pull falls on 2027-03-01. If the pull slips, $T$ is the actual date, recorded in the pull manifest. The plan had said only "one date $T$". Rationale: a round date about 18 months after the last cohort month (§3.3). David was indifferent to the exact date. | Make "later" precise before any pull | No (no cohort outcome data accessed; no pull made) |
| 2026-11-24 | §4, §0 | **Amendment: added a secondary exposure; primary $A$ unchanged.** $A^{(r)}$ = rating lost over the first $K$ games, with (a) its marginal association and (b) its effect given $A$, plus the precision of (b). Requested by David: a big red rating loss is salient on its own. | Salience of the displayed rating loss | No (no cohort outcome data accessed) |
| 2026-11-24 | new §8.6, §0 | **Amendment: added pre-specified secondary analyses; primary analysis unchanged.** Heterogeneity by four moderators (rating band, time control, likely untrusted status, return gap) in a hierarchical logit with partial pooling, the number of estimable cells from the precision analysis, and a fixed rule for when a heterogeneous effect may lead the write-up. Requested by David. | Let a nuanced effect be reported as pre-specified if the pooled effect is null or marginal | No (no cohort outcome data accessed) |
| 2026-11-24 | §0, §11, §12 (item 5), §14 D6 | **Design change to the engine-proxy substudy's engine settings, made before any outcome or engine data.** Replaces "fixed depth (D6)" in §11 and "depth 18, MultiPV 3" in D6. Stockfish searches each position with a fixed budget of 1,000,000 nodes (the budget Lichess's own server analysis spends per move on a requested game analysis), MultiPV 5, `Threads=1`, Hash 64 MB, and the hash cleared before every position. Per move it records the played move's rank among the 5 lines (1 to 5, or outside the top 5), the eval of every line with mate scores kept explicitly, and the played move's eval distance from the best move, in centipawns and in expected-score units (Lichess conventions: evals clipped at ±1000 cp, mate counted as ±1000 cp). A move outside the top 5 is searched on its own, and its distance is floored at line 5's. Per account and window, the summaries are top-1 and top-5 rates, ACPL and Lichess-style accuracy. Unchanged: about 300 accounts, the sampling design, windows E and L, the 10 skipped plies, the ±300 cp rule for informative positions, and the proxies $J$ and $\Pi$. The §11 runtime estimate is replaced by a timing check on David's machine at 1,000,000 nodes; if the projected run time is impractical, David decides between accepting it and 500,000 nodes, logged as a further amendment. The §12 build record is now written to a manifest automatically (engine id, binary SHA-256, `bench` node count). Full specification, verified sources and a smoke test: `docs/engine_settings.md`. Requested by David. | **Nodes rather than depth:** a node budget tracks search effort the way a time budget does, without making results depend on the machine. **MultiPV 5:** the most lines the Lichess analysis board can show (verified in lila source) and, per a Chess.com article, the most Chess.com's board shows. So the top 5 is what a casual cheater can see without a bespoke tool. **Eval distance as well as rank:** rank alone cannot tell a position where line 2 is already a blunder from one where many moves are about equal. The expected-score scale handles won and lost positions, where centipawn gaps saturate. | No (no cohort outcome data accessed, and no cohort game analysed by an engine) |
| 2026-12-01 | top, §0, 3.3, 9 (R8), 12 | **Amendment: the pull date $T$ is to be determined; it is no longer fixed in advance.** Replaces $T$ = 2026-12-01 from the 2026-11-24 amendment. $T$ is the date the bulk outcome pull actually runs, recorded in the pull manifest, and R8's second pull is at $T$ + 3 months. Everything else about the pull is unchanged: one bulk lookup of every cohort account, raw responses cached, and no outcome data viewed before the models run. Requested by David. | 2026-12-01 passed before the pipeline (extract, cohort, pull) had run; tying $T$ to the actual pull keeps "later" precise without picking a new date | No (no cohort outcome data accessed; no pull made) |
| 2026-12-01 | §10 (exact version) | **Clarification of the method; the estimand is unchanged.** The "exact version" is maximum likelihood with $\mathrm{Se}(A) = \mathrm{Se}_0 r^{A}$ and $\mathrm{Sp}$ built into the likelihood, $P(Y^{\ast}=1 \mid \cdot) = \mathrm{Se}(A)\thinspace\pi + (1-\mathrm{Sp})(1-\pi)$, with sandwich standard errors, over the grid $\mathrm{Se}_0 \in \lbrace 0.1, 0.3, 0.5, 0.8 \rbrace$, $r \in \lbrace 1, 1.05, 1.1, 1.2 \rbrace$, $1-\mathrm{Sp} \in \lbrace 0, 10^{-4}, 10^{-3} \rbrace$, skipping grid points where $\mathrm{Se}_0 r^{A} > 1$ at an observed $A$. It is not a closed-form plug-in back-correction. The $1/\mathrm{Se}$ case-weighting the frozen text describes is kept as a comparison only, because it is itself a rare-outcome approximation. The $r$ grid and the skip rule were already in the INFER code (`R/study1/infer_lib.R`, `bias_exact()` and `fit_misclass()`, written and simulation-checked before any outcome data) but not in the plan text. Requested by David. | The frozen text was ambiguous between ML and record-level reweighting; only ML is exact without the rarity assumption | No (no cohort outcome data accessed; no pull made) |

## 16. Caveats for the write-up

- **Scope:** the results describe *detectable* cheaters only. Undetected cheaters may differ systematically (more careful, more strategic), and nothing here says whether they respond to early defeats in the same way.
- **Membership depends on exposure:** early adversity may change *how* someone cheats (abruptly or gradually), and so whether they can be detected, separately from *whether* they cheat. The estimate is not an effect "within a fixed population of catchable people".
- **No ban date:** flags may reflect behaviour long after the first $K$ games.
- **The ToS flag is wider than engine use** (it includes boost marks), and it can be seen only for accounts still open at $T$ (see §6).
- **Within-rating luck is not the policy lever:** see §1.
- **Generalisation:** Lichess rapid in one cohort period; results may differ for blitz, for other periods, and for other platforms' rating systems.
