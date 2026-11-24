# Ban-status panel: design note

> **Stage: WRANGLE (outcome data).** Design note for the ban-status panel.

*Status: draft, 2026-11-24. Tool: [`panel/`](../panel/README.md). Simulation:
[`panel/sim/cadence_sim.py`](../panel/sim/cadence_sim.py).*

The Lichess users API says whether an account is flagged, but not when it was flagged. If we
query the same accounts repeatedly, each flag time is bracketed by two pulls: the last pull
where the account was clean and the first where it was flagged. That gives interval-censored
data. Because the panel runs on calendar time, the value of starting early is that a flag
time can only be bracketed while the panel is running.

This serves two purposes:

* **Study B (landscape doc, rank 2):** time to detection, and how the detection hazard depends
  on account age, rating, time control and early adversity.
* **Study 1:** a flag-timing variable (flagged before vs after game *N*), and a direct record
  of accounts that were flagged and then closed. A single end-of-study pull would code these
  as "closed, no ToS" (see §2).

## Contents

- [1. API facts this relies on](#1-api-facts-this-relies-on)
- [2. What a snapshot can and cannot tell us](#2-what-a-snapshot-can-and-cannot-tell-us)
- [3. Event definitions (what banpanel diff writes)](#3-event-definitions-what-banpanel-diff-writes)
- [4. Cadence](#4-cadence)
- [5. Sample size](#5-sample-size)
- [6. Rate budget](#6-rate-budget)
- [7. Seed list: start soon](#7-seed-list-start-soon)
- [8. Blinding and the Study 1 pre-registration](#8-blinding-and-the-study-1-pre-registration)
- [9. Threats and limits](#9-threats-and-limits)

## 1. API facts this relies on

These come from the API spec and lila source (master, read 2026-11-24). The "Verify Lichess
data and API facts" thread verified them independently, and `docs/data_facts.md` is the
canonical record once it is merged.

| Fact | Source | Status |
|---|---|---|
| `POST /api/users`, body is up to 300 comma-separated ids as `text/plain`. Extra ids are silently dropped | spec `tags/users/api-users.yaml`; `Api.usersByIds` (`take(300)`) | verified in source |
| Results come back in request order and include closed accounts | `listWithPerfs(..., includeClosed = true)` | verified in source |
| **A closed account returns only `{id, username, disabled: true}`, with no `tosViolation` even if it was marked** | `user.JsonView.full`: `if u.enabled.no then disabled(u.light)` | verified in source |
| `tosViolation` appears only on open accounts and means **engine OR boost** mark | `JsonView.base`: `u.lame`; `UserMarks.lame = boost \|\| engine` | verified in source |
| Unknown or erased ids are omitted from the response | Mongo `$in` match, so missing docs yield no rows | inferred, **not tested live** |
| Rate limit: 1,500 credits / 10 min and 20,000 / day, per IP and per user. Cost per request is `floor(n/3)` anonymous, `floor(n/9)` with any token, `floor(n/30)` for verified accounts, minimum 1. In users: about 13.5k / 10 min and 180k / day with a token, 4.5k / 10 min and 60k / day anonymous | `web.Limiters.apiUsers`; `Api.usersByIds` | verified in source. The docs quote 10k / 10 min and 150k / day authenticated, and the tool budgets below both |
| On 429, wait at least a minute. Send one request at a time, with an identifying User-Agent | spec intro | documented |
| Marks can be lifted (appeals), and accounts can be reopened | moderation behaviour | plausible, **unverified**. The tool records both directions |

## 2. What a snapshot can and cannot tell us

Each pull codes each account as `open`, `tos` (open with `tosViolation`), `closed`
(`disabled`) or `missing` (not returned).

* **Closure hides the flag.** Suppose a flagged account is closed before our next pull. Then
  we see open → closed and never learn it was flagged. The panel's main advantage over a
  single pull is that it sees the flag while the account is still open. How well it does that
  depends on the cadence (§4).
* **ToS means engine or boost.** The API cannot separate engine assistance from
  sandbagging or boosting. The Study 1 plan already flags sandbagging as a look-alike
  ("crushed, then rise"). The panel does not fix that.
* **Closed before the panel started.** These accounts are left-censored for closure and have
  unknown flag history. A closed account returns no `createdAt`, so the dump (first game
  date) has to supply the lower bound.
* **Missing** after being present suggests erasure (GDPR deletion). It is a separate exit type.

## 3. Event definitions (what `banpanel diff` writes)

For each account and outcome, the event time *T* lies in (*L*, *R*]. Here *L* is the last pull
in the "before" state and *R* is the first pull in the "after" state. *R* is NULL if the event
is right-censored. For left-censored accounts (already in the "after" state at the first pull),
*L* is `createdAt` when known.

* `tos`: the first seen flag. If the account closes without a seen flag, it is right-censored
  at its last open pull, so closure acts as censoring for a **cause-specific** hazard.
* `closed`: the first pull at which the account is closed. `closed_prev_status` records whether
  it was open or flagged just before.
* `exit`: the first departure from `open`, with `exit_type` ∈ {tos, closed, missing}. This is
  the input to **competing-risks** models (cumulative incidence of a seen flag vs closure).
* Reversals (`tos_cleared`, `reopened`). There are also game counts at *L* and *R*, which
  bound how many games were played before the flag. Study 1 can use these for "flagged
  before game N".

In R: `survival::Surv(L, R, type = "interval2")`, or `icenReg::ic_sp` / `ic_par`. For
discrete-time hazards, expand to one row per pull interval.

## 4. Cadence

**Recommendation: pull twice weekly (Mon and Thu) for the first 12 weeks, then weekly to
26 weeks, then every 4 weeks up to 12 months.** If closures after a flag turn out to be rare,
weekly from the start is fine.

Argument, from a simulation (`panel/sim/cadence_sim.py`, 200 replicates, common random
numbers across cadences). The setup is n = 60,000 accounts, a binary covariate (50/50), and a
Weibull PH time to flag with shape 0.7 (front-loaded) and a 1% 26-week flag risk in the
reference group. The true HR is 1.5, and after a flag the owner closes the account at rate
*c* per week:

| cadence | closure rate after flag (/wk) | flags hidden by closure | SD of log-HR | efficiency vs exact | 26-wk risk estimate / truth |
|---|---|---|---|---|---|
| exact | 0 | 0% | 0.075 | 1.00 | 1.00 |
| weekly | 0 | 0% | 0.075 | 1.00 | 1.00 |
| fortnightly | 0 | 0% | 0.075 | 1.00 | 1.00 |
| 4-weekly | 0 | 5.4% | 0.077 | 0.95 | 1.00 |
| twice weekly | 0.1 | 2.5% | 0.075 | 1.00 | 0.97 |
| weekly | 0.1 | 5.0% | 0.076 | 0.99 | 0.95 |
| fortnightly | 0.1 | 9.8% | 0.077 | 0.96 | 0.90 |
| daily | 0.5 | 3.5% | 0.075 | 0.99 | 0.96 |
| twice weekly | 0.5 | 11.8% | 0.079 | 0.90 | 0.88 |
| weekly | 0.5 | 22.0% | 0.082 | 0.84 | 0.78 |
| fortnightly | 0.5 | 38.1% | 0.090 | 0.70 | 0.62 |
| 4-weekly | 0.5 | 61.5% | 0.107 | 0.49 | 0.41 |

Differential case: flagged accounts with X = 1 close twice as fast (0.5 vs 0.25 per week).

| cadence | mean log-HR (truth 0.405) | implied HR (truth 1.50) |
|---|---|---|
| daily | 0.380 | 1.46 |
| twice weekly | 0.338 | 1.40 |
| weekly | 0.277 | 1.32 |
| fortnightly | 0.170 | 1.19 |
| 4-weekly | −0.001 | 1.00 |

What this shows:

1. **Interval censoring itself is nearly free** for covariate effects at any cadence up to
   fortnightly. The information is in the event counts, not the exact times. Timing
   resolution per event is Δ/√12, so about 2 days for weekly and 1 day for twice weekly. That
   is fine for time-to-flag distributions on a scale of weeks.
2. **The real cost of a sparse cadence is flags hidden by closure.** It biases absolute risk
   downwards. If flagged accounts with different covariates close at different rates (for
   example, players who were crushed early rage-quit faster), it also biases the HR toward the
   null. That is plausible, and it is exactly the exposure Study 1 cares about. Twice weekly
   cuts that bias by about half compared with weekly.
3. The hazard is likely front-loaded (detection soon after cheating starts), so dense early
   pulls buy the most. That is the reason for twice weekly during the first 12 weeks.
4. The panel measures its own nuisance parameter. Flagged-then-closed transitions estimate
   *c*, and `closed_prev_status = 'open'` closures give an upper bound on hidden flags for a
   bias analysis. Looking at these unblinds outcomes, so specify the rule for changing the
   cadence in Study B's plan before the first pull.

These numbers come from an assumed model (Weibull shape, *c*, flag risk). They are a
sensitivity map, not estimates.

## 5. Sample size

Precision for a covariate effect is driven by the number of seen flags *D*. Schoenfeld gives
SE(log HR) ≈ 2/√D for a 50/50 binary covariate, and the simulation agrees (749 flags gives an
SD of 0.075 against 0.073 predicted). Events needed for 80% power at two-sided α = 0.05:
HR 2.0 → 65, HR 1.5 → 191, HR 1.25 → 631.

The 26-week flag risk among new rapid accounts, *p*, is **unknown**. Lichess flagged about
72k accounts in 2023 but publishes no denominator. With n = 60,000:

| p (26 wk) | expected flags | SE(log HR) | power, HR 1.25 | power, HR 1.5 |
|---|---|---|---|---|
| 0.5% | ~370 | 0.104 | 0.57 | 0.97 |
| 1% | ~750 | 0.073 | 0.86 | >0.99 |
| 2% | ~1,500 | 0.052 | 0.99 | >0.99 |

**Recommendation: 60,000 accounts from one cohort month, up to 100,000 if the seed allows.**
That detects HR 1.5 under any plausible *p*, and HR 1.25 if *p* ≥ 1%. Both sizes fit the
rate budget easily (§6). Stratified analyses (rating bands × time control) need more, and the
better way to get them is staggered cohorts (§7), not one huge panel.

## 6. Rate budget

The tool paces requests at 9,000 users / 10 min with a token (one 300-id request every 20 s)
and 3,600 / 10 min anonymously (one every 50 s). Both are below lila's limits.

| panel size | one pull, token | one pull, anonymous | twice-weekly load vs daily budget (token) |
|---|---|---|---|
| 60,000 | ~67 min | ~2.8 h (over the 55k/day anon budget, so a run may spill over) | 43% of one day's budget, twice a week |
| 100,000 | ~1.9 h | not feasible in one day | 71% |

**Use a token** (a personal token with no scopes). Lichess's request is "please do not
download all the Lichess users". A targeted research panel of ≤ 100k accounts, polled at most
twice a week, stays well inside that. Put a contact in the User-Agent.

## 7. Seed list: start soon

* **Cohort month ≥ 2025-02.** Lichess changed new-player pairing then (per the analysis-plan
  thread). Use the **newest available dump month** so the panel catches flags early in an
  account's life. Today that is presumably 2026-10, released early November
  (**to confirm** on database.lichess.org).
* **Who.** Accounts whose first rated rapid game falls in that month.
  `python -m banpanel.seed_from_pgn` is a stopgap. It streams the dump's headers and keeps
  players with the new-rating signature (Elo exactly 1500 with |RatingDiff| ≥ 100 in a rated
  rapid game). That finds first *rapid* games, so filter on the `createdAt` from the first
  pull to keep accounts created in the cohort month. Swap in the Study 1 cohort code when it
  exists, so both studies share one definition.
* **Sampling.** If there are more candidates than the panel size, take a simple random sample
  with a recorded seed, and record the candidate count in the seed `--note`.
* **Staggered cohorts.** Add each new dump month as a new seed label (for example 20k per
  month). Calendar time then separates from account age, which helps with threat (b) below.
* **Already-flagged at first pull.** The seed comes from a dump that is about 4–8 weeks old,
  so some accounts are already flagged or closed at the first pull (left-censored). Keep them
  and model them with L = `createdAt`. Do not drop them, because that conditions on surviving
  unflagged to entry.

## 8. Blinding and the Study 1 pre-registration

The Study 1 plan says no outcome pull before the `prereg-v1.0` tag. The panel is an outcome
pull. To keep both:

* `blind = true` (the default) means no command prints status tallies, and the committed
  manifest holds no outcome-adjacent counts. The data accumulate unseen.
* `banpanel summary --unblind` and reading `derived/` are the unblinding acts. Do them only
  after the relevant plan is tagged. Study B needs its own short pre-registration (estimands,
  models, the cadence rule) before anyone looks.

## 9. Threats and limits

a. **Closure hides flags** (§2, §4). Mitigated by cadence. The remainder is bounded by
   sensitivity analysis on `closed_prev_status = 'open'`.
b. **Detection regime changes** (Kaladin or Irwin updates, moderation backlogs) shift the
   hazard in calendar time and are confounded with account age within a single cohort.
   Staggered cohorts let us separate the two.
c. **Engine and boost marks are pooled** in `tosViolation`.
d. **Mark reversals.** Appeals clear flags. We record clear-then-reflag sequences, and the
   primary event is the first seen flag.
e. **Missed pulls** only widen intervals, because the analysis uses actual pull timestamps.
f. **Exposure to detection** is play. The per-pull game counts and `seenAt` let us model the
   hazard per game played, as well as per day.
g. **Unverified live:** omission of unknown ids, the response to `profile=false`, and the
   exact live rate limits. The README's smoke test checks the first two in one request.
