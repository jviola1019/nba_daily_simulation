context("Daily evaluation contract")

library(testthat)

test_that("daily_stats_update runs all evaluation domains and writes eval_latest.json", {
  skip_if_not_installed("jsonlite")

  src <- file.path(project_root, "R", "daily_eval_contract.R")
  source(src, local = .GlobalEnv)
  skip_if_not(exists("daily_stats_update", mode = "function"))

  td <- tempfile("daily_eval_contract_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt_dir <- file.path(td, "backtest", "results")
  dir.create(bt_dir, recursive = TRUE, showWarnings = FALSE)
  bt_file <- file.path(bt_dir, "walk_forward_fixture.csv")
  bt <- data.frame(
    game_date = c("2026-02-19", "2026-02-20", "2026-02-20"),
    actual_over = c(1, 0, 1),
    actual_push = c(0, 0, 0),
    stringsAsFactors = FALSE
  )
  utils::write.csv(bt, bt_file, row.names = FALSE)

  calls <- list()
  fake_eval <- function(start_date, end_date, domain, out_dir, ...) {
    dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
    rows <- if (identical(domain, "team_markets")) 0L else if (identical(domain, "overall")) 3L else 3L
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "metrics_summary.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "metrics_by_bucket.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "calibration_plot_data.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "model_comparison.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "stat_tests.csv"), row.names = FALSE)
    status <- if (rows > 0L) "ok" else "unevaluable"
    writeLines(
      c(
        "generated_utc=2026-02-24T23:00:00Z",
        sprintf("start=%s", as.character(start_date)),
        sprintf("end=%s", as.character(end_date)),
        sprintf("domain=%s", domain),
        sprintf("rows=%d", rows),
        sprintf("status=%s", status)
      ),
      file.path(out_dir, "eval_context_latest.txt")
    )
    calls[[length(calls) + 1L]] <<- list(domain = domain, start = as.character(start_date), end = as.character(end_date), out_dir = out_dir)
    invisible(list(rows = rows))
  }

  stamp <- daily_stats_update(
    run_date = as.Date("2026-02-24"),
    output_dir = file.path(td, "output"),
    backtest_file = bt_file,
    backtest_dir = bt_dir,
    refresh_backtest = FALSE,
    run_eval_fn = fake_eval,
    log_fn = function(...) invisible(NULL)
  )

  expect_true(file.exists(file.path(td, "output", "eval_latest.json")))
  expect_equal(length(calls), 3L)
  expect_equal(sort(vapply(calls, `[[`, character(1), "domain")), sort(c("player_props", "team_markets", "overall")))

  parsed <- jsonlite::fromJSON(file.path(td, "output", "eval_latest.json"), simplifyVector = FALSE)
  expect_equal(as.character(parsed$run_date), "2026-02-24")
  expect_equal(as.character(parsed$mode), "run_day")
  expect_equal(as.character(parsed$eval_window_start), "2026-02-19")
  expect_equal(as.character(parsed$eval_window_end), "2026-02-20")
  expect_equal(as.character(parsed$latest_resolved_archive_date), "2026-02-20")
  expect_equal(as.integer(parsed$lag_vs_latest_resolved_days), 0L)
  expect_true(is.list(parsed$domains))
  expect_true(all(c("player_props", "team_markets", "overall") %in% names(parsed$domains)))
  expect_equal(as.integer(parsed$domains$overall$rows), 3L)

  expect_equal(as.character(stamp$generated_utc), "2026-02-24T23:00:00Z")
})

test_that("daily_stats_update writes freshness stamp even when no resolved rows exist", {
  skip_if_not_installed("jsonlite")

  src <- file.path(project_root, "R", "daily_eval_contract.R")
  source(src, local = .GlobalEnv)
  skip_if_not(exists("daily_stats_update", mode = "function"))

  td <- tempfile("daily_eval_contract_empty_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt_dir <- file.path(td, "backtest", "results")
  dir.create(bt_dir, recursive = TRUE, showWarnings = FALSE)
  bt_file <- file.path(bt_dir, "walk_forward_fixture.csv")
  utils::write.csv(data.frame(game_date = character(), actual_over = numeric(), actual_push = integer()), bt_file, row.names = FALSE)

  fake_eval <- function(start_date, end_date, domain, out_dir, ...) {
    dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
    writeLines(
      c(
        "generated_utc=2026-02-24T23:00:00Z",
        sprintf("start=%s", as.character(start_date)),
        sprintf("end=%s", as.character(end_date)),
        sprintf("domain=%s", domain),
        "rows=0",
        "status=unevaluable",
        "reason=no_resolved_rows"
      ),
      file.path(out_dir, "eval_context_latest.txt")
    )
    invisible(list(rows = 0L))
  }

  parsed <- daily_stats_update(
    run_date = as.Date("2026-02-24"),
    output_dir = file.path(td, "output"),
    backtest_file = bt_file,
    backtest_dir = bt_dir,
    refresh_backtest = FALSE,
    run_eval_fn = fake_eval,
    log_fn = function(...) invisible(NULL)
  )

  expect_true(file.exists(file.path(td, "output", "eval_latest.json")))
  expect_true(is.list(parsed))
  expect_equal(as.integer(parsed$backtest_resolved_rows), 0L)
  expect_equal(as.character(parsed$latest_resolved_archive_date), NA_character_)
})
