"""Stage: WRANGLE (data processing, outcome-free).

Outcome-free API follow-up of a random sample of 2025-06 rapid-perf starters (NOT a cohort month).
Uses only /api/games/user (no /api/users, no ToS fields). Raw NDJSON cached per user."""
import json, os, random, sys, time, urllib.request, urllib.error
import pandas as pd
os.makedirs("cache", exist_ok=True)
d = pd.read_csv("data/g202506.tsv", sep="\t", dtype=str, keep_default_na=False, quoting=3)
d = d[d.event.str.contains("Rapid")]
rows = []
for side in ("white","black"):
    s = side[0]
    rows.append(pd.DataFrame({"player": d[side], "elo": d[f"{s}elo"], "diff": d[f"{s}diff"], "ts": d.date+" "+d.time, "id": d.id}))
L = pd.concat(rows).sort_values(["ts","id"])
first = L.groupby(L.player.str.lower()).head(1)
st = first[(first.elo=="1500") & (pd.to_numeric(first["diff"].str.replace("+",""), errors="coerce").abs()>=100)]
random.seed(20261124)
samp = random.sample(sorted(st.player), 300)
pd.Series(samp).to_csv("data/apisample_users.csv", index=False, header=False)
print("starters in 2025-06 slice:", len(st), "sampled:", len(samp), flush=True)
def get(url, path):
    if os.path.exists(path): return open(path).read(), 200
    for attempt in range(5):
        req = urllib.request.Request(url, headers={"Accept": "application/x-ndjson", "User-Agent": "fairplay-research-script"})
        try:
            with urllib.request.urlopen(req, timeout=300) as r:
                txt = r.read().decode(); open(path, "w").write(txt); return txt, 200
        except urllib.error.HTTPError as e:
            if e.code == 429: time.sleep(61); continue
            open(path, "w").write(f"HTTP {e.code}\n"); return "", e.code
        except Exception as e:
            time.sleep(10)
    return "", -1
ms = lambda s: int(pd.Timestamp(s, tz="UTC").timestamp()*1000)
for i, u in enumerate(samp):
    a = f"https://lichess.org/api/games/user/{u}?since={ms('2025-03-01')}&rated=true&sort=dateAsc&max=1&moves=false"
    b = f"https://lichess.org/api/games/user/{u}?since={ms('2025-06-01')}&until={ms('2025-09-01')}&rated=true&perfType=rapid&sort=dateAsc&max=60&moves=true&clocks=false&evals=false&opening=false"
    _, ca = get(a, f"cache/{u}_first.ndjson")
    _, cb = get(b, f"cache/{u}_rapid.ndjson")
    if i % 25 == 0: print(i, u, ca, cb, time.strftime("%H:%M:%S"), flush=True)
print("done", flush=True)
