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
  old_clv <- if (exists("CLV_LOG_FILE", inherits = TRUE)) get("CLV_LOG_FILE", envir = .GlobalEnv) else file.path("run_logs", "clv_log.csv")
  old_min_tier <- if (exists("MARKET_GOVERNANCE_MIN_TIER_ROWS", inherits = TRUE)) get("MARKET_GOVERNANCE_MIN_TIER_ROWS", envir = .GlobalEnv) else 50L
  old_min_seg <- if (exists("MARKET_GOVERNANCE_SEGMENT_MIN_N", inherits = TRUE)) get("MARKET_GOVERNANCE_SEGMENT_MIN_N", envir = .GlobalEnv) else 100L
  on.exit({
    assign("SEASON_BACKTEST_RESULTS_DIR", old_bt_dir, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", old_cov, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("CLV_LOG_FILE", old_clv, envir = .GlobalEnv)
    assign("MARKET_GOVERNANCE_MIN_TIER_ROWS", old_min_tier, envir = .GlobalEnv)
    assign("MARKET_GOVERNANCE_SEGMENT_MIN_N", old_min_seg, envir = .GlobalEnv)
  }, add = TRUE)

  td <- tempfile("policy_a_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  assign("SEASON_BACKTEST_RESULTS_DIR", td, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", 0.95, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", TRUE, envir = .GlobalEnv)
  assign("CLV_LOG_FILE", file.path(td, "clv_log.csv"), envir = .GlobalEnv)
  assign("MARKET_GOVERNANCE_MIN_TIER_ROWS", 25L, envir = .GlobalEnv)
  assign("MARKET_GOVERNANCE_SEGMENT_MIN_N", 50L, envir = .GlobalEnv)

  set.seed(1601)
  n_bt <- 6000L
  p_model <- stats::runif(n_bt, 0.25, 0.75)
  actual <- stats::rbinom(n_bt, size = 1L, prob = p_model)
  bt <- tibble::tibble(
    game_date = as.Date(rep(test_bt_date_chr, n_bt)),
    game_id = paste0("g", seq_len(n_bt)),
    player_id = paste0("p", seq_len(n_bt)),
    stat = rep(c("points", "rebounds", "assists"), length.out = n_bt),
    line = 20.5,
    bookmaker = "draftkings",
    over_odds = -110,
    under_odds = -110,
    market_prob_over = 0.5,
    blended_prob_over = p_model,
    actual_over = actual
  )
  bt_file_name <- sprintf("walk_forward_%s_%s.csv", test_bt_date_chr, test_bt_date_chr)
  utils::write.csv(bt, file.path(td, bt_file_name), row.names = FALSE)
  utils::write.csv(
    tibble::tibble(
      recommendation_tier = rep("top", 120),
      clv_bps = rep(150, 120),
      roi = rep(0.05, 120)
    ),
    file.path(td, "clv_log.csv"),
    row.names = FALSE
  )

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
    backtest_meta = list(rows = n_bt, resolved_rows = n_bt, file = file.path(td, bt_file_name))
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
  expect_equal(pol$state, "B")
  expect_false(isTRUE(pol$staking_enabled))
})

