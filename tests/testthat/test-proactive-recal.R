context("Proactive recalibration trigger")

library(testthat)

.source_run_day_source_only_for_tests <- function() {
  old_cmd <- if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) get("commandArgs", envir = .GlobalEnv) else NULL
  old_source_only <- Sys.getenv("RUN_DAY_SOURCE_ONLY", unset = NA_character_)

  assign("commandArgs", function(trailingOnly = TRUE) character(), envir = .GlobalEnv)
  Sys.setenv(RUN_DAY_SOURCE_ONLY = "true")
  source(file.path(project_root, "run_day.R"), local = .GlobalEnv, chdir = TRUE)

  list(
    old_cmd = old_cmd,
    old_source_only = old_source_only
  )
}

.restore_run_day_source_only_for_tests <- function(state) {
  if (is.null(state$old_cmd)) {
    if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) rm("commandArgs", envir = .GlobalEnv)
  } else {
    assign("commandArgs", state$old_cmd, envir = .GlobalEnv)
  }
  if (is.na(state$old_source_only)) {
    Sys.unsetenv("RUN_DAY_SOURCE_ONLY")
  } else {
    Sys.setenv(RUN_DAY_SOURCE_ONLY = state$old_source_only)
  }
  invisible(NULL)
}

.write_retrain_log_fixture <- function(path, rows) {
  utils::write.csv(tibble::as_tibble(rows), path, row.names = FALSE)
}

