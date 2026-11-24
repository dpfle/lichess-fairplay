# Stage: INFER (models and estimation; reads outcome data)
# run_infer.R
#
# Runs every pre-registered Study 1 analysis (docs/analysis_plan.md v1.0):
# primary model and effect sizes (§8.1-8.2), dose-response (§8.3), effect
# modification (§8.4), multinomial (§6.1), natural experiment (§7),
# robustness R1-R11 (§9) and the detection bias analysis (§10), then writes
# tables, figures, results.md and manifest.json to --out.
#
# Usage (from the repo root):
#   Rscript R/study1/run_infer.R --run data/study1/cohort_2025-03_05 \
#       --outcomes data/outcomes/pull_T.parquet [--outcomes2 data/outcomes/pull_T3.parquet] \
#       [--run-r7 data/study1/cohort_2025-03_05_lookback6] --out results/study1 \
#       [--B 2000] [--M 50] [--B-cf 200] [--fast] [--label "..."]
#
# --fast uses B = 200, M = 10, B_cf = 50 (smoke runs). The defaults are the plan's values.

args_parse <- function(a = commandArgs(trailingOnly = TRUE)) {
  o <- list(run = NULL, outcomes = NULL, outcomes2 = NULL, run_r7 = NULL, out = "results/study1",
            B = 2000, M = 50, B_cf = 200, label = "", seed = 20261124)
  i <- 1
  while (i <= length(a)) {
    k <- sub("^--", "", a[i]); k <- gsub("-", "_", k)
    if (k == "fast") { o$B <- 200; o$M <- 10; o$B_cf <- 50; i <- i + 1; next }
    o[[k]] <- a[i + 1]; i <- i + 2
  }
  for (k in c("B", "M", "B_cf", "seed")) o[[k]] <- as.numeric(o[[k]])
  if (is.null(o$run) || is.null(o$outcomes)) stop("--run and --outcomes are required")
  o
}

here_dir <- function() {
  f <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
  if (length(f)) dirname(normalizePath(f[1])) else "R/study1"
}

join_outcomes <- function(d, outc) {
  m <- match(d$player, outc$player)
  if (anyNA(m)) warning(sum(is.na(m)), " cohort accounts absent from the outcome file; coded not_returned")
  d$outcome <- ifelse(is.na(m), "not_returned", outc$outcome[m])
  d
}

#' One primary-model fit on a variant analysis set. Spline knots are recomputed
#' on the variant's eligible set (all outcome levels), before the outcome is used.
variant_fit <- function(tabs, outc, label, family, ..., activity = TRUE, a_col = "A", subset = NULL) {
  d <- build_set(tabs, ...)
  if (!is.null(subset)) d <- d[subset(d), ]
  spec <- make_spec(d)
  d <- join_outcomes(d, outc)
  o <- d[d$outcome %in% c("open_clean", "open_tos"), ]
  f <- fit_primary(o, spec, as.numeric(o$outcome == "open_tos"), label, activity = activity, a_col = a_col)
  cbind(family = family, f$row)
}

