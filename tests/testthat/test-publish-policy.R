context("Institutional publish policy")

library(testthat)

test_that(".pp_norm_book canonicalizes bookmaker aliases used by live feeds", {
  skip_if_not(exists(".pp_norm_book", mode = "function"))
  expect_equal(.pp_norm_book(c("Draft Kings", "DraftKings", "draft-kings", " DK ")),
               rep("draftkings", 4))
  expect_equal(.pp_norm_book(c("Fan Duel", "FanDuel")), rep("fanduel", 2))
})

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}
test_bt_date <- as.Date(test_run_date - 1)
test_bt_date_chr <- format(test_bt_date, "%Y-%m-%d")
test_run_date_chr <- format(test_run_date, "%Y-%m-%d")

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
    game_date = as.Date(rep(test_bt_date_chr, 120)),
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
  bt_file_name <- sprintf("walk_forward_%s_%s.csv", test_bt_date_chr, test_bt_date_chr)
  utils::write.csv(bt, file.path(td, bt_file_name), row.names = FALSE)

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
    run_date = as.Date(test_run_date),
    schedule_date_used = as.Date(test_run_date),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 120L, resolved_rows = 120L)
  )

  expect_equal(pol$state, "A")
  expect_true(pol$execution_enabled)
  expect_true(pol$staking_enabled)
  expect_true(is.data.frame(pol$coverage_by_game))
})

test_that("evaluate_publish_policy excludes in-progress games from coverage denominator", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_cov <- if (exists("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", inherits = TRUE)) get("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", envir = .GlobalEnv) else 0.95
  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  on.exit({
    assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", old_cov, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
  }, add = TRUE)

  assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", 0.95, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)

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
      game_id = c("g_live", "g_sched"),
      home_team = c("BOS", "LAL"),
      away_team = c("MIA", "DEN"),
      game_status = c("in_progress", "scheduled"),
      is_live = c(TRUE, FALSE)
    ),
    results = list(
      g_live = list(game_id = "g_live", prop_probs = prop_rows("g_live")),
      g_sched = list(game_id = "g_sched", prop_probs = prop_rows("g_sched"))
    ),
    team_markets_raw = tibble::tibble(
      game_id = rep("g_sched", 3),
      event_id = rep("g_sched", 3),
      market_type = c("team_totals", "spreads", "h2h"),
      side = c("over", "home", "home"),
      line = c(110.5, -3.5, NA_real_),
      odds = c(-110, -110, -110),
      market_prob = c(0.5, 0.5, 0.5),
      blended_prob = c(0.55, 0.55, 0.55),
      ev = c(0.01, 0.01, 0.01),
      bookmaker = "draftkings"
    ),
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date(test_run_date),
    schedule_date_used = as.Date(test_run_date),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 0L, resolved_rows = 0L)
  )

  expect_equal(pol$coverage_pct, 1)
  expect_equal(nrow(pol$coverage_by_game), 1)
  expect_equal(as.character(pol$coverage_by_game$game_id[[1]]), "g_sched")
  expect_equal(pol$state, "A")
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
    run_date = as.Date(test_run_date),
    schedule_date_used = as.Date(test_run_date),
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

  set.seed(42)
  n_bt <- 200L
  base_p <- stats::runif(n_bt, min = 0.2, max = 0.8)
  blended <- pmin(0.99, pmax(0.01, base_p + stats::rnorm(n_bt, mean = 0, sd = 0.03)))
  actual <- stats::rbinom(n_bt, size = 1, prob = base_p)

  bt <- tibble::tibble(
    game_date = as.Date(rep(test_bt_date_chr, n_bt)),
    game_id = paste0("g", seq_len(n_bt)),
    player_id = paste0("p", seq_len(n_bt)),
    stat = rep("points", n_bt),
    line = 20.5,
    bookmaker = "draftkings",
    over_odds = -110,
    under_odds = -110,
    market_prob_over = base_p,
    blended_prob_over = blended,
    actual_over = actual
  )
  bt_file_name <- sprintf("walk_forward_%s_%s.csv", test_bt_date_chr, test_bt_date_chr)
  utils::write.csv(bt, file.path(td, bt_file_name), row.names = FALSE)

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
    run_date = as.Date(test_run_date),
    schedule_date_used = as.Date(test_run_date),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 200L, resolved_rows = 200L, file = file.path(td, bt_file_name))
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
    game_date = as.Date(rep(test_bt_date_chr, n)),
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
  bt_file <- file.path(td, sprintf("walk_forward_%s_%s.csv", test_bt_date_chr, test_bt_date_chr))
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
    run_date = as.Date(test_run_date),
    schedule_date_used = as.Date(test_run_date),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = n, resolved_rows = n, file = bt_file)
  )

  expect_equal(pol$state, "C")
  expect_true(any(grepl("consecutive retraining skips", tolower(pol$structural_reasons))))
})

