# Stage: spec (design-stage precision analysis for Study 1; simulation, reads NO outcome data)
# studies/precision/R/precision.R
#
# Why is a three-month cohort window (2025-03 to 2025-05, pooled; plan §3.3)
# enough? Expected CI half-widths and minimum detectable effects (MDE) for
# Study 1's primary estimand (theta, the log-OR of a fair-play flag per
# game-point dropped in the first K = 10 games, plan §8.1), for 1 to 12
# cohort months, at plausible flag base rates, and after the plan's
# detection-bias corrections (§10), which add uncertainty.
#
# Every input is outcome-free for the cohort (see INPUTS below and
# ../README.md): projected cohort counts and sigma(A | S) from
# docs/plan_checks.md, an out-of-cohort flag rate (2025-06 starters, already
# seen in the plan checks), and the calibrated pairing simulator of
# studies/self_report_start (fitted to outcome-free game sequences). The
# flag model in the Monte Carlo is invented (illustrative theta, r, Se).
#
# Usage, from the repo root:
#   Rscript studies/precision/R/precision.R [reps]      # default reps = 200
# Writes studies/precision/results/*.csv and sessionInfo.txt. Base R + splines.

args <- commandArgs(trailingOnly = TRUE)
REPS <- if (length(args) >= 1) as.integer(args[1]) else 200L
out_dir <- "studies/precision/results"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

suppressPackageStartupMessages(library(splines))
source("R/study1/infer_lib.R")                    # fit_logit, fit_misclass (the plan's estimators)
source("studies/self_report_start/R/glicko2.R")
source("studies/self_report_start/R/simulate.R")  # calibrated pairing + Glicko-2 simulator

# --------------------------------------------------------------------------- #
# INPUTS. tag: V = verified/measured outcome-free; A = assumption.

INPUTS <- data.frame(rbind(
  c("n_month_lo", 26000, "V", "Eligible accounts per cohort month, low projection (docs/plan_checks.md item 4)"),
  c("n_month_hi", 34000, "V", "Eligible accounts per cohort month, high projection (same)"),
  c("keep_rc", 0.975, "V", "Share kept by the reverse-causation exclusion, 2-3% removed (plan_checks item 6)"),
  c("open_share", 0.90, "V", "Share open at T: 10% of non-cohort 2025-06 starters unavailable (plan_checks item 2)"),
  c("sigma_A_S", 1.38, "V", "SD of A (K = 10) given rating at game 20 (plan_checks item 1; plan §8.5)"),
  c("flag_open_x", 3, "V", "Flagged among open non-cohort 2025-06 starters (plan_checks item 2): numerator"),
  c("flag_open_n", 262, "V", "Same: denominator. All starters, not only those reaching N = 20"),
  c("sd_Z1_obs", 1.47, "V", "SD of the game-1 opponent offset, hundreds of points, non-tournament games, 2025-03 slice (plan §7 item 6)"),
  c("pool_share", 0.79, "V", "Share of first-10 games with source = pool (plan_checks note 2), proxy for game 1"),
  c("logr_prior_sd", 0.10, "V", "SD of the pre-specified prior log r ~ N(0, 0.1^2) (plan §10)"),
  c("alpha_one_sided", 0.025, "V", "One-sided alpha (plan D4)"),
  c("power", 0.80, "A", "Power for the MDE"),
  c("theta_illustr", log(1.10), "A", "Illustrative effect, OR 1.10 per point (as in studies/self_report_start)")
), stringsAsFactors = FALSE)
names(INPUTS) <- c("name", "value", "tag", "source")
I <- setNames(as.numeric(INPUTS$value), INPUTS$name)

n_month <- mean(I[c("n_month_lo", "n_month_hi")])        # 30,000
n_eff <- function(m, per = n_month) m * per * I["keep_rc"] * I["open_share"]
za <- qnorm(1 - I["alpha_one_sided"]); zb <- qnorm(I["power"])
z975 <- qnorm(0.975)

p_obs <- I["flag_open_x"] / I["flag_open_n"]
p_ci <- binom.test(I["flag_open_x"], I["flag_open_n"])$conf.int
P_GRID <- c(0.005, 0.01, 0.02, 0.03)
MONTHS <- c(1, 2, 3, 6, 12)

# --------------------------------------------------------------------------- #
# 1. Calibrated simulator: IQR of A, sigma(A | S) as simulated, and the
#    natural-experiment first stage dA/dZ1 (outcome-free by construction).

fit <- read.csv("studies/self_report_start/results/calibration_fit.csv")
fit <- setNames(fit$value, fit$param)
rsn_std <- function(n, alpha) {                    # as in studies/self_report_start/R/run_policies.R
  delta <- alpha / sqrt(1 + alpha^2)
  z <- delta * abs(rnorm(n)) + sqrt(1 - delta^2) * rnorm(n)
  m <- delta * sqrt(2 / pi); (z - m) / sqrt(1 - m^2)
}
sim_pars <- default_sim_pars(sigma_m = fit[["sigma_m"]], kappa = fit[["kappa"]], gamma = fit[["gamma"]],
                             n_games = 20L)
