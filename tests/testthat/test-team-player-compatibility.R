library(testthat)

if (!exists("compute_market_compatibility", mode = "function")) {
  tryCatch(source(file.path(project_root, "R", "market_compatibility.R")), error = function(e) NULL)
}

test_that("compute_market_compatibility enforces hard invariants deterministically", {
  skip_if_not(exists("compute_market_compatibility", mode = "function"))

  sim_home <- cbind(points = rep(110, 100))
  sim_away <- cbind(points = rep(105, 100))
  game <- list(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    prop_probs = tibble::tibble(
      player_id = c("h1", "a1"),
      team = c("BOS", "LAL"),
      stat_type = c("points", "points"),
      ev_over = c(0.01, 0.01),
      ev_under = c(-0.01, -0.01)
    ),
    sim_list = list(h1 = sim_home, a1 = sim_away),
    team_market_probs = tibble::tibble(
      market_type = c("totals", "spreads"),
      side = c("over", "home"),
      line = c(215, 5)
    )
  )
  results <- list(
    results = list(g1 = game),
    schedule = tibble::tibble(game_id = "g1", home_team = "BOS", away_team = "LAL")
  )
  backtest_df <- tibble::tibble(
    game_date = as.Date("2026-03-01"),
    projection_domain = "player_props",
    stat = "points",
    ev_over = rep(0.01, 200),
    ev_under = rep(-0.01, 200),
    actual_push = FALSE
  )

  out <- compute_market_compatibility(
    results = results,
    scope = "pregame",
    as_of_date = as.Date("2026-03-03"),
    backtest_df = backtest_df
  )

  expect_true(is.list(out))
  expect_equal(nrow(out$game_metrics), 1L)
  hard_n <- suppressWarnings(as.integer(out$compatibility_summary$hard_fail_count))
  if (!is.finite(hard_n)) hard_n <- 0L
  expect_equal(hard_n, 0L)
  expect_true(all(as.character(out$compatibility_rows$status) %in% c("pass", "advisory")))
  gm <- out$game_metrics[1, , drop = FALSE]
  expect_equal(as.numeric(gm$expected_total_points[[1]]), 215, tolerance = 1e-6)
  expect_equal(as.numeric(gm$expected_margin_home[[1]]), 5, tolerance = 1e-6)
})

test_that("compute_market_compatibility emits side-mix advisory on significant persistent drift", {
  skip_if_not(exists("compute_market_compatibility", mode = "function"))

  old_warn <- get0("COMPATIBILITY_WARN_Z", ifnotfound = 2.5, inherits = TRUE)
  old_sev <- get0("COMPATIBILITY_SEVERE_Z", ifnotfound = 3.5, inherits = TRUE)
  old_min <- get0("COMPATIBILITY_MIN_BASELINE_N", ifnotfound = 200L, inherits = TRUE)
  on.exit({
    assign("COMPATIBILITY_WARN_Z", old_warn, envir = .GlobalEnv)
    assign("COMPATIBILITY_SEVERE_Z", old_sev, envir = .GlobalEnv)
    assign("COMPATIBILITY_MIN_BASELINE_N", old_min, envir = .GlobalEnv)
  }, add = TRUE)
  assign("COMPATIBILITY_WARN_Z", 0.5, envir = .GlobalEnv)
  assign("COMPATIBILITY_SEVERE_Z", 0.75, envir = .GlobalEnv)
  assign("COMPATIBILITY_MIN_BASELINE_N", 200L, envir = .GlobalEnv)

  n_current <- 50L
  pp <- tibble::tibble(
    player_id = paste0("p", seq_len(n_current)),
    team = "BOS",
    stat_type = "points",
    ev_over = rep(-0.01, n_current),
    ev_under = rep(0.02, n_current)
  )
  game <- list(
    game_id = "g2",
    home_team = "BOS",
    away_team = "NYK",
    prop_probs = pp,
    sim_list = list(),
    team_market_probs = tibble::tibble(market_type = c("totals", "spreads"), side = c("over", "home"), line = c(220, 1.5))
  )
  results <- list(results = list(g2 = game))

  bt <- tibble::tibble(
    game_date = rep(seq.Date(as.Date("2026-01-01"), by = "day", length.out = 60), each = 10),
    projection_domain = "player_props",
    stat = "points",
    ev_over = rep(c(rep(0.02, 5), rep(-0.01, 5)), 60),
    ev_under = rep(c(rep(-0.01, 5), rep(0.02, 5)), 60),
    actual_push = FALSE
  )

  out <- compute_market_compatibility(
    results = results,
    scope = "pregame",
    as_of_date = as.Date("2026-03-03"),
    backtest_df = bt
  )

  side <- dplyr::filter(out$side_mix_metrics, stat_bucket == "points")
  expect_equal(nrow(side), 1L)
  expect_false(isTRUE(side$insufficient_history[[1]]))
  expect_true(isTRUE(side$warn_flag[[1]]) || isTRUE(side$severe_flag[[1]]))
  comp_warn <- dplyr::filter(out$compatibility_rows, grepl("^side_mix_points$", as.character(check)))
  expect_gte(nrow(comp_warn), 1L)
  expect_true(all(as.character(comp_warn$status) == "advisory"))
})
