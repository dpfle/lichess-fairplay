"""Stage: INFER (design simulation on synthetic data; reads no real data).

Cadence and sample-size simulation for the ban-status panel.

Question: how much do we lose by observing flag times only at pull dates,
every `delta` days, instead of exactly, and how many accounts do we need?

Model (time origin = the panel's first pull, horizon H = 26 weeks):
  * X ~ Bernoulli(0.5), a stand-in for a binary covariate (e.g. high vs low
    early adversity);
  * time to first ToS flag T has a Weibull proportional-hazards law,
    S(t | X) = exp(-(t / lam)^k * exp(beta X)), shape k = 0.7 (front-loaded
    hazard: most flags come soon after cheating starts), lam set so that
    P(T <= H | X = 0) = p;
  * after a flag, the owner may close the account at rate c per week. A closed
    account no longer shows tosViolation, so if closure happens before the next
    pull the flag is never seen: the account looks like a closure, and in the
    cause-specific analysis it is censored at its last open pull;
  * pulls at 0, delta, 2 delta, ... <= H.
Fit: interval-censored Weibull PH by maximum likelihood (log lam, log k, beta).
Reported per cadence: share of flags lost, mean and SD of beta-hat, efficiency
relative to exact times with no loss, and the estimated 26-week flag risk in
the X = 0 group relative to the truth (measures the downward bias from lost flags).

Requires numpy and scipy (not needed by the panel tool itself).
Run: python panel/sim/cadence_sim.py  (about a minute)
"""

from __future__ import annotations

import numpy as np
from scipy.optimize import minimize

H = 26 * 7.0  # days
K_SHAPE = 0.7


def lam_for(p: float, k: float = K_SHAPE, h: float = H) -> float:
    # 1 - exp(-(h/lam)^k) = p  ->  lam = h / (-log(1-p))^(1/k)
    return h / (-np.log1p(-p)) ** (1.0 / k)


def generate(rng, n, p, beta):
    """One synthetic cohort: covariate, flag time, and closure delay after a flag (in weeks^-1 units)."""
    x = rng.integers(0, 2, n)
    u = rng.random(n)
    # S(t) = exp(-(t/lam)^k e^{bx}) = u  ->  t = lam * (-log u * e^{-bx})^(1/k)
    t = lam_for(p) * (-np.log(u) * np.exp(-beta * x)) ** (1.0 / K_SHAPE)
    e = rng.exponential(1.0, n)  # closure delay = 7 * e / c days (common random numbers across c)
    return x, t, e


def observe(x, t, e, delta, c_week):
    """What the panel would record under pull spacing `delta` days (0 = exact times)."""
    flagged = t <= H
    pulls = np.arange(0.0, H + 1e-9, delta) if delta else None
    last_pull = pulls[-1] if delta else H
    xf, tf, ef = x[flagged], t[flagged], e[flagged]
    if delta:
        idx = np.searchsorted(pulls, tf, side="left")  # first pull >= t
        seen = idx < len(pulls)
        R = np.where(seen, pulls[np.minimum(idx, len(pulls) - 1)], np.inf)
        L = pulls[np.maximum(idx - 1, 0)]
        lost = ~seen
        c = np.asarray(c_week, float)
        cf = c[xf] if c.ndim else np.full(tf.size, float(c))  # (c0, c1) = rate by X
        with np.errstate(divide="ignore"):
            lost = lost | ((cf > 0) & (tf + 7.0 * ef / cf <= R))  # closed before the flag was seen
    else:
        L, R, lost = tf, tf, np.zeros(tf.size, bool)
    # rows: (x, L, R, weight); R = inf -> right-censored at L
    rows_x = np.concatenate([xf, [0, 1]])
    rows_L = np.concatenate([L, [last_pull, last_pull]])
    rows_R = np.concatenate([np.where(lost, np.inf, R), [np.inf, np.inf]])
    w = np.concatenate([np.ones(tf.size), np.bincount(x[~flagged], minlength=2)])
    return rows_x, rows_L, rows_R, w, not delta, (lost.mean() if tf.size else 0.0), int(tf.size)


