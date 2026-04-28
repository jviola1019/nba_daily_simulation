#!/usr/bin/env Rscript
# =============================================================================
# NBA Daily Player Prop Analysis Runner
# =============================================================================
#
# Usage:
#   Rscript run_day.R
#   Rscript run_day.R <YYYY-MM-DD>
#   Rscript run_day.R <YYYY-MM-DD> --unit_value_usd=50 --bankroll_units=200
#   Rscript run_day.R <YYYY-MM-DD> --watch --poll_seconds=120 --max_cycles=0
#   Rscript run_day.R <YYYY-MM-DD> --watch --live_game_state=live_games.csv --live_player_state=live_players.csv
#   Rscript run_day.R <YYYY-MM-DD> --no_rollover   # strict historical date (no forward slate rollover)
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
cli_no_rollover <- .has_flag("no_rollover")
cli_allow_rollover <- .has_flag("allow_rollover")
watch_mode <- .has_flag("watch")
run_day_source_only <- tolower(Sys.getenv("RUN_DAY_SOURCE_ONLY", "false")) %in% c("1", "true", "yes")
if (isTRUE(cli_no_rollover) && isTRUE(cli_allow_rollover)) {
  stop("Cannot use both --no_rollover and --allow_rollover.")
}

source("config.R")

## Source ESPN scoreboard for game-completion-based slate rollover
tryCatch(source("R/espn_scoreboard.R"), error = function(e) {
  message("Note: Could not source espn_scoreboard.R: ", conditionMessage(e))
})

## Source nba_utils.R for get_active_slate_date_et()
tryCatch(source("R/nba_utils.R"), error = function(e) {
  message("Note: Could not source nba_utils.R: ", conditionMessage(e))
})
## Source backtest archive utilities (snapshot -> walk_forward CSV)
tryCatch(source("R/backtest_archive.R"), error = function(e) {
  message("Note: Could not source backtest_archive.R: ", conditionMessage(e))
})
## Source institutional publish policy engine
tryCatch(source("R/publish_policy.R"), error = function(e) {
  message("Note: Could not source publish_policy.R: ", conditionMessage(e))
})
## Source market-relative governance and market-anchored blending
tryCatch(source("R/market_governance.R"), error = function(e) {
  message("Note: Could not source market_governance.R: ", conditionMessage(e))
})
## Source post-shrinkage gating calibration
tryCatch(source("R/gating_calibration.R"), error = function(e) {
  message("Note: Could not source gating_calibration.R: ", conditionMessage(e))
})
## Source backtest integrity audit helpers
tryCatch(source("R/backtest_integrity.R"), error = function(e) {
  message("Note: Could not source backtest_integrity.R: ", conditionMessage(e))
})
## Source postgame accuracy pipeline
tryCatch(source("R/postgame_accuracy.R"), error = function(e) {
  message("Note: Could not source postgame_accuracy.R: ", conditionMessage(e))
})
## Source team distribution validator (Sprint 13)
tryCatch(source("R/team_distribution_validation.R"), error = function(e) {
  message("Note: Could not source team_distribution_validation.R: ", conditionMessage(e))
})
## Source daily evaluation contract (writes output/eval_latest.json)
tryCatch(source("R/daily_eval_contract.R"), error = function(e) {
  message("Note: Could not source daily_eval_contract.R: ", conditionMessage(e))
})
## Source pregame line timing / runtime stage helpers
tryCatch(source("R/pregame_line_timing.R"), error = function(e) {
  message("Note: Could not source pregame_line_timing.R: ", conditionMessage(e))
})
## Source playoffs helper (Sprint 13)
tryCatch(source("R/playoffs.R"), error = function(e) {
  message("Note: Could not source playoffs.R: ", conditionMessage(e))
})
## Source published probability contract / lineage / provenance helpers
tryCatch(source("R/probability_contract.R"), error = function(e) {
  message("Note: Could not source probability_contract.R: ", conditionMessage(e))
})
## Source Sprint 16 edge-engine helpers
for (.s16_file in c("R/clv_tracking.R", "R/sgp_engine.R", "R/blowout_model.R",
                    "R/late_news_detector.R", "R/usage_reallocation.R",
                    "R/referee_ingestion.R")) {
  tryCatch(source(.s16_file), error = function(e) {
    message("Note: Could not source ", .s16_file, ": ", conditionMessage(e))
  })
}

## Default run date: use ESPN game-completion-based logic, fallback to cutoff hour
default_date_note <- NULL
if (!isTRUE(user_supplied_date)) {
  if (isTRUE(run_day_source_only)) {
    run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
      as.Date(get("TEST_RUN_DATE", inherits = TRUE))
    } else {
      as.Date(Sys.Date() - 1)
    }
    default_date_note <- sprintf("Source-only mode date anchor: %s.", run_date)
  } else {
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

if (!isTRUE(run_day_source_only)) {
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

  message("Sourcing production model dispatcher (Scope 1)...")
  tryCatch(source("R/models/model_prod.R"), error = function(e) {
    message("Note: Could not source R/models/model_prod.R: ", conditionMessage(e))
  })

  message("Sourcing market module...")
  source("NBAmarket.R")
}

allow_rollover_run <- TRUE
allow_rollover_reason <- "default"
if (isTRUE(cli_no_rollover)) {
  allow_rollover_run <- FALSE
  allow_rollover_reason <- "cli_no_rollover"
} else if (isTRUE(cli_allow_rollover)) {
  allow_rollover_run <- TRUE
  allow_rollover_reason <- "cli_allow_rollover"
} else if (isTRUE(user_supplied_date) && !isTRUE(watch_mode)) {
  today_local <- as.Date(Sys.Date())
  if (!is.na(run_date) && !is.na(today_local) && run_date < today_local) {
    allow_rollover_run <- FALSE
    allow_rollover_reason <- "auto_historical_date"
    message(sprintf(
      "Strict historical mode enabled automatically for %s (allow_rollover=FALSE). Use --allow_rollover to override.",
      as.character(run_date)
    ))
  }
}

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

.should_preload_shared_logs <- function(no_games_available = FALSE) {
  mode <- tolower(trimws(Sys.getenv("PREGAME_PRELOAD_LOGS_FOR_REPORTS", unset = "auto")))
  if (mode %in% c("1", "true", "yes", "on")) return(TRUE)
  if (mode %in% c("0", "false", "no", "off")) return(FALSE)
  !isTRUE(no_games_available)
}

latest_backtest_file <- function(backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results")) {
  if (is.null(backtest_dir) || !nzchar(backtest_dir) || !dir.exists(backtest_dir)) return(NA_character_)
  files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0) return(NA_character_)
  finfo <- file.info(files)
  files[order(finfo$mtime, decreasing = TRUE)][1]
}

.last_successful_cal_info <- function(log_file = if (exists("AUTO_RETRAIN_LOG_FILE")) as.character(AUTO_RETRAIN_LOG_FILE) else file.path("run_logs", "retraining_log.csv"),
                                      as_of_date = NULL) {
  as_of_date <- suppressWarnings(as.Date(as_of_date))
  if (length(as_of_date) != 1L || is.na(as_of_date)) {
    as_of_date <- as.Date(Sys.time(), tz = "UTC")
  }
  out <- list(
    has_success = FALSE,
    last_success_date = as.Date(NA),
    days_since_last_success = NA_integer_,
    resolved_rows_at_success = NA_integer_,
    train_rows_at_success = NA_integer_,
    timestamp_utc = NA_character_,
    message = NA_character_
  )
  if (!nzchar(as.character(log_file %||% "")) || !file.exists(log_file)) return(out)

  df <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(out)

  success <- if ("success" %in% names(df)) {
    tolower(trimws(as.character(df$success %||% ""))) %in% c("true", "t", "1", "yes")
  } else {
    rep(FALSE, nrow(df))
  }
  if (!any(success, na.rm = TRUE)) return(out)

  ts <- if ("timestamp_utc" %in% names(df)) suppressWarnings(as.POSIXct(as.character(df$timestamp_utc), tz = "UTC")) else rep(as.POSIXct(NA), nrow(df))
  ord <- seq_len(nrow(df))
  ord <- order(is.na(ts), ts, ord)
  df <- df[ord, , drop = FALSE]
  success <- success[ord]
  ts <- ts[ord]
  last_idx <- tail(which(success %in% TRUE), 1)
  if (length(last_idx) != 1L) return(out)

  row <- df[last_idx, , drop = FALSE]
  row_ts <- ts[[last_idx]]
  row_date <- if (!is.na(row_ts)) as.Date(row_ts, tz = "UTC") else as.Date(NA)

  out$has_success <- TRUE
  out$last_success_date <- row_date
  out$days_since_last_success <- if (!is.na(row_date)) as.integer(as_of_date - row_date) else NA_integer_
  out$resolved_rows_at_success <- if ("resolved_rows" %in% names(row)) suppressWarnings(as.integer(row$resolved_rows[[1]])) else NA_integer_
  out$train_rows_at_success <- if ("train_rows" %in% names(row)) suppressWarnings(as.integer(row$train_rows[[1]])) else NA_integer_
  out$timestamp_utc <- if ("timestamp_utc" %in% names(row)) as.character(row$timestamp_utc[[1]] %||% NA_character_) else NA_character_
  out$message <- if ("message" %in% names(row)) as.character(row$message[[1]] %||% NA_character_) else NA_character_
  out
}

should_trigger_proactive_recal <- function(backtest_meta,
                                           reactive_retrain_succeeded = FALSE,
                                           log_file = if (exists("AUTO_RETRAIN_LOG_FILE")) as.character(AUTO_RETRAIN_LOG_FILE) else file.path("run_logs", "retraining_log.csv"),
                                           as_of_date = NULL) {
  as_of_date <- suppressWarnings(as.Date(as_of_date))
  if (length(as_of_date) != 1L || is.na(as_of_date)) {
    as_of_date <- as.Date(Sys.time(), tz = "UTC")
  }
  out <- list(
    trigger = FALSE,
    reason = "Proactive recalibration disabled.",
    as_of_date = as_of_date,
    current_resolved_rows = as.integer(NA),
    min_total_resolved = as.integer(if (exists("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED")) PROACTIVE_RECAL_MIN_TOTAL_RESOLVED else 200L),
    min_new_resolved = as.integer(if (exists("PROACTIVE_RECAL_MIN_NEW_RESOLVED")) PROACTIVE_RECAL_MIN_NEW_RESOLVED else 50L),
    stale_days = as.integer(if (exists("PROACTIVE_RECAL_STALE_DAYS")) PROACTIVE_RECAL_STALE_DAYS else 3L),
    last_success_date = as.Date(NA),
    days_since_last_success = NA_integer_,
    new_resolved_since_last = NA_integer_
  )

  enabled <- if (exists("PROACTIVE_RECAL_ENABLED")) isTRUE(PROACTIVE_RECAL_ENABLED) else TRUE
  if (!enabled) {
    out$reason <- "PROACTIVE_RECAL_ENABLED=FALSE"
    return(out)
  }
  if (isTRUE(reactive_retrain_succeeded)) {
    out$reason <- "Reactive retraining already succeeded on this run; skipping proactive recalibration."
    return(out)
  }

  resolved_rows <- suppressWarnings(as.integer(backtest_meta$resolved_non_push %||% backtest_meta$resolved_rows %||% 0L))
  if (is.na(resolved_rows)) resolved_rows <- 0L
  out$current_resolved_rows <- resolved_rows
  min_total <- suppressWarnings(as.integer(out$min_total_resolved %||% 200L))
  min_new <- suppressWarnings(as.integer(out$min_new_resolved %||% 50L))
  stale_days <- suppressWarnings(as.integer(out$stale_days %||% 3L))
  if (is.na(min_total) || min_total < 1L) min_total <- 200L
  if (is.na(min_new) || min_new < 1L) min_new <- 50L
  if (is.na(stale_days) || stale_days < 1L) stale_days <- 3L
  out$min_total_resolved <- min_total
  out$min_new_resolved <- min_new
  out$stale_days <- stale_days

  if (resolved_rows < min_total) {
    out$reason <- sprintf("Resolved rows %d < PROACTIVE_RECAL_MIN_TOTAL_RESOLVED %d", resolved_rows, min_total)
    return(out)
  }

  last_ok <- .last_successful_cal_info(log_file = log_file, as_of_date = as_of_date)
  out$last_success_date <- as.Date(last_ok$last_success_date %||% as.Date(NA))
  out$days_since_last_success <- suppressWarnings(as.integer(last_ok$days_since_last_success %||% NA_integer_))
  last_resolved <- suppressWarnings(as.integer(last_ok$resolved_rows_at_success %||% NA_integer_))
  out$new_resolved_since_last <- if (!is.na(last_resolved)) suppressWarnings(as.integer(resolved_rows - last_resolved)) else NA_integer_

  if (!isTRUE(last_ok$has_success)) {
    out$trigger <- TRUE
    out$reason <- sprintf("No successful calibration logged; resolved rows %d >= min %d", resolved_rows, min_total)
    return(out)
  }

  stale_trigger <- !is.na(out$days_since_last_success) && out$days_since_last_success >= stale_days
  new_rows_trigger <- !is.na(out$new_resolved_since_last) && out$new_resolved_since_last >= min_new

  if (stale_trigger || new_rows_trigger) {
    reasons <- character(0)
    if (stale_trigger) {
      reasons <- c(reasons, sprintf("last successful calibration is stale (%d days >= %d)", out$days_since_last_success, stale_days))
    }
    if (new_rows_trigger) {
      reasons <- c(reasons, sprintf("new resolved rows since last success = %d >= %d", out$new_resolved_since_last, min_new))
    }
    out$trigger <- TRUE
    out$reason <- paste(reasons, collapse = "; ")
    return(out)
  }

  out$reason <- sprintf(
    "No proactive trigger (as_of=%s): days_since_last_success=%s (< %d) and new_resolved_since_last=%s (< %d)",
    as.character(as_of_date),
    ifelse(is.na(out$days_since_last_success), "NA", as.character(out$days_since_last_success)),
    stale_days,
    ifelse(is.na(out$new_resolved_since_last), "NA", as.character(out$new_resolved_since_last)),
    min_new
  )
  out
}