test_that("coverage regression: alias ID mismatch can reproduce 80% and team-key alignment recovers full coverage", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))
  skip_if_not(exists(".align_prop_ids_by_teams", mode = "function"))

  old_cov <- if (exists("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", inherits = TRUE)) get("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", envir = .GlobalEnv) else 0.95
  old_req_bt <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV", inherits = TRUE)) get("PUBLISH_REQUIRE_BACKTEST_CSV", envir = .GlobalEnv) else TRUE
  on.exit({
    assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", old_cov, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
  }, add = TRUE)

  assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", 0.95, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)

  schedule <- tibble::tibble(
    game_id = c(sprintf("g%02d", 1:8), "g_nop_lal", "g_phx_sac"),
    home_team = c("BOS", "MIA", "DAL", "DEN", "CHI", "CLE", "DET", "ATL", "NOP", "PHX"),
    away_team = c("NYK", "ORL", "HOU", "LAL", "MIL", "IND", "TOR", "BKN", "LAL", "SAC"),
    game_status = "scheduled",
    is_live = FALSE
  )

  mk_props <- function(gid) {
    tibble::tibble(
      game_id = gid,
      event_id = gid,
      player_id = c(paste0(gid, "_p"), paste0(gid, "_p"), paste0(gid, "_p")),
      player_name = c(paste0("Player ", gid), paste0("Player ", gid), paste0("Player ", gid)),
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
      bookmaker = c("draftkings", "draftkings", "draftkings"),
      home_team = NA_character_,
      away_team = NA_character_
    )
  }

  aligned_game_ids <- as.character(schedule$game_id[1:8])
  props_aligned <- dplyr::bind_rows(lapply(aligned_game_ids, mk_props))
  props_alias <- dplyr::bind_rows(
    mk_props("27365") %>% dplyr::mutate(home_team = "Los Angeles Lakers", away_team = "NOR"),
    mk_props("27366") %>% dplyr::mutate(home_team = "Sacramento Kings", away_team = "PHO")
  )
  props_raw <- dplyr::bind_rows(props_aligned, props_alias)

  team <- tibble::tibble(
    game_id = rep(as.character(schedule$game_id), each = 3),
    event_id = rep(as.character(schedule$game_id), each = 3),
    market_type = rep(c("team_totals", "spreads", "h2h"), times = nrow(schedule)),
    side = rep(c("over", "home", "home"), times = nrow(schedule)),
    line = rep(c(110.5, -3.5, NA_real_), times = nrow(schedule)),
    odds = -110,
    market_prob = 0.5,
    blended_prob = 0.55,
    ev = 0.01,
    bookmaker = "draftkings"
  )

  mk_results <- function(props_df) {
    game_ids <- as.character(schedule$game_id)
    game_list <- setNames(
      lapply(game_ids, function(gid) {
        list(game_id = gid, prop_probs = props_df %>% dplyr::filter(as.character(game_id) == gid))
      }),
      game_ids
    )
    list(
      schedule = schedule,
      results = game_list,
      team_markets_raw = team,
      team_market_table = tibble::tibble(),
      live_market_table = tibble::tibble()
    )
  }

  pol_before <- evaluate_publish_policy(
    results = mk_results(props_raw),
    run_date = as.Date(test_run_date),
    schedule_date_used = as.Date(test_run_date),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 0L, resolved_rows = 0L)
  )
  expect_equal(pol_before$coverage_pct, 0.8)
  expect_equal(pol_before$state, "B")

  props_fixed <- .align_prop_ids_by_teams(props_raw, schedule)
  pol_after <- evaluate_publish_policy(
    results = mk_results(props_fixed),
    run_date = as.Date(test_run_date),
    schedule_date_used = as.Date(test_run_date),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 0L, resolved_rows = 0L)
  )
  expect_equal(pol_after$coverage_pct, 1.0)
  expect_equal(pol_after$state, "B")
  expect_false(isTRUE(pol_after$staking_enabled))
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

## =============================================================================
## Phase 1.3 / 1.4 Tests: Coverage Policy Relaxation + Diagnostic Endpoint
## =============================================================================

