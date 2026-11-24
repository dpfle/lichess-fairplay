#!/usr/bin/env python3
"""Stage: WRANGLE (data processing, outcome-free): per-move engine features; --summarise is DESCRIBE.

Engine-rank analysis: where did each played move rank among Stockfish's top 5
moves, and how far was it, in evaluation, from the best move?

Account-agnostic. The focal player is given on the command line; nothing about
any particular account is built in. Both sides of every game are analysed, so
the focal player's opponents in the same games serve as a comparison group.

Engine settings (Study 1 plan, §11 as amended 2026-11-24 in §15.2):
  * fixed node budget per position (--nodes), not depth or time. Nodes track
    search effort the way time does, but the result does not depend on the
    machine: the same build, settings and position give the same search.
  * MultiPV = 5: the most lines the Lichess analysis board can show.
  * Threads = 1 and a fixed Hash (64 MB): both change the search, so both are fixed.
  * hash and search history cleared before every position (ucinewgame), so each
    row is a function of (position, build, settings) only. It does not depend on
    the worker count or on the order in which positions are searched.
  * the build is identified in the manifest: engine id string, SHA-256 of the
    binary, and the node count printed by `<engine> bench`.

Per move it records:
  rank            1..5 = position of the played move among the 5 lines;
                  empty (NA) = outside the top 5 (in_top5 = 0)
  cp_1..cp_5      eval of each line, mover's point of view, in centipawns
                  (empty when that line is a mate score)
  mate_1..mate_5  signed moves to mate for that line (+ = mover mates), else empty
  played_cp, played_mate   the same for the played move
  cp_loss         eval distance from the best move, in centipawns (see below)
  es_loss         the same distance in expected-score units (see below)
  accuracy        Lichess's per-move accuracy formula applied to 100 * es_loss

Both distances use Lichess's eval conventions (scalachess eval.scala): a
centipawn eval is clipped to [-1000, 1000] and a mate score counts as +-1000.
Expected score is W(c) = 1 / (1 + exp(-0.00368208 c)), Lichess's win-percent
curve divided by 100. cp_loss = c_best - c_played and es_loss = W(c_best) -
W(c_played). For a move outside the top 5, the played move is searched on its
own (searchmoves, same node budget) and its distance is floored at the distance
of line 5, because the main search ranked it below line 5.

Requires: python3 -m pip install chess pandas   (tested: chess 1.11.2, pandas 2.x)

Usage:
  python3 -I tools/engine_ranks.py games.pgn PLAYER /path/to/stockfish \\
      --nodes 1000000 --workers 4 --out ranks.csv
  # writes ranks.csv and ranks.manifest.json
Then:
  python3 -I tools/engine_ranks.py --summarise ranks.csv --phase-breaks 10,20

PLAYER is matched case-insensitively against the White/Black headers (Lichess
usernames are case-insensitive). Games in which PLAYER does not appear are
skipped with a warning. --phase-breaks gives the last game number of each
phase; the default 10,20 matches windows E (games 1..K) and L (K+1..N) of the
Study 1 plan with K=10, N=20, plus a final open-ended phase.

The default budget, 1,000,000 nodes, is what Lichess's own server analysis
spends per move on a requested game analysis. Before the substudy run,
tools/engine_calibrate.py checks time per position and stability on a few
out-of-cohort games (see docs/engine_settings.md).
"""
import argparse
import csv
import datetime as dt
import hashlib
import json
import math
import multiprocessing as mp
import platform
import re
import subprocess
import sys
from pathlib import Path

import chess
import chess.engine
import chess.pgn

MULTIPV = 5
HASH_MB = 64
THREADS = 1
DEFAULT_NODES = 1_000_000  # Lichess server analysis budget per move (docs/engine_settings.md)

CP_CEILING = 1000           # Lichess Cp.CEILING: clip for cp, value of a mate
ES_MULTIPLIER = 0.00368208  # Lichess winningChances multiplier (lila PR 11148)

OPENING_PLIES = 10          # plan §11: first 10 plies skipped in summaries
SATURATION_CP = 300         # plan §11: positions with |best eval| > 300 cp skipped


# ---------------------------------------------------------------- evals ----

def split_score(score):
    """chess.engine.Score (already from the mover's POV) -> (cp or None, mate or None)."""
    if score.is_mate():
        return None, score.mate()
    return score.score(), None


def clipped_cp(cp, mate):
    """Lichess convention: cp clipped to +-1000; a mate counts as +-1000."""
    if mate is not None:
        return CP_CEILING if mate > 0 else -CP_CEILING
    return max(-CP_CEILING, min(CP_CEILING, cp))


