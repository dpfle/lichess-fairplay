"""Stage: DESCRIBE (descriptive summaries, outcome-free). Called by `fairplay cohort`.

Markdown count tables for a cohort run (outcome-free)."""
from __future__ import annotations

import datetime as dt


def md_table(con, sql: str, floatfmt: str = "{:.3f}") -> str:
    cur = con.execute(sql)
    cols = [d[0] for d in cur.description]
    rows = cur.fetchall()
    if not rows:
        return "_(no rows)_\n"

    def fmt(v):
        if v is None:
            return ""
        if isinstance(v, bool):
            return "yes" if v else "no"
        if isinstance(v, float):
            return floatfmt.format(v)
        if isinstance(v, int):
            return f"{v:,}"
        return str(v)

    out = ["| " + " | ".join(cols) + " |", "|" + "---|" * len(cols)]
    out += ["| " + " | ".join(fmt(v) for v in r) + " |" for r in rows]
    return "\n".join(out) + "\n"


def render(con, cfg: dict, inputs: dict, missing: list, incomplete: list) -> str:
    c, e = cfg["cohort"], cfg["exposure"]
    K, N = e["K_primary"], e["N_primary"]
    parts = [
        "# Study 1 cohort run: outcome-free count tables",
        "",
        f"Generated {dt.datetime.now(dt.timezone.utc):%Y-%m-%d %H:%M UTC}. Cohort month(s): "
        f"{', '.join(c['months'])}; lookback {c['lookback_months']} month(s); follow-up "
        f"{c['followup_months']} month(s); perf {c['perf']}; K = {K} (grid {e['K']}); N = {N} (grid {e['N']}).",
        "",
        "No ban/API outcome was read. 'Rules infraction' terminations are "
        + ("masked and never counted." if cfg["blind"]["mask_rules_infraction"] else "**not masked**."),
        "",
    ]
    if missing or incomplete:
        parts += ["> **Warning:** " + (f"missing input months {missing}. " if missing else "")
                  + (f"byte-capped (incomplete) input months {incomplete}: counts below are a plumbing "
                     "check only, not estimates." if incomplete else ""), ""]
    parts += ["## Inputs", "", "| month | rows | complete file | SHA-256 verified |", "|---|---|---|---|"]
    for m, v in sorted(inputs.items()):
        parts.append(f"| {m} | {v.get('rows') if v.get('rows') is not None else ''} | {v.get('complete_file')} "
                     f"| {v.get('sha256_verified')} |")
    parts += ["", "## Eligibility flow (plan §3.4)", "", md_table(con, "SELECT * FROM flow ORDER BY cohort_month, step")]

    parts += ["## Start check on the first rapid game (step 3)", "",
              "`not_1500`: pre-game rating is not 1500, so the perf was used before. `fail`: RatingDiff outside "
              "the Glicko-2 band for a fresh RD-500 rating. Shown for candidates that pass step 2.", "",
              md_table(con, """
                SELECT a.cohort_month, start_status, count(*) AS accounts
                FROM accounts a JOIN accounts_flags f USING (cohort_month, player)
                WHERE f.e2_new_account AND f.e2b_first_game_is_perf
                GROUP BY ALL ORDER BY ALL""")]

    parts += ["## Primary cohort: exposure distribution", "",
              f"Primary cohort = steps 2-6 passed (K = {K}, N = {N}).", "",
              md_table(con, f"""
                SELECT count(*) AS accounts,
                       avg(A_points_dropped) AS mean_A, stddev_samp(A_points_dropped) AS sd_A,
                       quantile_cont(A_points_dropped, 0.25) AS A_p25, quantile_cont(A_points_dropped, 0.5) AS A_p50,
                       quantile_cont(A_points_dropped, 0.75) AS A_p75,
                       avg(A_expected_minus_actual) AS mean_A_a, avg(A_losses) AS mean_A_b,
                       avg(A_opp_minus_settled) AS mean_A_c, avg(A_longest_loss_streak) AS mean_A_s,
                       avg(S{N}) AS mean_S{N}, stddev_samp(S{N}) AS sd_S{N},
                       avg(activity_all) AS mean_activity_30d, avg(arena_share) AS mean_arena_share,
                       avg(swiss_share) AS mean_swiss_share, avg(non_pool_share) AS mean_non_pool_share,
                       avg((n_source_known_K = K)::INT) AS share_sources_complete,
                       avg(sandbag_flag::INT) AS share_sandbag_flag
                FROM primary_cohort""", "{:.2f}"),
              "Histogram of A (points dropped in the first K games):", "",
              md_table(con, """
                SELECT A_points_dropped AS A, count(*) AS accounts FROM primary_cohort GROUP BY 1 ORDER BY 1""", "{:.1f}"),
              "Residual spread of A within settled-rating bands (what the design uses):", "",
              md_table(con, f"""
                SELECT CASE WHEN S{N} < 1200 THEN '<1200' WHEN S{N} < 1500 THEN '1200-1499' ELSE '>=1500' END AS S{N}_band,
                       count(*) AS accounts, avg(A_points_dropped) AS mean_A, stddev_samp(A_points_dropped) AS sd_A
                FROM primary_cohort GROUP BY 1 ORDER BY 1""", "{:.2f}")]

    parts += ["## Reverse-causation and sandbagging screens (steps 6-7)", "",
              md_table(con, f"""
                SELECT x.cohort_month, x.K, count(*) AS accounts_with_K_games,
                       sum(rc_flag::INT) AS rc_flag_2100, sum(rc_flag_alt::INT) AS rc_flag_1900,
                       sum(rc_flag_strict::INT) AS rc_flag_strict_0p8_1800,
                       sum(sandbag_flag::INT) AS sandbag_flag,
                       sum((n_plies_known_K < x.K)::INT) AS accounts_missing_plies
                FROM exposure x JOIN accounts_flags f USING (cohort_month, player)
                WHERE f.e2_new_account AND f.e2b_first_game_is_perf AND f.e3b_start_check AND f.e4_not_bot
                  AND f.e4b_not_excluded
                GROUP BY ALL ORDER BY ALL""")]

    parts += ["## |RatingDiff| by game index (choice of K)", "",
              "Accounts passing steps 2-4. Game index after BOT-opponent games are removed.", "",
              md_table(con, """
                SELECT cohort_month, idx, games, median_abs_diff, p90_abs_diff, mean_rating_change_from_1500
                FROM diag_diff_decay WHERE idx IN (1,2,3,4,5,6,8,10,12,15,20,25,30,40,50)
                ORDER BY ALL""", "{:.1f}")]

    parts += ["## Survival to N by early adversity (selection on N)", "",
              f"Accounts passing steps 2-4 with at least K games. Share reaching each N by the deadline.", "",
              md_table(con, f"SELECT * FROM diag_survival WHERE K = {K} ORDER BY ALL")]

    parts += ["## Pairing offset of game 1 by start time (plan §7 balance, descriptive)", "",
              "Z1 = first opponent's pre-game rating minus 1500. `_pool` columns use only accounts whose "
              "first counted game has API source `pool` (empty until `fairplay sources` has run).", "",
              md_table(con, "SELECT * FROM diag_balance ORDER BY ALL", "{:.1f}")]

    parts += ["## Data-quality diagnostics (candidates' raw rapid sequences)", "",
              "`chain_breaks`: pre-game rating differs from the previous game's rating + RatingDiff "
              "(rating refunds, missed games, or ordering errors). `ts_ties`: same second as the previous game.", "",
              md_table(con, """
                SELECT cohort_month, sum(games) AS games, sum(checkable) AS chain_checkable,
                       sum(chain_breaks) AS chain_breaks, sum(chain_breaks) / nullif(sum(checkable), 0) AS break_rate,
                       sum(ts_ties) AS ts_ties, sum(diff_missing) AS diff_missing
                FROM diag_chain GROUP BY ALL ORDER BY ALL""", "{:.4f}"),
              md_table(con, """
                SELECT cohort_month,
                       sum((n_bot_opp_games > 0)::INT) AS accounts_with_bot_opponent_games,
                       sum(n_bot_opp_games) AS bot_opponent_games_dropped,
                       sum((n_diff_missing > 0)::INT) AS accounts_with_missing_diff,
                       sum((NOT activity_window_complete)::INT) AS accounts_activity_window_truncated
                FROM accounts GROUP BY ALL ORDER BY ALL""")]
    return "\n".join(parts) + "\n"
