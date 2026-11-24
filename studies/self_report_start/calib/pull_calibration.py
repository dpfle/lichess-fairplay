"""Stage: WRANGLE (outcome-free calibration data for the self-report-start simulation).

Samples fresh rapid-perf starters from the first BYTES of the 2025-06 dump (a month
already excluded from Study 1 because the plan checks saw its closure status, so no
new outcome information is exposed) and follows each with ONE call to
/api/games/user (rated games since 2025-03-01, oldest first). Raw NDJSON is cached
per account under --cache (gitignored; never commit it: it holds usernames).
No /api/users call, no ToS field is read. Closed accounts return 404 and drop out,
which is a known selection (they are disproportionately flagged accounts).

Usage (stdlib + zstandard):
  python3 -I pull_calibration.py --out data/selfreport --n 1200 --bytes 400000000
"""
import argparse, io, json, os, random, re, time, urllib.request, urllib.error
import zstandard

ap = argparse.ArgumentParser()
ap.add_argument("--out", required=True)
ap.add_argument("--n", type=int, default=1200)
ap.add_argument("--bytes", type=int, default=400_000_000)
ap.add_argument("--seed", type=int, default=20261124)
ap.add_argument("--month", default="2025-06")
a = ap.parse_args()
os.makedirs(f"{a.out}/cache", exist_ok=True)
UA = {"User-Agent": "fairplay-research-script"}

starters_path = f"{a.out}/starters.txt"
if not os.path.exists(starters_path):
    url = f"https://database.lichess.org/standard/lichess_db_standard_rated_{a.month}.pgn.zst"
    req = urllib.request.Request(url, headers={**UA, "Range": f"bytes=0-{a.bytes-1}"})
    first = {}  # lower(player) -> (elo, diff, title)
    h = {}
    def flush():
        if not h or "Rapid" not in h.get("Event", ""):
            return
        for s, side in (("White", "w"), ("Black", "b")):
            p = h.get(s, "").lower()
            if p and p not in first:
                first[p] = (h.get(f"{s}Elo", ""), h.get(f"{s}RatingDiff", ""), h.get(f"{s}Title", ""), h.get(s))
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=600) as r:
        rd = io.TextIOWrapper(zstandard.ZstdDecompressor(max_window_size=2**31).stream_reader(r, read_across_frames=True),
                              encoding="utf-8", errors="replace")
        try:
            for line in rd:
                if line.startswith("[Event "):
                    flush(); h = {}
                if line.startswith("["):
                    m = re.match(r'\[(\w+) "(.*)"\]', line)
                    if m: h[m.group(1)] = m.group(2)
        except (zstandard.ZstdError, EOFError, OSError) as e:
            print("stream ended:", e)
    st = sorted(v[3] for v in first.values()
                if v[0] == "1500" and v[1] not in ("",) and abs(int(v[1])) >= 100 and v[2] != "BOT")
    print(f"rapid players seen {len(first)}, fresh 1500 starters {len(st)}, {time.time()-t0:.0f}s", flush=True)
    random.seed(a.seed)
    samp = random.sample(st, min(a.n, len(st)))
    open(starters_path, "w").write("\n".join(samp) + "\n")
    json.dump({"month": a.month, "bytes": a.bytes, "starters": len(st), "sampled": len(samp), "seed": a.seed,
               "pulled_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())},
              open(f"{a.out}/manifest_pull.json", "w"), indent=1)

samp = open(starters_path).read().split()
since = 1740787200000  # 2025-03-01T00:00Z
until = 1756684800000  # 2025-09-01T00:00Z
for i, u in enumerate(samp):
    path = f"{a.out}/cache/{i:05d}.ndjson"
    if os.path.exists(path):
        continue
    url = (f"https://lichess.org/api/games/user/{u}?since={since}&until={until}&rated=true&sort=dateAsc"
           f"&max=150&moves=false&clocks=false&evals=false&opening=false")
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={**UA, "Accept": "application/x-ndjson"}),
                                        timeout=300) as r:
                body = r.read().decode()
            with open(path + ".part", "w") as fh:
                fh.write(json.dumps({"user": u}) + "\n" + body)
            os.replace(path + ".part", path); break
        except urllib.error.HTTPError as e:
            if e.code == 429:
                time.sleep(61); continue
            open(path, "w").write(json.dumps({"user": u, "http": e.code}) + "\n"); break
        except Exception:
            time.sleep(10)
    if i % 50 == 0:
        print(i, time.strftime("%H:%M:%S"), flush=True)
print("done", flush=True)
