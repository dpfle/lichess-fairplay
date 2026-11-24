"""Stage: WRANGLE (data processing, outcome-free). Run order: extract, cohort, sources, then cohort again.

Game sources from the API, for the pool-only natural experiment (plan §5, §7).

    python -m fairplay sources --config pipeline/config/study1.toml

Reads a finished cohort run (``[data].out_dir``), takes the first ``[sources].K``
counted rapid games of every account that passes steps 2-4, and asks
``POST /api/games/export/_ids`` (at most 300 ids per request, one request at a
time) for each game's ``source`` (pool, lobby, friend, arena, swiss, ...).

Outcome-blind by design (plan §12): this endpoint returns games of closed
accounts too and carries no mark or closure signal (docs/plan_checks.md).
``/api/games/user`` is never called. Only game-level fields are kept
(id, source, speed, rated, createdAt); player objects are discarded.

Every raw response is cached under ``[sources].cache_dir`` (one file per batch,
named by a hash of its ids), so an interrupted run resumes where it stopped.
Output: ``[sources].out_file`` (Parquet) plus ``manifest.json`` next to it. Then
re-run ``fairplay cohort`` to fill non_pool_share, Z1_offset_game1_pool and
Z_mean_offset_pool.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

from . import common

PARAMS = "moves=false&pgnInJson=false&tags=false&clocks=false&evals=false&opening=false"
KEEP = ("id", "source", "speed", "rated", "createdAt")


def select_game_ids(run_dir: Path, K: int) -> list[str]:
    import duckdb
    gs, fl = run_dir / "games_seq.parquet", run_dir / "accounts_flags.parquet"
    for f in (gs, fl):
        if not f.exists():
            sys.exit(f"{f} not found: run `python -m fairplay cohort` first")
    rows = duckdb.sql(f"""
        SELECT DISTINCT g.game_id
        FROM read_parquet('{gs}') g JOIN read_parquet('{fl}') f USING (cohort_month, player)
        WHERE g.idx <= {int(K)} AND f.e2_new_account AND f.e2b_first_game_is_perf AND f.e3b_start_check
          AND f.e4_not_bot AND f.e4b_not_excluded
        ORDER BY 1""").fetchall()
    return [r[0] for r in rows]


def post_batch(endpoint: str, ids: list[str], retry_429_s: float, max_tries: int = 6) -> tuple[int, bytes]:
    headers = {"User-Agent": common.USER_AGENT, "Accept": "application/x-ndjson", "Content-Type": "text/plain"}
    tok = os.environ.get("LICHESS_TOKEN")
    if tok:
        headers["Authorization"] = f"Bearer {tok}"
    url = f"{endpoint}?{PARAMS}"
    wait = 5.0
    for attempt in range(max_tries):
        req = urllib.request.Request(url, data=",".join(ids).encode(), headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=300) as r:
                return r.status, r.read()
        except urllib.error.HTTPError as e:
            if e.code == 429:
                print(f"HTTP 429; waiting {retry_429_s:.0f} s", file=sys.stderr)
                time.sleep(retry_429_s)
                continue
            if e.code >= 500 and attempt < max_tries - 1:
                time.sleep(wait)
                wait *= 2
                continue
            return e.code, e.read()
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            if attempt == max_tries - 1:
                raise
            print(f"network error {e!r}; retrying in {wait:.0f} s", file=sys.stderr)
            time.sleep(wait)
            wait *= 2
    raise RuntimeError("gave up after repeated HTTP 429")


def run(cfg: dict, run_dir: Path | None = None, limit_batches: int | None = None) -> dict:
    import pyarrow as pa
    import pyarrow.parquet as pq

    sc = cfg["sources"]
    run_dir = Path(run_dir or cfg["data"]["out_dir"])
    cache = Path(sc["cache_dir"])
    cache.mkdir(parents=True, exist_ok=True)
    out_file = Path(sc["out_file"])
    out_file.parent.mkdir(parents=True, exist_ok=True)
    ids = select_game_ids(run_dir, int(sc["K"]))
    bs = int(sc["batch_size"])
    if not 1 <= bs <= 300:
        raise ValueError("batch_size must be 1..300 (endpoint maximum)")
    batches = [ids[i:i + bs] for i in range(0, len(ids), bs)]
    started = common.now_utc()
    n_req = n_cached = 0
    statuses: dict[str, int] = {}
    files = []
    for bi, batch in enumerate(batches):
        if limit_batches is not None and n_req >= limit_batches:
            break
        key = hashlib.sha1(",".join(batch).encode()).hexdigest()[:16]
        f = cache / f"batch_{key}.ndjson"
        meta = cache / f"batch_{key}.json"
        if f.exists() and meta.exists():
            n_cached += 1
        else:
            status, body = post_batch(sc["endpoint"], batch, float(sc["retry_429_s"]))
            statuses[str(status)] = statuses.get(str(status), 0) + 1
            if status != 200:
                raise RuntimeError(f"batch {bi}: HTTP {status}: {body[:300]!r}")
            f.write_bytes(body)
            common.write_json(meta, {"requested_ids": batch, "fetched_utc": common.now_utc(),
                                     "endpoint": sc["endpoint"], "params": PARAMS, "http_status": status})
            n_req += 1
            if bi % 50 == 0:
                print(f"batch {bi + 1}/{len(batches)}", file=sys.stderr)
            time.sleep(float(sc["pause_s"]))
        files.append((f, meta))

    rows = {k: [] for k in ("game_id", "source", "speed", "rated", "created_at_ms", "fetched_utc")}
    requested = set()
    for f, meta in files:
        m = json.loads(meta.read_text())
        requested.update(m["requested_ids"])
        for line in f.read_text().splitlines():
            if not line.strip():
                continue
            g = json.loads(line)
            g = {k: g.get(k) for k in KEEP}          # drop player objects
            rows["game_id"].append(g["id"])
            rows["source"].append(g["source"])
            rows["speed"].append(g["speed"])
            rows["rated"].append(g["rated"])
            rows["created_at_ms"].append(g["createdAt"])
            rows["fetched_utc"].append(m["fetched_utc"])
    tbl = pa.table(rows, schema=pa.schema([("game_id", pa.string()), ("source", pa.string()),
                                           ("speed", pa.string()), ("rated", pa.bool_()),
                                           ("created_at_ms", pa.int64()), ("fetched_utc", pa.string())]))
    pq.write_table(tbl, out_file, compression="zstd")
    returned = set(rows["game_id"])
    src_counts: dict[str, int] = {}
    for s_ in rows["source"]:
        src_counts[str(s_)] = src_counts.get(str(s_), 0) + 1
    manifest = {
        "stage": "game_sources",
        "endpoint": sc["endpoint"], "params": PARAMS, "authenticated": bool(os.environ.get("LICHESS_TOKEN")),
        "run_dir": str(run_dir), "K": int(sc["K"]),
        "ids_selected": len(ids), "batches_total": len(batches),
        "batches_fetched_now": n_req, "batches_from_cache": n_cached,
        "complete": len(files) == len(batches),
        "ids_requested": len(requested), "games_returned": len(returned),
        "ids_not_returned": len(requested - returned), "http_statuses_now": statuses,
        "source_counts": src_counts,
        "outcome_data_read": False,
        "output": str(out_file),
        "run": {"started_utc": started, "finished_utc": common.now_utc(), "git": common.git_state(),
                "argv": sys.argv},
        "versions": common.versions(),
    }
    common.write_json(out_file.parent / "manifest.json", manifest)
    return manifest


def main(argv=None):
    from .cohort import load_config
    p = argparse.ArgumentParser(prog="python -m fairplay sources", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--config", default="pipeline/config/study1.toml")
    p.add_argument("--run-dir", type=Path, help="cohort run directory (default [data].out_dir)")
    p.add_argument("--limit-batches", type=int, help="fetch at most this many new batches (for a trial run)")
    a = p.parse_args(argv)
    cfg = load_config(Path(a.config))
    m = run(cfg, a.run_dir, a.limit_batches)
    print(f"{m['games_returned']:,} of {m['ids_requested']:,} games returned "
          f"({m['batches_fetched_now']} new requests, {m['batches_from_cache']} cached; complete={m['complete']}) "
          f"-> {m['output']}", file=sys.stderr)


if __name__ == "__main__":
    main()
