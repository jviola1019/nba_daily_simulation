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
  base_date <- as.Date(if (exists("TEST_PREV_DATE", inherits = TRUE)) {
    get("TEST_PREV_DATE", inherits = TRUE)
  } else {
    Sys.Date() - 2
  })
  base_date_str <- format(base_date, "%Y-%m-%d")

  old_nba <- get("nba_list_scores_official", mode = "function")
  old_odds <- get("theodds_list_scores", mode = "function")

  assign("nba_list_scores_official", function(date = Sys.Date()) {
    tibble::tibble(
      event_id = "0022500001",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      home_team_abbrev = "BOS",
      away_team_abbrev = "MIA",
      game_status = "final",
      status_raw = "Final",
      is_final = TRUE,
      is_live = FALSE,
      status_source = "nba_official_scoreboard",
      status_updated_utc = sprintf("%sT22:00:00Z", base_date_str)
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
      status_updated_utc = sprintf("%sT21:59:00Z", base_date_str)
    )
  }, envir = .GlobalEnv)

  on.exit({
    assign("nba_list_scores_official", old_nba, envir = .GlobalEnv)
    assign("theodds_list_scores", old_odds, envir = .GlobalEnv)
  }, add = TRUE)

  schedule <- tibble::tibble(
    game_id = "odds_event_1",
    game_date = base_date,
    home_team = "BOS",
    away_team = "MIA",
    commence_time_utc = sprintf("%sT00:00:00Z", base_date_str)
  )

  out <- attach_schedule_status(schedule, date = base_date)
  expect_equal(nrow(out), 1)
  expect_true(out$is_finished[[1]])
  expect_equal(out$status_source[[1]], "nba_official_scoreboard")
  expect_equal(out$game_status[[1]], "final")
  expect_true("official_game_id" %in% names(out))
  expect_true("official_game_id_nba" %in% names(out))
  expect_equal(as.character(out$official_game_id[[1]]), "0022500001")
  expect_equal(as.character(out$official_game_id_nba[[1]]), "0022500001")
})

