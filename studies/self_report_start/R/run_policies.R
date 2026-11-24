# Stage: INFER (simulation; reads no outcome data)
# run_policies.R: compare starting-rating policies for new rapid players.
#
# Inputs: results/calibration_fit.csv and results/calibration_boot.csv
# (from calibrate.R). Outputs in results/:
#   policies_base.csv         metrics by policy at the base-case assumptions
#   policies_by_band.csv      mean A10 and share crushed by true-strength band
#   assumption_draws.csv      one row per draw of the assumptions (Monte Carlo
#                             over everything flagged ASSUMPTION), with outputs
#   assumption_summary.csv    median and 2.5-97.5% over those draws
#   assumption_drivers.csv    which assumption moves the headline (standardised
#                             regression coefficients)
#
# Usage: Rscript R/run_policies.R [n_players_base] [n_draws] [n_players_draw]

args <- commandArgs(trailingOnly = TRUE)
here <- if (length(f <- grep("^--file=", commandArgs(FALSE), value = TRUE)))
  dirname(normalizePath(sub("^--file=", "", f))) else "R"
source(file.path(here, "glicko2.R")); source(file.path(here, "simulate.R"))
res_dir <- file.path(here, "..", "results")
n_base  <- if (length(args) >= 1) as.integer(args[1]) else 100000L
n_draws <- if (length(args) >= 2) as.integer(args[2]) else 200L
n_draw  <- if (length(args) >= 3) as.integer(args[3]) else 20000L

fit  <- setNames(read.csv(file.path(res_dir, "calibration_fit.csv"))$value,
                 read.csv(file.path(res_dir, "calibration_fit.csv"))$param)
bfit <- read.csv(file.path(res_dir, "calibration_boot.csv"))

rsn_std <- function(n, alpha) {
  delta <- alpha / sqrt(1 + alpha^2)
  z <- delta * abs(rnorm(n)) + sqrt(1 - delta^2) * rnorm(n)
  m <- delta * sqrt(2 / pi); (z - m) / sqrt(1 - m^2)
}
draw_eta <- function(n, mean, sd, alpha) pmax(mean + sd * rsn_std(n, alpha), 400)

ANCHORS <- c(800, 1100, 1500, 1900)
self_report_base <- list(lambda = 0.7, bias = 100, sd_err = 200, skip = 0.2, sandbag = 0.02)

# All policies on the same players and the same random stream (common random
# numbers), so differences between policies carry little Monte Carlo noise.
run_all <- function(eta, pars, sr = self_report_base, seed = 1, fixed_at = NULL, only = NULL) {
  if (is.null(fixed_at)) fixed_at <- round(median(eta) / 50) * 50
  pol <- list(
    status_quo        = function() start_status_quo(eta),
    fixed_median      = function() start_fixed(eta, fixed_at),
    self_report       = function() do.call(start_self_report, c(list(eta, anchors = ANCHORS), sr)),
    self_report_honest = function() start_self_report(eta, anchors = ANCHORS, lambda = 1, bias = 0,
                                                      sd_err = 150, skip = 0, sandbag = 0),
    self_report_median_default = function() do.call(start_self_report,
                                   c(list(eta, anchors = ANCHORS, skip_start = fixed_at), sr)),
    self_report_rd350 = function() do.call(start_self_report, c(list(eta, anchors = ANCHORS, rd0 = 350), sr)),
    oracle            = function() start_oracle(eta)
  )
  if (!is.null(only)) pol <- pol[only]
  lapply(pol, function(f) {
    set.seed(seed); st <- f()
    set.seed(seed + 1); s <- sim_games(eta, st, pars)
    m <- player_metrics(s); m$band <- st$band; m
  })
}

band_of <- function(eta) cut(eta, c(-Inf, 1000, 1300, 1700, Inf),
                               labels = c("<1000", "1000-1299", "1300-1699", ">=1700"), right = FALSE)

# ---- base case ------------------------------------------------------------------
set.seed(20261124)
eta <- draw_eta(n_base, fit["mean"], fit["sd"], fit["alpha"])
pars0 <- default_sim_pars(sigma_m = unname(fit["sigma_m"]), kappa = unname(fit["kappa"]),
                          gamma = unname(fit["gamma"]), n_games = 50L)
