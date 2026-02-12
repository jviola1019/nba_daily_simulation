#!/usr/bin/env Rscript
## =============================================================================
## Walk-Forward Backtesting Engine
## =============================================================================
## Runs the NBA simulation model over historical dates in a walk-forward
## manner: for each game date, train on data before that date, simulate,
## then compare predictions to actual outcomes.
##
## Usage:
##   Rscript backtest/walk_forward.R --start=2024-10-20 --end=2024-11-01
##   Rscript backtest/walk_forward.R  # defaults from VALIDATION_SCHEMA
## =============================================================================

## Parse CLI arguments
args <- commandArgs(trailingOnly = TRUE)
.parse_bt_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}

## Set working directory to project root
if (!file.exists("config.R")) {
  if (file.exists("../config.R")) setwd("..")
}

source("config.R")
source("NBAsimulation.R")
source("NBAmarket.R")

## Determine date range
start_date <- as.Date(.parse_bt_arg("start",
  sprintf("%d-10-01", VALIDATION_SCHEMA$test$start_season - 1)))
end_date <- as.Date(.parse_bt_arg("end",
  sprintf("%d-04-01", VALIDATION_SCHEMA$test$end_season)))
train_window <- as.integer(.parse_bt_arg("window", "90"))
n_sim <- as.integer(.parse_bt_arg("sims",
  as.character(BACKTEST_TRIALS)))

cat("\n")
cat("=================================================================\n")
cat("  NBA WALK-FORWARD BACKTEST\n")
cat("=================================================================\n")
cat(sprintf("  Date range:    %s to %s\n", start_date, end_date))
cat(sprintf("  Train window:  %d days\n", train_window))
cat(sprintf("  Simulations:   %s per game\n", format(n_sim, big.mark = ",")))
cat("=================================================================\n\n")

## =============================================================================
## CORE BACKTEST LOOP
## =============================================================================

run_walk_forward <- function(start_date, end_date,
                             train_window_days = 90L,
                             n_sim = 5000L) {
  start_date <- as.Date(start_date)
  end_date   <- as.Date(end_date)
  all_dates  <- seq.Date(start_date, end_date, by = "day")

  results_list <- list()
  bt_start <- proc.time()

  for (d in seq_along(all_dates)) {
    game_date <- all_dates[d]
    log_info("Backtest date %d/%d: %s", d, length(all_dates), game_date)

    ## Check if games exist on this date
    schedule <- tryCatch(
      safe_load_schedule(game_date, force_refresh = FALSE),
      error = function(e) tibble(game_id = character())
    )
    if (is.null(schedule) || nrow(schedule) == 0) {
      log_debug("No games on %s; skipping", game_date)
      next
    }

    ## Load training data (game_date - train_window to game_date - 1)
    train_start <- game_date - train_window_days
    logs <- tryCatch(
      safe_load_player_logs(train_start, game_date - 1, force_refresh = FALSE),
      error = function(e) {
        log_warn("Could not load logs for %s: %s", game_date, conditionMessage(e))
        NULL
      }
    )
    if (is.null(logs) || nrow(logs) < 50) {
      log_debug("Insufficient training data for %s; skipping", game_date)
      next
    }

    ## Estimate rates and run simulation (reduced n_sim for speed)
    game_results <- tryCatch({
      set.seed(SEED)
      injuries <- tryCatch(
        safe_load_injuries(game_date, force_refresh = FALSE),
        error = function(e) tibble(player_id = character())
      )
      player_rates <- calc_player_rates(logs, injuries)
      corr_matrix <- estimate_correlation_matrix(logs)
      prop_lines <- tryCatch(
        safe_load_lines(game_date, force_refresh = FALSE),
        error = function(e) tibble(player_id = character())
      )

      game_list <- list()
      for (g in seq_len(nrow(schedule))) {
        home <- schedule$home_team[g]
        away <- schedule$away_team[g]
        gp <- player_rates %>% filter(team %in% c(home, away))
        if (nrow(gp) == 0) next
        gprops <- if (nrow(prop_lines) > 0) {
          prop_lines %>% filter(player_id %in% gp$player_id)
        }
        res <- simulate_game_nb(gp, corr_matrix, gprops,
                                CALIBRATION_METHOD, n_sim)
        if (!is.null(res$prop_probs) && nrow(res$prop_probs) > 0) {
          game_list[[length(game_list) + 1]] <- res$prop_probs %>%
            mutate(game_date = game_date,
                   game_id = schedule$game_id[g])
        }
      }

      if (length(game_list) > 0) bind_rows(game_list) else NULL
    }, error = function(e) {
      log_warn("Backtest simulation failed for %s: %s", game_date, conditionMessage(e))
      NULL
    })

    if (!is.null(game_results) && nrow(game_results) > 0) {
      results_list[[length(results_list) + 1]] <- game_results
    }
  }

  if (length(results_list) == 0) {
    log_warn("No backtest results produced")
    return(tibble())
  }

  all_results <- bind_rows(results_list)
  elapsed <- (proc.time() - bt_start)["elapsed"]
  log_info("Backtest complete: %d predictions in %.1f seconds",
           nrow(all_results), elapsed)

  all_results
}

