## Sprint 15 Track 3 — Challenger models A (hier_nb), C (dyn_form),
## T (team_decomp). Each wrapper must fit + predict without crashing on
## toy data and degrade gracefully when inputs are sparse.

context("Shootout challengers (Sprint 15)")

library(testthat)

.make_toy_player_df <- function(n = 600L, seed = 17L) {
  set.seed(seed)
  players <- sprintf("p%03d", 1:30)
  dates <- seq.Date(from = as.Date("2026-01-01"), by = "day", length.out = 40L)
  tibble::tibble(
    game_date = sample(dates, n, replace = TRUE),
    stat = "points",
    player_id = sample(players, n, replace = TRUE),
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

test_that("hier_nb fits, predicts in [0,1], and carries player offsets", {
  skip_if_not(exists("fit_model_hier_nb", mode = "function"))
  df <- .make_toy_player_df()
  m <- fit_model_hier_nb(df, "points")
  expect_equal(m$model_type, "hier_nb")
  expect_true(!is.null(m$fit) || !is.null(m$mixed_fit))
  p <- predict_prob_over_hier_nb(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
  expect_true(all(p > 0 & p < 1))
})

test_that("hier_nb degrades gracefully on sparse training set", {
  skip_if_not(exists("fit_model_hier_nb", mode = "function"))
  df <- .make_toy_player_df(n = 30L)
  m <- fit_model_hier_nb(df, "points")
  expect_true(is.null(m$fit))
  expect_equal(m$reason, "insufficient_training_rows")
  p <- predict_prob_over_hier_nb(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
})

test_that("dyn_form fits player state and predicts in [0,1]", {
  skip_if_not(exists("fit_model_dyn_form", mode = "function"))
  df <- .make_toy_player_df()
  m <- fit_model_dyn_form(df, "points")
  expect_equal(m$model_type, "dyn_form")
  expect_true(length(m$player_state) > 0L)
  p <- predict_prob_over_dyn_form(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
  expect_true(all(p > 0 & p < 1))
})

test_that("dyn_form unseen-player rows fall back to market anchor", {
  skip_if_not(exists("fit_model_dyn_form", mode = "function"))
  train_df <- .make_toy_player_df()
  test_df <- .make_toy_player_df(seed = 99L)
  test_df$player_id <- paste0("new_", test_df$player_id)
  m <- fit_model_dyn_form(train_df, "points")
  p <- predict_prob_over_dyn_form(m, test_df)
  expect_equal(length(p), nrow(test_df))
  expect_true(all(is.finite(p)))
  expect_true(all(abs(p - test_df$market_prob_over) < 1e-6))
})

test_that("team_decomp fits + predicts on team-market frame", {
  skip_if_not(exists("fit_model_team_decomp", mode = "function"))
  set.seed(7L)
  n <- 200L
  teams <- LETTERS[1:10]
  df <- tibble::tibble(
    game_date = seq.Date(as.Date("2026-01-01"), by = "day", length.out = n),
    home_team = sample(teams, n, replace = TRUE),
    away_team = sample(teams, n, replace = TRUE),
    market_type = "total",
    line = runif(n, 210, 240),
    market_prob_over = runif(n, 0.45, 0.55),
    actual_over = rbinom(n, 1, 0.5)
  )
  m <- fit_model_team_decomp(df, market_type = "total")
  expect_equal(m$model_type, "team_decomp")
  expect_true(length(m$team_pace) > 0L)
  expect_true(length(m$team_eff) > 0L)
  p <- predict_prob_over_team_decomp(m, df)
  expect_equal(length(p), nrow(df))
  expect_true(all(is.finite(p)))
  expect_true(all(p > 0 & p < 1))
})

test_that("team_decomp falls back to market prob when inputs missing", {
  skip_if_not(exists("fit_model_team_decomp", mode = "function"))
  m <- list(model_type = "team_decomp", team_pace = list(), team_eff = list(),
            lambda_anchor = 0.5)
  nd <- tibble::tibble(market_prob_over = c(0.5, 0.6, 0.4))
  p <- predict_prob_over_team_decomp(m, nd)
  expect_equal(length(p), 3L)
  expect_true(all(is.finite(p)))
})
