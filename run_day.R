#!/usr/bin/env Rscript
# =============================================================================
# NBA Daily Player Prop Analysis Runner
# =============================================================================
#
# Usage:
#   Rscript run_day.R
#   Rscript run_day.R 2026-02-11
#   Rscript run_day.R 2026-02-11 --unit_value_usd=50 --bankroll_units=200
#   Rscript run_day.R 2026-02-11 --watch --poll_seconds=120 --max_cycles=0
#   Rscript run_day.R 2026-02-11 --watch --live_game_state=live_games.csv --live_player_state=live_players.csv
#
# Output:
#   HTML report in output/nba_latest.html (overwritten each run)
#   Audit artifacts in artifacts/
#   Run context in run_logs/
#
# =============================================================================

args <- commandArgs(trailingOnly = TRUE)
`%||%` <- function(x, y) if (!is.null(x)) x else y

.flag_value <- function(flag, default = NULL) {
  hit <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^--", flag, "="), "", hit[1])
}

.has_flag <- function(flag) {
  any(args == paste0("--", flag))
}

positional <- args[!grepl("^--", args)]
user_supplied_date <- length(positional) >= 1
if (user_supplied_date) {
  run_date <- tryCatch(as.Date(positional[1]), error = function(e) {
    stop(sprintf("Invalid date '%s'. Use YYYY-MM-DD format.", positional[1]))
  })
  if (is.na(run_date)) stop(sprintf("Invalid date '%s'. Use YYYY-MM-DD format.", positional[1]))
} else {
  run_date <- as.Date(NA)
}

cli_unit_value_usd <- .flag_value("unit_value_usd")
cli_bankroll_units <- .flag_value("bankroll_units")
cli_unit_size <- .flag_value("unit_size")
cli_poll_seconds <- .flag_value("poll_seconds")
cli_max_cycles <- .flag_value("max_cycles")
cli_live_game_state <- .flag_value("live_game_state")
cli_live_player_state <- .flag_value("live_player_state")
watch_mode <- .has_flag("watch")

source("config.R")

## Source ESPN scoreboard for game-completion-based slate rollover
tryCatch(source("R/espn_scoreboard.R"), error = function(e) {
  message("Note: Could not source espn_scoreboard.R: ", conditionMessage(e))
})

## Source nba_utils.R for get_active_slate_date_et()
tryCatch(source("R/nba_utils.R"), error = function(e) {
  message("Note: Could not source nba_utils.R: ", conditionMessage(e))
})

## Default run date: use ESPN game-completion-based logic, fallback to cutoff hour
default_date_note <- NULL
if (!isTRUE(user_supplied_date)) {
  if (exists("get_active_slate_date_et", mode = "function")) {
    run_date <- tryCatch(get_active_slate_date_et(), error = function(e) {
      message("Slate date lookup failed: ", conditionMessage(e))
      as.Date(NA)
    })
  }

  ## Fallback to cutoff-hour logic if get_active_slate_date_et() not available or failed
  if (is.na(run_date)) {
    local_tz <- if (exists("TIMEZONE", inherits = TRUE) && nzchar(TIMEZONE %||% "")) TIMEZONE else Sys.timezone()
    cutoff_hour <- if (exists("DEFAULT_RUN_DATE_CUTOFF_HOUR", inherits = TRUE)) {
      suppressWarnings(as.integer(DEFAULT_RUN_DATE_CUTOFF_HOUR))
    } else {
      6L
    }
    if (is.na(cutoff_hour) || cutoff_hour < 0L || cutoff_hour > 23L) cutoff_hour <- 6L

    now_local <- as.POSIXlt(Sys.time(), tz = local_tz)
    run_date <- as.Date(now_local)
    if (!is.na(now_local$hour) && now_local$hour < cutoff_hour) {
      run_date <- run_date - 1
    }
    default_date_note <- sprintf(
      "Auto-selected %s via cutoff-hour fallback (%s %02d:00).",
      run_date, local_tz, cutoff_hour
    )
  } else {
    default_date_note <- sprintf(
      "Auto-selected %s via ESPN game-completion check.",
      run_date
    )
  }
}