test_that("retraining pending due span stays in State B until skip hard-fail threshold", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  old_log <- if (exists("AUTO_RETRAIN_LOG_FILE", inherits = TRUE)) get("AUTO_RETRAIN_LOG_FILE", envir = .GlobalEnv) else file.path("run_logs", "retraining_log.csv")
  old_skip_hard <- if (exists("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", inherits = TRUE)) get("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", envir = .GlobalEnv) else 7L
  on.exit({
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_LOG_FILE", old_log, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", old_skip_hard, envir = .GlobalEnv)
  }, add = TRUE)

  td <- tempfile("policy_span_pending_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  log_file <- file.path(td, "retraining_log.csv")
  utils::write.csv(
    tibble::tibble(
      timestamp_utc = c("2026-02-17T00:00:00Z", "2026-02-18T00:00:00Z"),
      backtest_file = c(
        sprintf("backtest/results/walk_forward_%s_%s.csv", test_bt_date_chr, test_run_date_chr),
        sprintf("backtest/results/walk_forward_%s_%s.csv", test_bt_date_chr, test_run_date_chr)
      ),
      success = c(FALSE, FALSE),
      models = c(0L, 0L),
      train_rows = c(0L, 0L),
      resolved_rows = c(64L, 64L),
      push_rows = c(0L, 0L),
      push_rate = c(0, 0),
      rolling_from = c(NA_character_, NA_character_),
      span_days = c(2L, 2L),
      is_skip = c(TRUE, TRUE),
      skip_reason = c("insufficient_span", "insufficient_span"),
      pending_due_span = c(TRUE, TRUE),
      event_type = c("retrain_attempt", "retrain_attempt"),
      message = c(
        "Retraining skipped: insufficient training date span (2 < 30 days).",
        "Retraining skipped: insufficient training date span (2 < 30 days)."
      )
    ),
    log_file,
    row.names = FALSE
  )

  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_LOG_FILE", log_file, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", 3L, envir = .GlobalEnv)

  props <- tibble::tibble(
    game_id = c("g1", "g1", "g1"),
    event_id = c("g1", "g1", "g1"),
    player_id = c("p1", "p1", "p1"),
    player_name = c("P One", "P One", "P One"),
    stat_type = c("points", "rebounds", "assists"),
    stat = c("points", "rebounds", "assists"),
    line = c(24.5, 7.5, 6.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    odds_over = c(-110, -110, -110),
    odds_under = c(-110, -110, -110),
    market_prob_over = c(0.5, 0.5, 0.5),
    market_prob_under = c(0.5, 0.5, 0.5),
    blended_prob_over = c(0.54, 0.53, 0.55),
    ev_over = c(0.01, 0.01, 0.01),
    ev_under = c(-0.01, -0.01, -0.01),
    bookmaker = c("draftkings", "draftkings", "draftkings")
  )
  team <- tibble::tibble(
    game_id = c("g1", "g1", "g1"),
    event_id = c("g1", "g1", "g1"),
    market_type = c("team_totals", "spreads", "h2h"),
    side = c("over", "home", "home"),
    line = c(111.5, -3.5, NA_real_),
    odds = c(-110, -110, -110),
    bookmaker = c("draftkings", "draftkings", "draftkings"),
    ev = c(0.01, 0.01, 0.01)
  )

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL"),
    results = list(g1 = list(game_id = "g1", prop_probs = props)),
    team_markets_raw = team,
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-19"),
    schedule_date_used = as.Date("2026-02-19"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 300L, resolved_rows = 240L)
  )

  expect_equal(pol$state, "B")
  expect_true(isTRUE(pol$retraining_pending_due_span))
  expect_equal(length(pol$structural_reasons), 0)
})

