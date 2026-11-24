# DESCRIBE + INFER (runners). Turn the analysis tables into the tables of plan §6-§9.
# Called by 02_describe.R and 03_infer.R; tested on simulated tables by tests/test_run.R.
# Inputs are plain data frames with the columns written by sql/wrangle.sql.

# Source R/retention_lib.R first.

# ---------------------------------------------------------------- analysis sets (plan §3.1)
make_sets <- function(acc, land, mirror = NULL, games = NULL, K = 10, landmark_days = 14) {
  acc <- add_design_covariates(acc)
  P <- acc[acc$g1_source %in% "pool" & !is.na(acc$z1), ]
  L_all <- prep_landmark(land)
  L <- L_all[L_all$K == K & L_all$days_to_K <= landmark_days & !L_all$rc_flag, ]
  G <- if (!is.null(games)) prep_games(games, acc) else NULL
  M <- if (!is.null(mirror) && nrow(mirror)) prep_landmark(mirror) else NULL
  if (!is.null(M)) M <- M[!M$rc_flag, ]
  list(acc = acc, P = P, L_all = L_all, L = L, G = G, M = M)
}

# ---------------------------------------------------------------- outcome-free (plan §6.3)
describe_outcome_free <- function(s) {
  P <- s$P
  q <- quantile(P$z1, c(0.01, 0.1, 0.25, 0.5, 0.75, 0.9, 0.99))
  out <- list(
    z1_distribution = data.frame(stat = c("n", "mean", "sd", names(q)),
                                 value = c(nrow(P), mean(P$z1), sd(P$z1), unname(q))),
    z1_by_source = s$acc |> group_by(g1_source = coalesce(g1_source, "(unknown)")) |>
      summarise(n = n(), mean_z1 = mean(z1, na.rm = TRUE), sd_z1 = sd(z1, na.rm = TRUE), .groups = "drop") |>
      as.data.frame(),
    balance = balance_table(P),
    placebo = placebo_no_diff(P),
    first_stage = fit_first_stage(P),
    untrusted = untrusted_check(P)$summary,
    landmark_exposure = data.frame(
      stat = c("n", "mean A", "sd A", "sd A | ns(R_K)", "mean R_K", "share with z_pool", "median days to K"),
      value = c(nrow(s$L), mean(s$L$A), sd(s$L$A),
                sd(residuals(lmp(A ~ ns(R_K, 4), data = s$L))), mean(s$L$R_K),
                mean(!is.na(s$L$z_pool)), median(s$L$days_to_K))))
  if (!is.null(s$G)) {
    out$games_first_stage <- do.call(rbind, lapply(levels(s$G$jband), function(b) {
      gb <- s$G[s$G$jband == b, ]
      if (nrow(gb) < 50) return(NULL)
      et <- if (length(unique(gb$elo)) > 10) "+ ns(elo, 3)" else ""
      jt <- if (length(unique(gb$j)) > 1) "+ jf" else ""
      r <- tidy_coef(ols_cr1(as.formula(paste("d_j ~ zjh", jt, et, "+", W_TERMS)), gb, "player"), "zjh",
                     label = paste0("j band ", b))
      r$F <- r$z^2; r$sd_z <- sd(gb$z_j); r
    }))
  }
  out
}

# ---------------------------------------------------------------- outcomes (plan §6-§9); gated by caller
standardised_curve <- function(d, outcome = "y30", grid = seq(-3, 3, 0.5), w = W_TERMS) {
  m <- lmp(as.formula(paste(outcome, "~ ns(z1h, 4) +", w)), data = d)
  ok <- !is.na(coef(m)); b <- coef(m)[ok]
  V <- sandwich::vcovHC(m, type = "HC2")
  V <- V[names(b), names(b)]
  tt <- delete.response(terms(m))
  do.call(rbind, lapply(grid, function(z) {
    nd <- d; nd$z1h <- z
    X <- model.matrix(tt, model.frame(tt, nd, xlev = m$xlevels))[, names(b), drop = FALSE]
    cb <- colMeans(X)
    est <- sum(cb * b); se <- sqrt(as.numeric(t(cb) %*% V %*% cb))
    data.frame(z1 = 100 * z, risk = est, lo95 = est - 1.96 * se, hi95 = est + 1.96 * se)
  }))
}

safe <- function(expr, label) tryCatch(expr, error = function(e) {
  message("  skipped: ", label, " (", conditionMessage(e), ")"); NULL })

