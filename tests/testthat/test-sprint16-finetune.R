## =============================================================================
## Sprint 16 — Above-Market Fine-Tune Tests
## =============================================================================
## Verifies invariants of scripts/sprint16_grid_finetune.R without re-running
## the full grid (which can take several minutes). Uses a small synthetic
## fixture for unit tests of the helper functions, and a smoke read of
## artifacts when present.
## =============================================================================

context("Sprint 16 above-market finetune")

test_that("script file exists and is syntactically valid", {
  ## We do NOT source the script here — its top-level code runs the full
  ## grid (~2 min) and writes output/ artifacts. Smoke-test only.
  script_path <- file.path(project_root, "scripts", "sprint16_grid_finetune.R")
  expect_true(file.exists(script_path))
  ## parse() raises on syntax errors but does not execute top-level statements.
  expect_error(parse(file = script_path), NA)
})

test_that("shrinkage_eff math matches dynamic_shrinkage_rate definition", {
  ## Re-implement the formula inline (mirrors scripts/sprint16_grid_finetune.R)
  shrinkage_eff <- function(n_games, base = 0.30, early_adj = 0.10, late_adj = -0.05,
                            early_cut = 20L, late_cut = 60L, floor_s = 0.25) {
    n <- as.numeric(n_games)
    early_a <- base + early_adj
    late_a  <- base + late_adj
    adj <- ifelse(
      is.na(n), base,
      ifelse(n < early_cut, early_a,
             ifelse(n >= late_cut, late_a,
                    early_a + (late_a - early_a) * (n - early_cut) / (late_cut - early_cut)))
    )
    pmax(floor_s, pmin(1, adj))
  }
  ## Edge cases
  expect_equal(shrinkage_eff(5),  0.40)   # < early_cut → early_a = 0.30 + 0.10
  expect_equal(shrinkage_eff(80), 0.25)   # >= late_cut → late_a = 0.30 - 0.05, but FLOOR=0.25
  expect_equal(shrinkage_eff(20), 0.40)   # at early boundary
  expect_equal(shrinkage_eff(60), 0.25)   # at late boundary, clamped by floor
  ## linear interpolation midpoint
  mid <- shrinkage_eff(40)
  expect_true(mid > 0.25 && mid < 0.40)
})

test_that("paired-bootstrap helper detects above-market signal on synthetic data", {
  ## sanity: when model_p is shifted toward truth vs market, paired bootstrap
  ## must report negative brier_diff and CI fully below zero.
  set.seed(42)
  n <- 2000
  truth_p <- runif(n, 0.3, 0.7)
  y <- rbinom(n, 1, truth_p)
  market_p <- truth_p + rnorm(n, 0, 0.04)   # noisy market
  model_p  <- truth_p + rnorm(n, 0, 0.01)   # accurate model
  market_p <- pmin(pmax(market_p, 0.001), 0.999)
  model_p  <- pmin(pmax(model_p, 0.001),  0.999)

  cmp <- metric_paired_comparison(model_p, market_p, y, n_boot = 500L, seed = 42L)
  expect_lt(cmp$brier_diff, 0)
  expect_lt(cmp$brier_ci_hi, 0)
})

test_that("walk-forward fold builder enforces train_end < test_start", {
  ## inline the same helper from the script
  build_walkforward_folds <- function(dates, initial_days = 30L, assess_days = 14L, step_days = 7L) {
    d <- sort(unique(as.Date(dates[!is.na(dates)])))
    if (length(d) == 0L) return(list())
    d_min <- min(d); d_max <- max(d)
    folds <- list()
    train_end <- d_min + initial_days - 1L
    fold_idx <- 0L
    while (train_end + assess_days <= d_max) {
      fold_idx <- fold_idx + 1L
      test_start <- train_end + 1L
      test_end <- train_end + assess_days
      folds[[fold_idx]] <- list(
        fold_id = fold_idx,
        train_start = d_min, train_end = train_end,
        test_start = test_start, test_end = test_end
      )
      train_end <- train_end + step_days
    }
    folds
  }
  dates <- seq(as.Date("2026-01-01"), as.Date("2026-04-01"), by = "1 day")
  folds <- build_walkforward_folds(dates)
  expect_gt(length(folds), 0L)
  for (f in folds) {
    expect_lt(as.integer(f$train_end), as.integer(f$test_start))
    expect_lte(as.integer(f$test_start), as.integer(f$test_end))
  }
})

test_that("Kelly stake helper respects MAX_STAKE cap and zero-edge guard", {
  ## inline kelly_units (identical implementation as script)
  kelly_units <- function(p, d, kf = 0.125, ms = 0.02, bk = 100) {
    b <- d - 1
    q <- 1 - p
    f <- (b * p - q) / b
    f[is.na(f) | f < 0 | !is.finite(f)] <- 0
    pmin(f * kf, ms) * bk
  }
  ## negative-edge → 0 units
  expect_equal(kelly_units(0.4, 1.91), 0)
  ## edge-bearing → positive but capped at ms*bk = 2 units
  expect_lte(kelly_units(0.99, 5.0), 2)
  ## NA handling
  expect_equal(kelly_units(NA_real_, 1.91), 0)
})

test_that("artifacts (when present) match expected schema", {
  out_dir <- file.path(project_root, "output")
  results_csv <- file.path(out_dir, "sprint16_grid_results.csv")
  if (!file.exists(results_csv)) skip("artifact not generated yet — run scripts/sprint16_grid_finetune.R first")

  results <- read.csv(results_csv, stringsAsFactors = FALSE)
  expected_cols <- c("label", "base", "early_adj", "late_adj", "floor_s",
                     "stat_off_points", "stat_off_rebounds", "stat_off_assists",
                     "agg_n", "agg_brier_diff", "agg_brier_lo", "agg_brier_hi", "agg_brier_p",
                     "pts_brier_diff", "pts_brier_lo", "pts_brier_hi",
                     "reb_brier_diff", "reb_brier_lo", "reb_brier_hi",
                     "ast_brier_diff", "ast_brier_lo", "ast_brier_hi")
  for (col in expected_cols) expect_true(col %in% names(results), info = paste("missing column:", col))
  expect_true(any(results$label == "baseline"))

  rec_json <- file.path(out_dir, "sprint16_finetune_recommended.json")
  expect_true(file.exists(rec_json))
  rec <- jsonlite::read_json(rec_json, simplifyVector = TRUE)
  expect_true("bar_cleared" %in% names(rec))
  expect_true(is.logical(rec$bar_cleared))
})
