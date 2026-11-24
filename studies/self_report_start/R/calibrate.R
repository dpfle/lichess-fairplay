# Stage: DESCRIBE (calibration targets, outcome-free) + INFER (simulated
# minimum-distance fit of the true-strength distribution)
# calibrate.R
#
# Reads data/selfreport/sequences.csv (flatten_calibration.py; no identifiers,
# gitignored) and fits the distribution of true strength eta among new
# rapid-first accounts that reach N = 20 rated rapid games (Study 1's eligible
# population), by matching simulated status-quo summaries to observed ones:
#   T1 mean score in games 1, 2-3, 4-6, 7-10, 11-20
#   T2 mean rating after games 1, 3, 5, 10, 20
#   T3 deciles 10/25/50/75/90 of the rating after game 20
#   T4 SD of the opponent offset (opponent rating minus own pre-game rating)
#      in games 1, 2-3, 4-10, 11-20, and its mean in games 2-20 by own
#      pre-game rating (<1100, 1100-1499, >=1500)
# eta ~ skew-normal (mean, sd, alpha; Azzalini shape), plus the pairing
# parameters sigma_m, kappa, gamma of simulate.R. Weights = 1 / bootstrap
# variance of each target. The first-game offset mean is fixed by the
# virtual-1450 rule and kept as a check.
# Not used in the fit and kept as checks: SD of A10, SD of A10 given R20,
# median |RatingDiff| by game, the first-game RatingDiff by colour.
#
# Usage: Rscript R/calibrate.R [path/to/sequences.csv] [n_boot]
# Writes results/calibration_targets.csv, results/calibration_fit.csv,
# results/calibration_boot.csv, results/calibration_checks.csv.

args <- commandArgs(trailingOnly = TRUE)
here <- if (length(f <- grep("^--file=", commandArgs(FALSE), value = TRUE)))
  dirname(normalizePath(sub("^--file=", "", f))) else "R"
source(file.path(here, "glicko2.R")); source(file.path(here, "simulate.R"))
seq_path <- if (length(args) >= 1) args[1] else "../../data/selfreport/sequences.csv"
n_boot   <- if (length(args) >= 2) as.integer(args[2]) else 30L
res_dir  <- file.path(here, "..", "results"); dir.create(res_dir, showWarnings = FALSE)

d <- read.csv(seq_path, colClasses = c(acc = "character"))
d$r_post <- d$r_pre + d$diff
ng <- tapply(d$j, d$acc, max)
N <- 20L; K <- 10L
keep <- names(ng)[ng >= N]
d20 <- d[d$acc %in% keep & d$j <= N, ]
d20 <- d20[order(d20$acc, d20$j), ]
cat(sprintf("new rapid-first accounts: %d; reaching K=10: %d; reaching N=20: %d\n",
            length(ng), sum(ng >= K), length(keep)))

blocks <- list(`1` = 1, `2-3` = 2:3, `4-6` = 4:6, `7-10` = 7:10, `11-20` = 11:20)
rat_at <- c(1, 3, 5, 10, 20)
qs <- c(0.10, 0.25, 0.50, 0.75, 0.90)

# targets from an n x 20 score matrix, rating-after matrix and first opp offset
off_blocks <- list(`1` = 1, `2-3` = 2:3, `4-10` = 4:10, `11-20` = 11:20)
targets_from <- function(score, r_post, r_pre, opp) {
  t1 <- sapply(blocks, function(b) mean(score[, b]))
  t2 <- colMeans(r_post[, rat_at, drop = FALSE])
  t3 <- quantile(r_post[, N], qs, names = FALSE)
  off <- opp - r_pre
  t4 <- sapply(off_blocks, function(b) sd(off[, b]))
  later <- 2:N
  band <- cut(r_pre[, later], c(-Inf, 1100, 1500, Inf), right = FALSE)
  t5 <- tapply(off[, later], band, mean)
  c(setNames(t1, paste0("score_g", names(blocks))),
    setNames(t2, paste0("R_after_g", rat_at)),
    setNames(t3, paste0("R20_q", qs * 100)),
    setNames(t4, paste0("offset_sd_g", names(off_blocks))),
    setNames(as.numeric(t5), c("offset_mean_lt1100", "offset_mean_1100_1499", "offset_mean_ge1500")))
}
obs_mats <- function(dd) {
  mk <- function(x) matrix(x, ncol = N, byrow = TRUE)
  list(S = mk(dd$score), R = mk(dd$r_post), P = mk(dd$r_pre), O = mk(dd$opp))
}
om <- obs_mats(d20)
obs <- targets_from(om$S, om$R, om$P, om$O)