test_that("scrape_prop_lines skips hard-stop in live mode and allow_empty", {
  skip_if_not(exists("scrape_prop_lines", mode = "function"))
  skip_if_not(exists("theodds_load_all_props", mode = "function"))
  skip_if_not(exists("scrape_prop_lines_dk", mode = "function"))

  old_loader <- get("theodds_load_all_props", mode = "function")
  old_dk <- get("scrape_prop_lines_dk", mode = "function")
  old_key <- if (exists("ODDS_API_KEY", inherits = TRUE)) get("ODDS_API_KEY", envir = .GlobalEnv) else ""
  old_sources <- if (exists("PROP_LINE_SOURCES", inherits = TRUE)) get("PROP_LINE_SOURCES", envir = .GlobalEnv) else NULL

  assign("theodds_load_all_props", function(...) {
    list(props = NULL, events = NULL, hard_stop = TRUE, message = "stale")
  }, envir = .GlobalEnv)
  assign("scrape_prop_lines_dk", function(date = Sys.Date()) NULL, envir = .GlobalEnv)
  assign("ODDS_API_KEY", "test_key", envir = .GlobalEnv)
  assign("PROP_LINE_SOURCES", c("odds_api", "draftkings_scrape", "csv", "snapshot_archive"), envir = .GlobalEnv)

  on.exit({
    assign("theodds_load_all_props", old_loader, envir = .GlobalEnv)
    assign("scrape_prop_lines_dk", old_dk, envir = .GlobalEnv)
    assign("ODDS_API_KEY", old_key, envir = .GlobalEnv)
    if (is.null(old_sources)) {
      rm("PROP_LINE_SOURCES", envir = .GlobalEnv)
    } else {
      assign("PROP_LINE_SOURCES", old_sources, envir = .GlobalEnv)
    }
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
  base_date <- as.Date(if (exists("TEST_PREV_DATE", inherits = TRUE)) {
    get("TEST_PREV_DATE", inherits = TRUE)
  } else {
    Sys.Date() - 2
  })
  next_date <- as.Date(base_date + 1)

  expect_true(.should_use_prior_day_carryover(
    requested_date = next_date,
    now_time = as.POSIXct(sprintf("%s 00:15:00", format(next_date, "%Y-%m-%d")), tz = "America/New_York"),
    timezone = "America/New_York",
    cutoff_hour = 6
  ))

  expect_false(.should_use_prior_day_carryover(
    requested_date = next_date,
    now_time = as.POSIXct(sprintf("%s 07:00:00", format(next_date, "%Y-%m-%d")), tz = "America/New_York"),
    timezone = "America/New_York",
    cutoff_hour = 6
  ))

  expect_false(.should_use_prior_day_carryover(
    requested_date = base_date,
    now_time = as.POSIXct(sprintf("%s 00:15:00", format(next_date, "%Y-%m-%d")), tz = "America/New_York"),
    timezone = "America/New_York",
    cutoff_hour = 6
  ))
})

test_that("next-schedule helper finds upcoming game date", {
  skip_if_not(exists(".find_next_schedule_with_games", mode = "function"))
  skip_if_not(exists("safe_load_schedule", mode = "function"))

  old_safe <- get("safe_load_schedule", mode = "function")
  on.exit({
    assign("safe_load_schedule", old_safe, envir = .GlobalEnv)
  }, add = TRUE)

  assign("safe_load_schedule", function(date, force_refresh = FALSE) {
    d <- as.Date(date)
    if (identical(d, as.Date("2026-02-19"))) {
      return(tibble::tibble(
        game_id = "g1",
        game_date = d,
        home_team = "BOS",
        away_team = "LAL",
        commence_time_utc = "2026-02-19T00:00:00Z"
      ))
    }
    tibble::tibble(
      game_id = character(),
      game_date = as.Date(character()),
      home_team = character(),
      away_team = character(),
      commence_time_utc = character()
    )
  }, envir = .GlobalEnv)

  out <- .find_next_schedule_with_games(
    requested_date = as.Date("2026-02-16"),
    lookahead_days = 5
  )

  expect_equal(as.Date(out$date), as.Date("2026-02-19"))
  expect_equal(out$offset_days, 3L)
  expect_true(nrow(out$schedule) == 1)
})

test_that("next-playable helper requires active games with lines", {
  skip_if_not(exists(".find_next_playable_slate", mode = "function"))
  skip_if_not(exists("safe_load_schedule", mode = "function"))
  skip_if_not(exists("attach_schedule_status", mode = "function"))
  skip_if_not(exists("safe_load_lines", mode = "function"))

  old_safe <- get("safe_load_schedule", mode = "function")
  old_attach <- get("attach_schedule_status", mode = "function")
  old_lines <- get("safe_load_lines", mode = "function")

  on.exit({
    assign("safe_load_schedule", old_safe, envir = .GlobalEnv)
    assign("attach_schedule_status", old_attach, envir = .GlobalEnv)
    assign("safe_load_lines", old_lines, envir = .GlobalEnv)
  }, add = TRUE)

  assign("safe_load_schedule", function(date, force_refresh = FALSE) {
    d <- as.Date(date)
    if (d %in% as.Date(c("2026-02-17", "2026-02-18", "2026-02-19"))) {
      return(tibble::tibble(
        game_id = sprintf("g%s", format(d, "%d")),
        game_date = d,
        home_team = "BOS",
        away_team = "LAL",
        commence_time_utc = sprintf("%sT00:00:00Z", format(d, "%Y-%m-%d"))
      ))
    }
    tibble::tibble(
      game_id = character(),
      game_date = as.Date(character()),
      home_team = character(),
      away_team = character(),
      commence_time_utc = character()
    )
  }, envir = .GlobalEnv)

  assign("attach_schedule_status", function(schedule, date = Sys.Date()) {
    d <- as.Date(date)
    st <- if (identical(d, as.Date("2026-02-17"))) "final" else "scheduled"
    schedule %>% dplyr::mutate(
      game_status = st,
      is_finished = st == "final",
      status_source = "test",
      status_updated_utc = sprintf("%sT00:00:00Z", format(d, "%Y-%m-%d"))
    )
  }, envir = .GlobalEnv)

  assign("safe_load_lines", function(date = Sys.Date(), ...) {
    d <- as.Date(date)
    if (identical(d, as.Date("2026-02-19"))) {
      return(tibble::tibble(
        event_id = "g19",
        game_id = "g19",
        player_id = "p1",
        player_name = "Test Player",
        stat_type = "points",
        stat = "points",
        line = 20.5,
        odds_over = -110,
        odds_under = -110,
        over_odds = -110,
        under_odds = -110
      ))
    }
    tibble::tibble()
  }, envir = .GlobalEnv)

  out <- .find_next_playable_slate(
    start_date = as.Date("2026-02-16"),
    hide_finished = TRUE,
    live_mode = FALSE,
    lookahead_days = 5
  )

  expect_equal(as.Date(out$date), as.Date("2026-02-19"))
  expect_equal(out$offset_days, 3L)
  expect_true(nrow(out$schedule) == 1)
  expect_true(nrow(out$prop_lines) == 1)
})

test_that("score_games_today reports no games available when forward slates lack lines", {
  skip_if_not(exists("score_games_today", mode = "function"))
  skip_if_not(exists("safe_load_schedule", mode = "function"))
  skip_if_not(exists("attach_schedule_status", mode = "function"))
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists(".should_use_prior_day_carryover", mode = "function"))

  old_safe <- get("safe_load_schedule", mode = "function")
  old_attach <- get("attach_schedule_status", mode = "function")
  old_lines <- get("safe_load_lines", mode = "function")
  old_carry <- get(".should_use_prior_day_carryover", mode = "function")
  old_lookahead <- if (exists("NEXT_GAME_LOOKAHEAD_DAYS", inherits = TRUE)) {
    get("NEXT_GAME_LOOKAHEAD_DAYS", envir = .GlobalEnv)
  } else {
    7L
  }
  tracker <- new.env(parent = emptyenv())
  tracker$calls <- character()

  on.exit({
    assign("safe_load_schedule", old_safe, envir = .GlobalEnv)
    assign("attach_schedule_status", old_attach, envir = .GlobalEnv)
    assign("safe_load_lines", old_lines, envir = .GlobalEnv)
    assign(".should_use_prior_day_carryover", old_carry, envir = .GlobalEnv)
    assign("NEXT_GAME_LOOKAHEAD_DAYS", old_lookahead, envir = .GlobalEnv)
  }, add = TRUE)

  assign("NEXT_GAME_LOOKAHEAD_DAYS", 5L, envir = .GlobalEnv)

  assign("safe_load_schedule", function(date, force_refresh = FALSE) {
    d <- as.Date(date)
    tracker$calls <- c(tracker$calls, as.character(d))
    if (d %in% as.Date(c("2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19"))) {
      return(tibble::tibble(
        game_id = paste0("g", format(d, "%d")),
        game_date = d,
        home_team = "BOS",
        away_team = "LAL",
        commence_time_utc = sprintf("%sT00:00:00Z", format(d, "%Y-%m-%d"))
      ))
    }
    tibble::tibble(
      game_id = character(),
      game_date = as.Date(character()),
      home_team = character(),
      away_team = character(),
      commence_time_utc = character()
    )
  }, envir = .GlobalEnv)

  assign(".should_use_prior_day_carryover", function(...) FALSE, envir = .GlobalEnv)

  assign("safe_load_lines", function(...) tibble::tibble(), envir = .GlobalEnv)

  assign("attach_schedule_status", function(schedule, date = Sys.Date()) {
    d <- as.Date(date)
    st <- if (d %in% as.Date(c("2026-02-16", "2026-02-17"))) "final" else "scheduled"
    schedule %>%
      dplyr::mutate(
        game_status = st,
        is_finished = st == "final",
        status_source = "test",
        status_updated_utc = sprintf("%sT00:00:00Z", format(d, "%Y-%m-%d"))
      )
  }, envir = .GlobalEnv)

  out <- score_games_today(
    date = as.Date("2026-02-16"),
    n_sim = 1000L,
    force_refresh = FALSE,
    live_mode = FALSE,
    hide_finished = TRUE
  )

  expect_equal(as.Date(out$requested_date), as.Date("2026-02-16"))
  expect_equal(as.Date(out$schedule_date_used), as.Date("2026-02-16"))
  expect_equal(length(out$results), 0)
  expect_true(grepl("No games available", out$availability_reason, fixed = TRUE))
  expect_true(all(c("2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19") %in% tracker$calls))
})

test_that("score_games_today hard-stops when historical logs are required but unavailable", {
  skip_if_not(exists("score_games_today", mode = "function"))
  skip_if_not(exists("safe_load_schedule", mode = "function"))
  skip_if_not(exists("attach_schedule_status", mode = "function"))
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("safe_load_player_logs", mode = "function"))
  skip_if_not(exists("safe_load_injuries", mode = "function"))

  old_safe <- get("safe_load_schedule", mode = "function")
  old_attach <- get("attach_schedule_status", mode = "function")
  old_lines <- get("safe_load_lines", mode = "function")
  old_logs <- get("safe_load_player_logs", mode = "function")
  old_inj <- get("safe_load_injuries", mode = "function")
  old_require_logs <- if (exists("REQUIRE_HISTORICAL_LOGS", inherits = TRUE)) {
    get("REQUIRE_HISTORICAL_LOGS", envir = .GlobalEnv)
  } else {
    TRUE
  }

  on.exit({
    assign("safe_load_schedule", old_safe, envir = .GlobalEnv)
    assign("attach_schedule_status", old_attach, envir = .GlobalEnv)
    assign("safe_load_lines", old_lines, envir = .GlobalEnv)
    assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
    assign("safe_load_injuries", old_inj, envir = .GlobalEnv)
    assign("REQUIRE_HISTORICAL_LOGS", old_require_logs, envir = .GlobalEnv)
  }, add = TRUE)

  assign("REQUIRE_HISTORICAL_LOGS", TRUE, envir = .GlobalEnv)

  assign("safe_load_schedule", function(date, force_refresh = FALSE) {
    tibble::tibble(
      game_id = "g_req_logs",
      game_date = as.Date(date),
      home_team = "BOS",
      away_team = "LAL",
      commence_time_utc = sprintf("%sT00:00:00Z", format(as.Date(date), "%Y-%m-%d"))
    )
  }, envir = .GlobalEnv)

  assign("attach_schedule_status", function(schedule, date = Sys.Date()) {
    schedule %>%
      dplyr::mutate(
        game_status = "scheduled",
        is_finished = FALSE,
        status_source = "test",
        status_updated_utc = sprintf("%sT00:00:00Z", format(as.Date(date), "%Y-%m-%d"))
      )
  }, envir = .GlobalEnv)

  assign("safe_load_lines", function(...) {
    tibble::tibble(
      event_id = "g_req_logs",
      game_id = "g_req_logs",
      player_id = "p1",
      player_name = "Test Player",
      stat_type = "points",
      stat = "points",
      line = 20.5,
      odds_over = -110,
      odds_under = -110,
      over_odds = -110,
      under_odds = -110
    )
  }, envir = .GlobalEnv)

  assign("safe_load_player_logs", function(...) {
    out <- tibble::tibble(
      game_id = character(), game_date = as.Date(character()), season = integer(),
      player_id = character(), player_name = character(), team = character(),
      opponent = character(), is_home = logical(), starter = logical(),
      minutes = numeric(), points = numeric(), rebounds = numeric(),
      assists = numeric(), steals = numeric(), blocks = numeric(),
      turnovers = numeric(), fg_made = numeric(), fg_attempted = numeric(),
      ft_made = numeric(), fg3_made = numeric()
    )
    attr(out, "provider_attempts") <- tibble::tibble(
      provider = "hoopr",
      operation = "player_logs",
      status = "empty",
      rows = 0L,
      message = "mock"
    )
    out
  }, envir = .GlobalEnv)

  assign("safe_load_injuries", function(...) tibble::tibble(), envir = .GlobalEnv)

  out <- score_games_today(
    date = as.Date("2026-02-19"),
    n_sim = 1000L,
    force_refresh = FALSE,
    live_mode = FALSE,
    hide_finished = TRUE
  )

  expect_equal(length(out$results), 0)
  expect_true(grepl("Historical logs unavailable", out$availability_reason, fixed = TRUE))
})

