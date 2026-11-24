"""Stage: WRANGLE (data processing, outcome-free). Run order: extract, cohort, sources, then cohort again.

Step 1: stream one monthly dump -> headers-only Parquet, one row per game.

    source (local .pgn.zst, or HTTPS stream)
      -> Python reader thread (SHA-256 of the compressed bytes, on the fly)
      -> zstd -dc
      -> awk -f pgn_headers.awk     (headers -> TSV; ply count for rapid games)
      -> pyarrow CSV stream reader -> ParquetWriter (zstd-compressed)

Every rated game of every time control is kept (cohort construction needs
all perfs). Nothing is filtered here except games truncated by a byte cap.
Output: <out-root>/month=YYYY-MM/games.parquet plus manifest.json next to it.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

import pyarrow as pa
import pyarrow.csv as pacsv
import pyarrow.parquet as pq

from . import common

AWK_SCRIPT = Path(__file__).with_name("pgn_headers.awk")

COLUMNS = [
    ("file_seq", pa.int64()), ("game_id", pa.string()), ("ts", pa.timestamp("s")),
    ("perf", pa.string()), ("event_kind", pa.string()), ("event_rated", pa.int8()),
    ("tournament_id", pa.string()),
    ("white", pa.string()), ("black", pa.string()),
    ("white_elo", pa.int32()), ("black_elo", pa.int32()),
    ("white_diff", pa.int32()), ("black_diff", pa.int32()),
    ("white_title", pa.string()), ("black_title", pa.string()),
    ("result", pa.string()), ("termination", pa.string()),
    ("tc_base", pa.int32()), ("tc_inc", pa.int32()), ("plies", pa.int32()),
]
SCHEMA = pa.schema(COLUMNS)
DICT_COLS = ["perf", "event_kind", "white_title", "black_title", "result", "termination"]


def published_sha256(month: str, sums_file: str | None, cache_dir: Path) -> tuple[str | None, str | None]:
    """Return (sha256, source description). Caches sha256sums.txt under cache/."""
    fname = common.dump_filename(month)
    text = None
    src = None
    if sums_file:
        text, src = Path(sums_file).read_text(), str(Path(sums_file).resolve())
    else:
        url = f"{common.DB_BASE}/sha256sums.txt"
        try:
            req = urllib.request.Request(url, headers={"User-Agent": common.USER_AGENT})
            with urllib.request.urlopen(req, timeout=60) as r:
                text = r.read().decode()
            cache_dir.mkdir(parents=True, exist_ok=True)
            p = cache_dir / f"sha256sums_{common.stamp()}.txt"
            p.write_text(text)
            src = f"{url} (cached at {p})"
        except (urllib.error.URLError, OSError) as e:
            print(f"warning: could not fetch {url}: {e}", file=sys.stderr)
            return None, None
    for line in text.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip("*") == fname:
            return parts[0], src
    return None, src


class Feeder(threading.Thread):
    """Copy source bytes into zstd's stdin, hashing them on the way."""

    def __init__(self, open_source, dest, max_bytes: int | None):
        super().__init__(daemon=True)
        self.open_source, self.dest, self.max_bytes = open_source, dest, max_bytes
        self.sha = hashlib.sha256()
        self.n = 0
        self.eof = False          # True if the source was read to its end
        self.error: BaseException | None = None

    def run(self):
        try:
            with self.open_source() as src:
                while True:
                    want = 1 << 22
                    if self.max_bytes is not None:
                        want = min(want, self.max_bytes - self.n)
                        if want <= 0:
                            break
                    chunk = src.read(want)
                    if not chunk:
                        self.eof = True
                        break
                    self.sha.update(chunk)
                    self.dest.write(chunk)
                    self.n += len(chunk)
        except BrokenPipeError:
            pass
        except BaseException as e:  # noqa: BLE001 - reported by the main thread
            self.error = e
        finally:
            try:
                self.dest.close()
            except OSError:
                pass


def open_source_fn(path: Path | None, url: str | None, max_bytes: int | None):
    if path is not None:
        return lambda: open(path, "rb")
    headers = {"User-Agent": common.USER_AGENT}
    if max_bytes is not None:
        headers["Range"] = f"bytes=0-{max_bytes - 1}"
    return lambda: urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=300)


