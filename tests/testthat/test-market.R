context("NBAmarket functions")

library(testthat)

## =============================================================================
## shrink_probability_toward_market tests
## =============================================================================

test_that("shrink_probability_toward_market computes correct blend", {
  model_prob <- c(0.6, 0.3, 0.8)
  market_prob <- c(0.5, 0.4, 0.7)
  shrinkage <- 0.6
  blended <- shrink_probability_toward_market(model_prob, market_prob, shrinkage)
  expect_equal(blended, clamp_probability((1 - shrinkage) * model_prob + shrinkage * market_prob))
})

test_that("shrink_probability_toward_market with shrinkage=0 returns model prob", {
  model_prob <- 0.7
  market_prob <- 0.5
  blended <- shrink_probability_toward_market(model_prob, market_prob, shrinkage = 0)
  expect_equal(blended, clamp_probability(model_prob))
})

test_that("shrink_probability_toward_market with shrinkage=1 returns market prob", {
  model_prob <- 0.7
  market_prob <- 0.5
  blended <- shrink_probability_toward_market(model_prob, market_prob, shrinkage = 1)
  expect_equal(blended, clamp_probability(market_prob))
})

test_that("shrink_probability_toward_market clamps extremes", {
  blended <- shrink_probability_toward_market(0.0, 0.0, 0.5)
  expect_true(blended > 0)
  blended2 <- shrink_probability_toward_market(1.0, 1.0, 0.5)
  expect_true(blended2 < 1)
})

## =============================================================================
## EV and staking tests
## =============================================================================

test_that("expected_value_units returns expected sign", {
  # +150 odds (2.5 decimal), prob 0.5 => EV positive
  ev1 <- expected_value_units(0.5, 150)
  expect_true(ev1 > 0)
  # -110 odds (1.91 decimal), prob 0.5 => EV ~zero
  ev2 <- expected_value_units(0.5, -110)
  expect_true(abs(ev2) < 0.05)
  # -200 odds, prob 0.3 => EV negative
  ev3 <- expected_value_units(0.3, -200)
  expect_true(ev3 < 0)
})

test_that("expected_value_units handles NA odds", {
  ev <- expected_value_units(0.5, NA)
  expect_true(is.na(ev))
})

test_that("classify_edge_magnitude returns correct categories", {
  edges <- c(-0.01, 0.02, 0.07, 0.12, 0.20)
  classes <- classify_edge_magnitude(edges)
  expect_equal(classes, c("negative", "realistic", "optimistic", "suspicious", "implausible"))
})

test_that("classify_edge_magnitude handles NA", {
  classes <- classify_edge_magnitude(c(NA, 0.03))
  expect_true(is.na(classes[1]))
  expect_equal(classes[2], "realistic")
})

test_that("conservative_kelly_stake caps stakes appropriately", {
  prob <- c(0.6, 0.55)
  odds <- c(100, -110)
  stakes <- conservative_kelly_stake(prob, odds, kelly_fraction = 0.125,
                                     max_edge = 0.10, max_stake = 0.02)
  expect_true(all(stakes <= 0.02 | is.na(stakes)))
})

test_that("conservative_kelly_stake returns NA for negative EV", {
  # prob 0.3 at -200 odds => negative EV => no stake
  stake <- conservative_kelly_stake(0.3, -200)
  expect_true(is.na(stake))
})

## =============================================================================
## Brier score and log-loss tests
## =============================================================================

test_that("brier_score computes correctly for perfect predictions", {
  pred <- c(1, 0, 1, 0)
  actual <- c(1, 0, 1, 0)
  bs <- brier_score(pred, actual)
  expect_true(bs < 0.001)  # Near 0 for near-perfect (clamped away from 0/1)
})

test_that("brier_score computes correctly for worst predictions", {
  pred <- c(0, 1, 0, 1)
  actual <- c(1, 0, 1, 0)
  bs <- brier_score(pred, actual)
  expect_true(bs > 0.9)  # Near 1 for worst case
})

test_that("log_loss is lower for better predictions", {
  good_pred <- c(0.9, 0.1, 0.8)
  bad_pred  <- c(0.5, 0.5, 0.5)
  actual    <- c(1, 0, 1)
  expect_true(log_loss(good_pred, actual) < log_loss(bad_pred, actual))
})

## =============================================================================
## Double-shrinkage regression test (NBA-008)
## =============================================================================

