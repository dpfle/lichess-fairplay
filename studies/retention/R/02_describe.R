# DESCRIBE. Study 2 (retention): outcome-free checks (plan §6.3), then, only once the plan is tagged,
# outcome descriptives.
#   Rscript studies/retention/R/02_describe.R
# Writes <out_dir>/describe_outcome_free.md and, after the tag, describe_outcomes.md.
source("studies/retention/R/config.R")
source("studies/retention/R/retention_lib.R")
source("studies/retention/R/retention_run.R")
source("studies/retention/R/load.R")

tb <- load_ret_tables(cfg$out_dir)
s <- make_sets(tb$acc, tb$land, tb$mirror, tb$games, K = cfg$K, landmark_days = cfg$landmark_days)
of <- c(list(flow = tb$flow), describe_outcome_free(s))
write_md_tables(of, file.path(cfg$out_dir, "describe_outcome_free.md"),
                "Study 2 (retention): outcome-free checks (DESCRIBE)",
                "No retention outcome is used in this file (plan §6.3, §11).")
message("wrote describe_outcome_free.md")

tag_ok <- tryCatch({ require_prereg_tag(); TRUE }, error = function(e) { message(conditionMessage(e)); FALSE })
if (tag_ok) {
  P <- s$P; L <- s$L
  P$z1_quintile <- ntile(P$z1, 5)
  L$A_tertile <- ntile(L$A, 3)
  oc <- list(
    by_z1_quintile = P |> group_by(z1_quintile) |>
      summarise(n = n(), z1_min = min(z1), z1_max = max(z1), y7 = mean(y7, na.rm = TRUE),
                y30 = mean(y30, na.rm = TRUE), g60_mean = mean(g60, na.rm = TRUE),
                y60 = mean(y60, na.rm = TRUE), .groups = "drop") |> as.data.frame(),
    landmark_by_A_and_RK = L |> group_by(R_K_band, A_tertile) |>
      summarise(n = n(), A_mean = mean(A), y30 = mean(y30, na.rm = TRUE), .groups = "drop") |> as.data.frame(),
    overall = data.frame(set = c("B", "P", "L"), n = c(nrow(s$acc), nrow(P), nrow(L)),
                         y30 = c(mean(s$acc$y30, na.rm = TRUE), mean(P$y30, na.rm = TRUE), mean(L$y30, na.rm = TRUE))))
  write_md_tables(oc, file.path(cfg$out_dir, "describe_outcomes.md"), "Study 2 (retention): outcome descriptives (DESCRIBE)",
                  "Retention means rated standard play in any speed (plan §4). Removals for cheating are included (S2).")
  message("wrote describe_outcomes.md")
}
