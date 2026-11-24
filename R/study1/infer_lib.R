# Stage: INFER (models and estimation; reads outcome data)
# infer_lib.R
#
# Study 1 inference functions, implementing docs/analysis_plan.md v1.0
# (frozen, tag prereg-v1.0). Section numbers below (§8.1, R6, ...) refer to
# that plan. Nothing here changes the plan; implementation choices the plan
# leaves open are listed in R/study1/README.md ("Implementation notes").
#
# Sourced by run_infer.R (real data) and sim_check.R (simulated data).
# Dependencies: base R + splines, sandwich (cross-check of the HC0 variance),
# nnet (multinomial), ggplot2 (figures), jsonlite (manifest), readr (CSV);
# DBI + duckdb or arrow to read the pipeline output.

suppressPackageStartupMessages({
  library(splines)
})

OUTCOME_LEVELS <- c("open_clean", "open_tos", "closed", "not_returned")

# --------------------------------------------------------------------------- #
# 1. Reading the pipeline tables (WRANGLE output) and the outcome pull

#' Read accounts, accounts_flags, exposure (and optionally the rules-
#' infraction rows of games_seq) from a pipeline run directory.
#' Tries, in order: study1.duckdb (DBI + duckdb), <table>.parquet (arrow),
#' <table>.csv (readr; used by the simulation).
read_run <- function(run, with_games_seq = TRUE) {
  db <- file.path(run, "study1.duckdb")
  tabs <- c("accounts", "accounts_flags", "exposure")
  ri_sql <- "SELECT cohort_month, player, idx, ts, score, termination FROM games_seq WHERE termination = 'Rules infraction'"
  out <- NULL
  if (file.exists(db) && requireNamespace("duckdb", quietly = TRUE)) {
    con <- DBI::dbConnect(duckdb::duckdb(), db, read_only = TRUE)
    on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
    out <- lapply(setNames(tabs, tabs), function(t) DBI::dbGetQuery(con, paste("SELECT * FROM", t)))
    if (with_games_seq) out$games_ri <- DBI::dbGetQuery(con, ri_sql)
    out$source <- db
  } else if (file.exists(file.path(run, "accounts.parquet")) && requireNamespace("arrow", quietly = TRUE)) {
    out <- lapply(setNames(tabs, tabs), function(t) as.data.frame(arrow::read_parquet(file.path(run, paste0(t, ".parquet")))))
    if (with_games_seq && file.exists(file.path(run, "games_seq.parquet"))) {
      g <- arrow::open_dataset(file.path(run, "games_seq.parquet"))
      out$games_ri <- as.data.frame(dplyr::collect(dplyr::filter(g, termination == "Rules infraction")))
    }
    out$source <- file.path(run, "*.parquet")
  } else if (file.exists(file.path(run, "accounts.csv"))) {
    rd <- function(t) as.data.frame(readr::read_csv(file.path(run, paste0(t, ".csv")), show_col_types = FALSE, progress = FALSE))
    out <- lapply(setNames(tabs, tabs), rd)
    if (with_games_seq && file.exists(file.path(run, "games_seq.csv"))) {
      g <- rd("games_seq"); out$games_ri <- g[g$termination %in% "Rules infraction", ]
    }
    out$source <- file.path(run, "*.csv")
  } else {
    stop("No readable tables in ", run, ": need study1.duckdb + R duckdb, *.parquet + arrow, or *.csv")
  }
  out
}

#' Read the outcome pull: either ban-panel snapshot rows (user_id, status in
#' open/tos/closed/missing, pulled_at) or a file with player + outcome
#' (open_clean/open_tos/closed/not_returned). Returns player, outcome, pulled_at.
read_outcomes <- function(path) {
  o <- if (grepl("\\.parquet$", path)) as.data.frame(arrow::read_parquet(path)) else
    as.data.frame(readr::read_csv(path, show_col_types = FALSE, progress = FALSE))
  if ("user_id" %in% names(o) && !"player" %in% names(o)) o$player <- o$user_id
  if (!"outcome" %in% names(o)) {
    map <- c(open = "open_clean", tos = "open_tos", closed = "closed", missing = "not_returned")
    o$outcome <- unname(map[o$status])
  }
  o$player <- tolower(o$player)
  if (anyNA(o$outcome) || !all(o$outcome %in% OUTCOME_LEVELS)) stop("unknown outcome codes in ", path)
  if (anyDuplicated(o$player)) stop("duplicate players in ", path, " (use one snapshot per pull)")
  if (!"pulled_at" %in% names(o)) o$pulled_at <- NA_character_
  o[, c("player", "outcome", "pulled_at")]
}

