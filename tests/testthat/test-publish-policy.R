context("Institutional publish policy")

library(testthat)

test_that("evaluate_publish_policy returns State A for execution-ready slate", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_bt_dir <- if (exists("SEASON_BACKTEST_RESULTS_DIR", inherits = TRUE)) get("SEASON_BACKTEST_RESULTS_DIR", envir = .GlobalEnv) else file.path("backtest", "results")
  old_cov <- if (exists("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", inherits = TRUE)) get("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", envir = .GlobalEnv) else 0.95
  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  on.exit({
    assign("SEASON_BACKTEST_RESULTS_DIR", old_bt_dir, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", old_cov, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
  }, add = TRUE)

  td <- tempfile("policy_a_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  assign("SEASON_BACKTEST_RESULTS_DIR", td, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", 0.95, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", TRUE, envir = .GlobalEnv)

  bt <- tibble::tibble(
    game_date = as.Date(rep("2026-02-10", 120)),
    game_id = paste0("g", seq_len(120)),
    player_id = paste0("p", seq_len(120)),
    stat = rep("points", 120),
    line = 20.5,
    bookmaker = "draftkings",
    over_odds = -110,
    under_odds = -110,
    market_prob_over = 0.5,
    blended_prob_over = rep(0.55, 120),
    actual_over = rep(c(1, 0), 60)
  )
  utils::write.csv(bt, file.path(td, "walk_forward_2026-02-10_2026-02-10.csv"), row.names = FALSE)

  prop_rows <- function(game_id) {
    tibble::tibble(
      game_id = game_id,
      event_id = game_id,
      player_id = c("p1", "p1", "p1"),
      player_name = c("P One", "P One", "P One"),
      stat_type = c("points", "rebounds", "assists"),
      stat = c("points", "rebounds", "assists"),
      line = c(20.5, 7.5, 5.5),
      over_odds = c(-110, -110, -110),
      under_odds = c(-110, -110, -110),
      odds_over = c(-110, -110, -110),
      odds_under = c(-110, -110, -110),
      market_prob_over = c(0.5, 0.5, 0.5),
      market_prob_under = c(0.5, 0.5, 0.5),
      blended_prob_over = c(0.54, 0.55, 0.56),
      ev_over = c(0.01, 0.01, 0.01),
      ev_under = c(-0.01, -0.01, -0.01),
      bookmaker = c("draftkings", "draftkings", "draftkings")
    )
  }

  results <- list(
    schedule = tibble::tibble(
      game_id = c("g1", "g2"),
      home_team = c("BOS", "LAL"),
      away_team = c("MIA", "DEN")
    ),
    results = list(
      g1 = list(game_id = "g1", prop_probs = prop_rows("g1")),
      g2 = list(game_id = "g2", prop_probs = prop_rows("g2"))
    ),
    team_markets_raw = tibble::tibble(
      game_id = rep(c("g1", "g2"), each = 3),
      event_id = rep(c("g1", "g2"), each = 3),
      market_type = rep(c("team_totals", "spreads", "h2h"), 2),
      side = rep(c("over", "home", "home"), 2),
      line = c(110.5, -3.5, NA, 108.5, -2.5, NA),
      odds = -110,
      market_prob = 0.5,
      blended_prob = 0.55,
      ev = 0.01,
      bookmaker = "draftkings"
    ),
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble(),
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-11"),
    schedule_date_used = as.Date("2026-02-11"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 120L, resolved_rows = 120L)
  )

  expect_equal(pol$state, "A")
  expect_true(pol$execution_enabled)
  expect_true(pol$staking_enabled)
  expect_true(is.data.frame(pol$coverage_by_game))
})

test_that("evaluate_publish_policy returns State C on structural validation failure", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  bad_props <- tibble::tibble(
    game_id = "g1",
    player_id = "p1",
    player_name = "Bad Prob",
    stat_type = "points",
    stat = "points",
    line = 20.5,
    over_odds = -110,
    under_odds = -110,
    odds_over = -110,
    odds_under = -110,
    market_prob_over = 0.6,
    market_prob_under = 0.6, # invalid devig sum
    blended_prob_over = 1.2, # invalid prob range
    ev_over = 0.01,
    ev_under = 0.01,
    bookmaker = "draftkings"
  )

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA"),
    results = list(g1 = list(game_id = "g1", prop_probs = bad_props)),
    team_markets_raw = tibble::tibble(),
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-11"),
    schedule_date_used = as.Date("2026-02-11"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 0L, resolved_rows = 0L)
  )

  expect_equal(pol$state, "C")
  expect_false(pol$execution_enabled)
  expect_true(length(pol$structural_reasons) >= 1)
})