set.seed(20261124)
boot <- t(replicate(500, {
  i <- sample(nrow(om$S), replace = TRUE)
  targets_from(om$S[i, ], om$R[i, ], om$P[i, ], om$O[i, ])
}))
se <- apply(boot, 2, sd)
write.csv(data.frame(target = names(obs), observed = obs, boot_se = se),
          file.path(res_dir, "calibration_targets.csv"), row.names = FALSE)

# ---- skew-normal true strength ------------------------------------------------
rsn_std <- function(n, alpha) {          # standardised to mean 0, sd 1
  delta <- alpha / sqrt(1 + alpha^2)
  z <- delta * abs(rnorm(n)) + sqrt(1 - delta^2) * rnorm(n)
  m <- delta * sqrt(2 / pi); s <- sqrt(1 - m^2)
  (z - m) / s
}
draw_eta <- function(n, mean, sd, alpha) pmax(mean + sd * rsn_std(n, alpha), 400)

# par = (mean, log sd, alpha, log sigma_m, logit(kappa / 1.5), gamma); kappa in (0, 1.5)
par_to_pars <- function(par, pars = default_sim_pars(n_games = N)) {
  pars$sigma_m <- exp(par[4]); pars$kappa <- 1.5 * plogis(par[5]); pars$gamma <- par[6]
  pars
}
sim_targets <- function(par, n = 20000, seed = 1) {
  set.seed(seed)
  th <- draw_eta(n, par[1], exp(par[2]), par[3])
  s <- sim_games(th, start_status_quo(th), par_to_pars(par))
  targets_from(s$score, s$r_post, s$r_pre, s$opp)
}
loss <- function(par, target, w) {
  if (abs(par[3]) > 10 || abs(par[6]) > 0.9) return(1e9)
  sum(w * (sim_targets(par) - target)^2)
}
fit_par_vec <- function(f) c(f["mean"], log(f["sd"]), f["alpha"], log(f["sigma_m"]), qlogis(min(max(f["kappa"] / 1.5, 0.005), 0.995)), f["gamma"])
fit_one <- function(target, w, start = c(1250, log(380), 0, log(30), qlogis(0.6), 0.05), maxit = 400) {
  o <- optim(start, loss, target = target, w = w, method = "Nelder-Mead",
             control = list(maxit = maxit, reltol = 1e-6))
  c(mean = o$par[1], sd = exp(o$par[2]), alpha = o$par[3], sigma_m = exp(o$par[4]),
    kappa = 1.5 * plogis(o$par[5]), gamma = o$par[6], loss = o$value, conv = o$convergence)
}
w <- 1 / se^2
fit <- fit_one(obs, w)
print(round(fit, 3))
fitted <- sim_targets(fit_par_vec(fit), n = 1e5, seed = 7)
tab <- data.frame(target = names(obs), observed = round(obs, 3), simulated = round(fitted, 3),
                  z = round((fitted - obs) / se, 2))
print(tab, row.names = FALSE)
write.csv(cbind(data.frame(param = names(fit)), value = unname(fit)),
          file.path(res_dir, "calibration_fit.csv"), row.names = FALSE)
write.csv(tab, file.path(res_dir, "calibration_fit_vs_observed.csv"), row.names = FALSE)

# ---- parametric uncertainty: refit on bootstrap resamples of the targets --------
# (resampling the observed targets with their bootstrap covariance, which is
#  cheaper than refitting on resampled accounts and equivalent to first order)
bfit <- do.call(rbind, parallel::mclapply(seq_len(n_boot), mc.cores = min(4L, parallel::detectCores()), FUN = function(b) {
  fit_one(boot[b, ], w, start = fit_par_vec(fit), maxit = 150)
}))
write.csv(bfit, file.path(res_dir, "calibration_boot.csv"), row.names = FALSE)
print(round(apply(bfit[, 1:6, drop = FALSE], 2, quantile, c(.025, .5, .975)), 3))

