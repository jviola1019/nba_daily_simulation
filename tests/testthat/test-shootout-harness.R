## Sprint 15 Track 3 — shootout-harness determinism.
## Given a fixed seed and a fixed synthetic backtest, run_model_shootout
## must produce the same per-row output across two invocations. Non-
## determinism in the harness would corrupt every bootstrap CI downstream.

context("Shootout harness determinism (Sprint 15)")

library(testthat)

.make_synth_backtest <- function(n_players = 40L, n_days = 50L, seed = 20260423L) {
  set.seed(seed)
  players <- sprintf("p%03d", seq_len(n_players))
  dates <- seq.Date(as.Date("2026-01-01"), by = "day", length.out = n_days)
  rows <- lapply(dates, function(d) {
    m <- sample(15:25, 1)
    tibble::tibble(
      game_date = d,
      stat = "points",
      player_id = sample(players, m, replace = FALSE),
      prob_over = runif(m, 0.4, 0.6),
      market_prob_over = runif(m, 0.45, 0.55),
      line = sample(seq(15, 30, 0.5), m, replace = TRUE),
      projected_minutes = runif(m, 20, 36),
      n_games = sample(30:70, m, replace = TRUE),
      context_point_diff = rnorm(m, 0, 6),
      context_total_points = runif(m, 205, 240),
      context_rest_days = sample(0:4, m, replace = TRUE),
      context_minutes_recent_mean = runif(m, 20, 36),
      actual_over = rbinom(m, 1, 0.5)
    )
  })
  do.call(rbind, rows)
}

test_that("run_model_shootout is deterministic under a fixed seed", {
  skip_if_not(exists("run_model_shootout", mode = "function"))
  df <- .make_synth_backtest()

  models <- list(
    negbin_copula = list(fit = fit_model_negbin_copula,
                         predict = predict_prob_over_negbin_copula),
    glm = list(fit = fit_model_glm, predict = predict_prob_over_glm)
  )

  set.seed(20260423L)
  a <- run_model_shootout(
    backtest_df = df, stats = "points", models = models,
    initial_window_days = 20L, assess_window_days = 10L, step_days = 10L,
    log_fn = function(...) invisible(NULL)
  )
  set.seed(20260423L)
  b <- run_model_shootout(
    backtest_df = df, stats = "points", models = models,
    initial_window_days = 20L, assess_window_days = 10L, step_days = 10L,
    log_fn = function(...) invisible(NULL)
  )
  expect_equal(nrow(a), nrow(b))
  key <- c("fold", "game_date", "player_id", "line", "model")
  a2 <- a[do.call(order, a[, key]), , drop = FALSE]
  b2 <- b[do.call(order, b[, key]), , drop = FALSE]
  expect_equal(a2$prob_over_model, b2$prob_over_model, tolerance = 1e-10)
})

test_that("challenger wrappers integrate with the harness", {
  skip_if_not(exists("run_model_shootout", mode = "function"))
  skip_if_not(exists("fit_model_hier_nb", mode = "function"))
  skip_if_not(exists("fit_model_dyn_form", mode = "function"))
  df <- .make_synth_backtest(n_players = 30L, n_days = 60L)

  models <- list(
    negbin_copula = list(fit = fit_model_negbin_copula,
                         predict = predict_prob_over_negbin_copula),
    hier_nb = list(fit = fit_model_hier_nb,
                   predict = predict_prob_over_hier_nb),
    dyn_form = list(fit = fit_model_dyn_form,
                    predict = predict_prob_over_dyn_form)
  )
  out <- run_model_shootout(
    backtest_df = df, stats = "points", models = models,
    initial_window_days = 25L, assess_window_days = 10L, step_days = 10L,
    log_fn = function(...) invisible(NULL)
  )
  expect_true(nrow(out) > 0L)
  expect_true(all(c("negbin_copula", "hier_nb", "dyn_form") %in% unique(out$model)))
  expect_true(all(out$prob_over_model >= 0 & out$prob_over_model <= 1))
})
