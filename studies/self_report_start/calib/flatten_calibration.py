"""Stage: WRANGLE (outcome-free). Flatten the cached /api/games/user responses
from pull_calibration.py into one row per rated rapid game of each NEW,
rapid-first account. Usernames and game ids are replaced by a sequence number,
so the output holds no identifiers (it still stays under data/, gitignored).

"New, rapid-first" = the account's first rated game since 2025-03-01 (any perf)
is a rapid game played in 2025-06 at pre-game rating 1500 with |RatingDiff|
>= 100 (a fresh 1500/RD-500 perf), the same rule as docs/plan_checks.md S3.
Rapid games are indexed over rating-updating games only (ratingDiff present),
as in plan v1.0 section 3.2. BOT opponents are dropped before indexing.

Usage: python3 -I flatten_calibration.py data/selfreport
"""
import csv, glob, json, os, sys

root = sys.argv[1]
JUNE = 1748736000000  # 2025-06-01T00:00Z
rows, accounts = [], {"files": 0, "http_error": 0, "no_games": 0, "not_new": 0, "new": 0}
for path in sorted(glob.glob(f"{root}/cache/*.ndjson")):
    accounts["files"] += 1
    lines = open(path).read().splitlines()
    if not lines:  # still being written
        accounts["files"] -= 1; continue
    head = json.loads(lines[0])
    if "http" in head:
        accounts["http_error"] += 1; continue
    user = head["user"].lower()
    games = [json.loads(l) for l in lines[1:] if l.strip()]
    if not games:
        accounts["no_games"] += 1; continue
    g0 = games[0]
    me0 = "white" if g0["players"]["white"].get("user", {}).get("id") == user else "black"
    p0 = g0["players"][me0]
    if not (g0.get("perf") == "rapid" and g0["createdAt"] >= JUNE and p0.get("rating") == 1500
            and abs(p0.get("ratingDiff", 0)) >= 100):
        accounts["not_new"] += 1; continue
    accounts["new"] += 1
    acc = os.path.basename(path).split(".")[0]
    j = 0
    for g in games:
        if g.get("perf") != "rapid":
            continue
        me = "white" if g["players"]["white"].get("user", {}).get("id") == user else "black"
        op = "black" if me == "white" else "white"
        P, O = g["players"][me], g["players"][op]
        if O.get("user", {}).get("title") == "BOT" or "aiLevel" in O:
            continue
        if "ratingDiff" not in P or g.get("status") in ("aborted", "noStart", "unknownFinish"):
            continue
        j += 1
        w = g.get("winner")
        score = 0.5 if w is None else (1.0 if w == me else 0.0)
        rows.append({"acc": acc, "j": j, "white": int(me == "white"), "r_pre": P["rating"],
                     "diff": P["ratingDiff"], "opp": O.get("rating"), "opp_prov": int(bool(O.get("provisional"))),
                     "prov": int(bool(P.get("provisional"))), "score": score, "source": g.get("source", ""),
                     "status": g.get("status", ""), "t": g["createdAt"]})
with open(f"{root}/sequences.csv", "w", newline="") as f:
    wr = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
    wr.writeheader(); wr.writerows(rows)
json.dump(accounts, open(f"{root}/flatten_counts.json", "w"), indent=1)
print(accounts, len(rows), "games")
