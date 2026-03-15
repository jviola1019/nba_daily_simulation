context("Statistics report helpers")

library(testthat)

test_that("build_statistics_panel_data summarizes backtest metrics", {
  skip_if_not(exists("build_statistics_panel_data", mode = "function"))

  td <- tempfile("bt_")
  dir.create(td, recursive = TRUE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    game_date = as.Date(c("2026-01-10", "2026-01-11", "2026-01-12", "2026-01-13")),
    game_id = c("g1", "g2", "g3", "g4"),
    player_id = c("p1", "p2", "p3", "p4"),
    stat_type = c("points", "points", "rebounds", "assists"),
    line = c(20.5, 19.5, 8.5, 6.5),
    blended_prob_over = c(0.62, 0.55, 0.48, 0.58),
    actual_over = c(1, 0, 0, 1)
  )
  out_file <- file.path(td, "walk_forward_2026-01-01_2026-01-31.csv")
  utils::write.csv(bt, out_file, row.names = FALSE)

  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  assign("safe_load_player_logs", function(...) tibble::tibble(), envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_logs)) assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
  }, add = TRUE)

  stats <- build_statistics_panel_data(
    results = list(),
    run_date = as.Date("2026-02-16"),
    backtest_dir = td
  )

  expect_true(is.data.frame(stats$summary))
  expect_true(any(stats$summary$metric == "Accuracy"))
  expect_true(is.data.frame(stats$by_stat))
  expect_true(nrow(stats$by_stat) >= 1)
  expect_true(is.data.frame(stats$ttest))
})

test_that(".stats_backtest_metrics uses resolved non-push rows and published probability semantics by domain", {
  skip_if_not(exists(".stats_backtest_metrics", mode = "function"))

  bt <- tibble::tibble(
    game_date = as.Date(c("2026-01-10", "2026-01-11", "2026-01-12", "2026-01-13", "2026-01-14")),
    stat_type = c("points", "rebounds", "team_total", "spread", "points"),
    projection_domain = c("player_props", "player_props", "team_markets", "team_markets", "player_props"),
    actual_over = c(1, 0, 1, 0, 1),
    actual_push = c(0L, 0L, 0L, 0L, 1L),
    prob_over_recal = c(0.70, 0.40, 0.20, 0.80, 0.99),
    blended_prob_over = c(0.10, 0.20, 0.80, 0.30, 0.01)
  )

  out <- .stats_backtest_metrics(bt)
  expect_true(is.data.frame(out$summary))

  metric_map <- setNames(as.character(out$summary$value), as.character(out$summary$metric))
  expect_equal(as.integer(metric_map[["Backtest rows"]]), 5L)
  expect_equal(as.integer(metric_map[["Resolved outcomes"]]), 4L)
  expect_equal(as.numeric(metric_map[["Accuracy"]]), 1.0, tolerance = 1e-6)

  expected_pred <- c(0.70, 0.40, 0.80, 0.30) # player uses prob_over_recal; team uses blended_prob_over
  expected_actual <- c(1, 0, 1, 0)
  expected_brier <- mean((expected_pred - expected_actual)^2)
  expect_equal(as.numeric(metric_map[["Brier score"]]), expected_brier, tolerance = 1e-4)
})

test_that(".stats_anova_metrics returns significance rows with sufficient logs", {
  skip_if_not(exists(".stats_anova_metrics", mode = "function"))

  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  on.exit({
    if (!is.null(old_logs)) assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
  }, add = TRUE)

  set.seed(42)
  mock_logs <- tibble::tibble(
    game_id = paste0("g", rep(seq_len(220), each = 2)),
    game_date = as.Date("2025-10-15") + rep(seq_len(220), each = 2),
    player_id = paste0("p", seq_len(440)),
    player_name = paste("Player", seq_len(440)),
    team = rep(c("BOS", "LAL"), times = 220),
    points = c(rpois(220, 112), rpois(220, 107)),
    rebounds = c(rpois(220, 45), rpois(220, 42)),
    assists = c(rpois(220, 27), rpois(220, 24))
  )
  assign("safe_load_player_logs", function(...) mock_logs, envir = .GlobalEnv)

  out <- .stats_anova_metrics(run_date = as.Date("2026-02-16"))
  expect_true(is.data.frame(out))
  expect_true(nrow(out) >= 1)
  expect_true(all(c("test", "f_stat", "p_value", "significant_05") %in% names(out)))
})