test_that("safe_load_lines uses historical cache for past dates even when stale", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("scrape_prop_lines", mode = "function"))
  skip_if_not(exists("check_data_freshness", mode = "function"))

  cache_dir <- if (exists("nba_cache_dir", mode = "function")) nba_cache_dir() else file.path("data", "cache")
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  target_date <- as.Date("2000-01-01")
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(target_date, "%Y-%m-%d")))

  old_scrape <- get("scrape_prop_lines", mode = "function")
  old_fresh <- get("check_data_freshness", mode = "function")
  old_market <- if (exists("MARKET_PRIORITY", inherits = TRUE)) get("MARKET_PRIORITY", envir = .GlobalEnv) else c("DraftKings")

  on.exit({
    assign("scrape_prop_lines", old_scrape, envir = .GlobalEnv)
    assign("check_data_freshness", old_fresh, envir = .GlobalEnv)
    assign("MARKET_PRIORITY", old_market, envir = .GlobalEnv)
    if (file.exists(cache_file)) file.remove(cache_file)
  }, add = TRUE)

  cached <- tibble::tibble(
    event_id = "evt_old_1",
    game_id = "evt_old_1",
    commence_time_utc = "2000-01-01T00:00:00Z",
    home_team = "BOS",
    away_team = "LAL",
    player_id = "p_old_1",
    player_name = "Cache Player",
    team = "BOS",
    stat_type = "points",
    line = 19.5,
    odds_over = -110,
    odds_under = -110,
    bookmaker = "cache",
    last_update_utc = "2000-01-01T00:00:00Z",
    source = "cache"
  )
  saveRDS(cached, cache_file)

  assign("scrape_prop_lines", function(...) NULL, envir = .GlobalEnv)
  assign("check_data_freshness", function(...) FALSE, envir = .GlobalEnv)
  assign("MARKET_PRIORITY", c("DraftKings"), envir = .GlobalEnv)

  out <- safe_load_lines(date = target_date, force_refresh = FALSE)
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$player_name[[1]]), "Cache Player")
})

