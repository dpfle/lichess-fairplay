# Study 2 analysis plan (pre-registration): early adversity and retention

**Stage: INFER (plan).** Companion to [Study 1](../../docs/analysis_plan.md).

**Question.** Does a rough start on a new Lichess account (everyone starts at 1500) make the player more likely to stop playing?

| | |
|---|---|
| Version | **1.0**, to be frozen by the git tag `retention-prereg-v1.0` |
| Status | Written before any retention outcome was computed for the cohort (see §11 for what had been seen). Changes after the tag go in §13.2 with a date and a reason, and are reported as deviations. |
| Relation to Study 1 | Shares Study 1's cohort rules (§3.4 steps 1–4), game-counting rule (D10), exposure $A$ (§4) and pipeline tables. Study 1's frozen plan is not changed by this document. |
| Facts | **[V]** marks facts verified in `docs/data_facts.md` or Study 1 §13; **[PV]** marks facts still unchecked. |
| AI assistance | David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content. In this plan, the §12 design choices were adopted by Claude under David's standing delegation and reviewed by David before tagging. |

---

## Contents

- [0. Notation](#0-notation)
- [1. Why this study, and what is already known](#1-why-this-study-and-what-is-already-known)
- [2. Estimands and the one confirmatory test](#2-estimands-and-the-one-confirmatory-test)
- [3. Data, cohort and follow-up](#3-data-cohort-and-follow-up)
- [4. Outcomes](#4-outcomes)
- [5. Why not adjust for settled rating](#5-why-not-adjust-for-settled-rating)
- [6. Primary analysis: the first-game pairing experiment](#6-primary-analysis-the-first-game-pairing-experiment)
- [7. Secondary analysis: landmark at game K (Study 1's exposure)](#7-secondary-analysis-landmark-at-game-k-study-1s-exposure)
- [8. Exploratory analyses](#8-exploratory-analyses)
- [9. Sensitivity and bias analyses](#9-sensitivity-and-bias-analyses)
- [10. Precision](#10-precision)
- [11. Procedure, blinding and reproducibility](#11-procedure-blinding-and-reproducibility)
- [12. Decisions](#12-decisions)
- [13. Changes](#13-changes)
- [14. Caveats for the write-up](#14-caveats-for-the-write-up)
- [References](#references)

## 0. Notation

Look up any symbol here first; the last column says where it is defined. Subscript $i$ indexes accounts, and $j$ indexes an account's counted rated rapid games in time order (Study 1 §3.2). Symbols shared with Study 1 keep Study 1's meaning.

**Indices, times and windows**

| Symbol | Meaning | Where |
|---|---|---|
| $i$, $j$ | Account; its $j$-th counted rated rapid game | §3 |
| $K$ | Early window, as in Study 1: the first $K$ counted games (primary $K=10$) | §7 |
| $M$ | Cohort month: 2025-03, 2025-04 or 2025-05 | §3 |
| $t_{ij}$ | UTC start time of game $j$. $t_{i1}$ is the account's **time zero** | §3 |
| $\tau$ | End of follow-up: the start of the month after the last dump month extracted (2025-08-01 with dumps to 2025-07) | §3.3 |
| $[a, b)$ d | A window of days after time zero, $[t_{i1} + a\text{ d},\ t_{i1} + b\text{ d})$ | §4 |

**Game-level quantities (PGN headers)**

| Symbol | Meaning | Where |
|---|---|---|
| $R_{ij}$, $R^{o}_{ij}$ | Pre-game rating of the account, and of its opponent, in game $j$ | §6 |
| $O_{ij}$ | Score in game $j$: 1, 1/2 or 0 | §6 |
| $Z_{ij}$ | Pairing offset in game $j$: $R^{o}_{ij} - R_{ij}$ | §8.1 |
| $Z^{(1)}_i$ | **First-game pairing offset** $R^{o}_{i1} - 1500$ (Study 1's $Z^{(1)}$). The primary "treatment" | §6 |
| $Z_i$ | Mean pairing offset over the account's pool games among the first $K$ (Study 1's $Z$) | §7 |

**Account-level variables**

| Symbol | Meaning | Where |
|---|---|---|
| $A_i$ | Early adversity, Study 1's primary exposure: points dropped in the first $K$ games, $\sum_{j \le K}(1 - O_{ij})$ | §7 |
| $D_i$ | Points dropped in game 1, $1 - O_{i1}$ | §6 |
| $R_{iK}$ | Rapid rating after game $K$: Lichess's own skill estimate at the landmark | §7 |
| $S_i$ | Study 1's settled rating (after game $N=20$). Used only in the mirror analysis, for reasons given in §5 | §5, §9 |
| $W_i$ | **Design covariates** fixed before game 1 is played: time control, hour block, weekday, calendar week and colour of game 1, cohort month | §6 |
| $X_i$ | Landmark covariates: $W_i$ plus arena, swiss and non-pool shares of the first $K$ games and the modal time control (Study 1 §5, without activity) | §7 |
| $U_i$ | Unmeasured persistence, or "grit": anything that makes a player keep playing regardless of results | §5, §7 |

**Outcomes** (all count rated *standard* games in **any** speed, from the dumps; superscripts are day windows from time zero)

| Symbol | Meaning | Where |
|---|---|---|
| $Y^{30}_i$ | **Primary outcome: still active at day 30.** 1 if the account plays at least one rated game in $[30, 60)$ d | §4 |
| $Y^{7}_i$ | Returns within a week: at least one more rated game in $(t_{i1}, t_{i1} + 7\text{ d}]$ | §4 |
| $Y^{60}_i$, $Y^{90}_i$ | Active in $[60, 90)$ d, and in $[90, 120)$ d (only if those days are observed, §3.3) | §4 |
| $G^{60}_i$ | Number of rated games after game 1, in $(t_{i1}, t_{i1} + 60\text{ d})$ | §4 |
| $T_i$ | Time from $t_{i1}$ to the **first lapse**: the start time of the first game that is followed by 30 days with no rated game. Right-censored at $\tau - 30$ d | §4 |
| $Q_{ij}$ | Quits after game $j$: 1 if no rated game in $(t_{ij}, t_{ij} + 30\text{ d}]$ | §8.1 |

**Estimands and model terms**

| Symbol | Meaning | Where |
|---|---|---|
| $\beta$ | **Primary estimand:** change in $P(Y^{30}=1)$, in percentage points, per 100 points of first-game pairing offset $Z^{(1)}$, given $W$. An intention-to-treat effect of a harder first opponent | §2, §6 |
| $\pi$ | First stage: change in $E[D]$ (expected points dropped in game 1) per 100 points of $Z^{(1)}$ | §6 |
| $\beta / \pi$ | Wald (IV) estimand: effect of one point dropped in game 1 on $Y^{30}$, among accounts whose game-1 result the offset moves | §6 |
| $\phi$ | Landmark estimand: change in $P(Y^{30}=1)$ per extra point of $A$, given $R_{K}$ and $X$, among accounts that reached game $K$ within 14 days | §7 |
| $\phi_{\text{IV}}$ | $\phi$ instrumented by $Z$ instead of adjusted for $R_K$ | §7 |
| $\text{ns}(\cdot, d)$ | Natural cubic spline with $d$ degrees of freedom | §6 |
| $H_0$, $H_1$ | $\beta \ge 0$ against $\beta < 0$, one-sided $\alpha = 0.025$ | §2 |

*Notation choices.* A superscript on $Y$ is a **window**, not a power. $Z$ always means an offset that Lichess's pairing partly randomises (§6.1), and $A$, $D$ always mean points dropped, which the player experiences. Study 1 starred observed proxies ($Y^{\ast}$); here no star is needed, because the outcomes are observed directly in the dumps. What they measure (rated standard play, not logins) is a scope limit, stated in §4, not a misclassification.

## 1. Why this study, and what is already known

**Thesis this study serves.** The project's overall argument is that a fixed 1500 start sets weak new players up to fail. Study 1 asks whether that pushes some of them to cheat. This study asks the more common harm: whether they stop playing. A platform loses far more players to quitting than to cheating, so even a small effect matters. The estimates are reported with the same care whichever way they come out.

**Prior work (quick, bounded search on 2026-11-24, abstracts and press releases only; full texts not read).** Losing and quitting in games has been studied, so the question is not new in general. What we found:

| Work | Data and design | Relevance |
|---|---|---|
| Avoyan, Khubulashvili & Mekerishvili (2025), *Management Science* 71(6) | Chess.com, structural model of when players stop a session | Two types: some stop after a loss, others after a win. **Session stopping among established players, not new-account retention.** |
| Chen, Elmachtoub & Lei, *Management Science* (INFORMS release 2026-06-01) | 5.4M **Lichess** matches; matchmaking model where players churn after losing streaks | Engagement-optimal matchmaking beats skill-based by about 4–6%. Uses Lichess, but models churn of the general population; whether new accounts are treated separately is unknown to us **[PV]** |
| Chen, Xue, Kolen & Aghdaie (2017), EOMM, WWW | EA games, churn model plus simulation | Matchmaking that targets churn risk; reported gains of 0.3–1.1% retained, simulation-based |
| Kang, Suh & Kim (2024), *Heliyon* | 6M matches of a casual game, two-way fixed effects | Being matched with weaker opponents lowers churn more than fair matches; streak effects vary by level. Observational panel, not randomised |
| Activision (2024), white paper on SBMM | Randomised A/B test, Call of Duty | Loosening skill-based matchmaking made most players less likely to return. Industry report, not peer-reviewed |
| Haenni (2019), *Games and Economic Behavior* 115 | Random pairings in amateur tennis | Closest causal design: losing delays re-enrolment by about 10% |
| Gee et al. (2025), arXiv 2503.21713 | Online chess, hierarchical Bayesian winner/loser effects | Little evidence of experiential effects that hold across all players |
| Cognitive Science 2026, "metacognitive appraisal and quitting" (IIT Kanpur) | Large online chess dataset | Players persevere more at higher skill and against stronger opponents |

Neither Lichess nor Chess.com appears to publish a retention analysis of the starting rating, although Chess.com moved to a self-chosen start (400 to 2000 by stated experience), and Lichess forum threads ask for the same.

**What is new here.** (i) The population is **new accounts in their first games**, where a fixed 1500 start creates the mismatch, not established players' session stopping. (ii) The primary design uses **Lichess's own randomised pairing rating** for provisional players **[V]** as a natural experiment on the strength of a new player's first opponent, which is closer to the policy lever (who a newcomer is paired against) than any adjusted regression. (iii) Retention is measured over weeks, from the open dumps, so the whole analysis is reproducible by anyone. (iv) It is run alongside a cheating outcome on the same cohort and exposure.

## 2. Estimands and the one confirmatory test

**Primary estimand.** Among new rapid-first accounts whose first counted game was a pool game (§3.1),

$$
\beta = \frac{\partial}{\partial (Z^{(1)}/100)} \thinspace P\left(Y^{30} = 1 \mid Z^{(1)}, W\right),
$$

the change in 30-day activity per 100 points of first-opponent strength, holding the design covariates fixed and estimated as a linear slope (§6.2). It is an intention-to-treat effect of a harder first pairing. It does not need a skill adjustment, because the offset is partly randomised by Lichess (§6.1).

**Confirmatory test.** $H_0: \beta \ge 0$ against $H_1: \beta < 0$ (a harder first opponent lowers retention), one-sided, $\alpha = 0.025$. This is the only confirmatory test. Everything else is estimation with intervals and is labelled secondary, exploratory or sensitivity. A null or positive result is reported with the same prominence. "Not significant" is not reported as "no effect".

**Why this and not Study 1's $A$ as primary.** $A$ is defined only for accounts that reach game $K$, and only 39% of new rapid-first accounts do **[V: Study 1 §4]**. Most quitting happens before game $K$, so a $K$-game exposure misses most of the outcome, and the accounts that reach $K$ despite a rough start are selected for persistence (§7). $A$ is the secondary estimand, so that the two studies share an exposure.

**Policy reading.** A lower or chosen start would mainly change *who a weak newcomer is paired against* in the first games. $\beta$ is the effect of that, for one game, over a range of about ±150 points. Carrying it to "start weak players at 1000" needs extrapolation beyond the randomised range and over many games; the write-up says so (§8.4).

## 3. Data, cohort and follow-up

### 3.1 Cohort

- **Base cohort $\mathcal{B}$:** accounts passing Study 1 §3.4 steps 1–4 in cohort months 2025-03 to 2025-05: first rapid game in $M$, no rated game in any speed in the three lookback months, first observed game is rapid, first counted game starts at 1500 and passes the start check (or lacks a RatingDiff, kept and flagged), not a BOT, not in the plan-check name list **[V: pipeline `accounts_flags`]**. No minimum number of games.
- **Primary analysis set $\mathcal{P}$:** accounts in $\mathcal{B}$ whose game 1 has API `source = pool` (from `fairplay sources`) **[V: source is returned]**. Pool is about 79% of first-10 games **[V]**. Lobby seeks, friend games, arenas and swiss pair differently or by choice, so their offsets are not randomised in the same way.
- **Landmark set $\mathcal{L}$ (§7):** accounts in $\mathcal{B}$ with at least $K$ counted games, game $K$ played within 14 days of $t_{i1}$, and not flagged by Study 1's reverse-causation rule (D3).

Study 1's step 5 ($N$ games) and step 6 are **not** applied to $\mathcal{B}$ or $\mathcal{P}$: both condition on continuing to play, which is the outcome.

### 3.2 Source tables

All inputs are already produced by the Study 1 pipeline, which this study does not change:

- `study1.duckdb` tables `accounts`, `accounts_flags`, `exposure`, `games_seq`, `game_sources`;
- the stage-1 game Parquet `data/games/month=YYYY-MM/games.parquet` (every rated standard game in every speed), read directly for the outcomes, because `games_seq` holds rapid games only up to the end of $M+2$.

### 3.3 Follow-up and censoring

Follow-up ends at $\tau$, the start of the month after the last extracted dump. With David's current extraction (2024-12 to 2025-07), $\tau$ = 2025-08-01. Game 1 is no later than 2025-05-31, so **$[30, 60)$ d is observed for every account, and $Y^{30}$, $Y^{7}$ and $G^{60}$ need no censoring.** $Y^{60}$ needs the 2025-08 dump, and $Y^{90}$ needs 2025-09; each is computed only for accounts whose whole window ends before $\tau$, and is reported as not available otherwise. Restricting by calendar date in this way depends only on the date of game 1, which is fixed before exposure, so it does not bias the comparison; it changes the population, which is reported.

$T$ is right-censored at $\tau - 30$ d (a lapse can only be confirmed 30 days after it starts). Censoring is administrative and depends only on calendar time.

**Recommended:** extract 2025-08 and 2025-09 as well (about 2 × 30 GB, the same `extract` command), which makes $Y^{60}$ and $Y^{90}$ available for every account. The primary analysis does not need them.

*Amended 2026-12-01 (§13.2), before any retention outcome was computed:* the 2025-08 and 2025-09 dumps are **not** being extracted for now, so $\tau$ = 2025-08-01 and $Y^{30}$ stays the primary outcome. Under the rule above, $Y^{60}$ is reported only for accounts with game 1 before 2025-05-03 (the 2025-03 and 2025-04 cohorts and the first two days of 2025-05), and $Y^{90}$ only for game 1 before 2025-04-03 (the 2025-03 cohort and the first two days of 2025-04); S8 and S10 use these restricted sets, labelled as such. **Fixed now, to avoid forking paths:** if 2025-08 and 2025-09 are added later, for any reason, $Y^{60}$, $Y^{90}$, S8 and S10 are re-run exactly as pre-specified on every account, whatever the $Y^{30}$ result. The full-coverage estimates then become the reported ones, and the restricted estimates stay in the record as a deviation. Neither run changes the primary analysis or its test.

## 4. Outcomes

All outcomes count **completed rated standard games in any speed** (result 1-0, 0-1 or ½-½; Study 1 D12), against anyone, including BOTs, in arenas and swiss. A player who moves from rapid to blitz has not quit.

| Outcome | Definition | Role |
|---|---|---|
| $Y^{30}$ | ≥ 1 rated game in $[30, 60)$ d | **Primary** |
| $Y^{7}$ | ≥ 1 rated game after game 1 within 7 days | Secondary: immediate return |
| $G^{60}$ | Count of rated games after game 1 within 60 days | Secondary: intensity |
| $Y^{60}$, $Y^{90}$ | ≥ 1 rated game in $[60, 90)$ d, $[90, 120)$ d | Secondary, if observed (§3.3) |
| $T$ | Time to first 30-day lapse (§0) | Secondary: survival |
| $Y^{30}_{\text{rapid}}$ | $Y^{30}$ counting rapid games only | Sensitivity S3 |

**Scope.** The dumps hold rated standard games only. Casual games, variants, puzzles, studies and simply logging in are invisible, so "inactive" means "no rated standard chess". Accounts closed by Lichess for cheating or boosting also stop appearing; §9 S2 deals with that.

## 5. Why not adjust for settled rating

Study 1 adjusts for the settled rating $S$ (rating after game 20) to separate a rough start from simply being weak. Here that adjustment is not available, for two reasons:

1. **$S$ is undefined for most of the cohort.** It exists only for accounts that played 20 games, about 29% of new rapid-first accounts **[V]**. Playing 20 games is itself a retention outcome, so adjusting for $S$ conditions on the outcome.
2. **Collider bias.** Among accounts that went on to play 20 games, those with a rough start had to be unusually persistent to get there ($A \to \text{reach } 20 \leftarrow U \to Y$). Conditioning on reaching 20 makes high-$A$ accounts look *more* persistent, biasing the effect of $A$ toward "adversity does not hurt retention".

The same problem applies, more weakly, to any skill measure taken after the exposure. So skill is handled by design instead: the primary analysis uses a pairing offset that is partly random and so independent of skill (§6), and the landmark analysis adjusts only for the rating at the landmark itself (§7). A Study 1 "mirror" with $S$, for accounts that reached $N$, is kept as a sensitivity analysis (S8) so the two studies can be compared, with the bias direction stated.

## 6. Primary analysis: the first-game pairing experiment

### 6.1 Why the first-game offset is near-random

For provisional players (RD ≥ 110) in the pool, Lichess pairs on a **random pairing rating** drawn from $N(r, (0.3\thinspace\mathrm{RD})^2)$ truncated to ±RD **[V]**. A new account's first pool game uses a virtual rating of 1450 **[V]**, so with RD 500 the pairing rating has a standard deviation of about 150 points. In the 2025-03 live slice the first-game offset had mean −48, median −32 and SD 147 among non-tournament games **[V]**. On top of that draw, the opponent depends on who is in the pool at that moment, which depends on time control and time of day. Given those, the offset is independent of the new player's unknown skill, with one known exception: since 2025-01-22, "untrusted" new users (VPN, proxy, suspicious user agent) are paired 100 points lower with half the spread **[V]** (S1).

### 6.2 Model

On $\mathcal{P}$:

$$
Y^{30}_i = \alpha + \beta \thinspace \frac{Z^{(1)}_i}{100} + \gamma^\top W_i + \varepsilon_i,
$$

a linear probability model with HC2 standard errors, where $W$ is: time control of game 1 (top 5 base+increment levels plus "other") interacted with 4-hour UTC block, weekday, calendar week of game 1, colour of game 1 and cohort month. The linear slope is the estimand; the slope is reported per 100 points with a two-sided 95% CI and the one-sided 97.5% upper bound. Alongside it:

- **Logit version** with the same terms, as an average marginal effect per 100 points.
- **Shape (exploratory):** $Z^{(1)}$ as `ns(Z1, 4)`, standardised risk curve with pointwise band; and $Z^{(1)}$ in bins of 50 points.
- **Absolute risks** at the 10th and 90th percentiles of $Z^{(1)}$.

### 6.3 Balance and instrument checks (outcome-free; run and inspected before outcomes)

1. Regress $Z^{(1)}$ on $W$ and report the partial $R^2$ of each block. These describe pool composition and are expected to be non-trivial; they are why $W$ is in the model.
2. **Placebo check:** with almost no pre-game covariates beyond $W$, balance can only be checked weakly. Report whether $Z^{(1)}$ given $W$ predicts that game 1 lacks a RatingDiff (`start_status = no_diff`). Balance is necessary but far from sufficient.
3. **First stage:** $D_i$ (points dropped in game 1) on $Z^{(1)}/100$ and $W$. Report $\hat\pi$ and its $F$ statistic.
4. The untrusted-component mixture check (S1).

### 6.4 IV estimate (secondary)

$\beta/\pi$ by 2SLS with HC2 errors: the effect of dropping a point in game 1 on $Y^{30}$, among accounts whose game-1 result the offset shifts. Reported only if $F \ge 10$. **Exclusion restriction, stated not assumed:** a stronger opponent may affect retention through more than the result, for instance through a faster or more one-sided loss, a bigger rating drop for the same result (Glicko-2 updates depend on the opponent), or a more instructive game. So $\beta$ is the headline, and $\beta/\pi$ is labelled "if the result is the only channel".

## 7. Secondary analysis: landmark at game K (Study 1's exposure)

**Population** $\mathcal{L}$ (§3.1). The 14-day limit fixes the landmark before the outcome window opens at day 30, so the outcome is measured strictly after the exposure for everyone.

**Models**, with $Y^{30}$ as outcome (and $G^{60}$, quasi-Poisson, as secondary):

- **L1, adjusted:** $Y^{30} \sim \phi A + \text{ns}(R_K, 4) + X$, HC2 errors. Given the rating Lichess shows after $K$ games, more points dropped means the account met stronger opponents, so the variation in $A$ comes mostly from pairing. Read as "same rating after 10 games, rougher road there".
- **L2, IV:** $A$ instrumented by $Z$ (mean pool offset over the first $K$ games), with $X$ and without $R_K$, 2SLS. Reported only if the first-stage $F \ge 10$.
- **L3, dose–response (exploratory):** `ns(A, 3)` in L1.
- **Effect modification:** $A \times$ band of $R_K$ ($<1200$, $1200$–$1499$, $\ge 1500$), as in Study 1 §8.4. The thesis predicts the largest harm in the lowest band.

**Known bias, stated.** Membership in $\mathcal{L}$ requires playing $K$ games, which depends on the early results and on persistence $U$. Among accounts that got there, a rough start goes with higher $U$, so $\phi$ is **biased toward zero or toward a positive effect** of adversity on retention (§5). A negative $\phi$ is therefore conservative; a null $\phi$ is not evidence of no harm.

**Study 1's screens.** The reverse-causation exclusion (D3) is applied; the sandbagging-flagged accounts (Study 1 step 7) are kept, with an estimate excluding them (S6), because deliberate early losers are not discouraged players.

## 8. Exploratory analyses

### 8.1 Game-by-game quitting, with every pairing as a small experiment

Provisional players are re-randomised at every pool game: each pairing uses a fresh draw around the player's *current* rating, with spread $0.3\thinspace\mathrm{RD}$ **[V]**. So within an account, $Z_{ij}$ is near-random given the history up to game $j$, summarised by $R_{ij}$ and $j$. For $j = 1, \dots, 15$ (the games with API sources) and pool games only:

$$
Q_{ij} \sim \beta_j^{\text{seq}} \thinspace \frac{Z_{ij}}{100} + \text{factor}(j) + \text{ns}(R_{ij}, 3) + W_i,
$$

a linear probability model with errors clustered by account, on the person-game rows of accounts still playing at game $j$. Report the pooled slope and the slope by $j \in \lbrace 1, 2\text{–}3, 4\text{–}6, 7\text{–}10, 11\text{–}15 \rbrace$. RD falls with each game, so the randomised spread, and the instrument's strength, shrink with $j$; the first stage is reported per $j$ band. A secondary 2SLS uses $Z_{ij}$ as an instrument for $1 - O_{ij}$. Rows whose 30-day window passes $\tau$ are dropped (calendar only). This uses each of the many games where newcomers drop out, not just game 1.

### 8.2 Survival

Kaplan–Meier curves of $T$ by quintile of $Z^{(1)}$, and a Cox model $T \sim Z^{(1)}/100 + \text{strata}(\text{time control} \times \text{hour block}) + W$, with a test of proportional hazards. Hazard ratios are reported as descriptive of the timing of the effect.

### 8.3 Heterogeneity

$\beta$ by time-control band (≤ 10+0, 10+5 to 15+10, longer), by colour of game 1, and by cohort month. Skill cannot be used as a modifier in the primary analysis (it is unknown at game 1). Note the floor: a very weak player loses at 1500 whichever opponent the draw gives, so $Z^{(1)}$ barely moves their result, and $\beta$ mainly reflects players near 1500. The landmark analysis by $R_K$ band (§7) is where weak players can be studied.

### 8.4 Policy translation (exploratory, simulation)

Translate the per-game effects into the policy contrast "start at 1500" against "start lower, or at a chosen rating", by simulating Glicko-2 first-$K$-game paths for players of given true strength under each start, using Lichess's pairing rule, and summing the estimated per-game effects of the offsets of §8.1. This rests on extrapolation beyond the randomised range and on the effects adding up across games, both stated in the write-up. It is the "Chess.com-style start simulation" listed in the project's follow-ups.

## 9. Sensitivity and bias analyses

| # | Variation | Purpose |
|---|---|---|
| S1 | Fit a two-component mixture to $Z^{(1)}$ given $W$; repeat §6.2 excluding accounts with high posterior membership in a component shifted by about −100 points | Untrusted-user pairing rule: untrusted accounts get easier first opponents and may churn differently, violating independence. Direction unknown |
| S2 | **Bans as a competing exit.** Accounts closed or marked by Lichess stop appearing in the pool or the dumps, and Study 1's hypothesis is that adversity causes cheating. After Study 1's outcome pull at $T$, re-estimate excluding `open_tos`, `closed` and `not_returned` accounts, and report the share of inactive accounts in those groups by $Z^{(1)}$ quintile | Separates quitting from being removed. `closed` also includes players who closed their own account, which is real churn, so the exclusion is a bound, not a correction. Until the pull, the primary result is labelled as including removals |
| S3 | $Y^{30}_{\text{rapid}}$ (rapid games only) | Speed switching |
| S4 | No covariates; and $W$ replaced by fixed effects for each time control × UTC hour × date × colour cell (absorbed by within-cell demeaning, HC1 errors with the cells counted in the degrees of freedom) | Randomisation check: the estimate should barely move |
| S5 | Include non-pool first games, with event kind interacted with $Z^{(1)}$ | Generalisation beyond the pool |
| S6 | Landmark: exclude Study 1 sandbagging-flagged accounts; drop the reverse-causation exclusion; landmark limits 7 and 21 days; $K \in \lbrace 5, 15 \rbrace$ | Landmark choices |
| S7 | Exclude accounts whose first game lacks a RatingDiff (`start_status = no_diff`) | Start check |
| S8 | **Study 1 mirror:** accounts reaching $N=20$ within 30 days, outcome $Y^{60}$, model $Y^{60} \sim A + \text{ns}(S, 4) + X$. Needs the 2025-08 dump | Comparability with Study 1; known collider bias toward no harm (§5) |
| S9 | E-value for $\phi$ (L1) | Unmeasured confounding in the adjusted landmark model |
| S10 | Outcome windows $Y^{7}$, $Y^{60}$, $Y^{90}$ for the primary model | Short-term against lasting effects |

**Specification display.** All $\beta$ variants (S1, S3–S5, S7, S10) in one specification-curve figure, and all $\phi$ variants (L1, L2, S6, S8) in another.

## 10. Precision

Illustrative, from Study 1's outcome-free counts **[V: `docs/plan_checks.md`]**: about 145k–190k rapid starters a month × 60% new and rapid-first gives roughly 90k–115k accounts a month, about 250k–300k pooled, and about 200k–240k in $\mathcal{P}$ after the pool restriction. With $\mathrm{SD}(Z^{(1)}) \approx 1.47$ hundred points and $P(Y^{30}) = p$ (assumed, not data), $\mathrm{SE}(\hat\beta) \approx \sqrt{p(1-p) / (n \cdot 1.47^2)}$:

| $n$ in $\mathcal{P}$ | $p = 0.2$ | $p = 0.4$ |
|---|---|---|
| 100,000 | 0.09 pp | 0.11 pp |
| 200,000 | 0.06 pp | 0.07 pp |

So a slope of about 0.3 percentage points per 100 points is detectable with 80% power. Covariates only shrink these. The landmark set is smaller (maybe 60k–80k accounts) and its exposure is less variable, so $\phi$ is less precise.

## 11. Procedure, blinding and reproducibility

**What had been seen before this plan.** (i) Study 1 §4 reports marginal survival among new rapid-first accounts (39% reach 10 games, 29% reach 20, 17% reach 50), not by exposure. (ii) The Study 1 smoke report (2026-11-24) has a "survival to N by early adversity" table on an 8-hour slice: 26 accounts, too few to carry information. (iii) The first-game offset distribution (§6.1) is exposure-only. No 30-day activity, lapse time or retention rate by $Z^{(1)}$ or $A$ had been computed for any cohort account.

**Order of work.**
1. This plan is committed and tagged `retention-prereg-v1.0` (David pushes the tag).
2. WRANGLE (`studies/retention/R/01_wrangle.R`) builds the analysis tables, outcome columns included. DESCRIBE (`02_describe.R`) writes the outcome-free checks of §6.3 and the flow counts. Both may run before the tag.
3. Outcome rates, the DESCRIBE outcome tables and all INFER models (`03_infer.R`) refuse to run unless the tag exists in the local repository.
4. Models run once as specified. Deviations are reported in a "Deviations from pre-registration" section.

**Interaction with Study 1's blinding.** Retention outcomes do not use the users API or the `tosViolation` flag. Account removals for cheating leave a faint trace in inactivity (S2), but Study 1's plan is frozen, so seeing retention results cannot change it.

**Recorded:** dump months and SHA-256 hashes (from the stage-1 manifests), $\tau$, git commit of this study's code and of the pipeline that built `study1.duckdb`, R and package versions (`sessionInfo()`), and random seeds.

## 12. Decisions

Adopted by Claude under David's delegation on 2026-11-24; David may change any before tagging.

| | Decision | Adopted | Why |
|---|---|---|---|
| RD1 | Primary design | First-game pairing offset $Z^{(1)}$, reduced form, on pool first games | Partly randomised by Lichess; covers every new account, not only those reaching $K$ |
| RD2 | Primary outcome | $Y^{30}$: any rated game in $[30, 60)$ d, any speed | Lasting rather than momentary retention, and fully observed with the dumps already being extracted |
| RD3 | Skill adjustment | None in the primary model; $R_K$ in the landmark model; $S$ only in the mirror (S8) | $S$ conditions on the outcome (§5) |
| RD4 | Landmark | $K = 10$ reached within 14 days | Keeps the exposure window before the outcome window for everyone |
| RD5 | Test | One-sided $\alpha = 0.025$ on $\beta$ | Same convention as Study 1 (D4) |
| RD6 | Inference | HC2 for account-level models; account-clustered for person-game models | Accounts treated as independent, as in Study 1 |
| RD7 | Bans | Not excluded in the primary analysis (no ban signal without the API); S2 after Study 1's pull | Keeps the dumps-only design; the bound comes later |

## 13. Changes

### 13.1 Before the tag

| Date | Change | Reason |
|---|---|---|
| 2026-11-24 | v1.0 drafted (PR #22) | — |
| 2026-11-24 | S4 cell definition made precise (colour added to the cell; estimator stated). Code in `studies/retention/` implements the plan; the tag covers plan and code | Implementation, before any outcome was computed |

### 13.2 Amendments after `retention-prereg-v1.0`

| Date | Section | Change | Reason | Outcome data seen before the change? |
|---|---|---|---|---|
| 2026-11-24 | header | **Wording only; design unchanged.** Reworded the AI-assistance row to the repository-wide disclosure, which describes David's role more accurately. Requested by David. | Accuracy of the disclosure | No |
| 2026-12-01 | §3.3 (S8, S10) | **Amendment: follow-up ends at 2025-08-01 for now; $Y^{30}$ primary as before.** The 2025-08 and 2025-09 dumps are not extracted, so $Y^{60}$ (game 1 before 2025-05-03), $Y^{90}$ (before 2025-04-03) and the S8 mirror are reported on the accounts whose whole window ends by $\tau$, as §3.3 and the code already do. If the two dumps are added later, for any reason, those analyses are re-run as pre-specified on every account and reported whatever the $Y^{30}$ result; the full-coverage estimates replace the restricted ones as the reported results, and the restricted ones are kept as a deviation. Requested by David. | The extra 60 GB is not needed for the primary analysis; fixing the rule now stops a later extraction from being a choice made after seeing $Y^{30}$ | No |

## 14. Caveats for the write-up

- **Retention means rated standard play**, not visits, puzzles or casual games.
- **The randomised range is narrow** (about ±150 points in one game). The policy contrast involves bigger and repeated mismatches; §8.4 extrapolates and says so.
- **Removals look like quitting** until S2 is run.
- **Landmark estimates are biased toward no harm** by selection on persistence (§7).
- **Generalisation:** rapid starters on Lichess in spring 2025, under the 2025 pairing rules.

## References

- Activision (2024). *An examination of skill-based matchmaking.* White paper (industry, not peer-reviewed). Coverage: [VGC](https://www.videogameschronicle.com/news/removing-skill-based-matchmaking-leads-to-a-drop-in-players-activision-study-suggests/).
- Avoyan, A., Khubulashvili, R. & Mekerishvili, G. (2025). Behavioral market design for online gaming platforms. *Management Science* 71(6), 4552–4565. [doi:10.1287/mnsc.2021.03628](https://pubsonline.informs.org/doi/fpi/10.1287/mnsc.2021.03628); earlier as CESifo WP 8603, "Call it a day".
- Chen, M., Elmachtoub, A. & Lei, X. Matchmaking strategies for maximizing player engagement in video games. *Management Science*, [doi:10.1287/mnsc.2023.02957](https://pubsonline.informs.org/doi/references/10.1287/mnsc.2023.02957); [INFORMS release](https://www.informs.org/News-Room/INFORMS-Releases/News-Releases/Smarter-Matchmaking-Not-Just-Equal-Skill-Could-Keep-Millions-More-Gamers-Playing-Study-Finds).
- Chen, Z., Xue, S., Kolen, J., Aghdaie, N. et al. (2017). EOMM: an engagement optimized matchmaking framework. WWW 2017. [arXiv:1702.06820](https://arxiv.org/abs/1702.06820).
- Gee et al. (2025). Investigating experiential effects in online chess using a hierarchical Bayesian analysis. [arXiv:2503.21713](https://arxiv.org/abs/2503.21713).
- Haenni, S. (2019). Ever tried. Ever failed. No matter? On the demotivational effect of losing in repeated competitions. *Games and Economic Behavior* 115, 346–362. [RePEc](https://econpapers.repec.org/RePEc:eee:gamebe:v:115:y:2019:i:c:p:346-362).
- Kang, Suh & Kim (2024). Match experiences affect interest: impacts of matchmaking and performance on churn in a competitive game. *Heliyon*. [DOAJ](https://doaj.org/article/2c3b45519be74b72972980c47ee096d9).
- Metacognitive appraisal and quitting in chess (2026), Cognitive Science proceedings. [PDF](https://www.cgs.iitk.ac.in/user/nsrivast/platipus-lab/publications/2026-metacognitive-appraisal-quitting.pdf).
- Lichess forum, "Discouraging new players": [thread](https://lichess.org/forum/lichess-feedback/discouraging-new-players) (anecdotal).
