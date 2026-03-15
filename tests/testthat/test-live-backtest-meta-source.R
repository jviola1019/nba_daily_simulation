library(testthat)

.source_live_loop_for_meta_tests <- function() {
  old_cmd <- if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) get("commandArgs", envir = .GlobalEnv) else NULL
  old_flag <- Sys.getenv("RUN_LIVE_LOOP_SOURCE_ONLY", unset = NA_character_)
  assign("commandArgs", function(trailingOnly = TRUE) character(), envir = .GlobalEnv)
  Sys.setenv(RUN_LIVE_LOOP_SOURCE_ONLY = "true")
  source(file.path(project_root, "scripts", "run_live_loop.R"), local = .GlobalEnv, chdir = TRUE)
  list(old_cmd = old_cmd, old_flag = old_flag)
}

.restore_live_loop_for_meta_tests <- function(state) {
  if (is.null(state$old_cmd)) {
    if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) rm("commandArgs", envir = .GlobalEnv)
  } else {
    assign("commandArgs", state$old_cmd, envir = .GlobalEnv)
  }
  if (is.na(state$old_flag)) Sys.unsetenv("RUN_LIVE_LOOP_SOURCE_ONLY") else Sys.setenv(RUN_LIVE_LOOP_SOURCE_ONLY = state$old_flag)
  invisible(NULL)
}

test_that("live loop backtest meta helper reads latest real walk-forward metadata", {
  state <- .source_live_loop_for_meta_tests()
  on.exit(.restore_live_loop_for_meta_tests(state), add = TRUE)
  skip_if_not(exists(".live_latest_backtest_meta", mode = "function"))

  td <- tempfile("live_bt_meta_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  bt_file <- file.path(td, "walk_forward_2026-02-19_2026-03-05.csv")
  utils::write.csv(
    tibble::tibble(
      game_date = as.Date(c("2026-03-01", "2026-03-02", "2026-03-03")),
      actual_over = c(1, 0, 1),
      actual_push = c(FALSE, TRUE, FALSE)
    ),
    bt_file,
    row.names = FALSE
  )

  old_bt_dir <- get0("SEASON_BACKTEST_RESULTS_DIR", ifnotfound = file.path("backtest", "results"), inherits = TRUE)
  old_live_bt <- get0("LIVE_POLICY_USE_LATEST_BACKTEST_META", ifnotfound = TRUE, inherits = TRUE)
  on.exit({
    assign("SEASON_BACKTEST_RESULTS_DIR", old_bt_dir, envir = .GlobalEnv)
    assign("LIVE_POLICY_USE_LATEST_BACKTEST_META", old_live_bt, envir = .GlobalEnv)
  }, add = TRUE)
  assign("SEASON_BACKTEST_RESULTS_DIR", td, envir = .GlobalEnv)
  assign("LIVE_POLICY_USE_LATEST_BACKTEST_META", TRUE, envir = .GlobalEnv)

  meta <- .live_latest_backtest_meta(as.Date("2026-03-05"))
  expect_equal(as.character(meta$source), "latest_walk_forward")
  expect_true(grepl("walk_forward_", as.character(meta$file), fixed = TRUE))
  expect_equal(as.integer(meta$rows), 3L)
  expect_equal(as.integer(meta$resolved_rows), 3L)
  expect_equal(as.integer(meta$resolved_non_push), 2L)
  expect_equal(as.integer(meta$push_rows), 1L)
})

test_that("live publish policy path passes real backtest meta instead of zero stubs", {
  state <- .source_live_loop_for_meta_tests()
  on.exit(.restore_live_loop_for_meta_tests(state), add = TRUE)
  skip_if_not(exists(".apply_live_publish_policy", mode = "function"))

  td <- tempfile("live_bt_meta_apply_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  bt_file <- file.path(td, "walk_forward_2026-02-19_2026-03-05.csv")
  utils::write.csv(
    tibble::tibble(
      game_date = as.Date(c("2026-03-01", "2026-03-02")),
      actual_over = c(1, 0),
      actual_push = c(FALSE, FALSE)
    ),
    bt_file,
    row.names = FALSE
  )

  old_bt_dir <- get0("SEASON_BACKTEST_RESULTS_DIR", ifnotfound = file.path("backtest", "results"), inherits = TRUE)
  old_live_bt <- get0("LIVE_POLICY_USE_LATEST_BACKTEST_META", ifnotfound = TRUE, inherits = TRUE)
  old_eval <- if (exists("evaluate_publish_policy", envir = .GlobalEnv, inherits = FALSE)) get("evaluate_publish_policy", envir = .GlobalEnv) else NULL
  on.exit({
    assign("SEASON_BACKTEST_RESULTS_DIR", old_bt_dir, envir = .GlobalEnv)
    assign("LIVE_POLICY_USE_LATEST_BACKTEST_META", old_live_bt, envir = .GlobalEnv)
    if (is.null(old_eval)) {
      if (exists("evaluate_publish_policy", envir = .GlobalEnv, inherits = FALSE)) rm("evaluate_publish_policy", envir = .GlobalEnv)
    } else {
      assign("evaluate_publish_policy", old_eval, envir = .GlobalEnv)
    }
  }, add = TRUE)
  assign("SEASON_BACKTEST_RESULTS_DIR", td, envir = .GlobalEnv)
  assign("LIVE_POLICY_USE_LATEST_BACKTEST_META", TRUE, envir = .GlobalEnv)

  captured <- list(backtest_meta = NULL, policy_scope = NA_character_)
  assign("evaluate_publish_policy", function(results, run_date, schedule_date_used, user_supplied_date, backtest_meta, policy_scope = "pregame") {
    captured$backtest_meta <<- backtest_meta
    captured$policy_scope <<- policy_scope
    list(
      state = "A",
      execution_enabled = TRUE,
      execution_enabled_player_props = TRUE,
      execution_enabled_team_markets = TRUE,
      staking_enabled = TRUE,
      recommendations_enabled = TRUE,
      domain_states = list(player_props = "A", team_markets = "A", overall = "A"),
      governance_rows = tibble::tibble(),
      dq_rows = tibble::tibble(),
      coverage_by_game = tibble::tibble(),
      compatibility_report = list(game_metrics = tibble::tibble(), side_mix_metrics = tibble::tibble(), baseline_stats = tibble::tibble()),
      compatibility_summary = list(enabled = TRUE, scope = "live", message = "ok")
    )
  }, envir = .GlobalEnv)

  out <- .apply_live_publish_policy(
    results = list(
      results = list(),
      schedule = tibble::tibble(game_id = "g1"),
      live_market_table = tibble::tibble(),
      meta = list()
    ),
    run_date = as.Date("2026-03-05")
  )

  expect_equal(as.character(captured$policy_scope), "live")
  expect_true(is.list(captured$backtest_meta))
  expect_gt(as.integer(captured$backtest_meta$rows), 0L)
  expect_gt(as.integer(captured$backtest_meta$resolved_non_push), 0L)
  expect_equal(as.character(out$meta$live_backtest_meta_source), "latest_walk_forward")
})
