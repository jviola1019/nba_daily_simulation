context("Math QA hard-fail checks")

library(testthat)

if ((!exists("fit_gating_calibration_models", mode = "function") ||
     !exists(".gcal_guard_shift", mode = "function")) &&
    exists("project_root", inherits = TRUE)) {
  tryCatch(
    source(file.path(get("project_root", inherits = TRUE), "R", "gating_calibration.R")),
    error = function(e) NULL
  )
}

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}
test_last_update_utc <- if (exists("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE)) {
  as.character(get("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE))
} else {
  sprintf("%sT20:00:00Z", format(test_run_date, "%Y-%m-%d"))
}

.qa_snapshot_template <- function(props_rows) {
  list(
    meta = list(
      publish_state = "A",
      team_market_domain_disabled = FALSE
    ),
    props = list(rows = props_rows),
    teams = list(rows = tibble::tibble()),
    live = list(rows = tibble::tibble())
  )
}

test_that("snapshot QA passes for coherent props row", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  p <- 0.55
  odds <- -110
  ev <- nba_expected_value_units(p, odds)
  rows <- tibble::tibble(
    market_prob = 0.50,
    model_prob = p,
    odds = odds,
    odds_display = "-110",
    ev = ev,
    last_update_utc = test_last_update_utc,
    is_stale = FALSE
  )
  qa <- nba_snapshot_qa(.qa_snapshot_template(rows), ev_tol = 1e-8)
  expect_true(isTRUE(qa$ok))
  expect_false(any(qa$checks$status == "FAIL"))
})

test_that("snapshot QA hard-fails on probability bounds", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  rows <- tibble::tibble(
    market_prob = 0.50,
    model_prob = 1.20,
    odds = -110,
    odds_display = "-110",
    ev = nba_expected_value_units(0.55, -110),
    last_update_utc = test_last_update_utc,
    is_stale = FALSE
  )
  qa <- nba_snapshot_qa(.qa_snapshot_template(rows))
  expect_false(isTRUE(qa$ok))
  expect_true("props_prob_bounds" %in% qa$failures)
})

test_that("snapshot QA hard-fails when positive odds lose plus sign", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  rows <- tibble::tibble(
    market_prob = 0.40,
    model_prob = 0.45,
    odds = 150,
    odds_display = "150",
    ev = nba_expected_value_units(0.45, 150),
    last_update_utc = test_last_update_utc,
    is_stale = FALSE
  )
  qa <- nba_snapshot_qa(.qa_snapshot_template(rows))
  expect_false(isTRUE(qa$ok))
  expect_true("odds_sign_display" %in% qa$failures)
})

test_that("snapshot QA hard-fails on EV mismatch and freshness incoherence", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  rows <- tibble::tibble(
    market_prob = 0.50,
    model_prob = 0.55,
    odds = -110,
    odds_display = "-110",
    ev = 0.50, # intentionally wrong
    last_update_utc = NA_character_, # invalid with stale=FALSE
    is_stale = FALSE
  )
  qa <- nba_snapshot_qa(.qa_snapshot_template(rows))
  expect_false(isTRUE(qa$ok))
  expect_true("ev_consistency" %in% qa$failures)
  expect_true("freshness_coherence" %in% qa$failures)
})

test_that("odds_to_implied_probability handles american, decimal, and probability inputs", {
  skip_if_not(exists("odds_to_implied_probability", mode = "function"))

  vals <- odds_to_implied_probability(c(700, -1100, 2.0, 0.62))
  expect_equal(vals[[1]], 0.125, tolerance = 1e-6)
  expect_equal(vals[[2]], 1100 / 1200, tolerance = 1e-6)
  expect_equal(vals[[3]], 0.5, tolerance = 1e-6)
  expect_equal(vals[[4]], 0.62, tolerance = 1e-6)
})

test_that("prop metadata coherence keeps timestamp_missing explicit without forcing stale by default", {
  skip_if_not(exists(".cohere_prop_line_metadata", mode = "function"))
  fresh_ts <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  lines <- tibble::tibble(
    player_name = "Player A",
    stat_type = "points",
    line = 20.5,
    odds_over = -110,
    odds_under = -110,
    last_update_utc = NA_character_,
    is_stale = FALSE
  )
  out <- .cohere_prop_line_metadata(
    lines,
    fallback_timestamp_utc = fresh_ts,
    force_missing_stale = FALSE
  )

  expect_equal(nrow(out), 1L)
  expect_true(isTRUE(out$timestamp_missing[[1]]))
  expect_false(isTRUE(out$is_stale[[1]]))
  expect_true(!is.na(out$age_minutes[[1]]))
})

test_that("prop metadata coherence can force timestamp-missing rows stale", {
  skip_if_not(exists(".cohere_prop_line_metadata", mode = "function"))
  fresh_ts <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  lines <- tibble::tibble(
    player_name = "Player A",
    stat_type = "points",
    line = 20.5,
    odds_over = -110,
    odds_under = -110,
    last_update_utc = NA_character_,
    is_stale = FALSE
  )
  out <- .cohere_prop_line_metadata(
    lines,
    fallback_timestamp_utc = fresh_ts,
    force_missing_stale = TRUE
  )

  expect_equal(nrow(out), 1L)
  expect_true(isTRUE(out$timestamp_missing[[1]]))
  expect_true(isTRUE(out$is_stale[[1]]))
})

