"""WRANGLE -> DESCRIBE -> INFER plumbing test on the pipeline's synthetic world (NOT real data).

Builds a Study 1 database with the unchanged pipeline (pipeline/tests/synth.py + fairplay.cohort),
runs studies/retention/sql/wrangle.sql on it, exports the tables to CSV and runs the R runners on
them (tests/run_e2e.R). This checks that the SQL output columns are what the R code expects. The
synthetic world has no retention effect and few accounts, so estimates are meaningless; models
that cannot be fitted are skipped and reported, as on real data.

    PYTHONPATH=pipeline python -m pytest -q studies/retention/tests
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import duckdb
import pytest

ROOT = Path(__file__).resolve().parents[3]
sys.path[:0] = [str(ROOT / "pipeline"), str(ROOT / "pipeline" / "tests")]
fairplay = pytest.importorskip("fairplay")
from fairplay import cohort  # noqa: E402
from fairplay.extract import run_extract  # noqa: E402
from synth import simulate, write_months  # noqa: E402

from test_wrangle import SQL, render  # noqa: E402


def test_end_to_end(tmp_path):
    by_month, _ = simulate(cohort_month="2025-03", lookback=1, followup=2, n_established=300, n_new=600)
    for m, p in write_months(by_month, tmp_path / "dumps").items():
        run_extract(m, tmp_path / "games", file=p, skip_published_hash=True)
    srcs = tmp_path / "game_sources.parquet"
    duckdb.sql(f"""COPY (SELECT game_id, CASE WHEN event_kind = 'tournament' THEN 'arena'
                                             WHEN hash(game_id) % 7 = 0 THEN 'lobby' ELSE 'pool' END AS source
                        FROM read_parquet('{tmp_path}/games/month=*/games.parquet', hive_partitioning = true))
                  TO '{srcs}' (FORMAT parquet)""")
    cfg = cohort.load_config(ROOT / "pipeline" / "config" / "study1.toml",
                             {"data.games_root": str(tmp_path / "games"), "cohort.lookback_months": 1,
                              "cohort.months": ["2025-03"], "data.temp_dir": str(tmp_path / "duck"),
                              "data.exclude_players_file": "", "data.game_sources": str(srcs)})
    man = cohort.build(cfg, out_dir=tmp_path / "s1")

    con = duckdb.connect(str(tmp_path / "ret.duckdb"))
    con.execute(f"ATTACH '{man['outputs']['duckdb']}' AS s1 (READ_ONLY)")
    con.execute(render(SQL.read_text(), games_glob=str(tmp_path / "games" / "month=*" / "games.parquet"),
                       tau="2025-06-01 00:00:00", K=10, landmark_days=21, mirror_N=20, mirror_days=30, jmax=15))
    n = dict(con.execute("SELECT label, n FROM ret_flow").fetchall())
    assert n["base cohort B (Study 1 steps 1-4)"] > 100
    assert con.execute("SELECT count(*) FROM ret_accounts WHERE y30 IS NULL").fetchone()[0] == 0
    csv = tmp_path / "csv"
    csv.mkdir()
    for t in ["ret_accounts", "ret_landmark", "ret_mirror", "ret_games", "ret_flow"]:
        con.execute(f"COPY {t} TO '{csv / (t + '.csv')}' (HEADER)")
    con.close()
    r = subprocess.run(["Rscript", str(Path(__file__).with_name("run_e2e.R")), str(csv)],
                       cwd=ROOT, capture_output=True, text=True, timeout=600)
    print(r.stdout[-4000:], r.stderr[-4000:])
    assert r.returncode == 0
    assert "E2E OK" in r.stdout
