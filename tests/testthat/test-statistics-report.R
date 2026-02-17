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