test_that("evaluate_publish_policy hard-fails on stale successful retraining", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_bt_dir <- if (exists("SEASON_BACKTEST_RESULTS_DIR", inherits = TRUE)) get("SEASON_BACKTEST_RESULTS_DIR", envir = .GlobalEnv) else file.path("backtest", "results")
  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  old_log <- if (exists("AUTO_RETRAIN_LOG_FILE", inherits = TRUE)) get("AUTO_RETRAIN_LOG_FILE", envir = .GlobalEnv) else file.path("run_logs", "retraining_log.csv")
  old_stale_days <- if (exists("AUTO_RETRAIN_STALE_DAYS_HARD_FAIL", inherits = TRUE)) get("AUTO_RETRAIN_STALE_DAYS_HARD_FAIL", envir = .GlobalEnv) else 14L
  old_gating_enabled <- if (exists("GATING_CALIBRATION_ENABLED", inherits = TRUE)) get("GATING_CALIBRATION_ENABLED", envir = .GlobalEnv) else TRUE
  on.exit({
    assign("SEASON_BACKTEST_RESULTS_DIR", old_bt_dir, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_LOG_FILE", old_log, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_STALE_DAYS_HARD_FAIL", old_stale_days, envir = .GlobalEnv)
    assign("GATING_CALIBRATION_ENABLED", old_gating_enabled, envir = .GlobalEnv)
  }, add = TRUE)

  td <- tempfile("policy_stale_retrain_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  assign("SEASON_BACKTEST_RESULTS_DIR", td, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", TRUE, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_STALE_DAYS_HARD_FAIL", 14L, envir = .GlobalEnv)
  assign("GATING_CALIBRATION_ENABLED", FALSE, envir = .GlobalEnv)

  bt <- tibble::tibble(
    game_date = as.Date(rep("2026-02-10", 200)),
    game_id = paste0("g", seq_len(200)),
    player_id = paste0("p", seq_len(200)),
    stat = rep("points", 200),
    line = 20.5,
    bookmaker = "draftkings",
    over_odds = -110,
    under_odds = -110,
    market_prob_over = 0.5,
    blended_prob_over = rep(c(0.55, 0.45), 100),
    actual_over = rep(c(1, 0), 100)
  )
  utils::write.csv(bt, file.path(td, "walk_forward_2026-02-10_2026-02-10.csv"), row.names = FALSE)

  stale_log <- file.path(td, "retraining_log.csv")
  utils::write.csv(
    tibble::tibble(
      timestamp_utc = "2026-01-20T00:00:00Z",
      backtest_file = "backtest/results/walk_forward_2026-01-01_2026-01-15.csv",
      success = TRUE,
      models = 3L,
      train_rows = 500L,
      resolved_rows = 400L,
      rolling_from = "2026-01-01",
      message = "Retraining completed."
    ),
    stale_log,
    row.names = FALSE
  )
  assign("AUTO_RETRAIN_LOG_FILE", stale_log, envir = .GlobalEnv)

  prop_rows <- function(game_id) {
    tibble::tibble(
      game_id = game_id,
      event_id = game_id,
      player_id = c("p1", "p1", "p1"),
      player_name = c("P One", "P One", "P One"),
      stat_type = c("points", "rebounds", "assists"),
      stat = c("points", "rebounds", "assists"),
      line = c(20.5, 7.5, 5.5),
      over_odds = c(-110, -110, -110),
      under_odds = c(-110, -110, -110),
      odds_over = c(-110, -110, -110),
      odds_under = c(-110, -110, -110),
      market_prob_over = c(0.5, 0.5, 0.5),
      market_prob_under = c(0.5, 0.5, 0.5),
      blended_prob_over = c(0.54, 0.55, 0.56),
      ev_over = c(0.01, 0.01, 0.01),
      ev_under = c(-0.01, -0.01, -0.01),
      bookmaker = c("draftkings", "draftkings", "draftkings")
    )
  }

  results <- list(
    schedule = tibble::tibble(
      game_id = c("g1", "g2"),
      home_team = c("BOS", "LAL"),
      away_team = c("MIA", "DEN")
    ),
    results = list(
      g1 = list(game_id = "g1", prop_probs = prop_rows("g1")),
      g2 = list(game_id = "g2", prop_probs = prop_rows("g2"))
    ),
    team_markets_raw = tibble::tibble(
      game_id = rep(c("g1", "g2"), each = 3),
      event_id = rep(c("g1", "g2"), each = 3),
      market_type = rep(c("team_totals", "spreads", "h2h"), 2),
      side = rep(c("over", "home", "home"), 2),
      line = c(110.5, -3.5, NA, 108.5, -2.5, NA),
      odds = -110,
      market_prob = 0.5,
      blended_prob = 0.55,
      ev = 0.01,
      bookmaker = "draftkings"
    ),
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-11"),
    schedule_date_used = as.Date("2026-02-11"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 200L, resolved_rows = 200L, file = file.path(td, "walk_forward_2026-02-10_2026-02-10.csv"))
  )

  expect_equal(pol$state, "C")
  expect_true(any(grepl("stale", tolower(pol$structural_reasons))))
})