test_that("build_player_prop_table does NOT re-apply shrinkage", {
  ## Create a prop_probs data frame as would come from simulate_game_nb()
  prop_probs <- data.frame(
    player_id = c("p1", "p2"),
    player_name = c("Player A", "Player B"),
    stat = c("points", "rebounds"),
    line = c(20.5, 8.5),
    prob_over = c(0.55, 0.60),
    prob_over_cal = c(0.54, 0.59),
    market_prob_over = c(0.50, 0.52),
    blended_prob_over = c(0.52, 0.55),
    ev_over = c(0.03, 0.04),
    edge_over_class = c("realistic", "realistic"),
    stake_over = c(0.005, 0.006),
    prob_under = c(0.45, 0.40),
    market_prob_under = c(0.50, 0.48),
    blended_prob_under = c(0.48, 0.45),
    ev_under = c(-0.02, -0.03),
    edge_under_class = c("negative", "negative"),
    stake_under = c(NA_real_, NA_real_),
    over_odds = c(-110, -115),
    under_odds = c(-110, -105),
    stringsAsFactors = FALSE
  )

  result <- build_player_prop_table(prop_probs)

  ## The blended_prob_over should pass through UNCHANGED
  ## (no re-application of shrinkage)
  expect_equal(result$blended_prob_over, prop_probs$blended_prob_over)
  expect_equal(result$blended_prob_under, prop_probs$blended_prob_under)
  expect_equal(result$ev_over, prop_probs$ev_over)
  expect_equal(result$ev_under, prop_probs$ev_under)
})

test_that("build_player_prop_table returns empty tibble for empty input", {
  result <- build_player_prop_table(data.frame())
  expect_equal(nrow(result), 0)
})

test_that("build_player_prop_table returns empty tibble for NULL input", {
  result <- build_player_prop_table(NULL)
  expect_equal(nrow(result), 0)
})

test_that("build_player_prop_table selects only available columns", {
  ## Minimal prop_probs (some display columns missing)
  prop_probs <- data.frame(
    player_id = "p1",
    player_name = "Player A",
    stat_type = "points",
    line = 20.5,
    prob_over = 0.55,
    stringsAsFactors = FALSE
  )
  result <- build_player_prop_table(prop_probs)
  expect_true("player_id" %in% names(result))
  expect_true("stat_type" %in% names(result))
  ## Columns not in input should not appear
  expect_false("ev_over" %in% names(result))
})

## =============================================================================
## Devig tests
## =============================================================================

test_that("devig_american_odds produces fair probabilities summing to 1", {
  dv <- devig_american_odds(-110, -110)
  expect_equal(dv$over + dv$under, 1.0, tolerance = 1e-9)
  expect_equal(dv$over, 0.5, tolerance = 1e-9)
})

test_that("devig_american_odds handles lopsided odds", {
  dv <- devig_american_odds(-200, 170)
  expect_equal(dv$over + dv$under, 1.0, tolerance = 1e-9)
  expect_true(dv$over > 0.5)  # Favorite side
})

test_that("devig_american_odds handles NA input", {
  dv <- devig_american_odds(NA, -110)
  expect_true(is.na(dv$over))
  expect_true(is.na(dv$under))
})

## =============================================================================
## evaluate_prop_predictions tests
## =============================================================================

test_that("evaluate_prop_predictions returns all expected metrics", {
  df <- data.frame(
    pred = c(0.6, 0.4, 0.7, 0.3),
    market = c(0.55, 0.45, 0.65, 0.35),
    actual = c(1, 0, 1, 0)
  )
  result <- evaluate_prop_predictions(df)
  expected_names <- c("brier_model", "brier_market", "brier_blended",
                      "logloss_model", "logloss_market", "logloss_blended")
  expect_true(all(expected_names %in% names(result)))
  ## All metrics should be numeric and non-negative
  for (nm in expected_names) {
    expect_true(is.numeric(result[[nm]]))
    expect_true(result[[nm]] >= 0)
  }
})

test_that("evaluate_prop_predictions errors on missing columns", {
  df <- data.frame(pred = 0.5, actual = 1)
  expect_error(evaluate_prop_predictions(df), "market")
})

## =============================================================================
## Recommendation freshness guard tests
## =============================================================================

