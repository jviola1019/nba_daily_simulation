context("NBA utility functions")

library(testthat)

## =============================================================================
## nba_team_to_abbrev tests
## =============================================================================

test_that("nba_team_to_abbrev handles ESPN short aliases", {
  expect_equal(nba_team_to_abbrev("LA Clippers"), "LAC")
  expect_equal(nba_team_to_abbrev("LA Lakers"), "LAL")
})

test_that("nba_team_to_abbrev canonicalizes legacy log abbreviations", {
  expect_equal(nba_team_to_abbrev(c("GS", "NO", "NOR", "SA", "PHO", "WSH")),
               c("GSW", "NOP", "NOP", "SAS", "PHX", "WAS"))
})

test_that("nba_team_to_abbrev maps UTH to UTA (registry bug fix)", {
  expect_equal(nba_team_to_abbrev("UTH"), "UTA")
  expect_equal(nba_team_to_abbrev("UTA"), "UTA")
  expect_equal(nba_team_to_abbrev("Utah Jazz"), "UTA")
  expect_equal(nba_team_to_abbrev("UTAH"), "UTA")
})

## =============================================================================
## PROB_EPSILON constant
## =============================================================================

test_that("PROB_EPSILON is a small positive number", {
  expect_true(is.numeric(PROB_EPSILON))
  expect_true(PROB_EPSILON > 0)
  expect_true(PROB_EPSILON < 0.001)
})

## =============================================================================
## clamp_probability tests
## =============================================================================

test_that("clamp_probability clamps values to [eps, 1-eps]", {
  vals <- c(-0.5, 0, 0.5, 1, 1.5)
  clamped <- clamp_probability(vals)
  expect_true(all(clamped >= PROB_EPSILON))
  expect_true(all(clamped <= 1 - PROB_EPSILON))
  expect_equal(clamped[3], 0.5)
})

test_that("clamp_probability preserves NA", {
  vals <- c(0.5, NA, 0.8)
  clamped <- clamp_probability(vals)
  expect_false(is.na(clamped[1]))
  expect_true(is.na(clamped[2]))
  expect_false(is.na(clamped[3]))
})

test_that("clamp_probability handles character input gracefully", {
  vals <- c("0.5", "abc", "0.9")
  clamped <- clamp_probability(vals)
  expect_equal(clamped[1], 0.5)
  expect_true(is.na(clamped[2]))
  expect_equal(clamped[3], 0.9)
})

test_that("clamp_probability with custom epsilon", {
  clamped <- clamp_probability(c(0, 1), eps = 0.01)
  expect_equal(clamped[1], 0.01)
  expect_equal(clamped[2], 0.99)
})

## =============================================================================
## american_to_probability tests
## =============================================================================

test_that("american_to_probability converts -110 to ~52.38%", {
  prob <- american_to_probability(-110)
  expect_equal(prob, 110 / 210, tolerance = 1e-6)
})

test_that("american_to_probability converts +150 to ~40%", {
  prob <- american_to_probability(150)
  expect_equal(prob, 100 / 250, tolerance = 1e-6)
})

test_that("american_to_probability returns NA for zero odds", {
  expect_true(is.na(american_to_probability(0)))
})

test_that("american_to_probability returns NA for NA input", {
  expect_true(is.na(american_to_probability(NA)))
})

test_that("american_to_probability handles vectorized input", {
  probs <- american_to_probability(c(-200, 100, -110, NA))
  expect_equal(length(probs), 4)
  expect_true(probs[1] > probs[2])  # -200 favorite > +100 underdog
  expect_true(is.na(probs[4]))
})

## =============================================================================
## american_to_decimal tests
## =============================================================================

test_that("american_to_decimal converts -100 to 2.0", {
  expect_equal(american_to_decimal(-100), 2.0)
})

test_that("american_to_decimal converts +200 to 3.0", {
  expect_equal(american_to_decimal(200), 3.0)
})

test_that("american_to_decimal returns NA for zero", {
  expect_true(is.na(american_to_decimal(0)))
})

## =============================================================================
## decimal_to_american tests
## =============================================================================

test_that("decimal_to_american converts 2.0 to +100 (even money)", {
  expect_equal(decimal_to_american(2.0), 100)
})

test_that("decimal_to_american converts 3.0 to +200", {
  expect_equal(decimal_to_american(3.0), 200)
})

test_that("decimal_to_american returns NA for invalid decimal <= 1", {
  expect_true(is.na(decimal_to_american(0.5)))
  expect_true(is.na(decimal_to_american(1.0)))
})

