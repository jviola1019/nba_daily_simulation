context("Slate rollover logic")

library(testthat)

base_day <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}
prev_day <- as.Date(base_day - 1)

test_that("rollover keeps prior slate when yesterday is not final", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))

  now_ct <- as.POSIXct(
    sprintf("%s 12:00:00", format(base_day, "%Y-%m-%d")),
    tz = "America/Chicago"
  )
  out <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) FALSE
  )
  expect_equal(as.Date(out), prev_day)
})

test_that("rollover advances when prior slate is final", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))

  now_ct <- as.POSIXct(
    sprintf("%s 12:00:00", format(base_day, "%Y-%m-%d")),
    tz = "America/Chicago"
  )
  out <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) TRUE
  )
  expect_equal(as.Date(out), base_day)
})

test_that("rollover uses cutoff fallback when status is unavailable", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))

  before_cutoff <- as.POSIXct(
    sprintf("%s 03:00:00", format(base_day, "%Y-%m-%d")),
    tz = "America/Chicago"
  )
  out_before <- get_active_slate_date_et(
    now_time = before_cutoff,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) NA
  )
  expect_equal(as.Date(out_before), prev_day)

  after_cutoff <- as.POSIXct(
    sprintf("%s 13:00:00", format(base_day, "%Y-%m-%d")),
    tz = "America/Chicago"
  )
  out_after <- get_active_slate_date_et(
    now_time = after_cutoff,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) NA
  )
  expect_equal(as.Date(out_after), base_day)
})