# --------------------------------------------------------------------------- #
# 2. Analysis set (plan §3.4) at a given K, N and screen variant. Outcome-free.

#' @param rc "primary" (score >= 0.9 or rating after K >= 2100), "none",
#'   "alt" (1900 cut), "strict" (0.8 / 1800): plan §3.4 step 6 and R3.
#' @param relax_step2 R7: allow accounts whose first observed game is not rapid.
#' @param require_diff_g1 R7: drop accounts whose first counted game lacks RatingDiff.
#' @param settled "N" (S = rating after game N) or "K5" (R5: rating after K+5).
build_set <- function(tabs, K = 10, N = 20, rc = "primary", relax_step2 = FALSE,
                      require_diff_g1 = FALSE, settled = "N") {
  a <- tabs$accounts; f <- tabs$accounts_flags; x <- tabs$exposure
  x <- x[x$K == K, setdiff(names(x), "K")]
  ok <- f$e2_new_account & (relax_step2 | f$e2b_first_game_is_perf) &
    f$e3b_start_check & f$e4_not_bot & f$e4b_not_excluded
  keep <- f[ok %in% TRUE, c("cohort_month", "player")]
  d <- merge(merge(keep, a, by = c("cohort_month", "player")), x, by = c("cohort_month", "player"))
  d <- d[d[[paste0("reached_N", N)]] %in% TRUE, ]
  rc_col <- switch(rc, primary = "rc_flag", alt = "rc_flag_alt", strict = "rc_flag_strict", none = NULL)
  if (!is.null(rc_col)) d <- d[d[[rc_col]] %in% FALSE, ]
  if (require_diff_g1) d <- d[d$start_status %in% "ok", ]
  sk <- grep("^S_K_plus_", names(d), value = TRUE)
  d$S <- if (settled == "N") d[[paste0("S", N)]] else d[[sk[1]]]
  d$A <- d$A_points_dropped
  d$log_act <- log(pmax(d$activity_all, 1))
  d$player <- tolower(d$player)
  for (v in c("arena_share", "swiss_share", "non_pool_share")) {
    if (all(is.na(d[[v]]))) {
      warning(v, " is all NA (has `fairplay sources` run?); set to 0, so the term drops out")
      d[[v]] <- 0
    } else if (anyNA(d[[v]])) {
      warning(sum(is.na(d[[v]])), " NA in ", v, "; imputed with the cohort mean")
      d[[v]][is.na(d[[v]])] <- mean(d[[v]], na.rm = TRUE)
    }
  }
  d <- d[!is.na(d$S) & !is.na(d$A), ]
  attr(d, "K") <- K; attr(d, "N") <- N
  d
}

#' Spline knots and factor levels, fixed on the eligible cohort before any
#' outcome is joined (plan §8.1). Every refit on the same set reuses them.
make_spec <- function(d, K = attr(d, "K")) {
  q <- function(x, p) unique(unname(quantile(x, p, na.rm = TRUE)))
  tc_top <- names(sort(table(d$modal_tc), decreasing = TRUE))[seq_len(min(3, length(unique(d$modal_tc))))]
  list(S_knots = q(d$S, c(.25, .5, .75)), S_bk = range(d$S),
       act_knots = q(d$log_act, c(1, 2) / 3), act_bk = range(d$log_act),
       A_knots = q(d$A, c(1, 2) / 3), A_bk = c(0, K),
       tc_levels = c(tc_top, "other"),
       months = sort(unique(d$cohort_month)), K = K)
}