sim_cohort_X <- function(n) {
  eta <- pmax(fit[["mean"]] + fit[["sd"]] * rsn_std(n, fit[["alpha"]]), 400)
  g <- sim_games(eta, start_status_quo(eta), sim_pars)
  data.frame(eta = eta, A = rowSums(1 - g$score[, 1:10]), S = g$r_post[, 20],
             Z1 = (g$opp[, 1] - 1500) / 100)          # game-1 opponent offset, hundreds of points
}

set.seed(20261124)
big <- sim_cohort_X(400000)
fs <- lm(A ~ Z1 + ns(S, 4), data = big)
pi_hat <- unname(coef(fs)["Z1"])
pr2 <- 1 - sum(resid(fs)^2) / sum(resid(lm(A ~ ns(S, 4), data = big))^2)
sim_summary <- data.frame(
  quantity = c("mean_A10", "sd_A10", "sd_A10_given_S20", "iqr_A10", "sd_Z1_hundreds",
               "first_stage_pi_per100", "first_stage_partial_R2"),
  value = c(mean(big$A), sd(big$A), sigma(lm(A ~ ns(S, 4), data = big)),
            unname(diff(quantile(big$A, c(.25, .75)))), sd(big$Z1), pi_hat, pr2))
iqrA <- sim_summary$value[sim_summary$quantity == "iqr_A10"]
sdZ <- sim_summary$value[sim_summary$quantity == "sd_Z1_hundreds"]

# --------------------------------------------------------------------------- #
# 2. Analytic precision (rare-outcome logistic information approximation)
#    SE(theta) ~ [n p (1-p) sigma^2_{A|S}]^{-1/2}                  (plan §8.5)
#    IV (Wald / control function): SE ~ SE(gamma_RF) / pi,
#      SE(gamma_RF) ~ [n_pool p (1-p) sd(Z1)^2]^{-1/2}
#    Deterministic bias shift (§10): theta_true = theta_hat - log r, same SE.
#    Probabilistic (§10): total SD ~ sqrt(SE^2 + sd(log r)^2).

grid <- expand.grid(months = MONTHS, p = P_GRID)
grid$n <- n_eff(grid$months)
grid$se <- 1 / sqrt(grid$n * grid$p * (1 - grid$p) * I["sigma_A_S"]^2)
grid$halfwidth_logOR <- z975 * grid$se
grid$ci_factor_OR <- exp(grid$halfwidth_logOR)            # 95% CI = OR ×/÷ this
grid$mde_OR <- exp((za + zb) * grid$se)
grid$mde_OR_IQR <- exp((za + zb) * grid$se * iqrA)
grid$power_OR110 <- pnorm(I["theta_illustr"] / grid$se - za)
grid$se_total_prior <- sqrt(grid$se^2 + I["logr_prior_sd"]^2)
grid$halfwidth_total_prior <- z975 * grid$se_total_prior
grid$se_iv <- 1 / sqrt(grid$n * I["pool_share"] * grid$p * (1 - grid$p) * I["sd_Z1_obs"]^2) / pi_hat
grid$mde_OR_iv <- exp((za + zb) * grid$se_iv)
pr2_obs <- pi_hat^2 * I["sd_Z1_obs"]^2 / I["sigma_A_S"]^2      # partial R2 at the observed SDs
grid$first_stage_F <- grid$n * I["pool_share"] * pr2_obs / (1 - pr2_obs)
grid$n_lo <- n_eff(grid$months, I["n_month_lo"]); grid$n_hi <- n_eff(grid$months, I["n_month_hi"])
grid$mde_OR_nlo <- exp((za + zb) / sqrt(grid$n_lo * grid$p * (1 - grid$p) * I["sigma_A_S"]^2))
# months of data the IV would need to detect OR 1.10 at 80% power
iv_months_needed <- sapply(P_GRID, function(p) {
  se_needed <- I["theta_illustr"] / (za + zb)
  se1 <- 1 / sqrt(n_eff(1) * I["pool_share"] * p * (1 - p) * I["sd_Z1_obs"]^2) / pi_hat
  unname((se1 / se_needed)^2)
})

# --------------------------------------------------------------------------- #
# 3. Monte Carlo check at the three-month n: does the analytic SE hold, and
#    how much do the plan's exact corrections (§10: ML with Se(A) = Se0 r^A,
#    and 1/Se case weights) inflate the SD of theta_hat relative to the
#    uncorrected fit? Covariates: ns(S, 4) only. Flag model invented.