run_all <- function(tabs, outc, opt, outc2 = NULL, tabs_r7 = NULL, log = message) {
  set.seed(opt$seed)
  R <- list()
  # ---- primary analysis set (K = 10, N = 20, 2100 screen) ----
  d_all <- build_set(tabs, 10, 20)
  spec <- make_spec(d_all)                         # fixed before the outcome join
  d_all <- join_outcomes(d_all, outc)
  R$outcome_counts <- as.data.frame(table(outcome = factor(d_all$outcome, OUTCOME_LEVELS)))
  d <- d_all[d_all$outcome %in% c("open_clean", "open_tos"), ]
  y <- as.numeric(d$outcome == "open_tos")
  log("primary: n = ", nrow(d), ", flagged = ", sum(y))
  fp <- fit_primary(d, spec, y)
  pr <- fp$row
  pr$OR_per_SD <- exp(pr$theta * pr$sd_A); pr$OR_per_SD_lo <- exp(pr$lo95 * pr$sd_A)
  pr$OR_per_SD_hi <- exp(pr$hi95 * pr$sd_A)
  pr$lower_one_sided_97.5 <- pr$lo95
  pr$reject_H0 <- pr$lo95 > 0
  R$primary <- pr
  iqr <- unname(diff(quantile(d$A, c(.25, .75))))
  log("g-computation RD, B = ", opt$B)
  R$gcomp <- gcomp_rd(fp, d, B = opt$B, seed = opt$seed)
  R$dose <- dose_response(d, spec, y)
  R$effect_mod <- effect_modification(d, spec, y)
  R$effect_mod_wald <- attr(R$effect_mod, "wald")
  R$multinomial <- tryCatch(multinomial_fit(d_all, spec), error = function(e) data.frame(error = conditionMessage(e)))

  # ---- §7 natural experiment ----
  log("natural experiment")
  ne1 <- natural_experiment(d, spec, y, "Z1_offset_game1_pool", B_cf = opt$B_cf, seed = opt$seed)
  ne2 <- natural_experiment(d, spec, y, "Z_mean_offset_pool", B_cf = opt$B_cf, seed = opt$seed)
  R$ne_balance <- rbind(ne1$balance, ne2$balance)
  R$ne_estimates <- rbind(ne1$estimates, ne2$estimates)

  # ---- §9 robustness ----
  log("robustness R1-R5, R7, R11")
  rob <- list(cbind(family = "primary", pr[, names(fp$row)]))
  for (a in c("A_expected_minus_actual", "A_losses", "A_opp_minus_settled", "A_longest_loss_streak"))
    rob[[length(rob) + 1]] <- variant_fit(tabs, outc, a, "R1 exposure", 10, 20, a_col = a)
  for (K in c(5, 10, 15)) for (N in c(15, 20, 30, 50)) if (N >= K + 5 && !(K == 10 && N == 20))
    rob[[length(rob) + 1]] <- variant_fit(tabs, outc, sprintf("K=%d, N=%d", K, N), "R2 K x N", K, N)
  for (rc in c("none", "alt", "strict"))
    rob[[length(rob) + 1]] <- variant_fit(tabs, outc, paste("screen:", rc), "R3 reverse causation", 10, 20, rc = rc)
  rob[[length(rob) + 1]] <- variant_fit(tabs, outc, "no sandbag-flagged", "R4 sandbagging", 10, 20,
                                        subset = function(x) !(x$sandbag_flag %in% TRUE))
  rob[[length(rob) + 1]] <- variant_fit(tabs, outc, "S at game K+5", "R5 post-exposure", 10, 20, settled = "K5")
  rob[[length(rob) + 1]] <- variant_fit(tabs, outc, "activity omitted", "R5 post-exposure", 10, 20, activity = FALSE)
  rob[[length(rob) + 1]] <- variant_fit(tabs, outc, "prior non-rapid allowed", "R7 cohort", 10, 20, relax_step2 = TRUE)
  rob[[length(rob) + 1]] <- variant_fit(tabs, outc, "first game has RatingDiff", "R7 cohort", 10, 20, require_diff_g1 = TRUE)
  if (!is.null(tabs_r7))
    rob[[length(rob) + 1]] <- variant_fit(tabs_r7, outc, "lookback 6 months", "R7 cohort", 10, 20)
  mix <- untrusted_mixture(d_all, spec)
  R$r11_mixture <- mix$summary
  keep_players <- d_all$player[!(mix$post > 0.5) | is.na(mix$post)]
  rob[[length(rob) + 1]] <- variant_fit(tabs, outc, "untrusted component excluded", "R11 untrusted pairing", 10, 20,
                                        subset = function(x) x$player %in% keep_players)
  if (!is.null(outc2))
    rob[[length(rob) + 1]] <- variant_fit(tabs, outc2, "second pull T+3", "R8 detection lag", 10, 20)
  R$robustness <- do.call(rbind, rob)

  log("R6 closure MI, M = ", opt$M)
  R$r6_closure <- closure_mi(d_all, spec, M = opt$M, seed = opt$seed)
  R$r6_extremes <- attr(R$r6_closure, "extremes")
  R$r9_evalue <- evalues(pr, iqr, mean(y))
  R$r10_rules_infraction <- rules_infraction_table(d, tabs$games_ri)

  # ---- §10 bias analysis ----
  log("bias analysis")
  R$bias_shift <- bias_shift(pr, iqr)
  R$bias_tipping <- attr(R$bias_shift, "tipping")
  R$bias_exact <- bias_exact(d, spec, y)
  R$bias_prob <- bias_probabilistic(pr, seed = opt$seed)
  R$meta <- list(iqr_A = iqr, n_open = nrow(d), n_all = nrow(d_all), flag_rate = mean(y))
  R
}

