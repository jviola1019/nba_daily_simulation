library(testthat)

test_that("pregame line repricer is deterministic and EV math stays coherent", {
  src <- file.path(project_root, "R", "pregame_line_timing.R")
  skip_if_not(file.exists(src))
  source(src, local = .GlobalEnv)
  skip_if_not(exists(".pt_reprice_game_props", mode = "function"))

  sims <- cbind(
    points = c(18, 19, 20, 21, 22, 23, 24, 25, 26, 27),
    rebounds = rep(8, 10),
    assists = rep(5, 10),
    pra = c(31, 32, 33, 34, 35, 36, 37, 38, 39, 40)
  )
  sim_list <- list(p1 = sims)

  base_props <- tibble::tibble(
    event_id = "g1",
    game_id = "g1",
    player_id = "p1",
    player_name = "Test Player",
    team = "BOS",
    stat_type = "points",
    line = 20.5,
    over_odds = -110,
    under_odds = -110,
    odds_over = -110,
    odds_under = -110,
    bookmaker = "draftkings",
    sportsbook = "draftkings",
    last_update_utc = "2026-03-03T19:00:00Z",
    source = "fixture",
    prob_over = mean(sims[, 1] > 20.5),
    prob_under = 1 - mean(sims[, 1] > 20.5),
    prob_over_cal = mean(sims[, 1] > 20.5),
    prob_over_model_for_blend = mean(sims[, 1] > 20.5),
    blended_prob_over = mean(sims[, 1] > 20.5),
    prob_over_recal = mean(sims[, 1] > 20.5),
    final_market_prob_over = 0.5,
    market_prob_over = 0.5,
    market_prob_under = 0.5,
    ev_over = expected_value_units(mean(sims[, 1] > 20.5), -110),
    ev_under = expected_value_units(1 - mean(sims[, 1] > 20.5), -110),
    side_bias_guard_allow = FALSE,
    side_bias_shift_logit = 0,
    side_bias_guard_scale = 1
  )

  refreshed <- tibble::tibble(
    event_id = "g1",
    game_id = "g1",
    player_id = "p1",
    player_name = "Test Player",
    team = "BOS",
    stat_type = "points",
    line = 21.5,
    over_odds = -115,
    under_odds = -105,
    bookmaker = "Draft Kings",
    last_update_utc = "2026-03-03T19:55:00Z",
    source = "fixture_refresh"
  )

  out1 <- .pt_reprice_game_props(
    base_props = base_props,
    refreshed_props_game = refreshed,
    sim_list = sim_list,
    allow_line_change = TRUE,
    require_key_match = TRUE
  )
  out2 <- .pt_reprice_game_props(
    base_props = base_props,
    refreshed_props_game = refreshed,
    sim_list = sim_list,
    allow_line_change = TRUE,
    require_key_match = TRUE
  )

  expect_equal(as.integer(out1$attempted), 1L)
  expect_equal(as.integer(out1$updated), 1L)
  expect_equal(as.integer(out1$unmatched), 0L)
  expect_equal(as.numeric(out1$props$line[[1]]), 21.5, tolerance = 1e-10)
  expect_equal(as.numeric(out1$props$prob_over[[1]]), mean(sims[, 1] > 21.5), tolerance = 1e-10)
  ## Sprint 33: EV is clamped at MAX_DISPLAY_EV after repricing
  .max_ev <- if (exists("MAX_DISPLAY_EV")) MAX_DISPLAY_EV else 0.12
  expect_equal(as.numeric(out1$props$ev_over[[1]]),
    pmin(pmax(expected_value_units(out1$props$prob_over_recal[[1]], out1$props$over_odds[[1]]), -.max_ev), .max_ev),
    tolerance = 1e-6)
  expect_equal(as.numeric(out1$props$ev_under[[1]]),
    pmin(pmax(expected_value_units(out1$props$prob_under_recal[[1]], out1$props$under_odds[[1]]), -.max_ev), .max_ev),
    tolerance = 1e-6)
  expect_equal(out1$props, out2$props)
})
