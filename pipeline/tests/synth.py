"""Synthetic Lichess-format PGN for tests and benchmarks. NOT real data.

Two generators:

* ``write_bench_pgn``: many independent games with realistic header layout and
  movetext length (clock comments on every ply, ~6% with evals), for timing the
  extractor.

* ``simulate``: a small multi-month world with known ground truth (which
  accounts are truly new, which start with blitz, dormant players, BOTs,
  missing RatingDiff, aborted games, out-of-order batches), for end-to-end tests
  of the cohort and exposure stages.

Header tag order and formats follow the exporter (docs/data_facts.md §1.3).
"""
from __future__ import annotations

import dataclasses
import datetime as dt
import random
from pathlib import Path

from fairplay import glicko2

SAN = ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7", "Re1", "b5",
       "Bb3", "d6", "c3", "O-O", "h3", "Nb8", "d4", "Nbd7", "Qxd4", "Rxe8+", "Kh1", "g6"]

PERF_TC = {
    "Bullet": ["60+0", "120+1"],
    "Blitz": ["180+0", "180+2", "300+0", "300+3"],
    "Rapid": ["600+0", "600+5", "900+10"],
    "Classical": ["1800+0", "1800+20"],
}


def movetext(rng: random.Random, plies: int, result: str, with_eval: bool) -> str:
    out = []
    for p in range(plies):
        n = p // 2 + 1
        mv = rng.choice(SAN)
        com = f"[%eval {rng.uniform(-2, 2):.2f}] [%clk 0:0{rng.randint(0, 9)}:{rng.randint(10, 59)}]" if with_eval \
            else f"[%clk 0:0{rng.randint(0, 9)}:{rng.randint(10, 59)}]"
        out.append(f"{n}. {mv} {{ {com} }}" if p % 2 == 0 else f"{n}... {mv} {{ {com} }}")
    out.append(result)
    return " ".join(out)


def pgn_game(g: dict) -> str:
    """Format one game dict as a Lichess-dump PGN record (tags, blank, movetext, blank)."""
    order = ["Event", "Site", "Date", "Round", "White", "Black", "Result", "UTCDate", "UTCTime",
             "WhiteElo", "BlackElo", "WhiteRatingDiff", "BlackRatingDiff", "WhiteTitle", "BlackTitle",
             "ECO", "Opening", "TimeControl", "Termination"]
    lines = [f'[{k} "{g[k]}"]' for k in order if g.get(k) is not None]
    return "\n".join(lines) + "\n\n" + g["_moves"] + "\n\n"


