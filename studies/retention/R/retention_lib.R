# INFER (library). Estimators for Study 2 (retention); plan: studies/retention/analysis_plan.md.
# Pure functions on data frames, so they can be tested on simulated data (tests/test_sim.R).
# Dependencies: base R, stats, splines, dplyr, sandwich, survival.

suppressPackageStartupMessages({
  library(dplyr)
  library(splines)
})

PREREG_TAG <- "retention-prereg-v1.0"

# ---------------------------------------------------------------- gate (plan §11)
# Outcome rates and models run only once the plan is tagged in the local repository.
require_prereg_tag <- function(tag = PREREG_TAG, repo = ".") {
  out <- tryCatch(system2("git", c("-C", repo, "tag", "-l", tag), stdout = TRUE, stderr = FALSE),
                  error = function(e) character())
  if (!identical(trimws(out), tag)) {
    stop("Pre-registration tag '", tag, "' not found. Outcome rates and models are locked until ",
         "the plan is tagged (plan §11). See studies/retention/README.md.", call. = FALSE)
  }
  sha <- system2("git", c("-C", repo, "rev-list", "-n", "1", tag), stdout = TRUE)
  invisible(sha)
}

# ---------------------------------------------------------------- design covariates W (plan §6.2)
# Time control (top 5 base+increment levels, else "other") x 4-hour UTC block, weekday,
# calendar week, colour, cohort month. Levels are fixed from the data before outcomes are used.
add_design_covariates <- function(d, top_tc = 5) {
  tc <- paste0(d$g1_tc_base, "+", d$g1_tc_inc)
  keep <- names(sort(table(tc), decreasing = TRUE))[seq_len(min(top_tc, length(unique(tc))))]
  d$tc5 <- factor(ifelse(tc %in% keep, tc, "other"))
  d$hour_block <- factor(d$g1_hour_utc %/% 4)
  d$weekday <- factor(d$g1_isodow)
  d$week <- factor(d$g1_week)
  d$colour <- factor(d$g1_colour)
  d$cohort <- factor(d$cohort_month)
  d$z1h <- d$z1 / 100
  d
}

W_TERMS <- "tc5:hour_block + weekday + week + colour + cohort"

# ---------------------------------------------------------------- OLS / 2SLS with HC2, CR1
# Drop terms whose factor variables have fewer than 2 levels in the data at hand (subgroups,
# a single cohort month in tests); a model never silently changes otherwise.
prune_formula <- function(f, data) {
  tt <- terms(f); labs <- attr(tt, "term.labels")
  ok <- vapply(labs, function(l) all(vapply(all.vars(str2lang(l)), function(v) {
    x <- data[[v]]
    if (is.null(x) || is.numeric(x)) return(TRUE)
    length(unique(x[!is.na(x)])) >= 2
  }, logical(1))), logical(1))
  labs <- if (any(ok)) labs[ok] else "1"
  out <- reformulate(labs, response = if (attr(tt, "response") == 1) f[[2]] else NULL,
                     intercept = attr(tt, "intercept") == 1)
  environment(out) <- environment(f)
  out
}
prune_rhs <- function(rhs, data) {
  f <- prune_formula(as.formula(paste("~", rhs)), data)
  paste(attr(terms(f), "term.labels"), collapse = " + ") |> (\(x) if (nzchar(x)) x else "1")()
}
lmp <- function(formula, data, ...) lm(prune_formula(formula, data), data = data, ...)
.drop_aliased <- function(X) {
  q <- qr(X)
  keep <- q$pivot[seq_len(q$rank)]
  X[, sort(keep), drop = FALSE]
}

ols_hc2 <- function(formula, data) {
  formula <- prune_formula(formula, data)
  mf <- model.frame(formula, data, na.action = na.omit)
  y <- model.response(mf)
  X <- .drop_aliased(model.matrix(attr(mf, "terms"), mf))
  q <- qr(X)
  b <- qr.coef(q, y)
  e <- as.vector(y - X %*% b)
  h <- rowSums(qr.Q(q)^2)
  XtXi <- chol2inv(qr.R(q))
  meat <- crossprod(X * (e / sqrt(1 - h)))
  V <- XtXi %*% meat %*% XtXi
  dimnames(V) <- list(colnames(X), colnames(X))
  list(coef = b, vcov = V, n = nrow(X), X = X, resid = e, y = y)
}

