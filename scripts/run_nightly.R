#!/usr/bin/env Rscript
## =============================================================================
## NBA Nightly Automated Pipeline
## =============================================================================
## Designed for CRON/scheduled execution. Unlike run_day.R (interactive,
## single-date analysis with browser auto-open), this script:
##
##   1. Force-refreshes all cached data (logs, injuries, prop lines)
##   2. Runs data quality validation before simulation
##   3. Writes structured logs to a file (not just console)
##   4. Supports individual pipeline stages for debugging
##   5. Runs data freshness monitoring and alerts
##   6. Never opens a browser (non-interactive by design)
##
## Usage:
##   Rscript scripts/run_nightly.R                          # Today, full run
##   Rscript scripts/run_nightly.R --date=<YYYY-MM-DD>      # Specific date
##   Rscript scripts/run_nightly.R --stage=ingest           # Data ingest only
##   Rscript scripts/run_nightly.R --stage=validate         # Check data freshness
##   Rscript scripts/run_nightly.R --force-refresh          # Force cache bypass
##   Rscript scripts/run_nightly.R --quiet                  # Suppress console
## Env:
##   NIGHTLY_KEEP_HISTORY=TRUE to keep date-stamped nightly output folders
##
## For interactive analysis, use: Rscript run_day.R [date]
## =============================================================================

## Parse command-line arguments
args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}

run_date      <- as.Date(parse_arg("date", format(Sys.Date(), "%Y-%m-%d")))
stage         <- parse_arg("stage", "all")
verbose       <- !("--quiet" %in% args)
force_refresh <- ("--force-refresh" %in% args) || (stage == "ingest")
keep_history  <- tolower(Sys.getenv("NIGHTLY_KEEP_HISTORY", unset = "false")) %in% c("1", "true", "yes")

## Set working directory to project root
if (file.exists("config.R")) {
  # Already in project root
} else if (file.exists("../config.R")) {
  setwd("..")
}

## Source configuration and modules
source("config.R")
source("NBAsimulation.R")
source("NBAmarket.R")

## Set up file-based logging (always write to log file in nightly mode)
run_output_dir <- if (isTRUE(keep_history)) {
  file.path(OUTPUT_DIR, format(run_date, "%Y-%m-%d"))
} else {
  file.path(OUTPUT_DIR, "nightly_latest")
}
dir.create(run_output_dir, showWarnings = FALSE, recursive = TRUE)
if (exists("set_log_file", mode = "function")) {
  set_log_file(file.path(run_output_dir, "nightly_run.log"))
}

log_info("=== NBA Nightly Automated Run: %s ===", run_date)
log_info("Stage: %s | Force refresh: %s", stage, force_refresh)
log_info("Simulation count: %d", SIMULATION_COUNT)
run_start <- proc.time()

## Save session info for reproducibility
writeLines(capture.output(sessionInfo()),
           file.path(run_output_dir, "session_info.txt"))

## Save config snapshot
config_vars <- ls(pattern = "^[A-Z]", envir = .GlobalEnv)
config_list <- mget(config_vars, envir = .GlobalEnv)
saveRDS(config_list, file.path(run_output_dir, "config_snapshot.rds"))

## =============================================================================
## STAGE: DATA VALIDATION
## =============================================================================

run_data_validation <- function() {
  log_info("--- Data Validation Stage ---")
  cache_dir <- file.path("data", "cache")
  if (!dir.exists(cache_dir)) {
    log_warn("Cache directory does not exist: %s", cache_dir)
    return(invisible(NULL))
  }

  issues <- 0
  for (f in list.files(cache_dir, pattern = "\\.rds$", full.names = TRUE)) {
    age_hours <- as.numeric(difftime(Sys.time(), file.mtime(f), units = "hours"))
    status <- if (age_hours > FRESHNESS_LOGS_HOURS) "STALE" else "OK"
    log_info("  %s: %.1f hours old [%s]", basename(f), age_hours, status)
    if (status == "STALE") issues <- issues + 1
  }

  if (issues > 0) {
    log_warn("Found %d stale cache files. Use --force-refresh to update.", issues)
  } else {
    log_info("All cache files are fresh")
  }

  ## Check for required directories
  required_dirs <- c("data/cache", "output", "calibration/calibration_models")
  for (d in required_dirs) {
    if (!dir.exists(d)) {
      log_warn("Missing directory: %s (will be created on first run)", d)
      dir.create(d, showWarnings = FALSE, recursive = TRUE)
    }
  }

  invisible(issues)
}