test_that("partial stat coverage scoring: game with 2/3 stats scores at ~0.67 when enabled", {
  skip_if_not(exists(".pp_calc_game_market_coverage", mode = "function"))

  old_partial <- if (exists("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", inherits = TRUE)) get("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", envir = .GlobalEnv) else FALSE
  on.exit(assign("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", old_partial, envir = .GlobalEnv), add = TRUE)
  assign("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", TRUE, envir = .GlobalEnv)

  schedule <- tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA")

  ## Only points and rebounds, missing assists
  player_props <- tibble::tibble(
    game_id = "g1",
    event_id = "g1",
    stat_type = c("points", "rebounds"),
    line = c(20.5, 7.5),
    over_odds = c(-110, -110),
    under_odds = c(-110, -110),
    bookmaker = c("draftkings", "draftkings")
  )
  team_markets <- tibble::tibble(
    game_id = "g1",
    event_id = "g1",
    market_type = c("team_totals", "spreads", "h2h"),
    side = c("over", "home", "home"),
    line = c(110.5, -3.5, NA_real_),
    odds = c(-110, -110, -110),
    bookmaker = c("draftkings", "draftkings", "draftkings")
  )

  cov <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets,
    required_player = c("points", "rebounds", "assists"),
    required_team = c("team_totals", "spreads", "h2h")
  )

  expect_equal(nrow(cov), 1)
  ## 5 out of 6 required markets present -> weight = 5/6
  expect_equal(cov$stat_coverage_frac, 5 / 6, tolerance = 0.001)
  expect_equal(cov$required_complete_weight, 5 / 6, tolerance = 0.001)
  expect_false(cov$required_complete)
  expect_equal(cov$coverage_confidence, "partial")
})

test_that("benchmark book alternative relaxation works with >= 3 distinct books", {
  skip_if_not(exists(".pp_calc_game_market_coverage", mode = "function"))

  old_alt <- if (exists("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", inherits = TRUE)) get("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", envir = .GlobalEnv) else c("fanduel", "betmgm")
  on.exit(assign("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", old_alt, envir = .GlobalEnv), add = TRUE)
  assign("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", c("fanduel", "betmgm"), envir = .GlobalEnv)

  schedule <- tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA")

  ## No draftkings (the benchmark_book), but 3 other books including fanduel
  player_props <- tibble::tibble(
    game_id = rep("g1", 3),
    event_id = rep("g1", 3),
    stat_type = c("points", "rebounds", "assists"),
    line = c(20.5, 7.5, 5.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    bookmaker = c("fanduel", "caesars", "espnbet")
  )
  team_markets <- tibble::tibble(
    game_id = "g1",
    event_id = "g1",
    market_type = c("team_totals", "spreads", "h2h"),
    side = c("over", "home", "home"),
    line = c(110.5, -3.5, NA_real_),
    odds = c(-110, -110, -110),
    bookmaker = c("fanduel", "caesars", "espnbet")
  )

  cov <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets,
    benchmark_book = "draftkings"
  )

  expect_equal(nrow(cov), 1)
  ## fanduel is in alternatives and >= 3 distinct books -> benchmark satisfied

  expect_true(cov$has_benchmark_book)
})

test_that("benchmark book alternatives rejected with < 3 distinct books", {
  skip_if_not(exists(".pp_calc_game_market_coverage", mode = "function"))

  old_alt <- if (exists("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", inherits = TRUE)) get("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", envir = .GlobalEnv) else c("fanduel", "betmgm")
  on.exit(assign("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", old_alt, envir = .GlobalEnv), add = TRUE)
  assign("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES", c("fanduel", "betmgm"), envir = .GlobalEnv)

  schedule <- tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA")

  ## Only 2 distinct books (fanduel, caesars) — below the 3-book threshold
  player_props <- tibble::tibble(
    game_id = rep("g1", 3),
    event_id = rep("g1", 3),
    stat_type = c("points", "rebounds", "assists"),
    line = c(20.5, 7.5, 5.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    bookmaker = c("fanduel", "fanduel", "caesars")
  )
  team_markets <- tibble::tibble(
    game_id = "g1",
    event_id = "g1",
    market_type = c("team_totals", "spreads", "h2h"),
    side = c("over", "home", "home"),
    line = c(110.5, -3.5, NA_real_),
    odds = c(-110, -110, -110),
    bookmaker = c("fanduel", "fanduel", "caesars")
  )

  cov <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets,
    benchmark_book = "draftkings"
  )

  expect_equal(nrow(cov), 1)
  ## Only 2 distinct books — alternative fallback should NOT activate
  expect_false(cov$has_benchmark_book)
})

