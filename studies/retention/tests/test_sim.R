# INFER test. Simulated data with known effects; checks that the estimators in R/retention_lib.R
# recover them. Run from the repo root:
#   Rscript studies/retention/tests/test_sim.R
# Takes about half a minute. Needs dplyr, sandwich, survival, testthat.

suppressPackageStartupMessages(library(testthat))
source("studies/retention/R/retention_lib.R")
set.seed(20261124)

ln10_4 <- log(10) / 4                 # d E / d (offset / 100) = E (1 - E) ln10 / 4
expect_score <- function(own, opp) 1 / (1 + 10^((opp - own) / 400))

# ------------------------------------------------------------------ DGP for accounts
sim_accounts <- function(n = 30000, eff_loss = -0.05, p_untrusted = 0.10) {
  d <- data.frame(
    cohort_month = sample(c("2025-03", "2025-04", "2025-05"), n, TRUE),
    g1_tc_base = sample(c(600, 600, 900, 1800, 300), n, TRUE), g1_tc_inc = 0,
    g1_hour_utc = sample(0:23, n, TRUE), g1_isodow = sample(1:7, n, TRUE),
    g1_colour = sample(c("white", "black"), n, TRUE),
    start_status = sample(c("ok", "no_diff"), n, TRUE, prob = c(0.92, 0.08)))
  d$g1_week <- paste0(d$cohort_month, "-w", sample(1:4, n, TRUE))
  d$player <- sprintf("p%06d", seq_len(n))
  skill <- rnorm(n, 1300, 300)
  untrusted <- rbinom(n, 1, p_untrusted)
  pool_shift <- -48 + 20 * (d$g1_tc_base == 1800) - 15 * (d$g1_hour_utc %/% 4 == 1)
  d$z1 <- round(ifelse(untrusted == 1, pool_shift - 100 + rnorm(n, 0, 75), pool_shift + rnorm(n, 0, 150)))
  E <- expect_score(skill, 1500 + d$z1)
  d$d1 <- 1 - rbinom(n, 1, E)
  # retention: skill confounds d1 and y; untrusted accounts churn more (violates S1 independence)
  p <- 0.30 + 0.0002 * (skill - 1300) + eff_loss * d$d1 - 0.05 * untrusted
  d$y30 <- rbinom(n, 1, pmin(pmax(p, 0.01), 0.99))
  d$y7 <- rbinom(n, 1, pmin(pmax(p + 0.2, 0.01), 0.99))
  d$untrusted <- untrusted
  attr(d, "beta_true_pp") <- 100 * eff_loss * mean(E * (1 - E)) * ln10_4
  attr(d, "skill") <- skill
  add_design_covariates(d)
}

test_that("primary reduced form recovers beta; the naive loss regression does not", {
  d <- sim_accounts()
  d0 <- d[d$untrusted == 0, ]
  bt <- attr(d0, "beta_true_pp")
  r <- fit_primary(d0)
  expect_lt(abs(r$estimate - bt), 4 * r$se)
  expect_lt(r$se, 0.6)
  naive <- tidy_coef(ols_hc2(as.formula(paste("y30 ~ d1 +", W_TERMS)), d0), "d1", 100)
  expect_gt(abs(naive$estimate - (-5)), 3 * naive$se)  # skill confounding biases it
  iv <- fit_primary_iv(d0)
  expect_true(iv$reported)
  expect_lt(abs(iv$estimate - (-5)), 4 * iv$se)
  ame <- fit_primary_logit_ame(d0)
  expect_lt(abs(ame$estimate - bt), 4 * ame$se)
  fs <- fit_first_stage(d0)
  expect_gt(fs$F, 10)
  pl <- placebo_no_diff(d0)
  expect_lt(abs(pl$z), 4)
})

