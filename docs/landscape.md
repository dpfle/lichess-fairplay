# Research landscape: fair play on Lichess

> **Stage: none.** Background reading, not a pipeline step.

*Compiled 2026-11-24 from web sources read that day. Every claim links a source. Items marked
**[unverified]** were not confirmed from a primary source and should not be relied on until they are.
Exact API fields and dump formats are covered by the separate data-verification work and are
only summarised here.*

**Bottom line.** Detection research on chess is mature, but research on *why* people cheat online
is thin. Platforms publish volumes but no causal analyses. No field study we found links a player's
competitive experience, let alone the design of the rating system, to later cheating. The closest
evidence is a lab experiment in which losers increase cheating in the next round
([Necker & Paetzel 2022](https://www.ifo.de/DocDL/cesifo1_wp9744.pdf)) and a PUBG study of cheating
spreading through victimisation ([Kim & Tsvetkova 2022](https://doi.org/10.1017/nws.2021.19)).
Study 1 fills a real gap. Two of the follow-up studies below (prospective ban-timing panel,
victims of cheaters) are cheap and have cleaner identification than Study 1 itself.

---

## Contents

- [1. How Lichess detects cheating](#1-how-lichess-detects-cheating)
- [2. Literature](#2-literature)
  - [2.1 Detection statistics](#21-detection-statistics)
  - [2.2 Prevalence](#22-prevalence)
  - [2.3 Why people cheat: competition, winning and losing](#23-why-people-cheat-competition-winning-and-losing)
  - [2.4 Rating-system design](#24-rating-system-design)
  - [2.5 Methods for detection bias and outcome misclassification](#25-methods-for-detection-bias-and-outcome-misclassification)
- [3. What makes Study 1 novel](#3-what-makes-study-1-novel)
- [4. Further studies, ranked](#4-further-studies-ranked)
  - [A. Victims of cheaters: does losing to a cheater make you quit, or cheat? (rank 1)](#a-victims-of-cheaters-does-losing-to-a-cheater-make-you-quit-or-cheat-rank-1)
  - [B. Time to detection: a prospective interval-censored ban panel (rank 2)](#b-time-to-detection-a-prospective-interval-censored-ban-panel-rank-2)
  - [C. How many cheaters go uncaught? PU estimation of detection sensitivity (rank 3)](#c-how-many-cheaters-go-uncaught-pu-estimation-of-detection-sensitivity-rank-3)
  - [D. Round numbers as goals: do players cheat to cross rating milestones? (rank 4)](#d-round-numbers-as-goals-do-players-cheat-to-cross-rating-milestones-rank-4)
  - [E. Counterfactual rating policy: what would a Chess.com-style start change? (rank 5)](#e-counterfactual-rating-policy-what-would-a-chesscom-style-start-change-rank-5)
- [5. Open items to verify](#5-open-items-to-verify)

## 1. How Lichess detects cheating

| Component | What is public | Source |
|---|---|---|
| **Irwin** | Neural network (TensorFlow) that "learns cheating patterns, marks cheaters, and assists moderators". Works by "analysing the available PVs of a game", so it needs engine analysis of the suspect's games. Successor to the deprecated "cheatnet". AGPL-3.0. | [clarkerubber/irwin](https://github.com/clarkerubber/irwin) |
| **Kaladin** | CNN (Keras/TensorFlow) that automates detection "using insights data", meaning the per-player aggregates shown at `lichess.org/insights/<user>`. Lichess says it "considers different information than Irwin does … and crucially doesn't need to do an engine analysis". Built mainly by volunteer moderators. Git history was removed at open-sourcing, and no features or performance figures are published. | [lichess-org/kaladin](https://github.com/lichess-org/kaladin); [Lichess blog, Aug 2022 (year inferred)](https://lichess.org/blog/YulPhhAAACAAvm1f/lichess-half-year-update-new-feature-sneak-preview) |
| **Human review** | "Games which appear suspicious are sent to further review by human moderators, except for very obvious cases which Irwin or Kaladin can handle themselves (although appeals are always reviewed by humans)." | same blog |
| **Reports** | Users report from the profile. Lichess says "user participation is necessary" alongside automated systems, and many reports "were created automatically by Lichess itself". | [Year in review 2023](https://lichess.org/@/Lichess/blog/lichess-year-in-review-2023/ZZQVPhAA); [End of year 2022](https://lichess.org/blog/Y7C2yxAAAFBcUm6w/lichess-end-of-year-update-2022) |
| **Sanctions** | Engine assistance leads to a public profile flag ("This player uses chess computer assistance"). Other sanctions are a ToS mark for sandbagging or boosting, playban, chatban, rankban, and forced closure. A moderator-adjacent blog says ToS marks are not issued for multi-accounting, and that only "the most trivial" cases are auto-banned. | [FAQ thread qa/258](https://lichess.org/qa/258/all-about-cheating-questions-and-answers); [Cedur216 blog (not staff-authorised)](https://lichess.org/@/Cedur216/blog/cheating-how-lichess-works-and-what-users-should-think-about-it/D3KJ43n2) |
| **Rating refunds** | "One minute after a player is marked, their 40 latest rated games in the last 5 days are taken." Only opponents who lost and were not provisional are refunded, capped at 150 points. | [Lichess FAQ](https://lichess.org/faq) |
| **Volumes** | 2022: >61,000 accounts flagged for engine assistance, 91,000 cheating reports. 2023: 72,000 flagged, 93,000 cheating reports, 20,000 flagged for sandbagging or boosting. No prevalence rate, and no breakdown by rating, time control or account age. | 2022 and 2023 posts above |
| **Closed accounts** | Asked how to tell whether a closed account was a cheater, the answer is "You cannot." | [qa/258](https://lichess.org/qa/258/all-about-cheating-questions-and-answers) |

**What this means for our designs**

- *Kaladin works on player-level aggregates.* That supports the brief's worry about exposure-dependent
  detection: the inputs describe the player's own history, so a sharp change within a player is
  plausibly what it picks up. The feature list is not public, so this stays a hypothesis
  **[unverified]**.
- *Detection has two stages, a trigger (report or automated) and a review.* Reports come from
  opponents, so detection probability rises with how many opponents a player has and how much they
  care. Crushing wins after a rough start may attract more reports. That is a second route, besides
  Kaladin, by which detection could depend on the exposure.
- *No ban date.* The refund rule gives a possible handle: an opponent's rating history jumps when a
  cheater is marked. That is hard to exploit at scale. A forward-looking panel (Study B below) is
  simpler.
- *Pool for marked players.* Forum posts claim marked accounts are paired in a separate pool
  ([thread](https://lichess.org/forum/general-chess-discussion/is-there-a-pool-for-cheaters)), but
  no verified staff post confirms it **[unverified]**. If true, a marked account's later games in the
  dumps are mostly against other marked accounts. That would let us bound the mark date from the
  dumps alone.

## 2. Literature

### 2.1 Detection statistics

- **Regan's Intrinsic Performance Ratings.** Move-choice model built on engine values, with skill
  parameters *s* (sensitivity) and *c* (consistency), later *ev*. Outputs an intrinsic rating, plus
  z-tests on T1-match, EV-match and ASD (scaled average centipawn loss). FIDE's screening uses a
  0-100 "Raw Outlier Index" (65 amber, 75 red).
  [Regan & Haworth, AAAI 2011](https://ojs.aaai.org/index.php/AAAI/article/view/7951);
  [Regan, Northwestern talk, May 2024](https://cse.buffalo.edu/~regan/Talks/NorthwesternMay2024np.pdf);
  [St. Louis talk, Oct 2024](https://cse.buffalo.edu/~regan/Talks/StLouisCCOct2024.pdf).
  The talks state *prior* rates of cheating: "1-in-5,000 to 1-in-10,000 for in-person chess" and
  "1-in-50 (greater for kids) to 1-in-200 for online chess". These are Regan's priors, not estimates
  reported with a method.
- **Limits of engine matching.** [Barnes & Hernandez-Castro, *Computers & Security* 2015](https://dblp.org/rec/journals/compsec/BarnesH15),
  "On the limits of engine analysis for cheating detection in chess". They argue that top-move
  matching gives false positives for strong humans.
- **ML classifiers.** Mostly weak or unvalidated. A CEUR 2024 paper reports 98% accuracy with no
  description of how cheater labels were obtained ([Iavich & Kevanishvili](https://ceur-ws.org/Vol-3885/paper13.pdf)).
  [Omori & Tadepalli 2024](https://arxiv.org/abs/2409.11506) estimate rating from moves and clocks
  on 1.2M Lichess games (MAE 182). They note that a CNN cheat classifier did "marginally better
  than random guessing", and that Kaladin-type tools "can only do as well as the people who labeled
  the data". That is the PU-label problem in Section 2.5.
- **Human-move models.** Maia ([McIlroy-Young et al., KDD 2020](https://arxiv.org/abs/2006.01855))
  predicts human moves by rating band. It supplies a "humanness" baseline that does not come from
  Lichess's detector, which makes it useful for a detection-independent cheating proxy.
- **Smart cheating.** [Keren 2026 (arXiv)](https://arxiv.org/abs/2601.05386) shows in engine
  self-play that 1-4 well-chosen engine moves per game raise expected score from 0.51 to
  0.67-0.91. Rare, targeted cheating is both very effective and hard to detect, so the undetected
  pool is probably systematically different. This supports the scope caveat in the brief.
- **Humans as detectors.** Smerdon's experiments: about 69% accusation accuracy in a live
  round-robin, and about 54% for over 4,000 people judging games. Players who blundered more
  accused more ([Chess.com news, Nov 2024](https://www.chess.com/news/view/smerdon-research-catching-chess-cheaters)).
  Report-triggered detection therefore depends on the *reporter's* experience, so losing opponents
  report more. No peer-reviewed paper was found **[unverified]**.

### 2.2 Prevalence

- **Chess.com Titled Tuesday.** Estimated cheating rate from "surplus overperformances" is "almost
  always below 2%, but generally greater than zero". Closures over the same year were 1.1% of
  participants ([Fair Play report, Jul 2024](https://www.chess.com/blog/FairPlay/chess-com-fair-play-report-estimating-cheating-rates-in-titled-tuesday)).
  The method (excess upsets against a model) is a template we can reuse on Lichess.
- **Chess.com overall.** About 100,000 closures a month, 0.3% of monthly active users. "Nearly 40% of
  accounts that are closed are no more than two weeks old." 85% are closed by autoban. Median of 52
  games in the past month before closure. Chess.com is considering **pools in which new accounts play
  other new accounts first** ([Fair Play blog, Jul 2025](https://www.chess.com/blog/FairPlay/breaking-down-100-000-closures-a-month)).
  This is directly relevant to Study 1: new accounts dominate closures, and the platform is
  considering a policy that changes new players' early opposition.
- **Lichess.** Only volumes (Section 1). An anecdotal count by one user found "about 1 in 43 games"
  against later-suspended opponents, with rapid about twice blitz
  ([blog](https://lichess.org/@/TeoKajLibroj/blog/how-many-cheaters-do-you-meet-in-a-year-on-lichess/qwoxcHMY)).
  This is a sample of one player.

### 2.3 Why people cheat: competition, winning and losing

| Study | Design | Finding |
|---|---|---|
| [Schurr & Ritov, *PNAS* 2016](https://doi.org/10.1073/pnas.1515102113) | Lab, 5 studies, n≈40-50 analysed each | *Winners* cheat more afterwards (entitlement). |
| [Colman et al., *R. Soc. Open Sci.* 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC9346351/) | Pre-registered replication, n=259 and 275 | **Failed to replicate**; no winner/loser difference. |
| [Necker & Paetzel, CESifo WP 9744, 2022](https://www.ifo.de/DocDL/cesifo1_wp9744.pdf) | Lab, repeated real-effort contest, n=379 | **Round-1 losers raise cheating in round 2** (+1.4 to +1.9 matrices over-reported, p<0.001). Winners slightly reduce it. This is the closest causal analogue to the Study 1 hypothesis. |
| [Molnar & Paolacci, *Sci. Rep.* 2024](https://doi.org/10.1038/s41598-024-83621-y) | Pre-registered online, n=765 | Competition raises the *intensity* of dishonesty (d≈0.2), not its prevalence. |
| [Dato, Feess & Nieken, *EER* 2024](https://publikationen.bibliothek.kit.edu/1000174324/154743196) | Online die-roll, n=803 | A "desire to win" raises lying within a contest. |
| [Kim & Tsvetkova, *Network Science* 2022](https://doi.org/10.1017/nws.2021.19) | PUBG logs, ~2M players, 6,161 bans, permutation nulls | Cheating spreads only when a player **both observes and is killed by** a cheater, especially after repeated exposure. Weak effect. |
| [Blackburn et al., WWW 2012](https://people.ece.ubc.ca/matei/papers/www2012.pdf) | Steam, 12.5M accounts, VAC bans | Strong cheater homophily. A player's number of cheater friends predicts later becoming a cheater. Correlational only. |

Field evidence on losing and *quitting* bears on Study 1's selection problem:
[Avoyan et al. 2020](https://www.ifo.de/DocDL/cesifo1_wp8603.pdf) (Chess.com blitz: about 60% of
players are "loss-stoppers"); [Kang et al., *Heliyon* 2024](https://doaj.org/article/2c3b45519be74b72972980c47ee096d9)
(stronger opponents raise churn); [Lei, Chen, Elmachtoub et al., *Management Science*](https://doi.org/10.1287/mnsc.2023.02957)
(5.4M **Lichess** matches; engagement-aware matchmaking adds 4-6% engagement; read via
[press release](https://www.informs.org/News-Room/INFORMS-Releases/News-Releases/Smarter-Matchmaking-Not-Just-Equal-Skill-Could-Keep-Millions-More-Gamers-Playing-Study-Finds)
only); [Gee et al. 2025](https://arxiv.org/abs/2503.21713) (Lichess, hierarchical Bayes: no
consistent within-session winner/loser effect on the next result).

### 2.4 Rating-system design

- **Glicko-2.** [Glickman's specification](https://www.glicko.net/glicko/glicko2.html) starts new
  players at 1500 with RD 350. Lichess says "your rating starts at 1500 ± 1000" and calls a rating
  provisional ("?") when "the Glicko-2 deviation is greater than 110"
  ([FAQ](https://lichess.org/faq)). It also adjusts for colour
  ([rating systems page](https://lichess.org/page/rating-systems)). The "± 1000" suggests an
  initial RD of about 500, not 350 **[unverified; check the `lila`/`scalachess` source]**. A community
  analysis argues Lichess's implementation departs from textbook Glicko-2: no rating period, and a
  non-standard volatility ([Toadofsky blog](https://lichess.org/@/Toadofsky/blog/lichess-ratings-are-not-glicko-2/x1bpwn38),
  not official).
- **Chess.com.** At sign-up the user picks "New to chess - 400, Beginner - 800, Intermediate - 1200,
  Advanced - 1600" ([Help Center, Mar 2025](https://support.chess.com/en/articles/8584217-how-do-i-create-an-account)).
  Forum posts from 2019 recall different mappings (e.g. advanced = 1800), so the policy has
  probably changed over time. No change dates were found **[unverified]**.
- **Lichess community discussion.** Users have requested self-selected or placement starts. No staff
  decision was found ([thread](https://lichess.org/forum/lichess-feedback/initial-ratings-for-novices-discussion-towards-feature-request)).
- **No study found** that evaluates the effect of the starting rating on new-player outcomes
  (retention, results or conduct) on any platform.

### 2.5 Methods for detection bias and outcome misclassification

- **Misclassified binary outcomes.** [Neuhaus, *Biometrika* 1999](https://scilit.com/publications/74b240929247090f666ffe64ce7c2943)
  (bias and efficiency loss in binary regression); [Hausman, Abrevaya & Scott-Morton,
  *J. Econometrics* 1998](https://ideas.repec.org/a/eee/econom/v87y1998i2p239-269.html)
  (misclassified dependent variable; identification without validation data).
  Under non-differential, one-sided misclassification (no false positives, sensitivity *Se*), the
  observed probability is P(ban | x) = *Se* · P(cheat | x). The odds ratio is attenuated, but the
  *risk ratio* is unbiased. If *Se* differs by exposure by a ratio *r*, the observed risk ratio is
  RR_true × *r*. This gives the brief's tipping point in closed form: the effect disappears when
  *r* = RR_obs. Reporting RR alongside OR makes the bias analysis transparent.
- **Quantitative bias analysis.** [Lash, Fox & MacLehose, *Applying QBA to Epidemiologic Data*,
  2nd ed. 2021](https://doi.org/10.1007/978-3-030-82673-4) (probabilistic bias analysis);
  [VanderWeele & Ding 2017 (E-value)](https://pmc.ncbi.nlm.nih.gov/articles/PMC6066405/);
  [VanderWeele & Li, *AJE* 2019, differential measurement error](https://arxiv.org/abs/1811.00638),
  which extends the E-value logic to differential outcome misclassification and fits the *r*
  analysis directly.
- **Selection on N games.** [Smith & VanderWeele, *Epidemiology* 2019, "Bounding bias due to
  selection"](https://pmc.ncbi.nlm.nih.gov/articles/PMC6553568/). Gives bounds on the bias from
  conditioning on a post-exposure variable.
- **Positive-unlabeled (PU) learning.** Banned accounts are labelled positives, and everyone else is
  "unlabelled", not negative. [Elkan & Noto, KDD 2008](https://members.cbio.mines-paristech.fr/~jvert/svn/bibli/local/Elkan2008Learning.pdf)
  shows that under "selected completely at random" labelling, P(label | x) = *c* · P(positive | x),
  which is the same structure as above. [Bekker & Davis, *Mach. Learn.* 2020 survey](https://doi.org/10.1007/s10994-020-05877-5)
  covers the case where labelling depends on features (SAR). That case corresponds to
  exposure-dependent detection. PU methods give a second, ML-flavoured route to estimating *Se* by
  stratum (Study C).

## 3. What makes Study 1 novel

1. **Field evidence on a motive, not a detector.** Almost all chess-cheating research is about
   detection. Behavioural evidence on why people cheat is from lab experiments with small samples
   and conflicting results (Schurr & Ritov vs. Colman et al. vs. Necker & Paetzel). Study 1 would
   be, to our knowledge, the first large-sample field test of whether competitive adversity raises
   later cheating.
2. **Platform design as the exposure.** The exposure is produced by a specific design choice (a
   fixed 1500 start with high RD), and a peer platform makes a different choice (self-selected
   400-1600). No study we found evaluates starting-rating policy on any outcome. Chess.com's own
   data (about 40% of closures within two weeks of account creation, and the proposed new-account
   pools) make the question policy-relevant now.
3. **Detection bias treated as the main threat.** Platform reports and ML papers treat bans as
   ground truth. Treating ban status as a misclassified, possibly exposure-dependent outcome, with a
   closed-form tipping point in *r* and a detection-independent engine proxy, is unusual in this
   area and is the methodological contribution.
4. **A natural experiment in pairing.** Opponent strength in the first games depends on who is in the
   pool at that moment. If that is as good as random given time of day and day of week, it is an
   identification strategy we have not seen used in chess research.

**Prior work to cite as the closest neighbours:** Necker & Paetzel (lab analogue), Kim & Tsvetkova
(field contagion via victimisation), the Chess.com Fair Play reports (prevalence and new-account
share), and Lei et al. (matchmaking effects on Lichess engagement).

**Risks the literature flags:** (i) many new-account bans are throwaway accounts that cheat from
game 1 (Chess.com's 40% figure), so the reverse-causation exclusion in the brief matters a lot;
(ii) report-triggered detection depends on opponents' experience (Smerdon), which is a second
route to exposure-dependent detection besides Kaladin; (iii) well-chosen sparse cheating is very
effective and hard to detect (Keren), so the result generalises only to detectable cheaters.

## 4. Further studies, ranked

Ranking weighs clean identification first, then portfolio value, then cost. Cost assumes headers
only unless stated, with full-scale runs done locally.

### A. Victims of cheaters: does losing to a cheater make you quit, or cheat? (rank 1)

- **Question.** Does losing to an opponent who is later flagged change the honest player's churn,
  activity and later flag probability?
- **Data.** Dump headers for a cohort of players. API status for all their opponents (one batched
  lookup per opponent).
- **Design.** Within-player event study. Compare games lost to a later-flagged opponent with games
  lost to an unflagged opponent of similar rating who also overperformed. Outcomes: games in the next
  7 or 30 days, return within 24 hours, own later flag. Who you are paired with in the seek pool is
  close to random given rating, time control and time of day. A possible extra design: refunds go only to
  *non-provisional* victims (RD ≤ 110), so whether a victim gets points back changes sharply at that
  RD threshold. That is a regression discontinuity for the effect of a refund on the victim's
  churn, if refunds can be seen in the rating-history API **[unverified]**.
- **Main threat.** A loss to a cheater is worse than an average loss (cheaters crush). Mitigate by
  conditioning on how the game went (game length, termination) and by comparing with clean
  opponents who had similar upsets. Flagging of the victim has the same detection bias as Study 1.
- **Cost.** Low to moderate (headers plus opponent lookups, which can be batched).
- **Portfolio value.** High. It quantifies the external cost of cheating to honest players, a number
  platforms care about. It extends Kim & Tsvetkova (PUBG) to chess with cleaner pairing. It shares
  most of the pipeline with Study 1.

### B. Time to detection: a prospective interval-censored ban panel (rank 2)

- **Question.** How quickly does Lichess flag cheaters, and does the detection hazard depend on
  account age, rating, time control, or early adversity?
- **Data.** Users API only. Take the newest dump's new-account cohort and poll status on a fixed
  schedule (e.g. weekly for 6-12 months), caching every response.
- **Design.** The API gives no ban date, but repeated snapshots give **interval-censored** flag
  times. Fit interval-censored survival or discrete-time hazard models (`icenReg`, `survival`).
  This also gives Study 1 a ban-timing variable, and a way to distinguish "flagged before game N"
  from "flagged after".
- **Main threat.** Account closures by the user compete with flags (a competing risk). Changes to
  Lichess's detection during the panel would confound trends.
- **Cost.** Very low compute, but it runs on calendar time, so **start it early**. It needs a cron
  job on David's machine. A weekly pull for a cohort of 50k accounts is about 170 batched POSTs
  **[rate limit to confirm]**.
- **Portfolio value.** High. It is a clean, novel dataset, and survival analysis with interval
  censoring and competing risks is a strong showcase.

### C. How many cheaters go uncaught? PU estimation of detection sensitivity (rank 3)

- **Question.** By rating band, account age and time control, what fraction of cheating-like play is
  never flagged? That fraction is an estimate of *Se*.
- **Data.** Games that already carry server `%eval` annotations in the dumps (no new engine runs),
  plus flag status. Whether `%eval` is present, and in what share of games, needs to be confirmed
  by the verification work **[unverified]**.
- **Design.** Per-account accuracy and consistency features against the rating band. A
  positive-unlabeled model with flagged accounts as labelled positives estimates the class prior,
  and hence *Se*, by stratum. Validate against the Chess.com-style excess-upset estimator
  (prevalence from overperformance against a rating model), which needs no engine data.
- **Main threat.** Flagged cheaters are the blatant ones, so labelling is not completely at random
  (SAR). Use SAR-PU methods and report how sensitive the estimate is to the assumption.
- **Cost.** Moderate (eval-annotated subset only).
- **Portfolio value.** High. It provides empirical values for the *r* and *Se* that Study 1's bias
  analysis currently has to assume, which ties the studies together.

### D. Round numbers as goals: do players cheat to cross rating milestones? (rank 4)

- **Question.** Do flagged accounts' rating paths bunch just above round numbers (1800, 2000, 2200),
  and stop improving there, more than unflagged accounts with similar trajectories?
- **Data.** Rating-history API for flagged accounts and matched controls, or rating paths rebuilt
  from dump headers.
- **Design.** Bunching estimator around round-number thresholds, following
  [Pope & Simonsohn 2011](https://doi.org/10.1177/0956797610391098). Compare the excess mass of
  peak ratings just above the threshold between flagged and unflagged accounts. Within flagged
  accounts, do games right before a milestone show more cheating-like play (using the `%eval`
  subset)?
- **Main threat.** Honest players also aim for round numbers (that is the Pope & Simonsohn result),
  so the contrast with unflagged players is what carries the result. Ratings are also refunded or
  frozen at the mark.
- **Cost.** Low.
- **Portfolio value.** Medium-high. It is a behavioural-economics result that is easy to explain, and
  bunching estimators are a good addition to a portfolio.

### E. Counterfactual rating policy: what would a Chess.com-style start change? (rank 5)

- **Question.** How much early adversity does the fixed 1500 start create compared with
  self-selected starts (400/800/1200/1600), a lower start, or new-account pools?
- **Data.** Dump headers only. Estimate each new player's settled strength, then replay their first
  K games under alternative rules.
- **Design.** Simulation from an implementation of Lichess's Glicko-2 with the source's actual
  parameters. Opponents are resampled from the pool at the same time and rating. Output: the
  distribution of Study 1's exposure under each policy. Combined with Study 1's estimate, it gives a
  predicted change in flags under each policy, with uncertainty propagated.
- **Main threat.** Pairing depends on the displayed rating, so changing the start changes who you
  meet. The simulation has to model the seek pool, not just the rating update.
- **Cost.** Low.
- **Portfolio value.** Medium-high. It turns Study 1 into a policy evaluation and needs only modest
  extra work.

**Considered and not ranked.** Stakes and tournaments (arena or Titled Arena games against casual
games): the outcome is only observed per account, so it cannot be tied to individual games.
Sandbagging or boosting detection: Lichess flags about 20k accounts a year for it, but the label is
noisier, and it is a different construct from cheating.

## 5. Open items to verify

- Lichess's initial RD (≈500?) and other Glicko parameters: read `scalachess`/`lila` source.
- Whether marked accounts are paired in a separate pool: would let us bound the flag date from dumps.
- Kaladin's input features: not in the repo README. The `insights` page shows what is available.
- Share of dump games with `%eval` and `%clk` (for Study C and the engine proxy).
- Chess.com's history of starting-rating policy (dates of changes), if a cross-platform comparison
  is ever attempted.
- Smerdon's experiments: find the paper, if one exists.
- Full author list and details of the *Management Science* Lichess matchmaking paper (read only via
  its press release).
- Users-API status fields and rate limits: covered by the data-verification thread.
