context("Forensic regression contracts")

library(testthat)

test_that("load_backtest enforces domain published probability contract", {
  script_path <- file.path(project_root, "scripts", "evaluate_model.R")
  skip_if_not(file.exists(script_path))

  old_flag <- Sys.getenv("EVALUATE_MODEL_SOURCE_ONLY", unset = NA_character_)
  on.exit({
    if (is.na(old_flag)) Sys.unsetenv("EVALUATE_MODEL_SOURCE_ONLY") else Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = old_flag)
  }, add = TRUE)
  Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = "true")
  source(script_path, local = .GlobalEnv)

  td <- tempfile("forensic_eval_contract_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    game_date = as.Date(c("2026-03-01", "2026-03-01", "2026-03-02", "2026-03-02")),
    projection_domain = c("player_props", "player_props", "team_markets", "team_markets"),
    stat_type = c("points", "rebounds", "totals", "spreads"),
    market_type = c(NA_character_, NA_character_, "totals", "spreads"),
    line = c(22.5, 8.5, 219.5, -3.5),
    side = c("over", "under", "over", "home"),
    prob_over = c(0.51, 0.49, 0.52, 0.48),
    prob_over_cal = c(0.54, 0.46, 0.53, 0.47),
    prob_over_recal = c(0.66, 0.34, 0.91, 0.09),
    blended_prob_over = c(0.57, 0.43, 0.61, 0.39),
    market_prob_over = c(0.53, 0.47, 0.55, 0.45),
    actual_over = c(1, 0, 1, 0),
    actual_push = c(0L, 0L, 0L, 0L)
  )
  utils::write.csv(bt, file.path(td, "walk_forward_2026-03-01_2026-03-02.csv"), row.names = FALSE)

  loaded <- load_backtest(td, as.Date("2026-03-01"), as.Date("2026-03-02"))
  expect_true(nrow(loaded) == 4L)
  expect_true(all(c("eval_domain", "p_model_cal", "p_blended") %in% names(loaded)))

  props <- dplyr::filter(loaded, eval_domain == "player_props")
  teams <- dplyr::filter(loaded, eval_domain == "team_markets")

  expect_equal(props$p_model_cal, c(0.66, 0.34), tolerance = 1e-12)
  expect_equal(teams$p_model_cal, c(0.61, 0.39), tolerance = 1e-12)
  expect_equal(teams$p_blended, teams$p_model_cal, tolerance = 1e-12)
  expect_true(any(abs(teams$p_model_cal - c(0.91, 0.09)) > 0.10))
})

test_that("score_team_markets outputs bounded finite blended probabilities under extreme simulations", {
  skip_if_not(exists("score_team_markets", mode = "function"))

  n_sim <- 2000L
  sim_home <- cbind(points = rep(180, n_sim))
  sim_away <- cbind(points = rep(60, n_sim))
  game_result <- list(sim_list = list("h1" = sim_home, "a1" = sim_away))

  game_players <- tibble::tibble(
    player_id = c("h1", "a1"),
    team = c("BOS", "LAL"),
    projected_minutes = c(240, 240)
  )

  team_markets <- tibble::tibble(
    event_id = rep("evt1", 4),
    game_id = rep("g1", 4),
    home_team = rep("BOS", 4),
    away_team = rep("LAL", 4),
    market_type = c("h2h", "spreads", "totals", "totals"),
    side = c("home", "home", "over", "under"),
    line = c(NA_real_, -4.5, 238.5, 238.5),
    odds = c(-115, -110, -110, -110),
    bookmaker = "draftkings",
    source = "fixture",
    last_update_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  )

  out <- score_team_markets(
    game_result = game_result,
    game_players = game_players,
    team_markets = team_markets,
    home_team = "BOS",
    away_team = "LAL"
  )

  expect_true(nrow(out) > 0)
  expect_true(all(is.finite(out$blended_prob)))
  expect_true(all(out$blended_prob > 0 & out$blended_prob < 1))
  expect_true(all(is.finite(out$ev)))
})

test_that("compute_market_compatibility handles empty live cycle without engine fallback row", {
  if (!exists("compute_market_compatibility", mode = "function")) {
    compat_path <- file.path(project_root, "R", "market_compatibility.R")
    skip_if_not(file.exists(compat_path))
    source(compat_path, local = .GlobalEnv)
  }
  skip_if_not(exists("compute_market_compatibility", mode = "function"))

  out <- compute_market_compatibility(
    results = list(results = list(), live_market_table = tibble::tibble()),
    scope = "live",
    as_of_date = as.Date("2026-03-05"),
    backtest_df = tibble::tibble()
  )

  expect_true(is.list(out))
  expect_true(all(c("game_metrics", "side_mix_metrics", "baseline_stats", "compatibility_rows", "compatibility_summary") %in% names(out)))

  rows <- out$compatibility_rows
  if (is.null(rows) || !is.data.frame(rows)) rows <- tibble::tibble()
  rows <- as.data.frame(rows)
  if (nrow(rows) > 0) {
    expect_false(any(tolower(as.character(rows$check)) == "compatibility_engine"))
  }
  summary_obj <- out$compatibility_summary
  if (is.null(summary_obj) || !is.list(summary_obj)) summary_obj <- list()
  msg <- if ("message" %in% names(summary_obj)) as.character(summary_obj$message) else ""
  expect_match(msg, "compatibility scope=live", fixed = TRUE)
})