test_that("untrusted component is found and its exclusion removes the bias", {
  d <- sim_accounts(p_untrusted = 0.15)
  chk <- untrusted_check(d)
  expect_true(chk$summary$found)
  expect_lt(abs(chk$summary$shift + 100), 40)
  agree <- mean(chk$exclude == (d$untrusted == 1))
  expect_gt(agree, 0.75)
  bal <- balance_table(d)
  expect_true(all(c("partial_R2") %in% names(bal)))
})

test_that("a pure null is not rejected too often (size check, 40 reps)", {
  rej <- replicate(40, {
    d <- sim_accounts(n = 8000, eff_loss = 0, p_untrusted = 0)
    fit_primary(d)$p_one_sided_lt0 < 0.025
  })
  expect_lte(sum(rej), 5)              # nominal 1; P(X >= 6 | Bin(40, .025)) < 0.001
})

# ------------------------------------------------------------------ landmark DGP (plan §7)
sim_landmark <- function(n = 30000, eff_A = -0.02, K = 10) {
  d <- sim_accounts(n)
  skill <- attr(d, "skill")
  elo <- rep(1500, n); A <- numeric(n); zsum <- numeric(n)
  for (j in seq_len(K)) {
    z <- rnorm(n, 0, 0.3 * max(500 - 40 * (j - 1), 110))
    E <- expect_score(skill, elo + z)
    s <- rbinom(n, 1, E)
    A <- A + 1 - s; zsum <- zsum + z
    elo <- elo + max(240 - 22 * (j - 1), 30) * (s - expect_score(elo, elo + z))
  }
  d$A <- A; d$R_K <- round(elo); d$z_pool <- zsum / K
  d$arena_share <- 0; d$swiss_share <- 0; d$non_pool_share <- 0; d$modal_tc <- paste0(d$g1_tc_base, "+0")
  p <- 0.35 + 0.0002 * (skill - 1300) + eff_A * A
  d$y30 <- rbinom(n, 1, pmin(pmax(p, 0.01), 0.99))
  prep_landmark(d)
}

test_that("landmark IV recovers phi; L1, bands and E-value run", {
  l <- sim_landmark()
  iv <- fit_landmark_L2(l)
  expect_true(iv$reported)
  expect_lt(abs(iv$estimate - (-2)), 4 * iv$se)
  l1 <- fit_landmark_L1(l)
  expect_true(is.finite(l1$estimate))
  b <- fit_landmark_bands(l)
  expect_equal(nrow(b), 3)
  rr <- landmark_rr(l)
  expect_true(rr$evalue >= 1)
})

# ------------------------------------------------------------------ person-game DGP (plan §8.1)
test_that("game-by-game reduced form recovers the per-game effect", {
  n <- 12000; eff <- 0.06
  acc <- sim_accounts(n)
  skill <- attr(acc, "skill")
  rows <- list(); elo <- rep(1500, n); alive <- rep(TRUE, n); slope <- numeric()
  for (j in 1:15) {
    rd <- max(500 - 30 * (j - 1), 110)
    z <- round(rnorm(n, 0, 0.3 * rd))
    E <- expect_score(skill, elo + z)
    s <- rbinom(n, 1, E)
    q <- rbinom(n, 1, pmin(0.15 + eff * (1 - s), 1))
    idx <- which(alive)
    rows[[j]] <- data.frame(player = acc$player[idx], j = j, elo = round(elo[idx]), z_j = z[idx],
                            d_j = 1 - s[idx], q = q[idx], source = "pool")
    slope <- c(slope, E[idx] * (1 - E[idx]))
    elo <- elo + max(240 - 15 * (j - 1), 30) * (s - expect_score(elo, elo + z))
    alive <- alive & q == 0
  }
  g <- prep_games(do.call(rbind, rows), acc)
  bt <- 100 * eff * mean(slope) * ln10_4
  r <- fit_games_seq(g)
  pooled <- r[1, ]
  expect_lt(abs(pooled$estimate - bt), 4 * pooled$se)
  expect_true(any(grepl("first stage", r$term)))
})

cat("All simulation tests done.\n")