# --------------------------------------------------------------------------- #
# output

fmt <- function(df, digits = 4) {
  df <- as.data.frame(df)
  num <- vapply(df, is.numeric, TRUE)
  df[num] <- lapply(df[num], function(v) signif(v, digits))
  hdr <- paste("|", paste(names(df), collapse = " | "), "|")
  sep <- paste("|", paste(rep("---", ncol(df)), collapse = " | "), "|")
  rows <- apply(df, 1, function(r) paste("|", paste(r, collapse = " | "), "|"))
  paste(c(hdr, sep, rows), collapse = "\n")
}

write_results <- function(R, out, opt, extra_md = NULL) {
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  tabs <- R[vapply(R, is.data.frame, TRUE)]
  for (nm in names(tabs)) readr::write_csv(tabs[[nm]], file.path(out, paste0(nm, ".csv")))
  # specification curve (§9, R1-R7 and R11) and dose-response (§8.3)
  rb <- R$robustness
  rb <- rb[order(rb$theta), ]; rb$rank <- seq_len(nrow(rb))
  rb$is_primary <- rb$family == "primary"
  g <- ggplot2::ggplot(rb, ggplot2::aes(rank, OR, ymin = OR_lo, ymax = OR_hi, colour = family)) +
    ggplot2::geom_hline(yintercept = 1, linetype = 2) + ggplot2::geom_pointrange(size = 0.3) +
    ggplot2::geom_point(data = rb[rb$is_primary, ], colour = "black", size = 3, shape = 21, stroke = 1.2) +
    ggplot2::scale_y_log10() + ggplot2::labs(x = "specification (ranked by estimate)",
      y = "OR per game-point, detected cheating (ToS flag)", title = paste("Specification curve", opt$label)) +
    ggplot2::theme_minimal()
  ggplot2::ggsave(file.path(out, "spec_curve.png"), g, width = 8, height = 4.5, dpi = 150)
  g2 <- ggplot2::ggplot(R$dose, ggplot2::aes(A, risk, ymin = lo95, ymax = hi95)) +
    ggplot2::geom_ribbon(alpha = 0.2) + ggplot2::geom_line() +
    ggplot2::labs(x = "A: points dropped in first K = 10 games", y = "standardised P(ToS flag)",
                  title = paste("Dose-response, detected cheating (ToS flag)", opt$label)) + ggplot2::theme_minimal()
  ggplot2::ggsave(file.path(out, "dose_response.png"), g2, width = 6, height = 4, dpi = 150)

  P <- R$primary
  md <- c(paste0("# Study 1 INFER results", if (nzchar(opt$label)) paste0(" (", opt$label, ")")),
    "", "All quantities are about **detected cheating (ToS flag)**, not cheating (plan §1).", "",
    sprintf("**Primary (§8.1-8.2):** OR per game-point %.3f (95%% CI %.3f to %.3f); one-sided 97.5%% lower bound on theta %.4f; H0 %s at alpha = 0.025. n = %d open accounts, %d flagged.",
            P$OR, P$OR_lo, P$OR_hi, P$lo95, if (P$reject_H0) "rejected" else "not rejected", P$n, P$events),
    "", "## Outcome counts", fmt(R$outcome_counts), "", "## Primary", fmt(R$primary),
    "", "## g-computation RD (75th vs 25th pct of A)", fmt(R$gcomp),
    "", "## Effect modification by rating band (§8.4)", fmt(R$effect_mod),
    sprintf("Wald test of equal slopes: chi2 = %.2f on %d df, p = %.3g (not confirmatory).",
            R$effect_mod_wald[1], as.integer(R$effect_mod_wald[2]), R$effect_mod_wald[3]),
    "", "## Multinomial, reference open_clean (§6.1)", fmt(R$multinomial),
    "", "## Natural experiment (§7)", fmt(R$ne_balance), "", fmt(R$ne_estimates),
    "", "## Robustness R1-R5, R7, R8, R11 (§9)", "![spec curve](spec_curve.png)", "",
    fmt(R$robustness[, c("family", "spec", "n", "events", "theta", "se", "OR", "OR_lo", "OR_hi")]),
    "", "R11 mixture:", fmt(R$r11_mixture),
    "", "## R6 closure tipping grid", fmt(R$r6_closure), "", fmt(R$r6_extremes),
    "", "## R9 E-values", fmt(R$r9_evalue), "", "## R10 rules infraction (descriptive)", fmt(R$r10_rules_infraction),
    "", "## §10 bias analysis: deterministic shift", fmt(R$bias_shift), "", "Tipping points:", fmt(R$bias_tipping),
    "", "## §10 exact correction (ML and 1/Se weighting)", fmt(R$bias_exact),
    "", "## §10 probabilistic", fmt(R$bias_prob), "", "## Dose-response (§8.3)", "![dose](dose_response.png)",
    extra_md)
  writeLines(md, file.path(out, "results.md"))
  invisible(md)
}

