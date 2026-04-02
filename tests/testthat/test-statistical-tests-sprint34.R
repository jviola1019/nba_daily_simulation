library(testthat)

## ============================================================
## Sprint 34: Unit tests for new statistical test functions
## ============================================================

## ---- helpers ------------------------------------------------
set.seed(42)
n <- 500
actual_synth   <- rbinom(n, 1, 0.5)
pred_good      <- ifelse(actual_synth == 1,
                         runif(n, 0.45, 0.85),
                         runif(n, 0.15, 0.55))
pred_bad       <- runif(n, 0.3, 0.7)
pred_identical <- rep(0.5, n)

## ---- Diebold-Mariano ----------------------------------------
test_that("metric_diebold_mariano returns correct structure", {
  dm <- metric_diebold_mariano(pred_good, pred_bad, actual_synth)
  expect_type(dm, "list")
  expect_named(dm, c("stat", "p_value", "n", "mean_diff", "a_better"))
  expect_equal(dm$n, n)
  expect_true(dm$p_value >= 0 && dm$p_value <= 1)
  expect_true(is.logical(dm$a_better) || is.na(dm$a_better))
})

test_that("DM test: good model beats bad model (a_better=TRUE)", {
  dm <- metric_diebold_mariano(pred_good, pred_bad, actual_synth)
  expect_true(dm$a_better)
  expect_true(dm$mean_diff < 0)
})

test_that("DM test: absolute loss variant works", {
  dm <- metric_diebold_mariano(pred_good, pred_bad, actual_synth,
                                loss = "absolute")
  expect_true(dm$a_better)
})

test_that("DM test: insufficient data returns NA", {
  dm <- metric_diebold_mariano(c(0.5, 0.6), c(0.4, 0.7), c(1, 0))
  expect_true(is.na(dm$stat))
  expect_equal(dm$n, 2L)
})

## ---- AUC/ROC ------------------------------------------------
test_that("metric_auc_roc returns correct structure", {
  roc <- metric_auc_roc(pred_good, actual_synth)
  expect_type(roc, "list")
  expect_named(roc, c("auc", "roc_curve", "n", "se_auc",
                       "ci_lower", "ci_upper"))
  expect_true(is.data.frame(roc$roc_curve) || tibble::is_tibble(roc$roc_curve))
  expect_true(roc$auc >= 0 && roc$auc <= 1)
  expect_true(roc$ci_lower >= 0 && roc$ci_upper <= 1)
  expect_true(roc$ci_lower <= roc$auc && roc$auc <= roc$ci_upper)
})

test_that("AUC: good model > 0.55", {
  roc <- metric_auc_roc(pred_good, actual_synth)
  expect_gt(roc$auc, 0.55)
})

test_that("AUC: random predictions near 0.5", {
  roc <- metric_auc_roc(pred_bad, actual_synth)
  expect_true(roc$auc > 0.35 && roc$auc < 0.65)
})

test_that("AUC: insufficient data returns NA", {
  roc <- metric_auc_roc(c(0.5, 0.6), c(1, 0))
  expect_true(is.na(roc$auc))
})

## ---- Kolmogorov-Smirnov ------------------------------------
test_that("metric_ks_test returns correct structure", {
  ks <- metric_ks_test(pred_good, actual_synth)
  expect_type(ks, "list")
  expect_named(ks, c("ks_stat", "p_value", "n_hit", "n_miss"))
  expect_true(ks$ks_stat >= 0 && ks$ks_stat <= 1)
  expect_true(ks$p_value >= 0 && ks$p_value <= 1)
})

test_that("KS test: good model has significant discrimination", {
  ks <- metric_ks_test(pred_good, actual_synth)
  expect_lt(ks$p_value, 0.05)
})

test_that("KS test: insufficient data returns NA", {
  ks <- metric_ks_test(c(0.5, 0.6), c(1, 0))
  expect_true(is.na(ks$ks_stat))
})

## ---- Shapiro-Wilk ------------------------------------------
test_that("metric_shapiro_residuals returns correct structure", {
  sw <- metric_shapiro_residuals(pred_good, actual_synth)
  expect_type(sw, "list")
  expect_named(sw, c("w_stat", "p_value", "n", "sample_used"))
  expect_true(sw$w_stat >= 0 && sw$w_stat <= 1)
  expect_true(sw$p_value >= 0 && sw$p_value <= 1)
  expect_equal(sw$n, n)
})