infer_all <- function(s, s1_status = NULL) {
  P <- s$P; L <- s$L
  est <- list(); tabs <- list()
  add <- function(r, analysis) if (!is.null(r)) est[[length(est) + 1]] <<- cbind(analysis = analysis, r)

  # primary and its companions (plan §6)
  add(fit_primary(P[!is.na(P$y30), ]), "PRIMARY")
  add(safe(fit_primary_logit_ame(P[!is.na(P$y30), ]), "logit"), "primary: logit AME")
  add(fit_first_stage(P), "primary: first stage")
  add(safe(fit_primary_iv(P[!is.na(P$y30), ]), "IV"), "primary: IV (beta/pi)")
  tabs$z1_bins <- P[!is.na(P$y30), ] |>
    mutate(z1_bin = cut(z1, c(-Inf, seq(-300, 300, 50), Inf))) |>
    group_by(z1_bin) |> summarise(n = n(), y30 = mean(y30), d1 = mean(d1), .groups = "drop") |> as.data.frame()
  tabs$z1_curve <- safe(standardised_curve(P[!is.na(P$y30), ]), "curve")
  tabs$risk_p10_p90 <- safe({
    m <- lmp(primary_formula(), data = P)
    sapply(quantile(P$z1h, c(0.1, 0.9)), function(z) { nd <- P; nd$z1h <- z; mean(suppressWarnings(predict(m, nd)), na.rm = TRUE) })
  }, "risks")

  # sensitivity (plan §9)
  ut <- untrusted_check(P)
  add(fit_primary(P[!ut$exclude & !is.na(P$y30), ]),
      paste0("S1 excl. untrusted component (found: ", ut$summary$found, ")"))
  add(fit_primary(P[!is.na(P$y30_rapid), ], "y30_rapid"), "S3 rapid only")
  add(fit_primary(P[!is.na(P$y30), ], w = "1"), "S4 no covariates")
  add(safe(fit_primary_cells(P[!is.na(P$y30), ]), "S4 cells"), "S4 cell fixed effects")
  A5 <- s$acc[!is.na(s$acc$y30) & !is.na(s$acc$z1), ]
  A5$src <- factor(coalesce(A5$g1_source, "unknown"))
  add(safe(fit_primary(A5, w = paste(W_TERMS, "+ src")), "S5"), "S5 all first-game sources")
  add(fit_primary(P[!is.na(P$y30) & P$start_status != "no_diff", ]), "S7 excl. no RatingDiff")
  for (o in c("y7", "y60", "y90")) if (sum(!is.na(P[[o]])) > 100) add(fit_primary(P[!is.na(P[[o]]), ], o), paste("S10", o))
  if (!is.null(s1_status)) {  # S2, only after Study 1's outcome pull
    keep <- P$player %in% s1_status$player[s1_status$status == "open_clean"]
    add(fit_primary(P[keep & !is.na(P$y30), ]), "S2 open_clean accounts only")
    tabs$S2_shares <- merge(P[, c("player", "z1", "y30")], s1_status, by = "player", all.x = TRUE) |>
      mutate(z1_q = ntile(z1, 5), status = coalesce(status, "not_in_pull")) |>
      group_by(z1_q, status) |> summarise(n = n(), inactive = sum(y30 == 0, na.rm = TRUE), .groups = "drop") |>
      as.data.frame()
  }

  # heterogeneity (plan §8.3)
  P$tc_band <- cut(P$g1_tc_base + 40 * P$g1_tc_inc, c(-Inf, 600, 1500, Inf),
                   labels = c("<=10+0", "10+5..15+10", "longer"))
  for (v in c("tc_band", "colour", "cohort")) for (lv in levels(factor(P[[v]]))) {
    sub <- P[P[[v]] == lv & !is.na(P$y30), ]
    if (nrow(sub) > 500) add(safe(fit_primary(sub), lv), paste0("het ", v, " = ", lv))
  }

  # survival (plan §8.2)
  tabs$km <- safe({
    P$z1_q <- factor(ntile(P$z1, 5))
    sf <- survival::survfit(survival::Surv(lapse_days, lapse_event) ~ z1_q, data = P)
    sm <- summary(sf, times = c(7, 30, 60))
    data.frame(stratum = sm$strata, day = sm$time, still_playing = sm$surv, lo95 = sm$lower, hi95 = sm$upper)
  }, "km")
  tabs$cox <- safe({
    fcx <- prune_formula(survival::Surv(lapse_days, lapse_event) ~ z1h + strata(tc5, hour_block) +
                           weekday + week + colour, P)
    cx <- survival::coxph(fcx, data = P, ties = "efron")
    zph <- survival::cox.zph(cx)
    data.frame(HR_per_100 = exp(coef(cx)["z1h"]),
               lo95 = exp(confint(cx)["z1h", 1]), hi95 = exp(confint(cx)["z1h", 2]),
               ph_test_p_z1 = zph$table["z1h", "p"])
  }, "cox")

  # landmark (plan §7, S6, S8, S9)
  if (nrow(L) > 200) {
    add(fit_landmark_L1(L), "SECONDARY L1")
    add(safe(fit_landmark_L2(L), "L2"), "secondary L2 (IV)")
    add(safe(fit_landmark_bands(L), "bands"), "secondary: A x R_K band")
    if (!is.null(L$g60)) add(safe(fit_landmark_L1(L[!is.na(L$g60), ], "g60"), "g60"), "secondary L1, G60 (linear)")
    tabs$landmark_dose <- safe({
      m <- lmp(as.formula(paste("y30 ~ ns(A, 3) + ns(R_K, 4) +", X_TERMS)), data = L)
      sapply(0:10, function(a) { nd <- L; nd$A <- a; mean(suppressWarnings(predict(m, nd))) })
    }, "dose")
    tabs$evalue <- safe(landmark_rr(L), "evalue")
    add(fit_landmark_L1(L[!L$sandbag_flag, ]), "S6 excl. sandbag-flagged")
    La <- s$L_all
    add(fit_landmark_L1(La[La$K == 10 & La$days_to_K <= 14, ]), "S6 no reverse-causation exclusion")
    for (dd in c(7, 21)) add(safe(fit_landmark_L1(La[La$K == 10 & La$days_to_K <= dd & !La$rc_flag, ]), dd),
                             paste0("S6 landmark ", dd, " days"))
    for (k in c(5, 15)) {
      Lk <- La[La$K == k & La$days_to_K <= 14 & !La$rc_flag, ]
      if (nrow(Lk) > 200) add(safe(fit_landmark_L1(Lk), k), paste0("S6 K = ", k))
    }
  }
  if (!is.null(s$M) && sum(!is.na(s$M$y60)) > 200) {
    Mm <- s$M[!is.na(s$M$y60), ]
    add(tidy_coef(ols_hc2(as.formula(paste("y60 ~ A + ns(S_N, 4) +", X_TERMS)), Mm), "A", 100,
                  "phi mirror (pp per point of A | S_N), y60"), "S8 Study 1 mirror")
  }

  # person-game (plan §8.1)
  if (!is.null(s$G) && nrow(s$G) > 500) {
    add(safe(fit_games_seq(s$G), "games"), "exploratory: game-by-game")
    add(safe({
      f <- tsls(s$G, "q", "d_j", "zjh", paste("jf + ns(elo, 3) +", W_TERMS), cluster = "player")
      r <- tidy_coef(f, "d_j", 100, "quit after game j per point dropped (IV)")
      r$first_stage_F <- f$first_stage["F"]; r
    }, "games IV"), "exploratory: game-by-game IV")
  }
  list(estimates = bind_rows(est), tables = tabs)
}

