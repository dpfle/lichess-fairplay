#!/usr/bin/env Rscript
# Stage: DESCRIBE. Round-number side study: do Lichess players stop playing right after
# their rating crosses a multiple of 100?
#
#   Rscript studies/round_numbers/analysis.R <prep.csv> <out_dir> [label] [n_boot]
#
# Input is the CSV written by run_prep.py (one row per player per rated game). Outputs in
# <out_dir>: results.json, tables as CSV, figures as PNG. Needs base R + data.table only.
# All notation (r, Delta, post, U, S, tau, ...) is defined in README.md, section 0.

suppressPackageStartupMessages(library(data.table))
args   <- commandArgs(trailingOnly = TRUE)
csv    <- args[1]
outdir <- args[2]
label  <- if (length(args) >= 3) args[3] else basename(csv)
n_boot <- if (length(args) >= 4) as.integer(args[4]) else 200L
dir.create(outdir, showWarnings = FALSE, recursive = TRUE)
set.seed(20261124)

# ---- Fixed specification (decided on the 120 MB dev slice, before the main runs) ----
SPEC <- list(
  kinds          = 1L,      # lobby/pool games only; arena/swiss pairings are not free choices
  max_abs_diff   = 20L,     # |Delta| <= 20 drops most provisional (new-account) games
  drop_pre       = c(1400L, 1600L),  # pre-game ratings in this band dropped (1500 start pile-up)
  break_main_s   = 1200L,   # "stop" = no next game within est_dur + 20 min
  break_alt_s    = 3600L,   # sensitivity: est_dur + 60 min
  h              = 25L,     # local window: |pre - threshold| <= h
  placebo_offsets = 26:74,  # offsets whose windows do not contain a multiple of 100
  bunch_excl     = c(-10L, 14L),  # excluded residues for the bunching counterfactual
  bunch_poly     = 3L
)

d <- fread(csv, colClasses = list(character = "pid"))
d[, pid := as.integer(factor(pid))]
n_raw <- nrow(d)
cons_rate <- d[!is.na(cons), mean(cons)]   # does next same-speed Elo equal pre + diff?

# Right-censoring: keep rows whose follow-up window ends before the slice's effective end.
# The 6-hour outcome has its own, stricter censoring (NA when the window is not observed).
d <- d[to_end_s > est_dur + SPEC$break_alt_s + 600L]
d <- d[kind %in% c(1L, 2L) & abs(diff) <= SPEC$max_abs_diff & diff != 0L &
       !(pre >= SPEC$drop_pre[1] & pre <= SPEC$drop_pre[2])]
d[, post := pre + diff]
d[, stop    := as.integer(is.na(gap_s) | gap_s > est_dur + SPEC$break_main_s)]
d[, stop_60 := as.integer(is.na(gap_s) | gap_s > est_dur + SPEC$break_alt_s)]
d[, stop_6h := fifelse(to_end_s > est_dur + 6L * 3600L + 600L,
                       as.integer(is.na(gap_s) | gap_s > est_dur + 6L * 3600L), NA_integer_)]
arena <- d[kind == 2L]            # secondary: arena games (leaving the arena = stopping)
d <- d[kind %in% SPEC$kinds]
perf_lab <- c("Bullet", "Blitz", "Rapid", "Classical")