test_that("pregame recommendations exclude stale/over-age rows when freshness guard is enabled", {
  old_guard <- if (exists("RECOMMENDATION_REQUIRE_FRESH_LINES", inherits = TRUE)) get("RECOMMENDATION_REQUIRE_FRESH_LINES", envir = .GlobalEnv) else TRUE
  old_max_age <- if (exists("RECOMMENDATION_MAX_AGE_MINUTES", inherits = TRUE)) get("RECOMMENDATION_MAX_AGE_MINUTES", envir = .GlobalEnv) else 15
  old_missing_stale <- if (exists("PROP_MISSING_TIMESTAMP_FORCE_STALE", inherits = TRUE)) get("PROP_MISSING_TIMESTAMP_FORCE_STALE", envir = .GlobalEnv) else TRUE
  on.exit({
    assign("RECOMMENDATION_REQUIRE_FRESH_LINES", old_guard, envir = .GlobalEnv)
    assign("RECOMMENDATION_MAX_AGE_MINUTES", old_max_age, envir = .GlobalEnv)
    assign("PROP_MISSING_TIMESTAMP_FORCE_STALE", old_missing_stale, envir = .GlobalEnv)
  }, add = TRUE)

  assign("RECOMMENDATION_REQUIRE_FRESH_LINES", TRUE, envir = .GlobalEnv)
  assign("RECOMMENDATION_MAX_AGE_MINUTES", 15, envir = .GlobalEnv)
  assign("PROP_MISSING_TIMESTAMP_FORCE_STALE", TRUE, envir = .GlobalEnv)

  ref_time <- as.POSIXct("2026-02-28 20:00:00", tz = "UTC")
  player_tbl <- tibble::tibble(
    game_id = c("g1", "g2", "g3"),
    stat_type = c("points", "points", "points"),
    line = c(20.5, 19.5, 18.5),
    player_name = c("Fresh Player", "Old Player", "Flagged Stale"),
    odds_over = c(-110, -110, -110),
    odds_under = c(-110, -110, -110),
    market_prob_over = c(0.50, 0.50, 0.50),
    market_prob_under = c(0.50, 0.50, 0.50),
    prob_over_recal = c(0.56, 0.56, 0.56),
    prob_under_recal = c(0.44, 0.44, 0.44),
    ev_over = c(0.04, 0.04, 0.04),
    ev_under = c(-0.02, -0.02, -0.02),
    stake_units_over = c(0.01, 0.01, 0.01),
    stake_units_under = c(NA_real_, NA_real_, NA_real_),
    stake_usd_over = c(1, 1, 1),
    stake_usd_under = c(NA_real_, NA_real_, NA_real_),
    bookmaker = c("draftkings", "draftkings", "draftkings"),
    last_update_utc = c("2026-02-28T19:55:00Z", "2026-02-28T19:30:00Z", "2026-02-28T19:59:00Z"),
    is_stale = c(FALSE, FALSE, TRUE)
  )

  out <- .build_recommendation_table(
    player_table = player_tbl,
    team_table = tibble::tibble(),
    live_table = tibble::tibble(),
    execution_enabled = TRUE,
    staking_enabled = TRUE,
    disabled_markets = tibble::tibble(game_id = character(), market_key = character()),
    ref_time = ref_time
  )

  expect_equal(nrow(out), 1L)
  expect_true(any(grepl("Fresh Player", out$selection, fixed = TRUE)))
  expect_false(any(grepl("Old Player", out$selection, fixed = TRUE)))
  expect_false(any(grepl("Flagged Stale", out$selection, fixed = TRUE)))
})

