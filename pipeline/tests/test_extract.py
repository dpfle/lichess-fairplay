"""Header parser and extractor on hand-written PGN edge cases."""
import os
import subprocess
from pathlib import Path

import duckdb
import pytest

from fairplay import extract
from fairplay.extract import AWK_SCRIPT, COLUMNS

PGN = '''[Event "Rated Rapid game"]
[Site "https://lichess.org/AbCd1234"]
[Date "2025.03.01"]
[Round "-"]
[White "SomeUser"]
[Black "other-User_2"]
[Result "0-1"]
[UTCDate "2025.03.01"]
[UTCTime "10:00:05"]
[WhiteElo "1500"]
[BlackElo "1622"]
[WhiteRatingDiff "-241"]
[BlackRatingDiff "+6"]
[ECO "C20"]
[Opening "King's Pawn Game"]
[TimeControl "600+0"]
[Termination "Normal"]

1. e4 { [%clk 0:10:00] } 1... e5 { [%clk 0:10:00] } 2. Qh5 { [%eval -0.3] [%clk 0:09:58] } 2... Nc6 { [%clk 0:09:57] } 0-1

[Event "Rapid swiss https://lichess.org/swiss/XyZ987"]
[Site "https://lichess.org/QQQQ5555"]
[White "A"]
[Black "BotGuy"]
[Result "1/2-1/2"]
[UTCDate "2025.03.01"]
[UTCTime "09:59:59"]
[WhiteElo "1700"]
[BlackElo "2000"]
[BlackTitle "BOT"]
[TimeControl "900+10"]
[Termination "Normal"]

1. d4 d5 2. c4 1/2-1/2

[Event "Rated Blitz tournament https://lichess.org/tournament/t0urn"]
[Site "https://lichess.org/ZZZZ0000"]
[White "x"]
[Black "y"]
[Result "*"]
[UTCDate "2025.03.02"]
[UTCTime "00:00:00"]
[WhiteElo "?"]
[BlackElo "1400"]
[TimeControl "-"]
[Termination "Unterminated"]

*

[Event "Rated Rapid game"]
[Site "https://lichess.org/LAST0001"]
[White "p"]
[Black "q"]
[Result "1-0"]
[UTCDate "2025.03.02"]
[UTCTime "00:00:01"]
[WhiteElo "1500"]
[BlackElo "1500"]
[WhiteRatingDiff "+200"]
[BlackRatingDiff "-200"]
[TimeControl "600+5"]
[Termination "Time forfeit"]

1. e4 { [%clk 0:10:00] } 1-0

'''


def run_awk(text, awk="mawk", **v):
    args = [awk]
    for k, val in v.items():
        args += ["-v", f"{k}={val}"]
    out = subprocess.run(args + ["-f", str(AWK_SCRIPT)], input=text, capture_output=True, text=True,
                         check=True, env=dict(os.environ, LC_ALL="C")).stdout
    return [dict(zip([c for c, _ in COLUMNS], line.split("\t"))) for line in out.splitlines()]


@pytest.mark.parametrize("awk", [a for a in ("mawk", "gawk") if subprocess.run(["which", a], capture_output=True).returncode == 0])
def test_fields(awk):
    rows = run_awk(PGN, awk=awk)
    assert len(rows) == 4
    r = rows[0]
    assert r["file_seq"] == "1" and r["game_id"] == "AbCd1234" and r["ts"] == "2025-03-01 10:00:05"
    assert (r["perf"], r["event_kind"], r["event_rated"], r["tournament_id"]) == ("Rapid", "game", "1", "")
    assert (r["white"], r["black"]) == ("someuser", "other-user_2")
    assert (r["white_elo"], r["black_elo"], r["white_diff"], r["black_diff"]) == ("1500", "1622", "-241", "6")
    assert (r["tc_base"], r["tc_inc"], r["plies"]) == ("600", "0", "4")
    s = rows[1]   # swiss: no Rated word, BOT title, no RatingDiff, no-clock movetext
    assert (s["perf"], s["event_kind"], s["event_rated"], s["tournament_id"]) == ("Rapid", "swiss", "", "XyZ987")
    assert s["black_title"] == "BOT" and s["white_diff"] == "" and s["plies"] == "3"
    t = rows[2]   # unterminated blitz tournament, '?' Elo, correspondence-style '-' clock
    assert (t["perf"], t["event_kind"], t["tournament_id"]) == ("Blitz", "tournament", "t0urn")
    assert t["white_elo"] == "" and t["tc_base"] == "" and t["result"] == "*" and t["plies"] == ""
    assert rows[3]["plies"] == "1" and rows[3]["termination"] == "Time forfeit"


def test_plies_modes():
    assert [r["plies"] for r in run_awk(PGN, plies="none")] == ["", "", "", ""]
    assert [r["plies"] for r in run_awk(PGN, plies="all")] == ["4", "3", "0", "1"]


def test_truncated_slice_drops_last_game():
    cut = PGN[: PGN.index('[TimeControl "600+5"]')]
    assert [r["game_id"] for r in run_awk(cut)] == ["AbCd1234", "QQQQ5555", "ZZZZ0000"]
    # a byte-capped stream never emits its last game, even if its headers look complete
    assert [r["game_id"] for r in run_awk(PGN, final=0)] == ["AbCd1234", "QQQQ5555", "ZZZZ0000"]


def test_extract_roundtrip(tmp_path: Path):
    pgn = tmp_path / "lichess_db_standard_rated_2025-03.pgn"
    pgn.write_text(PGN)
    subprocess.run(["zstd", "-q", str(pgn)], check=True)
    zst = pgn.with_suffix(".pgn.zst")
    sums = tmp_path / "sums.txt"
    from fairplay.common import sha256_file
    sums.write_text(f"{sha256_file(zst)}  {zst.name}\n")
    man = extract.run_extract("2025-03", tmp_path / "games", file=zst, sha256sums=str(sums))
    assert man["rows"] == 4 and man["source"]["sha256_verified"] is True and man["source"]["complete_file"]
    assert man["summary"]["file_order_ts_inversions"] == 1       # swiss game is earlier than game 1
    assert man["summary"]["games_missing_a_ratingdiff"] == 2
    df = duckdb.sql(f"SELECT * FROM read_parquet('{tmp_path}/games/month=*/games.parquet', hive_partitioning=true) ORDER BY file_seq").fetchall()
    assert df[0][1] == "AbCd1234" and str(df[0][2]) == "2025-03-01 10:00:05"
    # wrong published hash must fail and leave no parquet behind
    sums.write_text(f"{'0' * 64}  {zst.name}\n")
    with pytest.raises(RuntimeError, match="SHA-256 mismatch"):
        extract.run_extract("2025-03", tmp_path / "games2", file=zst, sha256sums=str(sums))
    assert not (tmp_path / "games2" / "month=2025-03" / "games.parquet").exists()


def test_byte_cap_marks_incomplete(tmp_path: Path):
    import sys
    sys.path.insert(0, str(Path(__file__).parent))
    from synth import write_bench_pgn
    pgn = tmp_path / "b.pgn"
    write_bench_pgn(pgn, 3000)
    subprocess.run(["zstd", "-q", str(pgn)], check=True)
    man = extract.run_extract("2026-10", tmp_path / "s", file=pgn.with_suffix(".pgn.zst"), mb=1,
                              skip_published_hash=True)
    assert man["source"]["complete_file"] is False and man["source"]["sha256_verified"] is None
    assert 0 < man["rows"] < 3000