# Cluster-robust (CR1) OLS, for person-game rows (plan §8.1, RD6)
ols_cr1 <- function(formula, data, cluster) {
  formula <- prune_formula(formula, data)
  mf <- model.frame(formula, data, na.action = na.omit)
  cl <- data[[cluster]][match(rownames(mf), rownames(data))]
  y <- model.response(mf)
  X <- .drop_aliased(model.matrix(attr(mf, "terms"), mf))
  XtXi <- solve(crossprod(X))
  b <- as.vector(XtXi %*% crossprod(X, y)); names(b) <- colnames(X)
  e <- as.vector(y - X %*% b)
  S <- rowsum(X * e, cl)
  G <- nrow(S); n <- nrow(X); k <- ncol(X)
  adj <- G / (G - 1) * (n - 1) / (n - k)
  V <- adj * XtXi %*% crossprod(S) %*% XtXi
  dimnames(V) <- list(colnames(X), colnames(X))
  list(coef = b, vcov = V, n = n, clusters = G)
}

# 2SLS: one endogenous regressor `endog`, instruments `instr` (character), exogenous formula part
# `exog` (one-sided formula RHS as string). HC2 from the hat values of the second-stage design
# (or CR1 if `cluster` given). Also returns the first-stage F for the excluded instruments.
tsls <- function(data, y, endog, instr, exog, cluster = NULL) {
  exog <- prune_rhs(exog, data)
  f_all <- as.formula(paste(y, "~", paste(c(endog, instr), collapse = " + "), "+", exog))
  vars <- unique(c(all.vars(f_all), cluster))
  mf <- data[stats::complete.cases(data[, vars, drop = FALSE]), , drop = FALSE]
  Xex <- model.matrix(as.formula(paste("~", exog)), mf)
  Zm <- cbind(Xex, as.matrix(mf[, instr, drop = FALSE]))
  Zm <- .drop_aliased(Zm)
  Xex <- Xex[, colnames(Xex) %in% colnames(Zm), drop = FALSE]
  x <- mf[[endog]]; yy <- mf[[y]]
  # first stage
  fs <- lm.fit(Zm, x); fs_r <- lm.fit(Xex, x)
  q <- length(instr); dfr <- nrow(Zm) - ncol(Zm)
  # robust first-stage Wald F for excluded instruments
  Zi <- solve(crossprod(Zm)); e1 <- fs$residuals
  V1 <- Zi %*% crossprod(Zm * e1) %*% Zi
  idx <- match(instr, colnames(Zm))
  b1 <- fs$coefficients[idx]
  F_rob <- as.numeric(t(b1) %*% solve(V1[idx, idx, drop = FALSE]) %*% b1) / q
  xhat <- fs$fitted.values
  Xh <- cbind(Xex, xhat); colnames(Xh)[ncol(Xh)] <- endog
  X <- cbind(Xex, x); colnames(X)[ncol(X)] <- endog
  XhXi <- solve(crossprod(Xh))
  b <- as.vector(XhXi %*% crossprod(Xh, yy)); names(b) <- colnames(X)
  e <- as.vector(yy - X %*% b)
  if (is.null(cluster)) {
    h <- rowSums((Xh %*% XhXi) * Xh)
    V <- XhXi %*% crossprod(Xh * (e / sqrt(1 - h))) %*% XhXi
  } else {
    S <- rowsum(Xh * e, mf[[cluster]]); G <- nrow(S); n <- nrow(X); k <- ncol(X)
    V <- G / (G - 1) * (n - 1) / (n - k) * XhXi %*% crossprod(S) %*% XhXi
  }
  dimnames(V) <- list(colnames(X), colnames(X))
  list(coef = b, vcov = V, n = nrow(X), first_stage = c(coef = unname(b1[1]), F = F_rob))
}

# One coefficient as a tidy row: estimate, SE, two-sided 95% CI, one-sided bounds
tidy_coef <- function(fit, term, scale = 1, label = term) {
  est <- unname(fit$coef[term]) * scale
  se <- sqrt(fit$vcov[term, term]) * scale
  data.frame(term = label, estimate = est, se = se,
             lo95 = est - qnorm(0.975) * se, hi95 = est + qnorm(0.975) * se,
             upper97.5_1s = est + qnorm(0.975) * se, z = est / se,
             p_one_sided_lt0 = pnorm(est / se), n = fit$n)
}