base <- run_all(eta, pars0)
tab <- do.call(rbind, lapply(base, summarise_metrics))
weak <- eta < 1500
tab <- cbind(tab,
             mean_A10_weak = sapply(base, function(m) mean(m$A10[weak])),
             share_crushed_weak = sapply(base, function(m) mean(m$crushed[weak])),
             mean_A10_strong = sapply(base, function(m) mean(m$A10[!weak])),
             # share of the spread of A10 that true strength explains (the
             # deterministic "mismatch" part that Study 1 conditions away)
             r2_A10_on_eta = sapply(base, function(m) summary(lm(m$A10 ~ splines::ns(eta, 4)))$r.squared),
             # mismatch against the oracle start, per player (same players and
             # random stream): expected points dropped above the oracle's
             # (excess adversity, harm to the newcomer) and below it (easy wins,
             # harm to their established opponents)
             excess_EA10 = sapply(base, function(m) mean(pmax(m$EA10 - base$oracle$EA10, 0))),
             deficit_EA10 = sapply(base, function(m) mean(pmax(base$oracle$EA10 - m$EA10, 0))))
tab <- data.frame(policy = rownames(tab), tab, row.names = NULL)
print(tab, digits = 3)
write.csv(tab, file.path(res_dir, "policies_base.csv"), row.names = FALSE)

bands <- band_of(eta)
byb <- do.call(rbind, lapply(names(base), function(p) {
  m <- base[[p]]
  data.frame(policy = p, band = levels(bands),
             share_of_players = as.numeric(table(bands)) / length(eta),
             mean_A10 = tapply(m$A10, bands, mean), share_crushed = tapply(m$crushed, bands, mean),
             median_conv = tapply(m$conv_games, bands, median),
             lop_new20 = tapply(m$lop_new, bands, mean), lop_opp20 = tapply(m$lop_opp, bands, mean))
}))
print(byb, digits = 3, row.names = FALSE)
write.csv(byb, file.path(res_dir, "policies_by_band.csv"), row.names = FALSE)
sr_bands <- table(base$self_report$band) / n_base
print(round(sr_bands, 3))
write.csv(data.frame(level = names(sr_bands), share = as.numeric(sr_bands)),
          file.path(res_dir, "self_report_levels_base.csv"), row.names = FALSE)

# Save the per-player A10 for the valuation link (status quo vs self-report)
saveRDS(list(eta = eta, A10 = sapply(base, `[[`, "A10")),
        file.path(res_dir, "A10_base.rds"))

# ---- Monte Carlo over the assumptions ------------------------------------------
headline <- function(res) {
  sq <- res$status_quo; sr <- res$self_report; or <- res$oracle; fx <- res$fixed_median
  th <- sq$eta; wk <- th < 1500
  exc <- function(m) mean(pmax(m$EA10 - or$EA10, 0))
  dfc <- function(m) mean(pmax(or$EA10 - m$EA10, 0))
  c(excess_sq = exc(sq), excess_sr = exc(sr), excess_fx = exc(fx),
    share_removed_excess = 1 - exc(sr) / exc(sq),
    share_removed_excess_fixed = 1 - exc(fx) / exc(sq),
    deficit_sq = dfc(sq), deficit_sr = dfc(sr), deficit_fx = dfc(fx),
    cut_mean_A10 = 1 - mean(sr$A10) / mean(sq$A10),
    cut_mean_A10_weak = 1 - mean(sr$A10[wk]) / mean(sq$A10[wk]),
    cut_crushed = 1 - mean(sr$crushed) / mean(sq$crushed),
    share_removed_crushed = (mean(sq$crushed) - mean(sr$crushed)) / (mean(sq$crushed) - mean(or$crushed)),
    cut_crushed_fixed = 1 - mean(fx$crushed) / mean(sq$crushed),
    p_crushed_sq = mean(sq$crushed),
    conv_sq = mean(sq$conv_games), conv_sr = mean(sr$conv_games), conv_or = mean(or$conv_games),
    lop_new_sq = mean(sq$lop_new), lop_new_sr = mean(sr$lop_new),
    lop_opp_sq = mean(sq$lop_opp), lop_opp_sr = mean(sr$lop_opp),
    # g-computation link: relative cut in risk if log-odds rise by theta (plan) per
    # point of A10 (rare outcome), for OR per point 1.05, 1.10, 1.20
    rho_or105 = 1 - mean(exp(log(1.05) * sr$A10)) / mean(exp(log(1.05) * sq$A10)),
    rho_or110 = 1 - mean(exp(log(1.10) * sr$A10)) / mean(exp(log(1.10) * sq$A10)),
    rho_or120 = 1 - mean(exp(log(1.20) * sr$A10)) / mean(exp(log(1.20) * sq$A10)))
}

