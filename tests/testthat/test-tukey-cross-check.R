test_that("Tukey HSD cross-check agrees with clear fold-level Brier ordering", {
  set.seed(16)
  fold_stats <- tibble::tibble(
    model = rep(c("challenger_a", "baseline"), each = 20),
    brier = c(rnorm(20, 0.18, 0.005), rnorm(20, 0.24, 0.005))
  )
  fit <- stats::aov(brier ~ model, data = fold_stats)
  tk <- TukeyHSD(fit, conf.level = 0.95)$model
  expect_true(any(tk[, "p adj"] <= 0.05))
  expect_lt(mean(fold_stats$brier[fold_stats$model == "challenger_a"]),
            mean(fold_stats$brier[fold_stats$model == "baseline"]))
})

