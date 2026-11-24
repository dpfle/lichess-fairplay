#!/usr/bin/env python3
"""Stage: DESCRIBE (descriptive summaries, outcome-free).

Empirical checks for docs/data_facts.md, run on tiny samples only.

Two subcommands, both stdlib-only (Python >= 3.9). Streaming a dump also
needs the `zstd` CLI (Debian: `sudo apt install zstd`).

  dump  Stream the first --mb megabytes of one monthly standard dump,
        parse PGN *headers only*, and write a JSON report: which tags
        exist, Event values, TimeControl -> speed consistency, whether
        Elo values carry provisional markers, RatingDiff coverage,
        whether games are in chronological order, Termination values.
        It never downloads a whole month (the byte count is capped).

  api   POST a handful of ids to /api/users and report the JSON keys
        returned per user, which ids were dropped, and the response
        headers. The raw response is cached to disk. The output is the
        *shape* of the response, not a ban rate. Do not feed it a cohort.

Usage (from the repo root):
  python3 -I tools/verify_facts.py dump --month 2026-10 --mb 20
  python3 -I tools/verify_facts.py dump --pgn-file sample.pgn   # offline test
  LICHESS_TOKEN=... python3 -I tools/verify_facts.py api --ids thibault,maia1

Outputs go to data/verify/ (reports) and cache/api_verify/ (raw API JSON),
both git-ignored. Each report records the URL, bytes read, UTC run time,
the published SHA-256 of the full file, and the Python version.
"""
from __future__ import annotations

import argparse
import collections
import datetime as dt
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import threading
import urllib.error
import urllib.request
from pathlib import Path

DB = os.environ.get("LICHESS_DB_BASE", "https://database.lichess.org/standard")  # override only for tests
API = os.environ.get("LICHESS_API_USERS", "https://lichess.org/api/users")  # override only for tests
USER_AGENT = os.environ.get(
    "LICHESS_UA", "lichess-fairplay research verifier (python-urllib)"
)
TAG_RE = re.compile(r'^\[(\w+) "(.*)"\]\s*$')

# scalachess core/src/main/scala/Speed.scala: estimate = limit + 40 * increment
SPEEDS = [
    (0, 29, "UltraBullet"),
    (30, 179, "Bullet"),
    (180, 479, "Blitz"),
    (480, 1499, "Rapid"),
    (1500, 21599, "Classical"),
]


def now_utc() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def speed_of(tc: str) -> str:
    if tc == "-":
        return "Correspondence"
    try:
        limit, inc = (int(x) for x in tc.split("+"))
    except ValueError:
        return "?"
    est = limit + 40 * inc
    for lo, hi, name in SPEEDS:
        if lo <= est <= hi:
            return name
    return "Correspondence"


def event_perf(event: str) -> str:
    # "Rated Rapid game", "Rated Blitz tournament https://...", "Rapid swiss https://..."
    words = event.split()
    if words and words[0] in ("Rated", "Casual"):
        words = words[1:]
    return words[0] if words else "?"


def fetch(url: str, data: bytes | None = None, headers: dict | None = None, timeout=60):
    h = {"User-Agent": USER_AGENT}
    h.update(headers or {})
    req = urllib.request.Request(url, data=data, headers=h)
    return urllib.request.urlopen(req, timeout=timeout)


def published_sha256(month: str) -> str | None:
    fname = f"lichess_db_standard_rated_{month}.pgn.zst"
    try:
        with fetch(f"{DB}/sha256sums.txt") as r:
            for line in r.read().decode().splitlines():
                parts = line.split()
                if len(parts) == 2 and parts[1] == fname:
                    return parts[0]
    except urllib.error.URLError as e:
        print(f"warning: could not read sha256sums.txt: {e}", file=sys.stderr)
    return None


def header_blocks(lines):
    """Yield dicts of PGN tags, one per game; movetext lines are skipped."""
    tags: dict[str, str] = {}
    for raw in lines:
        line = raw.rstrip("\n")
        m = TAG_RE.match(line)
        if m:
            if m.group(1) == "Event" and tags:
                yield tags
                tags = {}
            tags[m.group(1)] = m.group(2)
    if tags:
        yield tags  # last block may be truncated mid-game; that's fine for headers


