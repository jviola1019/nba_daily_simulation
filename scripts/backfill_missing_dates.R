#!/usr/bin/env Rscript
## =============================================================================
## Sprint 13b — Backfill driver
## =============================================================================
## Reads the newest `audit/cache_integrity_<date>.csv` (produced by
## `scripts/audit_cache_integrity.R`), identifies every game day flagged
## `needs_backfill=TRUE`, and tries to recover real prop lines via
## `backfill_historical_prop_lines()`. Snapshots are rebuilt per date via
## a `run_day.R <date>` subprocess.
##
## Hard rule: no synthetic data. If a source returns zero rows for a date,
## it is logged and skipped — never fabricated.
##
## Usage:
##   Rscript scripts/backfill_missing_dates.R
##   Rscript scripts/backfill_missing_dates.R --csv=audit/cache_integrity_2026-04-19.csv
##   Rscript scripts/backfill_missing_dates.R --skip-snapshot   # props-only
##   Rscript scripts/backfill_missing_dates.R --dry-run
##
## Outputs:
##   run_logs/sprint13_audits/backfill_props_result.csv
##   run_logs/sprint13_audits/backfill_snapshot_result.csv
##   run_logs/sprint13_audits/injury_backfill_skipped.csv
##
## Exit codes:
##   0 — backfill completed (per-row status in the CSVs).
##   1 — unrecoverable error (bad CSV, missing helpers).
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tibble)
}))

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}
has_flag <- function(flag) paste0("--", flag) %in% args

## Locate project root -------------------------------------------------------
if (!file.exists("config.R") && file.exists("../config.R")) setwd("..")
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

log_dir <- file.path("run_logs", "sprint13_audits")
dir.create(log_dir, showWarnings = FALSE, recursive = TRUE)

## Source helpers -------------------------------------------------------------
suppressWarnings(source("config.R"))
suppressWarnings(source("R/prop_odds_api.R"))

## Resolve cache-integrity CSV -----------------------------------------------
csv_path <- parse_arg("csv")
if (is.null(csv_path)) {
  candidates <- list.files("audit", pattern = "^cache_integrity_\\d{4}-\\d{2}-\\d{2}\\.csv$",
                           full.names = TRUE)
  if (length(candidates) == 0L) {
    stop("No audit/cache_integrity_<date>.csv found. ",
         "Run scripts/audit_cache_integrity.R first.")
  }
  csv_path <- candidates[which.max(file.info(candidates)$mtime)]
}
if (!file.exists(csv_path)) stop("CSV not found: ", csv_path)

cat(sprintf("[backfill] source = %s\n", csv_path))
ci <- suppressMessages(read_csv(csv_path, show_col_types = FALSE))
if (!"needs_backfill" %in% names(ci)) stop("CSV missing needs_backfill column.")

targets <- ci %>%
  filter(is_game_day %in% c(TRUE, "TRUE"),
         needs_backfill %in% c(TRUE, "TRUE")) %>%
  mutate(date = as.Date(date))

if (nrow(targets) == 0L) {
  cat("[backfill] nothing to do — all game days already complete.\n")
  quit(status = 0L)
}

cat(sprintf("[backfill] %d target dates (%s .. %s)\n",
            nrow(targets), min(targets$date), max(targets$date)))

dry_run <- has_flag("dry-run")
skip_snapshot <- has_flag("skip-snapshot")

## Phase 2a — prop line backfill ---------------------------------------------
prop_targets <- targets %>% filter(ok_props %in% c(FALSE, "FALSE"))
prop_results <- tibble()
if (nrow(prop_targets) > 0L && !dry_run) {
  cat(sprintf("\n[backfill.props] %d dates need prop lines\n", nrow(prop_targets)))
  if (!exists("backfill_historical_prop_lines", mode = "function")) {
    stop("backfill_historical_prop_lines() not found — cannot backfill props.")
  }
  ## Call on the contiguous range; the function short-circuits dates that
  ## already have real cached data, so we can safely pass the full span.
  prop_results <- tryCatch(
    backfill_historical_prop_lines(min(prop_targets$date),
                                   max(prop_targets$date)),
    error = function(e) {
      message("[backfill.props] fatal: ", conditionMessage(e))
      tibble()
    }
  )
  if (nrow(prop_results) > 0L) {
    readr::write_csv(prop_results,
                     file.path(log_dir, "backfill_props_result.csv"))
    real_new <- sum(prop_results$status == "wrote_real", na.rm = TRUE)
    kept <- sum(prop_results$status == "kept_existing_real", na.rm = TRUE)
    nodata <- sum(prop_results$status == "no_data", na.rm = TRUE)
    cat(sprintf("[backfill.props] wrote_real=%d kept=%d no_data=%d\n",
                real_new, kept, nodata))
  }
} else if (nrow(prop_targets) == 0L) {
  cat("[backfill.props] no dates need prop lines.\n")
}

## Phase 2b — injury backfill (unrecoverable, documented) --------------------
inj_targets <- targets %>% filter(ok_injuries %in% c(FALSE, "FALSE"))
inj_skipped <- inj_targets %>%
  transmute(
    date = date,
    reason = "sleeper_history_not_available",
    note = "Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source."
  )
readr::write_csv(inj_skipped, file.path(log_dir, "injury_backfill_skipped.csv"))
if (nrow(inj_skipped) > 0L) {
  cat(sprintf("[backfill.injuries] %d dates unrecoverable (logged to %s)\n",
              nrow(inj_skipped),
              file.path(log_dir, "injury_backfill_skipped.csv")))
}

## Phase 2c — snapshot rebuild -----------------------------------------------
snap_results <- tibble()
if (!skip_snapshot && !dry_run) {
  ## Rebuild only dates that either (a) now have fresh props, or (b) were
  ## originally missing a snapshot and we can try with whatever data exists.
  snap_targets <- targets %>% filter(ok_snapshot %in% c(FALSE, "FALSE"))
  if (nrow(snap_targets) > 0L) {
    cat(sprintf("\n[backfill.snapshots] rebuilding %d dates via run_day.R\n",
                nrow(snap_targets)))
    rd_rows <- list()
    r_bin <- file.path(R.home("bin"), "Rscript")
    for (i in seq_len(nrow(snap_targets))) {
      d <- as.character(snap_targets$date[i])
      cat(sprintf("  [%d/%d] %s ... ", i, nrow(snap_targets), d))
      t0 <- Sys.time()
      res <- tryCatch(
        system2(r_bin, args = c("run_day.R", d),
                stdout = TRUE, stderr = TRUE),
        error = function(e) {
          attr(e, "status") <- -1L
          list(status = -1L, message = conditionMessage(e))
        }
      )
      elapsed <- as.numeric(Sys.time() - t0, units = "secs")
      exit_code <- attr(res, "status") %||% 0L
      cat(sprintf("exit=%s elapsed=%.1fs\n", exit_code, elapsed))
      snap_file <- file.path("data", "snapshots",
                             sprintf("simulation_results_%s.rds", d))
      rd_rows[[i]] <- tibble(
        date = d,
        exit_code = as.integer(exit_code),
        elapsed_sec = round(elapsed, 1),
        snapshot_written = file.exists(snap_file)
      )
    }
    snap_results <- bind_rows(rd_rows)
    readr::write_csv(snap_results,
                     file.path(log_dir, "backfill_snapshot_result.csv"))
  }
}

cat("\n[backfill] done. Artefacts in ", log_dir, "\n", sep = "")