test_that("safe_load_lines ignores empty fresh cache and falls back to live source", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("scrape_prop_lines", mode = "function"))
  skip_if_not(exists("check_data_freshness", mode = "function"))

  target_date <- as.Date("2099-12-30")
  cache_dir <- if (exists("nba_cache_dir", mode = "function")) nba_cache_dir() else file.path("data", "cache")
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(target_date, "%Y-%m-%d")))

  old_scrape <- get("scrape_prop_lines", mode = "function")
  old_fresh <- get("check_data_freshness", mode = "function")
  old_market <- if (exists("MARKET_PRIORITY", inherits = TRUE)) get("MARKET_PRIORITY", envir = .GlobalEnv) else c("DraftKings")

  on.exit({
    assign("scrape_prop_lines", old_scrape, envir = .GlobalEnv)
    assign("check_data_freshness", old_fresh, envir = .GlobalEnv)
    assign("MARKET_PRIORITY", old_market, envir = .GlobalEnv)
    if (file.exists(cache_file)) file.remove(cache_file)
  }, add = TRUE)

  saveRDS(tibble::tibble(), cache_file)

  assign("check_data_freshness", function(...) TRUE, envir = .GlobalEnv)
  assign("MARKET_PRIORITY", c("DraftKings"), envir = .GlobalEnv)
  assign("scrape_prop_lines", function(...) {
    tibble::tibble(
      event_id = "evt_live_1",
      game_id = "evt_live_1",
      commence_time_utc = "2099-12-30T00:00:00Z",
      home_team = "BOS",
      away_team = "MIA",
      player_id = "p_live_1",
      player_name = "Live Player",
      team = "BOS",
      stat_type = "points",
      stat = "points",
      line = 21.5,
      odds_over = -110,
      odds_under = -110,
      over_odds = -110,
      under_odds = -110,
      bookmaker = "draftkings",
      sportsbook = "draftkings",
      last_update_utc = "2099-12-30T00:00:00Z",
      last_update = "2099-12-30T00:00:00Z",
      source = "mock_live"
    )
  }, envir = .GlobalEnv)

  out <- safe_load_lines(date = target_date, force_refresh = FALSE)
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$player_name[[1]]), "Live Player")
  expect_equal(as.character(out$source[[1]]), "mock_live")
})

