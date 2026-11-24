# Stage: INFER (estimator check on SIMULATED data with known truth; reads no real data)
# sim_check.R
#
# Shows that the INFER estimators recover known quantities:
#   A. pseudo-true targets on a large simulated population (fractional
#      logistic fits to the true probabilities, so no Bernoulli noise);
#   B. a small Monte Carlo (R replicates) of the primary estimator, the
#      oracle fit on true cheating C, and the three §10 corrections;
#   C. one end-to-end run of run_infer.R on simulated CSV tables.
# Writes R/study1/sim_check.md and R/study1/sim_results/. Exit status 1 if a check fails.
#
#   Rscript R/study1/sim_check.R [--reps 40] [--n 100000] [--quick]

a <- commandArgs(trailingOnly = TRUE)
getarg <- function(k, d) { i <- match(paste0("--", k), a); if (is.na(i)) d else as.numeric(a[i + 1]) }
quick <- "--quick" %in% a
REPS <- getarg("reps", if (quick) 5 else 40); NSIM <- getarg("n", 100000)
dir <- "R/study1"
source(file.path(dir, "infer_lib.R")); source(file.path(dir, "simulate.R")); source(file.path(dir, "run_infer.R"))
P <- list(theta = 0.10, Se0 = 0.5, r = 1.05, fp = 1e-4)
checks <- list()
chk <- function(name, ok, detail) { checks[[length(checks) + 1]] <<- data.frame(check = name, result = if (isTRUE(ok)) "PASS" else "FAIL", detail = detail); message(name, ": ", if (isTRUE(ok)) "PASS" else "FAIL", " (", detail, ")") }

open_set <- function(s) {
  d <- build_set(s$tabs); spec <- make_spec(d)
  d <- join_outcomes(d, s$outcomes)
  o <- d[d$outcome %in% c("open_clean", "open_tos"), ]
  tr <- s$truth[match(o$player, s$truth$player), ]
  list(o = o, spec = spec, y = as.numeric(o$outcome == "open_tos"), tr = tr, d_all = d)
}

# ---- A. pseudo-true targets ----
message("A. pseudo-true targets")
big <- open_set(sim_cohort(if (quick) 1e5 else 4e5, seed = 999))
Xb <- design(big$o, big$spec, "linear")
frac <- function(p) suppressWarnings(glm.fit(Xb, p, family = binomial()))$coefficients[["A"]]
theta_obs_star <- frac(big$tr$q)       # what the primary model on Y* converges to
theta_C_star <- frac(big$tr$pC)        # what the model on true C converges to (spline approximation of f(S))
tgt <- data.frame(target = c("theta_true (generating value)", "theta_C* (model on C, pseudo-true)",
                             "theta_obs* (model on Y*, pseudo-true)", "theta_true + log r (rare-outcome approximation)"),
                  value = c(P$theta, theta_C_star, theta_obs_star, P$theta + log(P$r)))
print(tgt)

# ---- B. Monte Carlo ----
message("B. Monte Carlo, ", REPS, " replicates of n = ", NSIM)
mc <- do.call(rbind, lapply(seq_len(REPS), function(i) {
  z <- open_set(sim_cohort(NSIM, seed = 1000 + i))
  X <- design(z$o, z$spec, "linear")
  Se <- pmin(1, P$Se0 * P$r^z$o$A)
  fy <- fit_logit(X, z$y); fc <- fit_logit(X, z$tr$C)
  fm <- fit_misclass(X, z$y, Se, P$fp)
  fw <- fit_logit(X, z$y, w = ifelse(z$y == 1, 1 / Se, 1))
  if (i == 1) {
    g <- glm(z$y ~ X - 1, family = binomial())
    rel <- max(abs(diag(sandwich::vcovHC(g, type = "HC0")) / diag(fy$vcov) - 1))
    chk("HC0 variance equals sandwich::vcovHC(type = 'HC0')", rel < 1e-3, sprintf("max relative diff on the diagonal %.1e", rel))
  }
  cf <- natural_experiment(z$o, z$spec, z$y, "Z1_offset_game1_pool", B_cf = 2)$estimates
  cf <- cf$estimate[grepl("^control", cf$quantity)]
  g <- function(f, nm, target) data.frame(rep = i, estimator = nm, target = target,
                                          est = f$coef[["A"]], se = sqrt(f$vcov["A", "A"]))
  rbind(g(fy, "primary logit on Y*", theta_obs_star), g(fc, "oracle logit on C", theta_C_star),
        data.frame(rep = i, estimator = "shift: theta_hat - log r", target = P$theta,
                   est = fy$coef[["A"]] - log(P$r), se = sqrt(fy$vcov["A", "A"])),
        g(fm, "exact ML correction (true Se0, r, Sp)", P$theta),
        g(fw, "1/Se case weighting (Sp = 1)", P$theta),
        data.frame(rep = i, estimator = "§7 control-function logit, instrument Z1 (point only)", target = theta_obs_star,
                   est = cf, se = NA_real_))
}))
mc$cover <- abs(mc$est - mc$target) <= 1.96 * mc$se   # NA where no SE is computed
mcs <- do.call(rbind, lapply(split(mc, factor(mc$estimator, unique(mc$estimator))), function(m)
  data.frame(estimator = m$estimator[1], target = m$target[1], mean_est = mean(m$est), bias = mean(m$est - m$target),
             mcse_bias = sd(m$est) / sqrt(nrow(m)), emp_sd = sd(m$est), mean_se = mean(m$se), coverage95 = mean(m$cover, na.rm = TRUE), reps = nrow(m))))