# ---- Estimator: ATT of crossing a threshold on stopping, within strata, CR0 by player ----
# Thresholds are {100 k + o}. For a gain (Delta > 0) the row is "treated" when
# pre < tau <= post, where tau is the threshold nearest to pre. Rows with |pre - tau| <= h
# are compared within strata of (speed, Delta, score, tau). For a loss, treated means
# post < tau <= pre. The estimate is linear in y, so its player-clustered variance is
# sum over players of (sum_i a_i e_i)^2, e_i = residual from the stratum-by-arm mean.
att <- function(x, o = 0L, dir = c("up", "down"), y = "stop", h = SPEC$h, level = NULL) {
  dir <- match.arg(dir)
  x <- if (dir == "up") x[diff > 0] else x[diff < 0]
  tau <- 100L * round((x$pre - o) / 100) + o
  keep <- abs(x$pre - tau) <= h
  if (!is.null(level)) keep <- keep & level(tau)
  keep <- keep & !is.na(x[[y]])
  x <- x[keep]; tau <- tau[keep]
  if (!nrow(x)) return(NULL)
  U <- if (dir == "up") x$pre < tau & x$post >= tau else x$pre >= tau & x$post < tau
  z <- data.table(pid = x$pid, y = x[[y]], U = U,
                  s = paste(x$perf, x$diff, x$score, tau))
  m <- z[, .(n = .N, ybar = mean(y)), by = .(s, U)]
  w <- dcast(m, s ~ U, value.var = c("n", "ybar"))
  setnames(w, sub("_TRUE$", "1", sub("_FALSE$", "0", names(w))))
  if (!all(c("n1", "n0") %in% names(w))) return(NULL)
  w <- w[!is.na(n1) & !is.na(n0)]
  N1 <- sum(w$n1)
  z <- merge(z, w, by = "s")
  z[, ybarU := ifelse(U, ybar1, ybar0)]
  z[, a := ifelse(U, 1 / N1, -(n1 / n0) / N1)]
  est  <- z[, sum(a * y)]
  base <- w[, sum(n1 * ybar0) / N1]     # counterfactual stop rate for the treated
  G    <- uniqueN(z$pid)
  v    <- z[, .(u = sum(a * (y - ybarU))), by = pid][, sum(u^2)] * G / (G - 1)
  data.table(offset = o, dir = dir, y = y, est = est, se = sqrt(v), base = base,
             rel = est / base, n_treated = N1, n_rows = nrow(z), players = G,
             strata = nrow(w))
}

res <- list(label = label, input = csv, n_rows_raw = n_raw, n_rows_analysis = nrow(d),
            players = uniqueN(d$pid), next_elo_consistency = cons_rate,
            mean_stop = mean(d$stop), mean_stop_60 = mean(d$stop_60), spec = SPEC,
            R = R.version.string, data.table = as.character(packageVersion("data.table")))

# ---- 1. Main estimates ----
main <- rbindlist(list(
  att(d, 0L, "up"), att(d, 0L, "down"),
  att(d, 0L, "up", "stop_60"), att(d, 0L, "down", "stop_60"),
  att(d, 0L, "up", "stop_6h"), att(d, 0L, "down", "stop_6h"),
  att(d, 50L, "up"), att(d, 50L, "down")))
fwrite(main, file.path(outdir, "att_main.csv"))

# ---- 2. Placebo offsets: the same estimator at thresholds that are not round ----
plac <- rbindlist(lapply(0:99, function(o) rbind(att(d, o, "up"), att(d, o, "down"))))
fwrite(plac, file.path(outdir, "att_by_offset.csv"))
perm_p <- function(dd) {
  e0 <- dd[offset == 0, est]; null <- dd[offset %in% SPEC$placebo_offsets & offset != 50, est]
  list(est0 = e0, placebo_sd = sd(null), placebo_mean = mean(null),
       z_placebo = (e0 - mean(null)) / sd(null),
       p_two_sided = (1 + sum(abs(null - mean(null)) >= abs(e0 - mean(null)))) / (1 + length(null)),
       n_placebo = length(null))
}
res$placebo <- list(up = perm_p(plac[dir == "up"]), down = perm_p(plac[dir == "down"]))

# ---- 3. Heterogeneity (round = 100s only) ----
lv <- list(`x000` = function(t) t %% 1000 == 0,
           `x500` = function(t) t %% 500 == 0 & t %% 1000 != 0,
           `other x00` = function(t) t %% 500 != 0)
het <- rbindlist(c(
  lapply(names(lv), function(k) cbind(group = paste("level", k),
         rbind(att(d, 0L, "up", level = lv[[k]]), att(d, 0L, "down", level = lv[[k]])))),
  lapply(1:4, function(p) cbind(group = paste("speed", perf_lab[p]),
         rbind(att(d[perf == p], 0L, "up"), att(d[perf == p], 0L, "down")))),
  list(cbind(group = "arena games (secondary)", rbind(att(arena, 0L, "up"), att(arena, 0L, "down"))),
       cbind(group = "wins only", att(d[score == 1], 0L, "up")),
       cbind(group = "losses only", att(d[score == 0], 0L, "down")))), fill = TRUE)
