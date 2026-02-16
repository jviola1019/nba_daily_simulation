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
