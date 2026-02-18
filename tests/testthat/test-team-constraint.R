## =============================================================================
## Tests: Team Constraint in Resolved-Outcome Matching
## =============================================================================

test_that(".bt_resolve_actuals uses team constraint when available", {
  skip_if_not(exists(".bt_resolve_actuals", mode = "function"),
              ".bt_resolve_actuals not available")
  skip_if_not(exists("nba_team_to_abbrev", mode = "function"),
              "nba_team_to_abbrev not available")

  ## Create a snapshot row for "Jalen Williams" on OKC
  bt <- tibble::tibble(
    game_date = as.Date("2026-01-15"),
    game_id = "game_001",
    event_id = "evt_001",
    home_team = "OKC", away_team = "BOS",
    player_id = "pid_jw_okc",
    player_name = "Jalen Williams",
    team = "OKC",
    stat = "points",
    line = 20.5,
    over_odds = -110, under_odds = -110,
    prob_over = 0.52, prob_over_cal = NA_real_,
    blended_prob_over = 0.52, prob_over_recal = NA_real_,
    market_prob_over = 0.50,
    bookmaker = "draftkings",
    line_timestamp_utc = NA_character_,
    market_key = "mk_001",
    source = "test",
    snapshot_file = "test.rds"
  )

  ## Actual logs: two "Jalen Williams" on different teams
  logs <- tibble::tibble(
    game_date = as.Date(c("2026-01-15", "2026-01-15")),
    game_id = c("game_001", "game_002"),
    player_id = c("pid_jw_okc", "pid_jw_other"),
    player_name = c("Jalen Williams", "Jalen Williams"),
    team = c("OKC", "MIA"),
    opponent = c("BOS", "NYK"),
    minutes = c(33, 30),
    points = c(28, 12),
    rebounds = c(5, 3),
    assists = c(4, 2)
  )

  result <- .bt_resolve_actuals(bt, logs)
  ## Should resolve to OKC's Jalen Williams (28 pts), not MIA's (12 pts)
  expect_equal(result$actual_value[1], 28)
})

test_that(".bt_resolve_actuals falls back to matchup+name when team is missing", {
  skip_if_not(exists(".bt_resolve_actuals", mode = "function"))

  ## Snapshot row with NA team
  bt <- tibble::tibble(
    game_date = as.Date("2026-01-15"),
    game_id = "game_001",
    event_id = "evt_001",
    home_team = "OKC", away_team = "BOS",
    player_id = NA_character_,
    player_name = "Unique Player",
    team = NA_character_,
    stat = "rebounds",
    line = 8.5,
    over_odds = -115, under_odds = -105,
    prob_over = 0.55, prob_over_cal = NA_real_,
    blended_prob_over = 0.55, prob_over_recal = NA_real_,
    market_prob_over = 0.52,
    bookmaker = "draftkings",
    line_timestamp_utc = NA_character_,
    market_key = "mk_002",
    source = "test",
    snapshot_file = "test.rds"
  )

  logs <- tibble::tibble(
    game_date = as.Date("2026-01-15"),
    game_id = "game_001",
    player_id = "pid_uniq",
    player_name = "Unique Player",
    team = "OKC",
    opponent = "BOS",
    minutes = 31,
    points = 15,
    rebounds = 10,
    assists = 3
  )

  result <- .bt_resolve_actuals(bt, logs)
  ## Should still resolve via date + matchup + name fallback.
  expect_false(is.na(result$actual_value[1]))
  expect_equal(result$actual_value[1], 10)
  expect_equal(result$resolution_method[1], "date_team_player")
})

test_that("date+1 matching uses team to disambiguate same-name players", {
  skip_if_not(exists(".bt_resolve_actuals", mode = "function"))
  skip_if_not(exists("nba_team_to_abbrev", mode = "function"))

  ## Snapshot from date that's 1 day off from actual game
  ## (tests UTC midnight rollover scenario)
  bt <- tibble::tibble(
    game_date = as.Date("2026-01-15"),
    game_id = NA_character_,
    event_id = "evt_x",
    home_team = "LAL", away_team = "GSW",
    player_id = NA_character_,
    player_name = "Common Name",
    team = "LAL",
    stat = "assists",
    line = 5.5,
    over_odds = -110, under_odds = -110,
    prob_over = 0.50, prob_over_cal = NA_real_,
    blended_prob_over = 0.50, prob_over_recal = NA_real_,
    market_prob_over = 0.48,
    bookmaker = "draftkings",
    commence_time_utc = "2026-01-16 05:00:00",
    line_timestamp_utc = NA_character_,
    market_key = "mk_003",
    source = "test",
    snapshot_file = "test.rds"
  )

  ## Actual game was on 2026-01-16 (1 day later — UTC rollover)
  logs <- tibble::tibble(
    game_date = as.Date(c("2026-01-16", "2026-01-16")),
    game_id = c("game_lal", "game_chi"),
    player_id = c("pid_cn_lal", "pid_cn_chi"),
    player_name = c("Common Name", "Common Name"),
    team = c("LAL", "CHI"),
    opponent = c("GSW", "NYK"),
    minutes = c(34, 31),
    points = c(18, 22),
    rebounds = c(4, 7),
    assists = c(8, 3)
  )

  result <- .bt_resolve_actuals(bt, logs)
  ## Should resolve to LAL's "Common Name" (8 assists), not CHI's (3 assists)
  expect_equal(result$actual_value[1], 8)
  expect_equal(result$resolution_method[1], "rollover_date_team_player")
})

test_that("resolution_method tracks team-constrained matches", {
  skip_if_not(exists(".bt_resolve_actuals", mode = "function"))

  bt <- tibble::tibble(
    game_date = as.Date("2026-01-15"),
    game_id = NA_character_,
    event_id = "evt_y",
    home_team = "DEN", away_team = "PHX",
    player_id = NA_character_,
    player_name = "Solo Player",
    team = "DEN",
    stat = "points",
    line = 15.5,
    over_odds = -110, under_odds = -110,
    prob_over = 0.50, prob_over_cal = NA_real_,
    blended_prob_over = 0.50, prob_over_recal = NA_real_,
    market_prob_over = 0.48,
    bookmaker = "draftkings",
    line_timestamp_utc = NA_character_,
    market_key = "mk_004",
    source = "test",
    snapshot_file = "test.rds"
  )

  logs <- tibble::tibble(
    game_date = as.Date("2026-01-15"),
    game_id = "game_den",
    player_id = "pid_solo",
    player_name = "Solo Player",
    team = "DEN",
    opponent = "PHX",
    minutes = 32,
    points = 22,
    rebounds = 5,
    assists = 3
  )

  result <- .bt_resolve_actuals(bt, logs)
  expect_equal(result$resolution_method[1], "date_team_player")
})
