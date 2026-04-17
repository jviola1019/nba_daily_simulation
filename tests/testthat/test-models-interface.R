## Tests — Model shootout wrappers common interface (Sprint 24)

test_that("shootout feature prep drops NA prob rows and fills missing cols", {
  df <- tibble::tibble(
    stat = c("points", "points", "rebounds"),
    prob_over = c(0.55, NA, 0.48),
    market_prob_over = c(0.52, 0.50, 0.49),
    line = c(20.5, 22, 8.5),
    projected_minutes = c(32, 30, 28),
    n_games = c(40, 38, 35),
    actual_over = c(1, 0, 1)
  )
  prepped <- .shootout_prep_frame(df, require_target = TRUE)
  expect_equal(nrow(prepped), 2L)  ## NA prob_over row dropped
  for (cc in SHOOTOUT_FEATURE_COLS) {
    expect_true(cc %in% names(prepped))
    expect_true(all(is.finite(prepped[[cc]])))
  }
})

.make_toy_df <- function(n = 200L, seed = 1L) {
  set.seed(seed)
  tibble::tibble(
    stat = "points",
    prob_over = runif(n, 0.4, 0.6),
    market_prob_over = runif(n, 0.45, 0.55),
    line = sample(seq(15, 30, 0.5), n, replace = TRUE),
    projected_minutes = runif(n, 20, 36),
    n_games = sample(30:70, n, replace = TRUE),
    context_point_diff = rnorm(n, 0, 6),
    context_total_points = runif(n, 205, 240),
    context_rest_days = sample(0:4, n, replace = TRUE),
    context_minutes_recent_mean = runif(n, 20, 36),
    actual_over = rbinom(n, 1, 0.5)
  )
}

test_that("negbin_copula wrapper is pass-through", {
  df <- .make_toy_df()
  m <- fit_model_negbin_copula(df, "points")
  p <- predict_prob_over_negbin_copula(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
  expect_true(all(p >= 0 & p <= 1))
})

test_that("glm wrapper fits and predicts within [0,1]", {
  df <- .make_toy_df(n = 300L)
  m <- fit_model_glm(df, "points")
  expect_false(is.null(m$fit))
  p <- predict_prob_over_glm(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
  expect_true(all(p > 0 & p < 1))
})

test_that("glm wrapper falls back when training set is tiny", {
  df <- .make_toy_df(n = 20L)
  m <- fit_model_glm(df, "points")
  expect_true(is.null(m$fit))
  p <- predict_prob_over_glm(m, df)
  expect_equal(length(p), nrow(df))
})

test_that("gbm wrapper either fits or degrades gracefully", {
  skip_if_not_installed("gbm")
  df <- .make_toy_df(n = 400L)
  m <- fit_model_gbm(df, "points")
  p <- predict_prob_over_gbm(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
  expect_true(all(p > 0 & p < 1))
})

test_that("xgboost wrapper either fits or degrades gracefully", {
  skip_if_not_installed("xgboost")
  df <- .make_toy_df(n = 400L)
  m <- fit_model_xgboost(df, "points")
  p <- predict_prob_over_xgboost(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
  expect_true(all(p > 0 & p < 1))
})

test_that("shootout wrappers still return values when gbm/xgboost missing", {
  df <- .make_toy_df(n = 400L)
  m_gbm <- fit_model_gbm(df, "points")
  p_gbm <- predict_prob_over_gbm(m_gbm, df)
  expect_equal(length(p_gbm), nrow(df))
  expect_true(all(is.finite(p_gbm)))

  m_xgb <- fit_model_xgboost(df, "points")
  p_xgb <- predict_prob_over_xgboost(m_xgb, df)
  expect_equal(length(p_xgb), nrow(df))
  expect_true(all(is.finite(p_xgb)))
})

test_that("run_model_shootout produces long frame with all requested models", {
  base <- .make_toy_df(n = 50L)
  dates <- seq.Date(from = as.Date("2026-01-01"),
                    by = "day", length.out = 80L)
  rows <- do.call(rbind, lapply(dates, function(d) {
    x <- .make_toy_df(n = 25L, seed = as.integer(d))
    x$game_date <- d
    x$player_id <- sprintf("p%03d", seq_len(nrow(x)))
    x
  }))

  models <- list(
    negbin_copula = list(fit = fit_model_negbin_copula,
                         predict = predict_prob_over_negbin_copula),
    glm = list(fit = fit_model_glm,
               predict = predict_prob_over_glm)
  )

  out <- run_model_shootout(
    backtest_df = rows,
    stats = "points",
    models = models,
    initial_window_days = 30L,
    assess_window_days = 14L,
    step_days = 14L,
    log_fn = function(...) invisible(NULL)
  )
  expect_true(nrow(out) > 0L)
  expect_true(all(c("fold", "stat", "model", "game_date",
                    "prob_over_model", "actual_over") %in% names(out)))
  expect_true(all(sort(unique(out$model)) == c("glm", "negbin_copula")))
  expect_true(all(is.finite(out$prob_over_model)))
  expect_true(all(out$prob_over_model >= 0 & out$prob_over_model <= 1))
})
