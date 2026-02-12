#!/usr/bin/env Rscript
# =============================================================================
# NBA Daily Player Prop Analysis Runner
# =============================================================================
#
# Usage:
#   Rscript run_day.R                # Today's games
#   Rscript run_day.R 2026-02-11     # Specific date
#
# Output:
#   HTML report in output/YYYY-MM-DD/
#   Audit artifacts in artifacts/
#   Run context in run_logs/
#
# =============================================================================

# Parse command line arguments
args <- commandArgs(trailingOnly = TRUE)

if (length(args) >= 1) {
  run_date <- tryCatch(as.Date(args[1]), error = function(e) {
    stop(sprintf("Invalid date '%s'. Use YYYY-MM-DD format.", args[1]))
  })
  if (is.na(run_date)) stop(sprintf("Invalid date '%s'. Use YYYY-MM-DD format.", args[1]))
} else {
  run_date <- Sys.Date()
}

# Source configuration
source("config.R")

# Print run info
cat("\n")
cat("=================================================================\n")
cat("  NBA PLAYER PROP ANALYSIS\n")
cat("=================================================================\n")
cat(sprintf("  Date:        %s\n", run_date))
cat(sprintf("  Simulations: %s\n", format(SIMULATION_COUNT, big.mark = ",")))
cat(sprintf("  Seed:        %d\n", SEED))
cat(sprintf("  Calibration: %s\n", CALIBRATION_METHOD))
cat(sprintf("  Shrinkage:   %.0f%% market weight\n", SHRINKAGE * 100))
cat(sprintf("  Odds API:    %s\n", if (nzchar(ODDS_API_KEY)) "configured" else "NOT SET"))
cat(sprintf("  hoopR:       %s\n", if (requireNamespace("hoopR", quietly = TRUE)) "installed" else "not installed (market-anchored mode)"))
cat("=================================================================\n\n")

# Check for required packages
required_pkgs <- c("dplyr", "tidyr", "purrr", "tibble", "lubridate",
                   "MASS", "mvtnorm", "gt")
missing_pkgs <- required_pkgs[!sapply(required_pkgs, requireNamespace, quietly = TRUE)]

if (length(missing_pkgs) > 0) {
  cat("Installing missing packages:", paste(missing_pkgs, collapse = ", "), "\n")
  install.packages(missing_pkgs, repos = "https://cloud.r-project.org")
}

# Source simulation and market modules
message("Sourcing simulation engine...")
source("NBAsimulation.R")

message("Sourcing market module...")
source("NBAmarket.R")

# =============================================================================
# RUN SIMULATION
# =============================================================================

run_start <- proc.time()