def write_bench_pgn(path: Path, n_games: int, seed: int = 1) -> None:
    rng = random.Random(seed)
    mix = [("Blitz", 0.45), ("Bullet", 0.35), ("Rapid", 0.17), ("Classical", 0.03)]
    t0 = dt.datetime(2026, 10, 1)
    with open(path, "w") as f:
        for i in range(n_games):
            perf = rng.choices([m[0] for m in mix], [m[1] for m in mix])[0]
            ts = t0 + dt.timedelta(seconds=i // 3)
            res = rng.choice(["1-0", "0-1", "1/2-1/2"])
            plies = max(2, int(rng.gauss(75, 30)))
            ev = f"Rated {perf} game" if rng.random() < 0.85 else \
                f"Rated {perf} tournament https://lichess.org/tournament/{rng.getrandbits(32):08x}"
            g = {
                "Event": ev, "Site": f"https://lichess.org/{rng.getrandbits(40):010x}"[:28],
                "Date": ts.strftime("%Y.%m.%d"), "Round": "-",
                "White": f"Player_{rng.randint(1, 5_000_000)}", "Black": f"player-{rng.randint(1, 5_000_000)}",
                "Result": res, "UTCDate": ts.strftime("%Y.%m.%d"), "UTCTime": ts.strftime("%H:%M:%S"),
                "WhiteElo": str(rng.randint(800, 2600)), "BlackElo": str(rng.randint(800, 2600)),
                "WhiteRatingDiff": f"{rng.randint(-12, 12):+d}", "BlackRatingDiff": f"{rng.randint(-12, 12):+d}",
                "ECO": "C65", "Opening": "Ruy Lopez: Berlin Defense",
                "TimeControl": rng.choice(PERF_TC[perf]),
                "Termination": rng.choice(["Normal", "Normal", "Time forfeit"]),
                "_moves": movetext(rng, plies, res, rng.random() < 0.06),
            }
            f.write(pgn_game(g))


# --------------------------------------------------------------------------- #
# Small world with ground truth


@dataclasses.dataclass
class Player:
    id: str
    skill: float
    kind: str                    # established | new | new_blitz_first | dormant_blitz | dormant_1500 | bot | engine | sandbagger
    ratings: dict = dataclasses.field(default_factory=dict)   # perf -> [rating, rd, vol]
    title: str | None = None
    busy_until: dt.datetime = dt.datetime(2000, 1, 1)

    def perf(self, p):
        if p not in self.ratings:
            self.ratings[p] = [1500.0, 500.0, 0.09]
        return self.ratings[p]


def _month_start(m: str) -> dt.datetime:
    y, mo = map(int, m.split("-"))
    return dt.datetime(y, mo, 1)


def _add_months(m: str, k: int) -> str:
    y, mo = map(int, m.split("-"))
    i = y * 12 + mo - 1 + k
    return f"{i // 12:04d}-{i % 12 + 1:02d}"


def simulate(cohort_month: str = "2025-03", lookback: int = 1, followup: int = 2,
             n_established: int = 400, n_new: int = 300, seed: int = 7,
             p_missing_diff: float = 0.004, p_aborted: float = 0.004):
    """Return (games_by_month, truth). games are header dicts incl. '_moves'."""
    rng = random.Random(seed)
    months = [_add_months(cohort_month, k) for k in range(-lookback, followup + 1)]
    start, end = _month_start(months[0]), _month_start(_add_months(months[-1], 1))
    m_start, m_end = _month_start(cohort_month), _month_start(_add_months(cohort_month, 1))

    players: list[Player] = []
    for i in range(n_established):
        p = Player(f"Est{i}", rng.gauss(1500, 350), "established")
        for perf in PERF_TC:
            p.ratings[perf] = [p.skill + rng.gauss(0, 60), rng.uniform(50, 90), 0.06]
        players.append(p)
    bot = Player("SomeBot", 2000, "bot", title="BOT")
    bot.ratings = {perf: [2000.0, 60.0, 0.06] for perf in PERF_TC}
    players.append(bot)

    newbies = []
    kinds = (["new"] * 80 + ["new_blitz_first"] * 8 + ["dormant_blitz"] * 4 + ["dormant_1500"] * 3
             + ["engine"] * 3 + ["sandbagger"] * 2)
    for i in range(n_new):
        kind = rng.choice(kinds)
        skill = 2700 if kind == "engine" else rng.gauss(1300, 300)
        p = Player(f"New_{i}{'xY'[i % 2]}", skill, kind)
        if kind == "dormant_1500":     # established rapid 1500 (low RD), absent in lookback
            p.ratings["Rapid"] = [1500.0, 60.0, 0.06]
        newbies.append(p)
    players += newbies

    games = []

    def play(a: Player, b: Player, perf: str, ts: dt.datetime, event=None, force=None, short=False,
             noshow=False):
        tc = rng.choice(PERF_TC[perf])
        ra, rb = a.perf(perf), b.perf(perf)
        pa = glicko2.expected_score_elo(a.skill, b.skill)
        u = rng.random()
        s = force if force is not None else (1.0 if u < pa * 0.92 else (0.5 if u < pa * 0.92 + 0.08 else 0.0))
        aborted = rng.random() < p_aborted and not noshow
        res = "*" if aborted else {1.0: "1-0", 0.5: "1/2-1/2", 0.0: "0-1"}[s]
        g = {
            "Event": event or f"Rated {perf} game",
            "Site": f"https://lichess.org/{rng.getrandbits(48):012x}"[:28],
            "Date": ts.strftime("%Y.%m.%d"), "Round": "-",
            "White": a.id, "Black": b.id, "Result": res,
            "UTCDate": ts.strftime("%Y.%m.%d"), "UTCTime": ts.strftime("%H:%M:%S"),
            "WhiteElo": str(round(ra[0])), "BlackElo": str(round(rb[0])),
            "WhiteTitle": a.title, "BlackTitle": b.title,
            "ECO": "C65", "Opening": "Ruy Lopez", "TimeControl": tc,
            "Termination": "Unterminated" if aborted else rng.choice(["Normal", "Normal", "Time forfeit"]),
        }
        plies = 0 if noshow else (rng.randint(4, 9) if short else max(2, int(rng.gauss(70, 25))))
        if noshow:
            g["Termination"] = "Time forfeit"
        if not aborted and not noshow and rng.random() >= p_missing_diff:
            na = glicko2.update(ra[0], ra[1], ra[2], rb[0], rb[1], s)
            nb = glicko2.update(rb[0], rb[1], rb[2], ra[0], ra[1], 1 - s)
            g["WhiteRatingDiff"] = f"{round(na[0]) - round(ra[0]):+d}"
            g["BlackRatingDiff"] = f"{round(nb[0]) - round(rb[0]):+d}"
            ra[:] = list(na)
            rb[:] = list(nb)
        g["_moves"] = movetext(rng, plies, res, False)
        g["_ts"] = ts
        games.append(g)

    def opponent_for(p: Player, perf: str):
        r = p.perf(perf)[0]
        pool = [q for q in players if q.kind == "established"]
        return min(rng.sample(pool, 25), key=lambda q: abs(q.perf(perf)[0] - r + rng.gauss(0, 100)))

    # background traffic among established players across all months
    t = start
    while t < end:
        a, b = rng.sample([q for q in players if q.kind == "established"], 2)
        play(a, b, rng.choice(list(PERF_TC)), t)
        t += dt.timedelta(minutes=rng.expovariate(1 / 25))
    # dormant blitz players play blitz in the lookback window
    for p in newbies:
        if p.kind == "dormant_blitz":
            for _ in range(3):
                play(p, opponent_for(p, "Blitz"), "Blitz", start + dt.timedelta(hours=rng.uniform(1, 500)))
    # newbies: first activity somewhere in the cohort month
    for p in newbies:
        t = m_start + dt.timedelta(seconds=rng.uniform(0, (m_end - m_start).total_seconds() - 3600))
        n_rapid = rng.choice([3, 8, 12, 18, 22, 25, 30, 40, 60])
        if p.kind == "new_blitz_first":
            play(p, opponent_for(p, "Blitz"), "Blitz", t)
            t += dt.timedelta(minutes=10)
        if p.kind == "new" and rng.random() < 0.15:     # Swiss no-show forfeit as first rapid game
            play(p, opponent_for(p, "Rapid"), "Rapid", t, force=0.0, noshow=True,
                          event="Rapid swiss https://lichess.org/swiss/S0001")
            t += dt.timedelta(minutes=20)
        for j in range(n_rapid):
            if t >= end:
                break
            ev = None
            if rng.random() < 0.1:
                ev = f"Rated Rapid tournament https://lichess.org/tournament/T{rng.randint(1, 99):04d}"
            if j == 4 and p.kind == "new":
                play(p, bot, "Rapid", t)        # one BOT game: must not count
                t += dt.timedelta(minutes=30)
            force = 0.0 if (p.kind == "sandbagger" and j < 5) else None
            play(p, opponent_for(p, "Rapid"), "Rapid", t, event=ev, force=force, short=force is not None)
            if rng.random() < 0.3:
                t += dt.timedelta(minutes=rng.uniform(25, 60))
                play(p, opponent_for(p, "Blitz"), "Blitz", t)
            t += dt.timedelta(minutes=rng.uniform(25, 60)) if rng.random() < 0.7 else dt.timedelta(days=rng.uniform(0.3, 3))

    # write order: sorted by creation time, then batches of 64 written out of order
    games.sort(key=lambda g: g["_ts"])
    by_month: dict[str, list] = {m: [] for m in months}
    for g in games:
        m = g["_ts"].strftime("%Y-%m")
        if m in by_month:
            by_month[m].append(g)
    for m, gl in by_month.items():
        batches = [gl[i:i + 64] for i in range(0, len(gl), 64)]
        for i in range(0, len(batches) - 1, 3):
            batches[i], batches[i + 1] = batches[i + 1], batches[i]
        by_month[m] = [g for bt in batches for g in bt]
    truth = {p.id.lower(): p.kind for p in newbies}
    return by_month, truth


def write_months(by_month: dict, out_dir: Path, compress: bool = True) -> dict:
    """Write one lichess_db_standard_rated_YYYY-MM.pgn[.zst] per month; return paths."""
    import subprocess
    out_dir.mkdir(parents=True, exist_ok=True)
    paths = {}
    for m, gl in by_month.items():
        pgn = out_dir / f"lichess_db_standard_rated_{m}.pgn"
        with open(pgn, "w") as f:
            for g in gl:
                f.write(pgn_game(g))
        if compress:
            subprocess.run(["zstd", "-q", "-f", "--rm", str(pgn)], check=True)
            paths[m] = pgn.with_suffix(".pgn.zst")
        else:
            paths[m] = pgn
    return paths