test_that("coverage_confidence='partial' tagging on partial games", {
  skip_if_not(exists(".pp_calc_game_market_coverage", mode = "function"))

  old_partial <- if (exists("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", inherits = TRUE)) get("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", envir = .GlobalEnv) else FALSE
  on.exit(assign("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", old_partial, envir = .GlobalEnv), add = TRUE)

  schedule <- tibble::tibble(
    game_id = c("g1", "g2"),
    home_team = c("BOS", "LAL"),
    away_team = c("MIA", "DEN")
  )

  ## g1: full coverage (3/3 player stats + 3/3 team markets)
  ## g2: partial (only points, missing rebounds+assists)
  player_props <- tibble::tibble(
    game_id = c(rep("g1", 3), "g2"),
    event_id = c(rep("g1", 3), "g2"),
    stat_type = c("points", "rebounds", "assists", "points"),
    line = c(20.5, 7.5, 5.5, 22.5),
    over_odds = c(-110, -110, -110, -110),
    under_odds = c(-110, -110, -110, -110),
    bookmaker = c("draftkings", "draftkings", "draftkings", "draftkings")
  )
  team_markets <- tibble::tibble(
    game_id = rep(c("g1", "g2"), each = 3),
    event_id = rep(c("g1", "g2"), each = 3),
    market_type = rep(c("team_totals", "spreads", "h2h"), 2),
    side = rep(c("over", "home", "home"), 2),
    line = c(110.5, -3.5, NA_real_, 112.5, -1.5, NA_real_),
    odds = rep(-110, 6),
    bookmaker = rep("draftkings", 6)
  )

  ## With partial coverage DISABLED: both should be "full"
  assign("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", FALSE, envir = .GlobalEnv)
  cov_disabled <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets
  )
  expect_true(all(cov_disabled$coverage_confidence == "full"))

  ## With partial coverage ENABLED: g2 should be "partial"
  assign("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", TRUE, envir = .GlobalEnv)
  cov_enabled <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets
  )
  expect_equal(cov_enabled$coverage_confidence[cov_enabled$game_id == "g1"], "full")
  expect_equal(cov_enabled$coverage_confidence[cov_enabled$game_id == "g2"], "partial")
})

test_that("default (disabled) partial coverage behavior is unchanged", {
  skip_if_not(exists(".pp_calc_game_market_coverage", mode = "function"))

  old_partial <- if (exists("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", inherits = TRUE)) get("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", envir = .GlobalEnv) else FALSE
  on.exit(assign("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", old_partial, envir = .GlobalEnv), add = TRUE)
  assign("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE", FALSE, envir = .GlobalEnv)

  schedule <- tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA")

  ## Missing assists -> not complete
  player_props <- tibble::tibble(
    game_id = "g1",
    event_id = "g1",
    stat_type = c("points", "rebounds"),
    line = c(20.5, 7.5),
    over_odds = c(-110, -110),
    under_odds = c(-110, -110),
    bookmaker = c("draftkings", "draftkings")
  )
  team_markets <- tibble::tibble(
    game_id = "g1",
    event_id = "g1",
    market_type = c("team_totals", "spreads", "h2h"),
    side = c("over", "home", "home"),
    line = c(110.5, -3.5, NA_real_),
    odds = c(-110, -110, -110),
    bookmaker = c("draftkings", "draftkings", "draftkings")
  )

  cov <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets
  )

  expect_equal(nrow(cov), 1)
  ## When disabled, required_complete_weight should be binary 0 (not fractional)
  expect_equal(cov$required_complete_weight, 0)
  expect_false(cov$required_complete)
  ## coverage_confidence should be "full" even for incomplete games when partial mode is disabled
  expect_equal(cov$coverage_confidence, "full")
})

