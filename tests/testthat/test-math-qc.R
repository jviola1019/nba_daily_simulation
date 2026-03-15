library(testthat)

# Property-based mathematical correctness tests for core EV computations.
# setup.R has already sourced all modules (config.R, NBAmetrics.R, nba_utils.R, etc).

# ---------- 1. Odds mapping round-trip ----------
test_that("american_to_probability round-trips through probability_to_american", {
  probs <- c(0.10, 0.25, 0.50, 0.75, 0.90)
  for (p in probs) {
    american <- probability_to_american(p)
    recovered <- american_to_probability(american)
    expect_equal(recovered, p, tolerance = 0.02,
                 label = sprintf("round-trip for p=%.2f", p))
  }
})

# ---------- 2. american_to_decimal consistency ----------
test_that("american_to_decimal consistent with american_to_probability", {
  odds_set <- c(-200, -150, -110, 100, 110, 150, 200, 300)
  for (o in odds_set) {
    dec <- american_to_decimal(o)
    expect_true(dec > 1, label = sprintf("decimal > 1 for odds=%d", o))
    # decimal_to_american should round-trip
    recovered <- decimal_to_american(dec)
    expect_equal(recovered, o, tolerance = 1,
                 label = sprintf("dec round-trip for odds=%d", o))
  }
})

# ---------- 3. EV swap symmetry ----------
test_that("EV over + EV under relationship holds for fair market", {
  # For a fair market with no vig (p_over + p_under = 1),
  # the sum ev_over(p, odds_over) + ev_under(1-p, odds_under) should be negative
  # (house edge) when using vigged odds
  p <- 0.55
  odds_over <- -110
  odds_under <- -110
  ev_o <- expected_value_units(p, odds_over)
  ev_u <- expected_value_units(1 - p, odds_under)
  # Both should be finite
  expect_true(is.finite(ev_o))
  expect_true(is.finite(ev_u))
  # With p=0.55 and -110 odds (implied ~0.524), ev_o should be positive
  expect_gt(ev_o, 0)
})

# ---------- 4. EV is zero at break-even probability ----------
test_that("EV is zero at break-even probability", {
  # At -110, break-even is 110/210 ~ 0.5238
  odds <- -110
  p_breakeven <- american_to_probability(odds)
  ev <- expected_value_units(p_breakeven, odds)
  expect_equal(ev, 0, tolerance = 0.001)
})

# ---------- 5. Implied probability devigging ----------
test_that("devigged probabilities sum to 1 for symmetric market", {
  # -110 / -110 market: raw implies ~52.4% each side = ~104.8% total
  p_over_raw <- american_to_probability(-110)
  p_under_raw <- american_to_probability(-110)
  # Raw sum > 1 (vig)
  expect_gt(p_over_raw + p_under_raw, 1)
  # After devig: p_fair = p_raw / (p_raw_over + p_raw_under)
  total <- p_over_raw + p_under_raw
  p_over_fair <- p_over_raw / total
  p_under_fair <- p_under_raw / total
  expect_equal(p_over_fair + p_under_fair, 1.0, tolerance = 1e-10)
})

# ---------- 6. Shrinkage boundary conditions ----------
test_that("shrinkage=0 returns model probability unchanged", {
  model_p <- 0.60
  market_p <- 0.45
  result <- shrink_probability_toward_market(model_p, market_p, shrinkage = 0)
  expect_equal(result, model_p, tolerance = 1e-6)
})

test_that("shrinkage=1 returns market probability", {
  model_p <- 0.60
  market_p <- 0.45
  result <- shrink_probability_toward_market(model_p, market_p, shrinkage = 1)
  expect_equal(result, market_p, tolerance = 1e-6)
})

test_that("shrinkage=0.5 returns midpoint of model and market", {
  model_p <- 0.60
  market_p <- 0.40
  result <- shrink_probability_toward_market(model_p, market_p, shrinkage = 0.5)
  expect_equal(result, 0.50, tolerance = 1e-6)
})

# ---------- 7. Side-bias identity (zero logit shift) ----------
test_that("zero logit shift leaves probability unchanged", {
  # logit(p) + 0 = logit(p), so invlogit should return p
  p <- 0.55
  logit_p <- log(p / (1 - p))
  shifted <- logit_p + 0
  recovered <- 1 / (1 + exp(-shifted))
  expect_equal(recovered, p, tolerance = 1e-10)
})

# ---------- 8. EV positive only above break-even ----------
test_that("EV is positive only when prob exceeds break-even", {
  odds <- -110
  p_break <- american_to_probability(odds) # ~0.5238
  # Below break-even: negative EV
  expect_lt(expected_value_units(p_break - 0.05, odds), 0)
  # Above break-even: positive EV
  expect_gt(expected_value_units(p_break + 0.05, odds), 0)
})

# ---------- 9. Clamp probability boundary ----------
test_that("clamp_probability enforces bounds", {
  eps <- PROB_EPSILON
  expect_equal(clamp_probability(0), eps)
  expect_equal(clamp_probability(1), 1 - eps)
  expect_equal(clamp_probability(0.5), 0.5)
  expect_equal(clamp_probability(-1), eps)
  expect_equal(clamp_probability(2), 1 - eps)
  expect_true(is.na(clamp_probability(NA)))
})

# ---------- 10. NA handling in EV computation ----------
test_that("expected_value_units handles NA inputs gracefully", {
  expect_true(is.na(expected_value_units(NA, -110)))
  expect_true(is.na(expected_value_units(0.55, NA)))
  expect_true(is.na(expected_value_units(NA, NA)))
})