#' Design matrix of the primary model (plan §8.1) for data d.
#' A enters as the column(s) named in `a_terms` (default linear "A").
#' Cyclic hour term: first and second Fourier harmonics (3 df), see README.
design <- function(d, spec, a_mode = c("linear", "spline", "band", "none"),
                   activity = TRUE, a_col = "A") {
  a_mode <- match.arg(a_mode)
  n <- nrow(d)
  Sb <- ns(d$S, knots = spec$S_knots, Boundary.knots = spec$S_bk)
  colnames(Sb) <- paste0("S_ns", seq_len(ncol(Sb)))
  h <- 2 * pi * d$g1_hour_utc / 24
  H <- cbind(hour_s1 = sin(h), hour_c1 = cos(h), hour_s2 = sin(2 * h))
  tc <- ifelse(d$modal_tc %in% spec$tc_levels, d$modal_tc, "other")
  fac <- function(v, lev, nm) {
    m <- outer(v, lev[-1], "==") * 1; colnames(m) <- paste0(nm, lev[-1]); m
  }
  X <- cbind("(Intercept)" = 1, Sb)
  if (activity) {
    Ab <- ns(d$log_act, knots = spec$act_knots, Boundary.knots = spec$act_bk)
    colnames(Ab) <- paste0("act_ns", seq_len(ncol(Ab)))
    X <- cbind(X, Ab)
  }
  X <- cbind(X, fac(tc, spec$tc_levels, "tc_"), H,
             fac(as.character(d$g1_isodow), as.character(1:7), "wday"),
             arena_share = d$arena_share, swiss_share = d$swiss_share,
             non_pool_share = d$non_pool_share,
             fac(d$cohort_month, spec$months, "month"))
  a <- d[[a_col]]
  AX <- switch(a_mode,
    linear = cbind(A = a),
    spline = { m <- ns(a, knots = spec$A_knots, Boundary.knots = spec$A_bk); colnames(m) <- paste0("A_ns", 1:ncol(m)); m },
    band = {
      b <- rating_band(d$S)
      cbind(A_lt1200 = a * (b == "<1200"), A_1200_1499 = a * (b == "1200-1499"), A_ge1500 = a * (b == ">=1500"),
            band_1200_1499 = 1 * (b == "1200-1499"), band_ge1500 = 1 * (b == ">=1500"))
    },
    none = NULL)
  X <- cbind(AX, X)
  # drop constant columns (e.g. non_pool_share = 0 before `sources` ran) and aliased ones
  keep <- colnames(X) == "(Intercept)" | apply(X, 2, function(v) var(v) > 0)
  X <- X[, keep, drop = FALSE]
  qx <- qr(X); if (qx$rank < ncol(X)) X <- X[, sort(qx$pivot[seq_len(qx$rank)]), drop = FALSE]
  X
}

rating_band <- function(S) cut(S, c(-Inf, 1200, 1500, Inf), right = FALSE,
                               labels = c("<1200", "1200-1499", ">=1500"))

# --------------------------------------------------------------------------- #
# 3. Logistic fits with HC0 sandwich variance (plan §8.1)

#' Logistic regression via glm.fit; HC0 sandwich variance computed directly
#' (identical to sandwich::vcovHC(type = "HC0"); checked in sim_check.R).
fit_logit <- function(X, y, w = NULL) {
  if (is.null(w)) w <- rep(1, length(y))
  f <- suppressWarnings(glm.fit(X, y, weights = w, family = binomial()))
  b <- f$coefficients
  p <- as.vector(plogis(X %*% b))
  H <- crossprod(X, X * (w * p * (1 - p)))
  Hi <- solve(H)
  S <- X * (w * (y - p))
  V <- Hi %*% crossprod(S) %*% Hi
  dimnames(V) <- list(names(b), names(b))
  list(coef = b, vcov = V, p = p, X = X, y = y, w = w, converged = f$converged)
}

est_row <- function(fit, term, label = term, scale = 1, extra = list()) {
  b <- fit$coef[[term]]; se <- sqrt(fit$vcov[term, term])
  z <- b / se
  out <- data.frame(spec = label, term = term, n = length(fit$y), events = sum(fit$y * fit$w),
             theta = b, se = se, lo95 = b - 1.959964 * se, hi95 = b + 1.959964 * se,
             p_one_sided = pnorm(z, lower.tail = FALSE),
             OR = exp(b), OR_lo = exp(b - 1.959964 * se), OR_hi = exp(b + 1.959964 * se),
             row.names = NULL)
  if (length(extra)) out <- cbind(out, as.data.frame(extra))
  out
}

