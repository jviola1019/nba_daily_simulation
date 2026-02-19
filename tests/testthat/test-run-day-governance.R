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
