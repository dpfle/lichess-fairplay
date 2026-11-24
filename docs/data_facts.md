# Data and API facts: what is verified, and how

> **Stage: WRANGLE (reference).** Facts about the dumps and the API that the pipeline relies on.

Study 1 (does a crushing start on a new account raise the risk of a later
fair-play ban?) relies on facts about the Lichess game dumps, the users API,
and the rating system. This file records each fact with its status and source,
so that the analysis plan and the pipeline cite something checkable instead of
memory.

Compiled 2026-11-24 and updated the same day with live checks. No outcome data (ban flags of any real cohort) was looked at.

## Contents

- [Status labels](#status-labels)
- [Pinned sources](#pinned-sources)
- [1. Monthly game dumps](#1-monthly-game-dumps)
  - [1.1 Files, naming, checksums](#11-files-naming-checksums)
  - [1.2 Which games are in a dump](#12-which-games-are-in-a-dump)
  - [1.3 PGN headers (exporter at db@400f124)](#13-pgn-headers-exporter-at-db400f124)
- [2. Users API (ban outcome)](#2-users-api-ban-outcome)
  - [2.1 Endpoint](#21-endpoint)
  - [2.2 Rate limits](#22-rate-limits)
  - [2.3 Fields and what they mean](#23-fields-and-what-they-mean)
- [3. Rating system](#3-rating-system)
  - [3.1 How new players are paired (affects the natural-experiment idea)](#31-how-new-players-are-paired-affects-the-natural-experiment-idea)
- [4. Identifying true new accounts](#4-identifying-true-new-accounts)
- [Live check results (2026-11-24)](#live-check-results-2026-11-24)
- [Local checks to run](#local-checks-to-run)
- [Still unverified (to-do)](#still-unverified-to-do)

## Status labels

| Label | Meaning |
|---|---|
| **SOURCE** | Read in the code that produces the data or serves the API, at the pinned commit below. This is what the code does today. It is not proof of what an old dump contains. |
| **DOC** | Stated in official Lichess documentation (API spec or database.lichess.org). |
| **LIVE** | Confirmed by observing real data or real API responses. |
| **UNVERIFIED** | Belief or inference that has not been checked. Do not rely on it until it has been. |

**Live checks run 2026-11-24 03:54 UTC** by David on Debian (Python 3.11.2)
with [`tools/verify_facts.py`](../tools/verify_facts.py). There were two checks:
(a) the headers of the first 20 MB of the 2026-10 standard dump (60,978 games),
and (b) `POST /api/users` on 3 ids, anonymous. The results are in
[Live check results](#live-check-results-2026-11-24). A fact marked LIVE was
seen in that sample. That shows it holds in 2026-10 data, not in every month.
A12 (closed accounts) was confirmed live separately; see [`plan_checks.md`](plan_checks.md).

## Pinned sources

| Repo | What it is | Commit (date) |
|---|---|---|
| [lichess-org/lila](https://github.com/lichess-org/lila) | the Lichess server | `eb024cbad43714392ecce64e8d716c63cd273d00` (2026-11-23) |
| [lichess-org/scalachess](https://github.com/lichess-org/scalachess) | chess and Glicko-2 library used by lila | `176d2f70958dd1caa3d9f5bc3bade71b7ebfd311` (2026-11-17) |
| [lichess-org/scalalib](https://github.com/lichess-org/scalalib) | utility library (pairing randomness) | `68c51f9e0c78848cdb0209a7de1dab8c6f66a885` (2026-11-17) |
| [lichess-org/database](https://github.com/lichess-org/database) | the exporter that writes the monthly dumps, plus the database.lichess.org page template | `400f124a43200857be9f78ca781ebbbba01b4ced` (2026-11-11) |
| [lichess-org/api](https://github.com/lichess-org/api) | OpenAPI spec behind lichess.org/api | `cd0443c4a3d0237e3656e76c58f446cba1a06ee1` (master, 2026-11-24) |

Short permalink prefixes used below:
`lila@eb024cb` = `https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/`,
`db@400f124` = `https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/`,
`chess@176d2f7` = `https://github.com/lichess-org/scalachess/blob/176d2f70958dd1caa3d9f5bc3bade71b7ebfd311/`.

---

## 1. Monthly game dumps

### 1.1 Files, naming, checksums

| # | Fact | Status | Source |
|---|---|---|---|
| D1 | Standard-chess dumps are at `https://database.lichess.org/standard/lichess_db_standard_rated_YYYY-MM.pgn.zst`, one file per month, **not cumulative**. | DOC (fetched 2026-11-24) + SOURCE | `https://database.lichess.org/standard/list.txt`; [`export-single-variant.sh`](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/export-single-variant.sh) |
| D2 | On 2026-11-24, `list.txt` runs from 2013-01 to **2026-10** (newest first). 2026-11 does not exist yet. | DOC (fetched 2026-11-24) | `https://database.lichess.org/standard/list.txt` |
| D3 | SHA-256 checksums are published in `https://database.lichess.org/standard/sha256sums.txt`, computed by `sha256sum` on the `.zst` after compression. Line format: `<hex>  <filename>`. The file is **not sorted by month**, so match on filename. | DOC + SOURCE | `sha256sums.txt`; [`export-single-variant.sh` L31-L34](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/export-single-variant.sh#L31-L34) |
| D4 | Published SHA-256 of `lichess_db_standard_rated_2026-10.pgn.zst` is `043906ebfade1bfeb7c00087590fac505370936c028525e4722e2dbd4986ae86`. | DOC (fetched 2026-11-24) | `sha256sums.txt` |
| D5 | Game counts per file are in `https://database.lichess.org/standard/counts.txt`, also not sorted. The count is the number of `[Site ` lines. 2026-10 has **95,395,628** games, and 2026-06 to 2026-09 have 86.5M to 91.9M. | DOC (fetched 2026-11-24) + SOURCE | `counts.txt`; [`export-single-variant.sh` L18-L21](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/export-single-variant.sh#L18-L21) |
| D6 | Compression: `pzstd -p10 -19`, a multi-frame zstd file. The page says uncompressed is about **7.1×** larger. A truncated download (the first N bytes) still decompresses up to the cut, so `curl -r 0-N | zstd -dc` works for sampling. | SOURCE + DOC | [`export-single-variant.sh` L26](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/export-single-variant.sh#L26); [`web/index.html.tpl`](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/web/index.html.tpl) |
| D7 | Compressed size of 2026-10: **≈ 31 GB** by extrapolation (20 MB held 60,978 games, about 328 B per game, × 95.4M games), and about 220 GB uncompressed at 7.1×. The early part of the month may not be typical. | LIVE (extrapolated) / exact size **UNVERIFIED** | The live check; for the exact size run `curl -sI <url> \| grep -i content-length` |
| D8 | Files are CC0. | DOC | database.lichess.org header |

### 1.2 Which games are in a dump

| # | Fact | Status | Source |
|---|---|---|---|
| D9 | **Rated games only.** The export query is `ca ∈ [month start, next month start)` and `ra = true` (rated). Casual games are never in these files. | SOURCE | [`Games.scala` L57-L61](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/Games.scala#L57-L61) |
| D10 | The month assignment uses **game creation time** (`createdAt`), not end time. `UTCDate`/`UTCTime` are also `createdAt`. | SOURCE | [`Games.scala`](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/Games.scala#L57-L61); [`PgnDump.scala` L70-L71](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/lila/game/PgnDump.scala#L70-L71) |
| D11 | **Games are NOT guaranteed to be in chronological order within a file.** They are read sorted by `ca`, then processed in batches of 64 through `mapAsyncUnordered(12)`, so batches can be written out of order. The pipeline must sort on `(UTCDate, UTCTime, Site)`. | SOURCE + **LIVE**: 342 adjacent-pair time inversions among 60,978 games in the first 20 MB of 2026-10 | [`Games.scala` L144-L145](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/Games.scala#L144-L145) |
| D12 | Aborted and unfinished rated games appear in the dumps (`Termination "Abandoned"` / `"Unterminated"`, `Result "*"`). Filter on `Result` ∈ {1-0, 0-1, 1/2-1/2}. | SOURCE | [`PgnDump.scala` L94-L105](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/lila/game/PgnDump.scala#L94-L105) |
| D13 | Games of engine-marked (ToS-flagged) and closed accounts are **not** filtered out. Closed (disabled) accounts keep their games and usernames. Accounts deleted via `/account/delete` have their games "anonymized". | SOURCE | export query has no user filter; [`AccountTermination.scala` L8-L33](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/api/src/main/AccountTermination.scala#L8-L33) |
| D14 | How a deleted account's name appears in the dumps: the exporter falls back to the raw user id if the user document can't be read. Whether that ever shows an anonymised name such as `"?"` or `ghost` is unknown. | **UNVERIFIED** | [`db.scala` L29-L46](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/db.scala#L29-L46) |
| D15 | Each month is exported once, shortly after the month ends, and is static after that. A ban or account closure after the export does not change the file. Old months may be re-exported, since the known-issues list mentions "a future re-export". | SOURCE (inferred from scripts) / **UNVERIFIED** for re-export dates | [`export.sh`](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/export.sh); known issues list |

### 1.3 PGN headers (exporter at `db@400f124`)

Tags are written in this order, from
[`PgnDump.scala` L60-L113](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/lila/game/PgnDump.scala#L60-L113):

| Tag | Always? | Content | Status |
|---|---|---|---|
| `Event` | yes | `"{Rated\|Casual} {Perf} game"`, or `"{Rated} {Perf} tournament https://lichess.org/tournament/<id>"`, `"{Perf} swiss https://…"`, `"{Perf} simul https://…"`. `{Perf}` is the perf name, e.g. `Rapid`. **Swiss and simul events don't carry the Rated/Casual word.** | SOURCE + LIVE (`Blitz swiss <url>`, `Rapid swiss <url>`, `Classical swiss <url>` seen; no simul events in the sample) |
| `Site` | yes | `https://lichess.org/<8-char game id>`: the unique game key | SOURCE |
| `Date`, `Round` | since ~2021 | `Date` duplicates `UTCDate`, and `Round` is always `-`. Missing from some exports up to Dec 2020. | SOURCE + DOC (known issues); LIVE: present in 60,978/60,978 games of 2026-10 |
| `White`, `Black` | yes | display username (case as registered); `"lichess AI level N"` for AI; `"?"` if no user | SOURCE |
| `Result` | yes | `1-0`, `0-1`, `1/2-1/2`, `*` | SOURCE |
| `UTCDate`, `UTCTime` | yes | game **creation** time, `YYYY.MM.DD`, `HH:MM:SS` | SOURCE |
| `WhiteElo`, `BlackElo` | yes | the player's Glicko-2 rating **before** the game, as an integer, or `"?"` if absent. **There is no provisional marker in the PGN**: no `?` suffix and no RD tag. | SOURCE + **LIVE** (all 121,956 Elo values in the sample are plain integers) |
| `WhiteRatingDiff`, `BlackRatingDiff` | only if a rating change was saved | signed integer, e.g. `+7` or `-212` | SOURCE |
| `WhiteTitle`, `BlackTitle` | only if titled | e.g. `GM`, `BOT` (Bot API accounts) | SOURCE + DOC |
| `ECO`, `Opening` | standard variant | | SOURCE |
| `TimeControl` | yes | `"<limit seconds>+<increment seconds>"`; `"-"` for correspondence | SOURCE |
| `Termination` | yes | `Normal`, `Time forfeit`, `Abandoned`, `Unterminated`, **`Rules infraction`**, `Unknown`, `Insufficient material` | SOURCE |
| `FEN`, `SetUp`, `Variant` | only for non-standard start or variant | | SOURCE |

Moves carry `[%clk h:mm:ss]` comments (since April 2017). About 6% of games also
carry `[%eval]` (server analysis, from White's point of view). We parse
headers only. (DOC)

**Facts that matter for the design:**

| # | Fact | Status | Source |
|---|---|---|---|
| D16 | **Rapid** is identified by the `Event` perf word, which lila derives from the clock: estimated duration = `limit + 40 × increment` seconds, and Rapid = 480 to 1499 s. So `10+0` and `15+10` are Rapid, while `5+3` (420 s) is Blitz and `30+0` (1800 s) is Classical. Cross-check: the `Event` perf should equal the speed computed from `TimeControl`. | SOURCE + **LIVE** (0 mismatches in 60,978 games) | [`Speed.scala` L39-L40](https://github.com/lichess-org/scalachess/blob/176d2f70958dd1caa3d9f5bc3bade71b7ebfd311/core/src/main/scala/Speed.scala#L39-L40); [`Clock.scala` L174](https://github.com/lichess-org/scalachess/blob/176d2f70958dd1caa3d9f5bc3bade71b7ebfd311/core/src/main/scala/Clock.scala#L174) |
| D17 | Quick-pairing pools exist for rapid at `10+0`, `10+5` and `15+10`. Rapid games at other clocks come from custom seeks, challenges or tournaments. **The PGN does not say whether a game was paired by the pool or by a seek**, but non-pool clocks are certainly not pool games. | SOURCE | [`PoolList.scala` L17-L27](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/pool/src/main/PoolList.scala#L17-L27) |
| D18 | **A rated game can lack RatingDiff.** No rating update is saved when the game has fewer than 2 plies (unless it is a tournament game), is detected as bot farming, or is detected as **new-account boosting**. Boosting means the favoured player's account is under 7 days old, their perf is provisional, the game is very short, and the two players share an IP or fingerprint, or it is a friend challenge. | SOURCE + **LIVE**: 206 of 60,978 games (0.34%) lack RatingDiff, 181 of them with an Event starting "Rated" (swiss events are not counted). There were 215 `Abandoned` and 12 `Unterminated` games, so most are probably aborts; the reasons can't be separated from headers. | [`PerfsUpdater.scala` L20-L27](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/round/src/main/PerfsUpdater.scala#L20-L27); [`FarmBoostDetection.scala` L41-L78](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/round/src/main/FarmBoostDetection.scala#L41-L78) |
| D19 | **`Termination "Rules infraction"`** is written for game status `Cheat`. In current lila the only sender of that status is `SelfReport`: client-side cheat detection, with patterns set privately by admins, that can end the game and can schedule an automatic engine mark 2 to 120 minutes later (shorter for higher ratings). This is a **game-level, timestamped detection event** in the public data. Its coverage and its history over time are unknown. | SOURCE + LIVE (1 of 60,978 games in 2026-10 sample); history **UNVERIFIED** | [`PgnDump.scala` L102](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/src/main/scala/lila/game/PgnDump.scala#L102); [`SelfReport.scala` L40-L72](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/round/src/main/SelfReport.scala#L40-L72) |
| D20 | Known data issues relevant to standard rapid: 12 March 2021 (some wrong results after a datacenter fire). June 2020 and everything before March 2016 (some players could play themselves in rated games). Up to Dec 2020 (missing Round/Date tags). The rest concern evals and variants. | DOC | [`index.html.tpl` "Known issues"](https://github.com/lichess-org/database/blob/400f124a43200857be9f78ca781ebbbba01b4ced/web/index.html.tpl#L399-L450) |

---

## 2. Users API (ban outcome)

### 2.1 Endpoint

| # | Fact | Status | Source |
|---|---|---|---|
| A1 | `POST https://lichess.org/api/users`. The body is `text/plain` with comma-separated ids (newlines are stripped). Optional query parameters: `profile` (default true) and `rank` (default false). | DOC + SOURCE | [spec `api-users.yaml`](https://github.com/lichess-org/api/blob/cd0443c4a3d0237e3656e76c58f446cba1a06ee1/doc/specs/tags/users/api-users.yaml); [`Api.scala` L50-L71](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/app/controllers/Api.scala#L50-L71) |
| A2 | **At most 300 ids** per request. Extra ids are silently dropped (`take(300)`), not rejected. | DOC + SOURCE | `Api.scala` L51 |
| A3 | Results come back in input order. Ids that match no user document are simply absent from the array, which is presumably what happens to deleted or never-existing accounts. | DOC + SOURCE + **LIVE**: order preserved; a never-existing id (`zz-no-such-user-zz9`) was silently dropped with HTTP 200, not an error. Deleted accounts are still untested. | [`UserApi.listWithPerfs`](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/user/src/main/UserApi.scala#L127-L140) |
| A4 | A token is **optional**. The endpoint is `AnonOrScopedBody` and needs no scope. A token only changes the rate-limit cost (A6). Requests must send a `User-Agent` identifying the app or a contact, or they "may be rejected or rate limited". | SOURCE + DOC | `Api.scala` L50; spec intro ("User-Agent header") |

### 2.2 Rate limits

| # | Fact | Status | Source |
|---|---|---|---|
| A5 | Composite limiter applied **per IP and per user**: 1,500 credits per 10 min, and 20,000 credits per day. | SOURCE | [`Limiters.scala` L65-L80](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/web/src/main/Limiters.scala#L65-L80) |
| A6 | Credit cost per request = `floor(n / d)`, minimum 1, where d = 3 (anonymous), 9 (token) or 30 (verified account). For 300 ids: 100, 33 or 10 credits. **Implied throughput:** anonymous ≈ 4,500 ids/10 min and 60,000 ids/day; with a token ≈ 13,600 ids/10 min and ≈ 181,000 ids/day. | SOURCE (arithmetic) | `Api.scala` L52-L58 |
| A7 | The docs give smaller, mutually inconsistent figures. The GitHub spec says "10,000 users every 10 minutes, and 150,000 every day, when authenticated". The rendered lichess.org/api page (fetched 2026-11-24) says "8,000 users every 10 minutes, and 120,000 every day". **Plan to the lower documented figure** (120k/day with a token), which is below what the code allows. | DOC (both) | spec; lichess.org/api |
| A8 | 429 guidance: "Only make one request at a time". After a 429, "wait a full minute before resuming" (the spec says one minute is usually enough, but some limits need longer). | DOC | spec intro "Rate limiting"; lichess.org/api |
| A9 | A successful (200) response carries **no** rate-limit headers (no `X-RateLimit-*`, no `Retry-After`), so the client can't see its remaining budget and has to pace itself. Whether a 429 carries `Retry-After` is unknown. | LIVE (200 case) / 429 **UNVERIFIED** | Live check response headers (Cloudflare-fronted) |

### 2.3 Fields and what they mean

| # | Fact | Status | Source |
|---|---|---|---|
| A10 | **Open account:** `id`, `username`, `perfs`, `createdAt` (ms epoch), optional `title`, `flair`, **`tosViolation`** (present only when true), `patron`, `verified`, `profile`, `seenAt`, `playTime`. Each `perfs.<perf>` object has the keys `games`, `rating`, `rd` and `prog`. `perfs.rapid.rd` is the RD now (probably including idle-time growth, which is unverified), so it's available for open accounts only. Using it would select on outcome, the same way `createdAt` would (N2). | SOURCE + DOC + **LIVE** (2 clean open accounts; their key sets match and `tosViolation` was absent) | [`JsonView.scala` L17-L60](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/user/src/main/JsonView.scala#L17-L60); [spec `User.yaml`](https://github.com/lichess-org/api/blob/cd0443c4a3d0237e3656e76c58f446cba1a06ee1/doc/specs/schemas/User.yaml) |
| A11 | **`tosViolation` = the user's `lame` flag = engine mark OR boost mark.** It is not specific to cheating: boosting and sandbagging marks set it too, and the public API cannot tell the two apart. Alt, troll and other marks don't set it. It is hidden when you query your own account with your own token. | SOURCE | [`user.scala` L305](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/core/src/main/user.scala#L305); `JsonView.scala` L58 |
| A12 | **Closed (disabled) account: the response is exactly `{id, username, disabled: true}`.** There is no `tosViolation`, `createdAt`, `perfs` or `seenAt`. **So a closed account's ToS status cannot be observed**, and a ToS-marked player who closes their account looks the same as anyone who closed theirs voluntarily. | SOURCE + **LIVE**: all 35 closed accounts in a 2025-06 sample returned exactly `{id, username, disabled}`, and none had a `tosViolation` key. Among open accounts the key appeared only when true. Related: `/api/games/user/{id}` returns **404** for closed accounts, so calling it on cohort accounts reveals the outcome. Don't call it. | `JsonView.scala` L23, L68-L72; [`docs/plan_checks.md`](plan_checks.md) (decision 2 and pipeline rule 3) |
| A13 | Engine and boost marks **do not close the account**. A mod or a self-report sets the mark and the account stays open (and is then shown with `tosViolation`). Closure is a separate action by the user or a mod. The closure code checks marks internally (e.g. to delete newly created teams), but none of that is exposed by the API. | SOURCE | [`ModApi.scala` L48-L87](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/mod/src/main/ModApi.scala#L48-L87); [`AccountTermination.scala` L63-L96](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/api/src/main/AccountTermination.scala#L63-L96) |
| A14 | **Marks are reversible** (`setEngine(v = false)`) and accounts can be reopened. A status pull is a snapshot, so record the pull timestamp for each id. | SOURCE | `ModApi.scala` L48 |
| A15 | **There is no ban, mark or closure date** anywhere in the users API. | SOURCE + DOC | `JsonView.scala`; `User.yaml` |
| A16 | Since at least Oct 2026 (commit `212ede81`, which refined earlier logic), **lame (marked) players are paired only with other lame players** in seeks, hooks and pools. After a mark, an account's opponents switch to other marked accounts, so the mark time could be approximated from the dumps by when the opponent pool changes. That approximation is an idea that has not been tested. | SOURCE; approximation **UNVERIFIED** | lila commit `212ede81df` |
| A17 | Accounts deleted with a ToS mark keep their marks in a stub document. Fully deleted clean accounts keep only `createdAt`/`deletedAt`. What `/api/users` returns for each is unknown: probably nothing, or `disabled`. | SOURCE (repo code) / API response **UNVERIFIED** | [`UserRepo.scala` delete](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/user/src/main/UserRepo.scala#L351-L389) |

**Implication for outcome coding** (for the analysis plan, not decided here):
the observable states are **open-clean**, **open-tosViolation**, **closed
(ToS status unknown)** and **not returned**. The planned "closed-without-ToS"
category is really "closed, ToS unobservable": it mixes voluntary closures with
flagged-then-closed accounts. It is still useful as a bounding category, but it
can't be called "not caught".

---

## 3. Rating system

| # | Fact | Status | Source |
|---|---|---|---|
| R1 | Every perf (rapid, blitz, bullet, …) of a new account starts at **Glicko-2 rating 1500, RD 500, volatility 0.09**. Ratings are **per perf**, so an established blitz player still starts rapid at 1500/500. | SOURCE | [`Glicko.scala` L49-L55](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/rating/src/main/Glicko.scala#L49-L55); [`UserPerfs.default`](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/rating/src/main/UserPerfs.scala#L91-L92) |
| R2 | History of the defaults: `1500/350/0.06` until 2020-09-13. Then several changes landed within ten days (`1500/500/0.08` → `1500/600/0.1` → `1500/500/0.9` (a bug) → `1500/500/0.09` on 2020-09-23). **Unchanged since 2020-09-23.** These are commit dates; deploy dates may lag by days. | SOURCE (git history) | lila commits `892500fe4b`, `b301859f81`, `1aca90cc43`, `9e34bd9a29` |
| R3 | **Provisional** means RD ≥ 110. Rankable needs RD ≤ 75 (standard). RD is clamped to [45, 500]. | SOURCE + LIVE (`maia1` rapid RD = 45, the floor) | [`model.scala` L16, L32](https://github.com/lichess-org/scalachess/blob/176d2f70958dd1caa3d9f5bc3bade71b7ebfd311/rating/src/main/scala/glicko/model.scala#L16-L32); `Glicko.scala` L46-L49 |
| R4 | Rating updates for standard games use a **colour advantage** of 11.78 rating points for White. This matters for computing "expected score". Rating-period length is 0.21436 periods per day, so RD regrows over idle time. | SOURCE | `model.scala` L55; [`PerfsUpdater.scala` L108-L111](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/round/src/main/PerfsUpdater.scala#L108-L111); `Glicko.scala` |
| R5 | RD is **not** in the PGN. It has to be reconstructed by replaying Glicko-2 from the account's first game in that perf, or approximated from the size of `RatingDiff`. | SOURCE | §1.3 |
| R6 | There is **no self-selected starting level** for regular accounts at signup: no rating choice appears in the onboarding strings or the signup flow at the pinned commit. The exceptions are class students created by teachers (800 / RD 400) and BOT accounts (3000). | SOURCE (absence; not exhaustive) | [`translation/source/onboarding.xml`](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/translation/source/onboarding.xml); `Glicko.scala` L61-L66 |
| R7 | Lichess's own measurement (commit `0a26cc6d`, 2024-11-09, by a lila maintainer) found new players' **average score in their first game** was 0.37 in Rapid (≈ −47 Elo). Blitz was 0.34 and Bullet 0.25. This is first-party evidence for the "crushed at the start" premise, at least before the change in R8. | SOURCE (commit message) | lila commit `0a26cc6d58` |

### 3.1 How new players are paired (affects the natural-experiment idea)

| # | Fact | Status | Source |
|---|---|---|---|
| P1 | Since **2020-10-02**, a provisional player (RD ≥ 110) joining a quick-pairing pool is given a **random pairing rating** `X ~ N(r, (0.3·RD)²)`, rejection-sampled to (r − RD, r + RD). An established player's pairing rating is their actual rating. The stored rating is unaffected. | SOURCE | [`LobbySocket.scala` L284-L289](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/lobby/src/main/LobbySocket.scala#L284-L289); [`Maths.scala` L56-L59](https://github.com/lichess-org/scalalib/blob/68c51f9e0c78848cdb0209a7de1dab8c6f66a885/lila/src/main/scala/Maths.scala#L56-L59); commit `e15518507b` |
| P2 | Since **2024-11-09**, a player with *no* rating yet in that perf is paired as a virtual **1460**. Since **2025-01-17** that is **1450**, again with RD 500, so the first pairing draw is about N(1450, 150²) truncated to (950, 1950). | SOURCE | `Glicko.scala` L59; commits `0a26cc6d58`, `5ee5c06e8c` |
| P3 | Since **2025-01-17**, the draw depends on **user trust**. Untrusted users are paired from N(r − 200, …) at first and from N(r − 100, (0.3·RD/2)²) since **2025-01-22**. A user is untrusted if they have no "history" (≤ 10 losses, account < 15 days old, no patron plan, no title) **and** their sessions show a suspicious user agent or IP (proxy, VPN, Tor, firewall, suspicious geo), or at least 4 of these metadata cues: fewer than 2 losses, `tr-TR` language, `TR` flag, a flair, an id ending in two digits. Trust is cached for 30 min. **This is an exposure assignment that probably correlates with later bans**, since VPN use and ban evasion are likely to travel together. It biases a natural-experiment comparison towards finding *less* adversity among future cheaters. | SOURCE | [`UserTrust.scala` L25-L65](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/security/src/main/UserTrust.scala#L25-L65); commits `5ee5c06e8c`, `956948706f` |
| P4 | Pool matching minimises rating difference, with bonuses: +30 when both players are provisional, plus bonuses for waves missed while waiting, compatible rating ranges, and similar rage-sit counters. The weighted matching runs on each "wave" (every 13 to 30 s for rapid pools). How strong your first opponent is therefore depends on the random draw (P1 to P3), **who is in the pool during that wave**, and the clock chosen. | SOURCE | [`MatchMaking.scala` L55-L127](https://github.com/lichess-org/lila/blob/eb024cbad43714392ecce64e8d716c63cd273d00/modules/pool/src/main/MatchMaking.scala#L55-L127); `PoolList.scala` |
| P5 | Since 2025-08, compatible API seeks also go through the pool mechanism. | SOURCE | commit `15bcae4323` |

**Implication** (for the plan): the pairing rules for a new player's first
games changed on 2024-11-09, 2025-01-17 and 2025-01-22, and the trust rule
became exposure-relevant from 2025-01-17. A cohort taken entirely from months
**after 2025-01** (for example 2025-03 to 2026-10) sits under a single regime.
The random draw in P1 to P2 makes first-opponent strength partly random by
design, which supports the natural-experiment idea. But the draw itself is not
in the data, and the trust shift in P3 is a confounder that has to go in the
bias analysis.

---

## 4. Identifying true new accounts

| # | Fact | Status | Notes |
|---|---|---|---|
| N1 | A rapid game at `Elo 1500` with a large `RatingDiff` marks the first rapid game, **not necessarily a new account** (R1). | SOURCE (logic) | Require no games in *any* perf in earlier months (a look-back over all speeds in the dumps), plus the first rapid game in the window. |
| N2 | **Do not use API `createdAt` to define the cohort.** It is missing for closed accounts (A12), so filtering on it conditions on the outcome. | SOURCE (logic) | Use it at most as a descriptive check on open accounts. |
| N3 | Usernames are case-insensitive ids. The API id is the lowercased name. Lichess doesn't reuse names, and renaming is only possible as a case change. | SOURCE (`UserStr.read`, "no reuse" in `AccountTermination.scala`); the case-change rule is **UNVERIFIED** | Key on lowercased `White`/`Black`. |
| N4 | A first game played as a casual game is invisible (D9), so "first rated rapid game" is the observable start. | SOURCE | |

---

## Live check results (2026-11-24)

| Check | Result | Facts |
|---|---|---|
| Source file | first 20,000,000 compressed bytes of `lichess_db_standard_rated_2026-10.pgn.zst` (published sha256 `043906eb…ae86`) | D1, D3, D4, D6 (truncated stream decompressed fine) |
| Games parsed | 60,978 | D7 |
| Events | Blitz 27,856 (25,173 game + 2,683 tourn.), Bullet 21,751, Rapid 10,176 (9,147 + 1,029), plus swiss 338, Classical 328, UltraBullet 455, Correspondence 74. **No Casual events.** | D9, D16 |
| Tags | 15 tags in every game. `RatingDiff` in 60,772. Titles in 1,147 player-slots, of which BOT 553. | §1.3, D18 |
| Termination | Normal 40,656; Time forfeit 20,082; Abandoned 215; Insufficient material 12; Unterminated 12; Rules infraction 1 | D12, D19 |
| Elo | all numeric | §1.3 |
| Event vs TimeControl speed | 0 mismatches | D16 |
| Missing RatingDiff (Rated events) | 181 | D18 |
| Time-order inversions | 342 | D11 |
| Players first seen at Elo 1500 | 383 of 42,285 seen. RatingDiffs mostly ±165 to ±388, as expected for RD 500, but some are tiny (−1, −5, +4) or missing. "First seen in the sample" ≠ first game, because some established players simply sit at 1500. | R1, N1 |
| `/api/users` (anon, 3 ids) | 200. Order preserved. Nonexistent id dropped. No rate-limit headers. Open-account keys as in A10. | A3, A9, A10 |

Raw reports, on David's machine (git-ignored): `data/verify/dump_check_2026-10_20261124T035348Z.json`
and `cache/api_verify/users_20261124T0354*.json`.

## Local checks to run

Needs Python ≥ 3.9 and `zstd` (Debian). Both checks touch only tiny samples.
Re-run the dump check on each month the cohort uses, since older months were
written by older exporter code.

```bash
cd ~/path/to/lichess-fairplay
git pull
sudo apt install zstd            # if not already installed

# 1. Headers of the first ~20 MB of the newest month (about 1% of the file)
python3 -I tools/verify_facts.py dump --month 2026-10 --mb 20

# 2. Response shape of /api/users on three ids (one does not exist)
python3 -I tools/verify_facts.py api --ids thibault,maia1,zz-no-such-user-zz9
#    optional: add an id you already know is closed, to confirm A12.
#    optional: export LICHESS_TOKEN=... first (a token with no scopes is enough).
```

The reports land in `data/verify/` and `cache/api_verify/` (both git-ignored).
What to look for:

- `elo_non_numeric_values` empty, apart from AI games → D-table "no provisional marker".
- `event_perf_vs_timecontrol_speed_mismatches` empty → D16.
- `chronological_order_inversions` > 0 would confirm D11.
- `rated_games_missing_a_ratingdiff` small but non-zero → D18.
- `termination_values` includes `Rules infraction` → D19.
- For the API: a closed id returns only `disabled,id,username` → A12; the
  missing id appears under `ids_not_returned` → A3.

## Still unverified (to-do)

- D7: exact compressed size (the ≈ 31 GB figure is an extrapolation).
- D14, A17: how deleted accounts look in dumps and in the API.
- A9: whether a 429 carries `Retry-After`.
- D19: since when `Rules infraction` has been emitted, and how often.
- A16: whether the switch of a marked account's opponents to marked players can
  date a mark.
- All of §1.3 is from the current exporter. Older months were exported by older
  code, so run the dump check on any month the cohort uses.
