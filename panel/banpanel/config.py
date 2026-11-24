"""Stage: WRANGLE (data collection; reads ban outcomes, blinded by default).

Load and validate the panel configuration (TOML)."""

from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_CONFIG = REPO_ROOT / "panel" / "config.toml"


@dataclass(frozen=True)
class Config:
    seed_dir: Path
    snapshot_dir: Path
    derived_dir: Path
    cache_dir: Path
    manifest: Path
    lock_file: Path
    base_url: str
    user_agent: str
    token_env: str
    token_file: str
    batch_size: int
    profile: bool
    timeout_s: float
    users_per_10min_auth: int
    users_per_10min_anon: int
    users_per_day_auth: int
    users_per_day_anon: int
    min_interval_s: float
    backoff_initial_s: float
    backoff_max_s: float
    max_retries: int
    blind: bool
    source: Path

    def token(self) -> str | None:
        """Token from the environment first, then from token_file. None = anonymous."""
        tok = os.environ.get(self.token_env, "").strip() if self.token_env else ""
        if not tok and self.token_file:
            p = Path(self.token_file).expanduser()
            if p.exists():
                tok = p.read_text().strip()
        return tok or None


def _resolve(root: Path, p: str) -> Path:
    q = Path(p).expanduser()
    return q if q.is_absolute() else (root / q)


def load_config(path: str | Path | None = None, root: Path | None = None) -> Config:
    path = Path(path) if path else DEFAULT_CONFIG
    root = root or REPO_ROOT
    with open(path, "rb") as fh:
        raw = tomllib.load(fh)
    p, a, r, v = raw["paths"], raw["api"], raw["rate"], raw.get("privacy", {})
    bs = int(a.get("batch_size", 300))
    if not 1 <= bs <= 300:
        raise ValueError("api.batch_size must be between 1 and 300 (documented maximum)")
    return Config(
        seed_dir=_resolve(root, p["seed_dir"]),
        snapshot_dir=_resolve(root, p["snapshot_dir"]),
        derived_dir=_resolve(root, p["derived_dir"]),
        cache_dir=_resolve(root, p["cache_dir"]),
        manifest=_resolve(root, p["manifest"]),
        lock_file=_resolve(root, p["lock_file"]),
        base_url=a["base_url"].rstrip("/"),
        user_agent=a["user_agent"],
        token_env=a.get("token_env", ""),
        token_file=a.get("token_file", ""),
        batch_size=bs,
        profile=bool(a.get("profile", False)),
        timeout_s=float(a.get("timeout_s", 60)),
        users_per_10min_auth=int(r["users_per_10min_auth"]),
        users_per_10min_anon=int(r["users_per_10min_anon"]),
        users_per_day_auth=int(r["users_per_day_auth"]),
        users_per_day_anon=int(r["users_per_day_anon"]),
        min_interval_s=float(r.get("min_interval_s", 2.0)),
        backoff_initial_s=float(r.get("backoff_initial_s", 65)),
        backoff_max_s=float(r.get("backoff_max_s", 900)),
        max_retries=int(r.get("max_retries", 8)),
        blind=bool(v.get("blind", True)),
        source=Path(path).resolve(),
    )
