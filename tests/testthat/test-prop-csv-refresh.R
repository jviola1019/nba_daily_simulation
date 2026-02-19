context("Prop CSV auto-refresh")

library(testthat)

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}

test_that("safe_load_lines refreshes dated and latest CSV from selected source", {
  skip_if_not(exists("safe_load_lines", mode = "function"))

  csv_dir <- if (exists("NBA_PROP_CSV_DIR", inherits = TRUE)) {
    as.character(get("NBA_PROP_CSV_DIR", inherits = TRUE))
  } else {
    tempfile("prop_csv_dir_")
  }
  dir.create(csv_dir, recursive = TRUE, showWarnings = FALSE)

  old_scrape <- if (exists("scrape_prop_lines", mode = "function")) get("scrape_prop_lines", mode = "function") else NULL
  on.exit({
    if (is.null(old_scrape)) {
      if (exists("scrape_prop_lines", envir = .GlobalEnv, inherits = FALSE)) rm("scrape_prop_lines", envir = .GlobalEnv)
    } else {
      assign("scrape_prop_lines", old_scrape, envir = .GlobalEnv)
    }
  }, add = TRUE)

  assign("scrape_prop_lines", function(...) {
    out <- tibble::tibble(
      event_id = "evt_csv_refresh",
      game_id = "evt_csv_refresh",
      commence_time_utc = sprintf("%sT00:00:00Z", format(test_run_date, "%Y-%m-%d")),
      home_team = "BOS",
      away_team = "MIA",
      player_id = "p_test_1",
      player_name = "CSV Refresh Player",
      team = "BOS",
      stat_type = "points",
      stat = "points",
      line = 22.5,
      odds_over = -110,
      odds_under = -110,
      over_odds = -110,
      under_odds = -110,
      bookmaker = "draftkings",
      sportsbook = "draftkings",
      last_update_utc = sprintf("%sT20:00:00Z", format(test_run_date, "%Y-%m-%d")),
      last_update = sprintf("%sT20:00:00Z", format(test_run_date, "%Y-%m-%d")),
      source = "mock_refresh"
    )
    attr(out, "active_prop_source") <- "mock_refresh"
    out
  }, envir = .GlobalEnv)

  out <- safe_load_lines(
    date = test_run_date,
    force_refresh = TRUE,
    allow_empty = FALSE,
    live_mode = FALSE
  )
  expect_true(is.data.frame(out))
  expect_true(nrow(out) >= 1)

  dated_file <- file.path(csv_dir, sprintf("prop_lines_%s.csv", format(test_run_date, "%Y-%m-%d")))
  latest_file <- file.path(csv_dir, "prop_lines.csv")
  expect_true(file.exists(dated_file))
  expect_true(file.exists(latest_file))

  csv <- utils::read.csv(dated_file, stringsAsFactors = FALSE)
  expect_true(nrow(csv) >= 1)
  expect_true("date" %in% names(csv))
  expect_true(all(as.character(csv$date) == as.character(test_run_date)))
  expect_true("player_name" %in% names(csv))
})

test_that("safe_load_lines refreshes CSV on cache hit", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("nba_cache_dir", mode = "function"))

  csv_dir <- if (exists("NBA_PROP_CSV_DIR", inherits = TRUE)) {
    as.character(get("NBA_PROP_CSV_DIR", inherits = TRUE))
  } else {
    tempfile("prop_csv_dir_cache_")
  }
  cache_dir <- nba_cache_dir()
  dir.create(csv_dir, recursive = TRUE, showWarnings = FALSE)
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)

  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(test_run_date, "%Y-%m-%d")))
  cache_rows <- tibble::tibble(
    event_id = "evt_cache_refresh",
    game_id = "evt_cache_refresh",
    commence_time_utc = sprintf("%sT00:00:00Z", format(test_run_date, "%Y-%m-%d")),
    home_team = "NYK",
    away_team = "BKN",
    player_id = "p_cache_1",
    player_name = "Cached CSV Player",
    team = "NYK",
    stat_type = "rebounds",
    stat = "rebounds",
    line = 9.5,
    odds_over = -115,
    odds_under = -105,
    over_odds = -115,
    under_odds = -105,
    bookmaker = "betmgm",
    sportsbook = "betmgm",
    last_update_utc = sprintf("%sT21:00:00Z", format(test_run_date, "%Y-%m-%d")),
    last_update = sprintf("%sT21:00:00Z", format(test_run_date, "%Y-%m-%d")),
    source = "cache_seed"
  )
  saveRDS(cache_rows, cache_file)

  dated_file <- file.path(csv_dir, sprintf("prop_lines_%s.csv", format(test_run_date, "%Y-%m-%d")))
  latest_file <- file.path(csv_dir, "prop_lines.csv")
  if (file.exists(dated_file)) file.remove(dated_file)
  if (file.exists(latest_file)) file.remove(latest_file)

  out <- safe_load_lines(
    date = test_run_date,
    force_refresh = FALSE,
    allow_empty = FALSE,
    live_mode = FALSE
  )
  expect_true(is.data.frame(out))
  expect_true(nrow(out) >= 1)
  expect_true(file.exists(dated_file))
  expect_true(file.exists(latest_file))

  csv <- utils::read.csv(latest_file, stringsAsFactors = FALSE)
  expect_true(nrow(csv) >= 1)
  expect_true(any(as.character(csv$player_name) == "Cached CSV Player"))
})