test_that("State C only triggers at configured consecutive-skip threshold", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  old_log <- if (exists("AUTO_RETRAIN_LOG_FILE", inherits = TRUE)) get("AUTO_RETRAIN_LOG_FILE", envir = .GlobalEnv) else file.path("run_logs", "retraining_log.csv")
  old_skip_hard <- if (exists("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", inherits = TRUE)) get("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", envir = .GlobalEnv) else 7L
  on.exit({
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_LOG_FILE", old_log, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", old_skip_hard, envir = .GlobalEnv)
  }, add = TRUE)

  td <- tempfile("policy_span_hard_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  log_file <- file.path(td, "retraining_log.csv")
  utils::write.csv(
    tibble::tibble(
      timestamp_utc = c("2026-02-17T00:00:00Z", "2026-02-18T00:00:00Z", "2026-02-19T00:00:00Z"),
      backtest_file = rep(sprintf("backtest/results/walk_forward_%s_%s.csv", test_bt_date_chr, test_run_date_chr), 3),
      success = c(FALSE, FALSE, FALSE),
      models = c(0L, 0L, 0L),
      train_rows = c(0L, 0L, 0L),
      resolved_rows = c(64L, 64L, 64L),
      push_rows = c(0L, 0L, 0L),
      push_rate = c(0, 0, 0),
      rolling_from = c(NA_character_, NA_character_, NA_character_),
      span_days = c(2L, 2L, 2L),
      is_skip = c(TRUE, TRUE, TRUE),
      skip_reason = c("insufficient_span", "insufficient_span", "insufficient_span"),
      pending_due_span = c(TRUE, TRUE, TRUE),
      event_type = c("retrain_attempt", "retrain_attempt", "retrain_attempt"),
      message = c(
        "Retraining skipped: insufficient training date span (2 < 30 days).",
        "Retraining skipped: insufficient training date span (2 < 30 days).",
        "Retraining skipped: insufficient training date span (2 < 30 days)."
      )
    ),
    log_file,
    row.names = FALSE
  )

  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_LOG_FILE", log_file, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER", 3L, envir = .GlobalEnv)

  props <- tibble::tibble(
    game_id = c("g1", "g1", "g1"),
    event_id = c("g1", "g1", "g1"),
    player_id = c("p1", "p1", "p1"),
    player_name = c("P One", "P One", "P One"),
    stat_type = c("points", "rebounds", "assists"),
    stat = c("points", "rebounds", "assists"),
    line = c(24.5, 7.5, 6.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    odds_over = c(-110, -110, -110),
    odds_under = c(-110, -110, -110),
    market_prob_over = c(0.5, 0.5, 0.5),
    market_prob_under = c(0.5, 0.5, 0.5),
    blended_prob_over = c(0.54, 0.53, 0.55),
    ev_over = c(0.01, 0.01, 0.01),
    ev_under = c(-0.01, -0.01, -0.01),
    bookmaker = c("draftkings", "draftkings", "draftkings")
  )
  team <- tibble::tibble(
    game_id = c("g1", "g1", "g1"),
    event_id = c("g1", "g1", "g1"),
    market_type = c("team_totals", "spreads", "h2h"),
    side = c("over", "home", "home"),
    line = c(111.5, -3.5, NA_real_),
    odds = c(-110, -110, -110),
    bookmaker = c("draftkings", "draftkings", "draftkings"),
    ev = c(0.01, 0.01, 0.01)
  )

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL"),
    results = list(g1 = list(game_id = "g1", prop_probs = props)),
    team_markets_raw = team,
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-19"),
    schedule_date_used = as.Date("2026-02-19"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 300L, resolved_rows = 240L)
  )

  expect_equal(pol$state, "C")
  expect_true(any(grepl("consecutive retraining skips", tolower(pol$structural_reasons))))
})