def run_extract(month: str, out_root: Path, *, file: Path | None = None, url: str | None = None,
                mb: int | None = None, plies: str = "rapid", awk: str | None = None,
                sha256sums: str | None = None, cache_dir: Path = Path("cache/dumps"),
                skip_published_hash: bool = False, overwrite: bool = False,
                row_group_rows: int = 1_000_000) -> dict:
    common.parse_month(month)
    awk = common.pick_awk(awk)
    if file is None and url is None:
        url = f"{common.DB_BASE}/{common.dump_filename(month)}"
    max_bytes = mb * 1_000_000 if mb else None
    out_dir = out_root / f"month={month}"
    out_file = out_dir / "games.parquet"
    if out_file.exists() and not overwrite:
        sys.exit(f"{out_file} exists; pass --overwrite to replace it")
    out_dir.mkdir(parents=True, exist_ok=True)
    tmp_file = out_dir / "games.parquet.tmp"

    pub_sha, pub_src = (None, None) if skip_published_hash else published_sha256(month, sha256sums, cache_dir)
    t_start = time.time()
    started = common.now_utc()

    env = dict(os.environ, LC_ALL="C")
    zstd = subprocess.Popen(["zstd", "-dc", "--no-progress"], stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    awkp = subprocess.Popen([awk, "-v", f"plies={plies}", "-v", f"final={0 if max_bytes else 1}", "-f", str(AWK_SCRIPT)], stdin=zstd.stdout,
                            stdout=subprocess.PIPE, env=env)
    zstd.stdout.close()  # awk owns it now
    feeder = Feeder(open_source_fn(file, url, max_bytes), zstd.stdin, max_bytes)
    feeder.start()

    names = [c for c, _ in COLUMNS]
    reader = pacsv.open_csv(
        awkp.stdout,
        read_options=pacsv.ReadOptions(column_names=names, block_size=32 << 20),
        parse_options=pacsv.ParseOptions(delimiter="\t", quote_char=False, escape_char=False),
        convert_options=pacsv.ConvertOptions(column_types=SCHEMA, null_values=[""],
                                             strings_can_be_null=True, quoted_strings_can_be_null=False),
    )
    writer = pq.ParquetWriter(tmp_file, SCHEMA, compression="zstd", use_dictionary=True)
    rows = 0
    buf: list[pa.RecordBatch] = []
    buf_rows = 0
    try:
        for batch in reader:
            buf.append(batch)
            buf_rows += batch.num_rows
            if buf_rows >= row_group_rows:
                writer.write_table(pa.Table.from_batches(buf, SCHEMA))
                rows += buf_rows
                buf, buf_rows = [], 0
        if buf:
            writer.write_table(pa.Table.from_batches(buf, SCHEMA))
            rows += buf_rows
    finally:
        writer.close()
    awk_rc = awkp.wait()
    feeder.join()
    zstd_err = zstd.stderr.read().decode(errors="replace").strip()
    zstd_rc = zstd.wait()
    elapsed = time.time() - t_start

    if feeder.error is not None:
        tmp_file.unlink(missing_ok=True)
        raise RuntimeError(f"reading source failed: {feeder.error!r}")
    if awk_rc != 0:
        tmp_file.unlink(missing_ok=True)
        raise RuntimeError(f"awk exited {awk_rc}")
    complete = feeder.eof and max_bytes is None
    if complete and zstd_rc != 0:
        tmp_file.unlink(missing_ok=True)
        raise RuntimeError(f"zstd failed on a complete file: {zstd_err}")
    computed = feeder.sha.hexdigest()
    hash_ok = None
    if complete and pub_sha:
        hash_ok = computed == pub_sha
        if not hash_ok:
            tmp_file.unlink(missing_ok=True)
            raise RuntimeError(f"SHA-256 mismatch: computed {computed}, published {pub_sha}")
    tmp_file.replace(out_file)

    manifest = {
        "stage": "extract",
        "month": month,
        "output": str(out_file),
        "rows": rows,
        "source": {
            "file": str(file.resolve()) if file else None,
            "url": url,
            "byte_cap": max_bytes,
            "compressed_bytes_read": feeder.n,
            "complete_file": complete,
            "sha256_of_bytes_read": computed,
            "sha256_published": pub_sha,
            "sha256_published_source": pub_src,
            "sha256_verified": hash_ok,
            "zstd_exit_code": zstd_rc,
            "zstd_stderr": zstd_err[-500:] if zstd_err else None,
        },
        "options": {"plies": plies, "awk": awk, "row_group_rows": row_group_rows},
        "run": {"started_utc": started, "finished_utc": common.now_utc(), "elapsed_s": round(elapsed, 1),
                "argv": sys.argv, "git": common.git_state()},
        "versions": common.versions(awk),
        "summary": summarize(out_file),
    }
    common.write_json(out_dir / "manifest.json", manifest)
    return manifest


def summarize(parquet: Path) -> dict:
    """Outcome-free descriptives of one extracted month (no Termination breakdown)."""
    import duckdb
    con = duckdb.connect()
    f = str(parquet).replace("'", "''")
    q = lambda s: con.execute(s.replace("$F", f"read_parquet('{f}')")).fetchall()  # noqa: E731
    (n, tmin, tmax, ndiff, nres, nsame, ninv), = q("""
        SELECT count(*), min(ts), max(ts),
               count(*) FILTER (WHERE white_diff IS NULL OR black_diff IS NULL),
               count(*) FILTER (WHERE result NOT IN ('1-0','0-1','1/2-1/2') OR result IS NULL),
               count(*) FILTER (WHERE white = black),
               (SELECT count(*) FROM (SELECT ts < lag(ts) OVER (ORDER BY file_seq) AS inv FROM $F) WHERE inv)
        FROM $F""")
    perf = dict(q("SELECT coalesce(perf,'<null>'), count(*) FROM $F GROUP BY 1 ORDER BY 2 DESC"))
    kind = dict(q("SELECT coalesce(event_kind,'<null>'), count(*) FROM $F GROUP BY 1 ORDER BY 2 DESC"))
    return {
        "games": n, "ts_min": str(tmin), "ts_max": str(tmax),
        "games_missing_a_ratingdiff": ndiff, "games_unfinished_result": nres,
        "games_white_equals_black": nsame, "file_order_ts_inversions": ninv,
        "games_by_perf": perf, "games_by_event_kind": kind,
    }


def main(argv=None):
    p = argparse.ArgumentParser(prog="python -m fairplay extract", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--month", required=True, help="dump month YYYY-MM")
    src = p.add_mutually_exclusive_group()
    src.add_argument("--file", type=Path, help="local .pgn.zst (default: stream from database.lichess.org)")
    src.add_argument("--url", help="explicit URL to stream")
    p.add_argument("--mb", type=int, help="read only the first MB megabytes (compressed). For smoke tests; "
                   "output goes to --out-root (default data/games_slice) and is marked incomplete")
    p.add_argument("--out-root", type=Path, help="default data/games (data/games_slice with --mb)")
    p.add_argument("--plies", choices=["none", "rapid", "all"], default="rapid",
                   help="count plies from movetext for these games (default rapid; needed for the sandbagging screen)")
    p.add_argument("--awk", help="awk binary (default: mawk if installed)")
    p.add_argument("--sha256sums", help="local copy of sha256sums.txt (default: fetch and cache it)")
    p.add_argument("--skip-published-hash", action="store_true", help="don't look up the published SHA-256")
    p.add_argument("--overwrite", action="store_true")
    a = p.parse_args(argv)
    out_root = a.out_root or Path("data/games_slice" if a.mb else "data/games")
    m = run_extract(a.month, out_root, file=a.file, url=a.url, mb=a.mb, plies=a.plies, awk=a.awk,
                    sha256sums=a.sha256sums, skip_published_hash=a.skip_published_hash, overwrite=a.overwrite)
    s = m["source"]
    print(f"{m['month']}: {m['rows']:,} games -> {m['output']} in {m['run']['elapsed_s']} s; "
          f"complete={s['complete_file']} sha256_verified={s['sha256_verified']}", file=sys.stderr)


if __name__ == "__main__":
    main()