## =============================================================================
## STAGE: DATA INGEST
## =============================================================================

run_data_ingest <- function() {
  log_info("--- Data Ingest Stage (force_refresh=%s) ---", force_refresh)
  season <- nba_season_from_date(run_date)
  season_start <- as.Date(sprintf("%d-10-01", season - 1))

  logs <- safe_load_player_logs(season_start, run_date - 1,
                                force_refresh = force_refresh)
  injuries <- safe_load_injuries(run_date, force_refresh = force_refresh)
  lines <- safe_load_lines(run_date, force_refresh = force_refresh)

  log_info("Ingest complete: %d logs, %d injuries, %d prop lines",
           nrow(logs), nrow(injuries), nrow(lines))

  list(logs = logs, injuries = injuries, lines = lines)
}

## =============================================================================
## STAGE: FULL PIPELINE
## =============================================================================

run_full_pipeline <- function() {
  log_info("--- Full Pipeline Stage ---")

  ## Run validation first
  run_data_validation()

  ## Run simulation with force_refresh
  results <- score_games_today(date = run_date, n_sim = SIMULATION_COUNT,
                               force_refresh = force_refresh)

  if (length(results$results) == 0) {
    log_warn("No games or no results produced for %s", run_date)
    return(invisible(results))
  }

  ## Generate latest report (single overwrite artifact)
  render_nba_latest_html(results, run_date = run_date, output_path = file.path(OUTPUT_DIR, "nba_latest.html"))

  ## Save detailed results
  if (SAVE_DETAILED_RESULTS) {
    saveRDS(results, file.path(run_output_dir, "full_results.rds"))
  }

  ## Summary stats
  total_props <- sum(vapply(results$results, function(g) {
    if (!is.null(g$prop_probs)) nrow(g$prop_probs) else 0L
  }, integer(1)))
  pos_ev <- sum(vapply(results$results, function(g) {
    if (!is.null(g$prop_probs)) {
      sum(g$prop_probs$ev_over > 0, na.rm = TRUE) +
        sum(g$prop_probs$ev_under > 0, na.rm = TRUE)
    } else 0L
  }, integer(1)))

  log_info("Games simulated:  %d", length(results$results))
  log_info("Total props:      %d", total_props)
  log_info("Positive EV:      %d", pos_ev)

  ## Monitoring alerts
  if (exists("ENABLE_MONITORING") && isTRUE(ENABLE_MONITORING)) {
    log_info("--- Monitoring Checks ---")
    if (pos_ev == 0 && total_props > 10) {
      log_warn("ALERT: Zero positive EV props with %d props analyzed", total_props)
    }
  }

  invisible(results)
}

## =============================================================================
## DISPATCH
## =============================================================================

tryCatch({
  if (stage %in% c("all", "run")) {
    run_full_pipeline()
  } else if (stage == "ingest") {
    run_data_ingest()
  } else if (stage == "validate") {
    run_data_validation()
  } else {
    log_warn("Unknown stage: '%s'. Options: all, run, ingest, validate", stage)
  }

  elapsed <- (proc.time() - run_start)["elapsed"]
  log_info("=== Nightly run complete in %.1f seconds ===", elapsed)

}, error = function(e) {
  log_error("FATAL: Nightly run failed: %s", conditionMessage(e))
  ## Write error to a dedicated file for monitoring systems
  error_file <- file.path(run_output_dir, "NIGHTLY_ERROR.txt")
  writeLines(c(
    paste("Timestamp:", Sys.time()),
    paste("Date:", run_date),
    paste("Stage:", stage),
    paste("Error:", conditionMessage(e)),
    "",
    "Traceback:",
    capture.output(traceback())
  ), error_file)
  quit(status = 1)
})