test_that("evaluate_publish_policy hard-fails after repeated retraining skips with calibration drift", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_bt_dir <- if (exists("SEASON_BACKTEST_RESULTS_DIR", inherits = TRUE)) get("SEASON_BACKTEST_RESULTS_DIR", envir = .GlobalEnv) else file.path("backtest", "results")
  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  old_log <- if (exists("AUTO_RETRAIN_LOG_FILE", inherits = TRUE)) get("AUTO_RETRAIN_LOG_FILE", envir = .GlobalEnv) else file.path("run_logs", "retraining_log.csv")
  old_skip_hard <- if (exists("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", inherits = TRUE)) get("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", envir = .GlobalEnv) else 7L
  old_slope_max <- if (exists("PUBLISH_CALIBRATION_SLOPE_MAX", inherits = TRUE)) get("PUBLISH_CALIBRATION_SLOPE_MAX", envir = .GlobalEnv) else 1.25
  old_gating_enabled <- if (exists("GATING_CALIBRATION_ENABLED", inherits = TRUE)) get("GATING_CALIBRATION_ENABLED", envir = .GlobalEnv) else TRUE
  on.exit({
    assign("SEASON_BACKTEST_RESULTS_DIR", old_bt_dir, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_LOG_FILE", old_log, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", old_skip_hard, envir = .GlobalEnv)
    assign("PUBLISH_CALIBRATION_SLOPE_MAX", old_slope_max, envir = .GlobalEnv)
    assign("GATING_CALIBRATION_ENABLED", old_gating_enabled, envir = .GlobalEnv)
  }, add = TRUE)

  td <- tempfile("policy_skip_hard_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  assign("SEASON_BACKTEST_RESULTS_DIR", td, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", TRUE, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", 7L, envir = .GlobalEnv)
  assign("PUBLISH_CALIBRATION_SLOPE_MAX", 1.25, envir = .GlobalEnv)
  assign("GATING_CALIBRATION_ENABLED", FALSE, envir = .GlobalEnv)

  set.seed(123)
  n <- 220
  base_p <- seq(0.05, 0.95, length.out = n)
  blended <- 0.5 + 0.3 * (base_p - 0.5) # intentionally under-confident -> high slope
  actual <- rbinom(n, 1, base_p)
  bt <- tibble::tibble(
    game_date = as.Date(rep("2026-02-10", n)),
    game_id = paste0("g", seq_len(n)),
    player_id = paste0("p", seq_len(n)),
    stat = rep("points", n),
    line = 20.5,
    bookmaker = "draftkings",
    over_odds = -110,
    under_odds = -110,
    market_prob_over = blended,
    blended_prob_over = blended,
    actual_over = actual
  )
  bt_file <- file.path(td, "walk_forward_2026-02-10_2026-02-10.csv")
  utils::write.csv(bt, bt_file, row.names = FALSE)

  skip_log <- file.path(td, "retraining_log.csv")
  skips <- tibble::tibble(
    timestamp_utc = sprintf("2026-02-%02dT00:00:00Z", 1:7),
    backtest_file = rep(bt_file, 7),
    success = rep(FALSE, 7),
    models = 0L,
    train_rows = 0L,
    resolved_rows = 100L,
    rolling_from = NA_character_,
    message = "Retraining skipped: insufficient resolved backtest rows."
  )
  utils::write.csv(skips, skip_log, row.names = FALSE)
  assign("AUTO_RETRAIN_LOG_FILE", skip_log, envir = .GlobalEnv)

  prop_rows <- function(game_id) {
    tibble::tibble(
      game_id = game_id,
      event_id = game_id,
      player_id = c("p1", "p1", "p1"),
      player_name = c("P One", "P One", "P One"),
      stat_type = c("points", "rebounds", "assists"),
      stat = c("points", "rebounds", "assists"),
      line = c(20.5, 7.5, 5.5),
      over_odds = c(-110, -110, -110),
      under_odds = c(-110, -110, -110),
      odds_over = c(-110, -110, -110),
      odds_under = c(-110, -110, -110),
      market_prob_over = c(0.5, 0.5, 0.5),
      market_prob_under = c(0.5, 0.5, 0.5),
      blended_prob_over = c(0.54, 0.55, 0.56),
      ev_over = c(0.01, 0.01, 0.01),
      ev_under = c(-0.01, -0.01, -0.01),
      bookmaker = c("draftkings", "draftkings", "draftkings")
    )
  }

  results <- list(
    schedule = tibble::tibble(
      game_id = c("g1", "g2"),
      home_team = c("BOS", "LAL"),
      away_team = c("MIA", "DEN")
    ),
    results = list(
      g1 = list(game_id = "g1", prop_probs = prop_rows("g1")),
      g2 = list(game_id = "g2", prop_probs = prop_rows("g2"))
    ),
    team_markets_raw = tibble::tibble(
      game_id = rep(c("g1", "g2"), each = 3),
      event_id = rep(c("g1", "g2"), each = 3),
      market_type = rep(c("team_totals", "spreads", "h2h"), 2),
      side = rep(c("over", "home", "home"), 2),
      line = c(110.5, -3.5, NA, 108.5, -2.5, NA),
      odds = -110,
      market_prob = 0.5,
      blended_prob = 0.55,
      ev = 0.01,
      bookmaker = "draftkings"
    ),
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-11"),
    schedule_date_used = as.Date("2026-02-11"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = n, resolved_rows = n, file = bt_file)
  )

  expect_equal(pol$state, "C")
  expect_true(any(grepl("consecutive retraining skips", tolower(pol$structural_reasons))))
})
