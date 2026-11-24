"""Stage: WRANGLE (data collection; reads ban outcomes, blinded by default).

Command-line entry point: python -m banpanel <command> [options]

  seed     add a list of usernames to the panel (immutable seed file)
  plan     show what a pull would do (batches, duration, rate budget); no requests
  pull     take one snapshot of every seeded account (resumable)
  rebuild  regenerate snapshot Parquet files from the raw cache
  diff     derive transitions and interval-censored event times
  status   list runs from the manifest (never shows outcomes)
  summary  status tallies per run; refuses while config [privacy].blind = true
           unless --unblind is given
"""

from __future__ import annotations

import argparse
import fcntl
import math
import sys
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path

import duckdb

from . import __version__
from .api import RetriesExhausted, UsersClient, utcnow_iso
from .config import REPO_ROOT, Config, load_config
from .intervals import derive
from .store import (
    SCHEMA_VERSION, append_manifest, batch_path, build_snapshot, git_commit, load_seed_ids,
    new_run_id, normalise_id, package_versions, read_username_file, sha256_file, write_batch,
    write_parquet,
)


def log(msg: str) -> None:
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%SZ")
    print(f"[{ts}] {msg}", flush=True)


@contextmanager
def run_lock(path: Path):
    path.parent.mkdir(parents=True, exist_ok=True)
    fh = open(path, "w")
    try:
        fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit(f"another banpanel process holds {path}; exiting")
    try:
        yield
    finally:
        fcntl.flock(fh, fcntl.LOCK_UN)
        fh.close()


# --------------------------------------------------------------------- seed


def cmd_seed(cfg: Config, args) -> int:
    src = Path(args.file)
    label = args.label
    if not label.replace("-", "").replace("_", "").isalnum():
        sys.exit("--label may contain only letters, digits, '-' and '_'")
    out = cfg.seed_dir / f"seed_{label}.parquet"
    if out.exists():
        sys.exit(f"{out} exists; seeds are immutable. Use a new --label.")
    names = read_username_file(src)
    ids, bad = [], 0
    for n in names:
        uid = normalise_id(n)
        if uid is None:
            bad += 1
        else:
            ids.append(uid)
    uniq = sorted(set(ids))
    already = set(load_seed_ids(cfg.seed_dir))
    new = [u for u in uniq if u not in already]
    now = utcnow_iso()
    digest = sha256_file(src)
    rows = [{"user_id": u, "seed_label": label, "added_at": now, "source_file": src.name,
             "source_sha256": digest, "note": args.note or ""} for u in new]
    write_parquet(rows, out, {"user_id": "VARCHAR", "seed_label": "VARCHAR", "added_at": "TIMESTAMPTZ",
                              "source_file": "VARCHAR", "source_sha256": "VARCHAR", "note": "VARCHAR"})
    append_manifest(cfg.manifest, {
        "kind": "seed", "label": label, "added_at": now, "source_file": src.name,
        "source_sha256": digest, "n_lines": len(names), "n_invalid": bad,
        "n_duplicates_in_file": len(ids) - len(uniq), "n_already_seeded": len(uniq) - len(new),
        "n_added": len(new), "note": args.note or "", "banpanel_version": __version__,
        "git_commit": git_commit(REPO_ROOT),
    })
    log(f"seed {label}: {len(names)} lines, {bad} invalid, {len(ids) - len(uniq)} duplicates, "
        f"{len(uniq) - len(new)} already in panel, {len(new)} added -> {out}")
    return 0


# --------------------------------------------------------------------- plan / pull


def batches(ids: list[str], size: int) -> list[list[str]]:
    return [ids[i:i + size] for i in range(0, len(ids), size)]


