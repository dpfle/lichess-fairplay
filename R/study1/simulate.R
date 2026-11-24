# Stage: INFER (test fixture: simulated cohort with KNOWN truth; reads no real data)
# simulate.R
#
# Simulates the pipeline tables that run_infer.R reads (accounts,
# accounts_flags, exposure at K = 5/10/15, rules-infraction rows of
# games_seq) plus an outcome pull, from a generative model with a known
# true effect of early adversity on TRUE cheating C and a known detection
# model Se(A) = Se0 r^A, 1 - Sp = fp. Column names follow
# pipeline/fairplay/cohort.py. Every value is synthetic.
#
#   source("R/study1/simulate.R"); s <- sim_cohort(60000)
#   write_sim(s, "sim_run")      # CSVs that run_infer.R --run sim_run can read

sim_cohort <- function(n = 60000, theta = 0.10, Se0 = 0.5, r = 1.05, fp = 1e-4,
                       untrusted_share = 0.05, untrusted_effect = 0, b0 = -3.9, seed = 1) {
  set.seed(seed)
  months <- c("2025-03", "2025-04", "2025-05")
  cm <- sample(months, n, TRUE)
  player <- sprintf("sim%07d", seq_len(n))
  u <- rnorm(n, 1450, 280)                                  # latent skill
  untrusted <- rbinom(n, 1, untrusted_share)
  Kmax <- 15
  # pairing offsets (opponent minus own pre-game rating): the "natural experiment"
  z <- matrix(rnorm(n * Kmax, -40, 150), n)
  zu <- matrix(rnorm(n * Kmax, -140, 75), n)
  z[untrusted == 1, ] <- zu[untrusted == 1, ]
  pool <- matrix(rbinom(n * Kmax, 1, 0.8), n)
  opp <- 1500 + z
  pwin <- 1 / (1 + 10^(-(u - opp) / 400))
  draw <- matrix(rbinom(n * Kmax, 1, 0.05), n)
  O <- ifelse(draw == 1, 0.5, matrix(rbinom(n * Kmax, 1, pwin), n))
  E <- 1 / (1 + 10^(z / 400))
  tc_lev <- c("600+0", "900+10", "600+5", "1800+0", "1200+0")
  modal_tc <- sample(tc_lev, n, TRUE, c(.45, .25, .15, .1, .05))
  tc_eff <- c("600+0" = 0, "900+10" = 0.2, "600+5" = -0.15, "1800+0" = 0.1, "1200+0" = 0.1)  # last two lumped as "other"
  hour <- sample(0:23, n, TRUE); wday <- sample(1:7, n, TRUE)
  act <- 10 + rpois(n, exp(rnorm(n, 3.2, 0.4)))
  long_streak <- function(v) { r <- rle(v == 0); if (any(r$values)) max(r$lengths[r$values]) else 0L }
  S_at <- function(sd) round(1500 + 0.95 * (u - 1500) + rnorm(n, 0, sd))
  S <- list(S15 = S_at(80), S20 = S_at(60), S30 = S_at(50), S50 = S_at(40))
  A10 <- rowSums(1 - O[, 1:10])
  # survival to N depends on early adversity (crushed players quit), not on cheating
  G <- 15 + rgeom(n, plogis(-2.2 + 0.12 * (A10 - 5)))
  # TRUE cheating C: depends on A10 (theta), settled skill, activity, tc, hour, month
  s20 <- S$S20
  eta <- b0 + theta * A10 - 0.0008 * (s20 - 1450) + 1.5e-6 * (s20 - 1450)^2 + 0.3 * (log(act) - 3.4) +
    tc_eff[modal_tc] + 0.25 * sin(2 * pi * hour / 24) + c(0, 0.1, 0.2)[match(cm, months)] +
    untrusted_effect * untrusted
  C <- rbinom(n, 1, plogis(eta))
  Se <- pmin(1, Se0 * r^A10)
  Ystar <- ifelse(C == 1, rbinom(n, 1, Se), rbinom(n, 1, fp))
  closed <- rbinom(n, 1, plogis(-2.2 + 0.05 * (A10 - 5)))   # closure ignorable given A
  nr <- rbinom(n, 1, 0.005)
  outcome <- ifelse(nr == 1, "not_returned", ifelse(closed == 1, "closed", ifelse(Ystar == 1, "open_tos", "open_clean")))

  ss <- sample(c("ok", "no_diff"), n, TRUE, c(.92, .08))
  accounts <- data.frame(cohort_month = cm, player = player, start_status = ss,
                         g1_hour_utc = hour, g1_isodow = wday, activity_all = act, activity_perf = act,
                         S15 = S$S15, reached_N15 = G >= 15, S20 = S$S20, reached_N20 = G >= 20,
                         S30 = S$S30, reached_N30 = G >= 30, S50 = S$S50, reached_N50 = G >= 50)
  flags <- data.frame(cohort_month = cm, player = player,
                      e2_new_account = runif(n) > 0.02, e2b_first_game_is_perf = runif(n) > 0.02,
                      e3b_start_check = TRUE, e4_not_bot = TRUE, e4b_not_excluded = TRUE)
  ex <- lapply(c(5, 10, 15), function(K) {
    idx <- 1:K
    A <- rowSums(1 - O[, idx, drop = FALSE])
    zp <- ifelse(pool[, idx] == 1, z[, idx], NA)
    rak <- round(1500 + 0.8 * (u - 1500) + rnorm(n, 0, 90))
    data.frame(cohort_month = cm, player = player, K = K,
               A_points_dropped = A, A_expected_minus_actual = rowSums(E[, idx] - O[, idx]),
               A_losses = rowSums(O[, idx] == 0), A_opp_minus_settled = rowMeans(opp[, idx]) - S$S20,
               A_longest_loss_streak = apply(O[, idx], 1, long_streak),
               score_K = 1 - A / K, rating_after_K = rak, S_K_plus_5 = round(S_at(100)),
               modal_tc = modal_tc, arena_share = rbinom(n, K, .06) / K, swiss_share = rbinom(n, K, .045) / K,
               non_pool_share = rowMeans(pool[, idx] == 0),
               Z1_offset_game1_pool = ifelse(pool[, 1] == 1, round(z[, 1]), NA),
               Z_mean_offset_pool = ifelse(rowSums(!is.na(zp)) > 0, rowMeans(zp, na.rm = TRUE), NA),
               rc_flag = (1 - A / K) >= 0.9 | rak >= 2100, rc_flag_alt = (1 - A / K) >= 0.9 | rak >= 1900,
               rc_flag_strict = (1 - A / K) >= 0.8 | rak >= 1800, sandbag_flag = runif(n) < 0.03)
  })
  exposure <- do.call(rbind, ex)
  # rules-infraction losses after game K (true cheaters only, rare)
  ri <- which(C == 1 & runif(n) < 0.05)
  games_seq <- data.frame(cohort_month = cm[ri], player = player[ri], idx = sample(11:60, length(ri), TRUE),
                          ts = paste0(cm[ri], "-20 12:00:00"), score = 0, termination = "Rules infraction")
  list(tabs = list(accounts = accounts, accounts_flags = flags, exposure = exposure, games_ri = games_seq,
                   source = "simulated"),
       outcomes = data.frame(player = player, outcome = outcome, pulled_at = "SIMULATED"),
       truth = data.frame(player = player, C = C, Ystar = Ystar, untrusted = untrusted, A10 = A10,
                          pC = plogis(eta), q = Se * plogis(eta) + fp * (1 - plogis(eta))),
       params = list(n = n, theta = theta, Se0 = Se0, r = r, fp = fp, untrusted_share = untrusted_share,
                     untrusted_effect = untrusted_effect, b0 = b0, seed = seed))
}

write_sim <- function(s, dir) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(s$tabs$accounts, file.path(dir, "accounts.csv"))
  readr::write_csv(s$tabs$accounts_flags, file.path(dir, "accounts_flags.csv"))
  readr::write_csv(s$tabs$exposure, file.path(dir, "exposure.csv"))
  readr::write_csv(s$tabs$games_ri, file.path(dir, "games_seq.csv"))
  readr::write_csv(s$outcomes, file.path(dir, "outcomes.csv"))
  jsonlite::write_json(s$params, file.path(dir, "sim_params.json"), auto_unbox = TRUE, pretty = TRUE)
  invisible(dir)
}
