# Stage: DESCRIBE (outcome-free; no ban/ToS/closure field is read)
# describe_retention.R: do new players who are crushed early stop playing?
# Among new rapid-first accounts with >= 5 rated rapid games in the
# calibration sample, the share reaching 10 and 20 games, by points dropped
# in games 1-5 (A5) and by rating after game 5 (a rough skill proxy).
# Descriptive only: A5 and quitting share causes (true strength, interest),
# and closed accounts are missing from the sample (404), so read it as a
# pointer for a retention study, not as an effect.
#
# Usage: Rscript R/describe_retention.R [path/to/sequences.csv]

args <- commandArgs(trailingOnly = TRUE)
here <- if (length(f <- grep("^--file=", commandArgs(FALSE), value = TRUE)))
  dirname(normalizePath(sub("^--file=", "", f))) else "R"
seq_path <- if (length(args) >= 1) args[1] else "../../data/selfreport/sequences.csv"
d <- read.csv(seq_path, colClasses = c(acc = "character"))
ng <- tapply(d$j, d$acc, max)
a5 <- d[d$j <= 5, ]
acc5 <- names(ng)[ng >= 5]
A5 <- tapply(1 - a5$score, a5$acc, sum)[acc5]
R5 <- with(d[d$j == 5, ], setNames(r_pre + diff, acc))[acc5]
x <- data.frame(A5 = A5, R5 = R5, n = as.numeric(ng[acc5]))
x$A5_band <- cut(x$A5, c(-Inf, 1.5, 3.5, Inf), labels = c("0-1.5 dropped", "2-3.5", "4-5"))
x$R5_band <- cut(x$R5, c(-Inf, 1100, 1400, Inf), labels = c("<1100", "1100-1399", ">=1400"), right = FALSE)
agg <- function(g) {
  s <- split(x, g, drop = TRUE)
  do.call(rbind, lapply(names(s), function(k) {
    z <- s[[k]]
    p10 <- mean(z$n >= 10); p20 <- mean(z$n >= 20)
    data.frame(group = k, accounts = nrow(z), reach10 = p10, reach20 = p20,
               reach20_lo = binom.test(sum(z$n >= 20), nrow(z))$conf.int[1],
               reach20_hi = binom.test(sum(z$n >= 20), nrow(z))$conf.int[2])
  }))
}
out <- rbind(cbind(by = "A5", agg(x$A5_band)), cbind(by = "R5", agg(x$R5_band)),
             cbind(by = "A5 within R5", agg(interaction(x$R5_band, x$A5_band, sep = " | "))))
print(out, digits = 3, row.names = FALSE)
fit <- glm(I(n >= 20) ~ A5 + splines::ns(R5, 3), binomial, data = x)
cat(sprintf("\nlogit P(reach 20) ~ A5 + ns(R5, 3): OR per point of A5 = %.2f (95%% Wald %.2f to %.2f), n = %d\n",
            exp(coef(fit)["A5"]), exp(confint.default(fit)["A5", 1]), exp(confint.default(fit)["A5", 2]), nrow(x)))
write.csv(out, file.path(here, "..", "results", "retention_by_A5.csv"), row.names = FALSE)
