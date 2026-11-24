"""Stage: WRANGLE (data processing, outcome-free). Shared helpers for every pipeline step.

Shared helpers: months, provenance, manifests."""
from __future__ import annotations

import datetime as dt
import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
DB_BASE = os.environ.get("LICHESS_DB_BASE", "https://database.lichess.org/standard")
USER_AGENT = os.environ.get("LICHESS_UA", "lichess-fairplay research pipeline (python-urllib)")


def now_utc() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def stamp() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def parse_month(m: str) -> tuple[int, int]:
    y, mo = m.split("-")
    y, mo = int(y), int(mo)
    if not (1 <= mo <= 12 and len(m) == 7):
        raise ValueError(f"bad month {m!r}, expected YYYY-MM")
    return y, mo


def add_months(m: str, k: int) -> str:
    y, mo = parse_month(m)
    i = y * 12 + (mo - 1) + k
    return f"{i // 12:04d}-{i % 12 + 1:02d}"


def month_start(m: str) -> dt.datetime:
    y, mo = parse_month(m)
    return dt.datetime(y, mo, 1)


def dump_filename(month: str) -> str:
    return f"lichess_db_standard_rated_{month}.pgn.zst"


def _cmd_version(cmd: list[str]) -> str | None:
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        txt = (out.stdout or out.stderr).strip().splitlines()
        return txt[0] if txt else None
    except (OSError, subprocess.SubprocessError):
        return None


def git_state() -> dict:
    def g(*a):
        try:
            return subprocess.run(["git", "-C", str(REPO_ROOT), *a], capture_output=True,
                                  text=True, timeout=10).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            return None
    return {"commit": g("rev-parse", "HEAD"), "dirty": bool(g("status", "--porcelain", "--untracked-files=no"))}


def versions(awk: str | None = None) -> dict:
    v = {"python": platform.python_version(), "platform": platform.platform()}
    for mod in ("pyarrow", "duckdb"):
        try:
            v[mod] = __import__(mod).__version__
        except ImportError:
            v[mod] = None
    v["zstd"] = _cmd_version(["zstd", "--version"])
    if awk:
        v["awk"] = _cmd_version([awk, "-W", "version"]) or _cmd_version([awk, "--version"])
        v["awk_path"] = shutil.which(awk)
    return v


def pick_awk(requested: str | None = None) -> str:
    if requested:
        if shutil.which(requested) is None:
            sys.exit(f"awk {requested!r} not found")
        return requested
    for a in ("mawk", "awk", "gawk"):
        if shutil.which(a):
            return a
    sys.exit("no awk found (Debian: sudo apt install mawk)")


def sha256_file(path: Path, bufsize: int = 1 << 22) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(bufsize):
            h.update(chunk)
    return h.hexdigest()


def write_json(path: Path, obj) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, indent=2, default=str) + "\n")
    tmp.replace(path)
