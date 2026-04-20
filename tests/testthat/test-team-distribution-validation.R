## Tests for R/team_distribution_validation.R

library(testthat)
library(dplyr)
library(tibble)

context("team distribution validator")

## Build a fake "game" object with a sim_list and prop_probs that matches a
## given normal distribution. team_abbrev is normalized via postgame_norm_team.
.fake_game <- function(team, mean_pts, sd_pts, n_sim = 2000L,
                       n_players = 8L, opp = "OPP", seed = 1L,
                       pid_prefix = NULL) {
  set.seed(seed)
  pid_prefix <- pid_prefix %||% tolower(substr(team, 1, 3))
  pids <- sprintf("%s_p%02d", pid_prefix, seq_len(n_players))
  per_player_mean <- mean_pts / n_players
  per_player_sd <- sd_pts / sqrt(n_players)
  sim_list <- setNames(lapply(pids, function(pid) {
    pts <- rnorm(n_sim, mean = per_player_mean, sd = per_player_sd)
    matrix(c(pts, rep(0, n_sim), rep(0, n_sim), pts),
           nrow = n_sim,
           dimnames = list(NULL, c("points", "rebounds", "assists", "pra")))
  }), pids)
  prop_probs <- tibble(
    player_id = pids,
    team = team,
    stat_type = "points",
    line = per_player_mean
  )
  list(
    game_id = "G1",
    home_team = team,
    away_team = opp,
    sim_list = sim_list,
    prop_probs = prop_probs,
    team_market_probs = tibble()
  )
}

## Build a team_market_probs tibble for a single game (totals + spreads).
.fake_team_market <- function(home, away, total_line, p_over_under_split = 0.50,
                              home_spread = -3.0) {
  bind_rows(
    tibble(market_type = "totals", side = "over", line = total_line,
           no_vig_prob = p_over_under_split, market_prob = p_over_under_split),
    tibble(market_type = "totals", side = "under", line = total_line,
           no_vig_prob = 1 - p_over_under_split, market_prob = 1 - p_over_under_split),
    tibble(market_type = "spreads", side = "home", line = home_spread,
           no_vig_prob = 0.50, market_prob = 0.50),
    tibble(market_type = "spreads", side = "away", line = -home_spread,
           no_vig_prob = 0.50, market_prob = 0.50)
  )
}

test_that("KS statistic is small when model and market match", {
  ## Total = 220, home favored by 4 → home mean = 112, away mean = 108
  total_line <- 220
  home_spread <- -4
  market <- extract_market_implied_team_distribution(
    .fake_team_market("HOM", "AWY", total_line, home_spread = home_spread),
    "HOM", "HOM", "AWY"
  )
  expect_true(!is.null(market))
  expect_equal(market$mean, 112)
  expect_equal(market$n_components_used, 2L)

  ## Draw directly from the implied normal — KS should be small.
  set.seed(42)
  draws <- rnorm(5000, mean = market$mean, sd = market$sd)
  cmp <- compare_team_distributions(draws, market)
  expect_true(cmp$ks_stat < 0.05)
  expect_equal(cmp$status, "ok")
})

test_that("KS detects a one-sigma mean shift", {
  market <- extract_market_implied_team_distribution(
    .fake_team_market("HOM", "AWY", 220, home_spread = -4),
    "HOM", "HOM", "AWY"
  )
  set.seed(7)
  draws <- rnorm(5000, mean = market$mean + market$sd, sd = market$sd)
  cmp <- compare_team_distributions(draws, market)
  expect_true(cmp$ks_stat > 0.20)
  expect_true(cmp$status %in% c("warn", "fail"))
  expect_equal(round(cmp$mean_delta, 0), market$sd)
})

test_that("insufficient_data returned when sim count below threshold", {
  market <- extract_market_implied_team_distribution(
    .fake_team_market("HOM", "AWY", 220, home_spread = -4),
    "HOM", "HOM", "AWY"
  )
  cmp <- compare_team_distributions(rnorm(50, market$mean, market$sd), market)
  expect_equal(cmp$status, "insufficient_data")
  expect_true(is.na(cmp$ks_stat))
})

test_that("missing market data returns NULL implied distribution", {
  expect_null(extract_market_implied_team_distribution(tibble(), "HOM", "HOM", "AWY"))
  ## No-arb team mismatch → NULL
  expect_null(extract_market_implied_team_distribution(
    .fake_team_market("HOM", "AWY", 220), "ZZZ", "HOM", "AWY"
  ))
})

