# Stage: DESCRIBE (plug-in arithmetic on published figures; reads no data)
# prevention_calculator.R
#
# Plug-in calculator: what a design change to new players' start (e.g. letting
# them self-select a starting rating) would save Lichess per year, as a
# function of Study 1's effect size. Base R only.
#
# ILLUSTRATIVE, NOT A FORECAST. Every input is listed in lichess_inputs() with
# its source or marked as an assumption. The calculation assumes the effect
# Study 1 estimates is causal AND transfers to the policy change: adversity
# from a badly set starting rating works like adversity from bad pairing luck
# (analysis plan section 1).
#
# Usage:
#   source("R/prevention_calculator.R")
#   rho <- policy_reduction(rr = c(est = 1.20, lo = 1.05, hi = 1.38),
#                           p_exposed = 0.30, share_removed = 0.5)
#   prevention_savings(rho)
#   prevention_savings(0.10)          # "per 10% relative reduction"
#   Rscript R/prevention_calculator.R # prints the tables used in the doc

# ---- Inputs -----------------------------------------------------------------

lichess_inputs <- function(...) {
  x <- list(
    # Accounts flagged for engine assistance per year.
    # SOURCE: Lichess "Year in review 2023" blog: 72,000. [verified, docs/landscape.md]
    flags_per_year = 72000,

    # Share of flagged accounts the policy could reach: accounts that went
    # through the normal new-player start and turned to cheating later (not
    # throwaways cheating from game 1). ASSUMPTION. For scale, Chess.com
    # reports ~40% of its closures are accounts <= 2 weeks old (Jul 2025).
    # Estimable from dumps + flags only after prereg-v1.0 is tagged.
    share_reachable = 0.30,

    # Detection sensitivity: P(flagged | cheats). ASSUMPTION. 1 counts only
    # cheaters who would have been caught; < 1 scales up to all cheaters
    # (undetected cheaters also harm victims but cost no moderation).
    sensitivity = 1,

    # Games each cheating account plays against (mostly honest) opponents
    # before it is flagged. ASSUMPTION, borrowed from Chess.com's median of
    # 52 games in the month before closure (Jul 2025). Estimable from dumps
    # (Study B gives flag timing).
    victim_games_per_cheater = 50,

    # Cheating reports per flagged account. 174,689 cheating reports (2024,
    # Lichess "A review of 2024", read via search excerpt) / 72,000 flags
    # (2023). Different years: rough.
    reports_per_flag = 174689 / 72000,

    # Moderator minutes per report, and value of a moderator hour (EUR).
    # ASSUMPTIONS. Lichess moderators are mostly volunteers, so this is a
    # shadow cost of their time, not cash Lichess spends.
    minutes_per_report = 5,
    eur_per_mod_hour = 20,

    # Extra probability that an honest player quits for good after one loss
    # to a cheater. ASSUMPTION; no measured value exists (Study A would
    # estimate it). 0 switches the churn line off.
    quit_prob_per_victim_game = 0.002,

    # Value (EUR) of keeping one player. NA = not monetised. Lichess is
    # donation funded (2024 spending EUR 576,900 with a EUR 73,834 surplus,
    # i.e. income ~EUR 650,700); a per-player value needs an active-player
    # count Lichess does not publish in a form we could verify.
    eur_per_retained_player = NA_real_
  )
  over <- list(...)
  stopifnot(all(names(over) %in% names(x)))
  x[names(over)] <- over
  x
}

# ---- Effect size to relative reduction ---------------------------------------

# Relative reduction in detected cheating among reachable accounts, from a
# risk ratio for "rough start" vs not.
#   rr            Study 1 risk ratio (vector, e.g. c(est, lo, hi)). Study 1's
#                 primary scale is an OR per point dropped; convert to a RR
#                 for a binary "rough start" contrast first (rare outcome:
#                 OR ~ RR).
#   p_exposed     share of new accounts that get the rough start.
#   share_removed share of that excess adversity the policy removes
#                 (e.g. how much a self-selected start reduces mismatch;
#                 Study E's simulation supplies this).
#   r             detection-bias ratio Se(exposed)/Se(unexposed). The true
#                 RR is rr / r (analysis plan section 10). r = 1: no bias.
# Population attributable fraction: p(RR-1) / (1 + p(RR-1)).
policy_reduction <- function(rr, p_exposed, share_removed = 1, r = 1) {
  rr_true <- pmax(rr / r, 1)
  paf <- p_exposed * (rr_true - 1) / (1 + p_exposed * (rr_true - 1))
  share_removed * paf
}