test_that("recommendation freshness guard can be disabled and does not filter live scope", {
  old_guard <- if (exists("RECOMMENDATION_REQUIRE_FRESH_LINES", inherits = TRUE)) get("RECOMMENDATION_REQUIRE_FRESH_LINES", envir = .GlobalEnv) else TRUE
  old_max_age <- if (exists("RECOMMENDATION_MAX_AGE_MINUTES", inherits = TRUE)) get("RECOMMENDATION_MAX_AGE_MINUTES", envir = .GlobalEnv) else 15
  on.exit({
    assign("RECOMMENDATION_REQUIRE_FRESH_LINES", old_guard, envir = .GlobalEnv)
    assign("RECOMMENDATION_MAX_AGE_MINUTES", old_max_age, envir = .GlobalEnv)
  }, add = TRUE)

  ref_time <- as.POSIXct("2026-02-28 20:00:00", tz = "UTC")
  player_tbl <- tibble::tibble(
    game_id = "g1",
    stat_type = "assists",
    line = 6.5,
    player_name = "Old Player",
    odds_over = -110,
    odds_under = -110,
    market_prob_over = 0.5,
    market_prob_under = 0.5,
    prob_over_recal = 0.57,
    prob_under_recal = 0.43,
    ev_over = 0.05,
    ev_under = -0.03,
    stake_units_over = 0.01,
    stake_units_under = NA_real_,
    stake_usd_over = 1,
    stake_usd_under = NA_real_,
    bookmaker = "draftkings",
    last_update_utc = "2026-02-28T19:30:00Z",
    is_stale = FALSE
  )
  live_tbl <- tibble::tibble(
    game_id = "live1",
    market_type = "player_points_live",
    side = "over",
    line = 22.5,
    odds = -110,
    market_prob = 0.5,
    blended_prob = 0.6,
    ev = 0.03,
    edge = 0.10,
    stake_units = 0.01,
    stake_usd = 1,
    selection = "Live Player POINTS Over 22.5",
    bookmaker = "draftkings",
    last_update_utc = "2026-02-28T18:00:00Z",
    is_stale = TRUE,
    live_type = "live_player_prop"
  )

  assign("RECOMMENDATION_REQUIRE_FRESH_LINES", FALSE, envir = .GlobalEnv)
  assign("RECOMMENDATION_MAX_AGE_MINUTES", 15, envir = .GlobalEnv)
  out_disabled <- .build_recommendation_table(
    player_table = player_tbl,
    team_table = tibble::tibble(),
    live_table = live_tbl,
    execution_enabled = TRUE,
    staking_enabled = TRUE,
    disabled_markets = tibble::tibble(game_id = character(), market_key = character()),
    ref_time = ref_time
  )
  expect_true(nrow(out_disabled) >= 2L)
  expect_true(any(out_disabled$scope == "live"))

  assign("RECOMMENDATION_REQUIRE_FRESH_LINES", TRUE, envir = .GlobalEnv)
  out_enabled <- .build_recommendation_table(
    player_table = player_tbl,
    team_table = tibble::tibble(),
    live_table = live_tbl,
    execution_enabled = TRUE,
    staking_enabled = TRUE,
    disabled_markets = tibble::tibble(game_id = character(), market_key = character()),
    ref_time = ref_time
  )
  expect_false(any(grepl("Old Player", out_enabled$selection, fixed = TRUE)))
  expect_true(any(out_enabled$scope == "live"))
})

## =============================================================================
## Freshness coherence tests
## =============================================================================

test_that("RECOMMENDATION_MAX_AGE_MINUTES aligns with ODDS_STALENESS_TTL_MINUTES", {
  max_age <- if (exists("RECOMMENDATION_MAX_AGE_MINUTES")) RECOMMENDATION_MAX_AGE_MINUTES else NA_real_
  stale_ttl <- if (exists("ODDS_STALENESS_TTL_MINUTES")) ODDS_STALENESS_TTL_MINUTES else NA_real_
  skip_if(is.na(max_age) || is.na(stale_ttl), "Config vars not loaded")
  expect_equal(as.numeric(max_age), as.numeric(stale_ttl),
               info = "RECOMMENDATION_MAX_AGE_MINUTES should equal ODDS_STALENESS_TTL_MINUTES")
})

test_that("freshness guard config is internally consistent", {
  skip_if(!exists("RECOMMENDATION_REQUIRE_FRESH_LINES"), "RECOMMENDATION_REQUIRE_FRESH_LINES not set")
  expect_true(isTRUE(RECOMMENDATION_REQUIRE_FRESH_LINES))

  max_age <- if (exists("RECOMMENDATION_MAX_AGE_MINUTES")) RECOMMENDATION_MAX_AGE_MINUTES else NA_real_
  skip_if(is.na(max_age), "RECOMMENDATION_MAX_AGE_MINUTES not set")
  expect_true(is.finite(max_age) && max_age > 0,
              info = "RECOMMENDATION_MAX_AGE_MINUTES must be a positive finite number")
})

test_that("timing invariant: live parity <= recommendation age <= staleness TTL", {
  live_parity <- if (exists("LIVE_ODDS_PARITY_MAX_AGE_MIN")) LIVE_ODDS_PARITY_MAX_AGE_MIN else NA_real_
  rec_age     <- if (exists("RECOMMENDATION_MAX_AGE_MINUTES")) RECOMMENDATION_MAX_AGE_MINUTES else NA_real_
  stale_ttl   <- if (exists("ODDS_STALENESS_TTL_MINUTES")) ODDS_STALENESS_TTL_MINUTES else NA_real_

  skip_if(is.na(live_parity) || is.na(rec_age) || is.na(stale_ttl),
          "One or more timing config variables not set")

  expect_true(live_parity <= rec_age,
    info = sprintf("LIVE_ODDS_PARITY_MAX_AGE_MIN (%s) must be <= RECOMMENDATION_MAX_AGE_MINUTES (%s)",
                   live_parity, rec_age))
  expect_true(rec_age <= stale_ttl,
    info = sprintf("RECOMMENDATION_MAX_AGE_MINUTES (%s) must be <= ODDS_STALENESS_TTL_MINUTES (%s)",
                   rec_age, stale_ttl))
})