## =============================================================================
## probability_to_american tests
## =============================================================================

test_that("probability_to_american converts 0.5 to +100", {
  expect_equal(probability_to_american(0.5), 100)
})

test_that("probability_to_american converts >0.5 to negative odds", {
  odds <- probability_to_american(0.7)
  expect_true(odds < 0)
})

test_that("probability_to_american converts <0.5 to positive odds", {
  odds <- probability_to_american(0.3)
  expect_true(odds > 0)
})

## =============================================================================
## Roundtrip: probability -> american -> probability
## =============================================================================

test_that("odds conversion roundtrips are consistent", {
  probs <- c(0.3, 0.5, 0.7, 0.85)
  for (p in probs) {
    am <- probability_to_american(p)
    recovered <- american_to_probability(am)
    expect_equal(recovered, p, tolerance = 0.02,
                 info = sprintf("Roundtrip failed for p=%.2f", p))
  }
})

## =============================================================================
## devig_american_odds tests
## =============================================================================

test_that("devig_american_odds removes vig from standard -110/-110", {
  dv <- devig_american_odds(-110, -110)
  expect_equal(dv$over + dv$under, 1.0, tolerance = 1e-9)
  expect_equal(dv$over, 0.5, tolerance = 1e-9)
})

test_that("devig_american_odds removes vig from asymmetric odds", {
  dv <- devig_american_odds(-150, 130)
  expect_equal(dv$over + dv$under, 1.0, tolerance = 1e-9)
  expect_true(dv$over > 0.5)
})

test_that("devig_american_odds returns named list with over/under", {
  dv <- devig_american_odds(-110, -110)
  expect_true("over" %in% names(dv))
  expect_true("under" %in% names(dv))
})

## =============================================================================
## apply_model_vig tests
## =============================================================================

test_that("apply_model_vig returns odds with vig applied", {
  ## Fair coin prob = 0.5, should get negative odds with vig
  odds <- apply_model_vig(0.5, vig_pct = 0.10)
  ## Vigged prob = 0.55 => odds should be about -122
  expect_true(odds < 0)
})

test_that("apply_model_vig with zero vig returns fair odds", {
  odds <- apply_model_vig(0.5, vig_pct = 0)
  expect_equal(odds, 100)  # Fair odds at 50%
})

## =============================================================================
## JOIN_KEY_ALIASES tests
## =============================================================================

test_that("JOIN_KEY_ALIASES contains required keys", {
  expect_true("game_id" %in% names(JOIN_KEY_ALIASES))
  expect_true("player_id" %in% names(JOIN_KEY_ALIASES))
  expect_true("team" %in% names(JOIN_KEY_ALIASES))
  expect_true("opponent" %in% names(JOIN_KEY_ALIASES))
  expect_true("season" %in% names(JOIN_KEY_ALIASES))
  expect_true("date" %in% names(JOIN_KEY_ALIASES))
})

test_that("player_id aliases include athlete_id", {
  expect_true("athlete_id" %in% JOIN_KEY_ALIASES$player_id)
})

## =============================================================================
## coerce_numeric_safely tests
## =============================================================================

test_that("coerce_numeric_safely converts character to numeric", {
  result <- coerce_numeric_safely(c("1", "2.5", "3"))
  expect_equal(result, c(1, 2.5, 3))
})

test_that("coerce_numeric_safely returns NA for non-numeric strings", {
  result <- coerce_numeric_safely(c("abc", "1", "def"))
  expect_true(is.na(result[1]))
  expect_equal(result[2], 1)
  expect_true(is.na(result[3]))
})

test_that("coerce_numeric_safely passes numeric through unchanged", {
  x <- c(1, 2, 3)
  expect_identical(coerce_numeric_safely(x), x)
})

## =============================================================================
## first_non_missing_typed tests
## =============================================================================

test_that("first_non_missing_typed returns first non-NA", {
  expect_equal(first_non_missing_typed(c(NA, 5, 3)), 5)
})

test_that("first_non_missing_typed returns first element if all NA", {
  result <- first_non_missing_typed(c(NA_real_, NA_real_))
  expect_true(is.na(result))
})

test_that("first_non_missing_typed returns first element for no NAs", {
  expect_equal(first_non_missing_typed(c(10, 20, 30)), 10)
})

test_that("first_non_missing_typed handles NaN", {
  expect_equal(first_non_missing_typed(c(NaN, 5, 3)), 5)
})