test_that("safe_load_lines degrades gracefully on future dates with no posted prop markets", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("scrape_prop_lines", mode = "function"))

  target_date <- as.Date(Sys.Date() + 1)
  old_scrape <- get("scrape_prop_lines", mode = "function")
  old_market <- if (exists("MARKET_PRIORITY", inherits = TRUE)) get("MARKET_PRIORITY", envir = .GlobalEnv) else c("DraftKings")
  had_flag <- exists("future_allow_empty_seen", envir = .GlobalEnv, inherits = FALSE)
  old_flag <- if (had_flag) get("future_allow_empty_seen", envir = .GlobalEnv) else NULL
  future_allow_empty_seen <- FALSE

  on.exit({
    assign("scrape_prop_lines", old_scrape, envir = .GlobalEnv)
    assign("MARKET_PRIORITY", old_market, envir = .GlobalEnv)
    if (had_flag) {
      assign("future_allow_empty_seen", old_flag, envir = .GlobalEnv)
    } else if (exists("future_allow_empty_seen", envir = .GlobalEnv, inherits = FALSE)) {
      rm("future_allow_empty_seen", envir = .GlobalEnv)
    }
  }, add = TRUE)

  assign("MARKET_PRIORITY", c("DraftKings"), envir = .GlobalEnv)
  assign("scrape_prop_lines", function(book = "DraftKings",
                                       date = Sys.Date(),
                                       event_ids = NULL,
                                       allow_empty = FALSE,
                                       force_refresh = FALSE,
                                       live_mode = FALSE) {
    assign("future_allow_empty_seen", isTRUE(allow_empty), envir = .GlobalEnv)
    if (!isTRUE(allow_empty)) stop("[HARD_STOP] No Odds API events found for future date")
    tibble::tibble()
  }, envir = .GlobalEnv)

  out <- safe_load_lines(date = target_date, force_refresh = TRUE, allow_empty = FALSE, live_mode = FALSE)
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 0)
  expect_true(isTRUE(get("future_allow_empty_seen", envir = .GlobalEnv)))
})