bands <- list(`<1200` = c(0, 1199), `1200-1999` = c(1200, 1999), `>=2000` = c(2000, 4000))
het <- rbind(het, rbindlist(lapply(names(bands), function(b) {
  x <- d[post >= bands[[b]][1] & post <= bands[[b]][2]]
  cbind(group = paste("rating", b), rbind(att(x, 0L, "up"), att(x, 0L, "down")))
})), fill = TRUE)
fwrite(het, file.path(outdir, "att_heterogeneity.csv"))

# ---- 4. Stop rate by post-game rating residue (descriptive curve) ----
d[, res100 := ((post + 50L) %% 100L) - 50L]  # in [-50, 49]; 0 = exactly on a round number
curve <- d[, .(n = .N, stop = mean(stop)), by = .(gain = diff > 0, res100)][order(gain, res100)]
curve[, se := sqrt(stop * (1 - stop) / n)]
fwrite(curve, file.path(outdir, "stop_by_residue.csv"))

# ---- 5. Bunching of session-final ratings (Chetty et al. 2011 style), player bootstrap ----
fin <- d[stop == 1L, .(n = .N), by = .(pid, res100)]
bunch_fit <- function(cnt) {   # cnt: counts for res100 = -50..49
  r <- -50:49; inx <- r >= SPEC$bunch_excl[1] & r <= SPEC$bunch_excl[2]
  fit <- lm(cnt ~ poly(r, SPEC$bunch_poly, raw = TRUE), subset = !inx)
  cf <- predict(fit, newdata = data.frame(r = r))
  above <- r >= 0 & r <= SPEC$bunch_excl[2]; below <- r < 0 & inx
  c(excess_above = sum(cnt[above] - cf[above]) / mean(cf[above]),
    missing_below = sum(cnt[below] - cf[below]) / mean(cf[below]),
    excess_above_pct = 100 * sum(cnt[above] - cf[above]) / sum(cf[above]))
}
counts_w <- function(wt) {
  x <- fin[, .(c = sum(n * wt[pid])), by = res100]
  cc <- numeric(100); cc[x$res100 + 51L] <- x$c; cc
}
G <- max(d$pid)
cnt0 <- counts_w(rep(1, G))
b0 <- bunch_fit(cnt0)
bb <- t(replicate(n_boot, bunch_fit(counts_w(rpois(G, 1)))))
res$bunching <- list(point = as.list(b0),
                     ci95_lo = as.list(apply(bb, 2, quantile, 0.025)),
                     ci95_hi = as.list(apply(bb, 2, quantile, 0.975)),
                     n_boot = n_boot, n_final = sum(cnt0))
fwrite(data.table(res100 = -50:49, count = cnt0), file.path(outdir, "final_rating_counts.csv"))

# ---- Figures ----
ink <- "#0b0b0b"; ink2 <- "#52514e"; c1 <- "#2a78d6"; c2 <- "#eb6834"; grid <- "#e6e5e1"
png(file.path(outdir, "fig1_stop_by_residue.png"), 1600, 900, res = 200, type = "cairo")
par(mar = c(4.2, 4.2, 2.6, 1), col.axis = ink2, col.lab = ink, fg = ink2, family = "sans")
yr <- range(curve[, c(stop - 1.96 * se, stop + 1.96 * se)])
plot(NA, xlim = c(-50, 49), ylim = yr, xlab = "post-game rating minus nearest multiple of 100",
     ylab = "P(stop after this game)", main = "", las = 1, bty = "n")
abline(v = -0.5, col = grid, lwd = 2); abline(h = pretty(yr), col = grid, lwd = 0.7)
for (g in c(TRUE, FALSE)) {
  x <- curve[gain == g]; col <- if (g) c1 else c2
  polygon(c(x$res100, rev(x$res100)), c(x$stop - 1.96 * x$se, rev(x$stop + 1.96 * x$se)),
          col = adjustcolor(col, 0.18), border = NA)
  lines(x$res100, x$stop, col = col, lwd = 2)
}
legend("bottomright", c("after a rating gain", "after a rating loss"), col = c(c1, c2), lwd = 2,
       bty = "n", text.col = ink)
