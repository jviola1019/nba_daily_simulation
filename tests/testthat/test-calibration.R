context("Calibration training and diagnostics")

library(testthat)

## Source calibration modules
project_root <- normalizePath(file.path(dirname(getwd()), ".."),
                              winslash = "/")
if (!file.exists(file.path(project_root, "config.R"))) {
  candidates <- c(
    normalizePath("../..", winslash = "/"), getwd(),
    Sys.getenv("NBA_PROJECT_ROOT", unset = "")
  )
  for (p in candidates) {
    if (nzchar(p) && file.exists(file.path(p, "config.R"))) {
      project_root <- p; break
    }
  }
}

tryCatch(
  source(file.path(project_root, "calibration", "train_calibration.R")),
  error = function(e) message("Could not source train_calibration.R: ", e$message)
)
tryCatch(
  source(file.path(project_root, "calibration", "evaluate_calibration.R")),
  error = function(e) message("Could not source evaluate_calibration.R: ", e$message)
)
tryCatch(
  source(file.path(project_root, "R", "gating_calibration.R")),
  error = function(e) message("Could not source gating_calibration.R: ", e$message)
)

## =============================================================================
## train_isotonic tests
## =============================================================================

test_that("train_isotonic returns a stepfun", {
  skip_if_not(exists("train_isotonic", mode = "function"))
  set.seed(42)
  pred <- runif(100)
  actual <- rbinom(100, 1, pred)  # Well-calibrated data
  model <- train_isotonic(pred, actual)
  expect_true(inherits(model, "stepfun"))
})

test_that("train_isotonic returns NULL for tiny data", {
  skip_if_not(exists("train_isotonic", mode = "function"))
  model <- train_isotonic(c(0.5, 0.6), c(1, 0))
  expect_null(model)
})

## =============================================================================
## train_platt tests
## =============================================================================

test_that("train_platt returns a glm model", {
  skip_if_not(exists("train_platt", mode = "function"))
  set.seed(42)
  pred <- runif(100, 0.1, 0.9)
  actual <- rbinom(100, 1, pred)
  model <- train_platt(pred, actual)
  expect_true(inherits(model, "glm"))
})

## =============================================================================
## predict_calibrated tests
## =============================================================================

test_that("predict_calibrated returns input for NULL model", {
  skip_if_not(exists("predict_calibrated", mode = "function"))
  pred <- c(0.3, 0.5, 0.7)
  result <- predict_calibrated(NULL, pred)
  expect_equal(result, pred)
})

test_that("predict_calibrated works with isotonic model", {
  skip_if_not(exists("predict_calibrated", mode = "function"))
  set.seed(42)
  pred <- runif(200, 0.1, 0.9)
  actual <- rbinom(200, 1, pred)
  model <- train_isotonic(pred, actual)
  if (!is.null(model)) {
    cal <- predict_calibrated(model, c(0.3, 0.5, 0.7))
    expect_length(cal, 3)
    expect_true(all(cal >= 0 & cal <= 1))
  }
})

## =============================================================================
## expected_calibration_error tests
## =============================================================================

test_that("ECE is near zero for perfectly calibrated predictions", {
  skip_if_not(exists("expected_calibration_error", mode = "function"))
  set.seed(42)
  n <- 10000
  pred <- runif(n)
  actual <- rbinom(n, 1, pred)
  ece <- expected_calibration_error(pred, actual, n_bins = 10)
  expect_true(ece < 0.05)
})

test_that("ECE is high for poorly calibrated predictions", {
  skip_if_not(exists("expected_calibration_error", mode = "function"))
  pred <- rep(0.9, 100)
  actual <- rep(0, 100)  # Always predict 0.9 but never happens
  ece <- expected_calibration_error(pred, actual, n_bins = 10)
  expect_true(ece > 0.5)
})

test_that("ECE returns NA for empty input", {
  skip_if_not(exists("expected_calibration_error", mode = "function"))
  ece <- expected_calibration_error(numeric(0), numeric(0))
  expect_true(is.na(ece))
})

## =============================================================================
## reliability_diagram_data tests
## =============================================================================

test_that("reliability_diagram_data returns correct structure", {
  skip_if_not(exists("reliability_diagram_data", mode = "function"))
  set.seed(42)
  pred <- runif(200)
  actual <- rbinom(200, 1, pred)
  rel <- reliability_diagram_data(pred, actual, n_bins = 10)
  expect_true(is.data.frame(rel))
  expect_equal(nrow(rel), 10)
  expect_true(all(c("bin", "predicted_mean", "actual_freq", "count") %in%
                  names(rel)))
})

