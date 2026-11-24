"""Unit tests for the eval conventions in tools/engine_ranks.py (no engine needed).

The integration test runs only when STOCKFISH points at an engine binary:
  STOCKFISH=/path/to/stockfish python3 -m pytest tools/tests
"""
import math
import os

import chess
import pytest

import engine_ranks as er


def test_clip_and_mate_follow_lichess():
    assert er.clipped_cp(250, None) == 250
    assert er.clipped_cp(4000, None) == 1000
    assert er.clipped_cp(-4000, None) == -1000
    assert er.clipped_cp(None, 3) == 1000     # mover mates
    assert er.clipped_cp(None, -3) == -1000   # mover gets mated
    assert er.clipped_cp(None, 0) == -1000    # Mate(0) is a loss


def test_expected_score_is_lichess_win_percent_over_100():
    for cp in (-1000, -300, 0, 45, 300, 1000):
        win_pct = 50 + 50 * (2 / (1 + math.exp(-0.00368208 * cp)) - 1)
        assert er.expected_score(cp) == pytest.approx(win_pct / 100)


def test_eval_distance_and_floor():
    assert er.eval_distance(100, 100) == (0, 0.0)
    cp, es = er.eval_distance(100, -50)
    assert cp == 150 and es == pytest.approx(er.expected_score(100) - er.expected_score(-50))
    # outside the top 5: never closer to the best move than line 5 was
    cp, es = er.eval_distance(100, 90, c_floor=20)
    assert cp == 80 and es == pytest.approx(er.expected_score(100) - er.expected_score(20))
    # same cp gap matters less in expected score when the position is already won
    assert er.eval_distance(900, 700)[1] < er.eval_distance(100, -100)[1]


def test_move_accuracy_matches_lichess():
    assert er.move_accuracy(0.0) == 100.0
    d = 10.0  # drop of 10 win-percent points
    raw = 103.1668100711649 * math.exp(-0.04354415386753951 * d) - 3.166924740191411 + 1
    assert er.move_accuracy(d / 100) == pytest.approx(raw)
    assert er.move_accuracy(1.0) == 0.0


@pytest.mark.skipif(not os.environ.get("STOCKFISH"), reason="set STOCKFISH to run")
def test_engine_is_deterministic_and_ranks_top5():
    eng = er.open_engine(os.environ["STOCKFISH"])
    try:
        board = chess.Board()
        board.push_san("e4")
        fen = board.fen()
        a = er.analyse_position(eng, fen, "a7a6", 50_000)   # unlikely top-5 reply
        b = er.analyse_position(eng, fen, "a7a6", 50_000)
        c = er.analyse_position(eng, fen, a["move_1"], 50_000)
    finally:
        eng.quit()
    assert a == b                           # same position, same settings, same row
    assert a["n_lines"] == er.MULTIPV
    assert c["rank"] == 1 and c["cp_loss"] == 0
    if a["rank"] is None:
        assert a["in_top5"] == 0 and a["cp_loss"] >= 0