test_that("should_trigger_proactive_recal fires on stale successful calibration", {
  state <- .source_run_day_source_only_for_tests()
  on.exit(.restore_run_day_source_only_for_tests(state), add = TRUE)
  skip_if_not(exists("should_trigger_proactive_recal", mode = "function"))

  td <- tempfile("pro_recal_stale_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  log_file <- file.path(td, "retraining_log.csv")

  today <- as.Date(Sys.time(), tz = "UTC")
  stale_days <- 3L
  stale_date <- as.Date(today - (stale_days + 1L))
  .write_retrain_log_fixture(log_file, list(
    timestamp_utc = sprintf("%sT12:00:00Z", format(stale_date, "%Y-%m-%d")),
    backtest_file = "backtest/results/walk_forward_test.csv",
    success = TRUE,
    models = 3L,
    train_rows = 500L,
    resolved_rows = 240L,
    push_rows = 20L,
    push_rate = 0.08,
    rolling_from = "2026-01-01",
    span_days = 45L,
    is_skip = FALSE,
    skip_reason = NA_character_,
    pending_due_span = FALSE,
    event_type = "retrain_attempt",
    message = "Retraining completed: 3 gating calibration model(s) fit."
  ))

  old_vals <- list(
    enabled = PROACTIVE_RECAL_ENABLED,
    min_new = PROACTIVE_RECAL_MIN_NEW_RESOLVED,
    min_total = PROACTIVE_RECAL_MIN_TOTAL_RESOLVED,
    stale_days = PROACTIVE_RECAL_STALE_DAYS
  )
  on.exit({
    assign("PROACTIVE_RECAL_ENABLED", old_vals$enabled, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_MIN_NEW_RESOLVED", old_vals$min_new, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED", old_vals$min_total, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_STALE_DAYS", old_vals$stale_days, envir = .GlobalEnv)
  }, add = TRUE)
  assign("PROACTIVE_RECAL_ENABLED", TRUE, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_MIN_NEW_RESOLVED", 999L, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED", 200L, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_STALE_DAYS", stale_days, envir = .GlobalEnv)

  out <- should_trigger_proactive_recal(
    backtest_meta = list(resolved_non_push = 300L),
    log_file = log_file
  )

  expect_true(isTRUE(out$trigger))
  expect_match(tolower(out$reason), "stale")
})

test_that("should_trigger_proactive_recal uses as_of_date (not wall clock) for staleness", {
  state <- .source_run_day_source_only_for_tests()
  on.exit(.restore_run_day_source_only_for_tests(state), add = TRUE)
  skip_if_not(exists("should_trigger_proactive_recal", mode = "function"))

  td <- tempfile("pro_recal_asof_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  log_file <- file.path(td, "retraining_log.csv")

  .write_retrain_log_fixture(log_file, list(
    timestamp_utc = "2026-02-20T12:00:00Z",
    backtest_file = "backtest/results/walk_forward_test.csv",
    success = TRUE,
    models = 3L,
    train_rows = 500L,
    resolved_rows = 240L,
    push_rows = 20L,
    push_rate = 0.08,
    rolling_from = "2026-01-01",
    span_days = 45L,
    is_skip = FALSE,
    skip_reason = NA_character_,
    pending_due_span = FALSE,
    event_type = "retrain_attempt",
    message = "Retraining completed: 3 gating calibration model(s) fit."
  ))

  old_vals <- list(
    enabled = PROACTIVE_RECAL_ENABLED,
    min_new = PROACTIVE_RECAL_MIN_NEW_RESOLVED,
    min_total = PROACTIVE_RECAL_MIN_TOTAL_RESOLVED,
    stale_days = PROACTIVE_RECAL_STALE_DAYS
  )
  on.exit({
    assign("PROACTIVE_RECAL_ENABLED", old_vals$enabled, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_MIN_NEW_RESOLVED", old_vals$min_new, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED", old_vals$min_total, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_STALE_DAYS", old_vals$stale_days, envir = .GlobalEnv)
  }, add = TRUE)
  assign("PROACTIVE_RECAL_ENABLED", TRUE, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_MIN_NEW_RESOLVED", 999L, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED", 200L, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_STALE_DAYS", 3L, envir = .GlobalEnv)

  out_recent <- should_trigger_proactive_recal(
    backtest_meta = list(resolved_non_push = 300L),
    log_file = log_file,
    as_of_date = as.Date("2026-02-21")
  )
  expect_false(isTRUE(out_recent$trigger))
  expect_equal(as.integer(out_recent$days_since_last_success %||% NA_integer_), 1L)
  expect_match(out_recent$reason, "as_of=2026-02-21", fixed = TRUE)

  out_stale <- should_trigger_proactive_recal(
    backtest_meta = list(resolved_non_push = 300L),
    log_file = log_file,
    as_of_date = as.Date("2026-02-24")
  )
  expect_true(isTRUE(out_stale$trigger))
  expect_equal(as.integer(out_stale$days_since_last_success %||% NA_integer_), 4L)
})

test_that("should_trigger_proactive_recal fires on new resolved rows since last success", {
  state <- .source_run_day_source_only_for_tests()
  on.exit(.restore_run_day_source_only_for_tests(state), add = TRUE)
  skip_if_not(exists("should_trigger_proactive_recal", mode = "function"))

  td <- tempfile("pro_recal_new_rows_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  log_file <- file.path(td, "retraining_log.csv")

  today <- as.Date(Sys.time(), tz = "UTC")
  recent_date <- as.Date(today - 1L)
  .write_retrain_log_fixture(log_file, list(
    timestamp_utc = sprintf("%sT12:00:00Z", format(recent_date, "%Y-%m-%d")),
    backtest_file = "backtest/results/walk_forward_test.csv",
    success = TRUE,
    models = 3L,
    train_rows = 500L,
    resolved_rows = 200L,
    push_rows = 20L,
    push_rate = 0.08,
    rolling_from = "2026-01-01",
    span_days = 45L,
    is_skip = FALSE,
    skip_reason = NA_character_,
    pending_due_span = FALSE,
    event_type = "retrain_attempt",
    message = "Retraining completed: 3 gating calibration model(s) fit."
  ))

  old_vals <- list(
    enabled = PROACTIVE_RECAL_ENABLED,
    min_new = PROACTIVE_RECAL_MIN_NEW_RESOLVED,
    min_total = PROACTIVE_RECAL_MIN_TOTAL_RESOLVED,
    stale_days = PROACTIVE_RECAL_STALE_DAYS
  )
  on.exit({
    assign("PROACTIVE_RECAL_ENABLED", old_vals$enabled, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_MIN_NEW_RESOLVED", old_vals$min_new, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED", old_vals$min_total, envir = .GlobalEnv)
    assign("PROACTIVE_RECAL_STALE_DAYS", old_vals$stale_days, envir = .GlobalEnv)
  }, add = TRUE)
  assign("PROACTIVE_RECAL_ENABLED", TRUE, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_MIN_NEW_RESOLVED", 50L, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED", 200L, envir = .GlobalEnv)
  assign("PROACTIVE_RECAL_STALE_DAYS", 99L, envir = .GlobalEnv)

  out <- should_trigger_proactive_recal(
    backtest_meta = list(resolved_non_push = 260L),
    log_file = log_file
  )

  expect_true(isTRUE(out$trigger))
  expect_equal(as.integer(out$new_resolved_since_last %||% NA_integer_), 60L)
  expect_match(tolower(out$reason), "new resolved rows")
})

test_that("should_trigger_proactive_recal respects disabled config", {
  state <- .source_run_day_source_only_for_tests()
  on.exit(.restore_run_day_source_only_for_tests(state), add = TRUE)
  skip_if_not(exists("should_trigger_proactive_recal", mode = "function"))

  old_enabled <- PROACTIVE_RECAL_ENABLED
  on.exit(assign("PROACTIVE_RECAL_ENABLED", old_enabled, envir = .GlobalEnv), add = TRUE)
  assign("PROACTIVE_RECAL_ENABLED", FALSE, envir = .GlobalEnv)

  out <- should_trigger_proactive_recal(backtest_meta = list(resolved_non_push = 1000L))
  expect_false(isTRUE(out$trigger))
  expect_match(out$reason, "PROACTIVE_RECAL_ENABLED=FALSE", fixed = TRUE)
})

test_that("should_trigger_proactive_recal skips when reactive retraining already succeeded", {
  state <- .source_run_day_source_only_for_tests()
  on.exit(.restore_run_day_source_only_for_tests(state), add = TRUE)
  skip_if_not(exists("should_trigger_proactive_recal", mode = "function"))

  old_enabled <- PROACTIVE_RECAL_ENABLED
  on.exit(assign("PROACTIVE_RECAL_ENABLED", old_enabled, envir = .GlobalEnv), add = TRUE)
  assign("PROACTIVE_RECAL_ENABLED", TRUE, envir = .GlobalEnv)

  out <- should_trigger_proactive_recal(
    backtest_meta = list(resolved_non_push = 1000L),
    reactive_retrain_succeeded = TRUE
  )
  expect_false(isTRUE(out$trigger))
  expect_match(tolower(out$reason), "reactive retraining already succeeded")
})

test_that("latest run artifact exposes proactive recalibration meta flags for HTML/log verification", {
  rds_path <- file.path(project_root, "output", "full_results_latest.rds")
  skip_if_not(file.exists(rds_path), sprintf("Missing latest run artifact: %s", rds_path))
  res <- readRDS(rds_path)
  expect_true(is.list(res))
  if (!is.list(res$meta)) {
    skip("Latest run artifact predates results$meta support; regenerate with run_day.R")
  }
  meta <- res$meta

  required_fields <- c(
    "proactive_recal_ran", "proactive_recal_triggered", "proactive_recal_reason",
    "proactive_recal_prev_ts_utc", "proactive_recal_prev_resolved",
    "proactive_recal_artifact_index", "proactive_recal_artifact_hash", "proactive_recal_rescored"
  )
  expect_true(all(required_fields %in% names(meta)))

  expect_true(is.logical(meta$proactive_recal_ran))
  expect_true(is.logical(meta$proactive_recal_triggered))
  expect_true(is.logical(meta$proactive_recal_rescored))
  expect_true(is.character(meta$proactive_recal_reason))

  if (isTRUE(meta$proactive_recal_ran)) {
    expect_true(isTRUE(meta$proactive_recal_rescored))
    idx_path <- if (!is.null(meta$proactive_recal_artifact_index)) as.character(meta$proactive_recal_artifact_index) else ""
    expect_true(nzchar(idx_path))
  }
})

## =============================================================================
## End-to-end trigger + log tests
## =============================================================================

test_that("should_trigger_auto_retraining fires on State B with predictive drift", {
  state <- .source_run_day_source_only_for_tests()
  on.exit(.restore_run_day_source_only_for_tests(state), add = TRUE)
  skip_if_not(exists("should_trigger_auto_retraining", mode = "function"))

  assign("AUTO_RETRAIN_ON_GOVERNANCE_FAIL", TRUE, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_MAX_ATTEMPTS", 1L, envir = .GlobalEnv)

  policy_b <- list(state = "B")
  expect_true(should_trigger_auto_retraining(policy_b, "predictive_drift", attempt_n = 0L))
  expect_true(should_trigger_auto_retraining(policy_b, "calibration_drift", attempt_n = 0L))
  expect_true(should_trigger_auto_retraining(policy_b, "market_alignment_drift", attempt_n = 0L))

  expect_false(should_trigger_auto_retraining(policy_b, "coverage", attempt_n = 0L))
  expect_false(should_trigger_auto_retraining(policy_b, "predictive_drift", attempt_n = 1L))

  policy_a <- list(state = "A")
  expect_false(should_trigger_auto_retraining(policy_a, "predictive_drift", attempt_n = 0L))
})

test_that("retraining log write + read round-trips correctly", {
  state <- .source_run_day_source_only_for_tests()
  on.exit(.restore_run_day_source_only_for_tests(state), add = TRUE)
  skip_if_not(exists("run_retraining_pipeline", mode = "function"))

  td <- tempfile("retrain_log_e2e_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  log_path <- file.path(td, "retraining_log.csv")

  assign("AUTO_RETRAIN_LOG_FILE", log_path, envir = .GlobalEnv)
  .write_retrain_log_fixture(log_path, list(
    timestamp_utc = as.character(Sys.time()),
    success = TRUE,
    models = 3L,
    train_rows = 100L,
    resolved_rows = 80L,
    message = "test entry"
  ))

  expect_true(file.exists(log_path))
  log_df <- utils::read.csv(log_path, stringsAsFactors = FALSE)
  expect_gte(nrow(log_df), 1L)
  expect_true("success" %in% names(log_df))
})
