context("Run day artifact governance")

library(testthat)

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}

test_that("default artifact/log behavior overwrites latest files without growth", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))

  old_wd <- getwd()
  td <- tempfile("run_day_artifacts_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  setwd(td)

  old_run_log_keep <- if (exists("RUN_LOG_KEEP_HISTORY", inherits = TRUE)) get("RUN_LOG_KEEP_HISTORY", envir = .GlobalEnv) else FALSE
  old_run_start <- if (exists("run_start", inherits = TRUE)) get("run_start", envir = .GlobalEnv) else NULL
  old_watch_mode <- if (exists("watch_mode", inherits = TRUE)) get("watch_mode", envir = .GlobalEnv) else NULL
  old_sim_count <- if (exists("SIMULATION_COUNT", inherits = TRUE)) get("SIMULATION_COUNT", envir = .GlobalEnv) else NULL
  old_cmd <- if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) get("commandArgs", envir = .GlobalEnv) else NULL
  old_source_only <- Sys.getenv("RUN_DAY_SOURCE_ONLY", unset = NA_character_)

  on.exit({
    setwd(old_wd)
    if (is.null(old_cmd)) {
      if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) rm("commandArgs", envir = .GlobalEnv)
    } else {
      assign("commandArgs", old_cmd, envir = .GlobalEnv)
    }
    if (is.na(old_source_only)) {
      Sys.unsetenv("RUN_DAY_SOURCE_ONLY")
    } else {
      Sys.setenv(RUN_DAY_SOURCE_ONLY = old_source_only)
    }
    assign("RUN_LOG_KEEP_HISTORY", old_run_log_keep, envir = .GlobalEnv)
    if (!is.null(old_run_start)) assign("run_start", old_run_start, envir = .GlobalEnv)
    if (!is.null(old_watch_mode)) assign("watch_mode", old_watch_mode, envir = .GlobalEnv)
    if (!is.null(old_sim_count)) assign("SIMULATION_COUNT", old_sim_count, envir = .GlobalEnv)
    if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  assign("commandArgs", function(trailingOnly = TRUE) character(), envir = .GlobalEnv)
  Sys.setenv(RUN_DAY_SOURCE_ONLY = "true")
  source(file.path(project_root, "run_day.R"), local = .GlobalEnv, chdir = TRUE)

  assign("RUN_LOG_KEEP_HISTORY", FALSE, envir = .GlobalEnv)
  assign("run_start", proc.time(), envir = .GlobalEnv)
  assign("watch_mode", FALSE, envir = .GlobalEnv)
  assign("SIMULATION_COUNT", 500L, envir = .GlobalEnv)

  one_game_props <- tibble::tibble(
    game_id = c("g1", "g1", "g1"),
    player_id = c("p1", "p1", "p1"),
    player_name = c("P One", "P One", "P One"),
    team = c("BOS", "BOS", "BOS"),
    stat = c("points", "rebounds", "assists"),
    line = c(24.5, 7.5, 6.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    prob_over = c(0.54, 0.53, 0.55),
    blended_prob_over = c(0.54, 0.53, 0.55),
    bookmaker = c("draftkings", "draftkings", "draftkings"),
    ev_over = c(0.01, 0.01, 0.01)
  )
  results <- list(
    results = list(
      g1 = list(
        game_id = "g1",
        home_team = "BOS",
        away_team = "LAL",
        prop_probs = one_game_props
      )
    ),
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL")
  )

  for (i in 1:2) {
    render_nba_latest_html(
      results = results,
      run_date = test_run_date,
      output_path = file.path("output", "nba_latest.html")
    )
    export_artifacts(
      results = results,
      html_path = file.path("output", "nba_latest.html"),
      run_date = test_run_date,
      n_games = 1L,
      total_props = 3L,
      pos_ev = 1L,
      cycle_idx = i
    )
  }

  expect_true(file.exists(file.path("run_logs", "audit_context_latest.txt")))
  expect_true(file.exists(file.path("output", "nba_latest.html")))
  expect_equal(length(list.files("run_logs", pattern = "^audit_context_\\d{8}_\\d{6}\\.txt$")), 0)
  expect_equal(length(list.files("output", pattern = "^nba_latest\\.html$")), 1)
})