## =============================================================================
## .is_american_odds_col expanded pattern tests
## =============================================================================

test_that(".is_american_odds_col matches primary and diagnostic column names", {
  skip_if_not(exists(".is_american_odds_col", mode = "function"))
  ## Primary columns (exact matches)
  expect_true(.is_american_odds_col("odds"))
  expect_true(.is_american_odds_col("odds_over"))
  expect_true(.is_american_odds_col("odds_under"))
  expect_true(.is_american_odds_col("over_odds"))
  expect_true(.is_american_odds_col("under_odds"))
  ## Diagnostic columns (pattern match)
  expect_true(.is_american_odds_col("old_over_odds"))
  expect_true(.is_american_odds_col("new_over_odds"))
  expect_true(.is_american_odds_col("old_under_odds"))
  expect_true(.is_american_odds_col("new_under_odds"))
  expect_true(.is_american_odds_col("max_abs_odds_top_k"))
  ## Delta columns should NOT match (numeric deltas, not odds values)
  expect_false(.is_american_odds_col("delta_over_odds"))
  expect_false(.is_american_odds_col("delta_under_odds"))
  ## Non-odds columns
  expect_false(.is_american_odds_col("player"))
  expect_false(.is_american_odds_col("ev"))
  expect_false(.is_american_odds_col("line"))
  expect_false(.is_american_odds_col(""))
})

test_that(".format_american_odds_display adds + prefix to positive values", {
  skip_if_not(exists(".format_american_odds_display", mode = "function"))
  out <- .format_american_odds_display(c(150, -110, 100, NA_real_, 0, -200))
  expect_equal(out[1], "+150")
  expect_equal(out[2], "-110")
  expect_equal(out[3], "+100")
  expect_equal(out[4], "")
  expect_equal(out[5], "0")
  expect_equal(out[6], "-200")
})

test_that(".render_colorbends_html uses slow animation speed", {
  skip_if_not(exists(".render_colorbends_html", mode = "function"))
  html <- .render_colorbends_html("pregame", "A")
  ## uSpeed should be 1.5 (slow, not 5.0)
  expect_true(grepl("uSpeed:\\{value:1.5\\}", html),
    info = "Silk shader uSpeed should be 1.5 for slow ambient motion")
  ## uTime increment should be 0.008 (half of default 0.016)
  expect_true(grepl("uTime\\.value\\+=0\\.008", html),
    info = "Silk shader time increment should be 0.008 for smooth slow animation")
})

test_that("secondary ESPN fallback repopulates team markets with structured health metadata", {
  skip_if_not(exists("load_team_markets_multi_source", mode = "function"))

  old_odds <- if (exists("theodds_load_team_markets", mode = "function")) get("theodds_load_team_markets", mode = "function") else NULL
  old_espn_sum <- if (exists("espn_load_team_markets_summary", mode = "function")) get("espn_load_team_markets_summary", mode = "function") else NULL
  old_status <- if (exists("get_odds_api_last_team_status", mode = "function")) get("get_odds_api_last_team_status", mode = "function") else NULL
  on.exit({
    if (!is.null(old_odds)) assign("theodds_load_team_markets", old_odds, envir = .GlobalEnv)
    if (!is.null(old_espn_sum)) assign("espn_load_team_markets_summary", old_espn_sum, envir = .GlobalEnv)
    if (!is.null(old_status)) assign("get_odds_api_last_team_status", old_status, envir = .GlobalEnv)
  }, add = TRUE)

  assign("theodds_load_team_markets", function(...) tibble::tibble(), envir = .GlobalEnv)
  assign("espn_load_team_markets_summary", function(...) {
    tibble::tibble(
      event_id = "g1",
      game_id = "g1",
      home_team = "BOS",
      away_team = "MIA",
      market_type = "totals",
      side = "over",
      line = 220.5,
      odds = -110,
      market_prob = 0.5,
      blended_prob = 0.54,
      ev = 0.03,
      edge = 0.04,
      stake_units = 0.01,
      stake_usd = 1,
      bookmaker = "draftkings",
      source = "espn_summary",
      last_update_utc = "2026-02-18T18:00:00Z",
      is_stale = FALSE
    )
  }, envir = .GlobalEnv)
  assign("get_odds_api_last_team_status", function() 401L, envir = .GlobalEnv)

  out <- load_team_markets_multi_source(
    date = as.Date("2026-02-18"),
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "MIA"),
    force_refresh = TRUE,
    sources = c("odds_api", "espn_summary")
  )
  health <- attr(out, "team_market_health")

  expect_gt(nrow(out), 0L)
  expect_equal(health$selected_source, "espn_summary")
  expect_equal(health$status, "primary_unavailable_promoted_secondary")
  expect_true("odds_api" %in% health$attempted_sources)
  expect_true("espn_summary" %in% health$attempted_sources)
})

