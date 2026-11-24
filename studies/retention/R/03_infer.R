# INFER. Study 2 (retention): every model in plan §6-§9, run once, after the plan is tagged.
#   Rscript studies/retention/R/03_infer.R
# Writes <out_dir>/results/: estimates.csv, results.md, spec_curve_beta.png, spec_curve_phi.png,
# sessionInfo.txt, manifest_infer.json.
source("studies/retention/R/config.R")
source("studies/retention/R/retention_lib.R")
source("studies/retention/R/retention_run.R")
source("studies/retention/R/load.R")

tag_sha <- require_prereg_tag()          # stops unless retention-prereg-v1.0 exists (plan §11)
set.seed(20261124)
tb <- load_ret_tables(cfg$out_dir)
s <- make_sets(tb$acc, tb$land, tb$mirror, tb$games, K = cfg$K, landmark_days = cfg$landmark_days)
s1 <- if (nzchar(cfg$study1_status) && file.exists(cfg$study1_status)) read.csv(cfg$study1_status) else NULL
res <- infer_all(s, s1)

od <- file.path(cfg$out_dir, "results"); dir.create(od, showWarnings = FALSE)
write.csv(res$estimates, file.path(od, "estimates.csv"), row.names = FALSE)
write_md_tables(c(list(estimates = res$estimates), res$tables), file.path(od, "results.md"),
                "Study 2 (retention): results (INFER)",
                c(paste("Plan tag", PREREG_TAG, "at", tag_sha, "; run", format(Sys.time(), tz = "UTC", usetz = TRUE)),
                  "beta: pp change in P(active in days 30-60) per 100 points of first-opponent offset. Confirmatory test: H1 beta < 0, one-sided 0.025 (p_one_sided_lt0).",
                  "phi: pp change per extra point dropped in the first K games (landmark; biased toward no harm, plan §7)."))
spec_curve_png(res$estimates, file.path(od, "spec_curve_beta.png"), "PRIMARY|^S[0-9]", "beta variants (pp per 100 pts Z1)")
spec_curve_png(res$estimates, file.path(od, "spec_curve_phi.png"), "L1|L2|S6|S8", "phi variants (pp per point of A)")
writeLines(capture.output(sessionInfo()), file.path(od, "sessionInfo.txt"))
jsonlite::write_json(list(stage = "retention-infer", tag = PREREG_TAG, tag_commit = tag_sha,
                          head = system2("git", c("rev-parse", "HEAD"), stdout = TRUE),
                          n = c(B = nrow(s$acc), P = nrow(s$P), L = nrow(s$L)), seed = 20261124),
                     file.path(od, "manifest_infer.json"), auto_unbox = TRUE, pretty = TRUE)
message("wrote ", od)