#' Primary model (§8.1) and its effect sizes (§8.2).
fit_primary <- function(d, spec, y, label = "primary", activity = TRUE, w = NULL, a_col = "A") {
  X <- design(d, spec, "linear", activity = activity, a_col = a_col)
  fit <- fit_logit(X, y, w)
  fit$row <- est_row(fit, "A", label, extra = list(sd_A = sd(d[[a_col]])))
  fit
}

#' g-computation risk difference, A at its 75th vs 25th percentile (§8.2),
#' with an account-level nonparametric bootstrap (refits the model on each
#' resample, knots fixed).
gcomp_rd <- function(fit, d, B = 2000, probs = c(.25, .75), seed = 1) {
  X <- fit$X; y <- fit$y
  qa <- unname(quantile(d$A, probs))
  risk <- function(b, X) {
    X1 <- X; X1[, "A"] <- qa[1]; X2 <- X; X2[, "A"] <- qa[2]
    c(mean(plogis(X1 %*% b)), mean(plogis(X2 %*% b)))
  }
  r0 <- risk(fit$coef, X)
  set.seed(seed)
  bs <- t(replicate(B, {
    i <- sample.int(nrow(X), replace = TRUE)
    b <- suppressWarnings(glm.fit(X[i, ], y[i], family = binomial()))$coefficients
    b[is.na(b)] <- 0
    risk(b, X[i, ])
  }))
  rd <- bs[, 2] - bs[, 1]
  data.frame(A_p25 = qa[1], A_p75 = qa[2], risk_p25 = r0[1], risk_p75 = r0[2],
             RD = r0[2] - r0[1], RD_lo95 = unname(quantile(rd, .025)), RD_hi95 = unname(quantile(rd, .975)),
             risk_p25_lo95 = unname(quantile(bs[, 1], .025)), risk_p25_hi95 = unname(quantile(bs[, 1], .975)),
             risk_p75_lo95 = unname(quantile(bs[, 2], .025)), risk_p75_hi95 = unname(quantile(bs[, 2], .975)),
             B = B)
}

#' Dose-response (§8.3): A as ns(A, 3); standardised risk over a grid of A
#' with a pointwise delta-method 95% band (HC0 variance).
dose_response <- function(d, spec, y, grid = seq(0, spec$K, by = 0.5)) {
  X <- design(d, spec, "spline")
  fit <- fit_logit(X, y)
  acol <- grep("^A_ns", colnames(X))
  out <- t(sapply(grid, function(a) {
    B <- ns(rep(a, nrow(X)), knots = spec$A_knots, Boundary.knots = spec$A_bk)
    Xa <- X; Xa[, acol] <- B[, seq_along(acol)]
    p <- as.vector(plogis(Xa %*% fit$coef))
    g <- colMeans(Xa * (p * (1 - p)))
    se <- sqrt(drop(t(g) %*% fit$vcov %*% g))
    c(A = a, risk = mean(p), lo95 = mean(p) - 1.96 * se, hi95 = mean(p) + 1.96 * se)
  }))
  as.data.frame(out)
}

#' Effect modification by rating band (§8.4): theta within each band and a
#' 2-df Wald test of equal slopes (not confirmatory).
effect_modification <- function(d, spec, y) {
  X <- design(d, spec, "band")
  fit <- fit_logit(X, y)
  terms <- intersect(c("A_lt1200", "A_1200_1499", "A_ge1500"), colnames(X))
  rows <- do.call(rbind, lapply(terms, function(t) est_row(fit, t, paste0("band ", t))))
  rows$n_band <- as.vector(table(rating_band(d$S))[c("<1200", "1200-1499", ">=1500")][seq_along(terms)])
  if (length(terms) >= 2) {
    L <- matrix(0, length(terms) - 1, length(fit$coef), dimnames = list(NULL, names(fit$coef)))
    for (k in 2:length(terms)) { L[k - 1, terms[1]] <- 1; L[k - 1, terms[k]] <- -1 }
    Lb <- L %*% fit$coef; W <- drop(t(Lb) %*% solve(L %*% fit$vcov %*% t(L)) %*% Lb)
    attr(rows, "wald") <- c(chisq = W, df = nrow(L), p = pchisq(W, nrow(L), lower.tail = FALSE))
  }
  rows
}

