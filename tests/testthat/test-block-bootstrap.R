test_that("block bootstrap returns gate CI with block metadata", {
  skip_if_not(exists("metric_paired_comparison_block", mode = "function"))
  set.seed(16)
  n <- 220
  actual <- rbinom(n, 1, 0.5)
  err <- as.numeric(arima.sim(list(ar = 0.85), n = n, sd = 0.03))
  pred_a <- pmin(pmax(0.52 + err, 0.01), 0.99)
  pred_b <- rep(0.50, n)
  dates <- as.Date("2026-01-01") + seq_len(n) %/% 10
  iid <- metric_paired_comparison(pred_a, pred_b, actual, n_boot = 200, seed = 16)
  block <- metric_paired_comparison_block(pred_a, pred_b, actual, dates = dates,
                                          n_boot = 200, seed = 16,
                                          block_length = 14, block_mode = "date")
  expect_equal(block$block_mode, "date")
  expect_equal(block$block_length, 14)
  expect_true(is.finite(block$brier_ci_hi))
  expect_gte((block$brier_ci_hi - block$brier_ci_lo), 0)
  expect_true(is.finite(iid$brier_ci_hi))
})