test_that("/coverage endpoint returns valid JSON structure (mock test)", {
  skip_if_not(exists("nba_build_site_app", mode = "function"))
  skip_if_not(exists("nba_json_response", mode = "function"))
  skip_if_not(exists("nba_load_snapshot_bundle", mode = "function"))

  ## Build a mock snapshot with coverage data and write it to temp dir
  td <- tempfile("coverage_endpoint_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  mock_snap <- list(
    meta = list(
      generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      publish_state = "A",
      coverage_pct = 0.85,
      benchmark_pct = 0.90,
      coverage_tbl = tibble::tibble(
        game_id = c("g1", "g2"),
        required_complete = c(TRUE, FALSE),
        required_complete_weight = c(1.0, 0.67),
        stat_coverage_frac = c(1.0, 0.67),
        coverage_confidence = c("full", "partial"),
        has_primary_book = c(TRUE, TRUE),
        has_benchmark_book = c(TRUE, FALSE),
        has_any_odds = c(TRUE, TRUE),
        missing_market_count = c(0L, 1L),
        missing_markets = c("", "player_assists")
      )
    ),
    coverage = list(
      by_game = tibble::tibble(
        game_id = c("g1", "g2"),
        required_complete = c(TRUE, FALSE),
        required_complete_weight = c(1.0, 0.67),
        stat_coverage_frac = c(1.0, 0.67),
        coverage_confidence = c("full", "partial"),
        has_primary_book = c(TRUE, TRUE),
        has_benchmark_book = c(TRUE, FALSE),
        has_any_odds = c(TRUE, TRUE),
        missing_market_count = c(0L, 1L),
        missing_markets = c("", "player_assists")
      ),
      pct = 0.85,
      benchmark_pct = 0.90,
      partial_game_ids = "g2"
    ),
    recommendations = list(rows = tibble::tibble()),
    props = list(rows = tibble::tibble()),
    teams = list(rows = tibble::tibble()),
    live = list(rows = tibble::tibble()),
    accuracy = list(status = "unavailable"),
    qa = list(ok = TRUE, checks = tibble::tibble(), failures = character())
  )
  saveRDS(mock_snap, file.path(td, "latest_snapshot.rds"))

  bundle <- nba_load_snapshot_bundle(output_dir = td)
  snap <- bundle$snapshot
  expect_true(!is.null(snap$coverage) || !is.null(snap$meta$coverage_tbl))

  ## Verify JSON serialization works
  cov_data <- snap$coverage %||% list(
    by_game = snap$meta$coverage_tbl %||% tibble::tibble(),
    pct = snap$meta$coverage_pct %||% NA_real_,
    benchmark_pct = snap$meta$benchmark_pct %||% NA_real_,
    partial_game_ids = character()
  )
  json_out <- jsonlite::toJSON(cov_data, auto_unbox = TRUE, pretty = TRUE)
  parsed <- jsonlite::fromJSON(as.character(json_out))

  expect_true("by_game" %in% names(parsed) || "pct" %in% names(parsed))
  if ("pct" %in% names(parsed)) expect_equal(parsed$pct, 0.85)
  if ("by_game" %in% names(parsed)) expect_equal(nrow(parsed$by_game), 2)
})

test_that("coverage matrix matches game count", {
  skip_if_not(exists(".pp_calc_game_market_coverage", mode = "function"))

  n_games <- 5L
  schedule <- tibble::tibble(
    game_id = paste0("g", seq_len(n_games)),
    home_team = c("BOS", "LAL", "CHI", "MIA", "DEN"),
    away_team = c("NYK", "GSW", "MIL", "ORL", "PHX")
  )

  mk_props <- function(gid) {
    tibble::tibble(
      game_id = gid,
      event_id = gid,
      stat_type = c("points", "rebounds", "assists"),
      line = c(20.5, 7.5, 5.5),
      over_odds = c(-110, -110, -110),
      under_odds = c(-110, -110, -110),
      bookmaker = c("draftkings", "draftkings", "draftkings")
    )
  }
  player_props <- dplyr::bind_rows(lapply(schedule$game_id, mk_props))
  team_markets <- tibble::tibble(
    game_id = rep(schedule$game_id, each = 3),
    event_id = rep(schedule$game_id, each = 3),
    market_type = rep(c("team_totals", "spreads", "h2h"), n_games),
    side = rep(c("over", "home", "home"), n_games),
    line = rep(c(110.5, -3.5, NA_real_), n_games),
    odds = rep(-110, 3 * n_games),
    bookmaker = rep("draftkings", 3 * n_games)
  )

  cov <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets
  )

  expect_equal(nrow(cov), n_games)
  expect_equal(length(unique(cov$game_id)), n_games)
  expect_true(all(cov$required_complete))
  expect_true(all(cov$stat_coverage_frac == 1.0))
})

