## =============================================================================
## Scope 1c — Production Model Dispatcher Regression Tests
## =============================================================================
## Locks the four properties the plan requires:
##  1. dispatch_prop_model_name() honours MODEL_SELECTION_PER_STAT and defaults
##     to negbin_copula for unlisted stats.
##  2. fit_glm_prod_from_backtest() rejects sign-reversed fits (catches the
##     -0.108 cal_slope regression at the unit level).
##  3. predict_prob_over_glm_prod() is monotone-increasing in prob_over on a
##     synthetic frame where actual_over tracks prob_over — the sign-lock test.
##  4. apply_prop_model_dispatch() falls back silently (leaves prob_over
##     untouched) when the GLM fit is absent/broken.
## =============================================================================

context("Scope 1 — production model dispatcher")

.make_synth_backtest <- function(n = 600, stat = "points",
                                 slope_sign = +1, seed = 17L) {
  set.seed(seed)
  prob_over <- runif(n, 0.15, 0.85)
  market_prob_over <- pmin(pmax(prob_over + rnorm(n, 0, 0.03), 0.05), 0.95)
  line <- runif(n, 5, 35)
  projected_minutes <- runif(n, 18, 38)
  n_games <- sample(5:70, n, replace = TRUE)
  ## actual_over aligns with prob_over when slope_sign=+1 (monotone correct),
  ## and inverts when slope_sign=-1 (engineered sign reversal).
  lin <- slope_sign * 6 * (prob_over - 0.5)
  p_true <- plogis(lin)
  actual_over <- rbinom(n, 1, p_true)
  tibble::tibble(
    game_date = as.Date("2026-04-14") - sample.int(40, n, replace = TRUE),
    stat = stat,
    prob_over = prob_over,
    market_prob_over = market_prob_over,
    line = line,
    projected_minutes = projected_minutes,
    n_games = n_games,
    actual_over = actual_over
  )
}

test_that("dispatch_prop_model_name honours config and defaults to negbin_copula", {
  skip_if_not(exists("dispatch_prop_model_name", mode = "function"),
              "model_prod.R not sourced")

  old_cfg <- if (exists("MODEL_SELECTION_PER_STAT", inherits = TRUE)) {
    get("MODEL_SELECTION_PER_STAT", inherits = TRUE)
  } else NULL
  on.exit({
    if (is.null(old_cfg)) {
      if (exists("MODEL_SELECTION_PER_STAT", envir = .GlobalEnv, inherits = FALSE)) {
        rm("MODEL_SELECTION_PER_STAT", envir = .GlobalEnv)
      }
    } else {
      assign("MODEL_SELECTION_PER_STAT", old_cfg, envir = .GlobalEnv)
    }
  }, add = TRUE)

  assign("MODEL_SELECTION_PER_STAT",
         list(points = "glm", rebounds = "glm", assists = "glm"),
         envir = .GlobalEnv)

  expect_equal(dispatch_prop_model_name("points"), "glm")
  expect_equal(dispatch_prop_model_name("Rebounds"), "glm")
  expect_equal(dispatch_prop_model_name("threes"), "negbin_copula")
  expect_equal(dispatch_prop_model_name("pra"), "negbin_copula")
})

test_that("GLM prod fitter rejects a sign-reversed fit", {
  skip_if_not(exists("fit_glm_prod_from_backtest", mode = "function"),
              "model_prod.R not sourced")

  bad_bt <- .make_synth_backtest(n = 800, slope_sign = -1)
  csv <- tempfile(fileext = ".csv")
  write.csv(bad_bt, csv, row.names = FALSE)

  model <- fit_glm_prod_from_backtest("points", csv_path = csv,
                                      window_days = 90, min_rows = 100)
  expect_false(isTRUE(model$sign_ok))
  expect_true(is.finite(model$prob_over_beta))
  expect_lte(model$prob_over_beta, 0)
  expect_match(model$reason, "non_positive")
})

