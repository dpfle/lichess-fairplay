"""Stage: WRANGLE (data collection; reads ban outcomes, blinded by default).

Raw cache, Parquet snapshots, seeds and the manifest.

Layout (paths from config.toml):
  cache/panel/<run_id>/batch_00001.json.gz   raw responses + request metadata (source of truth)
  data/panel/snapshots/run_<run_id>.parquet  one row per requested id per run (derived from cache)
  data/panel/seed/seed_<label>.parquet       seed ids, immutable once written
  data/panel/manifest.jsonl                  one JSON line per seed or run (committed to git)

Snapshots are rebuilt from the cache with `banpanel rebuild`, so a parsing
bug can be fixed after the fact without re-querying Lichess.
"""

from __future__ import annotations

import gzip
import hashlib
import json
import platform
import re
import sys
from datetime import datetime, timezone
from importlib import metadata
from pathlib import Path

import duckdb

SCHEMA_VERSION = 1
PERFS = ("bullet", "blitz", "rapid", "classical", "correspondence")
USERNAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,28}[A-Za-z0-9]$|^[A-Za-z0-9]$")

# ---------------------------------------------------------------- ids / seeds


def normalise_id(name: str) -> str | None:
    """Lichess user ids are lowercased usernames. Returns None for strings lila would reject."""
    s = name.strip()
    if not s or not USERNAME_RE.match(s):
        return None
    return s.lower()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def read_username_file(path: Path) -> list[str]:
    """One username per line, or a CSV whose first column is the username (header allowed)."""
    out = []
    with open(path, encoding="utf-8") as fh:
        for i, line in enumerate(fh):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            first = line.split(",")[0].strip().strip('"')
            if i == 0 and first.lower() in {"username", "user", "user_id", "name"}:
                continue
            out.append(first)
    return out


def load_seed_ids(seed_dir: Path) -> list[str]:
    files = sorted(seed_dir.glob("seed_*.parquet"))
    if not files:
        return []
    con = duckdb.connect()
    rows = con.execute(
        "SELECT DISTINCT user_id FROM read_parquet(?) ORDER BY user_id", [[str(f) for f in files]]
    ).fetchall()
    return [r[0] for r in rows]


# ---------------------------------------------------------------- manifest


def package_versions() -> dict[str, str]:
    out = {"python": sys.version.split()[0], "platform": platform.platform()}
    for pkg in ("duckdb", "requests"):
        try:
            out[pkg] = metadata.version(pkg)
        except metadata.PackageNotFoundError:
            out[pkg] = "not installed"
    return out


def git_commit(root: Path) -> str | None:
    head = root / ".git" / "HEAD"
    try:
        ref = head.read_text().strip()
        if ref.startswith("ref: "):
            p = root / ".git" / ref[5:]
            if p.exists():
                return p.read_text().strip()
            packed = root / ".git" / "packed-refs"
            for line in packed.read_text().splitlines():
                if line.endswith(ref[5:]):
                    return line.split()[0]
            return None
        return ref
    except OSError:
        return None


def append_manifest(path: Path, record: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, sort_keys=True) + "\n")


# ---------------------------------------------------------------- raw cache


def new_run_id() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def batch_path(cache_dir: Path, run_id: str, batch: int) -> Path:
    return cache_dir / run_id / f"batch_{batch:05d}.json.gz"


def write_batch(path: Path, record: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    with gzip.open(tmp, "wt", encoding="utf-8") as fh:
        json.dump(record, fh)
    tmp.replace(path)  # atomic: a crash never leaves a half-written batch


def read_batch(path: Path) -> dict:
    with gzip.open(path, "rt", encoding="utf-8") as fh:
        return json.load(fh)


# ---------------------------------------------------------------- parsing


def _ms_to_iso(ms) -> str | None:
    if ms is None:
        return None
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).isoformat()


def classify(user: dict | None) -> str:
    """open / tos / closed / missing. Closed hides the ToS flag (see api.py)."""
    if user is None:
        return "missing"
    if user.get("disabled"):
        return "closed"
    if user.get("tosViolation"):
        return "tos"
    return "open"


def rows_from_batch(rec: dict) -> list[dict]:
    by_id = {}
    for u in rec["response"]:
        uid = str(u.get("id", "")).lower()
        if uid:
            by_id[uid] = u
    rows = []
    for uid in rec["requested_ids"]:
        u = by_id.get(uid)
        perfs = (u or {}).get("perfs", {}) or {}
        row = {
            "run_id": rec["run_id"],
            "batch": rec["batch"],
            "requested_at": rec["requested_at"],
            "pulled_at": rec["received_at"],
            "user_id": uid,
            "username": (u or {}).get("username"),
            "status": classify(u),
            "returned": u is not None,
            "disabled": bool((u or {}).get("disabled", False)),
            "tos_violation": bool((u or {}).get("tosViolation", False)),
            "created_at": _ms_to_iso((u or {}).get("createdAt")),
            "seen_at": _ms_to_iso((u or {}).get("seenAt")),
            "play_time_total": ((u or {}).get("playTime") or {}).get("total"),
            "title": (u or {}).get("title"),
            "verified": (u or {}).get("verified"),
            "patron": (u or {}).get("patron"),
        }
        for p in PERFS:
            d = perfs.get(p) or {}
            row[f"{p}_games"] = d.get("games")
            row[f"{p}_rating"] = d.get("rating")
            row[f"{p}_rd"] = d.get("rd")
            row[f"{p}_prov"] = d.get("prov", False) if d else None
        rows.append(row)
    return rows


SNAPSHOT_COLUMNS = {
    "run_id": "VARCHAR",
    "batch": "INTEGER",
    "requested_at": "TIMESTAMPTZ",
    "pulled_at": "TIMESTAMPTZ",
    "user_id": "VARCHAR",
    "username": "VARCHAR",
    "status": "VARCHAR",
    "returned": "BOOLEAN",
    "disabled": "BOOLEAN",
    "tos_violation": "BOOLEAN",
    "created_at": "TIMESTAMPTZ",
    "seen_at": "TIMESTAMPTZ",
    "play_time_total": "BIGINT",
    "title": "VARCHAR",
    "verified": "BOOLEAN",
    "patron": "BOOLEAN",
    **{f"{p}_{k}": t for p in PERFS for k, t in
       (("games", "INTEGER"), ("rating", "INTEGER"), ("rd", "INTEGER"), ("prov", "BOOLEAN"))},
}


def write_parquet(rows: list[dict], out: Path, columns: dict[str, str]) -> int:
    """Write rows to Parquet with a fixed schema via DuckDB (no pyarrow needed)."""
    out.parent.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect()
    cols = ", ".join(f'"{c}" {t}' for c, t in columns.items())
    con.execute(f"CREATE TABLE t ({cols})")
    if rows:
        names = list(columns)
        con.executemany(
            f"INSERT INTO t VALUES ({', '.join('?' for _ in names)})",
            [[r.get(c) for c in names] for r in rows],
        )
    tmp = out.with_suffix(".tmp.parquet")
    con.execute(f"COPY t TO '{tmp}' (FORMAT parquet, COMPRESSION zstd)")
    tmp.replace(out)
    return len(rows)


def build_snapshot(cache_dir: Path, snapshot_dir: Path, run_id: str) -> tuple[Path, int]:
    rows = []
    for f in sorted((cache_dir / run_id).glob("batch_*.json.gz")):
        rows.extend(rows_from_batch(read_batch(f)))
    out = snapshot_dir / f"run_{run_id}.parquet"
    n = write_parquet(rows, out, SNAPSHOT_COLUMNS)
    return out, n