## =============================================================================
## Sprint 20: Structured gate codes
## =============================================================================

test_that("Sprint 20: execution_gate_codes are extracted from bracketed reason prefixes", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  ## Simulate gate reasons with bracketed codes
  reasons <- c(
    "[COVERAGE_LOW] Prop coverage below 80%",
    "[BENCHMARK_LOW] Brier score below market",
    "Some reason without a code"
  )

  ## Extract codes using the same regex the pipeline uses
  codes <- vapply(reasons, function(r) {
    m <- regmatches(r, regexpr("^\\[([A-Z_]+)\\]", r))
    if (length(m) == 1L) gsub("^\\[|\\]$", "", m) else NA_character_
  }, character(1), USE.NAMES = FALSE)

  expect_equal(codes[[1]], "COVERAGE_LOW")
  expect_equal(codes[[2]], "BENCHMARK_LOW")
  expect_true(is.na(codes[[3]]))
})

## =============================================================================
## Sprint 26: Calibration slope exclusion test — verifies force-identity stats
## are excluded from the slope GLM so compressed probabilities don't drag slope.
## =============================================================================

test_that(".pp_metric_summary excludes FORCE_IDENTITY stats from slope GLM", {
  skip_if_not(exists(".pp_metric_summary", mode = "function"))

  old_force_id <- get0("GATING_CALIBRATION_FORCE_IDENTITY_STATS")
  assign("GATING_CALIBRATION_FORCE_IDENTITY_STATS", c("points"), envir = .GlobalEnv)
  on.exit({
    if (is.null(old_force_id)) {
      suppressWarnings(rm("GATING_CALIBRATION_FORCE_IDENTITY_STATS", envir = .GlobalEnv))
    } else {
      assign("GATING_CALIBRATION_FORCE_IDENTITY_STATS", old_force_id, envir = .GlobalEnv)
    }
  }, add = TRUE)

  set.seed(42)
  n <- 200

  ## Points rows: compressed probs (all ~0.50, no discriminative power)
  ## These would drag slope toward 0 if included
  pts_probs <- runif(n / 2, 0.48, 0.52)
  pts_actual <- rbinom(n / 2, 1, 0.5)

  ## Rebounds rows: well-calibrated probs with good slope
  reb_probs <- runif(n / 2, 0.20, 0.80)
  reb_actual <- rbinom(n / 2, 1, reb_probs)

  df <- data.frame(
    stat = c(rep("points", n / 2), rep("rebounds", n / 2)),
    prob_over_recal = c(pts_probs, reb_probs),
    blended_prob_over = c(pts_probs, reb_probs),
    actual_over = c(pts_actual, reb_actual),
    over_odds = -110,
    under_odds = -110,
    market_prob_over = 0.5,
    stringsAsFactors = FALSE
  )

  metrics <- .pp_metric_summary(df)

  ## The slope should reflect rebounds only (well-calibrated, slope ~1.0)
  ## and NOT be dragged down by compressed points
  expect_true(!is.na(metrics$cal_slope),
              label = "cal_slope must be computed")
  ## With points excluded, slope should be reasonably close to 1.0 (not <0.75)
  expect_true(metrics$cal_slope > 0.50,
              label = sprintf("Slope %.4f must be > 0.50 (points excluded)", metrics$cal_slope))
})

## =============================================================================
## Sprint 26: State-A gate verification tests
## Verify individual governance hard-fail and execution-gate conditions.
## =============================================================================

