"""Stage: WRANGLE (data processing, outcome-free). Helper for `fairplay cohort`.

Glicko-2 single-game update with Lichess's constants.

Used for two things only:
  * the provisional-start check (is a first rapid game's RatingDiff consistent
    with a fresh 1500 / RD 500 / vol 0.09 rating?), and
  * the synthetic test data generator.

Constants are from docs/data_facts.md (R1, R4): default 1500 / 500 / 0.09,
RD clamped to [45, 500], colour advantage 11.78 points for White. tau = 0.75 is
the value used by lila's RatingCalculator as far as we know; it only affects the
volatility update, which barely moves a first-game change. Lichess updates
after every game (a rating period of one game) and lets RD regrow with idle
time; the regrowth is not modelled here (a fresh perf is already at RD 500).

This is an approximation of lila's implementation, not a port. The start
check therefore uses a tolerance band and a grid over the unknown opponent RD.
"""
from __future__ import annotations

import math

SCALE = 173.7178
DEFAULT_RATING = 1500.0
DEFAULT_RD = 500.0
DEFAULT_VOL = 0.09
MIN_RD, MAX_RD = 45.0, 500.0
COLOUR_ADVANTAGE = 11.78
TAU = 0.75


def _g(phi: float) -> float:
    return 1.0 / math.sqrt(1.0 + 3.0 * phi * phi / (math.pi * math.pi))


def _e(mu: float, mu_j: float, phi_j: float) -> float:
    return 1.0 / (1.0 + math.exp(-_g(phi_j) * (mu - mu_j)))


def update(rating: float, rd: float, vol: float, opp_rating: float, opp_rd: float,
           score: float, tau: float = TAU, update_vol: bool = True):
    """One-game Glicko-2 update. Returns (rating, rd, vol) after the game."""
    mu = (rating - 1500.0) / SCALE
    phi = rd / SCALE
    mu_j = (opp_rating - 1500.0) / SCALE
    phi_j = opp_rd / SCALE
    g = _g(phi_j)
    e = _e(mu, mu_j, phi_j)
    v = 1.0 / (g * g * e * (1.0 - e))
    delta = v * g * (score - e)
    sigma = vol
    if update_vol:
        a = math.log(vol * vol)
        eps = 1e-6

        def f(x):
            ex = math.exp(x)
            return (ex * (delta * delta - phi * phi - v - ex)) / (2 * (phi * phi + v + ex) ** 2) - (x - a) / (tau * tau)

        A = a
        if delta * delta > phi * phi + v:
            B = math.log(delta * delta - phi * phi - v)
        else:
            k = 1
            while f(a - k * tau) < 0:
                k += 1
            B = a - k * tau
        fA, fB = f(A), f(B)
        for _ in range(100):
            if abs(B - A) <= eps:
                break
            C = A + (A - B) * fA / (fB - fA)
            fC = f(C)
            if fC * fB <= 0:
                A, fA = B, fB
            else:
                fA /= 2
            B, fB = C, fC
        sigma = math.exp(A / 2)
    phi_star = math.sqrt(phi * phi + sigma * sigma)
    phi_new = 1.0 / math.sqrt(1.0 / (phi_star * phi_star) + 1.0 / v)
    mu_new = mu + phi_new * phi_new * g * (score - e)
    rd_new = min(max(phi_new * SCALE, MIN_RD), MAX_RD)
    return mu_new * SCALE + 1500.0, rd_new, sigma


def expected_score_elo(r: float, r_opp: float) -> float:
    """Elo-logistic expectation used for the secondary exposure A^(a)."""
    return 1.0 / (1.0 + 10.0 ** (-(r - r_opp) / 400.0))