def describe_plan(cfg: Config, client: UsersClient, n: int) -> str:
    nb = math.ceil(n / cfg.batch_size) if n else 0
    secs = max(nb - 1, 0) * client.interval_for(cfg.batch_size)
    mode = "authenticated" if client.authenticated else "ANONYMOUS (set a token to go ~2.5x faster)"
    msg = (f"{n} accounts, {nb} requests of <= {cfg.batch_size}, {mode}; "
           f"pacing {client.interval_for(cfg.batch_size):.0f}s between requests; "
           f"expected duration ~{secs / 60:.0f} min without 429s")
    if n > client.users_per_day:
        msg += (f"\nWARNING: {n} accounts exceeds the daily budget of {client.users_per_day}. "
                "The run will hit the daily limit; it backs off and can be resumed, "
                "but consider a smaller panel or a token.")
    return msg


def cmd_plan(cfg: Config, args) -> int:
    ids = load_seed_ids(cfg.seed_dir)
    client = UsersClient(cfg, log=log)
    log(describe_plan(cfg, client, len(ids) if args.limit is None else min(args.limit, len(ids))))
    return 0


def cmd_pull(cfg: Config, args, client: UsersClient | None = None) -> int:
    ids = load_seed_ids(cfg.seed_dir)
    if not ids:
        sys.exit("panel is empty; add usernames with `banpanel seed` first")
    if args.limit is not None:
        ids = ids[: args.limit]
    with run_lock(cfg.lock_file):
        client = client or UsersClient(cfg, log=log)
        run_id = args.resume or new_run_id()
        if not args.resume:
            base, k = run_id, 1
            while (cfg.cache_dir / run_id).exists():  # two runs in the same second
                k += 1
                run_id = f"{base}-{k}"
        if args.resume and not (cfg.cache_dir / run_id).exists():
            sys.exit(f"no cached run {run_id} to resume")
        plan = batches(ids, cfg.batch_size)
        started = utcnow_iso()
        log(f"run {run_id}: " + describe_plan(cfg, client, len(ids)))
        n_req = n_skip = n_ret = 0
        retries = 0
        status = "complete"
        try:
            for b, chunk in enumerate(plan, start=1):
                path = batch_path(cfg.cache_dir, run_id, b)
                if path.exists():
                    n_skip += 1
                    continue
                res = client.fetch(chunk)
                retries += res.attempts - 1
                write_batch(path, {
                    "schema_version": SCHEMA_VERSION, "run_id": run_id, "batch": b,
                    "requested_ids": res.requested_ids, "requested_at": res.requested_at,
                    "received_at": res.received_at, "status_code": res.status_code,
                    "attempts": res.attempts, "authenticated": client.authenticated,
                    "params": {"profile": cfg.profile}, "response": res.users,
                })
                n_req += 1
                n_ret += len(res.users)
                if b % 20 == 0 or b == len(plan):
                    log(f"  batch {b}/{len(plan)} fetched and cached")
        except (RetriesExhausted, RuntimeError) as e:
            status = "incomplete"
            log(f"run {run_id} stopped: {e}. Resume with: python -m banpanel pull --resume {run_id}")
        except KeyboardInterrupt:
            status = "incomplete"
            log(f"interrupted. Resume with: python -m banpanel pull --resume {run_id}")
        out, n_rows = build_snapshot(cfg.cache_dir, cfg.snapshot_dir, run_id)
        rec = {
            "kind": "run", "run_id": run_id, "status": status, "started_at": started,
            "finished_at": utcnow_iso(), "resumed": bool(args.resume), "n_panel": len(ids),
            "n_batches": len(plan), "n_requests_this_invocation": n_req, "n_batches_skipped_cached": n_skip,
            "n_retries": retries, "n_snapshot_rows": n_rows,
            "authenticated": client.authenticated, "base_url": cfg.base_url, "profile": cfg.profile,
            "batch_size": cfg.batch_size, "config_file": cfg.source.name,
            "config_sha256": sha256_file(cfg.source), "banpanel_version": __version__,
            "git_commit": git_commit(REPO_ROOT), "packages": package_versions(),
        }
        if not cfg.blind:
            rec["n_returned"] = n_ret
        append_manifest(cfg.manifest, rec)
        log(f"run {run_id} {status}: {n_rows} snapshot rows -> {out}")
        return 0 if status == "complete" else 2