# ---------------------------------------------------------------- primary (plan §2, §6.2)
primary_formula <- function(outcome = "y30", w = W_TERMS) as.formula(paste(outcome, "~ z1h +", w))

fit_primary <- function(d, outcome = "y30", w = W_TERMS) {
  fit <- ols_hc2(primary_formula(outcome, w), d)
  # beta in percentage points per 100 points of Z1
  tidy_coef(fit, "z1h", scale = 100, label = paste0("beta[", outcome, "] (pp per 100 pts Z1)"))
}

# S4: fixed effects for each time control x UTC hour x date x colour cell, by within-cell demeaning
# (Frisch-Waugh; HC1 with the absorbed cells counted in the degrees of freedom)
fit_primary_cells <- function(d, outcome = "y30") {
  cell <- interaction(d$tc5, d$g1_hour_utc, as.Date(d$t1), d$colour, drop = TRUE)
  yd <- d[[outcome]] - ave(d[[outcome]], cell); zd <- d$z1h - ave(d$z1h, cell)
  keep <- ave(rep(1, nrow(d)), cell, FUN = length) > 1
  yd <- yd[keep]; zd <- zd[keep]
  b <- sum(zd * yd) / sum(zd^2); e <- yd - b * zd
  n <- length(yd); G <- nlevels(droplevels(cell[keep]))
  v <- sum(zd^2 * e^2) / sum(zd^2)^2 * n / (n - G - 1)
  fit <- list(coef = c(z1h = b), vcov = matrix(v, 1, 1, dimnames = list("z1h", "z1h")), n = n)
  tidy_coef(fit, "z1h", 100, paste0("beta[", outcome, "] cell FE (pp per 100 pts Z1)"))
}

# Logit with the same terms, average marginal effect per 100 points (delta method, HC0)
fit_primary_logit_ame <- function(d, outcome = "y30", w = W_TERMS) {
  g <- glm(prune_formula(primary_formula(outcome, w), d), data = d, family = binomial())
  b <- coef(g); ok <- !is.na(b); X <- model.matrix(g)[, ok, drop = FALSE]; b <- b[ok]
  V <- sandwich::vcovHC(g, type = "HC0")[names(b), names(b)]
  eta <- as.vector(X %*% b); p <- plogis(eta); dp <- p * (1 - p)
  bz <- b["z1h"]
  ame <- mean(dp) * bz
  grad <- colMeans(X * (dp * (1 - 2 * p))) * bz
  grad["z1h"] <- grad["z1h"] + mean(dp)
  se <- sqrt(as.numeric(t(grad) %*% V %*% grad))
  data.frame(term = paste0("AME[", outcome, "] logit (pp per 100 pts Z1)"), estimate = 100 * ame,
             se = 100 * se, lo95 = 100 * (ame - 1.96 * se), hi95 = 100 * (ame + 1.96 * se),
             upper97.5_1s = 100 * (ame + 1.96 * se), z = ame / se, p_one_sided_lt0 = pnorm(ame / se),
             n = nrow(X))
}

# First stage: points dropped in game 1 on Z1 (plan §6.3 step 3)
fit_first_stage <- function(d, w = W_TERMS) {
  fit <- ols_hc2(as.formula(paste("d1 ~ z1h +", w)), d)
  r <- tidy_coef(fit, "z1h", label = "pi (points dropped in game 1 per 100 pts Z1)")
  r$F <- r$z^2
  r
}

# IV: effect of one point dropped in game 1 (plan §6.4)
fit_primary_iv <- function(d, outcome = "y30", w = W_TERMS) {
  f <- tsls(d, outcome, "d1", "z1h", w)
  r <- tidy_coef(f, "d1", scale = 100, label = paste0("beta/pi[", outcome, "] (pp per point dropped in game 1)"))
  r$first_stage_F <- f$first_stage["F"]
  r$reported <- f$first_stage["F"] >= 10
  r
}