def expected_score(c):
    """Expected score (0..1) of the mover at clipped eval c, Lichess's curve."""
    return 1.0 / (1.0 + math.exp(-ES_MULTIPLIER * c))


def move_accuracy(es_loss):
    """Lichess per-move accuracy (AccuracyPercent.scala) from the drop in expected score."""
    if es_loss <= 0:
        return 100.0
    raw = 103.1668100711649 * math.exp(-0.04354415386753951 * 100 * es_loss) - 3.166924740191411
    return max(0.0, min(100.0, raw + 1))


def eval_distance(c_best, c_played, c_floor=None):
    """(cp_loss, es_loss) from clipped evals; optional floor from line 5."""
    cp_loss = max(0, c_best - c_played)
    es_loss = max(0.0, expected_score(c_best) - expected_score(c_played))
    if c_floor is not None:
        cp_loss = max(cp_loss, c_best - c_floor)
        es_loss = max(es_loss, expected_score(c_best) - expected_score(c_floor))
    return cp_loss, es_loss


# ------------------------------------------------------------- analysis ----

def analyse_position(engine, fen, played_uci, nodes):
    """Rank of the played move among the top MULTIPV lines, line evals, distance."""
    board = chess.Board(fen)
    mover = board.turn
    played = chess.Move.from_uci(played_uci)
    limit = chess.engine.Limit(nodes=nodes)
    # new `game` object -> python-chess sends ucinewgame -> Stockfish clears hash and history
    infos = engine.analyse(board, limit, multipv=MULTIPV, game=object())
    lines = [(i["pv"][0], *split_score(i["score"].pov(mover))) for i in infos if i.get("pv")]
    out = {"nodes_searched": infos[0].get("nodes"), "n_lines": len(lines)}
    for k in range(1, MULTIPV + 1):
        mv, cp, mate = lines[k - 1] if k <= len(lines) else (None, None, None)
        out[f"move_{k}"] = None if mv is None else mv.uci()
        out[f"cp_{k}"], out[f"mate_{k}"] = cp, mate
    clipped = [clipped_cp(cp, mate) for _, cp, mate in lines]
    c_best = clipped[0]

    rank = next((k for k, (mv, _, _) in enumerate(lines, start=1) if mv == played), None)
    if rank is not None:
        played_cp, played_mate = lines[rank - 1][1], lines[rank - 1][2]
        cp_loss, es_loss = eval_distance(c_best, clipped[rank - 1])
    else:
        # outside the top 5: search the played move on its own, same budget, fresh hash
        info = engine.analyse(board, limit, root_moves=[played], game=object())
        played_cp, played_mate = split_score(info["score"].pov(mover))
        cp_loss, es_loss = eval_distance(c_best, clipped_cp(played_cp, played_mate),
                                         c_floor=clipped[-1])
    out.update(
        rank=rank,
        in_top5=int(rank is not None),
        best_move=board.san(lines[0][0]),
        played_cp=played_cp,
        played_mate=played_mate,
        cp_loss=cp_loss,
        es_loss=round(es_loss, 6),
        accuracy=round(move_accuracy(es_loss), 3),
        gap_1_2=None if len(clipped) < 2 else c_best - clipped[1],
        n_within_50cp_of_best=sum(1 for c in clipped if c_best - c <= 50),
    )
    return out


def forced_move_row():
    """Only one legal move: no search; rank 1, zero distance, evals empty."""
    row = {"nodes_searched": 0, "n_lines": 1}
    for k in range(1, MULTIPV + 1):
        row[f"move_{k}"] = row[f"cp_{k}"] = row[f"mate_{k}"] = None
    row.update(rank=1, in_top5=1, best_move=None, played_cp=None, played_mate=None,
               cp_loss=0, es_loss=0.0, accuracy=100.0, gap_1_2=None, n_within_50cp_of_best=1)
    return row


