# Why prevention is worth measuring

> **Stage: none.** Background and motivation, not a pipeline step.

*Motivation section for the README and write-ups. Figures are published numbers, each linked.
Tags: **[V]** read from the primary source (here or in `docs/landscape.md`); **[S]** read from a
search excerpt or press coverage because the primary page blocks automated fetches, so check it
before quoting it in print.*

**Notation** (used in "How Study 1 plugs in" and after)

| Symbol | Meaning |
|---|---|
| $\mathrm{RR}$ | Study 1's risk ratio: risk of being *caught* cheating with a rough start against without one |
| $p$ | Share of new accounts that get a rough start (the exposed share). Not the flag base rate $p$ of the analysis plan |
| $\mathrm{PAF}$ | Population attributable fraction: the share of new-account cheating that removing the rough start would prevent, $p(\mathrm{RR}-1)/[1+p(\mathrm{RR}-1)]$ |
| $r$ | Detection ratio from the analysis plan (§0, §10): how much more likely a rough-start cheater is to be caught |

## The pitch

Online chess spends heavily, every month, on catching cheaters, and almost nothing is known about
stopping them before they start. Chess.com closes about **100,000 accounts a month** for fair-play
violations, and **nearly 40% of those accounts are at most two weeks old** [V]. Lichess handled
**174,689 cheating reports in 2024** with more than 100 mostly volunteer moderators, on a total
budget of about **€577k** [S]. Detection is a running cost: the same work repeats for every new
wave of accounts. A design change to how new players start, such as their starting rating or who
they are paired with first, is paid for once. If a new player's first games shape whether they
later cheat, then the design of those games is a prevention lever, and this project measures how
large it is.

**Headline, in sourced numbers only.** At Chess.com's closure volume (about 1.2 million a year),
every **1% cut** in the number of accounts that turn to cheating means about **12,000 fewer
cheating accounts a year**. At the **median of 52 games in an account's last month** before closure
[V], that is up to about **600,000 fewer games a year in which an honest player faces a cheater**,
plus about 1,800 fewer cases for a human reviewer (15% of closures are not autobanned [V]). At
Lichess's volume (about 72,000 engine flags in 2023 [V]), 1% is about 720 flagged accounts a year.
These are order-of-magnitude scalings, not forecasts: they assume most of those opponents were
honest, and throwaway accounts that cheat from their first game are unlikely to respond to any
change in how new players start.

## The numbers behind it

