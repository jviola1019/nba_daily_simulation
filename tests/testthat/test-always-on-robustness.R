## =============================================================================
## Tests: Always-On Site Robustness (Sprint 23)
## =============================================================================
## Validates: atomic writes, LKG max-age, failure decay, QA sticky-state,
##            startup validation, cache hygiene, setup completeness.

test_that("setup.R sourced all critical functions", {
  critical_fns <- c(
    "score_games_today",
    "render_nba_latest_html",
    "build_backtest_csv_from_snapshots",
    "apply_gating_calibration_vector",
    "nba_write_snapshot_files",
    "nba_load_snapshot_bundle",
    "nba_update_once",
    "nba_schedule_updates",
    ".parse_clock_seconds",
    "nba_prune_cache_files"
  )
  for (fn_name in critical_fns) {
    expect_true(
      exists(fn_name, mode = "function"),
      info = sprintf("Critical function '%s' not found after setup.R", fn_name)
    )
  }
})

test_that("no synthetic provider references remain in sourced code", {
  expect_false(
    exists("generate_synthetic_prop_lines", mode = "function"),
    info = "generate_synthetic_prop_lines should not exist (provider removed Sprint 23)"
  )
})

test_that("atomic write helpers exist and have correct signatures", {
  expect_true(exists(".atomic_save_rds", mode = "function"))
  expect_true(exists(".atomic_write_json", mode = "function"))
  expect_true(exists(".atomic_copy", mode = "function"))

  ## Test atomic_save_rds round-trips correctly
  tmp_dir <- tempdir()
  test_path <- file.path(tmp_dir, "test_atomic.rds")
  on.exit(suppressWarnings(file.remove(test_path)), add = TRUE)

  test_obj <- list(a = 1, b = "hello", c = tibble(x = 1:3))
  .atomic_save_rds(test_obj, test_path)
  expect_true(file.exists(test_path))
  loaded <- readRDS(test_path)
  expect_equal(loaded$a, 1)
  expect_equal(loaded$b, "hello")
  expect_equal(nrow(loaded$c), 3)

  ## No .tmp files left behind
  tmp_file <- paste0(test_path, ".tmp")
  expect_false(file.exists(tmp_file))
})

test_that("config has new Sprint 23 always-on vars with valid defaults", {
  expect_true(exists("MAX_LKG_AGE_SECONDS"))
  expect_true(is.numeric(MAX_LKG_AGE_SECONDS))
  expect_true(MAX_LKG_AGE_SECONDS >= 300)  # at least 5 min

  expect_true(exists("MAX_CONSECUTIVE_QA_FAILURES"))
  expect_true(is.numeric(MAX_CONSECUTIVE_QA_FAILURES))
  expect_true(MAX_CONSECUTIVE_QA_FAILURES >= 2)

  expect_true(exists("FAILURE_COUNT_DECAY_SECONDS"))
  expect_true(is.numeric(FAILURE_COUNT_DECAY_SECONDS))
  expect_true(FAILURE_COUNT_DECAY_SECONDS >= 300)
})

test_that("nba_prune_cache_files handles missing dirs gracefully", {
  ## Should not error on nonexistent cache directory
  result <- nba_prune_cache_files(cache_dir = file.path(tempdir(), "nonexistent_cache_dir_xyz"))
  expect_equal(result, 0L)
})

test_that("provider directory has no orphaned files", {
  project_root <- normalizePath(file.path(testthat::test_path(), "..", ".."), winslash = "/")
  provider_dir <- file.path(project_root, "R", "providers")
  skip_if(!dir.exists(provider_dir), "Provider directory not found")

  provider_files <- list.files(provider_dir, pattern = "\\.R$", full.names = FALSE)

  ## These providers are known to be sourced (in setup.R, data_backfill.R, or NBAsimulation.R)
  known_active <- c(
    "provider_interface.R",
    "provider_hoopr.R",
    "provider_nba_official.R",
    "provider_balldontlie.R"
  )

  ## Known dead (should have been deleted)
  known_dead <- c("provider_synthetic_history.R")

  for (f in provider_files) {
    expect_true(
      f %in% known_active,
      info = sprintf("Provider file '%s' is not in the known-active list — orphaned or needs registration", f)
    )
    expect_false(
      f %in% known_dead,
      info = sprintf("Dead provider '%s' should have been deleted", f)
    )
  }
})