set.seed(99)
draws <- data.frame(
  calib_row = sample(nrow(bfit), n_draws, replace = TRUE),
  lambda = runif(n_draws, 0.4, 1), bias = runif(n_draws, -50, 250),
  sd_err = runif(n_draws, 100, 350), skip = runif(n_draws, 0, 0.4),
  sandbag = runif(n_draws, 0, 0.05), draw0 = runif(n_draws, 0.03, 0.09),
  sigma_o = runif(n_draws, 25, 100), rd_opp = runif(n_draws, 45, 110),
  untrusted = runif(n_draws, 0, 0.2),
  # extra spread on the calibrated strength distribution: the warm-started
  # bootstrap refits understate it (the mean's sampling SE alone is ~27 with
  # n = 214), and closed accounts are missing from the calibration sample
  eta_shift = runif(n_draws, -100, 100), eta_sd_mult = runif(n_draws, 0.85, 1.15))
t0 <- Sys.time()
one_draw <- function(i) {
  b <- bfit[draws$calib_row[i], ]
  set.seed(1000 + i)
  th <- draw_eta(n_draw, b$mean + draws$eta_shift[i], b$sd * draws$eta_sd_mult[i], b$alpha)
  pars <- default_sim_pars(sigma_m = b$sigma_m, kappa = b$kappa, gamma = b$gamma,
                           sigma_o = draws$sigma_o[i], rd_opp = draws$rd_opp[i],
                           draw0 = draws$draw0[i], untrusted = draws$untrusted[i], n_games = 30L)
  sr <- as.list(draws[i, c("lambda", "bias", "sd_err", "skip", "sandbag")])
  res <- run_all(th, pars, sr = sr, seed = 2000 + i,
                 only = c("status_quo", "self_report", "oracle", "fixed_median"))
  headline(res)
}
out <- parallel::mclapply(seq_len(n_draws), one_draw, mc.cores = min(4L, parallel::detectCores()),
                          mc.set.seed = FALSE)
cat("assumption draws:", n_draws, "in", format(Sys.time() - t0), "\n")
draws <- cbind(draws, do.call(rbind, out))
draws$calib_mean <- bfit$mean[draws$calib_row]; draws$calib_sd <- bfit$sd[draws$calib_row]
write.csv(draws, file.path(res_dir, "assumption_draws.csv"), row.names = FALSE)

outs <- setdiff(names(draws), c("calib_row", "lambda", "bias", "sd_err", "skip", "sandbag", "draw0",
                                "sigma_o", "rd_opp", "untrusted", "eta_shift", "eta_sd_mult",
                                "calib_mean", "calib_sd"))
summ <- t(sapply(draws[outs], quantile, c(0.5, 0.025, 0.975)))
summ <- data.frame(output = rownames(summ), median = summ[, 1], lo = summ[, 2], hi = summ[, 3], row.names = NULL)
print(summ, digits = 3)
write.csv(summ, file.path(res_dir, "assumption_summary.csv"), row.names = FALSE)

inputs <- c("lambda", "bias", "sd_err", "skip", "sandbag", "draw0", "sigma_o", "rd_opp", "untrusted",
            "eta_shift", "eta_sd_mult", "calib_mean", "calib_sd")
inputs <- inputs[sapply(draws[inputs], sd) > 0]
Z <- scale(draws[inputs])
drv <- sapply(c("share_removed_excess", "cut_crushed", "rho_or110"), function(y) coef(lm(scale(draws[[y]]) ~ Z))[-1])
rownames(drv) <- inputs
drv <- data.frame(input = inputs, round(drv, 3), row.names = NULL)
print(drv)
write.csv(drv, file.path(res_dir, "assumption_drivers.csv"), row.names = FALSE)
writeLines(capture.output(sessionInfo()), file.path(res_dir, "sessionInfo_run_policies.txt"))
