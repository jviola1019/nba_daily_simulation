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
if (!exists("resolve_prop_outcome", mode = "function") && file.exists(file.path("R", "backtest_integrity.R"))) {
  source(file.path("R", "backtest_integrity.R"))
}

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

.select_backtest_benchmark_props <- function(df) {
  if (is.null(df) || nrow(df) == 0) return(tibble())

  benchmark_book <- if (exists("BACKTEST_BENCHMARK_BOOK")) {
    tolower(as.character(BACKTEST_BENCHMARK_BOOK))
  } else {
    "draftkings"
  }
  require_benchmark <- if (exists("BACKTEST_REQUIRE_BENCHMARK_BOOK")) {
    isTRUE(BACKTEST_REQUIRE_BENCHMARK_BOOK)
  } else {
    TRUE
  }

  out <- as_tibble(df)
  if (!"bookmaker" %in% names(out) && "sportsbook" %in% names(out)) out$bookmaker <- out$sportsbook
  if (!"bookmaker" %in% names(out)) out$bookmaker <- NA_character_
  if (!"stat_type" %in% names(out) && "stat" %in% names(out)) out$stat_type <- out$stat
  if (!"stat_type" %in% names(out)) out$stat_type <- NA_character_

  group_cols <- intersect(c("event_id", "game_id", "player_id", "player_name", "stat_type", "line"), names(out))
  if (length(group_cols) == 0) return(out)

  out <- out %>%
    mutate(
      .book_lower = tolower(as.character(bookmaker)),
      .is_benchmark = .book_lower == benchmark_book
    ) %>%
    group_by(across(all_of(group_cols)))

  if (isTRUE(require_benchmark)) {
    out <- out %>%
      filter(any(.is_benchmark, na.rm = TRUE)) %>%
      arrange(desc(.is_benchmark), .by_group = TRUE) %>%
      slice(1L)
  } else {
    out <- out %>%
      arrange(desc(.is_benchmark), .by_group = TRUE) %>%
      slice(1L)
  }

  out %>%
    ungroup() %>%
    dplyr::select(-.book_lower, -.is_benchmark)
}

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
        bench_props <- .select_backtest_benchmark_props(res$prop_probs %||% tibble())
        if (!is.null(bench_props) && nrow(bench_props) > 0) {
          game_list[[length(game_list) + 1]] <- bench_props %>%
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

  .norm_name <- function(x) {
    x <- tolower(trimws(as.character(x)))
    x <- gsub("[^a-z ]", "", x)
    x <- gsub("\\s+", " ", x)
    x
  }

  bt <- bt_results %>%
    mutate(
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      game_date = as.Date(game_date),
      stat = tolower(as.character(stat)),
      line = suppressWarnings(as.numeric(line)),
      .bt_name_norm = if ("player_name" %in% names(bt_results)) .norm_name(player_name) else NA_character_
    )

  actual_long <- logs %>%
    mutate(
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      game_date = as.Date(game_date),
      points = suppressWarnings(as.numeric(points)),
      rebounds = suppressWarnings(as.numeric(rebounds)),
      assists = suppressWarnings(as.numeric(assists)),
      pra = points + rebounds + assists,
      .log_name_norm = .norm_name(player_name)
    ) %>%
    dplyr::select(game_id, player_id, game_date, .log_name_norm, points, rebounds, assists, pra) %>%
    tidyr::pivot_longer(
      cols = c(points, rebounds, assists, pra),
      names_to = "stat",
      values_to = "actual_value"
    ) %>%
    mutate(stat = tolower(as.character(stat)))

  ## Primary resolution: exact game_id + player_id + stat
  bt <- bt %>%
    left_join(
      actual_long %>%
        dplyr::select(game_id, player_id, stat, actual_value) %>%
        distinct(game_id, player_id, stat, .keep_all = TRUE),
      by = c("game_id", "player_id", "stat")
    )

  ## Secondary resolution: player_name + game_date + stat
  unresolved <- which(is.na(bt$actual_value))
  if (length(unresolved) > 0 && any(!is.na(bt$.bt_name_norm))) {
    fallback <- actual_long %>%
      filter(!is.na(game_date), !is.na(.log_name_norm), nzchar(.log_name_norm)) %>%
      group_by(game_date, .log_name_norm, stat) %>%
      summarise(actual_value_fb = first(actual_value), .groups = "drop")
    fallback_plus1 <- actual_long %>%
      filter(!is.na(game_date), !is.na(.log_name_norm), nzchar(.log_name_norm)) %>%
      mutate(game_date = as.Date(game_date - 1L)) %>%
      group_by(game_date, .log_name_norm, stat) %>%
      summarise(actual_value_fb_plus1 = first(actual_value), .groups = "drop")
    fallback_minus1 <- actual_long %>%
      filter(!is.na(game_date), !is.na(.log_name_norm), nzchar(.log_name_norm)) %>%
      mutate(game_date = as.Date(game_date + 1L)) %>%
      group_by(game_date, .log_name_norm, stat) %>%
      summarise(actual_value_fb_minus1 = first(actual_value), .groups = "drop")

    bt_fb <- bt[unresolved, , drop = FALSE] %>%
      left_join(
        fallback,
        by = c("game_date", ".bt_name_norm" = ".log_name_norm", "stat")
      ) %>%
      left_join(
        fallback_plus1,
        by = c("game_date", ".bt_name_norm" = ".log_name_norm", "stat")
      ) %>%
      left_join(
        fallback_minus1,
        by = c("game_date", ".bt_name_norm" = ".log_name_norm", "stat")
      )
    bt$actual_value[unresolved] <- dplyr::coalesce(
      bt$actual_value[unresolved],
      bt_fb$actual_value_fb,
      bt_fb$actual_value_fb_plus1,
      bt_fb$actual_value_fb_minus1
    )
  }

  outcome <- resolve_prop_outcome(
    actual_value = bt$actual_value,
    line = bt$line,
    push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude"
  )
  bt$actual_push <- suppressWarnings(as.integer(outcome$actual_push))
  bt$actual_over <- suppressWarnings(as.numeric(outcome$actual_over))
  bt %>%
    dplyr::select(-.bt_name_norm)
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

is_walk_forward_main <- function() {
  if (interactive()) return(FALSE)
  argv <- commandArgs(trailingOnly = FALSE)
  any(grepl("walk_forward\\.R$", argv))
}

if (is_walk_forward_main()) {

  bt_results <- run_walk_forward(start_date, end_date,
                                 train_window, n_sim)

  if (nrow(bt_results) > 0) {
    logs_eval <- tryCatch(
      safe_load_player_logs(start_date, end_date, force_refresh = FALSE),
      error = function(e) tibble()
    )
    bt_results <- resolve_backtest_outcomes(bt_results, logs_eval)
    metrics <- compute_backtest_metrics(bt_results)

    ## Save raw results
    out_dir <- file.path("backtest", "results")
    dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
    out_file <- file.path(out_dir, sprintf("walk_forward_%s_%s.csv",
                                           start_date, end_date))
    utils::write.csv(bt_results, out_file, row.names = FALSE)
    cat(sprintf("\nResults saved to: %s\n", out_file))

    ## Print summary metrics
    cat(sprintf("Total predictions: %d\n", nrow(bt_results)))
    cat(sprintf("Resolved outcomes: %d\n", sum(!is.na(bt_results$actual_over))))
    cat(sprintf("Unique dates: %d\n", length(unique(bt_results$game_date))))
    cat(sprintf("Unique players: %d\n", length(unique(bt_results$player_id))))
    cat(sprintf("Accuracy: %.3f\n", metrics$accuracy))
    cat(sprintf("Brier: %.4f\n", metrics$brier))
    cat(sprintf("LogLoss: %.4f\n", metrics$logloss))
  }

  cat("\nBacktest complete.\n")
}
