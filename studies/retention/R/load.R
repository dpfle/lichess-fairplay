# WRANGLE (helper). Read the analysis tables written by 01_wrangle.R.
load_ret_tables <- function(out_dir) {
  suppressPackageStartupMessages({ library(DBI); library(duckdb) })
  con <- dbConnect(duckdb(), file.path(out_dir, "retention.duckdb"), read_only = TRUE)
  on.exit(dbDisconnect(con, shutdown = TRUE))
  get <- function(t) as.data.frame(dbGetQuery(con, paste("SELECT * FROM", t)))
  list(acc = get("ret_accounts"), land = get("ret_landmark"), mirror = get("ret_mirror"),
       games = get("ret_games"), flow = get("ret_flow"))
}