## CLI overrides: bankroll/staking
if (!is.null(cli_bankroll_units)) {
  v <- suppressWarnings(as.numeric(cli_bankroll_units))
  if (is.na(v) || v <= 0) stop(sprintf("Invalid --bankroll_units value: %s", cli_bankroll_units))
  BANKROLL_UNITS <- v
}

if (!is.null(cli_unit_size)) {
  v <- suppressWarnings(as.numeric(cli_unit_size))
  if (is.na(v) || v <= 0 || v > 100) stop(sprintf("Invalid --unit_size value: %s", cli_unit_size))
  UNIT_SIZE <- v
} else if (!is.null(cli_bankroll_units)) {
  UNIT_SIZE <- 100 / BANKROLL_UNITS
}

if (!is.null(cli_unit_value_usd)) {
  v <- suppressWarnings(as.numeric(cli_unit_value_usd))
  if (is.na(v) || v <= 0) stop(sprintf("Invalid --unit_value_usd value: %s", cli_unit_value_usd))
  UNIT_VALUE_USD <- v
}

## CLI overrides: watch loop
poll_seconds <- if (!is.null(cli_poll_seconds)) suppressWarnings(as.numeric(cli_poll_seconds)) else WATCH_POLL_SECONDS_DEFAULT
max_cycles <- if (!is.null(cli_max_cycles)) suppressWarnings(as.integer(cli_max_cycles)) else WATCH_MAX_CYCLES_DEFAULT
if (is.na(poll_seconds) || poll_seconds < 15) stop("Invalid --poll_seconds. Must be >= 15.")
if (is.na(max_cycles) || max_cycles < 0) stop("Invalid --max_cycles. Must be >= 0.")

if (exists(".validate_config", mode = "function")) {
  .validate_config()
}

cat("\n")
cat("=================================================================\n")
cat("  NBA PLAYER PROP ANALYSIS\n")
cat("=================================================================\n")
cat(sprintf("  Date:        %s\n", run_date))
cat(sprintf("  Simulations: %s\n", format(SIMULATION_COUNT, big.mark = ",")))
cat(sprintf("  Seed:        %d\n", SEED))
cat(sprintf("  Calibration: %s\n", CALIBRATION_METHOD))
cat(sprintf("  Shrinkage:   %.0f%% market weight\n", SHRINKAGE * 100))
cat(sprintf("  Bankroll:    %.0f units\n", BANKROLL_UNITS))
cat(sprintf("  Unit size:   %.3f%% bankroll\n", UNIT_SIZE))
cat(sprintf("  Unit value:  $%.2f\n", UNIT_VALUE_USD))
cat(sprintf("  Odds API:    %s\n", if (nzchar(ODDS_API_KEY)) "configured" else "NOT SET"))
cat(sprintf("  hoopR:       %s\n", if (requireNamespace("hoopR", quietly = TRUE)) "installed" else "not installed (market-anchored mode)"))
cat(sprintf("  Watch mode:  %s\n", if (watch_mode) "ON" else "OFF"))
if (watch_mode) {
  cat(sprintf("  Poll sec:    %d\n", as.integer(poll_seconds)))
  cat(sprintf("  Max cycles:  %d (0 = until no active games)\n", as.integer(max_cycles)))
}
if (!isTRUE(user_supplied_date) && !is.null(default_date_note)) {
  cat(sprintf("  Date rule:   %s\n", default_date_note))
}
cat("=================================================================\n\n")

required_pkgs <- c("dplyr", "tidyr", "purrr", "tibble", "lubridate", "MASS", "mvtnorm", "gt")
missing_pkgs <- required_pkgs[!sapply(required_pkgs, requireNamespace, quietly = TRUE)]
if (length(missing_pkgs) > 0) {
  cat("Installing missing packages:", paste(missing_pkgs, collapse = ", "), "\n")
  install.packages(missing_pkgs, repos = "https://cloud.r-project.org")
}

message("Sourcing simulation engine...")
source("NBAsimulation.R")

message("Sourcing market module...")
source("NBAmarket.R")

run_start <- proc.time()

count_total_props <- function(results) {
  sum(vapply(results$results, function(g) {
    if (!is.null(g$prop_probs)) nrow(g$prop_probs) else 0L
  }, integer(1)))
}