# ---- Savings ------------------------------------------------------------------

# rho: relative reduction(s) in cheating among reachable accounts.
# Returns one row per rho, annual figures for Lichess.
prevention_savings <- function(rho, inputs = lichess_inputs()) {
  with(inputs, {
    flags_avoided    <- flags_per_year * share_reachable * rho
    cheaters_avoided <- flags_avoided / sensitivity
    victim_games     <- cheaters_avoided * victim_games_per_cheater
    reports_avoided  <- flags_avoided * reports_per_flag
    mod_hours        <- reports_avoided * minutes_per_report / 60
    mod_eur          <- mod_hours * eur_per_mod_hour
    players_kept     <- victim_games * quit_prob_per_victim_game
    churn_eur        <- players_kept * eur_per_retained_player
    data.frame(
      rho = rho,
      flags_avoided = flags_avoided,
      cheaters_avoided = cheaters_avoided,
      victim_games_avoided = victim_games,
      reports_avoided = reports_avoided,
      moderator_hours_saved = mod_hours,
      moderation_eur_saved = mod_eur,
      players_retained = players_kept,
      churn_eur_saved = churn_eur,
      row.names = names(rho)
    )
  })
}

# One-at-a-time sensitivity of the "per 10%" line to the assumed inputs.
sensitivity_table <- function(rho = 0.10,
                              ranges = list(
                                share_reachable = c(0.10, 0.60),
                                sensitivity = c(1, 0.5),
                                victim_games_per_cheater = c(20, 100),
                                minutes_per_report = c(2, 15),
                                quit_prob_per_victim_game = c(0, 0.01)
                              )) {
  base <- prevention_savings(rho)
  rows <- lapply(names(ranges), function(nm) {
    lo <- prevention_savings(rho, do.call(lichess_inputs, setNames(list(ranges[[nm]][1]), nm)))
    hi <- prevention_savings(rho, do.call(lichess_inputs, setNames(list(ranges[[nm]][2]), nm)))
    data.frame(input = nm, low = ranges[[nm]][1], high = ranges[[nm]][2],
               victim_games_low = lo$victim_games_avoided,
               victim_games_high = hi$victim_games_avoided,
               mod_eur_low = lo$moderation_eur_saved,
               mod_eur_high = hi$moderation_eur_saved,
               players_low = lo$players_retained,
               players_high = hi$players_retained)
  })
  list(base = base, oneway = do.call(rbind, rows))
}

# ---- Script mode: print the tables used in docs/prevention_valuation.md --------

if (sys.nframe() == 0L) {
  options(width = 120)
  show <- function(d) { d[-1] <- round(d[-1]); d$rho <- signif(d$rho, 3); print(d) }
  cat("Per 10% / 25% relative reduction (default inputs):\n")
  show(prevention_savings(c(`10%` = 0.10, `25%` = 0.25)))

  cat("\nWorked example: RR 1.20 (95% CI 1.05-1.38), 30% exposed, policy removes half:\n")
  rho <- policy_reduction(c(est = 1.20, lo = 1.05, hi = 1.38),
                          p_exposed = 0.30, share_removed = 0.5)
  show(prevention_savings(rho))

  cat("\nSame, if rough-start players are 10% easier to catch (r = 1.1):\n")
  rho_b <- policy_reduction(c(est = 1.20, lo = 1.05, hi = 1.38),
                            p_exposed = 0.30, share_removed = 0.5, r = 1.1)
  show(prevention_savings(rho_b))

  cat("\nOne-way sensitivity of the 10% line:\n")
  s <- sensitivity_table()
  print(s$oneway, digits = 3)
}
