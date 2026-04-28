library(testthat)

test_that("live publish policy decouples player/team execution domains", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_req_bt <- get0("PUBLISH_REQUIRE_BACKTEST_CSV", ifnotfound = TRUE, inherits = TRUE)
  old_cov <- get0("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", ifnotfound = 0.95, inherits = TRUE)
  old_live_decouple <- get0("LIVE_POLICY_DECOUPLE_DOMAINS", ifnotfound = TRUE, inherits = TRUE)
  on.exit({
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", old_cov, envir = .GlobalEnv)
    assign("LIVE_POLICY_DECOUPLE_DOMAINS", old_live_decouple, envir = .GlobalEnv)
  }, add = TRUE)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)
  assign("PUBLISH_REQUIRED_GAME_COVERAGE_PCT", 0, envir = .GlobalEnv)
  assign("LIVE_POLICY_DECOUPLE_DOMAINS", TRUE, envir = .GlobalEnv)

  props <- tibble::tibble(
    game_id = c("g1", "g1", "g1"),
    event_id = c("g1", "g1", "g1"),
    player_id = c("p1", "p1", "p1"),
    player_name = c("Player", "Player", "Player"),
    stat_type = c("points", "rebounds", "assists"),
    line = c(20.5, 7.5, 5.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    market_prob_over = c(0.5, 0.5, 0.5),
    market_prob_under = c(0.5, 0.5, 0.5),
    ev_over = c(0.01, 0.01, 0.01),
    ev_under = c(-0.01, -0.01, -0.01),
    bookmaker = "draftkings"
  )
  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL"),
    results = list(g1 = list(game_id = "g1", home_team = "BOS", away_team = "LAL", prop_probs = props)),
    team_markets_raw = tibble::tibble(),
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
    run_date = as.Date("2026-03-05"),
    schedule_date_used = as.Date("2026-03-05"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 0L, resolved_rows = 0L, resolved_non_push = 0L, resolved_span_days = 0L),
    policy_scope = "live"
  )

  expect_equal(as.character(pol$state), "B")
  expect_false(isTRUE(pol$execution_enabled))
  expect_false(isTRUE(pol$execution_enabled_player_props))
  expect_false(isTRUE(pol$execution_enabled_team_markets))
  ds <- pol$domain_states
  expect_equal(as.character(ds$player_props), "B")
  expect_equal(as.character(ds$team_markets), "B")
  expect_equal(as.character(ds$overall), "B")
  expect_gt(length(as.character(pol$execution_gate_reasons %||% character())), 0)
})

test_that("live publish policy returns State B when no domain is executable", {
  skip_if_not(exists("evaluate_publish_policy", mode = "function"))

  old_req_bt <- get0("PUBLISH_REQUIRE_BACKTEST_CSV", ifnotfound = TRUE, inherits = TRUE)
  old_live_decouple <- get0("LIVE_POLICY_DECOUPLE_DOMAINS", ifnotfound = TRUE, inherits = TRUE)
  on.exit({
    assign("PUBLISH_REQUIRE_BACKTEST_CSV", old_req_bt, envir = .GlobalEnv)
    assign("LIVE_POLICY_DECOUPLE_DOMAINS", old_live_decouple, envir = .GlobalEnv)
  }, add = TRUE)
  assign("PUBLISH_REQUIRE_BACKTEST_CSV", FALSE, envir = .GlobalEnv)
  assign("LIVE_POLICY_DECOUPLE_DOMAINS", TRUE, envir = .GlobalEnv)

  results <- list(
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL"),
    results = list(),
    team_markets_raw = tibble::tibble(
      game_id = c("g1", "g1"),
      event_id = c("g1", "g1"),
      market_type = c("spreads", "totals"),
      side = c("home", "over"),
      line = c(-3.5, 220.5),
      odds = c(-110, -110),
      bookmaker = c("draftkings", "draftkings"),
      ev = c(0.01, 0.01)
    ),
    team_market_health = list(domain_disabled = TRUE, status = "auth_401_degraded", primary_status = 401L),
    live_market_table = tibble::tibble()
  )

  pol <- evaluate_publish_policy(
    results = results,
    run_date = as.Date("2026-03-05"),
    schedule_date_used = as.Date("2026-03-05"),
    user_supplied_date = TRUE,
    backtest_meta = list(rows = 0L, resolved_rows = 0L),
    policy_scope = "live"
  )

  expect_equal(as.character(pol$state), "B")
  expect_false(isTRUE(pol$execution_enabled))
  expect_false(isTRUE(pol$execution_enabled_player_props))
  expect_false(isTRUE(pol$execution_enabled_team_markets))
})
