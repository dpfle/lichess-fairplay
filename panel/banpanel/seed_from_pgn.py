"""Stage: WRANGLE (data processing, outcome-free).

Stopgap seed builder: candidate new rapid accounts from one PGN dump month.

Reads PGN (or only its header lines) on stdin and writes a CSV of players whose
rated rapid game shows the signature of a brand-new rapid rating: Elo exactly
1500 and |RatingDiff| >= --min-diff (a fresh Glicko-2 rating with RD near 500
moves by roughly 150-250 points in its first game; an established 1500 moves
by about 5-20). This finds first *rapid* games, not first games on the site, so
the panel's first pull should be filtered on the API's createdAt (stored in
every snapshot) to keep true new accounts. Replace this with the Study 1 cohort
code once it exists.

Usage (stream; never decompress to disk). The grep prefilter keeps only the
header lines this script needs and makes it several times faster:

  zstdcat lichess_db_standard_rated_2026-10.pgn.zst \
    | grep -E '^\\[(Event|White|Black|WhiteElo|BlackElo|WhiteRatingDiff|BlackRatingDiff|WhiteTitle|BlackTitle|TimeControl|UTCDate|UTCTime) ' \
    | python -m banpanel.seed_from_pgn > data/panel/seed/candidates_2026-10.csv

Rapid = estimated duration base + 40 * increment in [480, 1499] seconds
(scalachess Speed.Rapid). BOT accounts are skipped.
"""

from __future__ import annotations

import argparse
import csv
import re
import sys

TAG = re.compile(r'^\[(\w+) "(.*)"\]\s*$')


def is_rapid(tc: str) -> bool:
    if not tc or tc == "-" or "+" not in tc:
        return False
    base, inc = tc.split("+", 1)
    try:
        est = int(base) + 40 * int(inc)
    except ValueError:
        return False
    return 480 <= est <= 1499


def candidates(lines, min_diff: int = 100):
    """Yield (username, utc, elo, diff) for each new-rapid-rating signature."""
    g: dict[str, str] = {}

    def emit(g):
        if not g.get("Event", "").startswith("Rated") or not is_rapid(g.get("TimeControl", "")):
            return
        utc = f"{g.get('UTCDate', '')} {g.get('UTCTime', '')}".strip()
        for side in ("White", "Black"):
            if g.get(f"{side}Title") == "BOT":
                continue
            try:
                elo = int(g.get(f"{side}Elo", ""))
                diff = int(g.get(f"{side}RatingDiff", ""))
            except ValueError:
                continue
            if elo == 1500 and abs(diff) >= min_diff and g.get(side):
                yield g[side], utc, elo, diff

    for line in lines:
        m = TAG.match(line)
        if not m:
            continue
        key, val = m.groups()
        if key == "Event" and g:
            yield from emit(g)
            g = {}
        g[key] = val
    if g:
        yield from emit(g)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--min-diff", type=int, default=100)
    args = ap.parse_args(argv)
    first: dict[str, tuple[str, int, int, str]] = {}
    for name, utc, elo, diff in candidates(sys.stdin, args.min_diff):
        k = name.lower()
        if k not in first or utc < first[k][0]:
            first[k] = (utc, elo, diff, name)
    w = csv.writer(sys.stdout)
    w.writerow(["username", "first_new_rapid_game_utc", "elo", "rating_diff"])
    for k in sorted(first):
        utc, elo, diff, name = first[k]
        w.writerow([name, utc, elo, diff])
    print(f"{len(first)} candidate accounts", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