# ---- checks not used in the fit -------------------------------------------------
A_obs <- rowSums(1 - om$S[, 1:K])
res_obs <- resid(lm(A_obs ~ splines::ns(om$R[, N], 3)))
set.seed(11)
th <- draw_eta(1e5, fit["mean"], fit["sd"], fit["alpha"])
s <- sim_games(th, start_status_quo(th), par_to_pars(fit_par_vec(fit)))
A_sim <- rowSums(1 - s$score[, 1:K])
res_sim <- resid(lm(A_sim ~ splines::ns(s$r_post[, N], 3)))
absdiff_obs <- sapply(c(1, 3, 10, 20), function(j) median(abs(d20$diff[d20$j == j])))
absdiff_sim <- sapply(c(1, 3, 10, 20), function(j) median(abs(s$r_post[, j] - s$r_pre[, j])))
g1 <- d[d$j == 1 & abs(d$opp - 1500) <= 15, ]
chk <- data.frame(
  check = c("first_game_offset_mean (virtual 1450 rule: about -50)", "mean_A10", "sd_A10", "sd_A10_given_R20", paste0("median_absdiff_g", c(1, 3, 10, 20)),
            "first_game_loss_diff_white_vs1500", "first_game_loss_diff_black_vs1500",
            "first_game_win_diff_white_vs1500", "first_game_win_diff_black_vs1500"),
  observed = c(mean(om$O[, 1] - 1500), mean(A_obs), sd(A_obs), sd(res_obs), absdiff_obs,
               median(g1$diff[g1$score == 0 & g1$white == 1]), median(g1$diff[g1$score == 0 & g1$white == 0]),
               median(g1$diff[g1$score == 1 & g1$white == 1]), median(g1$diff[g1$score == 1 & g1$white == 0])),
  simulated = c(mean(s$opp[, 1] - 1500), mean(A_sim), sd(A_sim), sd(res_sim), absdiff_sim,
                -243.8, -228.1, 228.1, 243.8))
chk$n_obs_first_game <- c(rep(NA, 8), sum(g1$score == 0 & g1$white == 1), sum(g1$score == 0 & g1$white == 0),
                          sum(g1$score == 1 & g1$white == 1), sum(g1$score == 1 & g1$white == 0))
print(chk, digits = 4)
write.csv(chk, file.path(res_dir, "calibration_checks.csv"), row.names = FALSE)

# ---- mechanics check: replay Lichess Glicko-2 on the observed games -------------
# Start every account at 1500/500/0.09, feed the observed opponents, colours and
# results (opponent RD unknown: 60 if the API marks them established, 250 if
# provisional), and compare the replayed rating after each game with the
# observed one (r_pre + RatingDiff). Errors come from the unknown opponent RD,
# games missing from the sequence (dropped BOT/unrated games) and rounding.
rp <- list(r = rep(1500, nrow(om$S)), rd = rep(500, nrow(om$S)), vol = rep(0.09, nrow(om$S)))
OP <- matrix(d20$opp_prov, ncol = N, byrow = TRUE); WH <- matrix(d20$white, ncol = N, byrow = TRUE) == 1
rep_err <- sapply(seq_len(N), function(j) {
  rp <<- glicko2_update(rp$r, rp$rd, rp$vol, om$O[, j], ifelse(OP[, j] == 1, 250, 60), om$S[, j], white = WH[, j])
  e <- rp$r - om$R[, j]
  rp$r <<- om$R[, j]   # re-anchor on the observed rating, so errors do not accumulate
  c(median_abs_err = median(abs(e)), p90_abs_err = unname(quantile(abs(e), 0.9)),
    median_abs_diff = median(abs(om$R[, j] - om$P[, j])))
})
rep_err <- data.frame(game = seq_len(N), t(rep_err))
print(rep_err[c(1:5, 10, 15, 20), ], digits = 3, row.names = FALSE)
write.csv(rep_err, file.path(res_dir, "calibration_replay_check.csv"), row.names = FALSE)
writeLines(capture.output(sessionInfo()), file.path(res_dir, "sessionInfo_calibrate.txt"))