test_that("score_games_today matches props by player name when IDs differ", {
  skip_if_not(exists("score_games_today", mode = "function"))
  skip_if_not(exists("safe_load_schedule", mode = "function"))
  skip_if_not(exists("attach_schedule_status", mode = "function"))
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("safe_load_player_logs", mode = "function"))
  skip_if_not(exists("safe_load_injuries", mode = "function"))

  old_safe <- get("safe_load_schedule", mode = "function")
  old_attach <- get("attach_schedule_status", mode = "function")
  old_lines <- get("safe_load_lines", mode = "function")
  old_logs <- get("safe_load_player_logs", mode = "function")
  old_inj <- get("safe_load_injuries", mode = "function")
  old_require_logs <- if (exists("REQUIRE_HISTORICAL_LOGS", inherits = TRUE)) get("REQUIRE_HISTORICAL_LOGS", envir = .GlobalEnv) else TRUE

  on.exit({
    assign("safe_load_schedule", old_safe, envir = .GlobalEnv)
    assign("attach_schedule_status", old_attach, envir = .GlobalEnv)
    assign("safe_load_lines", old_lines, envir = .GlobalEnv)
    assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
    assign("safe_load_injuries", old_inj, envir = .GlobalEnv)
    assign("REQUIRE_HISTORICAL_LOGS", old_require_logs, envir = .GlobalEnv)
  }, add = TRUE)

  assign("REQUIRE_HISTORICAL_LOGS", FALSE, envir = .GlobalEnv)

  assign("safe_load_schedule", function(date, force_refresh = FALSE) {
    tibble::tibble(
      game_id = "sched_1",
      game_date = as.Date(date),
      home_team = "BOS",
      away_team = "MIA",
      commence_time_utc = sprintf("%sT00:00:00Z", format(as.Date(date), "%Y-%m-%d"))
    )
  }, envir = .GlobalEnv)

  assign("attach_schedule_status", function(schedule, date = Sys.Date()) {
    schedule %>% dplyr::mutate(
      game_status = "scheduled",
      is_finished = FALSE,
      status_source = "test",
      status_updated_utc = sprintf("%sT00:00:00Z", format(as.Date(date), "%Y-%m-%d"))
    )
  }, envir = .GlobalEnv)

  assign("safe_load_lines", function(...) {
    tibble::tibble(
      event_id = "provider_abc",
      game_id = "provider_abc",
      commence_time_utc = "2026-02-19T00:00:00Z",
      home_team = "BOS",
      away_team = "MIA",
      player_id = NA_character_,
      player_name = "Test Player",
      team = "BOS",
      stat_type = "points",
      stat = "points",
      line = 20.5,
      odds_over = -110,
      odds_under = -110,
      over_odds = -110,
      under_odds = -110,
      bookmaker = "draftkings",
      sportsbook = "draftkings",
      last_update_utc = "2026-02-19T00:00:00Z",
      last_update = "2026-02-19T00:00:00Z",
      source = "mock_lines"
    )
  }, envir = .GlobalEnv)

  assign("safe_load_player_logs", function(...) {
    tibble::tibble(
      game_id = c("hist_1", "hist_2"),
      game_date = as.Date(c("2026-02-18", "2026-02-18")),
      season = c(2026L, 2026L),
      player_id = c("p_test", "p_opp"),
      player_name = c("Test Player", "Opp Player"),
      team = c("BOS", "MIA"),
      opponent = c("MIA", "BOS"),
      is_home = c(TRUE, FALSE),
      starter = c(TRUE, TRUE),
      minutes = c(33, 31),
      points = c(24, 18),
      rebounds = c(7, 5),
      assists = c(6, 4),
      steals = c(1, 1),
      blocks = c(0, 0),
      turnovers = c(2, 2),
      fg_made = c(9, 7),
      fg_attempted = c(18, 16),
      ft_made = c(5, 3),
      fg3_made = c(1, 1)
    )
  }, envir = .GlobalEnv)

  assign("safe_load_injuries", function(...) tibble::tibble(), envir = .GlobalEnv)

  out <- score_games_today(
    date = as.Date("2026-02-19"),
    n_sim = 500L,
    force_refresh = FALSE,
    live_mode = FALSE,
    hide_finished = TRUE
  )

  expect_equal(length(out$results), 1)
  expect_true(!is.null(out$results[[1]]$prop_probs))
  expect_true(nrow(out$results[[1]]$prop_probs) >= 1)
  expect_equal(as.character(out$results[[1]]$prop_probs$game_id[[1]]), "sched_1")
})
