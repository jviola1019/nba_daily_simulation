context("Live math and latest renderer")

library(testthat)

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}
test_last_update_utc <- if (exists("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE)) {
  as.character(get("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE))
} else {
  sprintf("%sT20:00:00Z", format(test_run_date, "%Y-%m-%d"))
}

test_that("expected_value_units matches formula p*(dec-1)-(1-p)", {
  p <- c(0.55, 0.40, 0.63)
  odds <- c(-110, 150, -135)
  dec <- american_to_decimal(odds)
  manual <- p * (dec - 1) - (1 - p)
  got <- expected_value_units(p, odds)
  expect_equal(got, manual, tolerance = 1e-10)
})

test_that("devig odds normalizes to 1", {
  dv <- devig_american_odds(-125, 105)
  expect_equal(dv$over + dv$under, 1, tolerance = 1e-12)
  expect_true(dv$over > 0 && dv$under > 0)
})

test_that("live_seconds_remaining converts period+clock correctly", {
  skip_if_not(exists("live_seconds_remaining", mode = "function"))
  expect_equal(live_seconds_remaining(period = 4, clock = "05:00"), 300)
  expect_equal(live_seconds_remaining(period = 2, clock = "03:00"), 2 * 720 + 180)
  expect_error(live_seconds_remaining(seconds_remaining = -1), "non-negative")
})

test_that("simulate_live_game_state enforces monotonic over when already above line", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  player_rates <- data.frame(
    player_id = "p1",
    player_name = "Live Tester",
    team = "BOS",
    projected_minutes = 34,
    mu_pts = 24,
    mu_reb = 7,
    mu_ast = 5,
    theta_pts = 10,
    theta_reb = 6,
    theta_ast = 5,
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    home_score = 98,
    away_score = 94,
    period = 4,
    clock_display = "02:00",
    seconds_remaining = NA,
    stringsAsFactors = FALSE
  )
  player_state <- data.frame(
    player_id = "p1",
    player_name = "Live Tester",
    current_points = 31,
    current_rebounds = 8,
    current_assists = 4,
    minutes_played = 31,
    status = "active",
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1",
    player_name = "Live Tester",
    stat = "points",
    line = 29.5,
    over_odds = -110,
    under_odds = -110,
    stringsAsFactors = FALSE
  )

  out <- simulate_live_game_state(
    player_rates = player_rates,
    home_team = "BOS",
    away_team = "LAL",
    game_state = game_state,
    player_state = player_state,
    prop_lines = prop_lines,
    n_sim = 2000L
  )

  expect_true(nrow(out$live_prop_probs) == 1)
  expect_equal(out$live_prop_probs$prob_over[[1]], 1.0, tolerance = 1e-12)
  expect_true(out$live_player_summary$expected_final[[1]] >= out$live_player_summary$current_value[[1]])
})

test_that("render_nba_latest_html writes one overwrite file with required sections", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))

  td <- tempfile("latest_html_")
  dir.create(td, recursive = TRUE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  prop_probs <- data.frame(
    game_id = "g1",
    player_id = "p1",
    player_name = "Alpha Player",
    team = "UNK",
    stat_type = "points",
    line = 24.5,
    odds_over = -110,
    odds_under = -110,
    prob_over = 0.57,
    prob_over_cal = 0.56,
    market_prob_over = 0.50,
    blended_prob_over = 0.53,
    ev_over = 0.011,
    stake_units_over = 0.3,
    stake_usd_over = 7.5,
    prob_under = 0.43,
    market_prob_under = 0.50,
    blended_prob_under = 0.47,
    ev_under = -0.02,
    stake_units_under = NA_real_,
    stake_usd_under = NA_real_,
    bookmaker = "draftkings",
    last_update_utc = test_last_update_utc,
    is_stale = FALSE,
    stringsAsFactors = FALSE
  )
  team_probs <- data.frame(
    event_id = "g1",
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    market_type = "h2h",
    side = "home",
    line = NA_real_,
    odds = -120,
    market_prob = 0.52,
    model_prob = 0.55,
    blended_prob = 0.54,
    ev = 0.01,
    edge = 0.02,
    stake = 0.01,
    stake_units = 1.0,
    stake_usd = 25.0,
    bookmaker = "draftkings",
    last_update_utc = test_last_update_utc,
    source = "odds_api",
    is_stale = FALSE,
    stringsAsFactors = FALSE
  )
  game <- list(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    prop_probs = prop_probs,
    team_market_probs = team_probs
  )
  results <- list(
    results = list(g1 = game),
    team_market_table = team_probs,
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list(min = 2, median = 4, max = 6)
  )

  out_path <- file.path(td, "nba_latest.html")
  render_nba_latest_html(results, run_date = test_run_date, output_path = out_path)
  expect_true(file.exists(out_path))
  m1 <- file.info(out_path)$mtime

  Sys.sleep(1.1)
  prop_probs$ev_over <- 0.02
  results$results$g1$prop_probs <- prop_probs
  render_nba_latest_html(results, run_date = test_run_date, output_path = out_path)
  m2 <- file.info(out_path)$mtime
  expect_true(m2 > m1)

  html <- paste(readLines(out_path, warn = FALSE), collapse = "\n")
  expect_true(grepl("Player Props", html, fixed = TRUE))
  expect_true(grepl("Team Markets", html, fixed = TRUE))
  expect_true(grepl("Live In-Game", html, fixed = TRUE))
  expect_true(grepl("Data Quality", html, fixed = TRUE))
  expect_true(grepl("Statistics", html, fixed = TRUE))
  expect_true(grepl("Methodology", html, fixed = TRUE))
  expect_false(grepl("UNK", html, fixed = TRUE))
  expect_true(grepl("data-sort=", html, fixed = TRUE))
  expect_true(grepl("data-type=\"num\"", html, fixed = TRUE))

  html_files <- list.files(td, pattern = "\\.html$", full.names = TRUE)
  expect_equal(length(html_files), 1)
  expect_equal(basename(html_files[[1]]), "nba_latest.html")
})

test_that("render_nba_latest_html handles empty slate outputs", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))

  td <- tempfile("latest_html_empty_")
  dir.create(td, recursive = TRUE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  results <- list(
    results = list(),
    team_market_table = tibble::tibble(),
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list()
  )

  out_path <- file.path(td, "nba_latest.html")
  expect_error(
    suppressMessages(suppressWarnings(render_nba_latest_html(
      results = results,
      run_date = as.Date("2099-12-25"),
      output_path = out_path
    ))),
    NA
  )
  expect_true(file.exists(out_path))

  html <- paste(readLines(out_path, warn = FALSE), collapse = "\n")
  expect_true(grepl("No rows available", html, fixed = TRUE))
  expect_true(grepl("Statistics", html, fixed = TRUE))
})