test_that("attempt_backfill_snapshots runs historical prop backfill when available", {
  skip_if_not(file.exists(file.path(project_root, "run_day.R")))

  old_cmd <- if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) get("commandArgs", envir = .GlobalEnv) else NULL
  old_source_only <- Sys.getenv("RUN_DAY_SOURCE_ONLY", unset = NA_character_)
  old_enabled <- if (exists("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED", inherits = TRUE)) get("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED", envir = .GlobalEnv) else NULL
  old_allow_synth <- if (exists("BACKTEST_AUTO_BACKFILL_ALLOW_SYNTHETIC", inherits = TRUE)) get("BACKTEST_AUTO_BACKFILL_ALLOW_SYNTHETIC", envir = .GlobalEnv) else NULL
  old_hist_backfill <- if (exists("backfill_historical_prop_lines", mode = "function")) get("backfill_historical_prop_lines", mode = "function") else NULL

  td <- tempfile("run_day_hist_backfill_")
  snap_dir <- file.path(td, "snap")
  cache_dir <- file.path(td, "cache")
  dir.create(snap_dir, recursive = TRUE, showWarnings = FALSE)
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)

  called <- FALSE
  mock_hist_backfill <- function(start_date, end_date, cache_dir, ...) {
    called <<- TRUE
    d <- seq.Date(as.Date(start_date), as.Date(end_date), by = "day")
    if (length(d) == 0) return(tibble::tibble())
    data.frame(
      date = d,
      status = rep("created", length(d)),
      source = rep("odds_api_archive", length(d)),
      rows = rep(1L, length(d)),
      cache_file = file.path(cache_dir, sprintf("prop_lines_%s.rds", format(d, "%Y-%m-%d"))),
      stringsAsFactors = FALSE
    )
  }
  assign("backfill_historical_prop_lines", mock_hist_backfill, envir = .GlobalEnv)

  on.exit({
    if (is.null(old_cmd)) {
      if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) rm("commandArgs", envir = .GlobalEnv)
    } else {
      assign("commandArgs", old_cmd, envir = .GlobalEnv)
    }
    if (is.na(old_source_only)) {
      Sys.unsetenv("RUN_DAY_SOURCE_ONLY")
    } else {
      Sys.setenv(RUN_DAY_SOURCE_ONLY = old_source_only)
    }
    if (is.null(old_enabled)) {
      if (exists("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED", envir = .GlobalEnv)) rm("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED", envir = .GlobalEnv)
    } else {
      assign("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED", old_enabled, envir = .GlobalEnv)
    }
    if (is.null(old_allow_synth)) {
      if (exists("BACKTEST_AUTO_BACKFILL_ALLOW_SYNTHETIC", envir = .GlobalEnv)) rm("BACKTEST_AUTO_BACKFILL_ALLOW_SYNTHETIC", envir = .GlobalEnv)
    } else {
      assign("BACKTEST_AUTO_BACKFILL_ALLOW_SYNTHETIC", old_allow_synth, envir = .GlobalEnv)
    }
    if (!is.null(old_hist_backfill)) {
      assign("backfill_historical_prop_lines", old_hist_backfill, envir = .GlobalEnv)
    }
    unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  assign("commandArgs", function(trailingOnly = TRUE) character(), envir = .GlobalEnv)
  Sys.setenv(RUN_DAY_SOURCE_ONLY = "true")
  source(file.path(project_root, "run_day.R"), local = .GlobalEnv, chdir = TRUE)
  assign("backfill_historical_prop_lines", mock_hist_backfill, envir = .GlobalEnv)

  assign("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED", TRUE, envir = .GlobalEnv)
  assign("BACKTEST_AUTO_BACKFILL_ALLOW_SYNTHETIC", FALSE, envir = .GlobalEnv)

  res <- attempt_backfill_snapshots(
    end_date = as.Date("2026-02-16"),
    snapshot_dir = snap_dir,
    cache_dir = cache_dir
  )

  expect_true(isTRUE(called))
  expect_true(is.list(res))
})