count_positive_ev <- function(results) {
  sum(vapply(results$results, function(g) {
    if (!is.null(g$prop_probs)) {
      sum(g$prop_probs$ev_over > 0, na.rm = TRUE) +
        sum(g$prop_probs$ev_under > 0, na.rm = TRUE)
    } else 0L
  }, integer(1)))
}

export_artifacts <- function(results, html_path, run_date, n_games, total_props, pos_ev, cycle_idx = 1L) {
  artifact_dir <- file.path(getwd(), "artifacts")
  dir.create(artifact_dir, showWarnings = FALSE, recursive = TRUE)

  all_props <- do.call(rbind, lapply(results$results, function(g) {
    if (!is.null(g$prop_probs) && nrow(g$prop_probs) > 0) {
      pp <- g$prop_probs
      pp$game_id <- g$game_id
      pp$matchup <- paste(g$away_team, "@", g$home_team)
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
    utils::write.csv(all_props, file.path(artifact_dir, "baseline_props.csv"), row.names = FALSE)
  } else {
    utils::write.csv(data.frame(), file.path(artifact_dir, "baseline_props.csv"), row.names = FALSE)
  }

  log_dir <- file.path(getwd(), "run_logs")
  dir.create(log_dir, showWarnings = FALSE, recursive = TRUE)
  timestamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
  elapsed <- (proc.time() - run_start)["elapsed"]
  log_lines <- c(
    sprintf("timestamp=%s", timestamp),
    sprintf("date=%s", run_date),
    sprintf("cycle=%d", as.integer(cycle_idx)),
    sprintf("watch_mode=%s", watch_mode),
    sprintf("games=%d", n_games),
    sprintf("total_props=%d", total_props),
    sprintf("positive_ev=%d", pos_ev),
    sprintf("simulations=%s", format(SIMULATION_COUNT, big.mark = ",")),
    sprintf("elapsed_sec=%.1f", elapsed)
  )
  writeLines(log_lines, file.path(log_dir, sprintf("audit_context_%s.txt", timestamp)))
}

read_live_state_file <- function(path) {
  if (is.null(path) || !nzchar(path) || !file.exists(path)) return(tibble::tibble())
  ext <- tolower(tools::file_ext(path))
  if (ext %in% c("csv", "txt")) {
    return(tryCatch(utils::read.csv(path, stringsAsFactors = FALSE), error = function(e) tibble::tibble()))
  }
  if (ext %in% c("json", "jsn")) {
    if (!requireNamespace("jsonlite", quietly = TRUE)) return(tibble::tibble())
    payload <- tryCatch(jsonlite::fromJSON(path, simplifyVector = TRUE), error = function(e) NULL)
    if (is.null(payload)) return(tibble::tibble())
    if (is.data.frame(payload)) return(payload)
    if (is.list(payload) && length(payload) > 0) return(as.data.frame(payload, stringsAsFactors = FALSE))
  }
  tibble::tibble()
}

apply_live_overrides <- function(results, live_games, live_players) {
  if (is.null(live_games) || nrow(live_games) == 0) return(results)
  if (!exists("simulate_live_game_state", mode = "function")) return(results)

  out <- results
  if (!"game_id" %in% names(live_games) && "event_id" %in% names(live_games)) {
    live_games$game_id <- live_games$event_id
  }
  if (!"game_id" %in% names(live_games)) {
    live_games$game_id <- NA_character_
  }
  live_games$game_id <- as.character(live_games$game_id)
  if ("game_id" %in% names(live_players)) live_players$game_id <- as.character(live_players$game_id)

  for (i in seq_len(nrow(live_games))) {
    gid <- as.character(live_games$game_id[i])
    if (!nzchar(gid) || is.null(out$results[[gid]])) next

    game <- out$results[[gid]]
    home <- game$home_team %||% NA_character_
    away <- game$away_team %||% NA_character_
    if (is.na(home) || is.na(away)) next

    game_players <- out$player_rates %>% dplyr::filter(team %in% c(home, away))
    if (nrow(game_players) == 0) next

    prop_input <- game$prop_probs %||% tibble::tibble()
    if (!is.null(prop_input) && nrow(prop_input) > 0) {
      if (!"stat_type" %in% names(prop_input) && "stat" %in% names(prop_input)) prop_input$stat_type <- prop_input$stat
      if (!"stat" %in% names(prop_input) && "stat_type" %in% names(prop_input)) prop_input$stat <- prop_input$stat_type
      if (!"odds_over" %in% names(prop_input) && "over_odds" %in% names(prop_input)) prop_input$odds_over <- prop_input$over_odds
      if (!"odds_under" %in% names(prop_input) && "under_odds" %in% names(prop_input)) prop_input$odds_under <- prop_input$under_odds
      prop_input <- prop_input %>%
        dplyr::transmute(
          player_id = as.character(player_id),
          player_name = as.character(player_name),
          stat = as.character(stat),
          line = as.numeric(line),
          over_odds = as.numeric(odds_over),
          under_odds = as.numeric(odds_under),
          bookmaker = as.character(if ("bookmaker" %in% names(prop_input)) bookmaker else NA_character_),
          last_update_utc = as.character(if ("last_update_utc" %in% names(prop_input)) last_update_utc else NA_character_)
        )
    }

    tm_input <- out$team_markets_raw %||% tibble::tibble()
    if (!is.null(tm_input) && nrow(tm_input) > 0) {
      tm_input <- tm_input %>% dplyr::filter(event_id == gid | game_id == gid)
    }

    player_state <- live_players
    if (!is.null(player_state) && nrow(player_state) > 0 && "game_id" %in% names(player_state)) {
      player_state <- player_state %>% dplyr::filter(game_id == gid)
    }

    live_state_row <- live_games[i, , drop = FALSE]
    if (!"home_team" %in% names(live_state_row)) live_state_row$home_team <- home
    if (!"away_team" %in% names(live_state_row)) live_state_row$away_team <- away

    live_res <- tryCatch(
      simulate_live_game_state(
        player_rates = game_players,
        home_team = home,
        away_team = away,
        game_state = live_state_row,
        prop_lines = prop_input,
        team_markets = tm_input,
        player_state = player_state,
        corr_matrix = diag(3),
        n_sim = SIMULATION_COUNT
      ),
      error = function(e) {
        message(sprintf("Live override failed for %s: %s", gid, conditionMessage(e)))
        list(live_prop_probs = tibble::tibble(), live_team_market_probs = tibble::tibble(), live_player_summary = tibble::tibble())
      }
    )

    game$live_prop_probs <- live_res$live_prop_probs
    game$live_team_market_probs <- live_res$live_team_market_probs
    game$live_player_summary <- live_res$live_player_summary
    out$results[[gid]] <- game
  }

  out$live_market_table <- dplyr::bind_rows(lapply(out$results, function(g) {
    rows <- list()
    if (!is.null(g$live_prop_probs) && nrow(g$live_prop_probs) > 0) rows[[length(rows) + 1]] <- g$live_prop_probs
    if (!is.null(g$live_team_market_probs) && nrow(g$live_team_market_probs) > 0) rows[[length(rows) + 1]] <- g$live_team_market_probs
    if (length(rows) > 0) dplyr::bind_rows(rows)
  }))
  out
}

run_one_cycle <- function(cycle_idx = 1L, live_mode = FALSE) {
  results <- score_games_today(
    date = run_date,
    n_sim = SIMULATION_COUNT,
    force_refresh = FALSE,
    live_mode = live_mode,
    hide_finished = LIVE_HIDE_FINISHED_GAMES
  )

  live_games_input <- read_live_state_file(cli_live_game_state)
  live_players_input <- read_live_state_file(cli_live_player_state)
  if (nrow(live_games_input) > 0) {
    results <- apply_live_overrides(results, live_games_input, live_players_input)
  }

  n_games <- length(results$results)
  total_props <- count_total_props(results)
  pos_ev <- count_positive_ev(results)
  schedule_date_used <- as.Date(results$schedule_date_used %||% run_date)

  report_dir <- OUTPUT_DIR
  dir.create(report_dir, showWarnings = FALSE, recursive = TRUE)

  report_result <- tryCatch({
    render_nba_latest_html(results, run_date = run_date, output_path = file.path(report_dir, "nba_latest.html"))
  }, error = function(e) {
    message(sprintf("Report generation failed: %s", conditionMessage(e)))
    NULL
  })
  html_path <- if (!is.null(report_result)) report_result$full else NULL

  if (SAVE_DETAILED_RESULTS) {
    saveRDS(results, file.path(report_dir, "full_results_latest.rds"))
  }

  writeLines(capture.output(sessionInfo()), file.path(report_dir, "session_info_latest.txt"))
  config_vars <- ls(pattern = "^[A-Z]", envir = .GlobalEnv)
  config_list <- mget(config_vars, envir = .GlobalEnv)
  saveRDS(config_list, file.path(report_dir, "config_snapshot_latest.rds"))

  export_artifacts(results, html_path, run_date, n_games, total_props, pos_ev, cycle_idx = cycle_idx)

  list(
    results = results,
    n_games = n_games,
    total_props = total_props,
    pos_ev = pos_ev,
    html_path = html_path,
    schedule_date_used = schedule_date_used
  )
}

tryCatch({
  cat("\n")
  cat("=================================================================\n")
  cat("  RUNNING SIMULATION\n")
  cat("=================================================================\n")

  last_cycle <- NULL
  cycle <- 1L

  repeat {
    if (watch_mode) {
      cat(sprintf("\n[Watch] Cycle %d at %s\n", cycle, format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")))
    }

    cycle_start <- proc.time()
    out <- run_one_cycle(cycle_idx = cycle, live_mode = watch_mode)
    last_cycle <- out
    cycle_elapsed <- (proc.time() - cycle_start)["elapsed"]

    cat(sprintf("  Games simulated: %d\n", out$n_games))
    cat(sprintf("  Total props:     %d\n", out$total_props))
    cat(sprintf("  Positive EV:     %d\n", out$pos_ev))
    if (!is.na(out$schedule_date_used) && as.Date(out$schedule_date_used) != as.Date(run_date)) {
      cat(sprintf("  Data date used:  %s (requested %s)\n", as.Date(out$schedule_date_used), as.Date(run_date)))
    }
    cat(sprintf("  Cycle elapsed:   %.1f sec\n", cycle_elapsed))
    if (!is.null(out$html_path)) cat(sprintf("  Report:          %s\n", out$html_path))

    if (!watch_mode) break
    if (out$n_games == 0) {
      cat("  No active games remain. Stopping watch mode.\n")
      break
    }
    if (max_cycles > 0 && cycle >= max_cycles) {
      cat("  Reached --max_cycles. Stopping watch mode.\n")
      break
    }

    Sys.sleep(poll_seconds)
    cycle <- cycle + 1L
  }

  if (!is.null(last_cycle$html_path) && file.exists(last_cycle$html_path) && interactive()) {
    tryCatch(utils::browseURL(last_cycle$html_path), error = function(e) NULL)
  }

  elapsed <- (proc.time() - run_start)["elapsed"]
  cat("\n")
  cat("=================================================================\n")
  cat("  ANALYSIS COMPLETE\n")
  cat("=================================================================\n")
  cat(sprintf("  Date:            %s\n", run_date))
  if (!is.null(last_cycle$schedule_date_used) &&
      !is.na(last_cycle$schedule_date_used) &&
      as.Date(last_cycle$schedule_date_used) != as.Date(run_date)) {
    cat(sprintf("  Data date used:  %s\n", as.Date(last_cycle$schedule_date_used)))
  }
  cat(sprintf("  Watch mode:      %s\n", if (watch_mode) "ON" else "OFF"))
  cat(sprintf("  Games simulated: %d\n", last_cycle$n_games %||% 0L))
  cat(sprintf("  Props analyzed:  %d\n", last_cycle$total_props %||% 0L))
  cat(sprintf("  Positive EV:     %d\n", last_cycle$pos_ev %||% 0L))
  cat(sprintf("  Elapsed time:    %.1f seconds\n", elapsed))
  if (!is.null(last_cycle$html_path)) cat(sprintf("  Report:          %s\n", last_cycle$html_path))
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