sha256 <- function(p) {
  if (is.null(p) || !file.exists(p) || dir.exists(p)) return(NA_character_)
  r <- tryCatch(system2("sha256sum", shQuote(p), stdout = TRUE), error = function(e) NA_character_)
  sub(" .*", "", r[1])
}

write_manifest <- function(out, opt, tabs, outc, extra = list()) {
  git <- tryCatch(system2("git", c("rev-parse", "HEAD"), stdout = TRUE, stderr = FALSE), error = function(e) NA)
  pk <- c("splines", "sandwich", "nnet", "ggplot2", "jsonlite", "readr", "DBI", "duckdb", "arrow")
  pv <- vapply(pk, function(p) tryCatch(as.character(packageVersion(p)), error = function(e) NA_character_), "")
  man <- c(list(stage = "INFER", plan = "docs/analysis_plan.md v1.0 (prereg-v1.0)", run_at = format(Sys.time(), tz = "UTC", usetz = TRUE),
                git_commit = git[1], input_tables = tabs$source, outcome_file = opt$outcomes,
                outcome_sha256 = sha256(opt$outcomes), outcome_pulled_at_range = range(outc$pulled_at, na.rm = TRUE),
                outcomes2_file = opt$outcomes2, outcomes2_sha256 = sha256(opt$outcomes2),
                options = opt[c("B", "M", "B_cf", "seed", "label")], R = R.version.string, packages = as.list(pv)), extra)
  jsonlite::write_json(man, file.path(out, "manifest.json"), auto_unbox = TRUE, pretty = TRUE, null = "null")
  writeLines(capture.output(sessionInfo()), file.path(out, "sessionInfo.txt"))
}

main <- function() {
  opt <- args_parse()
  source(file.path(here_dir(), "infer_lib.R"))
  tabs <- read_run(opt$run)
  outc <- read_outcomes(opt$outcomes)
  outc2 <- if (!is.null(opt$outcomes2)) read_outcomes(opt$outcomes2)
  tabs_r7 <- if (!is.null(opt$run_r7)) read_run(opt$run_r7, with_games_seq = FALSE)
  R <- run_all(tabs, outc, opt, outc2, tabs_r7)
  write_results(R, opt$out, opt)
  write_manifest(opt$out, opt, tabs, outc)
  message("wrote ", opt$out)
}

if (sys.nframe() == 0) main()