test_that(".stats_ttest_metrics returns significance rows with sufficient data", {
  skip_if_not(exists(".stats_ttest_metrics", mode = "function"))

  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  on.exit({
    if (!is.null(old_logs)) assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
  }, add = TRUE)

  set.seed(123)
  mock_logs <- tibble::tibble(
    game_id = paste0("g", seq_len(300)),
    game_date = as.Date("2025-10-15") + seq_len(300),
    player_id = paste0("p", seq_len(300)),
    player_name = paste("Player", seq_len(300)),
    team = rep(c("BOS", "LAL"), length.out = 300),
    is_home = rep(c(TRUE, FALSE), length.out = 300),
    starter = rep(c(TRUE, FALSE), length.out = 300),
    points = c(rnorm(150, 24, 4), rnorm(150, 18, 4)),
    rebounds = rpois(300, 7),
    assists = rpois(300, 5)
  )
  assign("safe_load_player_logs", function(...) mock_logs, envir = .GlobalEnv)

  bt <- tibble::tibble(
    blended_prob_over = c(rep(0.65, 60), rep(0.42, 60)),
    actual_over = c(rep(1, 60), rep(0, 60))
  )

  out <- .stats_ttest_metrics(run_date = as.Date("2026-02-16"), bt_df = bt)
  expect_true(is.data.frame(out))
  expect_true(nrow(out) >= 1)
  expect_true(all(c("test", "t_stat", "p_value", "significant_05") %in% names(out)))
})

test_that("future run_date skips impossible historical log fetch in stats helpers", {
  skip_if_not(exists(".stats_anova_metrics", mode = "function"))

  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  called <- FALSE
  assign("safe_load_player_logs", function(...) {
    called <<- TRUE
    stop("should not be called for far-future stats run_date")
  }, envir = .GlobalEnv)

  on.exit({
    if (!is.null(old_logs)) assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
  }, add = TRUE)

  out <- .stats_anova_metrics(run_date = as.Date("2099-12-25"))
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 0)
  expect_false(called)
})

test_that("build_statistics_panel_data reuses preloaded logs when supplied", {
  skip_if_not(exists("build_statistics_panel_data", mode = "function"))

  td <- tempfile("bt_preloaded_")
  dir.create(td, recursive = TRUE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    game_date = as.Date(c("2026-01-10", "2026-01-11")),
    game_id = c("g1", "g2"),
    player_id = c("p1", "p2"),
    player_name = c("A", "B"),
    stat_type = c("points", "rebounds"),
    line = c(20.5, 8.5),
    blended_prob_over = c(0.62, 0.48),
    actual_over = c(1, 0)
  )
  utils::write.csv(bt, file.path(td, "walk_forward_2026-01-01_2026-01-31.csv"), row.names = FALSE)

  called <- FALSE
  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  assign("safe_load_player_logs", function(...) {
    called <<- TRUE
    tibble::tibble()
  }, envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_logs)) assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
  }, add = TRUE)

  preloaded <- tibble::tibble(
    game_date = as.Date(c("2026-01-10", "2026-01-11")),
    game_id = c("g1", "g2"),
    player_id = c("p1", "p2"),
    player_name = c("A", "B"),
    team = c("BOS", "LAL"),
    points = c(25, 12),
    rebounds = c(7, 10),
    assists = c(5, 4)
  )

  stats <- build_statistics_panel_data(
    results = list(player_logs = preloaded),
    run_date = as.Date("2026-02-16"),
    backtest_dir = td,
    preloaded_logs = preloaded
  )

  expect_true(is.data.frame(stats$summary))
  expect_false(called)
})