test_that("recommendation table preserves raw versus clamped edge semantics and ranks tied clamps professionally", {
  skip_if_not(exists(".build_recommendation_table", mode = "function"))

  player_tbl <- tibble::tibble(
    game_id = c("g1", "g2"),
    matchup = c("MIA @ BOS", "LAL @ NYK"),
    player_name = c("Player Alpha", "Player Beta"),
    team = c("BOS", "NYK"),
    stat_type = c("points", "points"),
    line = c(20.5, 21.5),
    odds_over = c(-110, -110),
    odds_under = c(-110, -110),
    market_prob_over = c(0.50, 0.50),
    market_prob_under = c(0.50, 0.50),
    prob_over_cal = c(0.66, 0.61),
    prob_over_recal = c(0.58, 0.58),
    prob_under = c(0.34, 0.39),
    prob_under_recal = c(0.42, 0.42),
    ev_over = c(0.04, 0.04),
    ev_under = c(-0.02, -0.02),
    stake_units_over = c(0.01, 0.01),
    stake_units_under = c(NA_real_, NA_real_),
    stake_usd_over = c(1, 1),
    stake_usd_under = c(NA_real_, NA_real_),
    bookmaker = c("draftkings", "draftkings"),
    last_update_utc = c("2026-02-18T18:00:00Z", "2026-02-18T18:00:00Z"),
    is_stale = c(FALSE, FALSE)
  )

  out <- .build_recommendation_table(
    player_table = player_tbl,
    team_table = tibble::tibble(),
    live_table = tibble::tibble(),
    execution_enabled = TRUE,
    staking_enabled = TRUE,
    ref_time = as.POSIXct("2026-02-18 18:05:00", tz = "UTC")
  )

  expect_equal(nrow(out), 2L)
  expect_equal(round(out$clamped_edge[1], 3), 0.08)
  expect_equal(round(out$clamped_edge[2], 3), 0.08)
  expect_true(out$raw_edge[1] > out$raw_edge[2])
  expect_true(out$rank_score[1] > out$rank_score[2])
  expect_equal(out$display_edge_pct[1], "8.0%")
  expect_equal(out$display_ev_pct[1], "4.0%")
})

test_that("curated recommendation portfolio enforces player cap and keeps stat diversity when feasible", {
  skip_if_not(exists(".build_recommendation_portfolio", mode = "function"))

  recs <- tibble::tibble(
    selection = c("Player A POINTS Over 20.5", "Player A REBOUNDS Over 8.5", "Player A ASSISTS Over 6.5", "Player B POINTS Under 18.5", "Player C REBOUNDS Over 9.5"),
    player_name = c("Player A", "Player A", "Player A", "Player B", "Player C"),
    stat_type = c("points", "rebounds", "assists", "points", "rebounds"),
    side = c("over", "over", "over", "under", "over"),
    ev = c(0.05, 0.045, 0.044, 0.041, 0.040),
    raw_edge = c(0.11, 0.10, 0.095, 0.09, 0.085),
    clamped_edge = c(0.08, 0.08, 0.08, 0.07, 0.07),
    rank_score = c(20, 19, 18, 17, 16),
    stake_units = c(0.01, 0.01, 0.01, 0.01, 0.01),
    age_minutes = c(3, 4, 5, 6, 7)
  )

  portfolio <- .build_recommendation_portfolio(recs, top_n = 4L)
  rows <- portfolio$rows

  expect_lte(max(table(rows$player_name)), 2L)
  expect_gte(dplyr::n_distinct(rows$stat_type), 2L)
  expect_true(any(rows$side == "under"))
})
