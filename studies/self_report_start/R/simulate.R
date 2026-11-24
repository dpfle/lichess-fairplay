# Stage: INFER (simulation; reads no outcome data)
# simulate.R: new players' first games under Lichess's rapid pairing and
# Glicko-2 rules, for different starting-rating policies.
#
# Model (every symbol is in the notation table of ../README.md):
#   * player i has a true strength eta_i on the scale of established
#     Lichess rapid ratings (the rating they would settle at);
#   * game j: pairing centre c = virtual start rating v_i for j = 1, current
#     rating R_ij after that; a provisional player (RD >= 110) is given a
#     pairing rating X ~ N(c, (0.3 RD)^2) truncated to (c - RD, c + RD)
#     (data_facts P1-P2). An "untrusted" player (share u) is paired from
#     N(c - 100, (0.15 RD)^2) while they have <= 10 losses (P3);
#   * the opponent is an established player with displayed rating
#     X + gamma (1500 - X) + N(0, sigma_m^2), RD rd_opp, and true strength
#     displayed + N(0, sigma_o^2). gamma > 0 says that far from the middle of
#     the rating distribution the pool has fewer players, so the opponent
#     found sits nearer the middle; kappa < 1 says the realised spread of the
#     pairing draw is narrower than the nominal 0.3 RD for the same reason.
#     sigma_m, kappa and gamma are fitted to observed opponent offsets;
#   * a share q_np of games are not pool games (tournaments, seeks, friends):
#     the opponent's rating is the player's own rating + N(0, sigma_np^2);
#   * result: expected score p = logistic((eta_i - eta_opp + colour)/173.72),
#     draw probability d0 * 4p(1-p), so E[score] = p;
#   * the rating is then updated with glicko2_update() (Lichess constants).
# Base R only.

source_dir <- function() {
  f <- tryCatch(sys.frame(1)$ofile, error = function(e) NULL)
  if (is.null(f)) "." else dirname(f)
}
if (!exists("glicko2_update")) source(file.path(source_dir(), "glicko2.R"))

default_sim_pars <- function(...) {
  x <- list(
    sigma_m    = 40,     # pool matching slack (points); fitted in calibrate.R
    kappa      = 1,      # realised / nominal spread of the provisional pairing draw; fitted
    gamma      = 0,      # pull of the opponent's rating toward the pool centre (1500); fitted
    q_np       = 0.17,   # share of games NOT paired by the pool (arena, swiss, seeks, friends):
                         # 17% of games 1-20 in the calibration sample (API `source`)
    sigma_np   = 290,    # SD of opponent rating minus own rating in those games (sample: 250-350)
    sigma_o    = 50,     # opponents' true strength minus displayed rating (RD ~ 60). ASSUMPTION
    rd_opp     = 60,     # opponents' RD used in the update. ASSUMPTION (established, 45-110)
    draw0      = 0.06,   # draw rate between equal players at this level. ASSUMPTION
    untrusted  = 0.10,   # share of new accounts paired as "untrusted". ASSUMPTION (unpublished)
    colour_adv = 11.782457,
    n_games    = 50L
  )
  over <- list(...)
  stopifnot(all(names(over) %in% names(x)))
  x[names(over)] <- over
  x
}

rtnorm_sym <- function(n, mean, sd, halfwidth) {
  # N(mean, sd^2) truncated to (mean - halfwidth, mean + halfwidth), by rejection
  x <- rnorm(n, mean, sd)
  bad <- which(abs(x - mean) >= halfwidth)
  while (length(bad)) {
    x[bad] <- rnorm(length(bad), mean[bad], sd[bad])
    bad <- bad[abs(x[bad] - mean[bad]) >= halfwidth[bad]]
  }
  x
}

# start: list(r0, rd0, v) of length-n vectors (starting rating, RD, virtual
# first-pairing rating). Returns per-game matrices (n x n_games).
sim_games <- function(eta, start, pars = default_sim_pars()) {
  n <- length(eta); G <- pars$n_games
  r <- start$r0; rd <- start$rd0; vol <- rep(0.09, n)
  untr <- runif(n) < pars$untrusted
  losses <- integer(n)
  M <- function() matrix(NA_real_, n, G)
  out <- list(score = M(), p = M(), r_pre = M(), r_post = M(), rd_post = M(),
              opp = M(), eta_opp = M())
  for (j in seq_len(G)) {
    centre <- if (j == 1L) start$v else r
    prov <- rd >= 110
    sdp <- pars$kappa * 0.3 * rd
    ut <- untr & losses <= 10L
    centre <- centre - 100 * ut
    sdp[ut] <- sdp[ut] / 2
    X <- centre
    X[prov] <- rtnorm_sym(sum(prov), centre[prov], sdp[prov], rd[prov])
    opp <- X + pars$gamma * (1500 - X) + rnorm(n, 0, pars$sigma_m)
    np <- runif(n) < pars$q_np
    opp[np] <- r[np] + rnorm(sum(np), 0, pars$sigma_np)
    opp <- pmax(opp, 400)
    th_o <- opp + rnorm(n, 0, pars$sigma_o)
    white <- runif(n) < 0.5
    adv <- ifelse(white, 1, -1) * pars$colour_adv
    p <- 1 / (1 + exp(-(eta + adv - th_o) / G2_SCALE))
    d <- pars$draw0 * 4 * p * (1 - p)
    u <- runif(n)
    score <- ifelse(u < p - d / 2, 1, ifelse(u < p + d / 2, 0.5, 0))
    out$r_pre[, j] <- r
    up <- glicko2_update(r, rd, vol, opp, rep(pars$rd_opp, n), score, white = white,
                         colour_adv = pars$colour_adv)
    r <- up$r; rd <- up$rd; vol <- up$vol
    losses <- losses + (score == 0)
    out$score[, j] <- score; out$p[, j] <- p; out$r_post[, j] <- r
    out$rd_post[, j] <- rd; out$opp[, j] <- opp; out$eta_opp[, j] <- th_o
  }
  out$eta <- eta
  out
}

