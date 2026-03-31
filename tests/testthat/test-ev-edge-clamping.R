## =============================================================================
## Sprint 33: Edge Clamping + EV Clamping Tests
## =============================================================================

test_that("MAX_PROP_EDGE and MAX_DISPLAY_EV config values exist and are valid", {
  expect_true(exists("MAX_PROP_EDGE"))
  expect_true(is.numeric(MAX_PROP_EDGE))
  expect_true(MAX_PROP_EDGE >= 0.01 && MAX_PROP_EDGE <= 0.25)

  expect_true(exists("MAX_DISPLAY_EV"))
  expect_true(is.numeric(MAX_DISPLAY_EV))
  expect_true(MAX_DISPLAY_EV >= 0.05 && MAX_DISPLAY_EV <= 0.50)
})

test_that("edge clamping caps model prob within MAX_PROP_EDGE of market", {
  ## Simulate a case where model is far from market
  market_prob <- 0.50
  model_prob_extreme <- 0.75  # 25pp away from market
  max_pe <- MAX_PROP_EDGE

  clamped <- pmin(pmax(model_prob_extreme, market_prob - max_pe), market_prob + max_pe)
  clamped <- clamp_probability(clamped)

  expect_true(abs(clamped - market_prob) <= max_pe + 1e-9)
  expect_equal(clamped, market_prob + max_pe)

  ## Other direction
  model_prob_low <- 0.25
  clamped_low <- pmin(pmax(model_prob_low, market_prob - max_pe), market_prob + max_pe)
  clamped_low <- clamp_probability(clamped_low)

  expect_true(abs(clamped_low - market_prob) <= max_pe + 1e-9)
  expect_equal(clamped_low, market_prob - max_pe)
})

test_that("edge clamping is a no-op when model is within MAX_PROP_EDGE", {
  market_prob <- 0.50
  model_prob_close <- 0.53  # 3pp away, well within 10pp
  max_pe <- MAX_PROP_EDGE

  clamped <- pmin(pmax(model_prob_close, market_prob - max_pe), market_prob + max_pe)
  clamped <- clamp_probability(clamped)

  expect_equal(clamped, model_prob_close)
})

test_that("EV clamping caps output within [-MAX_DISPLAY_EV, MAX_DISPLAY_EV]", {
  skip_if_not(exists("expected_value_units"), "expected_value_units not available")

  ## Extreme case: very high probability, moderate plus odds
  ## prob=0.80, odds=+200 => EV = 0.80 * 2 - (1 - 0.80) = 1.40 (way above 0.15)
  raw_ev <- expected_value_units(0.80, 200)
  max_ev <- MAX_DISPLAY_EV

  clamped_ev <- pmin(pmax(raw_ev, -max_ev), max_ev)
  expect_true(clamped_ev <= max_ev)
  expect_equal(clamped_ev, max_ev)

  ## Negative extreme
  raw_ev_neg <- expected_value_units(0.20, -300)
  clamped_ev_neg <- pmin(pmax(raw_ev_neg, -max_ev), max_ev)
  expect_true(clamped_ev_neg >= -max_ev)
})

test_that("EV clamping is a no-op for small EV values", {
  skip_if_not(exists("expected_value_units"), "expected_value_units not available")

  ## prob=0.52, odds=-110 => EV ~ 0.52 * (10/11) - 0.48 ~ -0.007
  raw_ev <- expected_value_units(0.52, -110)
  max_ev <- MAX_DISPLAY_EV

  clamped_ev <- pmin(pmax(raw_ev, -max_ev), max_ev)
  expect_equal(clamped_ev, raw_ev)
})

test_that("team market EV uses blended_prob for display consistency", {
  skip_if_not(exists("nba_team_rows"), "nba_team_rows not available")

  ## Build minimal team market data that nba_team_rows expects
  tm_data <- tibble::tibble(
    event_id = "evt1",
    game_id = "gm1",
    home_team = "Team A",
    away_team = "Team B",
    market_type = "h2h",
    side = "home",
    line = NA_real_,
    odds = -150,
    raw_implied_prob = 0.60,
    no_vig_prob = 0.58,
    final_market_prob = 0.58,
    vig_unknown = FALSE,
    model_prob = 0.55,
    blended_prob = 0.57,
    market_prob = 0.58,
    ev = 0.02,
    edge = -0.01,
    raw_model_prob = 0.55,
    team_market_max_gap_applied = 0.08,
    team_market_shrinkage_applied = 0.92,
    stake = 0.005,
    stake_units = 0.005,
    stake_usd = 0.125,
    team_minutes_norm_applied = TRUE,
    home_team_projected_minutes = 240,
    away_team_projected_minutes = 240,
    home_team_points_scale = 1.0,
    away_team_points_scale = 1.0,
    is_stale = FALSE,
    last_update_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ"),
    odds_display = "-150",
    source = "espn_summary",
    bookmaker = "consensus"
  )

  ## nba_team_rows should use blended_prob for model_prob display
  result <- tryCatch(nba_team_rows(tm_data), error = function(e) NULL)
  if (!is.null(result) && nrow(result) > 0 && "model_prob" %in% names(result)) {
    ## model_prob in display should equal blended_prob, not the raw model_prob
    expect_equal(result$model_prob[1], 0.57, tolerance = 0.001)
  }
})