#' Multinomial logit with open_clean as reference (§6.1, descriptive).
multinomial_fit <- function(d, spec) {
  X <- design(d, spec, "linear")
  lev <- intersect(OUTCOME_LEVELS, unique(d$outcome))
  df <- data.frame(outcome = factor(d$outcome, levels = lev), X[, -1, drop = FALSE], check.names = FALSE)
  names(df) <- make.names(names(df))
  m <- nnet::multinom(outcome ~ ., data = df, trace = FALSE, maxit = 1000, MaxNWts = 10000, Hess = TRUE)
  cf <- coef(m); if (is.null(dim(cf))) cf <- matrix(cf, 1, dimnames = list(lev[2], names(cf)))
  vv <- diag(vcov(m))
  se <- matrix(sqrt(vv[paste0(rownames(cf), ":A")]), ncol = 1, dimnames = list(rownames(cf), "A"))
  data.frame(level = rownames(cf), theta_A = cf[, "A"], se = se[, "A"],
             OR = exp(cf[, "A"]), OR_lo = exp(cf[, "A"] - 1.96 * se[, "A"]),
             OR_hi = exp(cf[, "A"] + 1.96 * se[, "A"]), n_level = as.vector(table(df$outcome)[rownames(cf)]),
             row.names = NULL)
}

# --------------------------------------------------------------------------- #
# 4. Closure sensitivity (R6)

#' Multiple imputation of flags for closed / not_returned accounts:
#' P(flag | A, closed) = c * p_open_hat(A) * k^(A - mean A), with
#' p_open_hat from the primary model (parameters drawn from their sampling
#' distribution in each imputation). Rubin's rules over M imputations.
closure_mi <- function(d_all, spec, c_grid = c(.5, 1, 2, 5), k_grid = c(.8, 1, 1.25), M = 50, seed = 2) {
  is_open <- d_all$outcome %in% c("open_clean", "open_tos")
  X <- design(d_all, spec, "linear")
  y <- as.numeric(d_all$outcome == "open_tos")
  fo <- fit_logit(X[is_open, ], y[is_open])
  Xc <- X[!is_open, , drop = FALSE]; Ac <- d_all$A[!is_open]; Abar <- mean(d_all$A)
  R <- chol(fo$vcov)
  set.seed(seed)
  res <- list()
  for (cc in c_grid) for (kk in k_grid) {
    th <- vr <- numeric(M)
    for (m in seq_len(M)) {
      b <- fo$coef + drop(rnorm(length(fo$coef)) %*% R)
      pc <- pmin(1, cc * plogis(drop(Xc %*% b)) * kk^(Ac - Abar))
      yy <- y; yy[!is_open] <- rbinom(length(pc), 1, pc)
      f <- fit_logit(X, yy)
      th[m] <- f$coef[["A"]]; vr[m] <- f$vcov["A", "A"]
    }
    Tv <- mean(vr) + (1 + 1 / M) * var(th)
    res[[length(res) + 1]] <- data.frame(c = cc, k = kk, theta = mean(th), se = sqrt(Tv),
                                         lo95 = mean(th) - 1.96 * sqrt(Tv), M = M)
  }
  out <- do.call(rbind, res)
  ext <- lapply(c(all_flagged = 1, all_clean = 0), function(v) {
    yy <- y; yy[!is_open] <- v; est_row(fit_logit(X, yy), "A")
  })
  attr(out, "extremes") <- data.frame(recode = names(ext), do.call(rbind, ext)[, c("theta", "se", "lo95", "hi95")])
  out
}

# --------------------------------------------------------------------------- #
# 5. E-value (R9; VanderWeele & Ding 2017)

evalue_rr <- function(rr) { rr <- ifelse(rr < 1, 1 / rr, rr); rr + sqrt(rr * (rr - 1)) }

evalues <- function(row, iqr, base_rate) {
  conv <- if (base_rate < 0.15) function(or) or else function(or) sqrt(or)  # rare-outcome RR ~ OR, else sqrt(OR)
  mk <- function(scale, lab) {
    or <- exp(row$theta * scale); lo <- exp(row$lo95 * scale)
    data.frame(contrast = lab, OR = or, OR_lo95 = lo,
               E_point = evalue_rr(conv(or)), E_lo95 = ifelse(lo <= 1, 1, evalue_rr(conv(lo))))
  }
  rbind(mk(1, "per game-point"), mk(iqr, "75th vs 25th pct of A"))
}