# Balance: partial R^2 of each W block for Z1 (plan §6.3 step 1), and the placebo (step 2)
balance_table <- function(d, w_blocks = c("tc5:hour_block", "weekday", "week", "colour", "cohort")) {
  full <- lmp(as.formula(paste("z1 ~", paste(w_blocks, collapse = " + "))), data = d)
  rss_full <- sum(residuals(full)^2)
  out <- lapply(w_blocks, function(b) {
    red <- setdiff(w_blocks, b)
    f <- if (length(red)) paste("z1 ~", paste(red, collapse = " + ")) else "z1 ~ 1"
    rss_red <- sum(residuals(lmp(as.formula(f), data = d))^2)
    data.frame(block = b, partial_R2 = (rss_red - rss_full) / rss_red)
  })
  rbind(do.call(rbind, out),
        data.frame(block = "ALL (R2 of Z1 on W)", partial_R2 = summary(full)$r.squared))
}

placebo_no_diff <- function(d, w = W_TERMS) {
  d$no_diff <- as.integer(d$start_status == "no_diff")
  tidy_coef(ols_hc2(as.formula(paste("no_diff ~ z1h +", w)), d), "z1h", scale = 100,
            label = "placebo: P(game 1 lacks RatingDiff), pp per 100 pts Z1")
}

# ---------------------------------------------------------------- S1: untrusted component (plan §9)
# Two-component Gaussian mixture on Z1 net of W, fitted by EM. Returns the fit and the posterior
# probability of the lower component.
mixture2 <- function(r, iter = 500, tol = 1e-8) {
  m <- quantile(r, c(0.25, 0.75)); s <- rep(sd(r), 2); w <- c(0.5, 0.5); ll0 <- -Inf
  for (it in seq_len(iter)) {
    d1 <- w[1] * dnorm(r, m[1], s[1]); d2 <- w[2] * dnorm(r, m[2], s[2])
    tot <- d1 + d2; p1 <- d1 / tot
    ll <- sum(log(tot)); if (abs(ll - ll0) < tol * abs(ll)) break; ll0 <- ll
    w <- c(mean(p1), 1 - mean(p1))
    m <- c(sum(p1 * r) / sum(p1), sum((1 - p1) * r) / sum(1 - p1))
    s <- sqrt(c(sum(p1 * (r - m[1])^2) / sum(p1), sum((1 - p1) * (r - m[2])^2) / sum(1 - p1)))
  }
  lo <- which.min(m)
  post_lo <- if (lo == 1) p1 else 1 - p1
  ll1 <- sum(dnorm(r, mean(r), sd(r), log = TRUE))
  list(mean = m, sd = s, weight = w, lower = lo, post_lower = post_lo,
       loglik = ll, loglik_1comp = ll1, bic_gain = 2 * (ll - ll1) - 3 * log(length(r)))
}

untrusted_check <- function(d, w = W_TERMS) {
  r <- residuals(lmp(as.formula(paste("z1 ~", w)), data = d))
  mx <- mixture2(r)
  lo <- mx$lower; hi <- 3 - lo
  shift <- mx$mean[lo] - mx$mean[hi]
  # plan §6.1 / Study 1 §7: an untrusted component sits ~100 lower with about half the spread
  found <- mx$bic_gain > 10 && shift > -160 && shift < -50 && mx$sd[lo] < 0.8 * mx$sd[hi]
  list(summary = data.frame(shift = shift, sd_lower = mx$sd[lo], sd_upper = mx$sd[hi],
                            weight_lower = mx$weight[lo], bic_gain = mx$bic_gain, found = found),
       exclude = if (found) mx$post_lower > 0.5 else rep(FALSE, length(r)))
}

# ---------------------------------------------------------------- landmark (plan §7)
X_TERMS <- paste(W_TERMS, "+ arena_share + swiss_share + non_pool_share + modal_tc")

prep_landmark <- function(l) {
  l <- add_design_covariates(l)
  mt <- names(sort(table(l$modal_tc), decreasing = TRUE))[seq_len(min(3, length(unique(l$modal_tc))))]
  l$modal_tc <- factor(ifelse(l$modal_tc %in% mt, l$modal_tc, "other"))
  l$non_pool_share[is.na(l$non_pool_share)] <- 0
  l$R_K_band <- cut(l$R_K, c(-Inf, 1200, 1500, Inf), right = FALSE,
                    labels = c("<1200", "1200-1499", ">=1500"))
  l
}

fit_landmark_L1 <- function(l, outcome = "y30", x = X_TERMS) {
  f <- as.formula(paste(outcome, "~ A + ns(R_K, 4) +", x))
  tidy_coef(ols_hc2(f, l), "A", scale = 100, label = paste0("phi[", outcome, "] L1 (pp per point of A | R_K)"))
}

