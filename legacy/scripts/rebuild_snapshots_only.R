## ============================================================
## Rebuild simulation snapshots from real-only prop cache
## (Steps 1-3 already done — only rebuild missing snapshots)
## ============================================================

options(nba_sim.show_config = FALSE)
cat("=== Snapshot Rebuild from Real Data Only ===\n\n")

## Source modules exactly as run_day.R does
source("config.R")
cat("Sourcing simulation engine...\n")
source("NBAsimulation.R")
cat("Sourcing market module...\n")
source("NBAmarket.R")

snapshot_dir <- file.path("data", "snapshots")
cache_dir    <- file.path("data", "cache")

## Identify dates to rebuild
cache_files <- list.files(cache_dir, pattern = "^prop_lines_\\d{4}-\\d{2}-\\d{2}\\.rds$",
                           full.names = TRUE)
cache_dates <- sort(as.Date(sub(".*prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1",
                                 basename(cache_files))))
cache_dates <- cache_dates[cache_dates < Sys.Date()]

remaining_snaps <- list.files(snapshot_dir, pattern = "^simulation_results_.*\\.rds$")
remaining_dates <- as.Date(sub(".*simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1",
                                remaining_snaps))
dates_to_rebuild <- cache_dates[!(cache_dates %in% remaining_dates)]

cat("Cache dates:", length(cache_dates), "\n")
cat("Already have real snapshots:", length(remaining_dates), "\n")
cat("Dates to rebuild:", length(dates_to_rebuild), "\n\n")

if (length(dates_to_rebuild) == 0) {
  cat("Nothing to rebuild.\n")
  quit(save = "no")
}

## Rebuild snapshots
sims <- if (exists("BACKTEST_TRIALS")) as.integer(BACKTEST_TRIALS) else 5000L
cat("Using", sims, "simulations per game\n\n")
ok <- 0L
fail <- 0L

for (i in seq_along(dates_to_rebuild)) {
  d <- dates_to_rebuild[i]
  cat(sprintf("[%d/%d] %s: ", i, length(dates_to_rebuild), d))
  flush.console()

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

  Sys.sleep(0.2)
}

cat("\n=== DONE ===\n")
cat("Rebuilt:", ok, "/", length(dates_to_rebuild), "dates\n")
cat("Failed:", fail, "dates\n")

## Verify
final_snaps <- list.files(snapshot_dir, pattern = "^simulation_results_.*\\.rds$")
cat("Total snapshots now:", length(final_snaps), "\n")
