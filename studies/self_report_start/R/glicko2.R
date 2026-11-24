# Stage: INFER (simulation helper; reads no data)
# glicko2.R: vectorised one-game Glicko-2 update with Lichess's constants.
#
# Mirrors scalachess RatingCalculator (commit 176d2f7) and lila Glicko.scala
# (commit eb024cb), see docs/data_facts.md R1-R4:
#   * every game is its own rating period, elapsed periods = 1
#     (phi* = sqrt(phi^2 + sigma'^2) with the NEW volatility, as in the source);
#   * tau = 0.75, Illinois iteration for the volatility, tolerance 1e-6;
#   * caps after each update: rating >= 400, RD in [45, 500], volatility <= 0.1;
#   * a single game moves a rating by at most 700 (Glicko.maxRatingDelta;
#     where lila applies it was not checked, and it almost never binds).
#   * colour advantage 11.78 points (+half for White, -half for Black inside
#     the expected score only), when `white` is given.
# Not modelled: RD regrowth over idle days (consecutive rapid games are
# usually hours apart, 0.21 periods/day).

G2_SCALE <- 173.7178

glicko2_update <- function(r, rd, vol, r_opp, rd_opp, score, white = NULL,
                           colour_adv = 11.782457, tau = 0.75,
                           tol = 1e-6, max_iter = 100L) {
  # colour advantage as in scalachess: White's rating +adv/2, Black's -adv/2,
  # used only inside the expected score
  stopifnot(all(is.finite(r)), all(is.finite(rd)), all(is.finite(vol)),
            all(is.finite(r_opp)), all(is.finite(score)))
  adv   <- if (is.null(white)) 0 else ifelse(white, 1, -1) * colour_adv / 2
  mu    <- (r - 1500) / G2_SCALE
  mu_e  <- (r + adv - 1500) / G2_SCALE
  phi   <- rd / G2_SCALE
  mu_j  <- (r_opp - adv - 1500) / G2_SCALE
  phi_j <- rd_opp / G2_SCALE
  g     <- 1 / sqrt(1 + 3 * phi_j^2 / pi^2)
  e     <- 1 / (1 + exp(-g * (mu_e - mu_j)))
  e     <- pmin(pmax(e, 1e-12), 1 - 1e-12)   # guards v against overflow in extreme mismatches
  v     <- 1 / (g^2 * e * (1 - e))
  delta <- v * g * (score - e)

  # volatility: Illinois algorithm, vectorised with an active mask
  a  <- log(vol^2)
  f  <- function(x, i) {
    ex <- exp(x)
    ex * (delta[i]^2 - phi[i]^2 - v[i] - ex) / (2 * (phi[i]^2 + v[i] + ex)^2) -
      (x - a[i]) / tau^2
  }
  n  <- length(r); all_i <- seq_len(n)
  A  <- a
  B  <- numeric(n)
  big <- delta^2 > phi^2 + v
  B[big] <- log(delta[big]^2 - phi[big]^2 - v[big])
  small <- which(!big)
  if (length(small)) {
    k <- rep(1, length(small))
    repeat {
      Bs <- a[small] - k * tau
      neg <- f(Bs, small) < 0
      if (!any(neg)) break
      k[neg] <- k[neg] + 1
    }
    B[small] <- a[small] - k * tau
  }
  fA <- f(A, all_i); fB <- f(B, all_i)
  act <- which(abs(B - A) > tol)
  it <- 0L
  while (length(act) && it < max_iter) {
    it <- it + 1L
    C  <- A[act] + (A[act] - B[act]) * fA[act] / (fB[act] - fA[act])
    fC <- f(C, act)
    sw <- fC * fB[act] <= 0
    A[act[sw]]  <- B[act[sw]];  fA[act[sw]] <- fB[act[sw]]
    fA[act[!sw]] <- fA[act[!sw]] / 2
    B[act] <- C; fB[act] <- fC
    act <- act[abs(B[act] - A[act]) > tol]
  }
  sigma    <- exp(A / 2)
  phi_star <- sqrt(phi^2 + sigma^2)
  phi_new  <- 1 / sqrt(1 / phi_star^2 + 1 / v)
  mu_new   <- mu + phi_new^2 * g * (score - e)

  r_new <- mu_new * G2_SCALE + 1500
  r_new <- pmin(pmax(r_new, r - 700), r + 700)
  list(r   = pmax(r_new, 400),
       rd  = pmin(pmax(phi_new * G2_SCALE, 45), 500),
       vol = pmin(sigma, 0.1))
}

# Self-test: a fresh 1500/500 player against an established 1500/60 opponent.
# With the colour advantage White loses 244 / wins 228 and Black loses 228 /
# wins 244 (without it, +-236). The pipeline smoke run saw -242 and +245 as the
# typical first-game changes; calibrate.R replays observed games end to end
# (results/calibration_replay_check.csv).
if (sys.nframe() == 0L) {
  sc <- c(0, 1, 0, 1); wh <- c(TRUE, TRUE, FALSE, FALSE)
  u <- glicko2_update(rep(1500, 4), rep(500, 4), rep(0.09, 4),
                      rep(1500, 4), rep(60, 4), sc, white = wh)
  print(data.frame(score = sc, white = wh, diff = u$r - 1500, rd = u$rd, vol = u$vol))
}
