# Stage: INFER (plug-in arithmetic on simulation output; reads no outcome data)
# link_valuation.R: turn the simulated drop in early adversity into the
# prevention-valuation calculator's inputs (R/prevention_calculator.R).
#
# The simulation supplies the A -> policy link only. The effect of A on
# cheating is Study 1's estimand and is NOT known yet: the odds ratios below
# are placeholders that show how the answer scales, not estimates.
#
# Two routes, both under the plan's transfer assumption (section 1):
# adversity from a badly set start acts like adversity from pairing luck.
#   Route 1 (g-computation, uses the whole simulated distribution of A10):
#     rho(theta) = 1 - E[exp(theta A_policy)] / E[exp(theta A_status_quo)],
#     the relative cut in a rare outcome whose log-odds rise by theta per point
#     of A10 (theta = the plan's primary estimand, an OR per game-point).
#   Route 2 (the calculator's own policy_reduction()): a binary "crushed"
#     start (A10 >= 7) with exposed share p (status quo) and a risk ratio RR.
#     Risk is proportional to 1 + p(RR - 1), so cutting the crushed share from
#     p to p' cuts risk by (1 - p'/p) * PAF(p): share_removed = 1 - p'/p,
#     both p and p' read from the simulation.
#
# Usage: Rscript R/link_valuation.R    (after run_policies.R)

here <- if (length(f <- grep("^--file=", commandArgs(FALSE), value = TRUE)))
  dirname(normalizePath(sub("^--file=", "", f))) else "R"
res_dir <- file.path(here, "..", "results")
source(file.path(here, "..", "..", "..", "R", "prevention_calculator.R"))

summ <- read.csv(file.path(res_dir, "assumption_summary.csv"))
get <- function(o) unlist(summ[summ$output == o, c("median", "lo", "hi")])
options(width = 140)
show <- function(d) { num <- sapply(d, is.numeric); d[num] <- lapply(d[num], signif, 3); print(d, row.names = FALSE) }

cat("Route 1: relative cut in early-start cheating, g-computation over simulated A10\n")
r1 <- do.call(rbind, lapply(c(or105 = 1.05, or110 = 1.10, or120 = 1.20), function(or) {
  q <- get(paste0("rho_", names(which(c(or105 = 1.05, or110 = 1.10, or120 = 1.20) == or))))
  sav <- prevention_savings(setNames(q, c("median", "lo", "hi")))
  data.frame(OR_per_point = or, which = c("median", "2.5%", "97.5%"), rho = q,
             flags_avoided = sav$flags_avoided, victim_games_avoided = sav$victim_games_avoided,
             moderator_hours_saved = sav$moderator_hours_saved)
}))
show(r1)

cat("\nRoute 2: calculator's policy_reduction() with simulated exposed share and share removed\n")
p_exp <- get("p_crushed_sq"); sh <- get("cut_crushed")
rr <- c(est = 1.20, lo = 1.05, hi = 1.38)   # the doc's worked example, NOT an estimate
rho2 <- policy_reduction(rr, p_exposed = p_exp["median"], share_removed = sh["median"])
sav2 <- prevention_savings(rho2)
r2 <- data.frame(RR = rr, p_exposed = p_exp["median"], share_removed = sh["median"], rho = rho2,
                 flags_avoided = sav2$flags_avoided, victim_games_avoided = sav2$victim_games_avoided)
show(r2)
cat(sprintf("\n(assumption intervals: p_exposed %.3f [%.3f, %.3f], share_removed %.3f [%.3f, %.3f])\n",
            p_exp[1], p_exp[2], p_exp[3], sh[1], sh[2], sh[3]))

write.csv(r1, file.path(res_dir, "valuation_route1.csv"), row.names = FALSE)
write.csv(r2, file.path(res_dir, "valuation_route2.csv"), row.names = FALSE)
