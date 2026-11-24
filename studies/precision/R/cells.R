# Stage: spec (design-stage precision analysis for Study 1; reads NO outcome data)
# studies/precision/R/cells.R
#
# How many moderator cells can Study 1's heterogeneity analysis (plan §8.6)
# realistically estimate? Uses the same inputs and rare-outcome information
# approximation as precision.R, at the three-month n:
#   SE(theta_cell) ~ [n f p (1-p) sigma^2_{A|S}]^{-1/2} for a cell holding share f.
# A cell counts as "estimable on its own" if SE <= 0.10, the SD of the plan's
# prior on log r (§10): a cell slope less precise than the detection-bias
# uncertainty adds nothing on its own. Shares of rating bands come from the
# calibrated pairing simulator (studies/self_report_start); other shares are
# assumptions (tag A in the output).
#
# Usage, from the repo root (after precision.R has written inputs.csv):
#   Rscript studies/precision/R/cells.R
# Writes studies/precision/results/cells.csv and moderator_levels.csv.

out_dir <- "studies/precision/results"
IN <- read.csv(file.path(out_dir, "inputs.csv"), stringsAsFactors = FALSE)
I <- setNames(as.numeric(IN$value), IN$name)
n3 <- unname(3 * mean(I[c("n_month_lo", "n_month_hi")]) * I["keep_rc"] * I["open_share"])
za <- unname(qnorm(1 - I["alpha_one_sided"])); zb <- unname(qnorm(I["power"]))
SE_MAX <- unname(I["logr_prior_sd"])
se_full <- function(p) 1 / sqrt(n3 * p * (1 - p) * unname(I["sigma_A_S"])^2)

# equal-size cells
cells <- do.call(rbind, lapply(c(0.005, 0.01, 0.02), function(p) {
  k <- c(1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 96)
  data.frame(p = p, cells = k, n_per_cell = n3 / k, events_per_cell = n3 * p / k,
             se_cell = se_full(p) * sqrt(k), mde_OR_cell = exp((za + zb) * se_full(p) * sqrt(k)),
             se_diff_two_cells = se_full(p) * sqrt(2 * k),
             estimable_alone = se_full(p) * sqrt(k) <= SE_MAX,
             max_equal_cells_estimable = floor((SE_MAX / se_full(p))^2))
}))

# moderator levels with their expected shares
source("studies/self_report_start/R/glicko2.R"); source("studies/self_report_start/R/simulate.R")
fit <- read.csv("studies/self_report_start/results/calibration_fit.csv"); fit <- setNames(fit$value, fit$param)
rsn_std <- function(n, alpha) {
  delta <- alpha / sqrt(1 + alpha^2)
  z <- delta * abs(rnorm(n)) + sqrt(1 - delta^2) * rnorm(n)
  m <- delta * sqrt(2 / pi); (z - m) / sqrt(1 - m^2)
}
set.seed(11)
eta <- pmax(fit[["mean"]] + fit[["sd"]] * rsn_std(1e5, fit[["alpha"]]), 400)
g <- sim_games(eta, start_status_quo(eta), default_sim_pars(sigma_m = fit[["sigma_m"]], kappa = fit[["kappa"]],
                                                            gamma = fit[["gamma"]], n_games = 20L))
S20 <- g$r_post[, 20]
band <- prop.table(table(cut(S20, c(-Inf, 1200, 1500, Inf), right = FALSE,
                             labels = c("S < 1200", "1200 <= S < 1500", "S >= 1500"))))
lev <- rbind(
  data.frame(moderator = "rating band", level = names(band), share = as.numeric(band), tag = "A: calibrated simulator"),
  data.frame(moderator = "time control", level = "one of 4 equal groups (3 commonest + other)", share = 1 / 4, tag = "A: shares unknown before the cohort run"),
  data.frame(moderator = "trust", level = c("likely untrusted (10%)", "likely untrusted (5%)"), share = c(0.10, 0.05),
             tag = "A: untrusted share unpublished; R11 mixture"),
  data.frame(moderator = "return gap", level = "one of 4 equal groups", share = 1 / 4, tag = "A: shares unknown before the cohort run"),
  data.frame(moderator = "full cross (3 x 4 x 2 x 4)", level = "one of 96 equal cells", share = 1 / 96, tag = "A")
)
lev <- do.call(rbind, lapply(c(0.005, 0.01, 0.02), function(p) {
  cbind(lev, p = p, n = n3 * lev$share, events = n3 * lev$share * p,
        se = se_full(p) / sqrt(lev$share), mde_OR = exp((za + zb) * se_full(p) / sqrt(lev$share)),
        estimable_alone = se_full(p) / sqrt(lev$share) <= SE_MAX)
}))

write.csv(cells, file.path(out_dir, "cells.csv"), row.names = FALSE)
write.csv(lev, file.path(out_dir, "moderator_levels.csv"), row.names = FALSE)
message("wrote cells.csv and moderator_levels.csv")

# --------------------------------------------------------------------------- #
# Secondary exposure (plan §4, amendment 2026-11-24): cumulative rating change
# over the first K = 10 games, Delta = R_10 - 1500, in hundreds of points.
# Estimand (b) is its effect given A (and S): how much of Delta varies once A
# and S are fixed, and so how precisely (b) can be estimated. Simulated, as above.
A10 <- rowSums(1 - g$score[, 1:10]); D10 <- (g$r_post[, 10] - 1500) / 100
fa <- lm(D10 ~ A10); fas <- lm(D10 ~ A10 + splines::ns(S20, 4))
sd_res_a <- sigma(fa); sd_res_as <- sigma(fas)
rc <- data.frame(
  quantity = c("sd_delta10_hundreds", "cor_delta10_A10", "sd_delta10_given_A", "sd_delta10_given_A_S20",
               "se_b_pone", "mde_b_pone_per100", "se_b_phalf", "mde_b_phalf_per100"),
  value = c(sd(D10), cor(D10, A10), sd_res_a, sd_res_as,
            se_full(0.01) * unname(I["sigma_A_S"]) / sd_res_as,
            exp((za + zb) * se_full(0.01) * unname(I["sigma_A_S"]) / sd_res_as),
            se_full(0.005) * unname(I["sigma_A_S"]) / sd_res_as,
            exp((za + zb) * se_full(0.005) * unname(I["sigma_A_S"]) / sd_res_as)))
write.csv(rc, file.path(out_dir, "rating_change.csv"), row.names = FALSE)
message("wrote rating_change.csv")
