# History rewrite record

On 2026-12-01 the repository's git history was rewritten to replace David's former
GitHub handle with the current one (`dpfle`), in commit author and committer names,
tag authors, commit messages and file contents. The rewrite used
[`tools/rewrite_history.sh`](../tools/rewrite_history.sh) and git filter-repo
`ae71fad1d03f`. Nothing else changed: dates, emails (apart from the handle),
messages and file contents are as before.

Every commit hash changed, because a commit's hash covers its parents. This file
maps each old hash to its new one, so that hashes cited before 2026-12-01 (for example
the pre-registration commit `a9a08ad` in `docs/analysis_plan.md`) can still be
checked.

## Tags and the frozen analysis plans

Git hashes a file by its content alone, so an unchanged file keeps its blob hash
through any rewrite. The plan files below have the same blob hash before and after,
which shows that the pre-registered text is byte-for-byte what was tagged.

| Tag | Old commit | New commit |
|---|---|---|
| `prereg-v1.0` | `a9a08ad2b541d4b94e6e7c0c98bd1b0fd6c2b4de` | `7865d64c1b4c863d464ae8fe46d57076adfc719f` |
| `retention-prereg-v1.0` | `e699f3ea88c6ed4a5cbe4e32286d867964d6dc9c` | `43f256494df076feda35611cf75e3b970edf2da9` |

| Tag | File | Blob hash (before = after) |
|---|---|---|
| `prereg-v1.0` | `docs/analysis_plan.md` | `428db7e829aab39c21d0a45d659c1cdcd7c70a1c` |
| `retention-prereg-v1.0` | `docs/analysis_plan.md` | `f6b7bf64212133f803e435926b89d8b1718008c9` |
| `retention-prereg-v1.0` | `studies/retention/analysis_plan.md` | `eb16f13f68b60eaa9473e11be7de3faacf18e32e` |

To check a row: `git rev-parse <new commit>:<file>` prints the blob hash, and
`git hash-object <file>` on a copy of the plan from anywhere else (for example an
old clone) prints the same hash if the content is identical.

## Every commit on master, old to new

Oldest first. The old tip of master was `9b36eeeffaef8be53579096186bf5b650c945aa3`.