test_that("span_recovered reset clears consecutive skips after non-span skip reasons", {
  skip_if_not(file.exists(file.path(project_root, "run_day.R")))
  skip_if_not(exists("get_retraining_health", mode = "function"))

  old_cmd <- if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) get("commandArgs", envir = .GlobalEnv) else NULL
  old_source_only <- Sys.getenv("RUN_DAY_SOURCE_ONLY", unset = NA_character_)
  on.exit({
    if (is.null(old_cmd)) {
      if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) rm("commandArgs", envir = .GlobalEnv)
    } else {
      assign("commandArgs", old_cmd, envir = .GlobalEnv)
    }
    if (is.na(old_source_only)) {
      Sys.unsetenv("RUN_DAY_SOURCE_ONLY")
    } else {
      Sys.setenv(RUN_DAY_SOURCE_ONLY = old_source_only)
    }
  }, add = TRUE)

  assign("commandArgs", function(trailingOnly = TRUE) character(), envir = .GlobalEnv)
  Sys.setenv(RUN_DAY_SOURCE_ONLY = "true")
  source(file.path(project_root, "run_day.R"), local = .GlobalEnv, chdir = TRUE)

  td <- tempfile("run_day_span_reset_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  log_file <- file.path(td, "retraining_log.csv")

  utils::write.csv(
    tibble::tibble(
      timestamp_utc = c("2026-02-18T00:01:00Z", "2026-02-19T00:01:00Z"),
      backtest_file = c("backtest/results/walk_forward_2026-01-04_2026-02-16.csv", "backtest/results/walk_forward_2026-01-04_2026-02-16.csv"),
      success = c(FALSE, FALSE),
      models = c(0L, 0L),
      train_rows = c(0L, 0L),
      resolved_rows = c(29L, 29L),
      push_rows = c(0L, 0L),
      push_rate = c(0, 0),
      rolling_from = c(NA_character_, NA_character_),
      span_days = c(NA_integer_, NA_integer_),
      is_skip = c(TRUE, TRUE),
      skip_reason = c("insufficient_resolved_rows", "insufficient_resolved_rows"),
      pending_due_span = c(FALSE, FALSE),
      event_type = c("retrain_attempt", "retrain_attempt"),
      message = c(
        "Retraining skipped: insufficient resolved backtest rows (29; min rows=250, min resolved=150).",
        "Retraining skipped: insufficient resolved backtest rows (29; min rows=250, min resolved=150)."
      )
    ),
    log_file,
    row.names = FALSE
  )

  append_retraining_span_reset(
    backtest_meta = list(
      file = "backtest/results/walk_forward_2026-01-04_2026-02-16.csv",
      resolved_non_push = 3729L,
      push_rows = 473L,
      push_rate = 0.0966,
      resolved_span_days = 39L
    ),
    note = "Retraining prerequisites recovered.",
    log_file = log_file
  )

  health <- get_retraining_health(log_file = log_file)
  expect_equal(as.integer(health$consecutive_skips %||% NA_integer_), 0L)
  expect_equal(as.character(health$latest_event_type %||% NA_character_), "span_recovered")
})

test_that("shared player-log preload decision skips no-games runs by default and honors overrides", {
  skip_if_not(file.exists(file.path(project_root, "run_day.R")))

  old_cmd <- if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) get("commandArgs", envir = .GlobalEnv) else NULL
  old_source_only <- Sys.getenv("RUN_DAY_SOURCE_ONLY", unset = NA_character_)
  old_preload_mode <- Sys.getenv("PREGAME_PRELOAD_LOGS_FOR_REPORTS", unset = NA_character_)
  on.exit({
    if (is.null(old_cmd)) {
      if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) rm("commandArgs", envir = .GlobalEnv)
    } else {
      assign("commandArgs", old_cmd, envir = .GlobalEnv)
    }
    if (is.na(old_source_only)) {
      Sys.unsetenv("RUN_DAY_SOURCE_ONLY")
    } else {
      Sys.setenv(RUN_DAY_SOURCE_ONLY = old_source_only)
    }
    if (is.na(old_preload_mode)) {
      Sys.unsetenv("PREGAME_PRELOAD_LOGS_FOR_REPORTS")
    } else {
      Sys.setenv(PREGAME_PRELOAD_LOGS_FOR_REPORTS = old_preload_mode)
    }
  }, add = TRUE)

  assign("commandArgs", function(trailingOnly = TRUE) character(), envir = .GlobalEnv)
  Sys.setenv(RUN_DAY_SOURCE_ONLY = "true")
  source(file.path(project_root, "run_day.R"), local = .GlobalEnv, chdir = TRUE)

  skip_if_not(exists(".should_preload_shared_logs", mode = "function"))

  Sys.unsetenv("PREGAME_PRELOAD_LOGS_FOR_REPORTS")
  expect_true(.should_preload_shared_logs(no_games_available = FALSE))
  expect_false(.should_preload_shared_logs(no_games_available = TRUE))

  Sys.setenv(PREGAME_PRELOAD_LOGS_FOR_REPORTS = "true")
  expect_true(.should_preload_shared_logs(no_games_available = TRUE))

  Sys.setenv(PREGAME_PRELOAD_LOGS_FOR_REPORTS = "false")
  expect_false(.should_preload_shared_logs(no_games_available = FALSE))
})
