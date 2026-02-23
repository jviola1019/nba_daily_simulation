## =============================================================================
## Tests for Extended Metrics in metrics_eval.R
## =============================================================================

test_that("metric_mce returns max calibration error across bins", {
  set.seed(42)
  pred <- runif(200)
  actual <- rbinom(200, 1, pred)
  mce <- metric_mce(pred, actual)
  expect_true(is.numeric(mce))
  expect_true(mce >= 0 && mce <= 1)
  ## MCE should be >= ECE
  ece <- metric_ece(pred, actual)
  expect_true(mce >= ece - 1e-10)
})

test_that("metric_mce returns NA for empty input", {
  expect_true(is.na(metric_mce(numeric(0), numeric(0))))
})

test_that("metric_calibration_slope_intercept returns valid fit", {
  set.seed(42)
  p <- plogis(rnorm(200))
  y <- rbinom(200, 1, p)
  cal <- metric_calibration_slope_intercept(p, y)
  expect_true(is.list(cal))
  expect_true(all(c("slope", "intercept", "r_squared") %in% names(cal)))
  expect_true(is.numeric(cal$slope))
  expect_true(is.numeric(cal$intercept))
  ## Well-calibrated model should have slope near 1
  expect_true(cal$slope > 0)
})

test_that("metric_calibration_slope_intercept returns NA for insufficient data", {
  cal <- metric_calibration_slope_intercept(c(0.5, 0.6), c(1, 0))
  expect_true(is.na(cal$slope))
})

test_that("metric_directional_accuracy computes correctly", {
  pred <- c(0.7, 0.3, 0.8, 0.4, 0.6)
  actual <- c(1, 0, 1, 0, 1)
  dir_acc <- metric_directional_accuracy(pred, actual)
  expect_equal(dir_acc, 1.0)  ## all correct

  pred2 <- c(0.7, 0.7, 0.3, 0.3)
  actual2 <- c(0, 0, 1, 1)
  dir_acc2 <- metric_directional_accuracy(pred2, actual2)
  expect_equal(dir_acc2, 0.0)  ## all wrong
})

test_that("metric_precision_at_k returns valid tibble", {
  set.seed(42)
  pred <- runif(50)
  actual <- rbinom(50, 1, pred)
  pk <- metric_precision_at_k(pred, actual, k = c(10, 25))
  expect_s3_class(pk, "tbl_df")
  expect_true(all(c("k", "precision", "n_selected") %in% names(pk)))
  expect_equal(nrow(pk), 2)
  expect_true(all(pk$precision >= 0 & pk$precision <= 1))
})

test_that("metric_roi_by_decile returns valid tibble", {
  set.seed(42)
  n <- 100
  pred <- runif(n, 0.3, 0.7)
  actual <- rbinom(n, 1, pred)
  odds <- ifelse(runif(n) > 0.5, sample(100:200, n, replace = TRUE), -sample(100:200, n, replace = TRUE))
  roi <- metric_roi_by_decile(pred, actual, odds)
  expect_s3_class(roi, "tbl_df")
  expect_true(all(c("decile", "edge_mean", "roi", "n") %in% names(roi)))
  expect_equal(nrow(roi), 10)
})

test_that("metric_sharpness_decomposition returns Brier decomposition", {
  set.seed(42)
  pred <- runif(200)
  actual <- rbinom(200, 1, pred)
  sharp <- metric_sharpness_decomposition(pred, actual)
  expect_true(is.list(sharp))
  expect_true(all(c("brier", "reliability", "resolution", "uncertainty") %in% names(sharp)))
  ## Brier = reliability - resolution + uncertainty (approximately)
  recon <- sharp$reliability - sharp$resolution + sharp$uncertainty
  expect_equal(sharp$brier, recon, tolerance = 0.02)
})

test_that("metric_paired_comparison returns valid comparison", {
  set.seed(42)
  n <- 100
  actual <- rbinom(n, 1, 0.5)
  pred_a <- runif(n, 0.3, 0.7)
  pred_b <- runif(n, 0.3, 0.7)
  comp <- metric_paired_comparison(pred_a, pred_b, actual, n_boot = 200, seed = 42)
  expect_true(is.list(comp))
  expect_true(all(c("n", "logloss_diff", "brier_diff", "logloss_p", "brier_p",
                     "a_better_logloss", "a_better_brier") %in% names(comp)))
  expect_equal(comp$n, n)
  expect_true(comp$logloss_p >= 0 && comp$logloss_p <= 1)
})

test_that("metric_paired_comparison returns NA for insufficient data", {
  comp <- metric_paired_comparison(c(0.5), c(0.6), c(1), n_boot = 10)
  expect_true(is.na(comp$logloss_diff))
})

test_that("metric_permutation_uplift returns valid p-value", {
  set.seed(42)
  n <- 50
  actual <- rbinom(n, 1, 0.5)
  pred_a <- plogis(rnorm(n, 0, 0.5))
  pred_b <- rep(0.5, n)  ## Uninformative baseline
  perm <- metric_permutation_uplift(pred_a, pred_b, actual, n_perm = 200, seed = 42)
  expect_true(is.list(perm))
  expect_true(all(c("n", "obs_diff", "p_value") %in% names(perm)))
  expect_true(perm$p_value >= 0 && perm$p_value <= 1)
})

test_that("evaluate_prediction_frame returns extended metrics", {
  set.seed(42)
  df <- tibble(
    pred = runif(100),
    actual = rbinom(100, 1, 0.5)
  )
  result <- evaluate_prediction_frame(df)
  expect_true(all(c("logloss", "brier", "ece", "mce", "directional_accuracy",
                     "calibration_slope", "calibration_intercept",
                     "sharpness_reliability", "sharpness_resolution",
                     "reliability") %in% names(result)))
  expect_s3_class(result$reliability, "tbl_df")
})

test_that("evaluate_multi_model returns per-model and comparison tables", {
  set.seed(42)
  n <- 100
  df <- tibble(
    actual = rbinom(n, 1, 0.5),
    model_raw = runif(n, 0.3, 0.7),
    model_cal = runif(n, 0.35, 0.65),
    market = runif(n, 0.4, 0.6),
    odds = ifelse(runif(n) > 0.5, sample(100:200, n, replace = TRUE), -sample(100:200, n, replace = TRUE))
  )
  result <- evaluate_multi_model(df, actual_col = "actual",
    model_cols = c("model_raw", "model_cal", "market"),
    odds_col = "odds", n_boot = 100)
  expect_true(is.list(result))
  expect_s3_class(result$per_model, "tbl_df")
  expect_equal(nrow(result$per_model), 3)
  expect_s3_class(result$comparisons, "tbl_df")
  expect_true(nrow(result$comparisons) > 0)  ## 3 choose 2 = 3 pairs
  expect_s3_class(result$roi, "tbl_df")
  expect_s3_class(result$precision_at_k, "tbl_df")
})
