#!/usr/bin/env python3
"""Stage: WRANGLE (data processing, outcome-free): per-move engine features; --summarise is DESCRIBE.

Engine-rank analysis: where did each played move rank in Stockfish's MultiPV list?

Account-agnostic. The focal player is given on the command line; nothing about
any particular account is built in. Both sides of every game are analysed, so
the focal player's opponents in the same games serve as a comparison group.

Reproducibility choices (all recorded in the output):
  * fixed depth, not time  -> results don't depend on CPU speed
  * Threads = 1            -> single-threaded search is deterministic
  * transposition table cleared before every position (ucinewgame)
  * Hash = 512 MB, MultiPV = 5 by default
  * engine identity is written to every row; verify the build with
    `stockfish bench` (official sf_19 prints "Nodes searched  : 2497913")

Requires: python3 -m pip install chess pandas

Usage:
  python3 -I tools/engine_ranks.py games.pgn PLAYER /path/to/stockfish \
      --depth 20 --multipv 5 --workers 4 --out ranks.csv
Then:
  python3 -I tools/engine_ranks.py --summarise ranks.csv --phase-breaks 10,20

PLAYER is matched case-insensitively against the White/Black headers (Lichess
usernames are case-insensitive). Games in which PLAYER does not appear are
skipped with a warning. --phase-breaks gives the last game number of each
phase; the default 10,20 matches windows E (games 1..K) and L (K+1..N) of the
Study 1 plan with K=10, N=20, plus a final open-ended phase.
"""
import argparse
import csv
import multiprocessing as mp
import sys

import chess
import chess.engine
import chess.pgn

MATE_CP = 10000
OPENING_PLIES = 10
SATURATION_CP = 300


def score_cp(pov_score, mover):
    """Score from the mover's point of view, mates mapped to +/-MATE_CP."""
    s = pov_score.pov(mover)
    if s.is_mate():
        m = s.mate()
        return MATE_CP - abs(m) if m > 0 else -MATE_CP + abs(m)
    return s.score()


def analyse_position(engine, fen, played_uci, depth, multipv):
    """Return rank of the played move (1..multipv, or None if outside) plus scores."""
    board = chess.Board(fen)
    mover = board.turn
    played = chess.Move.from_uci(played_uci)
    limit = chess.engine.Limit(depth=depth)
    # new `game` object -> python-chess sends ucinewgame -> Stockfish clears its TT
    infos = engine.analyse(board, limit, multipv=multipv, game=object())
    lines = [(i["pv"][0], score_cp(i["score"], mover)) for i in infos if i.get("pv")]
    best_cp = lines[0][1]
    second_cp = lines[1][1] if len(lines) > 1 else None
    rank, played_cp = None, None
    for k, (mv, cp) in enumerate(lines, start=1):
        if mv == played:
            rank, played_cp = k, cp
            break
    if rank is None:
        # score the played move on its own, same depth, fresh TT
        info = engine.analyse(board, limit, root_moves=[played], game=object())
        played_cp = score_cp(info["score"], mover)
    n_within_50 = sum(1 for _, cp in lines if best_cp - cp <= 50)
    return dict(
        rank=rank,
        best_move=board.san(lines[0][0]),
        best_cp=best_cp,
        second_cp=second_cp,
        gap_1_2=None if second_cp is None else best_cp - second_cp,
        played_cp=played_cp,
        cp_loss=max(0, best_cp - played_cp),
        n_lines=len(lines),
        n_within_50cp_of_best=n_within_50,
    )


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


_ENGINE = None
_CFG = None


def _init(engine_path, hash_mb, depth, multipv):
    global _ENGINE, _CFG
    _ENGINE = chess.engine.SimpleEngine.popen_uci(engine_path)
    _ENGINE.configure({"Threads": 1, "Hash": hash_mb})
    _CFG = (depth, multipv, _ENGINE.id.get("name", "?"))


def _work(pos):
    depth, multipv, name = _CFG
    if pos["n_legal"] == 1:
        res = dict(rank=1, best_move=pos["san"], best_cp=None, second_cp=None,
                   gap_1_2=None, played_cp=None, cp_loss=0, n_lines=1,
                   n_within_50cp_of_best=1)
    else:
        res = analyse_position(_ENGINE, pos["fen"], pos["uci"], depth, multipv)
    return {**pos, **res, "engine": name, "depth": depth, "multipv": multipv,
            "threads": 1}


def run(args):
    positions = positions_from_pgn(args.pgn, args.player)
    if not positions:
        sys.exit("no positions: the focal player appears in no game of the PGN")
    print(f"{len(positions)} positions; depth {args.depth}, MultiPV {args.multipv}, "
          f"{args.workers} worker(s)", file=sys.stderr)
    with mp.Pool(args.workers, initializer=_init,
                 initargs=(args.engine, args.hash, args.depth, args.multipv)) as pool:
        rows = []
        for i, r in enumerate(pool.imap(_work, positions, chunksize=1), start=1):
            rows.append(r)
            if i % 25 == 0:
                print(f"  {i}/{len(positions)}", file=sys.stderr)
    with open(args.out, "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print(f"wrote {args.out}", file=sys.stderr)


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
    d["informative"] = ((d["ply"] > OPENING_PLIES) & (d["n_legal"] > 1)
                        & d["best_cp"].abs().le(SATURATION_CP))
    # "only-move" positions: the best move is >= 100 cp better than the 2nd best
    d["only_move"] = d["informative"] & d["gap_1_2"].ge(100)

    def agg(g):
        n = len(g)
        r = g["rank"]
        return pd.Series(dict(
            n=n,
            top1_pct=round(100 * (r == 1).mean(), 1) if n else None,
            top3_pct=round(100 * (r <= 3).mean(), 1) if n else None,
            top5_pct=round(100 * r.notna().mean(), 1) if n else None,
            acpl=round(g["cp_loss"].clip(upper=1000).mean(), 1) if n else None,
        ))

    print(f"Engine: {d['engine'].iloc[0]} | depth {d['depth'].iloc[0]} | "
          f"MultiPV {d['multipv'].iloc[0]} | Threads 1")
    print(f"Informative = ply > {OPENING_PLIES}, >1 legal move, |best eval| <= "
          f"{SATURATION_CP} cp\n")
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
    p.add_argument("--depth", type=int, default=20)
    p.add_argument("--multipv", type=int, default=5)
    p.add_argument("--hash", type=int, default=512)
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
