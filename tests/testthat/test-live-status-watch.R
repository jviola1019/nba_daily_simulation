context("Live status and watch-mode behavior")

library(testthat)

test_that(".normalize_game_status maps common variants", {
  skip_if_not(exists(".normalize_game_status", mode = "function"))

  expect_equal(.normalize_game_status("final"), "final")
  expect_equal(.normalize_game_status("in_progress"), "in_progress")
  expect_equal(.normalize_game_status("live"), "in_progress")
  expect_equal(.normalize_game_status("scheduled"), "scheduled")
  expect_equal(.normalize_game_status("not_started"), "scheduled")
  expect_equal(.normalize_game_status("whatever", completed = TRUE), "final")
})

test_that("filter_active_schedule removes finished games when enabled", {
  skip_if_not(exists("filter_active_schedule", mode = "function"))

  schedule <- tibble::tibble(
    game_id = c("g1", "g2", "g3"),
    home_team = c("BOS", "LAL", "NYK"),
    away_team = c("MIA", "DAL", "BKN"),
    game_status = c("final", "in_progress", "scheduled")
  )

  active <- filter_active_schedule(schedule, hide_finished = TRUE)
  expect_equal(nrow(active), 2)
  expect_false(any(active$game_status == "final"))

  full <- filter_active_schedule(schedule, hide_finished = FALSE)
  expect_equal(nrow(full), 3)
})

test_that("attach_schedule_status prioritizes official NBA status by team key", {
  skip_if_not(exists("attach_schedule_status", mode = "function"))
  skip_if_not(exists("nba_list_scores_official", mode = "function"))
  skip_if_not(exists("theodds_list_scores", mode = "function"))

  old_nba <- get("nba_list_scores_official", mode = "function")
  old_odds <- get("theodds_list_scores", mode = "function")

  assign("nba_list_scores_official", function(date = Sys.Date()) {
    tibble::tibble(
      event_id = "nba_game_1",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      home_team_abbrev = "BOS",
      away_team_abbrev = "MIA",
      game_status = "final",
      status_raw = "Final",
      is_final = TRUE,
      is_live = FALSE,
      status_source = "nba_official_scoreboard",
      status_updated_utc = "2026-02-11T22:00:00Z"
    )
  }, envir = .GlobalEnv)

  assign("theodds_list_scores", function(date = Sys.Date(), ...) {
    tibble::tibble(
      event_id = "odds_event_1",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      home_team_abbrev = "BOS",
      away_team_abbrev = "MIA",
      game_status = "in_progress",
      status_raw = "in_progress",
      is_final = FALSE,
      is_live = TRUE,
      status_source = "odds_api_scores",
      status_updated_utc = "2026-02-11T21:59:00Z"
    )
  }, envir = .GlobalEnv)

  on.exit({
    assign("nba_list_scores_official", old_nba, envir = .GlobalEnv)
    assign("theodds_list_scores", old_odds, envir = .GlobalEnv)
  }, add = TRUE)

  schedule <- tibble::tibble(
    game_id = "odds_event_1",
    game_date = as.Date("2026-02-11"),
    home_team = "BOS",
    away_team = "MIA",
    commence_time_utc = "2026-02-11T00:00:00Z"
  )

  out <- attach_schedule_status(schedule, date = as.Date("2026-02-11"))
  expect_equal(nrow(out), 1)
  expect_true(out$is_finished[[1]])
  expect_equal(out$status_source[[1]], "nba_official_scoreboard")
  expect_equal(out$game_status[[1]], "final")
})

test_that("scrape_prop_lines skips hard-stop in live mode and allow_empty", {
  skip_if_not(exists("scrape_prop_lines", mode = "function"))
  skip_if_not(exists("theodds_load_all_props", mode = "function"))
  skip_if_not(exists("scrape_prop_lines_dk", mode = "function"))

  old_loader <- get("theodds_load_all_props", mode = "function")
  old_dk <- get("scrape_prop_lines_dk", mode = "function")
  old_key <- if (exists("ODDS_API_KEY", inherits = TRUE)) get("ODDS_API_KEY", envir = .GlobalEnv) else ""

  assign("theodds_load_all_props", function(...) {
    list(props = NULL, events = NULL, hard_stop = TRUE, message = "stale")
  }, envir = .GlobalEnv)
  assign("scrape_prop_lines_dk", function(date = Sys.Date()) NULL, envir = .GlobalEnv)
  assign("ODDS_API_KEY", "test_key", envir = .GlobalEnv)

  on.exit({
    assign("theodds_load_all_props", old_loader, envir = .GlobalEnv)
    assign("scrape_prop_lines_dk", old_dk, envir = .GlobalEnv)
    assign("ODDS_API_KEY", old_key, envir = .GlobalEnv)
  }, add = TRUE)

  out <- scrape_prop_lines(
    book = "DraftKings",
    date = as.Date("2099-01-01"),
    allow_empty = TRUE,
    live_mode = TRUE
  )

  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 0)
})

test_that("prior-day carryover predicate works before cutoff for requested today", {
  skip_if_not(exists(".should_use_prior_day_carryover", mode = "function"))

  expect_true(.should_use_prior_day_carryover(
    requested_date = as.Date("2026-02-13"),
    now_time = as.POSIXct("2026-02-13 00:15:00", tz = "America/New_York"),
    timezone = "America/New_York",
    cutoff_hour = 6
  ))

  expect_false(.should_use_prior_day_carryover(
    requested_date = as.Date("2026-02-13"),
    now_time = as.POSIXct("2026-02-13 07:00:00", tz = "America/New_York"),
    timezone = "America/New_York",
    cutoff_hour = 6
  ))

  expect_false(.should_use_prior_day_carryover(
    requested_date = as.Date("2026-02-12"),
    now_time = as.POSIXct("2026-02-13 00:15:00", tz = "America/New_York"),
    timezone = "America/New_York",
    cutoff_hour = 6
  ))
})