validate_publish_readiness <- function(results, backtest_meta = NULL) {
  if (!exists("evaluate_publish_policy", mode = "function")) {
    return(list(
      state = "C",
      execution_enabled = FALSE,
      execution_enabled_player_props = FALSE,
      execution_enabled_team_markets = FALSE,
      staking_enabled = FALSE,
      recommendations_enabled = FALSE,
      domain_states = list(player_props = "C", team_markets = "C", overall = "C"),
      domain_execution_gate_reasons_player_props = "publish_policy unavailable",
      domain_execution_gate_reasons_team_markets = "publish_policy unavailable",
      structural_reasons = "publish_policy unavailable",
      structural_failures = "publish_policy unavailable",
      execution_gate_reasons = "[ARTIFACT_STALE] publish_policy unavailable",
      advisory = character(),
      advisory_reasons = character(),
      coverage_pct = NA_real_,
      benchmark_pct = NA_real_,
      coverage_by_game = tibble::tibble(),
      disabled_markets = tibble::tibble(),
      validation_ok = TRUE,
      validation_checks = tibble::tibble(),
      windows = tibble::tibble(),
      governance_rows = tibble::tibble(),
      dq_rows = tibble::tibble(),
      compatibility_rows = tibble::tibble(),
      compatibility_summary = list(enabled = FALSE, scope = "pregame", message = "publish_policy unavailable"),
      compatibility_report = list(game_metrics = tibble::tibble(), side_mix_metrics = tibble::tibble(), baseline_stats = tibble::tibble())
    ))
  }
  policy <- evaluate_publish_policy(
    results = results,
    run_date = run_date,
    schedule_date_used = as.Date(results$schedule_date_used %||% run_date),
    user_supplied_date = isTRUE(user_supplied_date),
    backtest_meta = backtest_meta,
    policy_scope = "pregame"
  )
  if (identical(policy$state, "C")) {
    msg <- paste(unique(policy$structural_reasons %||% "Structural publish failure"), collapse = "; ")
    stop(sprintf("[PUBLISH_BLOCK] State C hard-fail: %s", msg))
  }
  policy
}

build_no_games_publish_policy <- function(availability_reason = NA_character_) {
  availability_msg <- if (!is.na(availability_reason) && nzchar(availability_reason)) availability_reason else "No games available."
  market_governance <- list(
    ok = FALSE,
    critical = character(),
    reasons = "[ARTIFACT_STALE] Market governance module unavailable.",
    codes = "ARTIFACT_STALE",
    raw_probability_defect_count = NA_integer_,
    blocked_segment_count = NA_integer_,
    artifacts = list(
      core = tibble::tibble(),
      segments = tibble::tibble(),
      weights = tibble::tibble(),
      defects = tibble::tibble(),
      tier = tibble::tibble(),
      risk = tibble::tibble()
    )
  )
  if (exists("write_market_governance_artifacts", mode = "function") &&
      exists("market_governance_gate", mode = "function")) {
    bt_for_governance <- tryCatch({
      if (exists(".pp_load_backtest_history", mode = "function")) .pp_load_backtest_history() else tibble::tibble()
    }, error = function(e) tibble::tibble())
    market_artifacts <- tryCatch(
      write_market_governance_artifacts(
        bt = bt_for_governance,
        player_props = tibble::tibble(),
        output_dir = if (exists("OUTPUT_DIR")) as.character(OUTPUT_DIR) else "output",
        clv_log_file = if (exists("CLV_LOG_FILE")) as.character(CLV_LOG_FILE) else file.path("run_logs", "clv_log.csv")
      ),
      error = function(e) {
        list(
          core = tibble::tibble(scope = "overall", n = 0L, model_brier = NA_real_, market_brier = NA_real_),
          segments = tibble::tibble(Segment = "overall", n = 0L, Action = "BLOCK"),
          weights = tibble::tibble(stat = "overall", selected_w = 0, selected_by = "artifact_error"),
          defects = tibble::tibble(),
          tier = tibble::tibble(tier = "missing", n = 0L, verdict = "BLOCK", reason = conditionMessage(e)),
          risk = tibble::tibble(metric = "market_governance_error", value = conditionMessage(e))
        )
      }
    )
    market_governance <- market_governance_gate(market_artifacts)
  }
  no_games_reasons <- unique(c(availability_msg, market_governance$reasons %||% character()))
  structural_reasons <- unique(as.character(market_governance$critical %||% character()))
  state <- if (length(structural_reasons) > 0L) "C" else "B"
  gate_codes <- unique(as.character(c(market_governance$codes %||% character())))
  core <- tibble::as_tibble((market_governance$artifacts %||% list())$core %||% tibble::tibble())
  core_row <- if (nrow(core) > 0L && "scope" %in% names(core)) core[core$scope == "overall", , drop = FALSE] else tibble::tibble()
  if (nrow(core_row) == 0L && nrow(core) > 0L) core_row <- core[1, , drop = FALSE]
  .core_fmt <- function(nm, fmt = "%.6f") {
    if (nrow(core_row) == 0L || !nm %in% names(core_row)) return("Unavailable")
    v <- suppressWarnings(as.numeric(core_row[[nm]][[1]]))
    if (!is.finite(v)) "Unavailable" else sprintf(fmt, v)
  }
  governance_rows <- tibble::tibble(
    metric = c(
      "Model Verdict",
      "Market Edge Gate",
      "Model Brier vs Market Brier",
      "Model LogLoss vs Market LogLoss",
      "Brier Skill vs Market",
      "ECE",
      "Calibration Slope",
      "Raw Probability Defect Count",
      "Blocked Segment Count",
      "Staking Block Reasons"
    ),
    value = c(
      ifelse(isTRUE(market_governance$ok), "TRADE", ifelse(length(structural_reasons) > 0L, "BLOCK", "WATCH")),
      ifelse(isTRUE(market_governance$ok), "PASS", "FAIL"),
      sprintf("%s vs %s", .core_fmt("model_brier"), .core_fmt("market_brier")),
      sprintf("%s vs %s", .core_fmt("model_logloss"), .core_fmt("market_logloss")),
      .core_fmt("brier_skill_vs_market"),
      .core_fmt("ece"),
      .core_fmt("calibration_slope"),
      as.character(market_governance$raw_probability_defect_count %||% NA_integer_),
      as.character(market_governance$blocked_segment_count %||% NA_integer_),
      paste(no_games_reasons, collapse = " | ")
    )
  )
  list(
    state = state,
    execution_enabled = FALSE,
    execution_enabled_player_props = FALSE,
    execution_enabled_team_markets = FALSE,
    staking_enabled = FALSE,
    recommendations_enabled = FALSE,
    domain_states = list(player_props = state, team_markets = state, overall = state),
    domain_execution_gate_reasons_player_props = no_games_reasons,
    domain_execution_gate_reasons_team_markets = no_games_reasons,
    structural_reasons = structural_reasons,
    structural_failures = structural_reasons,
    execution_gate_reasons = no_games_reasons,
    execution_gate_codes = gate_codes,
    advisory = character(),
    advisory_reasons = character(),
    coverage_pct = NA_real_,
    benchmark_pct = NA_real_,
    coverage_by_game = tibble::tibble(),
    disabled_markets = tibble::tibble(),
    validation_ok = TRUE,
    validation_checks = tibble::tibble(),
    windows = tibble::tibble(),
    governance_rows = governance_rows,
    dq_rows = tibble::tibble(),
    compatibility_rows = tibble::tibble(),
    compatibility_summary = list(enabled = TRUE, scope = "pregame", message = "No games available."),
    compatibility_report = list(game_metrics = tibble::tibble(), side_mix_metrics = tibble::tibble(), baseline_stats = tibble::tibble()),
    market_governance = market_governance,
    model_verdict = ifelse(isTRUE(market_governance$ok), "TRADE", ifelse(length(structural_reasons) > 0L, "BLOCK", "WATCH")),
    staking_block_reasons = no_games_reasons,
    raw_probability_defect_count = as.integer(market_governance$raw_probability_defect_count %||% 0L),
    blocked_segment_count = as.integer(market_governance$blocked_segment_count %||% 0L)
  )
}

.pick_first_existing_col <- function(df, candidates) {
  hit <- intersect(candidates, names(df))
  if (length(hit) == 0) return(NA_character_)
  hit[[1]]
}

classify_publish_gate_causes <- function(policy, results = NULL) {
  reasons <- tolower(as.character(policy$execution_gate_reasons %||% character()))
  categories <- character(0)

  if (length(reasons) == 0) return(categories)
  if (any(grepl("rolling brier|rolling logloss", reasons))) {
    categories <- c(categories, "predictive_drift")
  }
  if (any(grepl("rolling clv", reasons))) {
    categories <- c(categories, "market_alignment_drift")
  }
  if (any(grepl("calibration slope|calibration intercept|validation failed", reasons))) {
    categories <- c(categories, "calibration_drift")
  }
  if (any(grepl("retraining pending", reasons))) {
    categories <- c(categories, "calibration_drift")
  }
  if (any(grepl("coverage|benchmark book|missing market|odds provider", reasons))) {
    categories <- c(categories, "data_mapping_or_feed")
  }
  if (any(grepl("backtest rows too low|resolved outcomes too low|rolling validation has no rows", reasons))) {
    categories <- c(categories, "historical_data_gap")
  }
  if (is.null(results)) return(unique(categories))

  ## Supplemental data-quality signal for unknown player teams in prop feed.
  pp <- tryCatch({
    do.call(rbind, lapply(results$results %||% list(), function(g) g$prop_probs %||% NULL))
  }, error = function(e) NULL)
  if (!is.null(pp) && is.data.frame(pp) && nrow(pp) > 0 && "team" %in% names(pp)) {
    unk_n <- sum(toupper(trimws(as.character(pp$team))) %in% c("UNK", "UNKNOWN"), na.rm = TRUE)
    if (unk_n > 0) categories <- c(categories, "data_mapping_or_feed")
  }

  unique(categories)
}

should_trigger_auto_retraining <- function(policy, cause_categories, attempt_n = 0L) {
  enabled <- if (exists("AUTO_RETRAIN_ON_GOVERNANCE_FAIL")) isTRUE(AUTO_RETRAIN_ON_GOVERNANCE_FAIL) else TRUE
  max_attempts <- if (exists("AUTO_RETRAIN_MAX_ATTEMPTS")) suppressWarnings(as.integer(AUTO_RETRAIN_MAX_ATTEMPTS)) else 1L
  if (!enabled) return(FALSE)
  if (is.na(max_attempts) || max_attempts < 1L) return(FALSE)
  if (attempt_n >= max_attempts) return(FALSE)
  if (!identical(as.character(policy$state %||% "A"), "B")) return(FALSE)

  retrain_causes <- c("predictive_drift", "market_alignment_drift", "calibration_drift")
  any(cause_categories %in% retrain_causes)
}