fit_landmark_L2 <- function(l, outcome = "y30", x = X_TERMS) {
  ll <- l[!is.na(l$z_pool), ]
  ll$zph <- ll$z_pool / 100
  f <- tsls(ll, outcome, "A", "zph", x)
  r <- tidy_coef(f, "A", scale = 100, label = paste0("phi_IV[", outcome, "] L2 (pp per point of A, Z instrument)"))
  r$first_stage_F <- f$first_stage["F"]; r$reported <- f$first_stage["F"] >= 10
  r
}

fit_landmark_bands <- function(l, outcome = "y30", x = X_TERMS) {
  f <- as.formula(paste(outcome, "~ A:R_K_band + R_K_band + ns(R_K, 4) +", x))
  fit <- ols_hc2(f, l)
  terms <- grep("^A:R_K_band|^R_K_band.*:A$", names(fit$coef), value = TRUE)
  do.call(rbind, lapply(terms, function(t) tidy_coef(fit, t, scale = 100, label = paste0("phi by band: ", t))))
}

# E-value (VanderWeele & Ding) for a risk ratio; plan S9
evalue_rr <- function(rr) { rr <- ifelse(rr < 1, 1 / rr, rr); rr + sqrt(rr * (rr - 1)) }

# Standardised risks at two values of A from the L1 fit (g-computation), for the E-value
landmark_rr <- function(l, outcome = "y30", x = X_TERMS, a_lo = NULL, a_hi = NULL) {
  a_lo <- a_lo %||% quantile(l$A, 0.25); a_hi <- a_hi %||% quantile(l$A, 0.75)
  m <- lmp(as.formula(paste(outcome, "~ A + ns(R_K, 4) +", x)), data = l)
  pr <- function(a) { la <- l; la$A <- a; mean(suppressWarnings(predict(m, la))) }
  p_lo <- pr(a_lo); p_hi <- pr(a_hi)
  data.frame(A_lo = a_lo, A_hi = a_hi, risk_lo = p_lo, risk_hi = p_hi, rr = p_hi / p_lo,
             evalue = evalue_rr(p_hi / p_lo))
}
`%||%` <- function(a, b) if (is.null(a)) b else a

# ---------------------------------------------------------------- person-game (plan §8.1)
prep_games <- function(g, acc) {
  g <- g[!is.na(g$q) & g$source %in% "pool" & !is.na(g$z_j), ]
  g <- merge(g, acc[, c("player", "tc5", "hour_block", "weekday", "week", "colour", "cohort")], by = "player")
  g$zjh <- g$z_j / 100
  g$jf <- factor(g$j)
  g$jband <- cut(g$j, c(0, 1, 3, 6, 10, Inf), labels = c("1", "2-3", "4-6", "7-10", "11-15"))
  rownames(g) <- NULL
  g
}

fit_games_seq <- function(g, w = W_TERMS) {
  f <- as.formula(paste("q ~ zjh + jf + ns(elo, 3) +", w))
  pooled <- tidy_coef(ols_cr1(f, g, "player"), "zjh", scale = 100,
                      label = "beta_seq pooled (pp quit per 100 pts Z_j)")
  fb <- as.formula(paste("q ~ zjh:jband + jf + ns(elo, 3) +", w))
  fit <- ols_cr1(fb, g, "player")
  terms <- grep("^zjh:jband|^jband.*:zjh$", names(fit$coef), value = TRUE)
  bands <- do.call(rbind, lapply(terms, function(t) tidy_coef(fit, t, scale = 100, label = t)))
  fs <- lapply(levels(g$jband), function(b) {
    gb <- g[g$jband == b, ]
    if (nrow(gb) < 50) return(NULL)
    et <- if (length(unique(gb$elo)) > 10) "+ ns(elo, 3)" else ""   # game 1: everyone at 1500
    jt <- if (length(unique(gb$j)) > 1) "+ jf" else ""
    r <- tidy_coef(ols_cr1(as.formula(paste("d_j ~ zjh", jt, et, "+", w)), gb, "player"), "zjh",
                   label = paste0("first stage, j band ", b))
    r$F <- r$z^2; r
  })
  pooled$F <- NA; bands$F <- NA
  rbind(pooled, bands, do.call(rbind, fs))
}
