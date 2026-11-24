# Live checks of the 11 open plan decisions (outcome-free)

> **Stage: DESCRIBE.** Outcome-free live checks of the plan decisions.

Run 2026-11-24, 04:05–04:30 UTC, against small live samples. The point was to check each open decision in PR 2 (`docs/analysis_plan.md`, §14) before David answers them.

**Outcome rule.** No ban, ToS or closure status was looked up for any account in the candidate cohort months (2025-03 to 2025-05). The checks used:

- header fields from dump slices;
- `/api/games/user` for a random sample of **2025-06** starters, a month outside the cohort pool;
- `/api/users` for **2013-01** players only.

`/api/games/user` returns 404 for closed accounts, so the 2025-06 sample does reveal closure (see D2). **2025-06 should therefore not be used as a cohort month from now on.**

## Data used

| Sample | What | Size |
|---|---|---|
| S1 | First 400 MB of `lichess_db_standard_rated_2025-03.pgn.zst` (byte range 0–419,430,399 of 31.8 GB, file last-modified 2025-04-04) | 1,292,912 games, 2025-03-01 00:00–12:57 UTC (a Saturday); 210,135 rapid |
| S2 | First 150 MB of the 2025-06 dump | 485,375 games, 2025-06-01 00:00–about 05:00 UTC |
| S3 | 300 random rapid-perf starters from S2 (first-seen rapid game at Elo 1500 with \|RatingDiff\| ≥ 100), followed with `/api/games/user`: the first rated game in any perf since 2025-03-01, and then up to 60 rapid games from 2025-06-01 to 2025-08-31 | 300 accounts, 270 returned; **163 met the "new" definition** (no game in the 3-month lookback, first game rapid) |
| S4 | 297 random 2013-01 players sent to `POST /api/users` | 297 returned |

Software: Python 3.13, pandas 3.0.5, zstandard 0.25.0. The scripts are in `tools/plan_checks/`. The S3 numbers rest on n = 163, and about 64 of those reach K = 10, so read them as ballpark figures with wide intervals.

## Decision by decision

| # | Decision | Verdict | Evidence |
|---|---|---|---|
| 1 | Primary exposure = points dropped | **Keep** | At K = 10, corr(A, actual − expected) = 0.92, so the two measures mostly agree. The floor problem is real but modest: accounts scoring ≤ 0.2 sit at the 90th percentile of A on average and at the 85th on A^(a), and one of them falls at the median on A^(a). SD of A at K = 10 is 2.14. Given settled rating at game 20, it is 1.38, against the 1.5 the power table assumes, so the minimum detectable ORs in §8.5 are about 8% optimistic on the log scale. |
| 2 | Flagged vs clean among open accounts; closed accounts as a bound | **Keep, tweak the bounds** | Fact A12 is confirmed live (S4). All 35 closed accounts returned exactly `{id, username, disabled}`, and none carried a `tosViolation` key. Among open accounts the key is present only when true (3 of 262). Of the 300 non-cohort 2025-06 starters, **10% (30) are now unavailable**. With a flag base rate around 1–3%, R6's "all closed = flagged" against "all closed = clean" bounds will be far too wide to be informative. Suggest keeping them, but adding a tipping-point analysis as the main closure sensitivity: the flag rate among closed accounts is c × the open rate, with c ∈ {0.5, 1, 2, 5}, and its slope in A is varied. The §11 proxy can then calibrate c. |
| 3 | K = 10, N = 20, with grid | **Keep** | The provisional flag (API `provisional`, RD ≥ 110) is set for 100% of accounts at game 10, 49% at game 12, 20% at game 15 and 8% at game 20. Median \|RatingDiff\| is 236 at game 1, 103 at game 3, 37 at game 10 and 18 at game 20. So K = 10 is exactly the provisional window, and the rating is largely settled by game 20. Survival among new rapid-first accounts within 3 months: 39% reach 10 games, 29% reach 20, 23% reach 30 and 17% reach 50. Of those that reach 10, about 75% go on to 20. N = 50 keeps only about 60% of the N = 20 sample, so state that in R2. |
| 4 | 2025-03, 3-month lookback, pool to 2025-05 if n < 30k | **Tweak: pre-commit to pooling 2025-03 to 2025-05** | S1 gives 12.0 rapid-perf starters per 1,000 rapid games, which scales to about **145k–190k starters in 2025-03** (scaled per hour vs per game). From S3, 60% are new and rapid-first (29% had a game in another perf in the lookback, 11% started in another perf), and 29% of those reach N = 20. Estimated eligible n for one month is about **26k–34k**, right at the 30k trigger. A count rule that lands on the boundary gains nothing, so fix the cohort as all three months from the start. That gives about 80–100k accounts, with cohort month as a covariate. All three months fall after the 2025-01-22 pairing change. The dump months David needs are 2024-12 to 2025-07 (8 months, about 250 GB compressed), one pass each. |
| 5 | Count tournament games, with tournament share as a covariate | **Keep, split it** | Arena and swiss games make up 10.9% of the first 10 games (arena 5.8%, swiss 4.4%). 14% of accounts have at least one, and 4.7% play only tournament games. In S1 (Saturday morning UTC), 12% of first games are swiss and 4% arena. Swiss is a different mechanism (pairing by score, many club or school events), so use **two covariates, arena share and swiss share**. See also the `source` finding below. |
| 6 | Exclude engine-like early starts in the primary analysis | **Tweak the rating rule** | At K = 10, score ≥ 0.9 flags 1.6% of accounts, and rating after game K ≥ 1900 flags **9.4%**. The 90th percentile of the rating after game 10 is 1882, the 95th is 1990 and the 99th is 2049. So the 1900 rule mainly removes the strongest genuine new players and cuts off the top of S, rather than screening engine users. The stricter 0.8/1800 sensitivity rule removes 19%. Suggest a primary rule of **score ≥ 0.9 OR rating after K ≥ 2100** (about 2–3% in total), with 1900 and 0.8/1800 as R3 sensitivities. |
| 7 | α = one-sided 0.025 | **Keep** | No data bears on this. |
| 8 | Ply count for the sandbagging screen | **Keep, with one tweak** | A ply count costs almost nothing: the plain-Python streaming parser with ply counting ran at about 10.5k games/s, so a month takes about 2.5–3 h on one core. In S3 at K = 10, 3.1% of accounts have ≥ 3 losses within 10 plies (by resignation, abandonment or flag), and 14% have ≥ 1. Tweak: count only **rating-updating** losses (RatingDiff < 0). In S1, 7% of first-seen-at-1500 games have no RatingDiff (42% of those have < 2 plies; terminations are Time forfeit 48%, Abandoned 33%, Normal 19%). Those games move no rating and are not sandbagging. |
| 9 | Engine substudy: about 300 accounts, depth 18, MultiPV 3 | **Keep** | Mean game length is 58.7 plies, which leaves about 24.5 analysed plies per side after skipping 10 (the plan assumed 30). That is about 290k positions rather than 360k. The benchmark still comes first. |
| 10 | Second outcome pull at T + 3 months | **Keep, or let the panel replace it** | No data bears on this. If the PR 5 panel tracker is polling the cohort by T, its wave at T + 3 months *is* R8. Say so in the plan, so that there is only one definition. |
| 11 | "Rules infraction" descriptive only | **Keep** | Not tabulated. The S1 extractor collapses Termination to Normal, Time forfeit, Abandoned or "other". |