| Date (UTC) | Old commit | New commit | Subject |
|---|---|---|---|
| 2026-11-24 | `d904c9a9cea1dadaa7d77c9dc011180a5de78249` | `641e8f544af7556cc45d04a70b7ebe2ef9395c9d` | Initial commit |
| 2026-11-24 | `e96781b81813c1b0a2008d7a4004e8e9aff87d2c` | `c550f20c48785a734b0033129b2b8346a34fb465` | Add .gitignore for data, caches, engine output, Python/R artifacts and secrets (#1) |
| 2026-11-24 | `08b10030340432f0f79a986cf219480f16ddfd9c` | `d7ba26351cb6fdae4a9a8ba0187b0af5d35160ae` | Add verified data/API facts, local verify script, legacy engine_ranks.py (#4) |
| 2026-11-24 | `21eaf27285d1a75fe2ba96dcaa0f325283e26f4a` | `f23484c91751011a77478aa60f6a559c375ff87e` | Record live check results in data_facts.md (#6) |
| 2026-11-24 | `2c9ebabb08a0525744c8d1df74082a8c8d87b862` | `ac023a5b87ecbac42c4429eaaacd07a5dedf7c7c` | Add research landscape: Lichess detection, literature, Study 1 novelty, ranked follow-up studies (#3) |
| 2026-11-24 | `f33d67cc346d06fee478694f9a6cd07c82470c2f` | `3adc15d6ff60ab5ef12adfc86148d78ee57e6aed` | Add prevention-vs-detection motivation section with sourced figures (#7) |
| 2026-11-24 | `7be86c02d9b2de3bcbd4a5e0e5b2524515a74c61` | `8403166aa5ca366282f5ddb77d761f9396483463` | Add outcome-free live checks of the open plan decisions (#9) |
| 2026-11-24 | `42f2236cce6b021bd058d34596be3271511d7fad` | `4dab043d357e4a655025a72a80d9763441671c20` | Study 1 pipeline: header extraction, new-account cohort, first-K exposure (#8) |
| 2026-11-24 | `230c0b50ff58ff5d920662a173c717a1325dd600` | `d8b37a0209e9b5e5d0ab3cd64aaf35f69fea3ad8` | Mark A12 (closed-account API response) as verified live (#10) |
| 2026-11-24 | `a9a08ad2b541d4b94e6e7c0c98bd1b0fd6c2b4de` | `7865d64c1b4c863d464ae8fe46d57076adfc719f` | Add pre-registered analysis plan v1.0 for Study 1 (#2) |
| 2026-11-24 | `c13c5b7b3fce974e8df0923a2b6ca11a43f6d71e` | `743c992168dce6683febb4d73efacb295ffba901` | Add ban-status panel tracker (banpanel) and design note (#11) |
| 2026-11-24 | `35a104214bb26762b324e678d105133787614f59` | `0da50fe48feb7ea0fd56b3f7be2dc6e06595e989` | README: link the pre-registered analysis plan (#12) |
| 2026-11-24 | `aff5d37298b86d1b37887542aeddfbfabdf51894` | `5c52b26cdd2858e887935db9cce6ce6a460c3024` | Align Study 1 pipeline with frozen plan v1.0 (#13) |
| 2026-11-24 | `89b2a4e790cec54df39d00a1d0f2135d5c0d2671` | `d5dfab451cd4aa72bf9c3c9b3491b8238a2db0e9` | Replace legacy engine_ranks.py with an account-agnostic version (#14) |
| 2026-11-24 | `6e4add16dc8c58f5991ba2398cf77572e571b138` | `ea422b4b78dd2851370a636d509f9ea14c39b112` | Fix GitHub math rendering in analysis plan (typographical erratum) (#15) |
| 2026-11-24 | `ae30f0061b2da32fa27d249812c16af16e06f4b1` | `ecb1a4c57fc89f1fda5e2d05e7e243f030fc68be` | Add notation table to analysis plan (presentation only) (#16) |
| 2026-11-24 | `c2aa5b1d9d45998bbd700b7f30332d9a2cce8a74` | `26cccd718bac8983ee4ed7478f6d1d1e2cd4e174` | Add notation table to prevention_valuation.md (#17) |
| 2026-11-24 | `d08a7e5b49b37f097ab24221bdde5062be901d92` | `5f044a487b17e442d8fd2dcf877142ce525dc7cb` | Clarify star convention for Y* in analysis plan notation (#18) |
| 2026-11-24 | `1e1720f4fc6a6499ed8cf589f0a1573a4d9415ee` | `7f7788512f196e1a8199ca844a2be051b55ffb1a` | Add linked tables of contents to long markdown docs (#19) |
| 2026-11-24 | `42046223870d1a5cdbddbd2132c1631890bc182c` | `ecfbf1d9b78b3edeb7c8b43085037c0efa299eee` | Label every script and doc with its stage (WRANGLE / DESCRIBE / INFER) (#20) |
| 2026-11-24 | `6227b383eb684d4436693766f81c917c77155e04` | `1f816933edb8b30333cb9d85723fc6b280105f21` | README §2: download the dumps 4 at a time (#21) |
| 2026-11-24 | `cbc903d6731b01796090499cc4032dc2c874c949` | `fa569aab7e62cff5cdb042bd061b8f1b48a1381b` | Study 2 (retention): pre-registration v1.0 (#22) |
| 2026-11-24 | `e699f3ea88c6ed4a5cbe4e32286d867964d6dc9c` | `43f256494df076feda35611cf75e3b970edf2da9` | Study 2 (retention): R/DuckDB implementation and tests (#23) |
| 2026-11-24 | `41dabf74c26c97bb72318a6f3a7781a297d1aae1` | `f511f2f8c99f6a6e9f4905b0dee9d84adbd34c88` | Add Study 1 INFER stage in R, checked on simulated data (#24) |
| 2026-11-24 | `e38ba155dd175cb95427cc27f2ee71e62507a496` | `5466908c3833b4504f30986f1f4327f3320df9a9` | Study E: simulate self-reported starting ratings (calibrated, outcome-free) (#25) |
| 2026-11-24 | `13ad5fa3995508718b2b9b157c260414632bbdd4` | `75ffee3ae2892431a376d3ed6aca2ad354b0de26` | Round-number side study: players stop after crossing a multiple of 100 (#26) |
| 2026-11-24 | `0f2ffd7002f17bacf76fc665614b93002fc2c158` | `c6c5eb00b7ea3f63bf2446c36303d297acafbbfc` | Add paper/: LaTeX write-up skeleton for the 1500-start thesis (#27) |
| 2026-11-24 | `1194db56e3a58744eaf5900d344eb47c420dc1b7` | `d54cc4852ca2126851754502f178397b30cefc6b` | Round-number study: stop-definition sensitivity and exact pre-spec note (#28) |
| 2026-11-24 | `aa89f06362857a6db825e7d36f0302dab5d8e871` | `e99b45b38af82ceca7a7c6da3d1e02a315263210` | Ignore data/ directory |
| 2026-11-24 | `8eff0fb98579e949c716c5baffd77174304eb7d5` | `019cb9398d92dfd229d2aaa3010f6946fc104636` | Reword the AI-assistance disclosure to describe David's lead role (#29) |
| 2026-11-24 | `589ab182a83d848d0613c61fa7365739b7c338e4` | `65cae956b5f9a167722f30673964a0a0b1b4521e` | Study 1: why three months and why rapid, plus pre-outcome amendments (T, rating lost, heterogeneity) (#30) |
| 2026-11-24 | `0ed2c1e7fba4a04ef0b82b5563f5895148f8a99f` | `05229f3a6369ef9f3a3d6debe54c1418d00fbab0` | Study 1 §10: heuristic note on why detection may depend on early adversity (#31) |
| 2026-11-24 | `9b11676588286bc3279fae847609c54edd289eac` | `df0e0a88919edd7eafb12f0de7fde154f58fc304` | Engine substudy: fixed node budget, MultiPV 5, rank and eval distance (pre-outcome amendment) (#32) |
| 2026-11-30 | `9b36eeeffaef8be53579096186bf5b650c945aa3` | `38a4d14408be8e4e332f774a2e118684b3570880` | Prepare repo for public release: README intro, LICENSE, new GitHub handle (#33) |