# --------------------------------------------------------------------------- #
# 6. Quantitative bias analysis for exposure-dependent detection (§10)

#' Deterministic shift: theta_true = theta_hat - log r (rare-outcome form).
bias_shift <- function(row, iqr, r_grid = c(1, 1.02, 1.05, 1.1, 1.2, 1.3, 1.5)) {
  out <- data.frame(r = r_grid, r_IQR = r_grid^iqr, theta_true = row$theta - log(r_grid),
                    lo95 = row$lo95 - log(r_grid), hi95 = row$hi95 - log(r_grid))
  attr(out, "tipping") <- data.frame(r_star = exp(row$theta), r_star_CI = exp(row$lo95),
                                     r_star_IQR = exp(row$theta * iqr), r_star_CI_IQR = exp(row$lo95 * iqr))
  out
}

#' Exact record-level correction (§10, "exact version"): maximum likelihood
#' of the misclassification model with Se(A) = Se0 r^A and false-flag rate
#' fp = 1 - Sp fixed, P(Y*=1 | x) = Se(A) p(x) + fp (1 - p(x)), p(x) = expit(x b).
#' Sandwich variance from the observed-data scores. No rarity assumption.
fit_misclass <- function(X, y, Se, fp = 0, start = NULL) {
  if (any(Se > 1)) { warning(sum(Se > 1), " Se values > 1 capped at 1"); Se <- pmin(Se, 1) }
  if (is.null(start)) start <- suppressWarnings(glm.fit(X, y, family = binomial()))$coefficients
  parts <- function(b) {
    p <- as.vector(plogis(X %*% b)); q <- fp + (Se - fp) * p
    q <- pmin(pmax(q, 1e-12), 1 - 1e-12)
    list(p = p, q = q, g = (y / q - (1 - y) / (1 - q)) * (Se - fp) * p * (1 - p))
  }
  nll <- function(b) { s <- parts(b); -sum(y * log(s$q) + (1 - y) * log1p(-s$q)) }
  gr <- function(b) -as.vector(crossprod(X, parts(b)$g))
  o <- optim(start, nll, gr, method = "BFGS", control = list(maxit = 1000, reltol = 1e-14))
  H <- optimHess(o$par, nll, gr)
  Hi <- solve(H); S <- X * parts(o$par)$g
  V <- Hi %*% crossprod(S) %*% Hi
  names(o$par) <- colnames(X); dimnames(V) <- list(colnames(X), colnames(X))
  list(coef = o$par, vcov = V, y = y, w = rep(1, length(y)), converged = o$convergence == 0)
}

#' Grid of exact corrections over Se0 x r x (1 - Sp), plus the plan's
#' 1/Se case-weighting (Sp = 1 only; a rare-outcome approximation).
bias_exact <- function(d, spec, y, se0_grid = c(.1, .3, .5, .8), r_grid = c(1, 1.05, 1.1, 1.2),
                       fp_grid = c(0, 1e-4, 1e-3)) {
  X <- design(d, spec, "linear")
  start <- fit_logit(X, y)$coef
  rows <- list()
  for (s0 in se0_grid) for (r in r_grid) {
    Se <- s0 * r^d$A
    if (max(Se) > 1) next   # Se(A) = Se0 r^A must stay a probability over the observed A
    for (fp in fp_grid) {
      st <- start; st[["A"]] <- st[["A"]] - log(r); st[["(Intercept)"]] <- st[["(Intercept)"]] - log(s0)
      f <- fit_misclass(X, y, Se, fp, st)
      rows[[length(rows) + 1]] <- cbind(method = "ML", Se0 = s0, r = r, fp = fp,
                                        est_row(f, "A")[, c("theta", "se", "lo95", "hi95")], converged = f$converged)
    }
    fw <- fit_logit(X, y, w = ifelse(y == 1, 1 / Se, 1))
    rows[[length(rows) + 1]] <- cbind(method = "weight 1/Se", Se0 = s0, r = r, fp = 0,
                                      est_row(fw, "A")[, c("theta", "se", "lo95", "hi95")], converged = fw$converged)
  }
  do.call(rbind, rows)
}