# ---- Starting-rating policies ---------------------------------------------------

# Status quo: everyone at 1500 / RD 500, first pairing as a virtual 1450 (P2).
start_status_quo <- function(eta) {
  n <- length(eta)
  list(r0 = rep(1500, n), rd0 = rep(500, n), v = rep(1450, n), band = rep("default", n))
}

# A different fixed start for everyone (e.g. the median new player).
start_fixed <- function(eta, m, rd0 = 500, offset = 50) {
  n <- length(eta)
  list(r0 = rep(m, n), rd0 = rep(rd0, n), v = rep(m - offset, n), band = rep("fixed", n))
}

# Oracle: start at true strength (the best any start rule could do with RD 500).
start_oracle <- function(eta, rd0 = 500) {
  list(r0 = eta, rd0 = rep(rd0, length(eta)), v = eta, band = rep("oracle", length(eta)))
}

# Self-report, Chess.com style: pick one of a few levels at sign-up.
#   anchors   starting ratings of the levels (Lichess rapid scale)
#   lambda    slope of self-assessment on true strength (1 = calibrated;
#             < 1 = weak players overrate and strong players underrate)
#   bias      mean over(+)/under(-)statement, points
#   sd_err    noise of self-assessment, points
#   skip      share who skip the question and get the status-quo start
#   sandbag   share who pick the lowest level whatever their strength
#   centre    point about which lambda compresses (default 1500)
#   rd0       starting RD of a self-reported start
#   skip_start starting rating of those who skip (1500 = today's default)
start_self_report <- function(eta, anchors = c(800, 1100, 1500, 1900),
                              lambda = 0.7, bias = 100, sd_err = 200,
                              skip = 0.2, sandbag = 0.02, centre = 1500,
                              rd0 = 500, offset = 50, skip_start = 1500) {
  n <- length(eta)
  latent <- centre + lambda * (eta - centre) + bias + rnorm(n, 0, sd_err)
  cuts <- c(-Inf, head(anchors, -1) + diff(anchors) / 2, Inf)
  k <- findInterval(latent, cuts)
  sb <- runif(n) < sandbag
  k[sb] <- 1L
  r0 <- anchors[k]
  sk <- runif(n) < skip
  r0[sk] <- skip_start
  band <- ifelse(sk, "skip", paste0("L", k))
  rd <- rep(rd0, n); rd[sk] <- 500
  list(r0 = r0, rd0 = rd, v = r0 - offset, band = band)
}

# ---- Per-player metrics -----------------------------------------------------------

# A_K = points dropped in the first K games (the plan's exposure, section 4);
# EA_K = expected points dropped, sum(1 - p): the same without result noise.
player_metrics <- function(s, K = c(5, 10, 15), crushed_at = 7, tol = 100) {
  G <- ncol(s$score)
  m <- data.frame(eta = s$eta)
  for (k in K) {
    m[[paste0("A", k)]]  <- rowSums(1 - s$score[, seq_len(k), drop = FALSE])
    m[[paste0("EA", k)]] <- rowSums(1 - s$p[, seq_len(k), drop = FALSE])
  }
  m$crushed <- m$A10 >= crushed_at
  # games with expected score < 0.1 for the newcomer (lopsided against them),
  # and > 0.9 (lopsided against the established opponent), first 20 games
  g20 <- seq_len(min(20, G))
  m$lop_new <- rowSums(s$p[, g20, drop = FALSE] < 0.1)
  m$lop_opp <- rowSums(s$p[, g20, drop = FALSE] > 0.9)
  err <- abs(s$r_post - s$eta)
  hit <- err <= tol
  m$conv_games <- ifelse(rowSums(hit) > 0, max.col(hit, ties.method = "first"), G + 1)
  # "stays converged": first game after which the error never exceeds 1.5 tol
  out <- err > 1.5 * tol
  last_out <- ifelse(rowSums(out) > 0, G + 1 - max.col(out[, G:1, drop = FALSE], ties.method = "first"), 0)
  m$settle_games <- ifelse(last_out >= G, G + 1, last_out + 1)
  m$err10 <- s$r_post[, 10] - s$eta
  m$err20 <- s$r_post[, min(20, G)] - s$eta
  m$R10 <- s$r_post[, 10]
  m$R20 <- s$r_post[, min(20, G)]
  m
}

summarise_metrics <- function(m) {
  c(mean_A10 = mean(m$A10), mean_EA10 = mean(m$EA10), sd_A10 = sd(m$A10),
    mean_A5 = mean(m$A5), mean_A15 = mean(m$A15),
    share_crushed = mean(m$crushed),
    lop_new20 = mean(m$lop_new), lop_opp20 = mean(m$lop_opp),
    median_conv = median(m$conv_games), mean_conv = mean(m$conv_games),
    median_settle = median(m$settle_games),
    rmse10 = sqrt(mean(m$err10^2)), rmse20 = sqrt(mean(m$err20^2)))
}