# ---------------------------------------------------------------- writing
write_md_tables <- function(lst, path, title, preamble = character()) {
  con <- file(path, "w"); on.exit(close(con))
  writeLines(c(paste("#", title), "", preamble, ""), con)
  for (nm in names(lst)) {
    x <- lst[[nm]]
    if (is.null(x)) next
    writeLines(c(paste("##", nm), ""), con)
    if (!is.data.frame(x)) x <- data.frame(value = x, row.names = names(x))
    x[] <- lapply(x, function(v) if (is.numeric(v)) signif(v, 4) else v)
    writeLines(c(paste("|", paste(names(x), collapse = " | "), "|"),
                 paste("|", paste(rep("---", ncol(x)), collapse = " | "), "|"),
                 apply(x, 1, function(r) paste("|", paste(r, collapse = " | "), "|")), ""), con)
  }
}

spec_curve_png <- function(est, path, pattern, title) {
  e <- est[grepl(pattern, est$analysis) & grepl("^beta|^phi", est$term), ]
  if (!nrow(e)) return(invisible())
  e <- e[order(e$estimate), ]
  png(path, width = 1600, height = 200 + 60 * nrow(e), res = 200)
  op <- par(mar = c(4, 16, 2, 1))
  plot(e$estimate, seq_len(nrow(e)), xlim = range(c(e$lo95, e$hi95, 0)), yaxt = "n", pch = 19,
       xlab = "percentage points (95% CI)", ylab = "", main = title, cex.main = 0.9)
  segments(e$lo95, seq_len(nrow(e)), e$hi95, seq_len(nrow(e)))
  abline(v = 0, lty = 2)
  axis(2, at = seq_len(nrow(e)), labels = e$analysis, las = 1, cex.axis = 0.6)
  par(op); dev.off()
}
