context("Evaluation script")

library(testthat)

test_that("evaluate_model script generates deterministic latest artifacts", {
  script_path <- file.path(project_root, "scripts", "evaluate_model.R")
  skip_if_not(file.exists(script_path))

  old_flag <- Sys.getenv("EVALUATE_MODEL_SOURCE_ONLY", unset = NA_character_)
  on.exit({
    if (is.na(old_flag)) Sys.unsetenv("EVALUATE_MODEL_SOURCE_ONLY") else Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = old_flag)
  }, add = TRUE)
  Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = "true")
  source(script_path, local = .GlobalEnv)

  td <- tempfile("eval_model_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  bt_dir <- file.path(td, "backtest")
  out_dir <- file.path(td, "eval_latest")
  dir.create(bt_dir, recursive = TRUE, showWarnings = FALSE)

  set.seed(7)
  n <- 240
  d <- seq.Date(as.Date("2026-01-01"), by = "day", length.out = 24)
  game_date <- rep(d, each = n / length(d))
  market_prob <- pmin(pmax(runif(n, 0.25, 0.75), 1e-4), 1 - 1e-4)
  model_prob <- pmin(pmax(market_prob + rnorm(n, 0, 0.08), 1e-4), 1 - 1e-4)
  blended_prob <- pmin(pmax(0.6 * market_prob + 0.4 * model_prob, 1e-4), 1 - 1e-4)
  actual <- rbinom(n, 1, model_prob)

  bt <- tibble::tibble(
    game_date = game_date,
    game_id = paste0("g", seq_len(n)),
    event_id = paste0("e", seq_len(n)),
    player_id = paste0("p", seq_len(n)),
    player_name = paste("Player", seq_len(n)),
    team = sample(c("BOS", "LAL", "MIA", "DEN"), n, replace = TRUE),
    away_team = sample(c("BOS", "LAL", "MIA", "DEN"), n, replace = TRUE),
    stat = sample(c("points", "rebounds", "assists"), n, replace = TRUE),
    line = round(runif(n, 5, 30), 1),
    over_odds = sample(c(-120, -110, -105, 100, 115), n, replace = TRUE),
    under_odds = sample(c(-120, -110, -105, 100, 115), n, replace = TRUE),
    prob_over = model_prob,
    prob_over_cal = model_prob,
    blended_prob_over = blended_prob,
    market_prob_over = market_prob,
    actual_over = actual,
    actual_push = 0L
  )
  utils::write.csv(bt, file.path(bt_dir, "walk_forward_2026-01-01_2026-01-24.csv"), row.names = FALSE)

  res1 <- run_eval(
    start_date = as.Date("2026-01-01"),
    end_date = as.Date("2026-01-24"),
    out_dir = out_dir,
    cv = "walk_forward",
    backtest_dir = bt_dir,
    keep_history = FALSE
  )
  res2 <- run_eval(
    start_date = as.Date("2026-01-01"),
    end_date = as.Date("2026-01-24"),
    out_dir = out_dir,
    cv = "walk_forward",
    backtest_dir = bt_dir,
    keep_history = FALSE
  )

  expect_true(file.exists(file.path(out_dir, "metrics_summary.csv")))
  expect_true(file.exists(file.path(out_dir, "metrics_by_bucket.csv")))
  expect_true(file.exists(file.path(out_dir, "calibration_plot_data.csv")))
  expect_true(file.exists(file.path(out_dir, "model_comparison.csv")))
  expect_true(file.exists(file.path(out_dir, "stat_tests.csv")))
  expect_true(file.exists(file.path(out_dir, "eval_context_latest.txt")))
  expect_true(file.exists(file.path(out_dir, "eval_report_latest.html")))
  expected_files <- sort(c(
    "metrics_summary.csv",
    "metrics_by_bucket.csv",
    "calibration_plot_data.csv",
    "model_comparison.csv",
    "stat_tests.csv",
    "eval_context_latest.txt",
    "eval_report_latest.html"
  ))
  expect_equal(sort(list.files(out_dir)), expected_files)

  expect_equal(as.integer(res1$rows), as.integer(res2$rows))
  expect_gt(nrow(res1$summary), 0)
  expect_gt(nrow(res1$model_comparison), 0)
  expect_gt(nrow(res1$stat_tests), 0)
  expect_true(any(res1$summary$section == "permutation_tests"))
  expect_true(any(res1$summary$section == "anova_diagnostics"))

  market_brier_manual <- mean((bt$market_prob_over - bt$actual_over)^2)
  market_brier_reported <- res1$summary %>%
    dplyr::filter(section == "core_metrics", entity == "market", metric == "brier") %>%
    dplyr::slice(1) %>%
    dplyr::pull(value)
  expect_equal(as.numeric(market_brier_reported), as.numeric(market_brier_manual), tolerance = 1e-10)
})

test_that("time splits in evaluate_model are leakage-safe", {
  script_path <- file.path(project_root, "scripts", "evaluate_model.R")
  skip_if_not(file.exists(script_path))

  old_flag <- Sys.getenv("EVALUATE_MODEL_SOURCE_ONLY", unset = NA_character_)
  on.exit({
    if (is.na(old_flag)) Sys.unsetenv("EVALUATE_MODEL_SOURCE_ONLY") else Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = old_flag)
  }, add = TRUE)
  Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = "true")
  source(script_path, local = .GlobalEnv)

  d <- seq.Date(as.Date("2026-01-01"), by = "day", length.out = 30)
  df <- tibble::tibble(
    game_date = rep(d, each = 8),
    actual_over = rep(c(0, 1), length.out = 240),
    p_market = rep(0.5, 240),
    p_model_raw = rep(0.5, 240),
    p_model_cal = rep(0.5, 240),
    p_blended = rep(0.5, 240),
    line = rep(20, 240),
    stat_type = rep("points", 240)
  )
  splits <- build_splits(df, cv = "blocked_kfold", k = 5L)
  expect_true(length(splits) > 0)
  expect_true(isTRUE(check_no_leakage(df, splits)))
})
