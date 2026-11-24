"""Stage: WRANGLE (data collection; reads ban outcomes, blinded by default).

Polite client for POST /api/users (bulk user lookup).

Facts this relies on (lila master, verified in source 2026-11-24; see
docs/data_facts.md once merged):
  * up to 300 comma-separated ids in a text/plain body; extra ids are dropped;
  * closed accounts come back as {id, username, disabled: true} only
    (no tosViolation even if the account was marked);
  * tosViolation is present only on open accounts and means an engine OR a
    boost mark;
  * ids that do not exist are omitted from the response (inferred from the
    query, not yet tested live);
  * rate limit: 1,500 credits / 10 min and 20,000 / day per IP and per user,
    with cost floor(n/3) anonymous, floor(n/9) with a token, minimum 1;
  * on HTTP 429 the docs say to wait at least a minute.
"""

from __future__ import annotations

import time
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Callable

import requests

from .config import Config


class RetriesExhausted(RuntimeError):
    pass


@dataclass
class BatchResult:
    requested_ids: list[str]
    requested_at: str
    received_at: str
    status_code: int
    attempts: int
    users: list[dict]


def utcnow_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


@dataclass
class UsersClient:
    cfg: Config
    sleep: Callable[[float], None] = time.sleep
    clock: Callable[[], float] = time.monotonic
    session: requests.Session = field(default_factory=requests.Session)
    _last_request: float | None = None
    log: Callable[[str], None] = print

    def __post_init__(self) -> None:
        self.token = self.cfg.token()
        self.session.headers.update(
            {"User-Agent": self.cfg.user_agent, "Content-Type": "text/plain", "Accept": "application/json"}
        )
        if self.token:
            self.session.headers["Authorization"] = f"Bearer {self.token}"

    @property
    def authenticated(self) -> bool:
        return self.token is not None

    @property
    def users_per_10min(self) -> int:
        return self.cfg.users_per_10min_auth if self.authenticated else self.cfg.users_per_10min_anon

    @property
    def users_per_day(self) -> int:
        return self.cfg.users_per_day_auth if self.authenticated else self.cfg.users_per_day_anon

    def interval_for(self, n: int) -> float:
        """Seconds between request starts so that n-user batches stay inside the 10-min budget."""
        return max(self.cfg.min_interval_s, 600.0 * n / self.users_per_10min)

    def _pace(self, n: int) -> None:
        if self._last_request is not None:
            wait = self.interval_for(n) - (self.clock() - self._last_request)
            if wait > 0:
                self.sleep(wait)
        self._last_request = self.clock()

    def fetch(self, ids: list[str]) -> BatchResult:
        if not 1 <= len(ids) <= self.cfg.batch_size:
            raise ValueError(f"batch of {len(ids)} ids; must be 1..{self.cfg.batch_size}")
        url = f"{self.cfg.base_url}/api/users"
        params = {"profile": "true" if self.cfg.profile else "false"}
        body = ",".join(ids)
        backoff = self.cfg.backoff_initial_s
        for attempt in range(1, self.cfg.max_retries + 1):
            self._pace(len(ids))
            requested_at = utcnow_iso()
            try:
                resp = self.session.post(url, params=params, data=body.encode(), timeout=self.cfg.timeout_s)
            except requests.RequestException as e:  # network trouble: back off and retry
                self.log(f"  network error ({type(e).__name__}); retry {attempt} in {backoff:.0f}s")
                self.sleep(backoff)
                backoff = min(backoff * 2, self.cfg.backoff_max_s)
                continue
            received_at = utcnow_iso()
            if resp.status_code == 200:
                users = resp.json()
                if not isinstance(users, list):
                    raise ValueError(f"unexpected response type {type(users).__name__}")
                return BatchResult(ids, requested_at, received_at, 200, attempt, users)
            if resp.status_code == 429 or resp.status_code >= 500:
                ra = resp.headers.get("Retry-After")
                wait = max(backoff, float(ra)) if ra and ra.isdigit() else backoff
                self.log(f"  HTTP {resp.status_code}; retry {attempt} in {wait:.0f}s")
                self.sleep(wait)
                backoff = min(backoff * 2, self.cfg.backoff_max_s)
                continue
            # 4xx other than 429: a bug on our side (bad token, bad body). Do not hammer.
            raise RuntimeError(f"HTTP {resp.status_code} from {url}: {resp.text[:300]}")
        raise RetriesExhausted(f"gave up after {self.cfg.max_retries} attempts")
