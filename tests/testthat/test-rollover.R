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

test_that("score_games_today respects allow_rollover=FALSE for historical strict runs", {
  skip_if_not(exists("score_games_today", mode = "function"))

  req_date <- as.Date("2026-02-19")
  sched_all <- tibble::tibble(
    game_id = "g1",
    game_date = req_date,
    home_team = "BOS",
    away_team = "LAL",
    commence_time_utc = "2026-02-19T00:00:00Z",
    game_status = "final",
    is_live = FALSE,
    is_finished = TRUE,
    status_source = "stub",
    status_updated_utc = "2026-02-19T23:59:00Z"
  )

  old_safe_sched <- get("safe_load_schedule", mode = "function")
  old_attach <- get("attach_schedule_status", mode = "function")
  old_filter <- get("filter_active_schedule", mode = "function")
  old_prior <- get(".should_use_prior_day_carryover", mode = "function")
  old_next_playable <- get(".find_next_playable_slate", mode = "function")

  next_called <- FALSE
  on.exit({
    assign("safe_load_schedule", old_safe_sched, envir = .GlobalEnv)
    assign("attach_schedule_status", old_attach, envir = .GlobalEnv)
    assign("filter_active_schedule", old_filter, envir = .GlobalEnv)
    assign(".should_use_prior_day_carryover", old_prior, envir = .GlobalEnv)
    assign(".find_next_playable_slate", old_next_playable, envir = .GlobalEnv)
  }, add = TRUE)

  assign("safe_load_schedule", function(date, force_refresh = FALSE) sched_all, envir = .GlobalEnv)
  assign("attach_schedule_status", function(schedule, date = Sys.Date()) sched_all, envir = .GlobalEnv)
  assign("filter_active_schedule", function(schedule, hide_finished = TRUE) schedule[0, , drop = FALSE], envir = .GlobalEnv)
  assign(".should_use_prior_day_carryover", function(...) FALSE, envir = .GlobalEnv)
  assign(".find_next_playable_slate", function(...) {
    next_called <<- TRUE
    list(
      date = as.Date("2026-02-20"),
      schedule_all = sched_all,
      schedule = sched_all[1, , drop = FALSE],
      status_counts = tibble::tibble(game_status = "scheduled", n = 1L),
      prop_lines = tibble::tibble(),
      offset_days = 1L
    )
  }, envir = .GlobalEnv)

  out <- score_games_today(
    date = req_date,
    n_sim = 1000,
    force_refresh = FALSE,
    live_mode = FALSE,
    hide_finished = TRUE,
    allow_rollover = FALSE
  )

  expect_false(isTRUE(next_called))
  expect_equal(length(out$results %||% list()), 0L)
  expect_equal(as.Date(out$schedule_date_used), req_date)
  expect_match(out$availability_reason %||% "", "allow_rollover=FALSE", fixed = TRUE)
})

## -----------------------------------------------------------------------------
## Play-in / Playoff anchor dates (2026 season)
## Play-in: 2026-04-14 through 2026-04-17 (season_type = 5)
## First-round playoffs open 2026-04-18 (season_type = 3)
## CLAUDE.md §1: date must not roll until prior slate is Final.
## -----------------------------------------------------------------------------

test_that("rollover 2026-04-15 -> 2026-04-16 when play-in final", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))
  now_ct <- as.POSIXct("2026-04-16 02:30:00", tz = "America/Chicago")
  out <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) TRUE
  )
  expect_equal(as.Date(out), as.Date("2026-04-16"))
})

test_that("rollover holds today=2026-04-17 while play-in slate still live", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))
  now_ct <- as.POSIXct("2026-04-17 14:00:00", tz = "America/Chicago")
  out <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) FALSE
  )
  expect_equal(as.Date(out), as.Date("2026-04-16"))

  ## With prior slate final, today (2026-04-17) becomes active.
  out_final <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) TRUE
  )
  expect_equal(as.Date(out_final), as.Date("2026-04-17"))
})

test_that("playoffs open on 2026-04-18 with season_type = 3", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))
  skip_if_not(exists("is_playoff_series", mode = "function"))
  skip_if_not(exists("is_playoff_rotation_tight", mode = "function"))

  now_ct <- as.POSIXct("2026-04-18 11:00:00", tz = "America/Chicago")
  out <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) TRUE
  )
  expect_equal(as.Date(out), as.Date("2026-04-18"))

  ## Stub ESPN to return season_type = 3 (playoffs) for 4/18 and season_type = 5 (play-in) for 4/17.
  old_espn <- if (exists("espn_list_scores", mode = "function")) get("espn_list_scores", mode = "function") else NULL
  on.exit({
    if (!is.null(old_espn)) assign("espn_list_scores", old_espn, envir = .GlobalEnv)
  }, add = TRUE)

  assign("espn_list_scores", function(date, ...) {
    d <- as.Date(date)
    st <- if (!is.na(d) && d >= as.Date("2026-04-18")) 3L
          else if (!is.na(d) && d >= as.Date("2026-04-14")) 5L
          else 2L
    data.frame(game_id = "e1", season_type = st, stringsAsFactors = FALSE)
  }, envir = .GlobalEnv)

  expect_true(is_playoff_series("2026-04-18"))
  expect_false(is_playoff_series("2026-04-17"))        # play-in only
  expect_true(is_playoff_rotation_tight("2026-04-17")) # clamp engages for play-in
  expect_true(is_playoff_rotation_tight("2026-04-18")) # clamp engages for playoffs
})

test_that("late West-Coast playoff game not final holds slate on 2026-04-17", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))
  now_ct <- as.POSIXct("2026-04-18 01:15:00", tz = "America/Chicago")
  out <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) FALSE
  )
  expect_equal(as.Date(out), as.Date("2026-04-17"),
    info = "Slate must not advance to 4/18 until every 4/17 play-in game is Final")
})

test_that("rollover tolerates ESPN failure via cutoff fallback", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"))
  now_ct <- as.POSIXct("2026-04-18 08:00:00", tz = "America/Chicago")
  out <- get_active_slate_date_et(
    now_time = now_ct,
    timezone = "America/Chicago",
    cutoff_hour = 6L,
    all_games_final_fn = function(date) stop("ESPN unreachable")
  )
  expect_true(inherits(out, "Date"),
    info = "ESPN failure must not crash the resolver; cutoff-hour fallback should kick in")
  expect_true(as.Date(out) %in% c(as.Date("2026-04-17"), as.Date("2026-04-18")),
    info = "Fallback resolves to today or yesterday depending on cutoff")
})
