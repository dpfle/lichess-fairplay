#!/usr/bin/env Rscript
# Stage: DESCRIBE. Plots the output of gap_sensitivity.R for one or more slices.
#
#   Rscript studies/round_numbers/gap_plot.R <out.png> <gap_a.csv> [<gap_b.csv> ...]
#
# Left panel: theta_0 in pp with 95% CI. Right panel: theta_0 relative to the crossers'
# counterfactual stop rate. Both use the common24h sample, so every gap uses the same rows.
suppressPackageStartupMessages(library(data.table))
args <- commandArgs(trailingOnly = TRUE)
x <- rbindlist(lapply(args[-1], fread))[family == "est_dur + g" & sample == "common24h"]
labs <- unique(x$label)
ink <- "#0b0b0b"; ink2 <- "#52514e"; grid <- "#e6e5e1"
cols <- c(up = "#2a78d6", down = "#eb6834"); pchs <- c(16, 1)
xg <- function(g) log10(pmax(g, 1))           # g = 0 is drawn at 1 min
ticks <- c(0, 5, 20, 60, 360, 1440)
png(args[1], 2000, 900, res = 200, type = "cairo")
par(mfrow = c(1, 2), mar = c(4.4, 4.6, 3, 1), col.axis = ink2, col.lab = ink, fg = ink2)
panel <- function(yv, lo, hi, ylab, main) {
  plot(NA, xlim = xg(c(0, 1440)), ylim = range(c(0, lo, hi)), xaxt = "n", las = 1, bty = "n",
       xlab = "g, minutes added to the game-length allowance", ylab = ylab)
  axis(1, at = xg(ticks), labels = c("0", "5", "20", "1 h", "6 h", "24 h"))
  abline(h = 0, col = ink2); abline(v = xg(20), col = grid, lwd = 2)
  for (i in seq_along(labs)) for (dd in c("up", "down")) {
    s <- x[label == labs[i] & dir == dd][order(g_min)]
    jit <- (i - 1.5) * 0.03
    segments(xg(s$g_min) + jit, lo[x$label == labs[i] & x$dir == dd][order(s$g_min)],
             xg(s$g_min) + jit, hi[x$label == labs[i] & x$dir == dd][order(s$g_min)], col = cols[dd])
    lines(xg(s$g_min) + jit, yv[x$label == labs[i] & x$dir == dd][order(s$g_min)],
          col = cols[dd], lwd = 1.5, type = "o", pch = pchs[i])
  }
  mtext(main, side = 3, line = 1, adj = 0, col = ink, cex = 0.85)
}
panel(100 * x$est, 100 * (x$est - 1.96 * x$se), 100 * (x$est + 1.96 * x$se),
      "effect on P(stop), pp", "Absolute effect, 95% CI (grey line: main spec, g = 20)")
panel(100 * x$rel, 100 * (x$est - 1.96 * x$se) / x$base, 100 * (x$est + 1.96 * x$se) / x$base,
      "effect relative to base stop rate, %", "Relative effect (est / counterfactual base)")
legend("right", inset = 0.02, c("cross up", "cross down", labs), col = c(cols, ink2, ink2),
       lwd = c(2, 2, NA, NA), pch = c(NA, NA, pchs), bty = "n", cex = 0.75, text.col = ink)
dev.off()