## =============================================================================
## OUTCOME RESOLUTION
## =============================================================================

## After backtesting, load actual outcomes and compute hit/miss.
## This requires the actual game logs for the backtested dates.
resolve_backtest_outcomes <- function(bt_results, logs) {
  if (nrow(bt_results) == 0 || nrow(logs) == 0) return(bt_results)

  ## Compute actual stats per player per game
  actuals <- logs %>%
    mutate(pra = points + rebounds + assists) %>%
    dplyr::select(game_id, player_id, points, rebounds, assists, pra)

  stat_cols <- c("points", "rebounds", "assists", "pra")

  bt_results$actual_over <- NA_integer_
  for (r in seq_len(nrow(bt_results))) {
    pid  <- bt_results$player_id[r]
    gid  <- bt_results$game_id[r]
    stat <- bt_results$stat[r]
    line <- bt_results$line[r]

    if (!stat %in% stat_cols) next
    actual_row <- actuals %>% filter(player_id == pid, game_id == gid)
    if (nrow(actual_row) == 0) next

    actual_val <- actual_row[[stat]][1]
    bt_results$actual_over[r] <- as.integer(actual_val > line)
  }

  bt_results
}

## =============================================================================
## METRICS COMPUTATION
## =============================================================================

compute_backtest_metrics <- function(bt_results) {
  resolved <- bt_results %>% filter(!is.na(actual_over))
  if (nrow(resolved) == 0) {
    return(list(n = 0, brier = NA, logloss = NA, accuracy = NA))
  }

  prob_col <- if ("blended_prob_over" %in% names(resolved)) {
    resolved$blended_prob_over
  } else {
    resolved$prob_over
  }

  list(
    n = nrow(resolved),
    brier = brier_score(prob_col, resolved$actual_over),
    logloss = log_loss(prob_col, resolved$actual_over),
    accuracy = mean((prob_col > 0.5) == (resolved$actual_over == 1),
                    na.rm = TRUE)
  )
}

## =============================================================================
## MAIN EXECUTION (when run as script)
## =============================================================================

if (!interactive() && length(args) >= 0 &&
    identical(basename(sys.frame(1)$ofile %||% ""), "walk_forward.R")) {

  bt_results <- run_walk_forward(start_date, end_date,
                                 train_window, n_sim)

  if (nrow(bt_results) > 0) {
    ## Save raw results
    out_dir <- file.path("backtest", "results")
    dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
    out_file <- file.path(out_dir, sprintf("walk_forward_%s_%s.csv",
                                           start_date, end_date))
    utils::write.csv(bt_results, out_file, row.names = FALSE)
    cat(sprintf("\nResults saved to: %s\n", out_file))

    ## Print summary metrics (before outcome resolution)
    cat(sprintf("Total predictions: %d\n", nrow(bt_results)))
    cat(sprintf("Unique dates: %d\n", length(unique(bt_results$game_date))))
    cat(sprintf("Unique players: %d\n", length(unique(bt_results$player_id))))
  }

  cat("\nBacktest complete.\n")
}
