# DESCRIBE + INFER (test helper). Helper for tests/test_end_to_end.py: runs the DESCRIBE and INFER runners on CSV copies of the
# wrangled tables (the cloud test machine has no R duckdb package). Not for real data.
args <- commandArgs(TRUE); d <- args[1]
suppressPackageStartupMessages(library(readr))
source("studies/retention/R/retention_lib.R")
source("studies/retention/R/retention_run.R")
rd <- function(t) as.data.frame(read_csv(file.path(d, paste0(t, ".csv")), show_col_types = FALSE, guess_max = 1e5))
acc <- rd("ret_accounts"); land <- rd("ret_landmark"); mir <- rd("ret_mirror"); games <- rd("ret_games")
s <- make_sets(acc, land, mir, games, K = 10, landmark_days = 14)
cat("sets: B", nrow(s$acc), "P", nrow(s$P), "L", nrow(s$L), "G", nrow(s$G), "\n")
of <- describe_outcome_free(s)
res <- infer_all(s)
tmp <- tempfile(fileext = ".md")
write_md_tables(c(of, list(estimates = res$estimates), res$tables), tmp, "e2e")
spec_curve_png(res$estimates, tempfile(fileext = ".png"), "PRIMARY|^S[0-9]", "beta")
print(res$estimates[, c("analysis", "term", "estimate", "se", "n")])
stopifnot("PRIMARY" %in% res$estimates$analysis)
cat("E2E OK\n")
