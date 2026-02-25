context("Evaluation freshness checks")

library(testthat)

test_that("check_eval_freshness fails when stamp lags latest resolved archive date", {
  source(file.path(project_root, "R", "daily_eval_contract.R"), local = .GlobalEnv)
  skip_if_not(exists("check_eval_freshness", mode = "function"))

  out <- check_eval_freshness(list(
    eval_window_end = "2026-02-20",
    latest_resolved_archive_date = "2026-02-24",
    no_new_resolved_rows_reason = ""
  ), max_lag_days = 1L)

  expect_false(isTRUE(out$ok))
  expect_equal(as.integer(out$lag_days), 4L)
  expect_match(out$reason, "lags latest resolved archive date")
})

test_that("check_eval_freshness passes when lag is explained deterministically", {
  source(file.path(project_root, "R", "daily_eval_contract.R"), local = .GlobalEnv)
  skip_if_not(exists("check_eval_freshness", mode = "function"))

  out <- check_eval_freshness(list(
    eval_window_end = "2026-02-20",
    latest_resolved_archive_date = "2026-02-24",
    no_new_resolved_rows_reason = "No new resolved rows beyond 2026-02-20 as of run_date=2026-02-24."
  ), max_lag_days = 1L)

  expect_true(isTRUE(out$ok))
  expect_equal(as.integer(out$lag_days), 4L)
  expect_match(out$reason, "explained")
})

test_that("check_eval_freshness passes when stamp is current vs latest resolved", {
  source(file.path(project_root, "R", "daily_eval_contract.R"), local = .GlobalEnv)
  skip_if_not(exists("check_eval_freshness", mode = "function"))

  out <- check_eval_freshness(list(
    eval_window_end = "2026-02-24",
    latest_resolved_archive_date = "2026-02-24"
  ), max_lag_days = 1L)

  expect_true(isTRUE(out$ok))
  expect_equal(as.integer(out$lag_days), 0L)
})