def stream_dump_lines(month: str, max_bytes: int):
    """Pipe the first max_bytes of the .zst through `zstd -dc`.

    A truncated zstd stream makes zstd exit non-zero at the end; that is
    expected and ignored.
    """
    if shutil.which("zstd") is None:
        sys.exit("zstd CLI not found (Debian: sudo apt install zstd)")
    url = f"{DB}/lichess_db_standard_rated_{month}.pgn.zst"
    proc = subprocess.Popen(
        ["zstd", "-dc", "--no-progress"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
    )
    sent = [0]

    def feed():  # writer thread, so a full stdout pipe can't deadlock us
        try:
            with fetch(url, headers={"Range": f"bytes=0-{max_bytes - 1}"}, timeout=120) as r:
                while sent[0] < max_bytes:
                    chunk = r.read(min(1 << 16, max_bytes - sent[0]))
                    if not chunk:
                        break
                    proc.stdin.write(chunk)
                    sent[0] += len(chunk)
        except (BrokenPipeError, OSError):
            pass  # reader stopped early (--max-games) and killed zstd
        finally:
            try:
                proc.stdin.close()
            except OSError:
                pass

    t = threading.Thread(target=feed, daemon=True)
    t.start()
    return url, sent, proc


def cmd_dump(args):
    if args.pgn_file:
        src = {"pgn_file": str(Path(args.pgn_file).resolve())}
        lines = open(args.pgn_file, encoding="utf-8", errors="replace")
        proc = None
    else:
        url, sent, proc = stream_dump_lines(args.month, args.mb * 1_000_000)
        src = {
            "url": url,
            "compressed_bytes_cap": args.mb * 1_000_000,
            "published_sha256_full_file": published_sha256(args.month),
        }
        lines = (b.decode("utf-8", "replace") for b in proc.stdout)

    n = 0
    tag_counts = collections.Counter()
    events = collections.Counter()
    terminations = collections.Counter()
    titles = collections.Counter()
    speed_mismatch = collections.Counter()
    elo_nonnumeric = collections.Counter()
    ratingdiff_missing_rated = 0
    order_inversions = 0
    prev_ts = None
    first_seen: dict[str, tuple] = {}
    for g in header_blocks(lines):
        n += 1
        tag_counts.update(g.keys())
        ev = g.get("Event", "")
        events[re.sub(r"https?://\S+", "<url>", ev)] += 1
        terminations[g.get("Termination", "<none>")] += 1
        for side in ("White", "Black"):
            if f"{side}Title" in g:
                titles[g[f"{side}Title"]] += 1
            elo = g.get(f"{side}Elo", "<none>")
            if not elo.isdigit():
                elo_nonnumeric[elo] += 1
            name = g.get(side)
            if name and name not in first_seen:
                first_seen[name] = (elo, g.get(f"{side}RatingDiff"), g.get("TimeControl"))
        tc = g.get("TimeControl", "?")
        if event_perf(ev) != speed_of(tc):
            speed_mismatch[f"{event_perf(ev)} vs {speed_of(tc)} ({tc})"] += 1
        if ev.startswith("Rated") and not (
            "WhiteRatingDiff" in g and "BlackRatingDiff" in g
        ):
            ratingdiff_missing_rated += 1
        ts = f'{g.get("UTCDate", "")} {g.get("UTCTime", "")}'
        if prev_ts is not None and ts < prev_ts:
            order_inversions += 1
        prev_ts = ts
        if args.max_games and n >= args.max_games:
            break
    if proc is not None:
        proc.stdout.close()
        proc.kill()
        proc.wait()
        src["compressed_bytes_read"] = sent[0]

    at1500 = [v for v in first_seen.values() if v[0] == "1500"]
    report = {
        "run_utc": now_utc(),
        "python": platform.python_version(),
        "source": src,
        "games_parsed": n,
        "tag_presence": dict(tag_counts.most_common()),
        "event_values_top": dict(events.most_common(40)),
        "termination_values": dict(terminations.most_common()),
        "titles": dict(titles.most_common()),
        "elo_non_numeric_values": dict(elo_nonnumeric.most_common(20)),
        "event_perf_vs_timecontrol_speed_mismatches": dict(speed_mismatch.most_common(20)),
        "rated_games_missing_a_ratingdiff": ratingdiff_missing_rated,
        "chronological_order_inversions": order_inversions,
        "players_seen": len(first_seen),
        "players_whose_first_seen_elo_is_1500": len(at1500),
        "example_first_seen_at_1500_ratingdiffs": [v[1] for v in at1500[:25]],
    }
    out = Path(args.out_dir)
    out.mkdir(parents=True, exist_ok=True)
    tag = args.month or Path(args.pgn_file).stem
    path = out / f"dump_check_{tag}_{dt.datetime.now(dt.timezone.utc):%Y%m%dT%H%M%SZ}.json"
    path.write_text(json.dumps(report, indent=2))
    print(json.dumps(report, indent=2))
    print(f"\nwrote {path}", file=sys.stderr)


def cmd_api(args):
    ids = [s.strip() for s in args.ids.split(",") if s.strip()]
    if len(ids) > 300:
        sys.exit("refusing: /api/users takes at most 300 ids; this is a shape check, not a pull")
    headers = {"Content-Type": "text/plain"}
    token = os.environ.get("LICHESS_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    try:
        with fetch(API, data=",".join(ids).encode(), headers=headers) as r:
            status, resp_headers, body = r.status, dict(r.headers), r.read()
    except urllib.error.HTTPError as e:
        status, resp_headers, body = e.code, dict(e.headers), e.read()
    cache = Path(args.cache_dir)
    cache.mkdir(parents=True, exist_ok=True)
    stamp = f"{dt.datetime.now(dt.timezone.utc):%Y%m%dT%H%M%SZ}"
    (cache / f"users_{stamp}.json").write_bytes(body)
    meta = {
        "run_utc": now_utc(),
        "endpoint": API,
        "authenticated": bool(token),
        "ids_sent": ids,
        "http_status": status,
        "response_headers": {k: v for k, v in resp_headers.items() if k.lower() != "set-cookie"},
    }
    try:
        users = json.loads(body)
    except json.JSONDecodeError:
        users = None
    if isinstance(users, list):
        returned = {u.get("id"): u for u in users}
        meta["ids_not_returned"] = [i for i in ids if i.lower() not in returned]
        meta["order_preserved"] = [u.get("id") for u in users] == [
            i.lower() for i in ids if i.lower() in returned
        ]
        meta["per_user"] = {
            uid: {
                "top_level_keys": sorted(u.keys()),
                "disabled": u.get("disabled", "<absent>"),
                "tosViolation": u.get("tosViolation", "<absent>"),
                "has_createdAt": "createdAt" in u,
                "rapid_perf": (u.get("perfs") or {}).get("rapid", "<absent>"),
            }
            for uid, u in returned.items()
        }
    (cache / f"users_{stamp}.meta.json").write_text(json.dumps(meta, indent=2))
    print(json.dumps(meta, indent=2))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    d = sub.add_parser("dump", help="header check on the first N MB of a monthly dump")
    g = d.add_mutually_exclusive_group(required=True)
    g.add_argument("--month", help="YYYY-MM, e.g. 2026-10")
    g.add_argument("--pgn-file", help="local uncompressed PGN (offline test)")
    d.add_argument("--mb", type=int, default=20, help="compressed MB to read (default 20)")
    d.add_argument("--max-games", type=int, default=0, help="stop after this many games (0 = no cap)")
    d.add_argument("--out-dir", default="data/verify")
    d.set_defaults(func=cmd_dump)
    a = sub.add_parser("api", help="shape check of POST /api/users on a few ids")
    a.add_argument("--ids", default="thibault,maia1,zz-no-such-user-zz9")
    a.add_argument("--cache-dir", default="cache/api_verify")
    a.set_defaults(func=cmd_api)
    args = p.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