# --------------------------------------------------------------------- rebuild / diff / status


def cmd_rebuild(cfg: Config, args) -> int:
    runs = sorted(p.name for p in cfg.cache_dir.iterdir() if p.is_dir()) if cfg.cache_dir.exists() else []
    for r in runs:
        out, n = build_snapshot(cfg.cache_dir, cfg.snapshot_dir, r)
        log(f"rebuilt {out.name}: {n} rows")
    return 0


def cmd_diff(cfg: Config, args) -> int:
    counts = derive(cfg.snapshot_dir, cfg.derived_dir)
    log(f"diff: {counts['snapshot_files']} snapshot files -> {cfg.derived_dir} "
        f"(events.parquet: {counts['events']} accounts" +
        ("" if cfg.blind else f"; transitions.parquet: {counts['transitions']} rows") + ")")
    return 0


def cmd_status(cfg: Config, args) -> int:
    if not cfg.manifest.exists():
        log("no manifest yet")
        return 0
    con = duckdb.connect()
    rows = con.execute(
        "SELECT kind, coalesce(run_id, label) AS id, coalesce(status, '') AS status, "
        "coalesce(started_at, added_at) AS ts, coalesce(n_panel, n_added) AS n "
        "FROM read_json_auto(?, format = 'newline_delimited', union_by_name = true) ORDER BY ts",
        [str(cfg.manifest)],
    ).fetchall()
    for kind, rid, st, ts, n in rows:
        print(f"{kind:5s} {rid:28s} {st:11s} {ts}  n={n}")
    return 0


def cmd_summary(cfg: Config, args) -> int:
    if cfg.blind and not args.unblind:
        sys.exit("blind = true in config: refusing to print outcome tallies. "
                 "Re-run with --unblind only after the analysis plan is frozen.")
    con = duckdb.connect()
    files = sorted(str(f) for f in cfg.snapshot_dir.glob("run_*.parquet"))
    res = con.execute(
        "SELECT run_id, status, count(*) FROM read_parquet(?, union_by_name = true) "
        "GROUP BY ALL ORDER BY 1, 2", [files]).fetchall()
    for r in res:
        print(*r, sep="\t")
    return 0


# --------------------------------------------------------------------- main


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="banpanel", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--config", default=None, help="path to config.toml (default: panel/config.toml)")
    p.add_argument("--version", action="version", version=__version__)
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("seed", help="add usernames to the panel")
    s.add_argument("file", help="text file, one username per line (or CSV, first column)")
    s.add_argument("--label", required=True, help="seed label, e.g. 2026-10-rapid-new")
    s.add_argument("--note", default="", help="free-text provenance note (dump month, filter)")

    pl = sub.add_parser("plan", help="dry run: batches, duration, budget")
    pl.add_argument("--limit", type=int, default=None)

    pu = sub.add_parser("pull", help="take one snapshot of the panel")
    pu.add_argument("--resume", default=None, metavar="RUN_ID", help="continue an incomplete run")
    pu.add_argument("--limit", type=int, default=None, help="only the first N ids (testing)")

    sub.add_parser("rebuild", help="regenerate snapshot Parquet from the raw cache")
    sub.add_parser("diff", help="derive transitions and interval-censored events")
    sub.add_parser("status", help="list seeds and runs (no outcomes)")
    su = sub.add_parser("summary", help="status tallies per run (unblinds!)")
    su.add_argument("--unblind", action="store_true")
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    cfg = load_config(args.config)
    return {"seed": cmd_seed, "plan": cmd_plan, "pull": cmd_pull, "rebuild": cmd_rebuild,
            "diff": cmd_diff, "status": cmd_status, "summary": cmd_summary}[args.cmd](cfg, args)
