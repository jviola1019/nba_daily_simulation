#!/usr/bin/env Rscript
## =============================================================================
## Sprint 13b — Backtest archive rebuild driver
## =============================================================================
## Thin wrapper around R/backtest_archive.R::build_backtest_csv_from_snapshots()
## so the pipeline's canonical walk-forward CSV can be regenerated after a
## Phase 2 backfill without launching run_day.R. Prints the produced file
## and exits non-zero if no rows were resolved (useful as a CI gate).
##
## Usage:
##   Rscript scripts/rebuild_backtest_archive.R
##   Rscript scripts/rebuild_backtest_archive.R --start=2026-01-04 --end=2026-04-19
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
}))

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}

## Locate project root
if (!file.exists("config.R") && file.exists("../config.R")) setwd("..")
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

## Source production modules directly. Do NOT source tests/testthat/setup.R
## here: it sandboxes OUTPUT_DIR / SEASON_BACKTEST_RESULTS_DIR / NBA_CACHE_DIR
## to a tempdir for test isolation, which would write the rebuilt archive
## into Rtmp/* instead of backtest/results/.
options(nba_sim.show_config = FALSE)
source("config.R")
## Source production modules directly in the global env. A previous tryCatch
## wrapper caused source() to evaluate in the wrapper function's local env
## under some R versions, which silently stripped function bindings like
## .bt_resolve_actuals and made the resolver return zero matches.
for (f in c("R/nba_utils.R", "R/eval_utils.R",
            "R/historical_logs.R", "R/feature_engineering.R",
            "R/calibration.R", "R/gating_calibration.R",
            "R/backtest_integrity.R", "R/backtest_archive.R")) {
  if (file.exists(f)) source(f)
}
## NBAsimulation.R defines safe_load_player_logs() which the resolver needs
## to load actual player-game stats. Without this, resolved==0.
if (file.exists("NBAsimulation.R")) source("NBAsimulation.R")

start_date <- parse_arg("start")
end_date <- parse_arg("end", format(Sys.Date() - 1L, "%Y-%m-%d"))

cat(sprintf("[rebuild_backtest] start=%s end=%s\n",
            start_date %||% "(auto)", end_date))

t0 <- Sys.time()
meta <- build_backtest_csv_from_snapshots(
  start_date = start_date,
  end_date = end_date
)
elapsed <- round(as.numeric(Sys.time() - t0, units = "secs"), 1)

cat(sprintf("[rebuild_backtest] file=%s\n", meta$file))
cat(sprintf("[rebuild_backtest] rows=%d  resolved=%d  resolved_non_push=%d\n",
            meta$rows, meta$resolved_rows, meta$resolved_non_push))
cat(sprintf("[rebuild_backtest] accuracy=%.4f span=%d days  elapsed=%.1fs\n",
            meta$accuracy %||% NA_real_, meta$resolved_span_days, elapsed))

if (is.na(meta$file) || !isTRUE(file.exists(meta$file))) {
  cat("[rebuild_backtest] ERROR — no CSV written.\n")
  quit(status = 1L)
}
if (meta$resolved_rows == 0L) {
  cat("[rebuild_backtest] WARNING — file written but zero resolved rows.\n")
  quit(status = 2L)
}

quit(status = 0L)