tryCatch({
  cat("\n")
  cat("=================================================================\n")
  cat("  RUNNING SIMULATION\n")
  cat("=================================================================\n")

  results <- score_games_today(date = run_date, n_sim = SIMULATION_COUNT)
  n_games <- length(results$results)

  # Count total props and positive EV (safe for 0 games)
  total_props <- sum(vapply(results$results, function(g) {
    if (!is.null(g$prop_probs)) nrow(g$prop_probs) else 0L
  }, integer(1)))

  pos_ev <- sum(vapply(results$results, function(g) {
    if (!is.null(g$prop_probs)) {
      sum(g$prop_probs$ev_over > 0, na.rm = TRUE) +
        sum(g$prop_probs$ev_under > 0, na.rm = TRUE)
    } else 0L
  }, integer(1)))

  if (n_games == 0) {
    message("No games scheduled or no results produced for ", run_date)
  } else {
    cat(sprintf("  Simulated %d game(s)\n", n_games))
    cat(sprintf("  Total props analyzed: %d\n", total_props))
    cat(sprintf("  Positive EV props:    %d\n", pos_ev))
  }

  # ===========================================================================
  # GENERATE HTML REPORT
  # ===========================================================================

  report_dir <- file.path(OUTPUT_DIR, format(run_date, "%Y-%m-%d"))
  dir.create(report_dir, showWarnings = FALSE, recursive = TRUE)
  html_path <- NULL

  if (n_games > 0) {
    cat("\n  Generating HTML report...\n")
    report_result <- tryCatch({
      generate_prop_report(results, output_dir = report_dir, date = run_date)
    }, error = function(e) {
      message(sprintf("  Report generation failed: %s", conditionMessage(e)))
      NULL
    })

    if (!is.null(report_result)) {
      html_path <- report_result$full
      cat(sprintf("  Report saved: %s\n", html_path))
    }
  }

  # ===========================================================================
  # SAVE DETAILED RESULTS
  # ===========================================================================

  if (SAVE_DETAILED_RESULTS && n_games > 0) {
    saveRDS(results, file.path(report_dir, "full_results.rds"))
  }

  # Save session info for reproducibility
  writeLines(capture.output(sessionInfo()),
             file.path(report_dir, "session_info.txt"))

  # Save config snapshot
  config_vars <- ls(pattern = "^[A-Z]", envir = .GlobalEnv)
  config_list <- mget(config_vars, envir = .GlobalEnv)
  saveRDS(config_list, file.path(report_dir, "config_snapshot.rds"))

  # ===========================================================================
  # EXPORT AUDIT ARTIFACTS
  # ===========================================================================

  tryCatch({
    artifact_dir <- file.path(getwd(), "artifacts")
    dir.create(artifact_dir, showWarnings = FALSE, recursive = TRUE)

    if (!is.null(html_path) && file.exists(html_path)) {
      file.copy(html_path, file.path(artifact_dir, "baseline_report.html"),
                overwrite = TRUE)
    }

    # Export props CSV
    all_props <- do.call(rbind, lapply(results$results, function(g) {
      if (!is.null(g$prop_probs) && nrow(g$prop_probs) > 0) {
        pp <- g$prop_probs
        pp$game_id <- g$game_id
        pp$matchup <- paste(g$away_team, "@", g$home_team)
        # Flatten any list columns
        list_cols <- vapply(pp, is.list, logical(1))
        if (any(list_cols)) {
          pp[list_cols] <- lapply(pp[list_cols], function(col) {
            vapply(col, function(v) {
              if (is.null(v) || length(v) == 0) return(NA_character_)
              paste(unlist(v), collapse = ";")
            }, character(1))
          })
        }
        pp
      }
    }))
    if (!is.null(all_props) && nrow(all_props) > 0) {
      utils::write.csv(all_props, file.path(artifact_dir, "baseline_props.csv"),
                       row.names = FALSE)
    }

    # Run log
    log_dir <- file.path(getwd(), "run_logs")
    dir.create(log_dir, showWarnings = FALSE, recursive = TRUE)
    timestamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
    elapsed <- (proc.time() - run_start)["elapsed"]
    log_lines <- c(
      sprintf("timestamp=%s", timestamp),
      sprintf("date=%s", run_date),
      sprintf("games=%d", n_games),
      sprintf("total_props=%d", total_props),
      sprintf("positive_ev=%d", pos_ev),
      sprintf("simulations=%s", format(SIMULATION_COUNT, big.mark = ",")),
      sprintf("elapsed_sec=%.1f", elapsed)
    )
    writeLines(log_lines, file.path(log_dir, sprintf("audit_context_%s.txt", timestamp)))
  }, error = function(e) {
    message(sprintf("Audit artifact export failed: %s", conditionMessage(e)))
  })

  # ===========================================================================
  # AUTO-OPEN BROWSER
  # ===========================================================================

  if (!is.null(html_path) && file.exists(html_path) && interactive()) {
    tryCatch(utils::browseURL(html_path), error = function(e) NULL)
  }

  # ===========================================================================
  # SUMMARY
  # ===========================================================================

  elapsed <- (proc.time() - run_start)["elapsed"]

  cat("\n")
  cat("=================================================================\n")
  cat("  ANALYSIS COMPLETE\n")
  cat("=================================================================\n")
  cat(sprintf("  Date:            %s\n", run_date))
  cat(sprintf("  Games simulated: %d\n", n_games))
  cat(sprintf("  Props analyzed:  %d\n", total_props))
  cat(sprintf("  Positive EV:     %d\n", pos_ev))
  cat(sprintf("  Elapsed time:    %.1f seconds\n", elapsed))
  if (!is.null(html_path)) {
    cat(sprintf("  Report:          %s\n", html_path))
  }
  cat("=================================================================\n")

}, error = function(e) {
  cat("\n")
  cat("=================================================================\n")
  cat("  ERROR DURING ANALYSIS\n")
  cat("=================================================================\n")
  cat(sprintf("  %s\n", conditionMessage(e)))
  cat("=================================================================\n")
  quit(status = 1)
})

cat("\nDone.\n")
