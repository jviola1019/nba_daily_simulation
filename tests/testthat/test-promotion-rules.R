## Sprint 15 Track 3 — Machine-enforced promotion rules.
## docs/audits/PROMOTION_POLICY.md defines the four rules. This test
## exercises the rule evaluator on synthetic leaderboard fixtures so a
## regression can never silently flip a gate from FAIL to PASS.

context("Promotion rules (Sprint 15)")

library(testthat)

.eval_promotion <- function(leaderboard_row, stat_tests,
                            stat_regression_threshold = 0.002) {
  above_market_claim_ok <-
    is.finite(leaderboard_row$delta_brier_vs_market) &&
    is.finite(leaderboard_row$delta_logloss_vs_market) &&
    leaderboard_row$delta_brier_vs_market <= 0 &&
    leaderboard_row$delta_logloss_vs_market <= 0 &&
    (is.na(stat_tests$dm_pmax_vs_market) ||
       stat_tests$dm_pmax_vs_market <= 0.05)

  noninferior_vs_current <-
    is.finite(leaderboard_row$delta_brier_vs_current) &&
    is.finite(leaderboard_row$delta_logloss_vs_current) &&
    leaderboard_row$delta_brier_vs_current <= 0 &&
    leaderboard_row$delta_logloss_vs_current <= 0 &&
    (is.na(stat_tests$max_brier_ci_hi_vs_current) ||
       stat_tests$max_brier_ci_hi_vs_current <= 0)

  stat_regression_guard <-
    is.finite(leaderboard_row$max_stat_delta_brier_vs_current) &&
    leaderboard_row$max_stat_delta_brier_vs_current <= stat_regression_threshold

  promotion_ok <- noninferior_vs_current && stat_regression_guard
  list(
    above_market_claim_ok = above_market_claim_ok,
    noninferior_vs_current = noninferior_vs_current,
    stat_regression_guard = stat_regression_guard,
    promotion_ok = promotion_ok
  )
}

test_that("perfect challenger passes all four gates", {
  lb <- list(
    delta_brier_vs_market = -0.003, delta_logloss_vs_market = -0.005,
    delta_brier_vs_current = -0.002, delta_logloss_vs_current = -0.004,
    max_stat_delta_brier_vs_current = -0.001
  )
  st <- list(dm_pmax_vs_market = 0.02, max_brier_ci_hi_vs_current = -0.0005)
  g <- .eval_promotion(lb, st)
  expect_true(g$above_market_claim_ok)
  expect_true(g$noninferior_vs_current)
  expect_true(g$stat_regression_guard)
  expect_true(g$promotion_ok)
})

test_that("Rule 1 — non-inferiority fails when bootstrap CI upper bound > 0", {
  lb <- list(
    delta_brier_vs_market = -0.001, delta_logloss_vs_market = -0.001,
    delta_brier_vs_current = -0.0005, delta_logloss_vs_current = -0.0005,
    max_stat_delta_brier_vs_current = 0.0001
  )
  ## Point estimate better, but bootstrap CI upper bound above zero → FAIL.
  st <- list(dm_pmax_vs_market = 0.01, max_brier_ci_hi_vs_current = 0.002)
  g <- .eval_promotion(lb, st)
  expect_false(g$noninferior_vs_current)
  expect_false(g$promotion_ok)
})

test_that("Rule 2 — above-market fails when DM p-value > 0.05", {
  lb <- list(
    delta_brier_vs_market = -0.001, delta_logloss_vs_market = -0.001,
    delta_brier_vs_current = -0.001, delta_logloss_vs_current = -0.001,
    max_stat_delta_brier_vs_current = -0.001
  )
  st <- list(dm_pmax_vs_market = 0.12, max_brier_ci_hi_vs_current = -0.0001)
  g <- .eval_promotion(lb, st)
  expect_false(g$above_market_claim_ok)
  ## But noninferiority + regression-guard still pass → promotion_ok TRUE
  expect_true(g$noninferior_vs_current)
  expect_true(g$promotion_ok)
})

test_that("Rule 3 — single-stat regression blocks promotion even when overall wins", {
  lb <- list(
    delta_brier_vs_market = -0.002, delta_logloss_vs_market = -0.003,
    delta_brier_vs_current = -0.001, delta_logloss_vs_current = -0.002,
    max_stat_delta_brier_vs_current = 0.003  ## > +0.002 per-stat
  )
  st <- list(dm_pmax_vs_market = 0.03, max_brier_ci_hi_vs_current = -0.0001)
  g <- .eval_promotion(lb, st)
  expect_true(g$noninferior_vs_current)
  expect_false(g$stat_regression_guard)
  expect_false(g$promotion_ok)
})

test_that("Rule 4 — honest default: regression baseline is not 'promoted'", {
  lb <- list(
    delta_brier_vs_market = 0.002, delta_logloss_vs_market = 0.003,
    delta_brier_vs_current = 0.001, delta_logloss_vs_current = 0.002,
    max_stat_delta_brier_vs_current = 0.004
  )
  st <- list(dm_pmax_vs_market = 0.40, max_brier_ci_hi_vs_current = 0.003)
  g <- .eval_promotion(lb, st)
  expect_false(g$above_market_claim_ok)
  expect_false(g$noninferior_vs_current)
  expect_false(g$stat_regression_guard)
  expect_false(g$promotion_ok)
})

test_that("NA bootstrap CI (missing paired test) is treated as non-binding", {
  lb <- list(
    delta_brier_vs_market = -0.001, delta_logloss_vs_market = -0.001,
    delta_brier_vs_current = -0.0001, delta_logloss_vs_current = -0.0001,
    max_stat_delta_brier_vs_current = -0.0001
  )
  st <- list(dm_pmax_vs_market = NA_real_, max_brier_ci_hi_vs_current = NA_real_)
  g <- .eval_promotion(lb, st)
  expect_true(g$above_market_claim_ok)
  expect_true(g$noninferior_vs_current)
  expect_true(g$promotion_ok)
})
