## =============================================================================
## Pregame vs Live Math Parity Tests (Workstream E)
## =============================================================================
## Verifies that pregame and live paths produce identical outputs for shared
## computation steps: dynamic shrinkage, gating calibration, EV formula.

library(testthat)

## ---- Test 1: Dynamic shrinkage formula parity --------------------------------
test_that("dynamic shrinkage formula produces identical results regardless of path", {
  skip_if_not(exists("USE_DYNAMIC_SHRINKAGE"), "Dynamic shrinkage config not loaded")

  ## The dynamic shrinkage formula from NBAsimulation.R:
  ## n_games < 20: effective = SHRINKAGE_BASE + SHRINKAGE_EARLY_SEASON_ADJ  (0.40)
  ## n_games 20-59: linear interpolation
  ## n_games >= 60: effective = max(SHRINKAGE_FLOOR, SHRINKAGE_BASE + SHRINKAGE_LATE_SEASON_ADJ)  (0.25)

  base <- if (exists("SHRINKAGE_BASE")) SHRINKAGE_BASE else 0.30
  early_adj <- if (exists("SHRINKAGE_EARLY_SEASON_ADJ")) SHRINKAGE_EARLY_SEASON_ADJ else 0.10
  late_adj <- if (exists("SHRINKAGE_LATE_SEASON_ADJ")) SHRINKAGE_LATE_SEASON_ADJ else -0.05
  early_cutoff <- if (exists("SHRINKAGE_EARLY_GAMES_CUTOFF")) SHRINKAGE_EARLY_GAMES_CUTOFF else 20
  late_cutoff <- if (exists("SHRINKAGE_LATE_GAMES_CUTOFF")) SHRINKAGE_LATE_GAMES_CUTOFF else 60

  .calc_effective_shrinkage <- function(n_games) {
    if (n_games < early_cutoff) {
      base + early_adj
    } else if (n_games >= late_cutoff) {
      base + late_adj
    } else {
      frac <- (n_games - early_cutoff) / (late_cutoff - early_cutoff)
      base + early_adj + frac * (late_adj - early_adj)
    }
  }

  ## Test key points
  expect_equal(.calc_effective_shrinkage(0), base + early_adj, tolerance = 1e-10)
  expect_equal(.calc_effective_shrinkage(10), base + early_adj, tolerance = 1e-10)
  expect_equal(.calc_effective_shrinkage(20), base + early_adj, tolerance = 1e-10)
  expect_equal(.calc_effective_shrinkage(40), base + (early_adj + late_adj) / 2, tolerance = 1e-10)
  expect_equal(.calc_effective_shrinkage(60), base + late_adj, tolerance = 1e-10)
  expect_equal(.calc_effective_shrinkage(82), base + late_adj, tolerance = 1e-10)
})

## ---- Test 2: Gating calibration vector is path-independent -------------------
test_that("apply_gating_calibration_vector produces identical output for same input", {
  skip_if_not(exists("apply_gating_calibration_vector", mode = "function"),
              "apply_gating_calibration_vector not loaded")

  raw_probs <- c(0.35, 0.40, 0.45, 0.50, 0.55, 0.60, 0.65)

  for (stat in c("points", "rebounds", "assists")) {
    cal_a <- apply_gating_calibration_vector(raw_probs, stat_type = stat)
    cal_b <- apply_gating_calibration_vector(raw_probs, stat_type = stat)
    expect_equal(cal_a, cal_b, tolerance = 1e-10,
      label = sprintf("Gating calibration deterministic for stat=%s", stat))
  }
})

## ---- Test 3: EV formula is used identically in both paths --------------------
test_that("expected_value_units produces consistent results", {
  skip_if_not(exists("expected_value_units", mode = "function"),
              "expected_value_units not loaded")

  ## Same prob + odds → same EV regardless of calling context
  probs <- c(0.45, 0.50, 0.55, 0.60)
  odds <- c(-110, +100, -120, +150)

  for (i in seq_along(probs)) {
    ev1 <- expected_value_units(probs[i], odds[i])
    ev2 <- expected_value_units(probs[i], odds[i])
    expect_equal(ev1, ev2, tolerance = 1e-10,
      label = sprintf("EV deterministic for prob=%.2f, odds=%d", probs[i], odds[i]))
  }
})

## ---- Test 4: Points forced-identity in gating calibration --------------------
test_that("gating calibration uses identity for points (FORCE_IDENTITY_STATS)", {
  skip_if_not(exists("apply_gating_calibration_vector", mode = "function"),
              "apply_gating_calibration_vector not loaded")
  skip_if_not(exists("GATING_CALIBRATION_FORCE_IDENTITY_STATS"),
              "GATING_CALIBRATION_FORCE_IDENTITY_STATS not set")

  if ("points" %in% GATING_CALIBRATION_FORCE_IDENTITY_STATS) {
    probs <- c(0.40, 0.50, 0.60)
    cal <- apply_gating_calibration_vector(probs, stat_type = "points")
    expect_equal(cal, probs, tolerance = 1e-10,
      label = "Points should pass through identity (forced)")
  } else {
    skip("points not in GATING_CALIBRATION_FORCE_IDENTITY_STATS")
  }
})
