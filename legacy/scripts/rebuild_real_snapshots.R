## ============================================================
## Rebuild ALL simulation snapshots from REAL-only prop cache
## ============================================================
## This script:
## 1. Identifies and removes snapshots built from synthetic data
## 2. Removes old backtest CSVs contaminated with synthetic rows
## 3. Re-runs simulations for all dates with real prop line cache
## 4. Rebuilds backtest CSV from clean real-only snapshots
## ============================================================

options(nba_sim.show_config = FALSE)
cat("=== Snapshot Rebuild from Real Data Only ===\n\n")

## Source all necessary modules (same order as run_day.R)
source("config.R")
cat("Sourcing simulation engine...\n")
source("NBAsimulation.R")
cat("Sourcing market module...\n")
source("NBAmarket.R")

snapshot_dir <- file.path("data", "snapshots")
cache_dir    <- file.path("data", "cache")
backtest_dir <- file.path("backtest", "results")

## Step 1: Identify synthetic snapshots
cat("Step 1: Scanning snapshots for synthetic sources...\n")
snap_files <- list.files(snapshot_dir, pattern = "^simulation_results_.*\\.rds$",
                          full.names = TRUE)
synthetic_snaps <- character()
real_snaps <- character()

for (f in snap_files) {
  obj <- tryCatch(readRDS(f), error = function(e) NULL)
  if (is.null(obj)) next

  has_synth <- FALSE
  if (is.list(obj)) {
    for (g in obj) {
      if (is.list(g) && "prop_probs" %in% names(g)) {
        pp <- g$prop_probs
        if (is.data.frame(pp) && "source" %in% names(pp)) {
          if (any(grepl("synth", tolower(pp$source), fixed = FALSE))) {
            has_synth <- TRUE
            break
          }
        }
      }
    }
  }

  if (has_synth) {
    synthetic_snaps <- c(synthetic_snaps, f)
  } else {
    real_snaps <- c(real_snaps, f)
  }
}

cat("  Synthetic snapshots:", length(synthetic_snaps), "\n")
cat("  Real snapshots:", length(real_snaps), "\n\n")

## Step 2: Delete synthetic snapshots
if (length(synthetic_snaps) > 0) {
  cat("Step 2: Deleting", length(synthetic_snaps), "synthetic snapshots...\n")
  for (f in synthetic_snaps) {
    unlink(f)
    dt <- sub(".*simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(f))
    cat("  Deleted:", dt, "\n")
  }
} else {
  cat("Step 2: No synthetic snapshots to delete.\n")
}

## Step 3: Delete old backtest CSVs
cat("\nStep 3: Deleting old backtest CSVs...\n")
bt_files <- list.files(backtest_dir, pattern = "\\.csv$", full.names = TRUE)
for (f in bt_files) {
  unlink(f)
  cat("  Deleted:", basename(f), "\n")
}

## Step 4: Identify dates to rebuild
cat("\nStep 4: Identifying dates to rebuild...\n")
cache_files <- list.files(cache_dir, pattern = "^prop_lines_\\d{4}-\\d{2}-\\d{2}\\.rds$",
                           full.names = TRUE)
cache_dates <- sort(as.Date(sub(".*prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1",
                                 basename(cache_files))))
## Only rebuild past dates (not today)
cache_dates <- cache_dates[cache_dates < Sys.Date()]

## Check which dates already have real snapshots (keep those)
remaining_snaps <- list.files(snapshot_dir, pattern = "^simulation_results_.*\\.rds$")
remaining_dates <- as.Date(sub(".*simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1",
                                remaining_snaps))
dates_to_rebuild <- cache_dates[!(cache_dates %in% remaining_dates)]

cat("  Cache dates:", length(cache_dates), "\n")
cat("  Already have real snapshots:", length(remaining_dates), "\n")
cat("  Dates to rebuild:", length(dates_to_rebuild), "\n\n")

## Step 5: Rebuild snapshots
if (length(dates_to_rebuild) > 0) {
  cat("Step 5: Rebuilding snapshots from real prop line cache...\n")
  sims <- if (exists("BACKTEST_TRIALS")) as.integer(BACKTEST_TRIALS) else 5000L
  ok <- 0L
  fail <- 0L

  for (i in seq_along(dates_to_rebuild)) {
    d <- dates_to_rebuild[i]
    cat(sprintf("  [%d/%d] %s: ", i, length(dates_to_rebuild), d))

    result <- tryCatch({
      score_games_today(
        date          = d,
        n_sim         = sims,
        force_refresh = FALSE,
        live_mode     = FALSE,
        hide_finished = FALSE
      )
    }, error = function(e) {
      cat("ERROR:", conditionMessage(e), "\n")
      NULL
    })

    if (!is.null(result) && is.list(result)) {
      res_list <- result$results %||% result
      n_games <- if (is.list(res_list)) length(res_list) else 0
      n_props <- 0
      for (g in res_list) {
        if (is.list(g) && "prop_probs" %in% names(g) && is.data.frame(g$prop_probs)) {
          n_props <- n_props + nrow(g$prop_probs)
        }
      }
      cat(n_games, "games,", n_props, "props\n")
      ok <- ok + 1L
    } else {
      fail <- fail + 1L
    }

    ## Small delay to avoid rate limiting
    Sys.sleep(0.5)
  }
  cat("\n  Rebuilt:", ok, "dates\n")
  cat("  Failed:", fail, "dates\n")
}

## Step 6: Verify clean state
cat("\nStep 6: Verification...\n")
final_snaps <- list.files(snapshot_dir, pattern = "^simulation_results_.*\\.rds$",
                           full.names = TRUE)
synth_remaining <- 0
for (f in sample(final_snaps, min(5, length(final_snaps)))) {
  obj <- tryCatch(readRDS(f), error = function(e) NULL)
  if (!is.null(obj) && is.list(obj)) {
    for (g in obj) {
      if (is.list(g) && "prop_probs" %in% names(g) && is.data.frame(g$prop_probs)) {
        if ("source" %in% names(g$prop_probs)) {
          if (any(grepl("synth", tolower(g$prop_probs$source)))) {
            synth_remaining <- synth_remaining + 1
          }
        }
      }
    }
  }
}
cat("  Total snapshots:", length(final_snaps), "\n")
cat("  Synthetic contamination check (sample of 5):",
    if (synth_remaining == 0) "CLEAN" else paste(synth_remaining, "CONTAMINATED"), "\n")

cat("\n=== REBUILD COMPLETE ===\n")
cat("Next: Run 'Rscript run_day.R' to rebuild backtest + trigger retraining\n")
