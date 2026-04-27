test_that("BH correction helper adds adjusted p-value columns", {
  skip_if_not(exists("metric_apply_bh", mode = "function"))
  df <- tibble::tibble(boot_brier_p = c(0.001, 0.02, 0.20), dm_p = c(0.01, 0.04, 0.80))
  out <- metric_apply_bh(df, c("boot_brier_p", "dm_p"))
  expect_true(all(c("boot_brier_p_bh", "dm_p_bh") %in% names(out)))
  expect_gte(out$boot_brier_p_bh[2], out$boot_brier_p[2])
})

test_that("HLN and Yates corrections are surfaced", {
  skip_if_not(exists("metric_diebold_mariano", mode = "function"))
  dm_small <- metric_diebold_mariano(rep(0.55, 80), rep(0.50, 80), rbinom(80, 1, 0.55))
  dm_big <- metric_diebold_mariano(rep(0.55, 180), rep(0.50, 180), rbinom(180, 1, 0.55))
  expect_equal(attr(dm_small, "method"), "HLN_t")
  expect_equal(attr(dm_big, "method"), "normal")

  actual <- c(rep(1, 35), rep(0, 35))
  before <- c(rep(0.7, 20), rep(0.3, 15), rep(0.7, 30), rep(0.3, 5))
  after <- c(rep(0.3, 20), rep(0.7, 15), rep(0.3, 5), rep(0.7, 30))
  mc <- metric_mcnemar(before, after, actual)
  expect_true(is.logical(attr(mc, "correct")) || is.na(attr(mc, "correct")))
})
