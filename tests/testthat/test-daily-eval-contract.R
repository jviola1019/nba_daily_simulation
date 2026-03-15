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

test_that("daily_stats_update preloads backtest once and reuses across domains", {
  src <- file.path(project_root, "R", "daily_eval_contract.R")
  source(src, local = .GlobalEnv)
  skip_if_not(exists("daily_stats_update", mode = "function"))

  td <- tempfile("daily_eval_contract_reuse_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt_dir <- file.path(td, "backtest", "results")
  dir.create(bt_dir, recursive = TRUE, showWarnings = FALSE)

  old_load_backtest <- if (exists("load_backtest", mode = "function")) get("load_backtest", mode = "function") else NULL
  on.exit({
    if (!is.null(old_load_backtest)) {
      assign("load_backtest", old_load_backtest, envir = .GlobalEnv)
    } else if (exists("load_backtest", mode = "function")) {
      rm("load_backtest", envir = .GlobalEnv)
    }
  }, add = TRUE)

  load_calls <- 0L
  assign("load_backtest", function(backtest_dir, start_date, end_date) {
    load_calls <<- load_calls + 1L
    tibble::tibble(
      game_date = as.Date(c("2026-02-19", "2026-02-20", "2026-02-20")),
      eval_domain = c("player_props", "team_markets", "player_props"),
      actual_over = c(1, 0, 1),
      actual_push = c(0L, 0L, 0L),
      p_market = c(0.52, 0.48, 0.55),
      p_model_raw = c(0.54, 0.46, 0.58),
      p_model_cal = c(0.55, 0.45, 0.59),
      p_blended = c(0.54, 0.46, 0.57),
      line = c(20.5, 210.5, 22.5),
      stat_type = c("points", "totals", "points")
    )
  }, envir = .GlobalEnv)

  seen <- list()
  fake_eval <- function(start_date, end_date, domain, out_dir, ..., backtest_df = NULL) {
    dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
    dots <- list(...)
    bt <- backtest_df
    if (is.null(bt) && "backtest_df" %in% names(dots)) bt <- dots$backtest_df
    seen[[length(seen) + 1L]] <<- list(domain = domain, n = if (is.null(bt)) 0L else nrow(bt))
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "metrics_summary.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "metrics_by_bucket.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "calibration_plot_data.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "model_comparison.csv"), row.names = FALSE)
    utils::write.csv(data.frame(a = 1), file.path(out_dir, "stat_tests.csv"), row.names = FALSE)
    writeLines(
      c(
        "generated_utc=2026-02-24T23:00:00Z",
        sprintf("start=%s", as.character(start_date)),
        sprintf("end=%s", as.character(end_date)),
        sprintf("domain=%s", domain),
        "rows=3",
        "status=ok"
      ),
      file.path(out_dir, "eval_context_latest.txt")
    )
    invisible(list(rows = 3L))
  }

  daily_stats_update(
    run_date = as.Date("2026-02-24"),
    output_dir = file.path(td, "output"),
    backtest_dir = bt_dir,
    refresh_backtest = FALSE,
    run_eval_fn = fake_eval,
    log_fn = function(...) invisible(NULL)
  )

  expect_equal(load_calls, 1L)
  expect_equal(length(seen), 3L)
  expect_true(all(vapply(seen, function(x) as.integer(x$n) > 0L, logical(1))))
})