test_that("GLM prod predict is monotone-increasing in prob_over (sign-lock)", {
  skip_if_not(exists("predict_prob_over_glm_prod", mode = "function"),
              "model_prod.R not sourced")

  good_bt <- .make_synth_backtest(n = 1200, slope_sign = +1)
  csv <- tempfile(fileext = ".csv")
  write.csv(good_bt, csv, row.names = FALSE)

  model <- fit_glm_prod_from_backtest("points", csv_path = csv,
                                      window_days = 90, min_rows = 100)
  expect_true(isTRUE(model$sign_ok))
  expect_gt(model$prob_over_beta, 0)

  probe <- tibble::tibble(
    stat = "points",
    prob_over = seq(0.15, 0.85, length.out = 20),
    market_prob_over = 0.5,
    line = 20,
    projected_minutes = 30,
    n_games = 40
  )
  preds <- predict_prob_over_glm_prod(model, probe)
  expect_length(preds, 20L)
  expect_true(all(preds > 0 & preds < 1))
  ## Monotone-increasing: every successive prediction must be >= the prior.
  expect_true(all(diff(preds) >= 0))
  ## Strictly increasing end-to-end (catches constant-output regressions).
  expect_gt(preds[20] - preds[1], 0.05)
})

test_that("apply_prop_model_dispatch falls back silently when GLM is unavailable", {
  skip_if_not(exists("apply_prop_model_dispatch", mode = "function"),
              "model_prod.R not sourced")

  old_cfg <- if (exists("MODEL_SELECTION_PER_STAT", inherits = TRUE)) {
    get("MODEL_SELECTION_PER_STAT", inherits = TRUE)
  } else NULL
  on.exit({
    if (is.null(old_cfg)) {
      if (exists("MODEL_SELECTION_PER_STAT", envir = .GlobalEnv, inherits = FALSE)) {
        rm("MODEL_SELECTION_PER_STAT", envir = .GlobalEnv)
      }
    } else {
      assign("MODEL_SELECTION_PER_STAT", old_cfg, envir = .GlobalEnv)
    }
    if (exists(".prod_model_cache")) rm(list = ls(.prod_model_cache), envir = .prod_model_cache)
  }, add = TRUE)

  assign("MODEL_SELECTION_PER_STAT",
         list(points = "glm"),
         envir = .GlobalEnv)

  ## Poison the cache with a broken model — dispatcher must detect and bail.
  broken <- list(stat = "points", fit = NULL, sign_ok = FALSE, reason = "forced")
  assign("points", broken, envir = .prod_model_cache)

  df <- tibble::tibble(
    stat = "points",
    prob_over = c(0.3, 0.5, 0.7),
    market_prob_over = c(0.5, 0.5, 0.5),
    line = 20, projected_minutes = 30, n_games = 40
  )
  out <- apply_prop_model_dispatch(df, stat_col = "stat")
  ## Pass-through: prob_over unchanged.
  expect_equal(out$prob_over, df$prob_over)
})

test_that("apply_prop_model_dispatch leaves unlisted stats untouched", {
  skip_if_not(exists("apply_prop_model_dispatch", mode = "function"),
              "model_prod.R not sourced")

  old_cfg <- if (exists("MODEL_SELECTION_PER_STAT", inherits = TRUE)) {
    get("MODEL_SELECTION_PER_STAT", inherits = TRUE)
  } else NULL
  on.exit({
    if (is.null(old_cfg)) {
      if (exists("MODEL_SELECTION_PER_STAT", envir = .GlobalEnv, inherits = FALSE)) {
        rm("MODEL_SELECTION_PER_STAT", envir = .GlobalEnv)
      }
    } else {
      assign("MODEL_SELECTION_PER_STAT", old_cfg, envir = .GlobalEnv)
    }
  }, add = TRUE)

  assign("MODEL_SELECTION_PER_STAT", list(points = "glm"), envir = .GlobalEnv)

  df <- tibble::tibble(
    stat = c("threes", "pra", "steals"),
    prob_over = c(0.4, 0.55, 0.6),
    market_prob_over = c(0.5, 0.5, 0.5),
    line = c(2.5, 30, 1.5),
    projected_minutes = 30,
    n_games = 40
  )
  out <- apply_prop_model_dispatch(df, stat_col = "stat")
  expect_equal(out$prob_over, df$prob_over)
})
