#!/usr/bin/env Rscript
# Stage: DESCRIBE. Sensitivity of the round-number estimate to the stop definition.
#
#   Rscript studies/round_numbers/gap_sensitivity.R <prep.csv> <out.csv> [label]
#
# A row counts as a "stop" when the player's next game starts more than (est_dur + g) after
# this game's start, est_dur = 2 * (base + 40 * increment). The main spec uses g = 20 min.
# This script re-estimates theta_0 (up and down) over a grid of g from 0 to 24 h, plus a
# second family that ignores est_dur (next game more than G after this game's start).
#
# Two samples:
#   common24h: every g uses the same rows (follow-up observed for est_dur + 24 h), so the
#              estimates differ only through the stop definition;
#   own:       each g keeps every row whose own window est_dur + g is observed (larger samples).
# For each g it also runs the estimator at 12 placebo offsets (26, 30, ..., 74 without 50),
# so every estimate comes with its own placebo SD.
#
# SPEC and att() are taken from analysis.R itself (parsed, not copied), so the estimator is
# exactly the one in the main analysis.

suppressPackageStartupMessages(library(data.table))
args  <- commandArgs(trailingOnly = TRUE)
csv   <- args[1]; out <- args[2]
label <- if (length(args) >= 3) args[3] else basename(csv)

here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))))
for (e in parse(file.path(here, "analysis.R"))) {
  if (is.call(e) && identical(e[[1]], as.name("<-")) &&
      is.name(e[[2]]) && as.character(e[[2]]) %in% c("SPEC", "att")) eval(e, globalenv())
}

d0 <- fread(csv, colClasses = list(character = "pid"))
d0[, pid := as.integer(factor(pid))]
d0 <- d0[kind %in% SPEC$kinds & abs(diff) <= SPEC$max_abs_diff & diff != 0L &
         !(pre >= SPEC$drop_pre[1] & pre <= SPEC$drop_pre[2])]
d0[, post := pre + diff]

g_min   <- c(0, 5, 10, 20, 30, 60, 120, 360, 720, 1440)  # minutes added to est_dur
G_raw   <- c(30, 60, 120, 360, 720, 1440)                # raw gap, no est_dur
plac_o  <- setdiff(seq(26L, 74L, by = 4L), 50L)
max_win <- 1440 * 60                                      # common sample: 24 h observed

one <- function(x, family, g, sample) {
  thr <- if (family == "est_dur + g") x$est_dur + g * 60 else rep(g * 60, nrow(x))
  x[, stop := as.integer(is.na(gap_s) | gap_s > thr)]
  r <- rbind(att(x, 0L, "up"), att(x, 0L, "down"))
  if (is.null(r) || nrow(r) < 2) return(NULL)   # too few rows (e.g. a short dev slice)
  pu <- rbindlist(lapply(plac_o, function(o) att(x, o, "up")))$est
  pd <- rbindlist(lapply(plac_o, function(o) att(x, o, "down")))$est
  r[, `:=`(family = family, g_min = g, sample = sample, mean_stop = mean(x$stop),
           placebo_sd = c(sd(pu), sd(pd)), placebo_mean = c(mean(pu), mean(pd)))]
  r[, z_placebo := (est - placebo_mean) / placebo_sd]
  cat(sprintf("%-12s %-6s g=%4g  up %+.2f (%.2f) z=%5.1f | down %+.2f (%.2f) z=%5.1f  stop=%.3f\n",
              family, sample, g, 100 * r$est[1], 100 * r$se[1], r$z_placebo[1],
              100 * r$est[2], 100 * r$se[2], r$z_placebo[2], mean(x$stop)))
  r
}

common <- d0[to_end_s > est_dur + max_win + 600L]
res <- rbindlist(c(
  lapply(g_min, function(g) one(copy(common), "est_dur + g", g, "common24h")),
  lapply(g_min, function(g) one(copy(d0[to_end_s > est_dur + g * 60 + 600]), "est_dur + g", g, "own")),
  lapply(G_raw, function(g) one(copy(common), "raw gap G", g, "common24h"))))
res[, label := label]
fwrite(res, out)