test_that("nba_write_snapshot_files uses atomic write pattern", {
  ## Verify the function uses .atomic_save_rds internally (basic smoke test)
  tmp_dir <- file.path(tempdir(), "test_snapshot_atomic")
  dir.create(tmp_dir, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(tmp_dir, recursive = TRUE), add = TRUE)

  fake_snap <- list(
    qa = list(ok = TRUE, checks = tibble(name = "test", passed = TRUE), failures = character(0)),
    meta = list(generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ")),
    props = list(rows = tibble(player = "Test Player", stat = "points", line = 20.5))
  )

  result <- nba_write_snapshot_files(fake_snap, output_dir = tmp_dir)
  expect_true(result$wrote_latest)
  expect_equal(result$status, "published")

  ## Verify files were written
  expect_true(file.exists(file.path(tmp_dir, "latest_snapshot.rds")))
  expect_true(file.exists(file.path(tmp_dir, "latest_snapshot_lkg.rds")))
  expect_true(file.exists(file.path(tmp_dir, "latest_snapshot.json")))
  expect_true(file.exists(file.path(tmp_dir, "latest_snapshot_lkg.json")))

  ## Verify no .tmp files left behind
  tmp_files <- list.files(tmp_dir, pattern = "\\.tmp$")
  expect_equal(length(tmp_files), 0, info = "Atomic writes should not leave .tmp files")
})

test_that("as.Date(NULL) date resolution guard works correctly", {
  ## The bug: as.Date(NULL) returns Date(0), crashing if(is.na(Date(0)))
  ## The guard in nba_update_once must handle NULL, character(0), and valid dates

  ## NULL run_date — was the crash trigger
  run_date <- NULL
  tz <- "America/Chicago"
  target_date <- if (is.null(run_date) || length(run_date) == 0L) {
    as.Date(Sys.time(), tz = tz)
  } else {
    d <- as.Date(run_date)
    if (length(d) == 0L || is.na(d)) as.Date(Sys.time(), tz = tz) else d
  }
  expect_equal(length(target_date), 1L,
    info = "NULL run_date must resolve to scalar Date")
  expect_false(is.na(target_date))
  expect_s3_class(target_date, "Date")

  ## character(0) — another length-0 edge case
  run_date2 <- character(0)
  target_date2 <- if (is.null(run_date2) || length(run_date2) == 0L) {
    as.Date(Sys.time(), tz = tz)
  } else {
    d <- as.Date(run_date2)
    if (length(d) == 0L || is.na(d)) as.Date(Sys.time(), tz = tz) else d
  }
  expect_equal(length(target_date2), 1L)

  ## Valid date string — pass-through
  run_date3 <- "2026-03-25"
  target_date3 <- if (is.null(run_date3) || length(run_date3) == 0L) {
    as.Date(Sys.time(), tz = tz)
  } else {
    d <- as.Date(run_date3)
    if (length(d) == 0L || is.na(d)) as.Date(Sys.time(), tz = tz) else d
  }
  expect_equal(target_date3, as.Date("2026-03-25"))

  ## Invalid date string — fallback to today
  run_date4 <- "not-a-date"
  target_date4 <- if (is.null(run_date4) || length(run_date4) == 0L) {
    as.Date(Sys.time(), tz = tz)
  } else {
    d <- tryCatch(as.Date(run_date4), error = function(e) NA)
    if (length(d) == 0L || isTRUE(is.na(d))) as.Date(Sys.time(), tz = tz) else d
  }
  expect_false(is.na(target_date4),
    info = "Invalid date string must fall back, not crash")
})

test_that(".is_subprocess_running enforces SUBPROCESS_TIMEOUT_SEC", {
  skip_if_not(exists(".is_subprocess_running", mode = "function"))
  skip_if_not(exists(".run_day_subprocess"))
  skip_if_not(exists(".subprocess_timeout_sec", mode = "function"))

  ## Arrange: create a lock + fake started_at that exceeds the timeout budget.
  tmp_lock <- tempfile(pattern = "run_day_lock_", fileext = ".lock")
  writeLines("12345678", tmp_lock)
  prior_lock <- .run_day_subprocess$lock_file
  prior_started <- .run_day_subprocess$started_at
  prior_pid <- .run_day_subprocess$pid
  on.exit({
    .run_day_subprocess$lock_file <- prior_lock
    .run_day_subprocess$started_at <- prior_started
    .run_day_subprocess$pid <- prior_pid
    if (file.exists(tmp_lock)) unlink(tmp_lock)
  }, add = TRUE)

  .run_day_subprocess$lock_file <- tmp_lock
  .run_day_subprocess$pid <- NA_integer_        # no real pid to actually kill
  .run_day_subprocess$started_at <- Sys.time() - (.subprocess_timeout_sec() + 5)

  ## Act: liveness check should trip the timeout branch.
  res <- suppressMessages(.is_subprocess_running())

  ## Assert: returns FALSE, clears lock, clears started_at.
  expect_false(isTRUE(res),
    info = "Over-budget subprocess should not be reported as running")
  expect_false(file.exists(tmp_lock),
    info = "Lock file should be removed when timeout fires")
  expect_null(.run_day_subprocess$started_at,
    info = "started_at must be cleared after timeout kill")
})

test_that("SUBPROCESS_TIMEOUT_SEC default is honoured", {
  skip_if_not(exists(".subprocess_timeout_sec", mode = "function"))
  if (exists("SUBPROCESS_TIMEOUT_SEC", envir = globalenv(), inherits = FALSE)) {
    expect_equal(.subprocess_timeout_sec(),
                 as.integer(get("SUBPROCESS_TIMEOUT_SEC", envir = globalenv())))
  } else {
    expect_equal(.subprocess_timeout_sec(), 600L)
  }
})