## Three findings that change the plan text

1. **The first rating-updating game, not the first game.** In S1, 7% of players first seen at 1500 have *no* RatingDiff in that game. In 62% of the cases where we see a second game, that second game is still at 1500 with \|diff\| ≥ 100. Step 3 as written ("\|RatingDiff\| ≥ 100 in game 1") would drop these genuine new accounts, and it would drop them non-randomly (their first game was abandoned or timed out). Suggest: index games 1..K over **rated rapid games with a RatingDiff present**, and apply the 1500 and \|diff\| ≥ 100 check to the first such game.
2. **The API `source` field separates pool from seek.** `/api/games/export/_ids` (POST, up to 300 ids) returns `source` ∈ {pool, lobby, friend, arena, swiss, …} together with `provisional`. Among first-10 games: pool 79%, lobby (custom seek) 8%, arena 6%, swiss 4%, friend 3%. This partly resolves §7 threat (iii) ("pool and seek can't be told apart in PGN"): restrict Z and Z^(1) to `source = pool`, and use the non-pool share as a covariate. Tested on 7 games from closed and open 2013 accounts and 6 games from 2025-06 (including 3 from now-unavailable accounts). All games came back, with the same fields and no closure or mark signal; the user object carries only `id`, `name` and an optional `flair`. Cost: 10 games for each of about 90k accounts is about 900k games, which is roughly 3,000 requests. That is overnight on David's machine. Fetching only game 1 (about 90k games) would take about an hour.
3. **Never call `/api/games/user` on cohort accounts.** It returns 404 for closed accounts, so it reveals the outcome. Pipeline rule: cohort-side data comes from dumps plus `/api/games/export/_ids` only.

## Smaller confirmations

- `/api/users` is case-insensitive and collapses duplicates. The 300 ids sent included 3 case variants of names already in the list, and 297 came back. This partly settles PV 4; whether a name can be reused after closure is still untested.
- First-game opponent offset in S1 (non-tournament): mean −48, median −32, SD 147. That matches the virtual 1450 first-game pairing (−50). With all first games included, the left tail is long (5th percentile −496), driven by swiss round 1. No −100 "untrusted" component is visible at this n (about 2,100 first games). The mixture check in §7 needs the full cohort.
- First-game score among S1 starters is 0.316, against the 0.37 stated in lila commit `0a26cc6d`. That fits the virtual-1450 regime, in which new players meet slightly weaker-rated but more established opponents.
- `max` on `/api/games/user` is not a hard cap: up to 75 games came back with `max=60`. This is harmless here, but worth knowing for the panel tracker.
- Only 2 of 2,528 S1 starters' first games were against a BOT, and none of the starters was a BOT.

## Reproduce

```bash
pip install zstandard pandas
curl -sS -r 0-419430399 https://database.lichess.org/standard/lichess_db_standard_rated_2025-03.pgn.zst \
  | python3 -I tools/plan_checks/slice.py > data/g202503.tsv
curl -sS -r 0-157286399 https://database.lichess.org/standard/lichess_db_standard_rated_2025-06.pgn.zst \
  | python3 -I tools/plan_checks/slice.py > data/g202506.tsv
python3 -I tools/plan_checks/apisample.py     # caches raw NDJSON in cache/; seed 20261124
python3 -I tools/plan_checks/analyse_api.py
```

The S1 summaries (yield, first-game tournament share, Z^(1), missing RatingDiff) were computed interactively from `g202503.tsv` with pandas. The numbers above are copied from that session. Folding them into a script is left for the pipeline thread's extractor.