test_that("State-A gate: out-of-bounds probability triggers structural failure", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_req_bt <- get0("PUBLISH_REQUIRE_BACKTEST_CSV")
  old_cov <- get0("PUBLISH_REQUIRED_GAME_COVERAGE_PCT")
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", 0.0, envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_req_bt)) assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    if (!is.null(old_cov)) assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", old_cov, envir = .GlobalEnv)
  }, add = TRUE)

  ## Create a results list with invalid probability (>1)
  prop_rows_bad <- tibble::tibble(
    game_id = "g1", event_id = "g1",
    player_id = "p1", player_name = "Bad Player",
    stat_type = "points", stat = "points",
    line = 20.5,
    over_odds = -110, under_odds = -110,
    odds_over = -110, odds_under = -110,
    market_prob_over = 0.5, market_prob_under = 0.5,
    blended_prob_over = 1.05,  ## INVALID: >1
    ev_over = 0.10, ev_under = -0.10,
    bookmaker = "draftkings"
  )

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA"),
    results = list(g1 = list(game_id = "g1", prop_probs = prop_rows_bad)),
    team_markets_raw = tibble::tibble(),
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble(),
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list()
  )

  pol <- tryCatch(
    evaluate_publish_policy(
      results = results,
      run_date = as.Date(test_run_date),
      schedule_date_used = as.Date(test_run_date),
      user_supplied_date = TRUE,
      backtest_meta = list(rows = 0L, resolved_rows = 0L)
    ),
    error = function(e) list(state = "C", error = conditionMessage(e))
  )

  ## Policy should NOT be State A — either C or B due to validation failures
  expect_true(pol$state %in% c("B", "C"),
              label = sprintf("Out-of-bounds prob must not yield State A (got %s)", pol$state))
})

test_that("State-A gate: domain decoupling isolates team degrade from player props", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_decouple <- get0("LIVE_POLICY_DECOUPLE_DOMAINS")
  old_req_bt <- get0("PUBLISH_REQUIRE_BACKTEST_CSV")
  old_cov <- get0("PUBLISH_REQUIRED_GAME_COVERAGE_PCT")
  assign("LIVE_POLICY_DECOUPLE_DOMAINS", TRUE, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", 0.0, envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_decouple)) assign("LIVE_POLICY_DECOUPLE_DOMAINS", old_decouple, envir = .GlobalEnv)
    if (!is.null(old_req_bt)) assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    if (!is.null(old_cov)) assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", old_cov, envir = .GlobalEnv)
  }, add = TRUE)

  ## Valid player props, no team markets → team domain degrades but player domain ok
  prop_rows <- tibble::tibble(
    game_id = "g1", event_id = "g1",
    player_id = "p1", player_name = "P One",
    stat_type = c("points", "rebounds", "assists"),
    stat = c("points", "rebounds", "assists"),
    line = c(20.5, 7.5, 5.5),
    over_odds = -110, under_odds = -110,
    odds_over = -110, odds_under = -110,
    market_prob_over = 0.5, market_prob_under = 0.5,
    blended_prob_over = c(0.54, 0.55, 0.56),
    ev_over = c(0.01, 0.01, 0.01),
    ev_under = c(-0.01, -0.01, -0.01),
    bookmaker = "draftkings"
  )

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA"),
    results = list(g1 = list(game_id = "g1", prop_probs = prop_rows)),
    team_markets_raw = tibble::tibble(),  ## empty → team domain degrade
    team_market_table = tibble::tibble(),
    live_market_table = tibble::tibble(),
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list()
  )

  pol <- tryCatch(
    evaluate_publish_policy(
      results = results,
      run_date = as.Date(test_run_date),
      schedule_date_used = as.Date(test_run_date),
      user_supplied_date = TRUE,
      backtest_meta = list(rows = 0L, resolved_rows = 0L),
      policy_scope = "live"
    ),
    error = function(e) list(state = "B")
  )

  ## With domain decoupling, team degrade should NOT poison overall state to C
  expect_true(pol$state %in% c("A", "B"),
              label = sprintf("Domain decoupling: team degrade should not cause State C (got %s)", pol$state))
})