run_retraining_pipeline <- function(backtest_file, policy = NULL) {
  out <- list(
    attempted = TRUE,
    success = FALSE,
    message = NA_character_,
    models = 0L,
    train_rows = 0L,
    resolved_rows = 0L,
    push_rows = 0L,
    push_rate = NA_real_,
    rolling_from = as.Date(NA),
    span_days = NA_integer_,
    pending_due_span = FALSE,
    model_dir = NA_character_,
    index_file = NA_character_,
    index_hash = NA_character_
  )
  log_file <- if (exists("AUTO_RETRAIN_LOG_FILE")) as.character(AUTO_RETRAIN_LOG_FILE) else file.path("run_logs", "retraining_log.csv")

  .write_retrain_log <- function(out_state) {
    if (!nzchar(log_file)) return(invisible(NULL))
    dir.create(dirname(log_file), recursive = TRUE, showWarnings = FALSE)
    msg <- tolower(trimws(as.character(out_state$message %||% "")))
    is_skip <- nzchar(msg) && grepl("^retraining skipped", msg)
    skip_reason <- dplyr::case_when(
      !is_skip ~ NA_character_,
      grepl("span", msg) ~ "insufficient_span",
      grepl("resolved backtest rows", msg) ~ "insufficient_resolved_rows",
      grepl("training window too small", msg) ~ "training_window_too_small",
      grepl("schema", msg) ~ "schema_missing",
      grepl("integrity audit", msg) ~ "integrity_failed",
      TRUE ~ "other_skip"
    )
    pending_due_span <- is_skip && identical(skip_reason, "insufficient_span")
    row <- tibble::tibble(
      timestamp_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      backtest_file = backtest_file,
      success = isTRUE(out_state$success),
      models = as.integer(out_state$models %||% 0L),
      train_rows = as.integer(out_state$train_rows %||% 0L),
      resolved_rows = as.integer(out_state$resolved_rows %||% 0L),
      push_rows = as.integer(out_state$push_rows %||% 0L),
      push_rate = suppressWarnings(as.numeric(out_state$push_rate %||% NA_real_)),
      rolling_from = as.character(out_state$rolling_from %||% as.Date(NA)),
      span_days = suppressWarnings(as.integer(out_state$span_days %||% NA_integer_)),
      is_skip = isTRUE(is_skip),
      skip_reason = as.character(skip_reason),
      pending_due_span = isTRUE(out_state$pending_due_span) || isTRUE(pending_due_span),
      event_type = "retrain_attempt",
      message = as.character(out_state$message %||% NA_character_)
    )
    if (file.exists(log_file)) {
      old <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
      if (!is.null(old) && is.data.frame(old) && nrow(old) > 0) {
        old_tbl <- tibble::as_tibble(old)
        ## Prevent repeated identical skip-attempt rows for the same UTC day/same backtest context.
        if (isTRUE(row$is_skip[[1]])) {
          last <- old_tbl %>% tail(1)
          last_is_skip <- tolower(as.character(last$is_skip[[1]] %||% "")) %in% c("true", "t", "1", "yes")
          same_file <- identical(as.character(last$backtest_file[[1]] %||% ""), as.character(row$backtest_file[[1]] %||% ""))
          same_reason <- identical(as.character(last$skip_reason[[1]] %||% ""), as.character(row$skip_reason[[1]] %||% ""))
          last_ts <- suppressWarnings(as.POSIXct(as.character(last$timestamp_utc[[1]] %||% NA_character_), tz = "UTC"))
          curr_ts <- suppressWarnings(as.POSIXct(as.character(row$timestamp_utc[[1]] %||% NA_character_), tz = "UTC"))
          same_utc_day <- !is.na(last_ts) && !is.na(curr_ts) &&
            identical(as.character(as.Date(last_ts, tz = "UTC")), as.character(as.Date(curr_ts, tz = "UTC")))
          if (isTRUE(last_is_skip) && isTRUE(same_file) && isTRUE(same_reason) && isTRUE(same_utc_day)) {
            return(invisible(NULL))
          }
        }
        row <- dplyr::bind_rows(old_tbl, row)
      }
    }
    tryCatch(utils::write.csv(row, log_file, row.names = FALSE), error = function(e) NULL)
    invisible(NULL)
  }
  on.exit(.write_retrain_log(out), add = TRUE)

  if (is.na(backtest_file) || !nzchar(backtest_file) || !file.exists(backtest_file)) {
    out$message <- "Retraining skipped: backtest CSV unavailable."
    return(out)
  }

  if (!exists("fit_gating_calibration_models", mode = "function")) {
    tryCatch(source(file.path("R", "gating_calibration.R")), error = function(e) NULL)
  }
  if (!exists("fit_gating_calibration_models", mode = "function")) {
    out$message <- "Retraining skipped: gating calibration fitting function unavailable."
    return(out)
  }

  bt <- tryCatch(utils::read.csv(backtest_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(bt) || nrow(bt) == 0) {
    out$message <- "Retraining skipped: backtest CSV is empty."
    return(out)
  }

  if (exists("audit_backtest_integrity", mode = "function")) {
    integrity <- tryCatch(
      audit_backtest_integrity(
        backtest_df = bt,
        backtest_file = backtest_file,
        resolve_label_sample = TRUE,
        write_log = TRUE
      ),
      error = function(e) {
        list(
          ok = FALSE,
          critical_messages = sprintf("Integrity audit failed: %s", conditionMessage(e)),
          warning_messages = character()
        )
      }
    )
    if (!isTRUE(integrity$ok)) {
      out$message <- paste(
        c("Retraining skipped: integrity audit failed.",
          as.character(integrity$critical_messages %||% character())),
        collapse = " "
      )
      return(out)
    }
    if (length(integrity$warning_messages %||% character()) > 0) {
      base_msg <- as.character(out$message %||% "")
      if (is.na(base_msg)) base_msg <- ""
      out$message <- trimws(paste(c(base_msg, as.character(integrity$warning_messages)), collapse = " "))
    }
  }

  date_col <- .pick_first_existing_col(bt, c("game_date", "date"))
  stat_col <- .pick_first_existing_col(bt, c("stat", "stat_type"))
  ## Sprint 20: Train gating calibration on raw model probs (pre-market-blend)
  ## to prevent double-counting market information. Older backtests may only
  ## have blended_prob_over; fallback chain preserves backward compatibility.
  pred_col <- .pick_first_existing_col(bt, c("prob_over_cal", "prob_over", "blended_prob_over", "prob_over_recal"))
  if (is.na(date_col) || is.na(stat_col) || is.na(pred_col) || !"actual_over" %in% names(bt)) {
    out$message <- "Retraining skipped: backtest schema missing required columns."
    return(out)
  }

  pred_df <- tibble::tibble(
    game_date = as.Date(bt[[date_col]]),
    stat_type = tolower(as.character(bt[[stat_col]])),
    pred = suppressWarnings(as.numeric(bt[[pred_col]])),
    actual = suppressWarnings(as.numeric(bt$actual_over))
  )
  source_col <- .pick_first_existing_col(bt, c("source", "prop_source", "line_source"))
  if (!is.na(source_col)) {
    pred_df$source <- tolower(trimws(as.character(bt[[source_col]])))
  }
  if ("actual_push" %in% names(bt)) {
    push <- suppressWarnings(as.integer(bt$actual_push))
    out$push_rows <- as.integer(sum(!is.na(push) & push == 1L, na.rm = TRUE))
    pred_df$actual[!is.na(push) & push == 1L] <- NA_real_
    out$push_rate <- if (nrow(bt) > 0) out$push_rows / nrow(bt) else NA_real_
  }
  pred_df <- pred_df[!is.na(pred_df$game_date) & !is.na(pred_df$pred) & !is.na(pred_df$actual) & pred_df$actual %in% c(0, 1) & !is.na(pred_df$stat_type) & nzchar(pred_df$stat_type), , drop = FALSE]
  ## Source exclusion: remove synthetic/non-real data from training.
  ## All calibration training uses only real market-sourced data.
  exclude_src <- c("synthetic_historical", "synthetic",
                   "snapshot_archive")
  if ("source" %in% names(pred_df)) {
    src_col <- tolower(trimws(as.character(pred_df$source)))
    keep_mask <- is.na(src_col) | !(src_col %in% exclude_src)
    excluded_n <- sum(!keep_mask, na.rm = TRUE)
    if (excluded_n > 0) {
      log_info("Retraining: excluded %d/%d non-real rows",
               excluded_n, nrow(pred_df))
    }
    pred_df <- pred_df[keep_mask, , drop = FALSE]
  }
  pred_df$pred <- pmin(pmax(pred_df$pred, 1e-6), 1 - 1e-6)
  out$resolved_rows <- as.integer(nrow(pred_df))

  min_rows <- if (exists("AUTO_RETRAIN_MIN_ROWS")) suppressWarnings(as.integer(AUTO_RETRAIN_MIN_ROWS)) else 250L
  min_resolved <- if (exists("AUTO_RETRAIN_MIN_RESOLVED")) suppressWarnings(as.integer(AUTO_RETRAIN_MIN_RESOLVED)) else 150L
  min_span_days <- if (exists("AUTO_RETRAIN_MIN_SPAN_DAYS")) suppressWarnings(as.integer(AUTO_RETRAIN_MIN_SPAN_DAYS)) else 30L
  if (is.na(min_rows) || min_rows < 1L) min_rows <- 250L
  if (is.na(min_resolved) || min_resolved < 1L) min_resolved <- 150L
  if (is.na(min_span_days) || min_span_days < 1L) min_span_days <- 30L

  if (nrow(pred_df) < min_rows || out$resolved_rows < min_resolved) {
    out$message <- sprintf(
      "Retraining skipped: insufficient resolved backtest rows (%d; min rows=%d, min resolved=%d).",
      out$resolved_rows, min_rows, min_resolved
    )
    return(out)
  }

  rolling_from <- as.Date(NA)
  if (!is.null(policy) && is.data.frame(policy$windows) && nrow(policy$windows) > 0 && "window" %in% names(policy$windows) && "from" %in% names(policy$windows)) {
    rr <- policy$windows[policy$windows$window == "rolling", , drop = FALSE]
    if (nrow(rr) > 0) rolling_from <- as.Date(rr$from[[1]])
  }
  out$rolling_from <- rolling_from

  train_df <- pred_df
  exclude_roll <- if (exists("AUTO_RETRAIN_EXCLUDE_ROLLING_WINDOW")) isTRUE(AUTO_RETRAIN_EXCLUDE_ROLLING_WINDOW) else TRUE
  if (exclude_roll && !is.na(rolling_from)) {
    prior_df <- pred_df[pred_df$game_date < rolling_from, , drop = FALSE]
    if (nrow(prior_df) >= min_rows) {
      train_df <- prior_df
    }
  }
  out$train_rows <- as.integer(nrow(train_df))
  if (nrow(train_df) < min_rows) {
    out$message <- sprintf("Retraining skipped: training window too small after split (%d < %d).", nrow(train_df), min_rows)
    return(out)
  }
  span_days <- suppressWarnings(as.integer(max(train_df$game_date, na.rm = TRUE) - min(train_df$game_date, na.rm = TRUE) + 1L))
  out$span_days <- span_days
  if (is.na(span_days) || span_days < min_span_days) {
    span_show <- ifelse(is.na(span_days), 0L, span_days)
    out$pending_due_span <- TRUE
    out$message <- sprintf("Retraining skipped: insufficient training date span (%d < %d days).", span_show, min_span_days)
    return(out)
  }

  model_dir <- if (exists("GATING_CALIBRATION_MODEL_DIR")) as.character(GATING_CALIBRATION_MODEL_DIR) else file.path("calibration", "calibration_models", "gating")
  if (!nzchar(model_dir)) model_dir <- file.path("calibration", "calibration_models", "gating")
  dir.create(model_dir, recursive = TRUE, showWarnings = FALSE)
  out$model_dir <- model_dir

  idx <- tryCatch(
    fit_gating_calibration_models(
      predictions_df = train_df,
      output_dir = model_dir,
      stat_col = "stat_type",
      pred_col = "pred",
      actual_col = "actual",
      date_col = "game_date",
      methods = if (exists("GATING_CALIBRATION_METHODS")) as.character(GATING_CALIBRATION_METHODS) else c("logistic", "beta")
    ),
    error = function(e) {
      out$message <<- sprintf("Retraining failed: %s", conditionMessage(e))
      tibble::tibble()
    }
  )

  ## Validate fitted models are actually usable for prediction.
  if (is.data.frame(idx) && nrow(idx) > 0 && exists("predict_gating_calibrator", mode = "function")) {
    valid <- logical(nrow(idx))
    for (i in seq_len(nrow(idx))) {
      mf <- as.character(idx$model_file[[i]] %||% "")
      if (!nzchar(mf) || !file.exists(mf)) {
        valid[i] <- FALSE
        next
      }
      valid[i] <- isTRUE(tryCatch({
        cal <- readRDS(mf)
        p <- predict_gating_calibrator(cal, c(0.25, 0.50, 0.75))
        all(is.finite(p)) && all(p >= 0) && all(p <= 1)
      }, error = function(e) FALSE))
    }
    idx <- idx[valid, , drop = FALSE]
    tryCatch(saveRDS(idx, file.path(model_dir, "gating_calibration_index.rds")), error = function(e) NULL)
  }

  out$index_file <- file.path(model_dir, "gating_calibration_index.rds")
  out$index_hash <- tryCatch({
    if (!file.exists(out$index_file)) return(NA_character_)
    if (requireNamespace("digest", quietly = TRUE)) {
      digest::digest(file = out$index_file, algo = "sha1")
    } else {
      as.character(file.info(out$index_file)$mtime)
    }
  }, error = function(e) NA_character_)

  out$models <- as.integer(if (is.data.frame(idx)) nrow(idx) else 0L)
  out$success <- out$models > 0
  if (is.na(out$message) || !nzchar(as.character(out$message))) {
    out$message <- if (out$success) {
      sprintf("Retraining completed: %d gating calibration model(s) fit.", out$models)
    } else {
      "Retraining completed but produced no gating calibration models."
    }
  }

  out
}

append_retraining_telemetry <- function(policy, retrain_info, cause_categories = character()) {
  if (is.null(policy)) return(policy)
  gov <- policy$governance_rows %||% tibble::tibble(metric = character(), value = character())
  if (!all(c("metric", "value") %in% names(gov))) gov <- tibble::tibble(metric = character(), value = character())

  cause_msg <- if (length(cause_categories) > 0) paste(unique(cause_categories), collapse = ", ") else "none_detected"
  retrain_state <- if (!isTRUE(retrain_info$attempted)) "not_attempted" else if (isTRUE(retrain_info$success)) "success" else "failed"

  gov_add <- tibble::tibble(
    metric = c(
      "Gate Cause Assessment",
      "Auto Retraining Triggered",
      "Auto Retraining Result",
      "Auto Retraining Models",
      "Auto Retraining Train Rows",
      "Auto Retraining Push Rows",
      "Auto Retraining Push Rate"
    ),
    value = c(
      cause_msg,
      ifelse(isTRUE(retrain_info$triggered), "yes", "no"),
      retrain_state,
      as.character(as.integer(retrain_info$models %||% 0L)),
      as.character(as.integer(retrain_info$train_rows %||% 0L)),
      as.character(as.integer(retrain_info$push_rows %||% 0L)),
      ifelse(!is.na(suppressWarnings(as.numeric(retrain_info$push_rate %||% NA_real_))),
             sprintf("%.4f", suppressWarnings(as.numeric(retrain_info$push_rate %||% NA_real_))), "NA")
    )
  )
  if (!is.null(retrain_info$message) && nzchar(as.character(retrain_info$message))) {
    gov_add <- dplyr::bind_rows(gov_add, tibble::tibble(metric = "Auto Retraining Notes", value = as.character(retrain_info$message)))
  }
  policy$governance_rows <- dplyr::bind_rows(gov, gov_add)

  dq <- policy$dq_rows %||% tibble::tibble(severity = character(), category = character(), message = character())
  if (!all(c("severity", "category", "message") %in% names(dq))) {
    dq <- tibble::tibble(severity = character(), category = character(), message = character())
  }
  if (isTRUE(retrain_info$attempted) && !isTRUE(retrain_info$success)) {
    dq <- dplyr::bind_rows(dq, tibble::tibble(
      severity = "warning",
      category = "auto_retraining",
      message = as.character(retrain_info$message %||% "Automatic retraining attempt failed.")
    ))
  }
  policy$dq_rows <- dq
  policy
}

append_prop_coverage_telemetry <- function(policy, results = NULL) {
  if (is.null(policy)) return(policy)
  gov <- policy$governance_rows %||% tibble::tibble(metric = character(), value = character())
  if (!all(c("metric", "value") %in% names(gov))) gov <- tibble::tibble(metric = character(), value = character())

  cov_tbl <- as_tibble(policy$coverage_by_game %||% tibble())
  gate_num <- if (nrow(cov_tbl) > 0 && "required_complete" %in% names(cov_tbl)) {
    suppressWarnings(as.integer(sum(as.logical(cov_tbl$required_complete), na.rm = TRUE)))
  } else {
    NA_integer_
  }
  gate_den <- if (nrow(cov_tbl) > 0) suppressWarnings(as.integer(nrow(cov_tbl))) else NA_integer_
  gate_pct <- if (!is.na(gate_num) && !is.na(gate_den) && gate_den > 0) gate_num / gate_den else NA_real_
  missing_games <- if (nrow(cov_tbl) > 0 && all(c("game_id", "required_complete", "missing_markets") %in% names(cov_tbl))) {
    miss <- cov_tbl %>%
      filter(!as.logical(required_complete)) %>%
      mutate(
        game_id = as.character(game_id),
        missing_markets = as.character(missing_markets %||% "")
      )
    if (nrow(miss) > 0) {
      paste(sprintf("%s[%s]", miss$game_id, ifelse(nzchar(miss$missing_markets), miss$missing_markets, "none")), collapse = "; ")
    } else {
      "none"
    }
  } else {
    "unavailable"
  }

  prop_cov <- results$prop_market_coverage %||% list()
  req_stats <- as.character(prop_cov$required_stats %||% c("points", "rebounds", "assists"))
  req_stats <- req_stats[!is.na(req_stats) & nzchar(req_stats)]
  req_stats_line <- if (length(req_stats) > 0) paste(req_stats, collapse = ",") else "points,rebounds,assists"

  fmt_counts <- function(tbl, key_col, value_col = "rows") {
    tt <- as_tibble(tbl %||% tibble())
    if (nrow(tt) == 0 || !all(c(key_col, value_col) %in% names(tt))) return("none")
    key <- as.character(tt[[key_col]] %||% "")
    val <- suppressWarnings(as.integer(tt[[value_col]] %||% 0L))
    keep <- !is.na(key) & nzchar(key) & !is.na(val)
    key <- key[keep]
    val <- val[keep]
    if (length(key) == 0) return("none")
    paste(sprintf("%s=%d", key, val), collapse = "; ")
  }

  source_counts <- fmt_counts(prop_cov$source_breakdown, "source", "rows")
  book_counts <- fmt_counts(prop_cov$book_breakdown, "bookmaker", "rows")
  backfill_counts <- fmt_counts(prop_cov$backfilled_by_source, "source", "backfilled_rows")

  gov_add <- tibble::tibble(
    metric = c(
      "Coverage Breakdown Denominator Definition",
      "Coverage Breakdown Numerator Definition",
      "Coverage Breakdown Required Stats",
      "Coverage Breakdown Gate Fraction",
      "Coverage Breakdown Gate Percent",
      "Coverage Breakdown Missing Games",
      "Coverage Breakdown Prop Sources",
      "Coverage Breakdown Prop Books",
      "Coverage Breakdown Backfill"
    ),
    value = c(
      "Denominator = non-live scheduled games in publish coverage_by_game.",
      "Numerator = games where publish-policy required_complete=TRUE (required markets + primary book).",
      req_stats_line,
      ifelse(!is.na(gate_num) && !is.na(gate_den), sprintf("%d/%d", gate_num, gate_den), "NA"),
      ifelse(!is.na(gate_pct), sprintf("%.1f%%", gate_pct * 100), "NA"),
      missing_games,
      source_counts,
      book_counts,
      backfill_counts
    )
  )
  policy$governance_rows <- dplyr::bind_rows(gov, gov_add)

  message(sprintf(
    "Coverage breakdown telemetry: gate=%s | sources=%s | books=%s | backfill=%s",
    ifelse(!is.na(gate_num) && !is.na(gate_den), sprintf("%d/%d", gate_num, gate_den), "NA"),
    source_counts, book_counts, backfill_counts
  ))

  policy
}

.parse_dated_files <- function(dir_path, pattern, date_regex) {
  if (is.null(dir_path) || !nzchar(as.character(dir_path)) || !dir.exists(dir_path)) return(as.Date(character()))
  files <- list.files(dir_path, pattern = pattern, full.names = FALSE)
  if (length(files) == 0) return(as.Date(character()))
  d <- as.Date(sub(date_regex, "\\1", files))
  d[!is.na(d)]
}

append_backfill_log <- function(entry,
                                log_file = if (exists("BACKTEST_BACKFILL_LOG_FILE")) as.character(BACKTEST_BACKFILL_LOG_FILE) else file.path("run_logs", "backfill_log.csv")) {
  if (is.null(entry) || !is.list(entry) || !nzchar(as.character(log_file %||% ""))) return(invisible(NULL))
  dir.create(dirname(log_file), recursive = TRUE, showWarnings = FALSE)
  row <- tibble::tibble(
    timestamp_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    end_date = as.character(entry$end_date %||% as.Date(NA)),
    attempts = as.integer(entry$attempts %||% 0L),
    success_dates = as.integer(entry$success_dates %||% 0L),
    attempted_dates = paste(as.character(entry$attempted_dates %||% ""), collapse = ";"),
    message = as.character(entry$message %||% "")
  )
  if (file.exists(log_file)) {
    old <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
    if (!is.null(old) && is.data.frame(old) && nrow(old) > 0) row <- dplyr::bind_rows(tibble::as_tibble(old), row)
  }
  tryCatch(utils::write.csv(row, log_file, row.names = FALSE), error = function(e) NULL)
  invisible(NULL)
}

append_retraining_span_reset <- function(backtest_meta,
                                         note = "Retraining pending span resolved after backfill/rebuild.",
                                         log_file = if (exists("AUTO_RETRAIN_LOG_FILE")) as.character(AUTO_RETRAIN_LOG_FILE) else file.path("run_logs", "retraining_log.csv")) {
  if (is.null(backtest_meta) || !is.list(backtest_meta) || !nzchar(as.character(log_file %||% ""))) return(invisible(FALSE))
  dir.create(dirname(log_file), recursive = TRUE, showWarnings = FALSE)

  row <- tibble::tibble(
    timestamp_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    backtest_file = as.character(backtest_meta$file %||% NA_character_),
    success = FALSE,
    models = 0L,
    train_rows = 0L,
    resolved_rows = as.integer(backtest_meta$resolved_non_push %||% backtest_meta$resolved_rows %||% 0L),
    push_rows = as.integer(backtest_meta$push_rows %||% 0L),
    push_rate = suppressWarnings(as.numeric(backtest_meta$push_rate %||% NA_real_)),
    rolling_from = as.character(as.Date(NA)),
    span_days = as.integer(backtest_meta$resolved_span_days %||% NA_integer_),
    is_skip = FALSE,
    skip_reason = "span_recovered",
    pending_due_span = FALSE,
    event_type = "span_recovered",
    message = as.character(note %||% "Retraining pending span resolved.")
  )

  if (file.exists(log_file)) {
    old <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
    if (!is.null(old) && is.data.frame(old) && nrow(old) > 0) {
      old_tbl <- tibble::as_tibble(old)
      last <- old_tbl %>% tail(1)
      last_type <- tolower(as.character(last$event_type %||% ""))
      last_file <- as.character(last$backtest_file %||% NA_character_)
      last_span <- suppressWarnings(as.integer(last$span_days %||% NA_integer_))
      if (identical(last_type, "span_recovered") &&
          identical(last_file, as.character(row$backtest_file[[1]])) &&
          !is.na(last_span) &&
          !is.na(row$span_days[[1]]) &&
          last_span == row$span_days[[1]]) {
        return(invisible(FALSE))
      }
      row <- dplyr::bind_rows(old_tbl, row)
    }
  }

  tryCatch(utils::write.csv(row, log_file, row.names = FALSE), error = function(e) NULL)
  invisible(TRUE)
}

attempt_backfill_snapshots <- function(end_date,
                                       snapshot_dir = file.path("data", "snapshots"),
                                       cache_dir = file.path("data", "cache")) {
  out <- list(
    attempted = FALSE,
    attempts = 0L,
    success_dates = 0L,
    attempted_dates = character(),
    end_date = as.Date(end_date),
    message = "Backfill not attempted."
  )
  enabled <- if (exists("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED")) {
    isTRUE(BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED)
  } else {
    FALSE
  }
  if (!enabled || is.na(end_date)) return(out)

  lookback_days <- if (exists("BACKTEST_AUTO_BACKFILL_LOOKBACK_DAYS")) suppressWarnings(as.integer(BACKTEST_AUTO_BACKFILL_LOOKBACK_DAYS)) else 30L
  max_dates <- if (exists("BACKTEST_AUTO_BACKFILL_MAX_DATES")) suppressWarnings(as.integer(BACKTEST_AUTO_BACKFILL_MAX_DATES)) else 14L
  sims <- if (exists("BACKTEST_AUTO_BACKFILL_SIMS")) suppressWarnings(as.integer(BACKTEST_AUTO_BACKFILL_SIMS)) else if (exists("BACKTEST_TRIALS")) suppressWarnings(as.integer(BACKTEST_TRIALS)) else suppressWarnings(as.integer(SIMULATION_COUNT))
  if (is.na(lookback_days) || lookback_days < 1L) lookback_days <- 30L
  if (is.na(max_dates) || max_dates < 1L) max_dates <- 14L
  if (is.na(sims) || sims < 100L) sims <- if (exists("BACKTEST_TRIALS")) BACKTEST_TRIALS else SIMULATION_COUNT

  start_date <- as.Date(end_date) - (lookback_days - 1L)
  ## First, backfill/refresh historical prop caches from configured sources.
  if (exists("backfill_historical_prop_lines", mode = "function")) {
    hist_end <- min(as.Date(end_date), as.Date(Sys.Date() - 1L))
    if (!is.na(hist_end) && hist_end >= start_date) {
      hist_sources <- if (exists("HISTORICAL_PROP_SOURCES")) {
        as.character(HISTORICAL_PROP_SOURCES)
      } else {
        c("bettingpros_scrape", "odds_api_archive", "rotowire_scrape")
      }
      hist_res <- tryCatch(
        backfill_historical_prop_lines(
          start_date = start_date,
          end_date = hist_end,
          cache_dir = cache_dir,
          source_order = hist_sources,
          rate_limit_seconds = if (exists("HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS")) suppressWarnings(as.numeric(HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS)) else 0
        ),
        error = function(e) {
          log_warn("Historical prop backfill failed: %s", conditionMessage(e))
          tibble::tibble()
        }
      )
      if (is.data.frame(hist_res) && nrow(hist_res) > 0) {
        created_n <- sum(hist_res$status %in% c("created", "replaced"), na.rm = TRUE)
        out$message <- sprintf(
          "Historical prop cache refresh: %d/%d date(s) updated.",
          as.integer(created_n), as.integer(nrow(hist_res))
        )
        out$historical_prop_backfill <- hist_res
      }
    }
  }

  snap_dates <- .parse_dated_files(
    snapshot_dir,
    pattern = "^simulation_results_\\d{4}-\\d{2}-\\d{2}\\.rds$",
    date_regex = "^simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$"
  )
  cache_dates <- .parse_dated_files(
    cache_dir,
    pattern = "^prop_lines_\\d{4}-\\d{2}-\\d{2}\\.rds$",
    date_regex = "^prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$"
  )
  candidate_dates <- sort(unique(cache_dates[cache_dates >= start_date & cache_dates <= as.Date(end_date)]), decreasing = TRUE)
  if (length(candidate_dates) == 0L) {
    out$message <- "Backfill skipped: no cached prop dates available in lookback window."
    return(out)
  }
  missing_dates <- candidate_dates[!(candidate_dates %in% snap_dates)]
  if (length(missing_dates) == 0L) {
    out$message <- "Backfill skipped: snapshots already present for cached dates."
    return(out)
  }
  fill_dates <- head(missing_dates, max_dates)
  out$attempted <- TRUE
  out$attempts <- as.integer(length(fill_dates))
  out$attempted_dates <- as.character(fill_dates)

  ok <- 0L
  for (d in fill_dates) {
    res <- tryCatch(
      score_games_today(
        date = as.Date(d),
        n_sim = as.integer(sims),
        force_refresh = FALSE,
        live_mode = FALSE,
        hide_finished = FALSE,
        allow_rollover = FALSE
      ),
      error = function(e) NULL
    )
    if (!is.null(res) && is.list(res) && length(res$results %||% list()) > 0L) ok <- ok + 1L
  }
  out$success_dates <- as.integer(ok)
  out$message <- sprintf(
    "Backfill attempted on %d date(s); %d produced game snapshots.",
    out$attempts, out$success_dates
  )
  out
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
  elapsed <- (proc.time() - run_start)["elapsed"]
  log_lines <- c(
    sprintf("timestamp=%s", format(Sys.time(), "%Y%m%d_%H%M%S")),
    sprintf("date=%s", run_date),
    sprintf("cycle=%d", as.integer(cycle_idx)),
    sprintf("watch_mode=%s", watch_mode),
    sprintf("games=%d", n_games),
    sprintf("total_props=%d", total_props),
    sprintf("positive_ev=%d", pos_ev),
    sprintf("simulations=%s", format(SIMULATION_COUNT, big.mark = ",")),
    sprintf("elapsed_sec=%.1f", elapsed),
    sprintf("publish_state=%s", as.character((results$publish_policy %||% list())$state %||% results$publish_state %||% NA_character_)),
    sprintf("input_snapshot_hash=%s", as.character((results$meta %||% list())$input_snapshot_hash %||% NA_character_)),
    sprintf("calibration_artifact_hash=%s", as.character((results$meta %||% list())$calibration_artifact_hash %||% NA_character_)),
    sprintf("backtest_file_hash=%s", as.character((results$meta %||% list())$backtest_file_hash %||% NA_character_)),
    sprintf("pipeline_version_hash=%s", as.character((results$meta %||% list())$pipeline_version_hash %||% NA_character_)),
    sprintf("cache_provenance=%s", as.character((results$meta %||% list())$cache_provenance %||% "")),
    sprintf("published_prob_contract_fallback_rows=%s", as.character(((results$meta %||% list())$published_probability_contract %||% list())$fallback_rows %||% 0L))
  )
  writeLines(log_lines, file.path(log_dir, "audit_context_latest.txt"))
  ## Optional historical run-context retention (disabled by default).
  if (exists("RUN_LOG_KEEP_HISTORY") && isTRUE(RUN_LOG_KEEP_HISTORY)) {
    timestamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
    writeLines(log_lines, file.path(log_dir, sprintf("audit_context_%s.txt", timestamp)))
  }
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

.is_truthy_env <- function(x) {
  tolower(trimws(as.character(x %||% ""))) %in% c("1", "true", "yes", "y")
}

is_test_runtime <- function() {
  .is_truthy_env(Sys.getenv("TESTTHAT", unset = "false")) ||
    exists("TEST_RUN_DATE", inherits = TRUE) ||
    .is_truthy_env(Sys.getenv("RUN_DAY_SOURCE_ONLY", unset = "false"))
}

resolve_cycle_force_refresh <- function(cycle_idx = 1L, watch_mode = FALSE) {
  override <- Sys.getenv("RUN_DAY_FORCE_REFRESH", unset = "")
  if (nzchar(trimws(override))) return(.is_truthy_env(override))
  if (isTRUE(is_test_runtime())) return(FALSE)
  if (isTRUE(watch_mode) && as.integer(cycle_idx) > 1L) return(FALSE)
  TRUE
}

run_one_cycle <- function(cycle_idx = 1L, live_mode = FALSE) {
  force_refresh_cycle <- resolve_cycle_force_refresh(cycle_idx = cycle_idx, watch_mode = watch_mode)
  runtime_timer <- if (exists("create_runtime_stage_timer", mode = "function")) {
    create_runtime_stage_timer(enable = if (exists("PREGAME_RUNTIME_TIMING_TABLE_ENABLE")) isTRUE(PREGAME_RUNTIME_TIMING_TABLE_ENABLE) else TRUE)
  } else {
    NULL
  }
  .stage <- function(stage, expr) {
    if (exists("runtime_stage_measure", mode = "function")) {
      runtime_stage_measure(runtime_timer, stage, expr)
    } else {
      force(expr)
    }
  }
  if (exists("log_info", mode = "function")) {
    log_info(
      "Cycle %d refresh mode: %s",
      as.integer(cycle_idx),
      ifelse(isTRUE(force_refresh_cycle), "force_refresh", "cache_allowed")
    )
    log_info(
      "Cycle %d rollover mode: allow_rollover=%s (%s)",
      as.integer(cycle_idx),
      as.character(isTRUE(allow_rollover_run)),
      as.character(allow_rollover_reason %||% "unspecified")
    )
  }

  ## Sprint 14: for past-date historical replay (walk-forward regeneration,
  ## backfill, audit rebuild), finished games must be scored -- the default
  ## hide_finished=TRUE drops them and produces an empty schedule.
  ## ALLOW_PAST_DATE_PUBLISH=TRUE or an auto-detected past run_date both flip
  ## the filter off so `run_day.R 2026-04-18` actually rebuilds that slate.
  .hide_finished_effective <- LIVE_HIDE_FINISHED_GAMES
  .allow_past_publish <- tolower(Sys.getenv("ALLOW_PAST_DATE_PUBLISH", unset = "auto"))
  .is_past_date <- !is.na(run_date) && as.Date(run_date) < Sys.Date() && !isTRUE(live_mode)
  if (.is_past_date && (.allow_past_publish %in% c("true", "1", "yes", "auto"))) {
    .hide_finished_effective <- FALSE
    if (exists("log_info", mode = "function")) {
      log_info("Past-date replay detected (run_date=%s < today=%s); hide_finished=FALSE",
               as.character(run_date), as.character(Sys.Date()))
    }
  }

  results <- .stage("score_games_today_initial", score_games_today(
    date = run_date,
    n_sim = SIMULATION_COUNT,
    force_refresh = isTRUE(force_refresh_cycle),
    live_mode = live_mode,
    hide_finished = .hide_finished_effective,
    only_live_games = isTRUE(live_mode),
    allow_rollover = isTRUE(allow_rollover_run)
  ))
  if (exists("apply_market_governance_blend_to_results", mode = "function")) {
    results <- .stage("market_governance_blend_initial", apply_market_governance_blend_to_results(results))
  }
  score_completed_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  live_games_input <- read_live_state_file(cli_live_game_state)
  live_players_input <- read_live_state_file(cli_live_player_state)
  if (nrow(live_games_input) > 0) {
    results <- .stage("apply_live_overrides", apply_live_overrides(results, live_games_input, live_players_input))
    if (exists("apply_market_governance_blend_to_results", mode = "function")) {
      results <- .stage("market_governance_blend_after_live_overrides", apply_market_governance_blend_to_results(results))
    }
  }

  n_games <- length(results$results)
  total_props <- count_total_props(results)
  pos_ev <- count_positive_ev(results)
  schedule_date_used <- as.Date(results$schedule_date_used %||% run_date)
  availability_reason <- as.character(results$availability_reason %||% NA_character_)
  if (length(availability_reason) == 0) availability_reason <- NA_character_
  no_games_available <- n_games == 0L

  compute_backtest_meta <- function(no_games_flag, sched_date) {
    meta <- list(
      file = NA_character_,
      rows = 0L,
      resolved_rows = 0L,
      resolved_non_push = 0L,
      push_rows = 0L,
      push_rate = NA_real_,
      resolved_span_days = 0L,
      accuracy = NA_real_
    )
    if (isTRUE(no_games_flag) || is.na(sched_date) || !exists("build_backtest_csv_from_snapshots", mode = "function")) {
      return(meta)
    }

    .resolved_span_from_file <- function(file_path) {
      if (is.na(file_path) || !nzchar(as.character(file_path)) || !file.exists(file_path)) return(0L)
      tryCatch({
        bt <- utils::read.csv(file_path, stringsAsFactors = FALSE)
        if (!is.data.frame(bt) || nrow(bt) == 0) return(0L)
        d <- if ("game_date" %in% names(bt)) as.Date(bt$game_date) else if ("date" %in% names(bt)) as.Date(bt$date) else as.Date(NA)
        if (!"actual_over" %in% names(bt)) return(0L)
        y <- suppressWarnings(as.numeric(bt$actual_over))
        keep <- !is.na(y)
        if ("actual_push" %in% names(bt)) {
          keep <- keep & (is.na(bt$actual_push) | suppressWarnings(as.integer(bt$actual_push)) != 1L)
        }
        d <- d[keep & !is.na(d)]
        if (length(d) == 0) return(0L)
        as.integer(max(d) - min(d) + 1L)
      }, error = function(e) 0L)
    }

    .latest_retrain_state <- function(log_file = if (exists("AUTO_RETRAIN_LOG_FILE")) as.character(AUTO_RETRAIN_LOG_FILE) else file.path("run_logs", "retraining_log.csv")) {
      out <- list(
        exists = FALSE,
        success = FALSE,
        is_skip = FALSE,
        skip_reason = NA_character_,
        pending_due_span = FALSE,
        event_type = NA_character_,
        message = NA_character_
      )
      if (!nzchar(as.character(log_file %||% "")) || !file.exists(log_file)) return(out)
      df <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
      if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(out)
      row <- df[nrow(df), , drop = FALSE]
      out$exists <- TRUE
      out$success <- if ("success" %in% names(row)) {
        tolower(as.character(row$success[[1]] %||% "")) %in% c("true", "t", "1", "yes")
      } else {
        FALSE
      }
      out$is_skip <- if ("is_skip" %in% names(row)) {
        tolower(as.character(row$is_skip[[1]] %||% "")) %in% c("true", "t", "1", "yes")
      } else {
        grepl("^retraining skipped", tolower(as.character(row$message[[1]] %||% "")))
      }
      out$skip_reason <- if ("skip_reason" %in% names(row)) {
        as.character(row$skip_reason[[1]] %||% NA_character_)
      } else {
        NA_character_
      }
      out$pending_due_span <- if ("pending_due_span" %in% names(row)) {
        tolower(as.character(row$pending_due_span[[1]] %||% "")) %in% c("true", "t", "1", "yes")
      } else {
        !isTRUE(out$success) && grepl("span", tolower(as.character(row$message[[1]] %||% "")))
      }
      out$event_type <- if ("event_type" %in% names(row)) as.character(row$event_type[[1]] %||% NA_character_) else NA_character_
      out$message <- as.character(row$message[[1]] %||% NA_character_)
      out
    }

    bt_end <- min(Sys.Date() - 1, as.Date(sched_date))
    meta <- tryCatch(
      build_backtest_csv_from_snapshots(
        snapshot_dir = file.path("data", "snapshots"),
        out_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
        end_date = bt_end
      ),
      error = function(e) {
        message(sprintf("Backtest archive build failed: %s", conditionMessage(e)))
        meta
      }
    )

    min_pub_rows <- if (exists("PUBLISH_MIN_BACKTEST_ROWS")) suppressWarnings(as.integer(PUBLISH_MIN_BACKTEST_ROWS)) else 0L
    min_pub_res <- if (exists("PUBLISH_MIN_BACKTEST_RESOLVED")) suppressWarnings(as.integer(PUBLISH_MIN_BACKTEST_RESOLVED)) else 0L
    min_re_rows <- if (exists("AUTO_RETRAIN_MIN_ROWS")) suppressWarnings(as.integer(AUTO_RETRAIN_MIN_ROWS)) else 0L
    min_re_res <- if (exists("AUTO_RETRAIN_MIN_RESOLVED")) suppressWarnings(as.integer(AUTO_RETRAIN_MIN_RESOLVED)) else 0L
    target_rows <- max(c(0L, min_pub_rows, min_re_rows), na.rm = TRUE)
    target_res <- max(c(0L, min_pub_res, min_re_res), na.rm = TRUE)
    rows_now <- suppressWarnings(as.integer(meta$rows %||% 0L))
    resolved_now <- suppressWarnings(as.integer(meta$resolved_non_push %||% meta$resolved_rows %||% 0L))
    min_span <- if (exists("AUTO_RETRAIN_MIN_SPAN_DAYS")) suppressWarnings(as.integer(AUTO_RETRAIN_MIN_SPAN_DAYS)) else 0L
    if (is.na(min_span) || min_span < 0L) min_span <- 0L
    span_days <- suppressWarnings(as.integer(meta$resolved_span_days %||% NA_integer_))
    if (is.na(span_days)) span_days <- .resolved_span_from_file(meta$file %||% NA_character_)
    span_short <- !is.na(span_days) && min_span > 0L && span_days < min_span
    needs_backfill <- (target_rows > 0L && rows_now < target_rows) || (target_res > 0L && resolved_now < target_res) || span_short

    if (needs_backfill) {
      bf <- attempt_backfill_snapshots(end_date = bt_end)
      if (span_short) {
        bf$message <- paste(
          bf$message,
          sprintf("Detected short retraining span (%d < %d days).", as.integer(span_days), as.integer(min_span))
        )
      }
      append_backfill_log(bf)
      if (isTRUE(bf$attempted) && as.integer(bf$success_dates %||% 0L) > 0L) {
        meta <- tryCatch(
          build_backtest_csv_from_snapshots(
            snapshot_dir = file.path("data", "snapshots"),
            out_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
            end_date = bt_end
          ),
          error = function(e) meta
        )
      }
      meta$backfill <- bf
    }

    rows_now <- suppressWarnings(as.integer(meta$rows %||% 0L))
    resolved_now <- suppressWarnings(as.integer(meta$resolved_non_push %||% meta$resolved_rows %||% 0L))
    span_days <- suppressWarnings(as.integer(meta$resolved_span_days %||% NA_integer_))
    if (is.na(span_days)) span_days <- .resolved_span_from_file(meta$file %||% NA_character_)
    span_ok <- min_span <= 0L || (!is.na(span_days) && span_days >= min_span)
    rows_ok <- target_rows <= 0L || rows_now >= target_rows
    resolved_ok <- target_res <= 0L || resolved_now >= target_res
    latest_retrain <- .latest_retrain_state()
    latest_is_recoverable_skip <- isTRUE(latest_retrain$is_skip) && !isTRUE(latest_retrain$success) &&
      !identical(tolower(as.character(latest_retrain$event_type %||% "")), "span_recovered") &&
      (isTRUE(latest_retrain$pending_due_span) ||
         tolower(as.character(latest_retrain$skip_reason %||% "")) %in% c("insufficient_span", "insufficient_resolved_rows", "training_window_too_small"))
    if (span_ok && rows_ok && resolved_ok && isTRUE(latest_is_recoverable_skip)) {
      append_retraining_span_reset(
        backtest_meta = meta,
        note = sprintf(
          "Retraining prerequisites recovered (rows=%d, resolved=%d, span=%d days).",
          as.integer(rows_now),
          as.integer(resolved_now),
          as.integer(span_days %||% NA_integer_)
        )
      )
    }

    meta
  }

  backtest_meta <- .stage("backtest_archive_refresh_initial", compute_backtest_meta(no_games_available, schedule_date_used))
  policy <- if (isTRUE(no_games_available)) {
    build_no_games_publish_policy(availability_reason = availability_reason)
  } else {
    .stage("publish_policy_initial", validate_publish_readiness(results, backtest_meta = backtest_meta))
  }

  cause_categories <- classify_publish_gate_causes(policy, results = results)
  retrain_info <- list(
    triggered = FALSE,
    attempted = FALSE,
    success = FALSE,
    message = "Not triggered.",
    models = 0L,
    train_rows = 0L,
    resolved_rows = 0L,
    push_rows = 0L,
    push_rate = NA_real_
  )

  retrain_attempt <- 0L
  while (!isTRUE(no_games_available) &&
         should_trigger_auto_retraining(policy, cause_categories, attempt_n = retrain_attempt)) {
    retrain_attempt <- retrain_attempt + 1L
    retrain_info$triggered <- TRUE
    retrain_out <- .stage("retraining_reactive", run_retraining_pipeline(
      backtest_file = backtest_meta$file %||% latest_backtest_file(),
      policy = policy
    ))
    retrain_info$attempted <- TRUE
    retrain_info$success <- isTRUE(retrain_out$success)
    retrain_msg <- as.character(retrain_out$message %||% "")
    if (is.na(retrain_msg) || !nzchar(retrain_msg)) retrain_msg <- "Retraining attempted."
    retrain_info$message <- retrain_msg
    retrain_info$models <- as.integer(retrain_out$models %||% 0L)
    retrain_info$train_rows <- as.integer(retrain_out$train_rows %||% 0L)
    retrain_info$resolved_rows <- as.integer(retrain_out$resolved_rows %||% 0L)
    retrain_info$push_rows <- as.integer(retrain_out$push_rows %||% 0L)
    retrain_info$push_rate <- suppressWarnings(as.numeric(retrain_out$push_rate %||% NA_real_))

    if (!isTRUE(retrain_out$success)) break

    ## Re-run scoring so new calibration models are applied to current slate output.
    results <- .stage("score_games_today_reactive_rescore", score_games_today(
      date = run_date,
      n_sim = SIMULATION_COUNT,
      force_refresh = isTRUE(force_refresh_cycle),
      live_mode = live_mode,
      hide_finished = LIVE_HIDE_FINISHED_GAMES,
      only_live_games = isTRUE(live_mode),
      allow_rollover = isTRUE(allow_rollover_run)
    ))
    if (exists("apply_market_governance_blend_to_results", mode = "function")) {
      results <- .stage("market_governance_blend_reactive", apply_market_governance_blend_to_results(results, governance = policy$market_governance %||% NULL))
    }
    score_completed_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
    if (nrow(live_games_input) > 0) {
      results <- apply_live_overrides(results, live_games_input, live_players_input)
    }

    n_games <- length(results$results)
    total_props <- count_total_props(results)
    pos_ev <- count_positive_ev(results)
    schedule_date_used <- as.Date(results$schedule_date_used %||% run_date)
    availability_reason <- as.character(results$availability_reason %||% NA_character_)
    if (length(availability_reason) == 0) availability_reason <- NA_character_
    no_games_available <- n_games == 0L

    backtest_meta <- .stage("backtest_archive_refresh_reactive", compute_backtest_meta(no_games_available, schedule_date_used))
    policy <- if (isTRUE(no_games_available)) {
      build_no_games_publish_policy(availability_reason = availability_reason)
    } else {
      .stage("publish_policy_reactive", validate_publish_readiness(results, backtest_meta = backtest_meta))
    }
    cause_categories <- classify_publish_gate_causes(policy, results = results)

    if (identical(as.character(policy$state %||% "B"), "A")) {
      retrain_info$message <- paste(retrain_info$message, "Governance gates now compliant.")
      break
    }
    retrain_info$message <- paste(retrain_info$message, "Governance still non-compliant after retraining.")
  }

  proactive_retrain_info <- list(
    triggered = FALSE,
    attempted = FALSE,
    success = FALSE,
    reason = "Not evaluated.",
    message = "Not triggered.",
    models = 0L,
    train_rows = 0L,
    resolved_rows = 0L,
    push_rows = 0L,
    push_rate = NA_real_,
    previous_calibration_timestamp_utc = NA_character_,
    previous_calibration_resolved_rows = NA_integer_,
    new_calibration_timestamp_utc = NA_character_,
    new_calibration_resolved_rows = NA_integer_,
    artifact_index_file = NA_character_,
    artifact_index_hash = NA_character_,
    rescored_with_updated_calibration = FALSE
  )
  proactive_decision <- list(trigger = FALSE, reason = "No games available.")
  if (!isTRUE(no_games_available)) {
    proactive_prev_cal <- .last_successful_cal_info()
    proactive_retrain_info$previous_calibration_timestamp_utc <- as.character(proactive_prev_cal$timestamp_utc %||% NA_character_)
    proactive_retrain_info$previous_calibration_resolved_rows <- suppressWarnings(as.integer(proactive_prev_cal$resolved_rows_at_success %||% NA_integer_))
    proactive_decision <- should_trigger_proactive_recal(
      backtest_meta = backtest_meta,
      reactive_retrain_succeeded = isTRUE(retrain_info$attempted) && isTRUE(retrain_info$success),
      as_of_date = as.Date(schedule_date_used %||% run_date)
    )
    proactive_retrain_info$reason <- as.character(proactive_decision$reason %||% "")
    if (isTRUE(proactive_decision$trigger)) {
      proactive_retrain_info$triggered <- TRUE
      message(sprintf("Proactive recalibration triggered: %s", proactive_retrain_info$reason))
      proactive_out <- .stage("retraining_proactive", run_retraining_pipeline(
        backtest_file = backtest_meta$file %||% latest_backtest_file(),
        policy = policy
      ))
      proactive_retrain_info$attempted <- TRUE
      proactive_retrain_info$success <- isTRUE(proactive_out$success)
      proactive_retrain_info$models <- as.integer(proactive_out$models %||% 0L)
      proactive_retrain_info$train_rows <- as.integer(proactive_out$train_rows %||% 0L)
      proactive_retrain_info$resolved_rows <- as.integer(proactive_out$resolved_rows %||% 0L)
      proactive_retrain_info$push_rows <- as.integer(proactive_out$push_rows %||% 0L)
      proactive_retrain_info$push_rate <- suppressWarnings(as.numeric(proactive_out$push_rate %||% NA_real_))
      proactive_retrain_info$artifact_index_file <- as.character(proactive_out$index_file %||% NA_character_)
      proactive_retrain_info$artifact_index_hash <- as.character(proactive_out$index_hash %||% NA_character_)
      proactive_msg <- as.character(proactive_out$message %||% "")
      if (is.na(proactive_msg) || !nzchar(proactive_msg)) proactive_msg <- "Proactive recalibration retraining attempted."
      proactive_retrain_info$message <- proactive_msg
      message(sprintf(
        "Proactive recalibration context: prev_ts=%s prev_resolved=%s artifact=%s hash=%s",
        as.character(proactive_retrain_info$previous_calibration_timestamp_utc %||% "NA"),
        as.character(proactive_retrain_info$previous_calibration_resolved_rows %||% NA_integer_),
        as.character(proactive_retrain_info$artifact_index_file %||% "NA"),
        as.character(proactive_retrain_info$artifact_index_hash %||% "NA")
      ))

      if (!isTRUE(retrain_info$attempted)) {
        retrain_info$triggered <- TRUE
        retrain_info$attempted <- TRUE
        retrain_info$success <- isTRUE(proactive_retrain_info$success)
        retrain_info$message <- paste("Proactive:", proactive_retrain_info$message)
        retrain_info$models <- proactive_retrain_info$models
        retrain_info$train_rows <- proactive_retrain_info$train_rows
        retrain_info$resolved_rows <- proactive_retrain_info$resolved_rows
        retrain_info$push_rows <- proactive_retrain_info$push_rows
        retrain_info$push_rate <- proactive_retrain_info$push_rate
      } else {
        retrain_info$message <- paste(
          as.character(retrain_info$message %||% ""),
          sprintf(
            "Proactive recalibration %s: %s",
            ifelse(isTRUE(proactive_retrain_info$success), "succeeded", "failed"),
            proactive_retrain_info$message
          )
        )
      }

      if (isTRUE(proactive_out$success)) {
        message(sprintf(
          "Proactive recalibration succeeded: models=%d, train_rows=%d, resolved_rows=%d. Re-scoring current slate.",
          proactive_retrain_info$models,
          proactive_retrain_info$train_rows,
          proactive_retrain_info$resolved_rows
        ))
        results <- .stage("score_games_today_proactive_rescore", score_games_today(
          date = run_date,
          n_sim = SIMULATION_COUNT,
          force_refresh = isTRUE(force_refresh_cycle),
          live_mode = live_mode,
          hide_finished = LIVE_HIDE_FINISHED_GAMES,
          only_live_games = isTRUE(live_mode),
          allow_rollover = isTRUE(allow_rollover_run)
        ))
        if (exists("apply_market_governance_blend_to_results", mode = "function")) {
          results <- .stage("market_governance_blend_proactive", apply_market_governance_blend_to_results(results, governance = policy$market_governance %||% NULL))
        }
        score_completed_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
        if (nrow(live_games_input) > 0) {
          results <- apply_live_overrides(results, live_games_input, live_players_input)
        }
        proactive_retrain_info$rescored_with_updated_calibration <- TRUE
        proactive_new_cal <- .last_successful_cal_info()
        proactive_retrain_info$new_calibration_timestamp_utc <- as.character(proactive_new_cal$timestamp_utc %||% NA_character_)
        proactive_retrain_info$new_calibration_resolved_rows <- suppressWarnings(as.integer(proactive_new_cal$resolved_rows_at_success %||% NA_integer_))
        message(sprintf(
          "Proactive recalibration re-score confirmed: new_ts=%s new_resolved=%s",
          as.character(proactive_retrain_info$new_calibration_timestamp_utc %||% "NA"),
          as.character(proactive_retrain_info$new_calibration_resolved_rows %||% NA_integer_)
        ))

        n_games <- length(results$results)
        total_props <- count_total_props(results)
        pos_ev <- count_positive_ev(results)
        schedule_date_used <- as.Date(results$schedule_date_used %||% run_date)
        availability_reason <- as.character(results$availability_reason %||% NA_character_)
        if (length(availability_reason) == 0) availability_reason <- NA_character_
        no_games_available <- n_games == 0L

        backtest_meta <- .stage("backtest_archive_refresh_proactive", compute_backtest_meta(no_games_available, schedule_date_used))
        policy <- if (isTRUE(no_games_available)) {
          build_no_games_publish_policy(availability_reason = availability_reason)
        } else {
          .stage("publish_policy_proactive", validate_publish_readiness(results, backtest_meta = backtest_meta))
        }
        cause_categories <- classify_publish_gate_causes(policy, results = results)
      } else {
        message(sprintf("Proactive recalibration failed: %s", proactive_retrain_info$message))
      }
    } else {
      message(sprintf("Proactive recalibration check (info): not triggered. %s", proactive_retrain_info$reason))
    }
  } else {
    proactive_retrain_info$reason <- "No games available."
    proactive_retrain_info$message <- "No games available."
  }

  policy <- append_prop_coverage_telemetry(policy, results = results)
  policy <- append_retraining_telemetry(policy, retrain_info, cause_categories = cause_categories)
  results$publish_policy <- policy
  results$compatibility_report <- policy$compatibility_report %||% list(
    game_metrics = tibble::tibble(),
    side_mix_metrics = tibble::tibble(),
    baseline_stats = tibble::tibble()
  )
  results$execution_enabled <- isTRUE(policy$execution_enabled)
  results$execution_enabled_player_props <- isTRUE(policy$execution_enabled_player_props %||% policy$execution_enabled)
  results$execution_enabled_team_markets <- isTRUE(policy$execution_enabled_team_markets %||% policy$execution_enabled)
  results$staking_enabled <- isTRUE(policy$staking_enabled)
  results$recommendations_enabled <- isTRUE(policy$recommendations_enabled)
  results$publish_state <- as.character(policy$state %||% "C")
  results$proactive_recalibration <- proactive_retrain_info
  results$proactive_recalibration$decision <- proactive_decision

  shared_player_logs <- results$shared_player_logs %||% results$player_logs %||% NULL
  preload_shared_logs <- .should_preload_shared_logs(no_games_available = no_games_available)
  if (isTRUE(preload_shared_logs)) {
    tryCatch({
      if (exists("safe_load_player_logs", mode = "function")) {
        need_refresh <- is.null(shared_player_logs) || !is.data.frame(shared_player_logs) || nrow(shared_player_logs) == 0L
        if (!isTRUE(need_refresh) && "game_date" %in% names(shared_player_logs)) {
          gd <- suppressWarnings(as.Date(shared_player_logs$game_date))
          min_loaded <- suppressWarnings(min(gd, na.rm = TRUE))
          season_start <- if (exists(".stats_season_start", mode = "function")) {
            suppressWarnings(as.Date(.stats_season_start(as.Date(schedule_date_used %||% run_date))))
          } else {
            as.Date(as.Date(schedule_date_used %||% run_date) - 180L)
          }
          if (is.finite(as.numeric(min_loaded)) && is.finite(as.numeric(season_start))) {
            need_refresh <- isTRUE(min_loaded > season_start)
          }
        }
        if (isTRUE(need_refresh)) {
          season_start <- if (exists(".stats_season_start", mode = "function")) {
            suppressWarnings(as.Date(.stats_season_start(as.Date(schedule_date_used %||% run_date))))
          } else {
            as.Date(as.Date(schedule_date_used %||% run_date) - 180L)
          }
          shared_player_logs <- .stage("load_shared_player_logs_for_reports", safe_load_player_logs(
            start_date = season_start,
            end_date = as.Date(schedule_date_used %||% run_date),
            force_refresh = FALSE
          ))
        }
      }
    }, error = function(e) {
      message(sprintf("Shared player log preload failed: %s", conditionMessage(e)))
    })
  } else if (exists("log_info", mode = "function")) {
    log_info("Skipping shared player-log preload (no active games and auto preload mode).")
  }
  results$shared_player_logs <- shared_player_logs

  postgame_info <- list(
    status = "unavailable",
    message = "Postgame module unavailable.",
    low_accuracy = FALSE,
    run_date = as.character(as.Date(schedule_date_used %||% run_date))
  )
  tryCatch({
    if (exists("postgame_process_run", mode = "function")) {
      keep_history <- tolower(Sys.getenv("KEEP_HISTORY", unset = "false")) %in% c("1", "true", "yes")
      history_retention <- suppressWarnings(as.integer(Sys.getenv("HISTORY_RETENTION", unset = "200")))
      if (is.na(history_retention) || history_retention < 1L) history_retention <- 200L
      postgame_date <- as.Date(results$requested_date %||% run_date)
      postgame_payload <- .stage("postgame_accuracy_update", postgame_process_run(
        results_payload = results,
        run_date = postgame_date,
        output_dir = OUTPUT_DIR,
        keep_history = keep_history,
        history_retention = history_retention,
        preloaded_logs = results$shared_player_logs %||% results$player_logs %||% NULL
      ))
      results$postgame_accuracy <- postgame_payload
      postgame_info <- list(
        status = as.character(postgame_payload$status %||% "unavailable"),
        message = as.character(postgame_payload$message %||% ""),
        low_accuracy = isTRUE(postgame_payload$low_accuracy),
        run_date = as.character(as.Date(postgame_payload$run_date %||% schedule_date_used %||% run_date))
      )
    }
  }, error = function(e) {
    msg <- sprintf("Postgame accuracy update failed: %s", conditionMessage(e))
    message(msg)
    postgame_info <<- list(
      status = "error",
      message = msg,
      low_accuracy = FALSE,
      run_date = as.character(as.Date(schedule_date_used %||% run_date))
    )
  })

  ## Cumulative accuracy from backtest CSV (all resolved rows across all dates)
  tryCatch({
    if (exists("postgame_cumulative_from_backtest", mode = "function")) {
      results$cumulative_accuracy <- .stage("postgame_cumulative_accuracy", postgame_cumulative_from_backtest(
        backtest_file = backtest_meta$file %||% latest_backtest_file(),
        as_of_date = as.Date(results$requested_date %||% run_date)
      ))
    }
  }, error = function(e) {
    message(sprintf("Cumulative accuracy computation failed: %s", conditionMessage(e)))
  })

  ## Daily evaluation/statistics contract (must refresh regardless of today's slate).
  eval_stamp <- NULL
  tryCatch({
    if (exists("daily_stats_update", mode = "function")) {
      keep_history <- tolower(Sys.getenv("EVAL_KEEP_HISTORY", unset = "false")) %in% c("1", "true", "yes")
      hist_ret <- suppressWarnings(as.integer(Sys.getenv("EVAL_HISTORY_RETENTION", unset = "200")))
      if (is.na(hist_ret) || hist_ret < 1L) hist_ret <- 200L
      eval_stamp <- .stage("daily_eval_refresh", daily_stats_update(
        run_date = as.Date(schedule_date_used %||% run_date),
        output_dir = OUTPUT_DIR,
        backtest_file = backtest_meta$file %||% latest_backtest_file(),
        backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
        refresh_backtest = isTRUE(no_games_available) || is.na(backtest_meta$file %||% NA_character_),
        keep_history = keep_history,
        history_retention = hist_ret,
        log_fn = function(msg) message(msg)
      ))
      results$eval_latest_meta <- eval_stamp
    }
  }, error = function(e) {
    message(sprintf("Daily evaluation refresh failed: %s", conditionMessage(e)))
  })

  line_reprice <- list(
    attempted = FALSE,
    line_timing_mode = "single_stage_snapshot",
    lines_refetch_ts_utc = as.character(NA),
    rows_attempted = 0L,
    rows_updated = 0L,
    rows_unmatched = 0L,
    movement_summary = list(),
    diagnostics = tibble::tibble(),
    message = "Not attempted."
  )
  tryCatch({
    if (exists("apply_two_stage_pregame_reprice", mode = "function")) {
      line_reprice <- .stage("pregame_two_stage_line_reprice", apply_two_stage_pregame_reprice(
        results = results,
        run_date = as.Date(schedule_date_used %||% run_date),
        force_refresh_cycle = isTRUE(force_refresh_cycle),
        live_mode = isTRUE(live_mode),
        log_fn = function(msg) message(msg)
      ))
      results <- line_reprice$results %||% results
      if (exists("apply_market_governance_blend_to_results", mode = "function")) {
        results <- .stage("market_governance_blend_after_reprice", apply_market_governance_blend_to_results(results, governance = policy$market_governance %||% NULL))
      }
      results$line_reprice_diagnostics <- tibble::as_tibble(line_reprice$diagnostics %||% tibble::tibble())
    }
  }, error = function(e) {
    message(sprintf("Two-stage line repricing failed: %s", conditionMessage(e)))
  })

  contract_summary <- list(
    total_rows = 0L,
    fallback_rows = 0L,
    fallback_rate = NA_real_,
    by_frame = data.frame()
  )
  tryCatch({
    if (exists("apply_results_probability_contract", mode = "function")) {
      results <- .stage("apply_probability_contract", apply_results_probability_contract(
        results = results,
        context = "run_day"
      ))
    }
    if (exists("probability_contract_fallback_summary", mode = "function")) {
      contract_summary <- probability_contract_fallback_summary(results)
      results$published_probability_contract <- list(
        player_props_primary = "prob_over_recal",
        team_markets_primary = "blended_prob_over",
        fallback_rows = as.integer(contract_summary$fallback_rows %||% 0L),
        total_rows = as.integer(contract_summary$total_rows %||% 0L),
        fallback_rate = suppressWarnings(as.numeric(contract_summary$fallback_rate %||% NA_real_)),
        by_frame = as.data.frame(contract_summary$by_frame %||% data.frame())
      )
    }
  }, error = function(e) {
    message(sprintf("Probability contract application failed: %s", conditionMessage(e)))
  })

  n_games <- length(results$results)
  total_props <- count_total_props(results)
  pos_ev <- count_positive_ev(results)

  runtime_tbl <- if (exists("runtime_stage_table", mode = "function")) {
    runtime_stage_table(runtime_timer)
  } else {
    data.frame(stage = character(), elapsed_sec = numeric(), stringsAsFactors = FALSE)
  }
  if (!is.data.frame(runtime_tbl)) {
    runtime_tbl <- data.frame(stage = character(), elapsed_sec = numeric(), stringsAsFactors = FALSE)
  }
  phase_times <- results$phase_times_sec %||% list()
  if (length(phase_times) > 0) {
    pt_names <- names(phase_times)
    pt_vals <- suppressWarnings(as.numeric(unlist(phase_times)))
    if (length(pt_names) == length(pt_vals) && length(pt_vals) > 0) {
      runtime_tbl <- rbind(
        runtime_tbl,
        data.frame(
          stage = paste0("score_phase_", as.character(pt_names)),
          elapsed_sec = pt_vals,
          stringsAsFactors = FALSE
        )
      )
    }
  }
  results$runtime_timing_table <- runtime_tbl

  run_ts_now <- Sys.time()
  model_hash_now <- tryCatch({
    if (exists(".compute_model_version_hash", mode = "function")) .compute_model_version_hash() else NA_character_
  }, error = function(e) NA_character_)
  input_snapshot_hash_now <- tryCatch({
    if (exists("compute_results_snapshot_hash", mode = "function")) compute_results_snapshot_hash(results) else NA_character_
  }, error = function(e) NA_character_)
  calibration_artifact_hash_now <- tryCatch({
    if (exists("compute_calibration_artifact_hash", mode = "function")) compute_calibration_artifact_hash() else NA_character_
  }, error = function(e) NA_character_)
  backtest_file_hash_now <- tryCatch({
    if (exists("compute_backtest_file_hash", mode = "function")) compute_backtest_file_hash(backtest_meta$file %||% NA_character_) else NA_character_
  }, error = function(e) NA_character_)
  pipeline_version_hash_now <- tryCatch({
    if (exists("compute_pipeline_version_hash", mode = "function")) compute_pipeline_version_hash() else NA_character_
  }, error = function(e) NA_character_)
  cache_provenance_now <- tryCatch({
    rc <- results$runtime_context_cache %||% list()
    if (length(rc) == 0) {
      "run_day:no_runtime_context_cache"
    } else {
      sprintf(
        "run_day:hit=%s;age_sec=%s;ttl_sec=%s",
        as.character(isTRUE(rc$hit)),
        as.character(suppressWarnings(as.numeric(rc$age_sec %||% NA_real_))),
        as.character(suppressWarnings(as.numeric(rc$ttl_sec %||% NA_real_)))
      )
    }
  }, error = function(e) "run_day:cache_provenance_unavailable")
  results$meta <- list(
    run_timestamp_local = format(run_ts_now, "%Y-%m-%d %H:%M:%S %Z"),
    run_timestamp_utc = format(run_ts_now, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    lines_fetch_ts_utc = as.character(results$prop_lines_loaded_utc %||% NA_character_),
    lines_refetch_ts_utc = as.character(line_reprice$lines_refetch_ts_utc %||% NA_character_),
    report_render_ts_utc = as.character(NA_character_),
    line_timing_mode = as.character(line_reprice$line_timing_mode %||% "single_stage_snapshot"),
    line_reprice_rows_attempted = as.integer(line_reprice$rows_attempted %||% 0L),
    line_reprice_rows_updated = as.integer(line_reprice$rows_updated %||% 0L),
    line_reprice_rows_unmatched = as.integer(line_reprice$rows_unmatched %||% 0L),
    line_movement_summary = line_reprice$movement_summary %||% list(),
    runtime_stage_timing_sec = stats::setNames(
      suppressWarnings(as.numeric(runtime_tbl$elapsed_sec %||% numeric())),
      as.character(runtime_tbl$stage %||% character())
    ),
    score_completed_utc = as.character(score_completed_utc %||% NA_character_),
    league_date = as.character(as.Date(schedule_date_used %||% run_date)),
    model_version_hash = as.character(model_hash_now %||% NA_character_),
    input_snapshot_hash = as.character(input_snapshot_hash_now %||% NA_character_),
    calibration_artifact_hash = as.character(calibration_artifact_hash_now %||% NA_character_),
    backtest_file_hash = as.character(backtest_file_hash_now %||% NA_character_),
    cache_provenance = as.character(cache_provenance_now %||% ""),
    pipeline_version_hash = as.character(pipeline_version_hash_now %||% NA_character_),
    published_probability_contract = list(
      player_props_primary = "prob_over_recal",
      team_markets_primary = "blended_prob_over",
      fallback_rows = as.integer(contract_summary$fallback_rows %||% 0L),
      total_rows = as.integer(contract_summary$total_rows %||% 0L),
      fallback_rate = suppressWarnings(as.numeric(contract_summary$fallback_rate %||% NA_real_))
    ),
    publish_state = as.character(policy$state %||% "C"),
    execution_enabled = isTRUE(policy$execution_enabled),
    execution_enabled_player_props = isTRUE(policy$execution_enabled_player_props %||% policy$execution_enabled),
    execution_enabled_team_markets = isTRUE(policy$execution_enabled_team_markets %||% policy$execution_enabled),
    model_verdict = as.character(policy$model_verdict %||% ifelse(identical(as.character(policy$state %||% "C"), "A"), "TRADE", ifelse(identical(as.character(policy$state %||% "C"), "C"), "BLOCK", "WATCH"))),
    staking_block_reasons = as.character(paste(unique(policy$staking_block_reasons %||% policy$execution_gate_reasons %||% character()), collapse = " | ")),
    raw_probability_defect_count = as.integer(policy$raw_probability_defect_count %||% 0L),
    blocked_segment_count = as.integer(policy$blocked_segment_count %||% 0L),
    domain_states = policy$domain_states %||% list(
      player_props = as.character(ifelse(isTRUE(policy$execution_enabled), "A", "B")),
      team_markets = as.character(ifelse(isTRUE(policy$execution_enabled), "A", "B")),
      overall = as.character(policy$state %||% "B")
    ),
    compatibility_summary = policy$compatibility_summary %||% list(),
    staking_enabled = isTRUE(policy$staking_enabled),
    recommendations_enabled = isTRUE(policy$recommendations_enabled),
    games = as.integer(n_games),
    player_props_rows = as.integer(total_props),
    team_markets_rows = as.integer(nrow(as.data.frame(results$team_market_table %||% data.frame()))),
    live_rows = as.integer(nrow(as.data.frame(results$live_market_table %||% data.frame()))),
    backtest_file = as.character(backtest_meta$file %||% NA_character_),
    backtest_rows = as.integer(backtest_meta$rows %||% 0L),
    backtest_resolved_rows = as.integer(backtest_meta$resolved_rows %||% 0L),
    backtest_resolved_non_push = as.integer(backtest_meta$resolved_non_push %||% backtest_meta$resolved_rows %||% 0L),
    evaluation_generated_utc = as.character((eval_stamp %||% list())$generated_utc %||% NA_character_),
    evaluation_window_start = as.character((eval_stamp %||% list())$eval_window_start %||% NA_character_),
    evaluation_window_end = as.character((eval_stamp %||% list())$eval_window_end %||% NA_character_),
    evaluation_latest_resolved_archive_date = as.character((eval_stamp %||% list())$latest_resolved_archive_date %||% NA_character_),
    evaluation_lag_vs_latest_resolved_days = suppressWarnings(as.integer((eval_stamp %||% list())$lag_vs_latest_resolved_days %||% NA_integer_)),
    evaluation_no_new_resolved_rows_reason = as.character((eval_stamp %||% list())$no_new_resolved_rows_reason %||% ""),
    proactive_recal_ran = isTRUE(proactive_retrain_info$attempted) && isTRUE(proactive_retrain_info$success),
    proactive_recal_triggered = isTRUE(proactive_retrain_info$triggered),
    proactive_recal_reason = as.character(proactive_retrain_info$reason %||% ""),
    proactive_recal_prev_ts_utc = as.character(proactive_retrain_info$previous_calibration_timestamp_utc %||% NA_character_),
    proactive_recal_prev_resolved = suppressWarnings(as.integer(proactive_retrain_info$previous_calibration_resolved_rows %||% NA_integer_)),
    proactive_recal_new_ts_utc = as.character(proactive_retrain_info$new_calibration_timestamp_utc %||% NA_character_),
    proactive_recal_new_resolved = suppressWarnings(as.integer(proactive_retrain_info$new_calibration_resolved_rows %||% NA_integer_)),
    proactive_recal_artifact_index = as.character(proactive_retrain_info$artifact_index_file %||% NA_character_),
    proactive_recal_artifact_hash = as.character(proactive_retrain_info$artifact_index_hash %||% NA_character_),
    proactive_recal_rescored = isTRUE(proactive_retrain_info$rescored_with_updated_calibration),
    allow_rollover = isTRUE(allow_rollover_run),
    allow_rollover_reason = as.character(allow_rollover_reason %||% ""),
    meta_status = "ok",
    meta_note = ""
  )

  tryCatch({
    if (exists("assert_publish_policy_immutable", mode = "function")) {
      .stage("assert_publish_policy_immutable_pre_render", assert_publish_policy_immutable(
        results = results,
        context = "run_day_pre_render"
      ))
    }
  }, error = function(e) {
    stop(sprintf("Publish policy immutability assertion failed pre-render: %s", conditionMessage(e)))
  })

  report_dir <- OUTPUT_DIR
  dir.create(report_dir, showWarnings = FALSE, recursive = TRUE)

  report_result <- tryCatch({
    .stage("render_html_report", render_nba_latest_html(results, run_date = run_date, output_path = file.path(report_dir, "nba_latest.html")))
  }, error = function(e) {
    message(sprintf("Report generation failed: %s", conditionMessage(e)))
    NULL
  })
  results$meta$report_render_ts_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  html_path <- if (!is.null(report_result)) report_result$full else NULL

  if (SAVE_DETAILED_RESULTS) {
    .stage("save_full_results_rds", saveRDS(results, file.path(report_dir, "full_results_latest.rds")))
  }

  snapshot_status <- NA_character_
  tryCatch({
    .stage("publish_always_on_snapshot", {
    always_on_src <- file.path("R", "always_on_site.R")
    if (file.exists(always_on_src)) {
      source(always_on_src, local = TRUE)
      if (exists("nba_publish_snapshot_from_results", mode = "function")) {
        keep_history <- tolower(Sys.getenv("KEEP_HISTORY", unset = "false")) %in% c("1", "true", "yes")
        history_retention <- suppressWarnings(as.integer(Sys.getenv("HISTORY_RETENTION", unset = "200")))
        if (is.na(history_retention) || history_retention < 1L) history_retention <- 200L
        snap <- nba_publish_snapshot_from_results(
          results_payload = results,
          run_date = run_date,
          output_dir = report_dir,
          keep_history = keep_history,
          history_retention = history_retention
        )
        snapshot_status <- as.character((snap$meta %||% list())$snapshot_publish_status %||% NA_character_)
      }
    }
    })
  }, error = function(e) {
    message(sprintf("Always-on snapshot update skipped: %s", conditionMessage(e)))
  })

  .stage("write_session_and_config_snapshots", {
    writeLines(capture.output(sessionInfo()), file.path(report_dir, "session_info_latest.txt"))
    config_vars <- ls(pattern = "^[A-Z]", envir = .GlobalEnv)
    config_list <- mget(config_vars, envir = .GlobalEnv)
    saveRDS(config_list, file.path(report_dir, "config_snapshot_latest.rds"))
  })

  .stage("export_artifacts", export_artifacts(results, html_path, run_date, n_games, total_props, pos_ev, cycle_idx = cycle_idx))

  runtime_tbl_final <- if (exists("runtime_stage_table", mode = "function")) {
    runtime_stage_table(runtime_timer)
  } else {
    data.frame(stage = character(), elapsed_sec = numeric(), stringsAsFactors = FALSE)
  }
  if (!is.data.frame(runtime_tbl_final)) {
    runtime_tbl_final <- data.frame(stage = character(), elapsed_sec = numeric(), stringsAsFactors = FALSE)
  }
  phase_times_final <- results$phase_times_sec %||% list()
  if (length(phase_times_final) > 0) {
    pt_names <- names(phase_times_final)
    pt_vals <- suppressWarnings(as.numeric(unlist(phase_times_final)))
    if (length(pt_names) == length(pt_vals) && length(pt_vals) > 0) {
      runtime_tbl_final <- rbind(
        runtime_tbl_final,
        data.frame(
          stage = paste0("score_phase_", as.character(pt_names)),
          elapsed_sec = pt_vals,
          stringsAsFactors = FALSE
        )
      )
    }
  }
  results$runtime_timing_table <- runtime_tbl_final
  results$meta$runtime_stage_timing_sec <- stats::setNames(
    suppressWarnings(as.numeric(runtime_tbl_final$elapsed_sec %||% numeric())),
    as.character(runtime_tbl_final$stage %||% character())
  )
  results$meta$line_movement_summary <- line_reprice$movement_summary %||% list()
  if (exists("log_info", mode = "function")) {
    log_info(
      "Line timing mode=%s rows_attempted=%d rows_updated=%d rows_unmatched=%d",
      as.character(results$meta$line_timing_mode %||% "single_stage_snapshot"),
      as.integer(results$meta$line_reprice_rows_attempted %||% 0L),
      as.integer(results$meta$line_reprice_rows_updated %||% 0L),
      as.integer(results$meta$line_reprice_rows_unmatched %||% 0L)
    )
  }
  if (SAVE_DETAILED_RESULTS) {
    .stage("save_full_results_rds_final", saveRDS(results, file.path(report_dir, "full_results_latest.rds")))
  }

  tryCatch({
    if (exists("assert_publish_policy_immutable", mode = "function")) {
      .stage("assert_publish_policy_immutable_post_render", assert_publish_policy_immutable(
        results = results,
        context = "run_day_post_render"
      ))
    }
  }, error = function(e) {
    stop(sprintf("Publish policy immutability assertion failed post-render: %s", conditionMessage(e)))
  })

  list(
    results = results,
    n_games = n_games,
    total_props = total_props,
    pos_ev = pos_ev,
    html_path = html_path,
    schedule_date_used = schedule_date_used,
    availability_reason = availability_reason,
    backtest_file = backtest_meta$file %||% NA_character_,
    backtest_rows = backtest_meta$rows %||% 0L,
    backtest_resolved = backtest_meta$resolved_rows %||% 0L,
    backtest_resolved_non_push = backtest_meta$resolved_non_push %||% backtest_meta$resolved_rows %||% 0L,
    backtest_span_days = backtest_meta$resolved_span_days %||% 0L,
    backtest_push_rate = suppressWarnings(as.numeric(backtest_meta$push_rate %||% NA_real_)),
    backfill_attempted = !is.null(backtest_meta$backfill),
    backfill_message = as.character((backtest_meta$backfill %||% list())$message %||% ""),
    publish_state = as.character(policy$state %||% "C"),
    execution_enabled = isTRUE(policy$execution_enabled),
    execution_enabled_player_props = isTRUE(policy$execution_enabled_player_props %||% policy$execution_enabled),
    execution_enabled_team_markets = isTRUE(policy$execution_enabled_team_markets %||% policy$execution_enabled),
    staking_enabled = isTRUE(policy$staking_enabled),
    domain_states = policy$domain_states %||% list(),
    publish_gate_reasons = as.character(paste(unique(policy$execution_gate_reasons %||% character()), collapse = "; ")),
    compatibility_summary = policy$compatibility_summary %||% list(),
    retrain_attempted = isTRUE(retrain_info$attempted),
    retrain_success = isTRUE(retrain_info$success),
    retrain_message = as.character(retrain_info$message %||% ""),
    retrain_models = as.integer(retrain_info$models %||% 0L),
    line_timing_mode = as.character(results$meta$line_timing_mode %||% "single_stage_snapshot"),
    line_reprice_rows_attempted = as.integer(results$meta$line_reprice_rows_attempted %||% 0L),
    line_reprice_rows_updated = as.integer(results$meta$line_reprice_rows_updated %||% 0L),
    line_reprice_rows_unmatched = as.integer(results$meta$line_reprice_rows_unmatched %||% 0L),
    snapshot_status = as.character(snapshot_status %||% NA_character_),
    postgame_status = as.character(postgame_info$status %||% "unavailable"),
    postgame_message = as.character(postgame_info$message %||% ""),
    postgame_low_accuracy = isTRUE(postgame_info$low_accuracy),
    postgame_run_date = as.character(postgame_info$run_date %||% NA_character_)
  )
}

if (!isTRUE(run_day_source_only)) tryCatch({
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
    if (!is.null(out$line_timing_mode) && nzchar(out$line_timing_mode %||% "")) {
      cat(sprintf(
        "  Line timing:    %s (%d/%d updated, %d unmatched)\n",
        as.character(out$line_timing_mode %||% "single_stage_snapshot"),
        as.integer(out$line_reprice_rows_updated %||% 0L),
        as.integer(out$line_reprice_rows_attempted %||% 0L),
        as.integer(out$line_reprice_rows_unmatched %||% 0L)
      ))
    }
    if (!is.na(out$schedule_date_used) && as.Date(out$schedule_date_used) != as.Date(run_date)) {
      cat(sprintf("  Data date used:  %s (requested %s)\n", as.Date(out$schedule_date_used), as.Date(run_date)))
    }
    if (!is.na(out$availability_reason %||% NA_character_) && nzchar(out$availability_reason %||% "")) {
      cat(sprintf("  Availability:   %s\n", out$availability_reason))
    }
    if (!is.na(out$backtest_file %||% NA_character_) && nzchar(out$backtest_file %||% "")) {
      cat(sprintf("  Backtest CSV:   %s (%d rows; %d resolved_non_push; span=%d days)\n",
                  out$backtest_file,
                  as.integer(out$backtest_rows %||% 0L),
                  as.integer(out$backtest_resolved_non_push %||% out$backtest_resolved %||% 0L),
                  as.integer(out$backtest_span_days %||% 0L)))
    }
    if (isTRUE(out$backfill_attempted) && nzchar(out$backfill_message %||% "")) {
      cat(sprintf("  Backfill:       %s\n", out$backfill_message))
    }
    cat(sprintf("  Publish state:  %s\n", out$publish_state %||% "C"))
    cat(sprintf("  Execution:      %s\n", ifelse(isTRUE(out$execution_enabled), "ENABLED", "DISABLED")))
    cat(sprintf("  Staking:        %s\n", ifelse(isTRUE(out$staking_enabled), "ENABLED", "DISABLED")))
    if (nzchar(out$publish_gate_reasons %||% "")) {
      cat(sprintf("  Publish gates:  %s\n", out$publish_gate_reasons))
    }
    if (isTRUE(out$retrain_attempted)) {
      cat(sprintf("  Retraining:     %s (%d models)\n",
                  ifelse(isTRUE(out$retrain_success), "SUCCESS", "FAILED"),
                  as.integer(out$retrain_models %||% 0L)))
      if (nzchar(out$retrain_message %||% "")) {
        cat(sprintf("  Retrain notes:  %s\n", out$retrain_message))
      }
    }
    if (!is.null(out$postgame_status) && nzchar(out$postgame_status %||% "")) {
      cat(sprintf("  Postgame:       %s%s\n",
                  out$postgame_status,
                  ifelse(nzchar(out$postgame_run_date %||% ""), paste0(" (", out$postgame_run_date, ")"), "")))
      if (nzchar(out$postgame_message %||% "")) {
        cat(sprintf("  Postgame note:  %s\n", out$postgame_message))
      }
    }
    cat(sprintf("  Cycle elapsed:   %.1f sec\n", cycle_elapsed))
    if (!is.null(out$html_path)) cat(sprintf("  Report:          %s\n", out$html_path))

    if (!watch_mode) break
    if (out$n_games == 0) {
      if (!is.na(out$availability_reason %||% NA_character_) && nzchar(out$availability_reason %||% "")) {
        cat("  No games available. Stopping watch mode.\n")
      } else {
        cat("  No active games remain. Stopping watch mode.\n")
      }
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
  if (!is.null(last_cycle$availability_reason) &&
      !is.na(last_cycle$availability_reason) &&
      nzchar(last_cycle$availability_reason)) {
    cat(sprintf("  Availability:    %s\n", last_cycle$availability_reason))
  }
  cat(sprintf("  Props analyzed:  %d\n", last_cycle$total_props %||% 0L))
  cat(sprintf("  Positive EV:     %d\n", last_cycle$pos_ev %||% 0L))
  if (!is.null(last_cycle$line_timing_mode) && nzchar(last_cycle$line_timing_mode %||% "")) {
    cat(sprintf(
      "  Line timing:     %s (%d/%d updated, %d unmatched)\n",
      as.character(last_cycle$line_timing_mode %||% "single_stage_snapshot"),
      as.integer(last_cycle$line_reprice_rows_updated %||% 0L),
      as.integer(last_cycle$line_reprice_rows_attempted %||% 0L),
      as.integer(last_cycle$line_reprice_rows_unmatched %||% 0L)
    ))
  }
  if (!is.null(last_cycle$backtest_file) && !is.na(last_cycle$backtest_file) && nzchar(last_cycle$backtest_file)) {
    cat(sprintf("  Backtest CSV:    %s (%d rows; %d resolved_non_push; span=%d days)\n",
                last_cycle$backtest_file,
                as.integer(last_cycle$backtest_rows %||% 0L),
                as.integer(last_cycle$backtest_resolved_non_push %||% last_cycle$backtest_resolved %||% 0L),
                as.integer(last_cycle$backtest_span_days %||% 0L)))
  }
  if (isTRUE(last_cycle$backfill_attempted) && nzchar(last_cycle$backfill_message %||% "")) {
    cat(sprintf("  Backfill:        %s\n", last_cycle$backfill_message))
  }
  cat(sprintf("  Publish state:   %s\n", last_cycle$publish_state %||% "C"))
  cat(sprintf("  Execution:       %s\n", ifelse(isTRUE(last_cycle$execution_enabled), "ENABLED", "DISABLED")))
  cat(sprintf("  Staking:         %s\n", ifelse(isTRUE(last_cycle$staking_enabled), "ENABLED", "DISABLED")))
  if (!is.null(last_cycle$publish_gate_reasons) && nzchar(last_cycle$publish_gate_reasons %||% "")) {
    cat(sprintf("  Publish gates:   %s\n", last_cycle$publish_gate_reasons))
  }
  if (isTRUE(last_cycle$retrain_attempted)) {
    cat(sprintf("  Retraining:      %s (%d models)\n",
                ifelse(isTRUE(last_cycle$retrain_success), "SUCCESS", "FAILED"),
                as.integer(last_cycle$retrain_models %||% 0L)))
    if (!is.null(last_cycle$retrain_message) && nzchar(last_cycle$retrain_message %||% "")) {
      cat(sprintf("  Retrain notes:   %s\n", last_cycle$retrain_message))
    }
  }
  if (!is.null(last_cycle$postgame_status) && nzchar(last_cycle$postgame_status %||% "")) {
    cat(sprintf("  Postgame:        %s%s\n",
                last_cycle$postgame_status,
                ifelse(nzchar(last_cycle$postgame_run_date %||% ""), paste0(" (", last_cycle$postgame_run_date, ")"), "")))
    if (!is.null(last_cycle$postgame_message) && nzchar(last_cycle$postgame_message %||% "")) {
      cat(sprintf("  Postgame note:   %s\n", last_cycle$postgame_message))
    }
  }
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

if (!isTRUE(run_day_source_only)) cat("\nDone.\n")
