#!/usr/bin/env python3
"""Stage: DESCRIBE (outcome-free, out-of-cohort games only): pick the engine node budget.

Runs the per-move analysis of tools/engine_ranks.py on a few out-of-cohort games
at several node budgets and compares each with a 4x-larger reference budget.
Reports, per budget:
  * seconds per position on this machine (single thread), and the projected
    CPU-hours for the Study 1 engine substudy (about 290k positions, plan §11);
  * stability: the share of informative positions where the played move gets
    the same rank (1..5 or outside the top 5) as at the reference budget, the
    share where the best move is the same, and the mean absolute difference in
    cp_loss.

What to do with the table is fixed in docs/engine_settings.md (keep 1,000,000
nodes unless the projected run time is impractical). Stability is a property of
the build and the positions, not of the machine; timing is the only
machine-dependent column.

Usage (games must be from outside the cohort, e.g. a 2026 month):
  python3 -I tools/engine_calibrate.py sample.pgn /path/to/stockfish \\
      --games 20 --workers 4 --out calibration.csv
  # writes calibration.csv (per position x budget) and calibration.md (table)
"""
import argparse
import csv
import multiprocessing as mp
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import chess  # noqa: E402
import chess.pgn  # noqa: E402

import engine_ranks as er  # noqa: E402

BUDGETS = [1_000_000]  # the chosen budget; add others with --budgets
REFERENCE = 4_000_000
SUBSTUDY_POSITIONS = 290_000  # plan §11 budget line


def positions(pgn_path, n_games):
    """Every position after the opening with more than one legal move, both sides."""
    out = []
    with open(pgn_path) as fh:
        for g in range(n_games):
            game = chess.pgn.read_game(fh)
            if game is None:
                break
            board = game.board()
            for ply, node in enumerate(game.mainline(), start=1):
                if ply > er.OPENING_PLIES and board.legal_moves.count() > 1:
                    out.append(dict(game=g + 1, ply=ply, fen=board.fen(),
                                    uci=node.move.uci()))
                board.push(node.move)
    return out


_ENGINE = None


def _init(engine_path):
    global _ENGINE
    _ENGINE = er.open_engine(engine_path)


def _work(task):
    pos, nodes = task
    t0 = time.perf_counter()
    res = er.analyse_position(_ENGINE, pos["fen"], pos["uci"], nodes)
    return dict(game=pos["game"], ply=pos["ply"], nodes=nodes,
                seconds=round(time.perf_counter() - t0, 4), rank=res["rank"],
                best=res["move_1"], cp_1=res["cp_1"], mate_1=res["mate_1"],
                cp_loss=res["cp_loss"], es_loss=res["es_loss"],
                nodes_searched=res["nodes_searched"])


def table(rows):
    import pandas as pd
    d = pd.DataFrame(rows)
    d["rank_cat"] = d["rank"].fillna(0).astype(int)  # 0 = outside the top 5
    ref = d[d["nodes"] == REFERENCE].set_index(["game", "ply"])
    informative = ref.index[ref["mate_1"].isna() & ref["cp_1"].abs().le(er.SATURATION_CP)]
    lines = ["| Nodes | Seconds per position | Projected CPU-hours (290k positions) "
             "| Same played-move rank as reference | Same best move | Mean abs. diff. in cp_loss |",
             "|---:|---:|---:|---:|---:|---:|"]
    for nodes, g in d.groupby("nodes"):
        g = g.set_index(["game", "ply"])
        sec = g["seconds"].mean()
        if nodes == REFERENCE:
            stab = ["(reference)"] * 3
        else:
            a, r = g.loc[informative], ref.loc[informative]
            stab = [f"{100 * (a['rank_cat'] == r['rank_cat']).mean():.1f}%",
                    f"{100 * (a['best'] == r['best']).mean():.1f}%",
                    f"{(a['cp_loss'] - r['cp_loss']).abs().mean():.1f} cp"]
        lines.append(f"| {nodes:,} | {sec:.2f} | {sec * SUBSTUDY_POSITIONS / 3600:,.0f} | "
                     + " | ".join(stab) + " |")
    return len(d[d["nodes"] == REFERENCE]), len(informative), "\n".join(lines)


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("pgn")
    p.add_argument("engine")
    p.add_argument("--games", type=int, default=20)
    p.add_argument("--budgets", default=",".join(str(b) for b in BUDGETS),
                   help="comma-separated node budgets (the reference is always 4,000,000)")
    p.add_argument("--workers", type=int, default=max(1, mp.cpu_count() - 1))
    p.add_argument("--out", default="calibration.csv")
    a = p.parse_args()
    budgets = sorted({int(x) for x in a.budgets.split(",")} | {REFERENCE})
    pos = positions(a.pgn, a.games)
    engine = er.engine_identity(a.engine)
    print(f"{len(pos)} positions from {a.games} game(s); {engine['id_name']} "
          f"(bench {engine['bench_nodes']}); budgets {budgets}", file=sys.stderr)
    tasks = [(x, n) for n in budgets for x in pos]
    with mp.Pool(a.workers, initializer=_init, initargs=(a.engine,)) as pool:
        rows = list(pool.imap(_work, tasks, chunksize=1))
    with open(a.out, "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    n, n_inf, tab = table(rows)
    md = Path(a.out).with_suffix(".md")
    md.write_text(
        f"# Engine node-budget calibration\n\n"
        f"Engine: {engine['id_name']}, bench {engine['bench_nodes']}, "
        f"sha256 `{engine['sha256'][:16]}…`. MultiPV {er.MULTIPV}, Threads {er.THREADS}, "
        f"Hash {er.HASH_MB} MB, hash cleared per position. {a.workers} worker(s) in parallel; "
        f"seconds are per position on one thread.\n\n"
        f"{n} positions after ply {er.OPENING_PLIES} from {a.games} game(s); stability columns "
        f"use the {n_inf} informative ones (|reference best eval| <= {er.SATURATION_CP} cp, "
        f"no mate).\n\n{tab}\n")
    print(tab)
    print(f"wrote {a.out} and {md}", file=sys.stderr)


if __name__ == "__main__":
    main()