mtext(sprintf("Stop rate by post-game rating residue (%s, lobby games, |change| <= 20)", label),
      side = 3, line = 1, adj = 0, col = ink, cex = 0.9)
dev.off()

png(file.path(outdir, "fig2_placebo_offsets.png"), 1600, 900, res = 200, type = "cairo")
par(mar = c(4.2, 4.6, 2.6, 1), col.axis = ink2, col.lab = ink, fg = ink2)
x <- plac[dir == "up"]
plot(x$offset, 100 * x$est, pch = 16, cex = 0.7, col = ink2, las = 1, bty = "n",
     ylim = 100 * range(c(x$est - 1.96 * x$se, x$est + 1.96 * x$se)),
     xlab = "threshold offset o (thresholds at 100k + o; o = 0 is the round number)",
     ylab = "effect of crossing up on P(stop), pp")
abline(h = 0, col = grid, lwd = 2)
segments(x$offset, 100 * (x$est - 1.96 * x$se), x$offset, 100 * (x$est + 1.96 * x$se), col = ink2)
points(c(0, 50), 100 * x[offset %in% c(0, 50), est], pch = 16, cex = 1.2, col = c(c1, c2))
rect(min(SPEC$placebo_offsets), par("usr")[3], max(SPEC$placebo_offsets), par("usr")[4],
     col = adjustcolor(ink2, 0.06), border = NA)
mtext(sprintf("Crossing-up effect at every offset, 95%% CI (%s). Shaded = placebo set", label),
      side = 3, line = 1, adj = 0, col = ink, cex = 0.9)
dev.off()

png(file.path(outdir, "fig3_bunching.png"), 1600, 900, res = 200, type = "cairo")
par(mar = c(4.2, 5.2, 2.6, 1), col.axis = ink2, col.lab = ink, fg = ink2)
r <- -50:49; inx <- r >= SPEC$bunch_excl[1] & r <= SPEC$bunch_excl[2]
cf <- predict(lm(cnt0 ~ poly(r, SPEC$bunch_poly, raw = TRUE), subset = !inx), data.frame(r = r))
dev_pct <- 100 * (cnt0 / cf - 1)
plot(r, dev_pct, type = "h", lwd = 4, lend = 1, col = ifelse(inx, c1, adjustcolor(c1, 0.45)),
     las = 1, bty = "n", ylim = range(c(0, dev_pct)) * 1.05,
     xlab = "session-final rating minus nearest multiple of 100", ylab = "")
title(ylab = "% above / below counterfactual", line = 3.6)
abline(h = 0, col = ink2, lwd = 1)
mtext(sprintf("Where sessions end (%s), vs a degree-%d fit that excludes [%d, %d] (dark bars)",
              label, SPEC$bunch_poly, SPEC$bunch_excl[1], SPEC$bunch_excl[2]),
      side = 3, line = 1, adj = 0, col = ink, cex = 0.9)
dev.off()

# ---- Save ----
res$main <- main
res$heterogeneity <- het
writeLines(jsonlite_free <- {
  # minimal JSON writer so the script needs no jsonlite
  to_json <- function(x) {
    if (is.data.frame(x)) return(to_json(lapply(seq_len(nrow(x)), function(i) as.list(x[i]))))
    if (is.list(x)) {
      if (!is.null(names(x)) && all(names(x) != ""))
        return(paste0("{", paste0('"', names(x), '": ', vapply(x, to_json, ""), collapse = ", "), "}"))
      return(paste0("[", paste(vapply(x, to_json, ""), collapse = ", "), "]"))
    }
    if (is.character(x)) x <- paste0('"', gsub('"', '\\"', x, fixed = TRUE), '"')
    else if (is.logical(x)) x <- tolower(as.character(x))
    else x <- ifelse(is.na(x), "null", format(x, digits = 6))
    if (length(x) == 1) x else paste0("[", paste(x, collapse = ", "), "]")
  }
  to_json(res)
}, file.path(outdir, "results.json"))
print(main[, .(offset, dir, y, est = round(est, 4), se = round(se, 4), rel = round(rel, 3), n_treated)])
str(res$placebo); str(res$bunching)