test_that("reliability_diagram_data returns empty for empty input", {
  skip_if_not(exists("reliability_diagram_data", mode = "function"))
  rel <- reliability_diagram_data(numeric(0), numeric(0))
  expect_equal(nrow(rel), 0)
})

## =============================================================================
## hosmer_lemeshow_test tests
## =============================================================================

test_that("HL test returns valid structure", {
  skip_if_not(exists("hosmer_lemeshow_test", mode = "function"))
  set.seed(42)
  pred <- runif(500)
  actual <- rbinom(500, 1, pred)
  hl <- hosmer_lemeshow_test(pred, actual)
  expect_true(is.list(hl))
  expect_true(all(c("statistic", "p_value", "df") %in% names(hl)))
  expect_true(is.numeric(hl$statistic))
  ## Well-calibrated data should have high p-value (>0.05)
  expect_true(hl$p_value > 0.01)
})

## =============================================================================
## Per-stat evaluation tests (B7)
## =============================================================================

test_that("evaluate_prop_predictions_by_stat returns per-stat metrics", {
  skip_if_not(exists("evaluate_prop_predictions_by_stat", mode = "function"))
  df <- data.frame(
    pred = c(0.6, 0.7, 0.4, 0.3, 0.8, 0.2),
    market = c(0.55, 0.65, 0.45, 0.35, 0.75, 0.25),
    actual = c(1, 1, 0, 0, 1, 0),
    stat = c("points", "points", "rebounds", "rebounds", "assists", "assists"),
    stringsAsFactors = FALSE
  )

  result <- evaluate_prop_predictions_by_stat(df)
  expect_true(is.list(result))
  expect_true("points" %in% names(result))
  expect_true("rebounds" %in% names(result))
  expect_true("assists" %in% names(result))
  expect_true(all(c("brier_model", "n") %in% names(result$points)))
})

test_that("evaluate_prop_predictions_by_stat errors on missing columns", {
  skip_if_not(exists("evaluate_prop_predictions_by_stat", mode = "function"))
  df <- data.frame(pred = 0.5, actual = 1)
  expect_error(evaluate_prop_predictions_by_stat(df))
})

## =============================================================================
## bootstrap_brier_ci tests (B7)
## =============================================================================

test_that("bootstrap_brier_ci returns CI around Brier estimate", {
  skip_if_not(exists("bootstrap_brier_ci", mode = "function"))
  set.seed(42)
  pred <- c(0.9, 0.8, 0.7, 0.2, 0.1, 0.3, 0.6, 0.4)
  actual <- c(1, 1, 1, 0, 0, 0, 1, 0)
  ci <- bootstrap_brier_ci(pred, actual, n_boot = 500)
  expect_true(is.list(ci))
  expect_true(all(c("estimate", "lower", "upper") %in% names(ci)))
  expect_true(ci$lower <= ci$estimate)
  expect_true(ci$upper >= ci$estimate)
  expect_true(ci$lower >= 0)
})

test_that("bootstrap_brier_ci for perfect predictions near zero", {
  skip_if_not(exists("bootstrap_brier_ci", mode = "function"))
  pred <- c(0.99, 0.01, 0.99, 0.01)
  actual <- c(1, 0, 1, 0)
  ci <- bootstrap_brier_ci(pred, actual, n_boot = 200)
  expect_true(ci$estimate < 0.01)
})

test_that("bootstrap_brier_ci handles single observation", {
  skip_if_not(exists("bootstrap_brier_ci", mode = "function"))
  ci <- bootstrap_brier_ci(0.5, 1, n_boot = 100)
  expect_true(is.numeric(ci$estimate))
})

## =============================================================================
## Gating calibration selector tests (publish-slope aligned)
## =============================================================================

test_that("gating selector does not keep identity when identity slope fails gate and calibrated slope is better", {
  skip_if_not(exists(".gcal_should_use_identity", mode = "function"))

  expect_false(.gcal_should_use_identity(
    gain = 0.0018,
    min_logloss_improvement = 0.0030,
    identity_slope = 0.43,
    best_calibrated_slope = 0.93,
    slope_min = 0.75,
    slope_max = 1.25
  ))
})

test_that("gating selector can keep identity when gain is small and slopes are already acceptable", {
  skip_if_not(exists(".gcal_should_use_identity", mode = "function"))

  expect_true(.gcal_should_use_identity(
    gain = 0.0010,
    min_logloss_improvement = 0.0030,
    identity_slope = 0.98,
    best_calibrated_slope = 1.05,
    slope_min = 0.75,
    slope_max = 1.25
  ))
})