#' Probabilistic bias analysis (§10, secondary): theta_true draws =
#' theta_hat + SE z - log r, log r ~ N(mu, sd); includes random error.
#' Under the rare-outcome form Se0 drops out; it is drawn and returned only
#' for completeness.
bias_probabilistic <- function(row, n_draw = 1e5, logr_mu = 0, logr_sd = 0.1, se0 = c(.1, .8), seed = 3) {
  set.seed(seed)
  lr <- rnorm(n_draw, logr_mu, logr_sd)
  th <- row$theta + row$se * rnorm(n_draw) - lr
  data.frame(logr_prior = sprintf("N(%g, %g^2)", logr_mu, logr_sd), Se0_prior = sprintf("U(%g, %g)", se0[1], se0[2]),
             median = median(th), q025 = unname(quantile(th, .025)), q975 = unname(quantile(th, .975)),
             P_gt_0 = mean(th > 0), draws = n_draw)
}

# --------------------------------------------------------------------------- #
# 7. Natural experiment (§7) and the untrusted-pairing mixture (R11)

ols_hc0 <- function(X, y) {
  XtXi <- solve(crossprod(X)); b <- drop(XtXi %*% crossprod(X, y)); u <- drop(y - X %*% b)
  V <- XtXi %*% crossprod(X * u) %*% XtXi; dimnames(V) <- list(colnames(X), colnames(X))
  list(coef = b, vcov = V, resid = u, r2 = 1 - sum(u^2) / sum((y - mean(y))^2))
}

#' §7 steps 1-4 for instrument column z (Z1_offset_game1_pool primary,
#' Z_mean_offset_pool sensitivity). y may be NULL (balance only, outcome-free).
natural_experiment <- function(d, spec, y = NULL, z = "Z1_offset_game1_pool", B_cf = 200, seed = 4) {
  ok <- !is.na(d[[z]]); d <- d[ok, ]; if (!is.null(y)) y <- y[ok]
  Z <- d[[z]]
  W <- design(d, spec, "none")                       # intercept + f(S) + X
  pre <- grep("^(\\(Intercept\\)|tc_|hour_|wday|arena_share|swiss_share|non_pool_share|month)", colnames(W))
  Wp <- W[, pre, drop = FALSE]
  # step 1, balance: Z on pre-treatment covariates; then S given those
  f0 <- ols_hc0(Wp[, 1, drop = FALSE], Z); f1 <- ols_hc0(Wp, Z)
  Fb <- ((sum(f0$resid^2) - sum(f1$resid^2)) / (ncol(Wp) - 1)) / (sum(f1$resid^2) / (nrow(Wp) - ncol(Wp)))
  fS <- ols_hc0(cbind(Wp, S = d$S), Z)
  balance <- data.frame(instrument = z, n = nrow(d), F_covariates = Fb, R2_covariates = f1$r2,
                        coef_S = fS$coef[["S"]], se_S = sqrt(fS$vcov["S", "S"]),
                        partial_R2_S = 1 - sum(fS$resid^2) / sum(f1$resid^2))
  if (is.null(y)) return(list(balance = balance))
  # step 2, first stage
  fs <- ols_hc0(cbind(Z = Z, W), d$A)
  F1 <- fs$coef[["Z"]]^2 / fs$vcov["Z", "Z"]
  # step 3, reduced form (logit)
  rf <- fit_logit(cbind(Z = Z, W), y)
  # step 4a, 2SLS on the LPM scale, HC0
  Xe <- cbind(A = d$A, W); Zm <- cbind(Z = Z, W)
  Xh <- Zm %*% solve(crossprod(Zm), crossprod(Zm, Xe))
  b <- drop(solve(crossprod(Xh, Xe), crossprod(Xh, y))); u <- drop(y - Xe %*% b)
  Bi <- solve(crossprod(Xh)); V <- Bi %*% crossprod(Xh * u) %*% Bi
  # step 4b, control-function logit, bootstrap SE
  cf_fun <- function(i) {
    v <- ols_hc0(cbind(Z = Z, W)[i, ], d$A[i])$resid
    suppressWarnings(glm.fit(cbind(A = d$A[i], v = v, W[i, ]), y[i], family = binomial()))$coefficients[["A"]]
  }
  cf0 <- cf_fun(seq_len(nrow(d)))
  set.seed(seed); cfb <- replicate(B_cf, cf_fun(sample.int(nrow(d), replace = TRUE)))
  est <- data.frame(
    instrument = z,
    quantity = c("first stage dA/dZ (per 100 pts)", "reduced form log-OR per 100 pts of Z",
                 "2SLS RD per game-point (LPM)", "control-function log-OR per game-point"),
    estimate = c(100 * fs$coef[["Z"]], 100 * rf$coef[["Z"]], b[["A"]], cf0),
    se = c(100 * sqrt(fs$vcov["Z", "Z"]), 100 * sqrt(rf$vcov["Z", "Z"]), sqrt(V[1, 1]), sd(cfb)),
    first_stage_F = F1)
  est$lo95 <- est$estimate - 1.96 * est$se; est$hi95 <- est$estimate + 1.96 * est$se
  list(balance = balance, estimates = est)
}

