"""Stage: DESCRIBE (prep). Runs prep.sql on one extract slice and writes the analysis CSV.

    python studies/round_numbers/run_prep.py data/games_slice/month=2026-10 out/rn_2026-10.csv [K]

The optional K keeps a 1-in-K subsample of players (by hash, with all of their games), so a
full month fits in R's memory: K = 10 gives about 15-20M rows for a ~90M-game month.
The extract manifest (dump month, bytes read, SHA-256 of those bytes) is copied next to
the CSV so the analysis can record its provenance.
"""
import json
import shutil
import sys
import time
from pathlib import Path

import duckdb

here = Path(__file__).resolve().parent
month_dir, out = Path(sys.argv[1]), Path(sys.argv[2])
k = int(sys.argv[3]) if len(sys.argv) > 3 else 1
player_filter = "TRUE" if k == 1 else f"hash(player) % {k} = 0"
out.parent.mkdir(parents=True, exist_ok=True)
sql = (here / "prep.sql").read_text()
sql = sql.replace("${PARQUET}", str(month_dir / "games.parquet")).replace("${OUT}", str(out))
sql = sql.replace("${PLAYER_FILTER}", player_filter)
t0 = time.time()
con = duckdb.connect()
con.execute("SET preserve_insertion_order = false")
con.execute(sql)
shutil.copy(month_dir / "manifest.json", out.with_suffix(".manifest.json"))
meta = {"prep_sql": "studies/round_numbers/prep.sql", "duckdb": duckdb.__version__,
        "elapsed_s": round(time.time() - t0, 1), "input": str(month_dir),
        "player_subsample_1_in": k}
out.with_suffix(".prep.json").write_text(json.dumps(meta, indent=2))
print(f"wrote {out} in {meta['elapsed_s']} s")