mc_one <- function(rep, n, r_grid, theta, se_mid = 0.4, target = 0.01) {
  X <- sim_cohort_X(n)
  b0 <- qlogis(target / se_mid) - theta * mean(X$A)   # true rate ~ target / Se, observed ~ target
  C <- rbinom(n, 1, plogis(b0 + theta * X$A - 0.0005 * (X$eta - 1250)))
  Xm <- cbind("(Intercept)" = 1, A = X$A, ns(X$S, 4))
  colnames(Xm)[-(1:2)] <- paste0("nsS", 1:4)
  Xz <- cbind("(Intercept)" = 1, Z1 = X$Z1, Xm[, -(1:2)])
  pi_r <- coef(lm.fit(Xz, X$A))[["Z1"]]
  u <- runif(n)
  do.call(rbind, lapply(r_grid, function(r) {
    Se <- pmin(1, se_mid * r^(X$A - 5))
    y <- as.integer(C == 1 & u < Se)                   # Sp = 1; common random numbers across r
    f0 <- fit_logit(Xm, y)
    f1 <- fit_misclass(Xm, y, Se, 0, start = replace(f0$coef, "A", f0$coef[["A"]] - log(r)))
    f2 <- fit_logit(Xm, y, w = ifelse(y == 1, 1 / Se, 1))
    rf <- fit_logit(Xz, y)
    data.frame(rep = rep, r = r, events = sum(y), p_obs = mean(y),
               method = c("uncorrected", "exact ML (Se known)", "weight 1/Se", "IV (reduced form / first stage)"),
               theta = c(f0$coef[["A"]], f1$coef[["A"]], f2$coef[["A"]], rf$coef[["Z1"]] / pi_r),
               se = c(sqrt(f0$vcov["A", "A"]), sqrt(f1$vcov["A", "A"]), sqrt(f2$vcov["A", "A"]),
                      sqrt(rf$vcov["Z1", "Z1"]) / pi_r))
  }))
}

n3 <- round(n_eff(3))
t0 <- Sys.time()
set.seed(7)
mc <- do.call(rbind, lapply(seq_len(REPS), function(i) {
  if (i %% 20 == 0) message("rep ", i, " / ", REPS, "  ", format(Sys.time() - t0, digits = 3))
  mc_one(i, n3, c(1, 1.1, 1.2), I["theta_illustr"])
}))
mcs <- do.call(rbind, lapply(split(mc, list(mc$method, mc$r), drop = TRUE), function(d) {
  data.frame(method = d$method[1], r = d$r[1], reps = nrow(d), n = n3, mean_events = mean(d$events),
             mean_p_obs = mean(d$p_obs), mean_theta = mean(d$theta), true_theta = unname(I["theta_illustr"]),
             emp_sd = sd(d$theta), mean_se = mean(d$se),
             power_one_sided = mean(d$theta / d$se > za))
}))
base_sd <- with(mcs[mcs$method == "uncorrected", ], setNames(emp_sd, r))
mcs$sd_ratio_vs_uncorrected <- mcs$emp_sd / base_sd[as.character(mcs$r)]
# analytic SE at the simulated n and observed rate, using the simulator's own sigma(A|S)
sdAS_sim <- sim_summary$value[sim_summary$quantity == "sd_A10_given_S20"]
mcs$analytic_se_sim_sigma <- ifelse(mcs$method == "IV (reduced form / first stage)",
  1 / sqrt(n3 * mcs$mean_p_obs * (1 - mcs$mean_p_obs) * sdZ^2) / pi_hat,
  1 / sqrt(n3 * mcs$mean_p_obs * (1 - mcs$mean_p_obs) * sdAS_sim^2))
mcs <- mcs[order(mcs$r, match(mcs$method, unique(mc$method))), ]

# --------------------------------------------------------------------------- #
# write

write.csv(INPUTS, file.path(out_dir, "inputs.csv"), row.names = FALSE)
write.csv(data.frame(quantity = c("p_open_flag_2025_06", "ci_lo", "ci_hi"), value = c(p_obs, p_ci)),
          file.path(out_dir, "base_rate.csv"), row.names = FALSE)
write.csv(sim_summary, file.path(out_dir, "sim_summary.csv"), row.names = FALSE)
write.csv(grid, file.path(out_dir, "precision_grid.csv"), row.names = FALSE)
write.csv(data.frame(p = P_GRID, iv_months_for_OR110 = iv_months_needed),
          file.path(out_dir, "iv_months_needed.csv"), row.names = FALSE)
write.csv(mc, file.path(out_dir, "mc_draws.csv"), row.names = FALSE)
write.csv(mcs, file.path(out_dir, "mc_summary.csv"), row.names = FALSE)
writeLines(c(capture.output(sessionInfo()), "", paste("reps:", REPS), paste("run:", format(Sys.time(), tz = "UTC", usetz = TRUE))),
           file.path(out_dir, "sessionInfo.txt"))
message("wrote ", out_dir, " in ", format(Sys.time() - t0, digits = 3))