test_that("score_team_markets computes side-specific no-vig probabilities", {
  skip_if_not(exists("score_team_markets", mode = "function"))

  sim_home <- cbind(points = rep(110, 200), rebounds = rep(40, 200), assists = rep(25, 200))
  sim_away <- cbind(points = rep(100, 200), rebounds = rep(38, 200), assists = rep(22, 200))
  game_result <- list(sim_list = list(p1 = sim_home, p2 = sim_away))
  game_players <- tibble::tibble(player_id = c("p1", "p2"), team = c("CLE", "BKN"))
  team_markets <- tibble::tibble(
    event_id = c("evt1", "evt1"),
    game_id = c("evt1", "evt1"),
    home_team = c("CLE", "CLE"),
    away_team = c("BKN", "BKN"),
    market_type = c("h2h", "h2h"),
    side = c("home", "away"),
    line = c(NA_real_, NA_real_),
    odds = c(-1100, 700),
    bookmaker = c("Draft Kings", "Draft Kings"),
    last_update_utc = c(test_last_update_utc, test_last_update_utc),
    source = c("test", "test")
  )

  out <- score_team_markets(
    game_result = game_result,
    game_players = game_players,
    team_markets = team_markets,
    home_team = "CLE",
    away_team = "BKN"
  )

  expect_equal(nrow(out), 2)
  home_row <- out[out$side == "home", , drop = FALSE]
  away_row <- out[out$side == "away", , drop = FALSE]
  expect_equal(home_row$market_prob[[1]], 1100 / 1250, tolerance = 1e-6)
  expect_equal(away_row$market_prob[[1]], 150 / 1250, tolerance = 1e-6)
  expect_true(home_row$market_prob[[1]] > away_row$market_prob[[1]])
})

test_that("score_team_markets falls back to raw implied probability for single-sided markets", {
  skip_if_not(exists("score_team_markets", mode = "function"))
  skip_if_not(exists("american_to_probability", mode = "function"))

  sim_home <- cbind(points = rep(110, 200), rebounds = rep(40, 200), assists = rep(25, 200))
  sim_away <- cbind(points = rep(100, 200), rebounds = rep(38, 200), assists = rep(22, 200))
  game_result <- list(sim_list = list(p1 = sim_home, p2 = sim_away))
  game_players <- tibble::tibble(player_id = c("p1", "p2"), team = c("CLE", "BKN"))
  team_markets <- tibble::tibble(
    event_id = c("evt1", "evt1"),
    game_id = c("evt1", "evt1"),
    home_team = c("CLE", "CLE"),
    away_team = c("BKN", "BKN"),
    market_type = c("spreads", "spreads"),
    side = c("home", "away"),
    line = c(3.5, -3.5),
    odds = c(-120, NA_real_),
    bookmaker = c("Draft Kings", "Draft Kings"),
    last_update_utc = c(test_last_update_utc, test_last_update_utc),
    source = c("test", "test")
  )

  out <- score_team_markets(
    game_result = game_result,
    game_players = game_players,
    team_markets = team_markets,
    home_team = "CLE",
    away_team = "BKN"
  )

  home_row <- out[out$side == "home", , drop = FALSE]
  expect_equal(home_row$market_prob[[1]], american_to_probability(-120), tolerance = 1e-6)
  expect_true(isTRUE(home_row$vig_unknown[[1]]))
})

test_that("gating calibration guard falls back to raw probabilities on excessive shift", {
  skip_if_not(exists(".gcal_guard_shift", mode = "function"))

  raw <- seq(0.20, 0.80, by = 0.05)
  cal <- rep(0.68, length(raw))
  guard <- .gcal_guard_shift(raw, cal)

  expect_true(isTRUE(guard$guarded))
  expect_equal(guard$pred, clamp_prob_eval(raw), tolerance = 1e-9)
})

test_that("fit_gating_calibration_models trains on synthetic data (exclusion at evaluation only)", {
  skip_if_not(exists("fit_gating_calibration_models", mode = "function"))

  set.seed(42)
  n <- 120L
  df <- tibble::tibble(
    game_date = as.Date("2026-01-01") + seq_len(n) - 1L,
    stat_type = "points",
    pred = stats::runif(n, 0.2, 0.8),
    actual = stats::rbinom(n, 1, 0.55),
    source = "synthetic_historical"
  )

  model_dir <- tempfile("gcal_synth_")
  dir.create(model_dir, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(model_dir, recursive = TRUE, force = TRUE), add = TRUE)

  idx <- fit_gating_calibration_models(
    predictions_df = df,
    output_dir = model_dir,
    stat_col = "stat_type",
    pred_col = "pred",
    actual_col = "actual",
    date_col = "game_date",
    source_col = "source",
    methods = c("logistic")
  )

  expect_true(is.data.frame(idx))
  ## Synthetic data IS used for model fitting (exclusion only at publish-policy evaluation)
  expect_true(nrow(idx) >= 1L)
  expect_true("points" %in% idx$stat_type)
})

test_that("snapshot QA hard-fails on market_prob inconsistent with odds", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  bad_teams <- tibble::tibble(
    matchup = c("BKN @ CLE", "BKN @ CLE"),
    market_type = c("h2h", "h2h"),
    side = c("home", "away"),
    line = c(NA_real_, NA_real_),
    odds = c(-1100, 700),
    odds_display = c("-1100", "+700"),
    market_prob = c(0.88, 0.88),
    model_prob = c(0.70, 0.30),
    ev = c(0.01, -0.01),
    last_update_utc = c(test_last_update_utc, test_last_update_utc),
    is_stale = c(FALSE, FALSE),
    bookmaker = c("draftkings", "draftkings")
  )

  snap <- list(
    meta = list(publish_state = "A", team_market_domain_disabled = FALSE),
    props = list(rows = tibble::tibble()),
    teams = list(rows = bad_teams),
    live = list(rows = tibble::tibble())
  )
  qa <- nba_snapshot_qa(snap)
  expect_false(isTRUE(qa$ok))
  expect_true("teams_market_prob_vs_odds" %in% qa$failures)
})