def positions_from_pgn(pgn_path, player):
    target = player.lower()
    out, skipped = [], 0
    with open(pgn_path) as fh:
        while True:
            game = chess.pgn.read_game(fh)
            if game is None:
                break
            h = game.headers
            white, black = h.get("White", ""), h.get("Black", "")
            if white.lower() == target:
                focal_color = chess.WHITE
            elif black.lower() == target:
                focal_color = chess.BLACK
            else:
                skipped += 1
                continue
            board = game.board()
            for ply, node in enumerate(game.mainline(), start=1):
                mover = board.turn
                out.append(dict(
                    game_id=h["GameId"], start_utc=f'{h["UTCDate"]} {h["UTCTime"]}',
                    ply=ply, move_no=(ply + 1) // 2,
                    color="w" if mover == chess.WHITE else "b",
                    player=white if mover == chess.WHITE else black,
                    is_focal=int(mover == focal_color),
                    san=board.san(node.move), uci=node.move.uci(),
                    n_legal=board.legal_moves.count(),
                    fen=board.fen(),
                ))
                board.push(node.move)
    if skipped:
        print(f"warning: skipped {skipped} game(s) without the focal player",
              file=sys.stderr)
    return out


# -------------------------------------------------------------- workers ----

_ENGINE = None
_NODES = None


def open_engine(engine_path):
    eng = chess.engine.SimpleEngine.popen_uci(engine_path)
    eng.configure({"Threads": THREADS, "Hash": HASH_MB})
    return eng


def _init(engine_path, nodes):
    global _ENGINE, _NODES
    _ENGINE = open_engine(engine_path)
    _NODES = nodes


def _work(pos):
    if pos["n_legal"] == 1:
        res = {**forced_move_row(), "best_move": pos["san"]}
    else:
        res = analyse_position(_ENGINE, pos["fen"], pos["uci"], _NODES)
    return {**pos, **res}


# ------------------------------------------------------------- manifest ----

def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def engine_identity(engine_path):
    """Engine id string, binary hash and `bench` node count (the build signature)."""
    eng = open_engine(engine_path)
    name = eng.id.get("name", "?")
    eng.quit()
    bench = subprocess.run([engine_path, "bench"], capture_output=True, text=True)
    m = re.search(r"Nodes searched\s*:\s*(\d+)", bench.stdout + bench.stderr)
    return {"id_name": name,
            "path": str(Path(engine_path).resolve()),
            "sha256": sha256(Path(engine_path).resolve()),
            "bench_nodes": int(m.group(1)) if m else None}


def git_commit():
    try:
        return subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True,
                              cwd=Path(__file__).parent).stdout.strip() or None
    except OSError:
        return None


def write_manifest(path, args, engine, n_positions):
    manifest = {
        "script": "tools/engine_ranks.py",
        "git_commit": git_commit(),
        "run_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
        "input_pgn": {"path": str(Path(args.pgn).resolve()), "sha256": sha256(args.pgn)},
        "n_positions": n_positions,
        "engine": engine,
        "settings": {"nodes": args.nodes, "multipv": MULTIPV, "threads": THREADS,
                     "hash_mb": HASH_MB, "clear_hash": "every position (ucinewgame)",
                     "cp_ceiling": CP_CEILING, "es_multiplier": ES_MULTIPLIER},
        "versions": {"python": platform.python_version(), "python_chess": chess.__version__},
        "workers": args.workers,
    }
    Path(path).write_text(json.dumps(manifest, indent=2) + "\n")