#' R11 / §7: two-component normal mixture (EM) on the game-1 pool offset
#' residualised on time control and hour. Returns posterior P(low component).
untrusted_mixture <- function(d, spec, z = "Z1_offset_game1_pool", iter = 500) {
  ok <- !is.na(d[[z]])
  W <- design(d[ok, ], spec, "none")
  W <- W[, grep("^(\\(Intercept\\)|tc_|hour_)", colnames(W)), drop = FALSE]
  e <- ols_hc0(W, d[[z]][ok])$resid
  mu <- c(0, -100); s <- c(sd(e), sd(e) / 2); pi2 <- 0.1
  for (it in seq_len(iter)) {
    l1 <- (1 - pi2) * dnorm(e, mu[1], s[1]); l2 <- pi2 * dnorm(e, mu[2], s[2])
    g <- l2 / (l1 + l2)
    pi2n <- mean(g); mun <- c(sum((1 - g) * e) / sum(1 - g), sum(g * e) / sum(g))
    sn <- sqrt(c(sum((1 - g) * (e - mun[1])^2) / sum(1 - g), sum(g * (e - mun[2])^2) / sum(g)))
    conv <- max(abs(c(pi2n - pi2, mun - mu))) < 1e-8
    pi2 <- pi2n; mu <- mun; s <- sn
    if (conv) break
  }
  lo <- which.min(mu)
  post <- rep(NA_real_, nrow(d)); post[ok] <- if (lo == 2) g else 1 - g
  shift <- mu[lo] - mu[-lo]
  list(post = post,
       summary = data.frame(n = sum(ok), weight_low = if (lo == 2) pi2 else 1 - pi2,
                            mean_shift = shift, sd_main = s[-lo], sd_low = s[lo],
                            looks_like_untrusted_rule = shift > -160 && shift < -40 && min(pi2, 1 - pi2) > 0.01,
                            iterations = it))
}

# --------------------------------------------------------------------------- #
# 8. R10: rules-infraction counts by adversity tertile (descriptive only, §6.2)

rules_infraction_table <- function(d, games_ri) {
  K <- attr(d, "K")
  if (is.null(games_ri) || !nrow(games_ri)) games_ri <- data.frame(cohort_month = character(), player = character(), idx = integer(), ts = character(), score = numeric())
  games_ri$player <- tolower(games_ri$player)
  end_m2 <- function(m) { x <- as.Date(paste0(m, "-01")); seq(x, by = "month", length.out = 4)[4] }
  g <- merge(games_ri, d[, c("cohort_month", "player")], by = c("cohort_month", "player"))
  if (nrow(g)) {
    lim <- as.Date(sapply(g$cohort_month, function(m) as.character(end_m2(m))))
    g <- g[g$idx > K & g$score == 0 & as.Date(substr(as.character(g$ts), 1, 10)) < lim, ]
  }
  d$Y_RI <- d$player %in% g$player
  br <- unique(quantile(d$A, c(0, 1 / 3, 2 / 3, 1)))
  d$A_tertile <- cut(d$A, br, include.lowest = TRUE)
  tab <- aggregate(Y_RI ~ A_tertile, d, function(v) c(accounts = length(v), with_RI = sum(v)))
  data.frame(A_tertile = tab$A_tertile, accounts = tab$Y_RI[, "accounts"], with_RI_loss = tab$Y_RI[, "with_RI"],
             note = "games_seq holds the first 60 games only; window = after game K to end of M+2")
}
