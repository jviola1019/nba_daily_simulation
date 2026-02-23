context("Registry, calibration, and team-market generation")

library(testthat)

test_that("resolve_player_ids is deterministic across repeated calls", {
  skip_if_not(exists("resolve_player_ids", mode = "function"))

  tmp_dir <- tempfile("registry_test_")
  dir.create(tmp_dir, recursive = TRUE)
  old_players <- get(".registry_players_path", envir = .GlobalEnv)
  old_teams <- get(".registry_teams_path", envir = .GlobalEnv)
  assign(".registry_players_path", file.path(tmp_dir, "registry_players.csv"), envir = .GlobalEnv)
  assign(".registry_teams_path", file.path(tmp_dir, "registry_teams.csv"), envir = .GlobalEnv)
  on.exit({
    assign(".registry_players_path", old_players, envir = .GlobalEnv)
    assign(".registry_teams_path", old_teams, envir = .GlobalEnv)
    unlink(tmp_dir, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  first <- data.frame(
    player_id = NA_character_,
    player_name = "Deterministic Player",
    team = "BOS",
    stringsAsFactors = FALSE
  )
  second <- data.frame(
    player_id = NA_character_,
    player_name = "Deterministic Player",
    team = "BOS",
    stringsAsFactors = FALSE
  )

  out1 <- resolve_player_ids(first)
  out2 <- resolve_player_ids(second)

  expect_equal(out1$player_id[[1]], out2$player_id[[1]])
  expect_true(grepl("^ply_|^[0-9]+$", out1$player_id[[1]]))
})

test_that(".deterministic_player_hash returns row-wise hashes for vector input", {
  skip_if_not(exists(".deterministic_player_hash", mode = "function"))

  ids <- .deterministic_player_hash(
    name = c("Alpha Star", "Beta Guard"),
    team = c("BOS", "LAL")
  )

  expect_equal(length(ids), 2L)
  expect_true(all(grepl("^ply_", ids)))
  expect_false(identical(ids[[1]], ids[[2]]))
})

test_that("resolve_player_ids ignores internal ply_* source ids for props", {
  skip_if_not(exists("resolve_player_ids", mode = "function"))

  tmp_dir <- tempfile("registry_test_internal_")
  dir.create(tmp_dir, recursive = TRUE)
  old_players <- get(".registry_players_path", envir = .GlobalEnv)
  old_teams <- get(".registry_teams_path", envir = .GlobalEnv)
  assign(".registry_players_path", file.path(tmp_dir, "registry_players.csv"), envir = .GlobalEnv)
  assign(".registry_teams_path", file.path(tmp_dir, "registry_teams.csv"), envir = .GlobalEnv)
  on.exit({
    assign(".registry_players_path", old_players, envir = .GlobalEnv)
    assign(".registry_teams_path", old_teams, envir = .GlobalEnv)
    unlink(tmp_dir, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  raw <- data.frame(
    player_id = c("ply_aaaaaaaaaaaa", "ply_aaaaaaaaaaaa"),
    player_name = c("Alpha Star", "Beta Guard"),
    team = c("BOS", "LAL"),
    stringsAsFactors = FALSE
  )

  out <- resolve_player_ids(raw)
  expect_equal(length(unique(out$player_id)), 2L)
  expect_true(all(grepl("^ply_", out$player_id)))
})

test_that("normalize_player_props_schema returns canonical columns", {
  skip_if_not(exists("normalize_player_props_schema", mode = "function"))

  raw <- data.frame(
    event_id = "evt_1",
    player_name = "Schema Player",
    stat = "points",
    line = 22.5,
    over_odds = -110,
    under_odds = -110,
    sportsbook = "draftkings",
    stringsAsFactors = FALSE
  )

  out <- normalize_player_props_schema(raw)
  expected <- c(
    "event_id", "game_id", "commence_time_utc", "home_team", "away_team",
    "player_id", "player_name", "team", "stat_type", "line",
    "odds_over", "odds_under", "bookmaker", "last_update_utc", "source"
  )
  expect_true(all(expected %in% names(out)))
  expect_equal(out$stat_type[[1]], "points")
})

test_that("apply_calibration_vector loads and applies saved calibrator", {
  skip_if_not(exists("apply_calibration_vector", mode = "function"))

  model_dir <- tempfile("cal_models_")
  dir.create(model_dir, recursive = TRUE)
  on.exit(unlink(model_dir, recursive = TRUE, force = TRUE), add = TRUE)

  model_file <- file.path(model_dir, "cal_isotonic_points.rds")
  saveRDS(
    list(method = "isotonic", model = function(x) rep(0.7, length(x))),
    model_file
  )

  idx <- tibble::tibble(
    stat_type = "points",
    method = "isotonic",
    model_file = model_file,
    train_start = as.Date("2025-10-01"),
    train_end = as.Date("2026-01-01"),
    cv_logloss = 0.6,
    cv_brier = 0.2,
    cv_ece = 0.03
  )
  saveRDS(idx, file.path(model_dir, "calibration_index.rds"))

  pred <- c(0.2, 0.8)
  stat <- c("points", "points")
  out <- apply_calibration_vector(pred = pred, stat_type = stat, model_dir = model_dir)
  expect_equal(out, c(0.7, 0.7))
})

test_that("score_team_markets generates rows for team markets", {
  skip_if_not(exists("score_team_markets", mode = "function"))
  ts_utc <- if (exists("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE)) {
    as.character(get("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE))
  } else {
    sprintf("%sT18:00:00Z", format(as.Date(Sys.Date() - 1), "%Y-%m-%d"))
  }

  n_sim <- 200L
  game_result <- list(
    sim_list = list(
      h1 = cbind(points = rep(110, n_sim)),
      a1 = cbind(points = rep(104, n_sim))
    )
  )
  game_players <- data.frame(
    player_id = c("h1", "a1"),
    team = c("BOS", "LAL"),
    stringsAsFactors = FALSE
  )
  team_markets <- data.frame(
    event_id = rep("evt_1", 4),
    game_id = rep("evt_1", 4),
    home_team = rep("BOS", 4),
    away_team = rep("LAL", 4),
    market_type = c("h2h", "h2h", "totals", "totals"),
    side = c("home", "away", "over", "under"),
    line = c(NA, NA, 214.5, 214.5),
    odds = c(-120, 105, -110, -110),
    bookmaker = "draftkings",
    last_update_utc = ts_utc,
    source = "odds_api",
    stringsAsFactors = FALSE
  )

  out <- score_team_markets(
    game_result = game_result,
    game_players = game_players,
    team_markets = team_markets,
    home_team = "BOS",
    away_team = "LAL"
  )

  expect_true(is.data.frame(out))
  expect_true(nrow(out) >= 4)
  expect_true(all(c("market_prob", "model_prob", "blended_prob", "ev", "stake_units", "stake_usd") %in% names(out)))
})