test_that("span recovery event resets consecutive skip count", {
  if (!exists("get_retraining_health", mode = "function")) {
    tryCatch(source(file.path(project_root, "R", "gating_calibration.R")), error = function(e) NULL)
  }
  skip_if_not(exists("get_retraining_health", mode = "function"))

  td <- tempfile("retrain_health_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  log_file <- file.path(td, "retraining_log.csv")
  on.exit(if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  utils::write.csv(
    tibble::tibble(
      timestamp_utc = c("2026-02-16T00:00:00Z", "2026-02-17T00:00:00Z", "2026-02-18T00:00:00Z"),
      backtest_file = rep(sprintf("backtest/results/walk_forward_%s_%s.csv", test_bt_date_chr, test_run_date_chr), 3),
      success = c(FALSE, FALSE, FALSE),
      models = c(0L, 0L, 0L),
      train_rows = c(0L, 0L, 0L),
      resolved_rows = c(64L, 64L, 3750L),
      push_rows = c(0L, 0L, 476L),
      push_rate = c(0, 0, 0.0972),
      rolling_from = c(NA_character_, NA_character_, NA_character_),
      span_days = c(2L, 2L, 39L),
      is_skip = c(TRUE, TRUE, FALSE),
      skip_reason = c("insufficient_span", "insufficient_span", "span_recovered"),
      pending_due_span = c(TRUE, TRUE, FALSE),
      event_type = c("retrain_attempt", "retrain_attempt", "span_recovered"),
      message = c(
        "Retraining skipped: insufficient training date span (2 < 30 days).",
        "Retraining skipped: insufficient training date span (2 < 30 days).",
        "Retraining pending span resolved (39 days >= 30 days)."
      )
    ),
    log_file,
    row.names = FALSE
  )

  health <- get_retraining_health(log_file = log_file)
  expect_equal(as.integer(if (is.null(health$consecutive_skips)) NA_integer_ else health$consecutive_skips), 0L)
  expect_equal(as.character(if (is.null(health$latest_event_type)) NA_character_ else health$latest_event_type), "span_recovered")
})

test_that("duplicate same-day skip attempts do not inflate consecutive skip count", {
  if (!exists("get_retraining_health", mode = "function")) {
    tryCatch(source(file.path(project_root, "R", "gating_calibration.R")), error = function(e) NULL)
  }
  skip_if_not(exists("get_retraining_health", mode = "function"))

  td <- tempfile("retrain_health_dedupe_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  log_file <- file.path(td, "retraining_log.csv")
  on.exit(if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  utils::write.csv(
    tibble::tibble(
      timestamp_utc = c(
        "2026-02-18T00:01:00Z",
        "2026-02-18T12:00:00Z",
        "2026-02-19T00:01:00Z"
      ),
      backtest_file = rep(sprintf("backtest/results/walk_forward_%s_%s.csv", test_bt_date_chr, test_run_date_chr), 3),
      success = c(FALSE, FALSE, FALSE),
      models = c(0L, 0L, 0L),
      train_rows = c(0L, 0L, 0L),
      resolved_rows = c(29L, 29L, 29L),
      push_rows = c(0L, 0L, 0L),
      push_rate = c(0, 0, 0),
      rolling_from = c(NA_character_, NA_character_, NA_character_),
      span_days = c(NA_integer_, NA_integer_, NA_integer_),
      is_skip = c(TRUE, TRUE, TRUE),
      skip_reason = c("insufficient_resolved_rows", "insufficient_resolved_rows", "insufficient_resolved_rows"),
      pending_due_span = c(FALSE, FALSE, FALSE),
      event_type = c("retrain_attempt", "retrain_attempt", "retrain_attempt"),
      message = c(
        "Retraining skipped: insufficient resolved backtest rows (29; min rows=250, min resolved=150).",
        "Retraining skipped: insufficient resolved backtest rows (29; min rows=250, min resolved=150).",
        "Retraining skipped: insufficient resolved backtest rows (29; min rows=250, min resolved=150)."
      )
    ),
    log_file,
    row.names = FALSE
  )

  health <- get_retraining_health(log_file = log_file)
  ## 2 distinct skip days, not 3 attempts.
  expect_equal(as.integer(if (is.null(health$consecutive_skips)) NA_integer_ else health$consecutive_skips), 2L)
})

test_that("missing odds across player and team domains hard-fails to State C", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  on.exit(assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv), add = TRUE)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL"),
    results = list(g1 = list(game_id = "g1", prop_probs = tibble::tibble())),
    team_markets_raw = tibble::tibble(),
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-19"),
    schedule_date_used = as.Date("2026-02-19"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 0L, resolved_rows = 0L)
  )

  expect_equal(pol$state, "C")
  expect_true(any(grepl("no market odds available", tolower(pol$structural_reasons))))
})

test_that("team-market 401 degradation disables team domain without forcing State C", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  old_log <- if (exists("AUTO_RETRAIN_LOG_FILE", inherits = TRUE)) get("AUTO_RETRAIN_LOG_FILE", envir = .GlobalEnv) else file.path("run_logs", "retraining_log.csv")
  on.exit({
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("AUTO_RETRAIN_LOG_FILE", old_log, envir = .GlobalEnv)
  }, add = TRUE)

  td <- tempfile("policy_team_401_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  log_file <- file.path(td, "retraining_log.csv")
  utils::write.csv(
    tibble::tibble(
      timestamp_utc = "2026-02-18T00:00:00Z",
      backtest_file = sprintf(
        "backtest/results/walk_forward_%s_%s.csv",
        format(as.Date(test_run_date) - 45, "%Y-%m-%d"),
        format(as.Date(test_run_date) - 2, "%Y-%m-%d")
      ),
      success = TRUE,
      models = 4L,
      train_rows = 2500L,
      resolved_rows = 2000L,
      push_rows = 200L,
      push_rate = 0.1,
      rolling_from = "2026-01-20",
      span_days = 39L,
      is_skip = FALSE,
      skip_reason = NA_character_,
      pending_due_span = FALSE,
      event_type = "retrain_attempt",
      message = "Retraining completed: 4 gating calibration model(s) fit."
    ),
    log_file,
    row.names = FALSE
  )

  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)
  assign("AUTO_RETRAIN_LOG_FILE", log_file, envir = .GlobalEnv)

  props <- tibble::tibble(
    game_id = c("g1", "g1", "g1"),
    event_id = c("g1", "g1", "g1"),
    player_id = c("p1", "p1", "p1"),
    player_name = c("P One", "P One", "P One"),
    stat_type = c("points", "rebounds", "assists"),
    stat = c("points", "rebounds", "assists"),
    line = c(24.5, 7.5, 6.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    odds_over = c(-110, -110, -110),
    odds_under = c(-110, -110, -110),
    market_prob_over = c(0.5, 0.5, 0.5),
    market_prob_under = c(0.5, 0.5, 0.5),
    blended_prob_over = c(0.54, 0.53, 0.55),
    ev_over = c(0.01, 0.01, 0.01),
    ev_under = c(-0.01, -0.01, -0.01),
    bookmaker = c("draftkings", "draftkings", "draftkings")
  )

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL"),
    results = list(g1 = list(game_id = "g1", prop_probs = props)),
    team_markets_raw = tibble::tibble(),
    team_market_table = tibble::tibble(),
    team_market_health = list(
      domain_disabled = TRUE,
      status = "auth_401_degraded",
      primary_status = 401L,
      reason = "primary_status=401; odds_api=0;espn=0",
      severity = "warning"
    ),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-02-19"),
    schedule_date_used = as.Date("2026-02-19"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 300L, resolved_rows = 240L)
  )

  expect_true(isTRUE(pol$team_market_domain_disabled))
  expect_true(pol$state %in% c("A", "B"))
  expect_false(pol$state == "C")
})
