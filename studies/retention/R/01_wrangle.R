# WRANGLE. Study 2 (retention): build the analysis tables (plan §3, §4, §7, §8.1).
#   Rscript studies/retention/R/01_wrangle.R
# Reads the Study 1 database (read-only) and the stage-1 game Parquet; writes
# <out_dir>/retention.duckdb, one Parquet per table and manifest_wrangle.json.
# Outcome columns are computed here but not summarised (plan §11). Needs DBI, duckdb, jsonlite.
suppressPackageStartupMessages({ library(DBI); library(duckdb); library(jsonlite) })
source("studies/retention/R/config.R")

# ---- months present, contiguity, completeness, tau (plan §3.3)
mdirs <- sort(list.files(cfg$games_root, pattern = "^month=\\d{4}-\\d{2}$"))
months <- sub("month=", "", mdirs)
if (!length(months)) stop("no month=YYYY-MM folders under ", cfg$games_root)
seq_m <- format(seq(as.Date(paste0(months[1], "-01")), as.Date(paste0(tail(months, 1), "-01")), by = "month"), "%Y-%m")
if (!identical(seq_m, months)) stop("months are not contiguous: missing ", paste(setdiff(seq_m, months), collapse = ", "))
manifests <- lapply(months, function(m) {
  f <- file.path(cfg$games_root, paste0("month=", m), "manifest.json")
  if (!file.exists(f)) return(list(month = m, manifest = FALSE))
  j <- fromJSON(f)
  list(month = m, manifest = TRUE, complete_file = j$source$complete_file,
       sha256_verified = j$source$sha256_verified, sha256 = j$source$sha256_published, rows = j$rows)
})
bad <- Filter(function(x) !isTRUE(x$complete_file) || !isTRUE(x$sha256_verified), manifests)
if (length(bad)) warning("months not complete or hash not verified: ", paste(sapply(bad, `[[`, "month"), collapse = ", "))
last <- as.Date(paste0(tail(months, 1), "-01"))
tau <- format(seq(last, by = "month", length.out = 2)[2], "%Y-%m-%d 00:00:00")
message("follow-up ends tau = ", tau)

# ---- run the SQL
dir.create(cfg$out_dir, recursive = TRUE, showWarnings = FALSE)
dbfile <- file.path(cfg$out_dir, "retention.duckdb")
con <- dbConnect(duckdb(), dbfile)
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)
dir.create(cfg$temp_dir, recursive = TRUE, showWarnings = FALSE)
dbExecute(con, sprintf("SET memory_limit = '%s'", cfg$duckdb_memory_limit))
dbExecute(con, sprintf("SET threads = %d", as.integer(cfg$duckdb_threads)))
dbExecute(con, sprintf("SET temp_directory = '%s'", cfg$temp_dir))
dbExecute(con, sprintf("ATTACH '%s' AS s1 (READ_ONLY)", cfg$study1_db))

sql <- paste(readLines("studies/retention/sql/wrangle.sql"), collapse = "\n")
subs <- list(games_glob = file.path(cfg$games_root, "month=*", "games.parquet"), tau = tau, K = cfg$K,
             landmark_days = cfg$landmark_days_max, mirror_N = cfg$mirror_N, mirror_days = cfg$mirror_days,
             jmax = cfg$jmax)
for (k in names(subs)) sql <- gsub(paste0("${", k, "}"), subs[[k]], sql, fixed = TRUE)
stopifnot(!grepl("${", sql, fixed = TRUE))
sql <- gsub("--[^\n]*", "", sql)                       # comments contain no SQL
stmts <- trimws(strsplit(sql, ";\\s*\n")[[1]]); stmts <- stmts[nzchar(stmts)]
t0 <- Sys.time()
for (s in stmts) { message("  ", substr(gsub("\\s+", " ", s), 1, 70)); dbExecute(con, s) }

tables <- c("ret_accounts", "ret_landmark", "ret_mirror", "ret_games", "ret_flow")
for (t in tables) dbExecute(con, sprintf("COPY %s TO '%s' (FORMAT parquet)", t, file.path(cfg$out_dir, paste0(t, ".parquet"))))
flow <- dbGetQuery(con, "SELECT * FROM ret_flow")
print(flow)

git <- function(...) tryCatch(system2("git", c(...), stdout = TRUE, stderr = FALSE), error = function(e) NA)
man <- list(stage = "retention-wrangle", run_utc = format(Sys.time(), tz = "UTC", usetz = TRUE),
            elapsed_s = as.numeric(difftime(Sys.time(), t0, units = "secs")), tau = tau, config = cfg,
            months = manifests, git_commit = git("rev-parse", "HEAD"),
            git_dirty = length(git("status", "--porcelain", "studies/retention")) > 0,
            study1_db_sha256 = tryCatch(strsplit(system2("sha256sum", cfg$study1_db, stdout = TRUE), " ")[[1]][1],
                                        error = function(e) NA),
            rows = setNames(lapply(tables, function(t) dbGetQuery(con, paste("SELECT count(*) AS n FROM", t))$n), tables),
            flow = flow, R = R.version.string,
            packages = sapply(c("DBI", "duckdb", "jsonlite"), function(p) as.character(packageVersion(p))))
write_json(man, file.path(cfg$out_dir, "manifest_wrangle.json"), auto_unbox = TRUE, pretty = TRUE, digits = NA)
message("wrote ", cfg$out_dir)
