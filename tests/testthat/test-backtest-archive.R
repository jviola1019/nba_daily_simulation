context("Backtest archive builder")

library(testthat)

if (!exists("build_backtest_csv_from_snapshots", mode = "function")) {
  root <- if (exists("project_root", inherits = TRUE)) {
    get("project_root", inherits = TRUE)
  } else {
    normalizePath(file.path(dirname(getwd()), ".."), winslash = "/")
  }
  src <- file.path(root, "R", "backtest_archive.R")
  if (file.exists(src)) {
    tryCatch(source(src), error = function(e) NULL)
  }
}

test_that("build_backtest_csv_from_snapshots writes resolved walk_forward CSV", {
  skip_if_not(exists("build_backtest_csv_from_snapshots", mode = "function"))

  old_safe_logs <- if (exists("safe_load_player_logs", inherits = TRUE)) {
    get("safe_load_player_logs", envir = .GlobalEnv)
  } else NULL
  old_wd <- getwd()

  td <- tempfile("bt_archive_")
  td_snap <- file.path(td, "snapshots")
  td_out <- file.path(td, "results")
  dir.create(td_snap, recursive = TRUE, showWarnings = FALSE)
  dir.create(td_out, recursive = TRUE, showWarnings = FALSE)

  on.exit({
    if (is.null(old_safe_logs)) {
      if (exists("safe_load_player_logs", envir = .GlobalEnv, inherits = FALSE)) {
        rm("safe_load_player_logs", envir = .GlobalEnv)
      }
    } else {
      assign("safe_load_player_logs", old_safe_logs, envir = .GlobalEnv)
    }
    setwd(old_wd)
    if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  setwd(td)

  snap <- list(
    list(
      summaries = tibble::tibble(),
      prop_probs = tibble::tibble(
        event_id = "gid_1",
        player_id = "p_1",
        player_name = "Test Player",
        stat = "points",
        line = 20.5,
        over_odds = -110,
        under_odds = -110,
        prob_over = 0.56,
        prob_over_cal = 0.57,
        blended_prob_over = 0.55,
        market_prob_over = 0.50,
        sportsbook = "draftkings",
        source = "csv"
      ),
      sim_list = list(),
      game_id = "gid_1",
      home_team = "BOS",
      away_team = "LAL"
    )
  )
  saveRDS(snap, file.path(td_snap, "simulation_results_2026-02-11.rds"))

  assign("safe_load_player_logs", function(start_date, end_date, force_refresh = FALSE) {
    tibble::tibble(
      game_id = "gid_1",
      game_date = as.Date("2026-02-11"),
      season = 2026L,
      player_id = "p_1",
      player_name = "Test Player",
      team = "BOS",
      opponent = "LAL",
      is_home = TRUE,
      starter = TRUE,
      minutes = 34,
      points = 25,
      rebounds = 6,
      assists = 5,
      steals = 1,
      blocks = 0,
      turnovers = 2,
      fg_made = 8,
      fg_attempted = 16,
      ft_made = 5,
      fg3_made = 2
    )
  }, envir = .GlobalEnv)

  meta <- build_backtest_csv_from_snapshots(
    snapshot_dir = td_snap,
    out_dir = td_out,
    start_date = as.Date("2026-02-11"),
    end_date = as.Date("2026-02-11"),
    min_rows = 1L
  )

  expect_true(file.exists(meta$file))
  expect_equal(meta$rows, 1)
  expect_equal(meta$resolved_rows, 1)

  out <- utils::read.csv(meta$file, stringsAsFactors = FALSE)
  expect_true("actual_over" %in% names(out))
  expect_true("resolution_method" %in% names(out))
  expect_equal(as.integer(out$actual_over[[1]]), 1L)
})