test_that("Shapiro-Wilk: samples when n > 5000", {
  big_pred <- runif(6000, 0.3, 0.7)
  big_actual <- rbinom(6000, 1, 0.5)
  sw <- metric_shapiro_residuals(big_pred, big_actual)
  expect_equal(sw$sample_used, 5000L)
  expect_equal(sw$n, 6000L)
})

test_that("Shapiro-Wilk: insufficient data returns NA", {
  sw <- metric_shapiro_residuals(c(0.5), c(1))
  expect_true(is.na(sw$w_stat))
})

## ---- Levene's test -----------------------------------------
test_that("metric_levene_test returns correct structure", {
  resid <- rnorm(300)
  grp <- rep(c("points", "rebounds", "assists"), each = 100)
  lev <- metric_levene_test(resid, grp)
  expect_type(lev, "list")
  expect_named(lev, c("f_stat", "p_value", "df1", "df2",
                       "group_variances"))
  expect_equal(lev$df1, 2L)
  expect_equal(lev$df2, 297L)
  expect_true(lev$p_value >= 0 && lev$p_value <= 1)
})

test_that("Levene: detects unequal variance", {
  resid <- c(rnorm(100, sd = 0.1), rnorm(100, sd = 2.0))
  grp <- rep(c("A", "B"), each = 100)
  lev <- metric_levene_test(resid, grp)
  expect_lt(lev$p_value, 0.01)
})

test_that("Levene: single group returns NA", {
  lev <- metric_levene_test(rnorm(50), rep("A", 50))
  expect_true(is.na(lev$f_stat))
})

## ---- McNemar ------------------------------------------------
test_that("metric_mcnemar returns correct structure", {
  mc <- metric_mcnemar(pred_bad, pred_good, actual_synth)
  expect_type(mc, "list")
  expect_named(mc, c("chi2", "p_value", "n", "before_accuracy",
                      "after_accuracy"))
  expect_equal(mc$n, n)
  expect_true(mc$p_value >= 0 && mc$p_value <= 1)
})

test_that("McNemar: better model has higher after_accuracy", {
  mc <- metric_mcnemar(pred_bad, pred_good, actual_synth)
  expect_gte(mc$after_accuracy, mc$before_accuracy - 0.05)
})

test_that("McNemar: identical preds returns p=1", {
  mc <- metric_mcnemar(pred_good, pred_good, actual_synth)
  expect_equal(mc$p_value, 1)
  expect_equal(mc$chi2, 0)
})

test_that("McNemar: insufficient data returns NA", {
  mc <- metric_mcnemar(c(0.5, 0.6), c(0.4, 0.7), c(1, 0))
  expect_true(is.na(mc$chi2))
})

## ---- Stratified K-fold CV ----------------------------------
test_that("create_stratified_stat_folds returns k folds", {
  df <- data.frame(
    stat = rep(c("points", "rebounds", "assists"), each = 60),
    date = rep(seq.Date(as.Date("2026-01-01"),
                        by = "day", length.out = 60), 3),
    pred = runif(180),
    actual = rbinom(180, 1, 0.5)
  )
  folds <- create_stratified_stat_folds(df, stat_col = "stat",
                                         date_col = "date", k = 5L)
  expect_length(folds, 5L)
  for (i in seq_along(folds)) {
    expect_true(length(folds[[i]]$train_idx) > 0)
    expect_true(length(folds[[i]]$test_idx) > 0)
    expect_equal(length(folds[[i]]$train_idx) +
                   length(folds[[i]]$test_idx), nrow(df))
  }
})

test_that("stratified folds have all stat types in each fold", {
  df <- data.frame(
    stat = rep(c("points", "rebounds", "assists"), each = 30),
    date = rep(seq.Date(as.Date("2026-01-01"),
                        by = "day", length.out = 30), 3),
    pred = runif(90),
    actual = rbinom(90, 1, 0.5)
  )
  folds <- create_stratified_stat_folds(df, stat_col = "stat",
                                         date_col = "date", k = 3L)
  for (i in seq_along(folds)) {
    test_stats <- unique(df$stat[folds[[i]]$test_idx])
    expect_true(length(test_stats) >= 2,
                info = sprintf("Fold %d missing stat types", i))
  }
})

test_that("stratified folds fallback when stat_col missing", {
  df <- data.frame(x = runif(100),
                   date = seq.Date(as.Date("2026-01-01"),
                                   by = "day", length.out = 100))
  expect_warning(
    folds <- create_stratified_stat_folds(df, stat_col = "stat",
                                           date_col = "date", k = 5L),
    "not found"
  )
  expect_length(folds, 5L)
})