def negloglik(theta, x, L, R, w, exact):
    loglam, logk, b = theta
    lam, k = np.exp(loglam), np.exp(logk)
    eb = np.exp(b * x)

    def H_(t):
        return np.where(np.isfinite(t), (np.maximum(t, 0) / lam) ** k, np.inf) * eb

    if exact:
        ev = np.isfinite(R) & (R == L)
        t = L
        ll = np.where(
            ev,
            np.log(k / lam) + (k - 1) * np.log(np.maximum(t, 1e-12) / lam) + b * x - H_(t),
            -H_(L),
        )
    else:
        HL = H_(L)
        fin = np.isfinite(R)
        HR = np.where(fin, H_(np.where(fin, R, 1.0)), np.inf)
        # log(S(L) - S(R)) = -HL + log(1 - exp(-(HR - HL)))
        ll = np.where(fin, -HL + np.log(-np.expm1(-(HR - HL)) + 1e-300), -HL)
    return -np.sum(w * ll)


def fit(x, L, R, w, exact, p):
    start = np.array([np.log(lam_for(p)), np.log(K_SHAPE), 0.0])
    res = minimize(negloglik, start, args=(x, L, R, w, exact), method="Nelder-Mead",
                   options={"xatol": 1e-6, "fatol": 1e-7, "maxiter": 6000})
    return res.x


def risk_h(theta, xval=0):
    lam, k, b = np.exp(theta[0]), np.exp(theta[1]), theta[2]
    return 1 - np.exp(-((H / lam) ** k) * np.exp(b * xval))


def main(n=60000, p=0.01, beta=np.log(1.5), reps=200, seed=20261124):
    rng = np.random.default_rng(seed)
    cadences = [("exact", 0), ("daily", 1), ("twice weekly", 3.5), ("weekly", 7),
                ("fortnightly", 14), ("4-weekly", 28)]
    closures = [0.0, 0.1, 0.5]  # per-week closure rate after a flag
    cells = [(nm, d, c) for c in closures for nm, d in cadences if not (d == 0 and c > 0)]
    est = {cell: [] for cell in cells}
    lost = {cell: [] for cell in cells}
    risk = {cell: [] for cell in cells}
    n_ev = []
    for _ in range(reps):
        x, t, e = generate(rng, n, p, beta)  # common random numbers across cells
        for cell in cells:
            nm, d, c = cell
            ox, L, R, w, ex, lo, nf = observe(x, t, e, d, c)
            th = fit(ox, L, R, w, ex, p)
            est[cell].append(th[2]); lost[cell].append(lo); risk[cell].append(risk_h(th) / p)
        n_ev.append(nf)
    ref = np.std(est[("exact", 0, 0.0)], ddof=1)
    print(f"n = {n}, p(26 wk | X=0) = {p}, true HR = {np.exp(beta):.2f} (log-HR {beta:.3f}), "
          f"reps = {reps}, mean flags in 26 wk = {np.mean(n_ev):.0f}\n")
    print("| cadence | closure rate after flag (/wk) | flags hidden by closure | mean log-HR | SD log-HR | efficiency vs exact | 26-wk risk / truth |")
    print("|---|---|---|---|---|---|---|")
    for cell in cells:
        nm, d, c = cell
        sd = np.std(est[cell], ddof=1)
        print(f"| {nm} | {c:g} | {np.mean(lost[cell]):.1%} | {np.mean(est[cell]):.3f} | {sd:.3f} | "
              f"{(ref / sd) ** 2:.2f} | {np.mean(risk[cell]):.2f} |")

    # Differential closure: flagged accounts with X = 1 close twice as fast.
    print("\nDifferential closure after a flag: 0.25/wk if X = 0, 0.5/wk if X = 1\n")
    print("| cadence | mean log-HR | bias in log-HR | HR implied |")
    print("|---|---|---|---|")
    rng = np.random.default_rng(seed + 1)
    diff_cells = [("daily", 1), ("twice weekly", 3.5), ("weekly", 7), ("fortnightly", 14), ("4-weekly", 28)]
    out = {nm: [] for nm, _ in diff_cells}
    for _ in range(reps):
        x, t, e = generate(rng, n, p, beta)
        for nm, d in diff_cells:
            ox, L, R, w, ex, lo, nf = observe(x, t, e, d, (0.25, 0.5))
            out[nm].append(fit(ox, L, R, w, ex, p)[2])
    for nm, _ in diff_cells:
        m = np.mean(out[nm])
        print(f"| {nm} | {m:.3f} | {m - beta:+.3f} | {np.exp(m):.2f} |")


if __name__ == "__main__":
    main()