test_that("model team draws are recovered from sim_list and prop_probs", {
  game <- .fake_game("HOM", mean_pts = 112, sd_pts = 13, n_sim = 1000L)
  draws <- extract_model_team_score_draws(game, "HOM")
  expect_length(draws, 1000L)
  expect_true(abs(mean(draws) - 112) < 2)
  expect_true(abs(stats::sd(draws) - 13) < 2)

  ## Wrong team → empty
  expect_length(extract_model_team_score_draws(game, "OPP"), 0L)
})

test_that("validate_all_team_distributions returns one row per (game,team)", {
  ## Build a fake snapshot with one game; team_market_probs must be present.
  game <- .fake_game("HOM", mean_pts = 112, sd_pts = 13, n_sim = 1500L,
                     opp = "AWY")
  game$team_market_probs <- .fake_team_market("HOM", "AWY", 220, home_spread = -4)
  ## Add away players so opponent draws exist too.
  away_game <- .fake_game("AWY", mean_pts = 108, sd_pts = 13, n_sim = 1500L,
                          opp = "HOM", seed = 99L)
  game$sim_list <- c(game$sim_list, away_game$sim_list)
  game$prop_probs <- bind_rows(game$prop_probs, away_game$prop_probs)

  snap <- list(G1 = game)
  res <- validate_all_team_distributions(snap, slate_date = as.Date("2026-04-14"))
  expect_equal(nrow(res), 2L)
  expect_setequal(res$team, c("HOM", "AWY"))
  expect_true(all(res$n_sim == 1500L))
  expect_true(all(!is.na(res$ks_stat)))
})

test_that("real Apr-14 snapshot produces a non-empty validation tibble", {
  snap_path <- file.path(project_root, "data", "snapshots", "simulation_results_2026-04-14.rds")
  skip_if_not(file.exists(snap_path), "Apr-14 backtest snapshot missing")
  snap <- readRDS(snap_path)
  res <- validate_all_team_distributions(snap, slate_date = as.Date("2026-04-14"))
  expect_true(nrow(res) >= 2L)
  expect_true(all(res$n_sim > 0L))
  expect_true(all(c("ks_stat", "ks_p_value", "mean_delta", "status") %in% names(res)))

  smry <- summarize_team_distribution_validation(res)
  expect_equal(smry$n_total, nrow(res))
  expect_true(smry$n_evaluable + smry$n_insufficient == smry$n_total)
})

## Sprint 13b — aggregate warn threshold gate (TEAM_DIST_WARN_FAIL_RATE).
## Verifies nba_snapshot_qa() produces PASS when slate fail-rate ≤ threshold
## and FAIL above it. Uses a fabricated snapshot — synthetic is only
## permitted for test fixtures; production data never uses synthetic lines.
test_that("team_distribution_divergence fires only above slate-level threshold", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"),
              "nba_snapshot_qa() not loaded")

  .mock_snap <- function(n_total, n_fail) {
    list(
      props = list(rows = tibble()),
      teams = list(rows = tibble()),
      live  = list(rows = tibble()),
      accuracy = list(team_distribution = list(
        summary = list(n_total = n_total, n_fail = n_fail,
                       max_ks = 0.5, median_ks = 0.3)
      ))
    )
  }

  ## Below threshold → PASS. 4/8 = 0.50 ≤ 0.80.
  qa_pass <- nba_snapshot_qa(.mock_snap(8L, 4L))
  chk_pass <- qa_pass$checks %>%
    dplyr::filter(check == "team_distribution_divergence")
  expect_equal(nrow(chk_pass), 1L)
  expect_equal(chk_pass$status, "PASS")
  expect_true(grepl("fail_rate=0\\.50", chk_pass$detail))
  expect_true(grepl("threshold=0\\.80", chk_pass$detail))

  ## Above threshold → FAIL (warn severity; publish not blocked).
  qa_fail <- nba_snapshot_qa(.mock_snap(8L, 8L))
  chk_fail <- qa_fail$checks %>%
    dplyr::filter(check == "team_distribution_divergence")
  expect_equal(chk_fail$status, "FAIL")
  expect_equal(chk_fail$severity, "warning")
  expect_true(qa_fail$ok)  ## still ok — warning-only
})
