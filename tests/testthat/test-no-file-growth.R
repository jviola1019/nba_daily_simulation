context("No file growth governance")

library(testthat)

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}
test_generated_utc <- sprintf("%sT20:00:00Z", format(test_run_date, "%Y-%m-%d"))

test_that("latest snapshot artifacts overwrite in place by default", {
  skip_if_not(exists("nba_write_snapshot_files", mode = "function"))

  td <- tempfile("snapshot_latest_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  snapshot <- list(
    meta = list(generated_utc = test_generated_utc, publish_state = "A"),
    recommendations = list(rows = tibble::tibble()),
    props = list(rows = tibble::tibble()),
    teams = list(rows = tibble::tibble()),
    live = list(rows = tibble::tibble()),
    qa = list(ok = TRUE, checks = tibble::tibble(), failures = character())
  )

  for (i in 1:2) {
    snapshot$meta$generated_utc <- sprintf(
      "%sT20:00:%02dZ",
      format(test_run_date, "%Y-%m-%d"),
      i
    )
    nba_write_snapshot_files(snapshot, output_dir = td, keep_history = FALSE, history_retention = 2L)
  }

  files <- sort(list.files(td))
  expect_equal(files, sort(c(
    ## Sprint 15: latest_qa_attempted.* records every QA attempt (including
    ## failed ones), alongside latest_qa.* which records only published QA.
    ## Both are fixed-name overwrite-in-place artifacts — no growth.
    "latest_qa.json", "latest_qa.rds",
    "latest_qa_attempted.json", "latest_qa_attempted.rds",
    "latest_snapshot.json", "latest_snapshot.rds",
    "latest_snapshot_lkg.json", "latest_snapshot_lkg.rds"
  )))
  expect_equal(length(list.files(td, pattern = "^snapshot_history_")), 0)
})

test_that("injury refresh cadence uses one state file and no cache explosion", {
  skip_if_not(exists("nba_maybe_force_injury_refresh", mode = "function"))

  td <- tempfile("inj_refresh_")
  cache_root <- file.path(td, "cache")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  dir.create(cache_root, recursive = TRUE, showWarnings = FALSE)
  on.exit(if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  old_cache <- if (exists("NBA_CACHE_DIR", inherits = TRUE)) get("NBA_CACHE_DIR", envir = .GlobalEnv) else NULL
  on.exit({
    if (is.null(old_cache)) {
      if (exists("NBA_CACHE_DIR", envir = .GlobalEnv, inherits = FALSE)) rm("NBA_CACHE_DIR", envir = .GlobalEnv)
    } else {
      assign("NBA_CACHE_DIR", old_cache, envir = .GlobalEnv)
    }
  }, add = TRUE)
  assign("NBA_CACHE_DIR", cache_root, envir = .GlobalEnv)

  d <- test_run_date
  cache_file <- file.path(cache_root, sprintf("injuries_%s.rds", format(d, "%Y-%m-%d")))
  saveRDS(tibble::tibble(player_id = "p1"), cache_file)

  first <- nba_maybe_force_injury_refresh(run_date = d, output_dir = td, interval_minutes = 30L)
  expect_true(isTRUE(first$due))
  expect_true(isTRUE(first$forced))
  expect_false(file.exists(cache_file))
  expect_true(file.exists(file.path(td, "injury_refresh_latest.rds")))

  saveRDS(tibble::tibble(player_id = "p1"), cache_file)
  second <- nba_maybe_force_injury_refresh(run_date = d, output_dir = td, interval_minutes = 30L)
  expect_false(isTRUE(second$due))
  expect_false(isTRUE(second$forced))
  expect_true(file.exists(cache_file))
  expect_equal(length(list.files(td, pattern = "^injury_refresh_latest\\.rds$")), 1L)
})