| Quantity | Figure | Source |
|---|---|---|
| Accounts closed for fair play, Chess.com | ~100,000 a month, 0.3% of monthly active users; 85% autobanned; ~40% at most 2 weeks old; median 52 games in the past month | [Chess.com Fair Play, Jul 2025](https://www.chess.com/blog/FairPlay/breaking-down-100-000-closures-a-month) [V] |
| Chess.com fair-play team | More than 30 staff, including 10 titled players | [chess.com/fair-play](https://www.chess.com/fair-play) [S] |
| Chess.com policy under consideration | Pools in which new accounts play other new accounts first | same Jul 2025 post [V] |
| Lichess engine flags | >61,000 (2022), 72,000 (2023) | [2022](https://lichess.org/blog/Y7C2yxAAAFBcUm6w/lichess-end-of-year-update-2022), [2023](https://lichess.org/@/Lichess/blog/lichess-year-in-review-2023/ZZQVPhAA) [V] |
| Lichess moderation, 2024 | 791,722 reports (174,689 for cheating, 164,521 for sandbagging or boosting); 130,950 accounts closed by moderators; over 100 moderators, mostly volunteers | [Lichess: a review of 2024](https://lichess.org/@/Lichess/blog/lichess-a-review-of-2024/hYZssXbK) [S] |
| Lichess total spending, 2024 | €576,900, up almost 40% on 2022, partly from paid moderation | same post [S] |
| Size of the cheat market (games in general) | $5.1bn to $13.8bn a year, median $8.5bn (cheat subscriptions plus account trading, boosting and spoofers). Modelled by Intorqa and published by Activision, both interested parties | [Call of Duty blog, Sep 2026](https://www.callofduty.com/blog/2026/09/ricochet-taking-on-the-cheating-ecosystem) [S] |
| What players say they do about cheating | 77% would be likely to stop playing a multiplayer game if others could cheat; 48% would buy less in-game content. YouGov for Irdeto, 2018, n = 5,911 gamers. Stated intent, from an anti-cheat vendor | [Irdeto 2018 report](https://irdeto.com/hubfs/resources/reports/global-gaming-report-2018.pdf) [S] |
| Bad experiences early on drive new players away | New *League of Legends* players who meet toxic players are less likely to keep playing; experienced players are not affected (toxicity, not cheating) | Shores et al., CSCW 2014, ["The identification of deviance and its impact on retention in a multiplayer game"](https://www.researchgate.net/publication/262332197_The_identification_of_deviance_and_its_impact_on_retention_in_a_multiplayer_game) [S] |
| Matchmaking design moves behaviour on Lichess | Engagement-aware matchmaking raises engagement by 4% to 6% (5.4M Lichess matches) | Lei, Chen, Elmachtoub et al., *Management Science*, [press release](https://www.informs.org/News-Room/INFORMS-Releases/News-Releases/Smarter-Matchmaking-Not-Just-Equal-Skill-Could-Keep-Millions-More-Gamers-Playing-Study-Finds) [S] |
| Being a victim spreads cheating | In PUBG, players who both see and are killed by a cheater are more likely to start cheating | [Kim & Tsvetkova 2022](https://doi.org/10.1017/nws.2021.19) [V] |

## What the literature does not give us

- **No dollar value for a victim's lost game.** The only figures on players quitting over
  cheating are stated intentions from a vendor survey. No study we found measures real churn
  after losing to a cheater. That is follow-up Study A in `docs/landscape.md`, and it would supply
  the missing number from Lichess's own data.
- **No published cost of detection per case** for any chess platform. Lichess's moderators are
  mostly volunteers, so its budget understates the labour.
- **No study of prevention through design for cheating**, in chess or elsewhere, that we found.
  The closest evidence is that matchmaking design measurably changes engagement (Lei et al.) and
  that early bad experiences drive new players out (Shores et al.).

## How Study 1 plugs in

Study 1 estimates how much a rough start raises the risk of being *caught* cheating (risk ratio
$\mathrm{RR}$). If a share $p$ of new accounts get the rough start, a design that removed it would
prevent about $\mathrm{PAF} = p(\mathrm{RR}-1)/[1+p(\mathrm{RR}-1)]$ of new-account cheating, the
population attributable fraction. For example, $p = 0.3$ and $\mathrm{RR} = 1.2$ give about 6%,
which at Chess.com's volume is roughly 40,000 to 70,000 fewer cheating accounts a year (the lower
figure leaves out the ~40% of closures that are at most two weeks old, as likely throwaways).
Two caveats travel with that number. Study 1 measures *detected* cheating, so if rough-start
players are easier to catch, $\mathrm{RR}$ overstates the true effect (analysis plan §10). And it
assumes that adversity from bad luck in pairing works like adversity from a badly set starting
rating (analysis plan §1).

## What it would mean for Lichess

`R/prevention_calculator.R` turns Study 1's estimate into Lichess-specific numbers per year:
flags avoided, games in which an honest player faces a cheater, moderator hours, and players
kept. Run `Rscript R/prevention_calculator.R` to print the tables below. Every input is listed in
`lichess_inputs()` with its source, or marked as an assumption; the main ones are 72,000 engine
flags a year (2023), about 2.4 cheating reports per flag, 30% of flagged accounts reachable by a
change to the new-player start (not throwaways that cheat from game one), 50 games against honest
opponents per cheater before the flag, and 5 moderator minutes per report valued at €20 an hour.

**Usable now: per 10% relative reduction** in cheating among reachable accounts, Lichess would see
about

| Flags avoided | Games vs a cheater avoided | Reports avoided | Moderator hours | Moderator time, € | Players kept |
|---|---|---|---|---|---|
| 2,200 | 108,000 | 5,200 | 440 | 8,700 | ~200 |

The euro figure is small on purpose: Lichess's moderators are mostly volunteers and its whole
budget was about €577k in 2024, so a 10% cut is worth about 1.5% of that budget in moderator time.
The honest pitch to Lichess is in **games and volunteer hours, not euros**: about 100,000 fewer
ruined games a year, for a one-off change to the sign-up flow. At Chess.com's closure volume, about
17 times Lichess's, the same 10% would be worth correspondingly more.

**How sensitive that line is.** One input at a time, over the ranges in `sensitivity_table()`:
the reachable share (10% to 60%) moves games avoided from 36,000 to 216,000; games per cheater (20
to 100) moves it from 43,000 to 216,000; counting undetected cheaters too (sensitivity 0.5)
doubles it. Moderator time runs from €3,500 to €26,000 depending on minutes per report (2 to 15).
Players kept runs from 0 to about 1,100, because nobody has measured how many players quit after
losing to a cheater.

**Once Study 1 reports.** Plug in its risk ratio and interval. `policy_reduction()` converts it to
a relative reduction using the share of new accounts with a rough start and the share of that
adversity a self-selected start would remove (follow-up Study E simulates the second). For
example, a risk ratio of 1.20 (95% CI 1.05 to 1.38), 30% of new accounts exposed, and a policy that
removes half the excess adversity give a 2.8% reduction (0.7% to 5.1%): about 600 flags and 31,000
games against cheaters a year (8,000 to 55,000). If rough-start players are 10% easier to catch
($r = 1.1$), the estimate halves and the lower end reaches zero.

**What this assumes, plainly.** The calculation treats Study 1's estimate as causal and assumes it
transfers to the policy: adversity from a badly set starting rating works like adversity from bad
luck in pairing (analysis plan §1). It is an order-of-magnitude illustration, not a forecast.