def run(args):
    positions = positions_from_pgn(args.pgn, args.player)
    if not positions:
        sys.exit("no positions: the focal player appears in no game of the PGN")
    engine = engine_identity(args.engine)
    print(f"{len(positions)} positions; {engine['id_name']} (bench {engine['bench_nodes']}); "
          f"nodes {args.nodes:,}, MultiPV {MULTIPV}, {args.workers} worker(s)",
          file=sys.stderr)
    with mp.Pool(args.workers, initializer=_init,
                 initargs=(args.engine, args.nodes)) as pool:
        rows = []
        for i, r in enumerate(pool.imap(_work, positions, chunksize=1), start=1):
            rows.append({**r, "engine": engine["id_name"], "nodes": args.nodes,
                         "multipv": MULTIPV, "threads": THREADS, "hash_mb": HASH_MB})
            if i % 25 == 0:
                print(f"  {i}/{len(positions)}", file=sys.stderr)
    with open(args.out, "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    manifest = Path(args.out).with_suffix(".manifest.json")
    write_manifest(manifest, args, engine, len(positions))
    print(f"wrote {args.out} and {manifest}", file=sys.stderr)


# ------------------------------------------------------------ summarise ----

def phase_labels(breaks):
    """[10, 20] -> bins (0,10], (10,20], (20,inf) with labels 'games 1-10', ..."""
    edges = [0, *breaks, float("inf")]
    labels = [f"games {lo + 1}-{hi}" for lo, hi in zip(edges[:-2], edges[1:-1])]
    labels.append(f"games {breaks[-1] + 1}+")
    return edges, labels


def summarise(csv_path, breaks):
    import pandas as pd
    d = pd.read_csv(csv_path)
    d["who"] = d["is_focal"].map({1: "focal", 0: "opponents"})
    order = sorted(d[["start_utc", "game_id"]].drop_duplicates().itertuples(index=False))
    seq = {g: i + 1 for i, (_, g) in enumerate(order)}
    d["game_seq"] = d["game_id"].map(seq)
    best_clipped = d["cp_1"].where(d["mate_1"].isna(), CP_CEILING)
    d["informative"] = ((d["ply"] > OPENING_PLIES) & (d["n_legal"] > 1)
                        & best_clipped.abs().le(SATURATION_CP))
    # "only-move" positions: the best move is >= 100 cp better than the 2nd best
    d["only_move"] = d["informative"] & d["gap_1_2"].ge(100)

    def agg(g):
        n = len(g)
        r = g["rank"]
        return pd.Series(dict(
            n=n,
            top1_pct=round(100 * (r == 1).mean(), 1) if n else None,
            top3_pct=round(100 * (r <= 3).mean(), 1) if n else None,
            top5_pct=round(100 * g["in_top5"].mean(), 1) if n else None,
            acpl=round(g["cp_loss"].mean(), 1) if n else None,
            mean_es_loss=round(g["es_loss"].mean(), 4) if n else None,
            accuracy=round(g["accuracy"].mean(), 1) if n else None,
        ))

    print(f"Engine: {d['engine'].iloc[0]} | nodes {d['nodes'].iloc[0]:,} | "
          f"MultiPV {d['multipv'].iloc[0]} | Threads {d['threads'].iloc[0]} | "
          f"Hash {d['hash_mb'].iloc[0]} MB")
    print(f"Informative = ply > {OPENING_PLIES}, >1 legal move, |best eval| <= "
          f"{SATURATION_CP} cp. ACPL and es_loss use evals clipped at +-{CP_CEILING} cp\n")
    edges, labels = phase_labels(breaks)
    d["phase"] = pd.cut(d["game_seq"], edges, labels=labels)
    inf = d[d["informative"]]
    print("Per game (informative positions):")
    print(inf.groupby(["game_seq", "game_id", "who"]).apply(agg, include_groups=False)
             .to_string())
    print("\nPooled by phase:")
    print(inf.groupby(["phase", "who"], observed=True).apply(agg, include_groups=False)
             .to_string())
    om = d[d["only_move"]]
    print("\nOnly-move positions (best move >= 100 cp better than 2nd):")
    if om.empty:
        print("  (none)")
    else:
        print(om.groupby(["phase", "who"], observed=True).apply(agg, include_groups=False)
                .to_string())
    # longest run of consecutive top-1 moves per game (focal player), all plies
    print("\nLongest run of consecutive top-1 moves (focal player, opening included):")
    focal = d[d["is_focal"] == 1].sort_values(["game_seq", "ply"])
    for gid, g in focal.groupby("game_id", sort=False):
        best = run = 0
        for r in g["rank"]:
            run = run + 1 if r == 1 else 0
            best = max(best, run)
        print(f"  game {seq[gid]:>2} {gid}: {best} of {len(g)}")


def parse_breaks(s):
    try:
        b = [int(x) for x in s.split(",") if x.strip()]
    except ValueError:
        raise argparse.ArgumentTypeError("phase breaks must be integers, e.g. 10,20")
    if not b or any(x <= 0 for x in b) or b != sorted(set(b)):
        raise argparse.ArgumentTypeError("phase breaks must be increasing positive integers")
    return b


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("pgn", nargs="?")
    p.add_argument("player", nargs="?", help="focal player's username")
    p.add_argument("engine", nargs="?")
    p.add_argument("--nodes", type=int, default=DEFAULT_NODES,
                   help=f"node budget per position (default {DEFAULT_NODES:,})")
    p.add_argument("--workers", type=int, default=max(1, mp.cpu_count() - 1))
    p.add_argument("--out", default="ranks.csv")
    p.add_argument("--summarise", metavar="RANKS_CSV")
    p.add_argument("--phase-breaks", type=parse_breaks, default=[10, 20],
                   help="last game number of each phase (default: 10,20)")
    a = p.parse_args()
    if a.summarise:
        summarise(a.summarise, a.phase_breaks)
    else:
        if not (a.pgn and a.player and a.engine):
            p.error("pgn, player and engine are required")
        run(a)


if __name__ == "__main__":
    main()