print(mcs, digits = 3)
for (k in seq_len(nrow(mcs))) {
  m <- mcs[k, ]
  if (m$estimator == "1/Se case weighting (Sp = 1)") next   # approximate by design; reported only
  chk(paste0("unbiased: ", m$estimator), abs(m$bias) < max(3 * m$mcse_bias, 0.005),
      sprintf("bias %.4f, MC s.e. %.4f", m$bias, m$mcse_bias))
  if (is.na(m$mean_se)) next
  chk(paste0("SE calibrated: ", m$estimator), abs(m$mean_se / m$emp_sd - 1) < if (REPS >= 30) 0.3 else 0.6,
      sprintf("mean SE %.4f vs empirical SD %.4f", m$mean_se, m$emp_sd))
}

# ---- C. end-to-end run ----
message("C. end-to-end run_infer on simulated CSV tables")
simdir <- file.path(tempdir(), "sim_run"); out <- file.path(dir, "sim_results")
s <- sim_cohort(NSIM, seed = 7); write_sim(s, simdir)
opt <- list(run = simdir, outcomes = file.path(simdir, "outcomes.csv"), outcomes2 = NULL, out = out,
            B = if (quick) 50 else 200, M = if (quick) 5 else 20, B_cf = if (quick) 20 else 50,
            label = "SIMULATED DATA", seed = 20261124)
tabs <- read_run(simdir); outc <- read_outcomes(opt$outcomes)
R <- run_all(tabs, outc, opt)
pr <- R$primary
chk("end-to-end: primary 95% CI covers theta_obs*", pr$lo95 <= theta_obs_star && theta_obs_star <= pr$hi95,
    sprintf("%.3f in [%.3f, %.3f]", theta_obs_star, pr$lo95, pr$hi95))
ml <- R$bias_exact[R$bias_exact$method == "ML" & R$bias_exact$Se0 == P$Se0 & R$bias_exact$r == P$r & R$bias_exact$fp == P$fp, ]
chk("end-to-end: §10 exact correction at the true (Se0, r, Sp) covers theta_true", ml$lo95 <= P$theta && P$theta <= ml$hi95,
    sprintf("%.3f in [%.3f, %.3f]", P$theta, ml$lo95, ml$hi95))
sh <- R$bias_shift[R$bias_shift$r == P$r, ]
chk("end-to-end: §10 shift at the true r covers theta_true", sh$lo95 <= P$theta && P$theta <= sh$hi95,
    sprintf("%.3f in [%.3f, %.3f]", P$theta, sh$lo95, sh$hi95))
r6 <- R$r6_closure[R$r6_closure$c == 1 & R$r6_closure$k == 1, ]
chk("end-to-end: R6 at c = 1, k = 1 (true closure model) agrees with primary", abs(r6$theta - pr$theta) < 2 * pr$se,
    sprintf("%.3f vs %.3f", r6$theta, pr$theta))
chk("end-to-end: R11 mixture finds the simulated -100 untrusted component", isTRUE(R$r11_mixture$looks_like_untrusted_rule),
    sprintf("shift %.0f, weight %.3f (simulated 0.05)", R$r11_mixture$mean_shift, R$r11_mixture$weight_low))
fs <- R$ne_estimates[1, ]
chk("end-to-end: §7 first stage is strong (F > 10)", fs$first_stage_F > 10, sprintf("F = %.0f", fs$first_stage_F))

ck <- do.call(rbind, checks)
md <- c("# INFER sim check (simulated data, known truth)", "",
  sprintf("Generated by `Rscript R/study1/sim_check.R` on %s. Simulation: `R/study1/simulate.R`; %d replicates of %d simulated accounts per replicate (about 43%% reach N = 20 and are open, so roughly %d per fit).",
          format(Sys.time(), "%Y-%m-%d %H:%M UTC", tz = "UTC"), REPS, NSIM, round(0.43 * NSIM)),
  "", sprintf("True values: theta = %.2f per game-point on true cheating C; detection Se(A) = %.1f x %.2f^A; 1 - Sp = %g. Closure depends on A only (so R6 at c = 1, k = 1 is the true model). A 5%% untrusted group is paired about 100 points lower and has no effect on C.",
              P$theta, P$Se0, P$r, P$fp),
  "", "## Checks", fmt(ck), "", "## A. Targets", fmt(tgt), "",
  "theta_obs* and theta_C* are pseudo-true values: the primary model fitted to the true probabilities q(x) and p(x) on a 400k-account population. theta_C* matches theta, so ns(S, 4) absorbs the simulated quadratic in S.",
  "", "## B. Monte Carlo", fmt(mcs), "",
  "The 1/Se case weighting is the plan's simple rare-outcome correction; it ignores the hidden cheaters among the unflagged and the false flags, so a small bias is expected and it is reported, not tested.",
  "The control-function estimate uses only the game-1 pool offset as instrument, so it is far noisier than the primary fit; the Monte Carlo checks its centre, not its bootstrap SE.",
  "", "## C. End-to-end run", "Full output (SIMULATED): [`sim_results/results.md`](sim_results/results.md).")
writeLines(md, file.path(dir, "sim_check.md"))
write_results(R, out, opt)
write_manifest(out, opt, tabs, outc, list(simulated = TRUE, sim_params = s$params))
writeLines(capture.output(sessionInfo()), file.path(dir, "sessionInfo_sim_check.txt"))
if (any(ck$result == "FAIL")) quit(status = 1)
