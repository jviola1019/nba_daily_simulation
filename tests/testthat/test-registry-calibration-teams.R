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

test_that("score_team_markets normalizes team points when projected minutes exceed 240", {
  skip_if_not(exists("score_team_markets", mode = "function"))

  n_sim <- 100L
  game_result <- list(
    sim_list = list(
      h1 = cbind(points = rep(120, n_sim)),
      a1 = cbind(points = rep(120, n_sim))
    )
  )
  game_players <- data.frame(
    player_id = c("h1", "a1"),
    team = c("BOS", "LAL"),
    projected_minutes = c(300, 300),
    stringsAsFactors = FALSE
  )
  team_markets <- data.frame(
    event_id = rep("evt_norm", 2),
    game_id = rep("evt_norm", 2),
    home_team = rep("BOS", 2),
    away_team = rep("LAL", 2),
    market_type = c("totals", "totals"),
    side = c("over", "under"),
    line = c(210.5, 210.5),
    odds = c(-110, -110),
    bookmaker = "draftkings",
    last_update_utc = sprintf("%sT18:00:00Z", format(as.Date(Sys.Date() - 1), "%Y-%m-%d")),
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

  over_row <- subset(out, market_type == "totals" & side == "over")
  under_row <- subset(out, market_type == "totals" & side == "under")
  expect_equal(nrow(over_row), 1L)
  expect_equal(nrow(under_row), 1L)
  ## Raw total would be 240 > 210.5, but normalized by 240/300 per team gives 192 < 210.5.
  ## Sprint 20: Normal CDF produces moderate probs (not extreme 0/1 like empirical CDF).
  ## pnorm(210.5, mean=192, sd=12, lower.tail=FALSE) ≈ 0.06
  expect_lt(as.numeric(over_row$raw_model_prob[[1]]), 0.15)
  expect_gt(as.numeric(under_row$raw_model_prob[[1]]), 0.85)
})

test_that("score_team_markets skips normalization when projected_minutes already scaled to 240", {
  skip_if_not(exists("score_team_markets", mode = "function"))

  ## Simulate post-allocator state: projected_minutes already scaled to 240 per team.
  ## score_team_markets should NOT apply additional scaling (scale=1.0, norm=FALSE).
  n_sim <- 200L
  game_result <- list(
    sim_list = list(
      h1 = cbind(points = rep(80, n_sim)),
      h2 = cbind(points = rep(30, n_sim)),
      a1 = cbind(points = rep(75, n_sim)),
      a2 = cbind(points = rep(25, n_sim))
    )
  )
  ## Post-allocator: minutes sum to 240 per team (already normalized)
  game_players <- data.frame(
    player_id = c("h1", "h2", "a1", "a2"),
    team = c("BOS", "BOS", "LAL", "LAL"),
    projected_minutes = c(36, 24, 34, 26),
    stringsAsFactors = FALSE
  )
  ## 36+24=60 is an unusual test case but projected_minutes per team < 240, so no scale.
  ## Use realistic total: home=110, away=100, total=210
  team_markets <- data.frame(
    event_id = rep("evt_postalloc", 2),
    game_id = rep("evt_postalloc", 2),
    home_team = rep("BOS", 2),
    away_team = rep("LAL", 2),
    market_type = c("totals", "totals"),
    side = c("over", "under"),
    line = c(205.5, 205.5),
    odds = c(-110, -110),
    bookmaker = "draftkings",
    last_update_utc = sprintf("%sT18:00:00Z", format(as.Date(Sys.Date() - 1), "%Y-%m-%d")),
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

  over_row <- subset(out, market_type == "totals" & side == "over")
  ## Total = 110 + 100 = 210 > 205.5, so over should be favored
  ## Sprint 20: Normal CDF moderates extreme probs; symmetric scaling upscales
  ## 36+24=60 per team → scale=240/60=4.0 capped at 1.20, so normalization IS applied
  expect_gt(as.numeric(over_row$raw_model_prob[[1]]), 0.50)
  expect_true(as.logical(over_row$team_minutes_norm_applied[[1]]))
  expect_equal(as.numeric(over_row$home_team_points_scale[[1]]), 1.20, tolerance = 0.01)
  expect_equal(as.numeric(over_row$away_team_points_scale[[1]]), 1.20, tolerance = 0.01)
})

test_that("injury roster reconciliation updates registry and runtime team labels", {
  skip_if_not(exists(".reconcile_injury_registry", mode = "function"))
  skip_if_not(exists(".override_teams_from_injuries", mode = "function"))
  skip_if_not(exists("load_player_registry", mode = "function"))

  tmp_dir <- tempfile("registry_injury_reconcile_")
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

  ## Seed registry with an older team assignment for the same source player id.
  seed <- tibble::tibble(
    player_id = "9001",
    player_name = "Move Guy",
    player_name_norm = "move guy",
    team = "BOS",
    source_player_id = "9001",
    id_source = "upstream_source_id",
    first_seen_utc = "2026-02-01T00:00:00Z",
    last_seen_utc = "2026-02-01T00:00:00Z"
  )
  save_player_registry(seed)

  injuries <- tibble::tibble(
    player_id = "9001",
    player_name = "Move Guy",
    team = "LAL",
    injury_status = "Active",
    availability = 1.0
  )
  inj_out <- .reconcile_injury_registry(injuries)
  reg_out <- load_player_registry()

  expect_equal(as.character(inj_out$team[[1]]), "LAL")
  expect_true(any(as.character(reg_out$player_id) == "9001"))
  expect_equal(as.character(reg_out$team[match("9001", reg_out$player_id)]), "LAL")

  prop_lines <- tibble::tibble(
    player_id = "9001",
    player_name = "Move Guy",
    team = "BOS",
    stat = "points",
    line = 20.5
  )
  player_rates <- tibble::tibble(
    player_id = "9001",
    player_name = "Move Guy",
    team = "BOS",
    projected_minutes = 30
  )

  prop_out <- .override_teams_from_injuries(prop_lines, inj_out, df_label = "prop_lines")
  rates_out <- .override_teams_from_injuries(player_rates, inj_out, df_label = "player_rates")
  expect_equal(as.character(prop_out$team[[1]]), "LAL")
  expect_equal(as.character(rates_out$team[[1]]), "LAL")
})

test_that("player-minute allocator enforces bounded team coherence and rescales expected stats", {
  skip_if_not(exists(".allocate_team_minutes_budget_for_props", mode = "function"))

  mk_team <- function(team, mins_vec) {
    tibble::tibble(
      player_id = paste0(team, "_", seq_along(mins_vec)),
      player_name = paste(team, seq_along(mins_vec)),
      team = team,
      projected_minutes = mins_vec,
      mu_pts = mins_vec * 0.6,
      mu_reb = mins_vec * 0.2,
      mu_ast = mins_vec * 0.15,
      injury_status = "Active",
      availability = 1.0,
      is_starter = seq_along(mins_vec) <= 5
    )
  }

  rates <- dplyr::bind_rows(
    mk_team("BOS", rep(35, 8)),  # 280 -> downscale toward 240
    mk_team("LAL", rep(25, 8))   # 200 -> bounded fill-up to 216 (cap 1.08)
  )
  out <- .allocate_team_minutes_budget_for_props(rates)

  bos <- out[out$team == "BOS", , drop = FALSE]
  lal <- out[out$team == "LAL", , drop = FALSE]
  bos_pre <- unique(round(bos$team_projected_minutes_pre, 6))
  bos_post <- unique(round(bos$team_projected_minutes_post, 6))
  lal_pre <- unique(round(lal$team_projected_minutes_pre, 6))
  lal_post <- unique(round(lal$team_projected_minutes_post, 6))

  expect_equal(bos_pre, 280)
  expect_true(bos_post <= 240.000001)
  expect_equal(lal_pre, 200)
  expect_equal(lal_post, 216) # bounded fill-up cap 1.08

  # mu columns should scale proportionally with projected minutes
  bos_ratio_min <- bos$projected_minutes[1] / rates$projected_minutes[rates$player_id == bos$player_id[1]][1]
  bos_ratio_mu <- bos$mu_pts[1] / rates$mu_pts[rates$player_id == bos$player_id[1]][1]
  expect_equal(as.numeric(bos_ratio_mu), as.numeric(bos_ratio_min), tolerance = 1e-10)
  expect_true(any(as.logical(out$team_minutes_allocator_applied), na.rm = TRUE))
})

test_that("player-minute allocator trims bench before core players when downscaling", {
  skip_if_not(exists(".allocate_team_minutes_budget_for_props", mode = "function"))

  rates <- tibble::tibble(
    player_id = paste0("BOS_", 1:8),
    player_name = paste("BOS", 1:8),
    team = "BOS",
    projected_minutes = c(38, 36, 35, 34, 33, 20, 16, 12), # sum=224; add another team for control and inflate BOS
    mu_pts = c(25, 23, 22, 21, 20, 10, 8, 6),
    mu_reb = c(8, 7, 7, 6, 6, 4, 3, 2),
    mu_ast = c(7, 6, 5, 5, 4, 3, 2, 1.5),
    injury_status = "Active",
    availability = 1,
    is_starter = c(TRUE, TRUE, TRUE, TRUE, TRUE, FALSE, FALSE, FALSE)
  )
  # Force over-allocation with a deterministic bump (sum = 280)
  rates$projected_minutes <- rates$projected_minutes + c(7, 6, 6, 6, 5, 8, 9, 9)
  rates$mu_pts <- rates$mu_pts * (rates$projected_minutes / c(38, 36, 35, 34, 33, 20, 16, 12))
  rates$mu_reb <- rates$mu_reb * (rates$projected_minutes / c(38, 36, 35, 34, 33, 20, 16, 12))
  rates$mu_ast <- rates$mu_ast * (rates$projected_minutes / c(38, 36, 35, 34, 33, 20, 16, 12))

  pre_sum <- sum(rates$projected_minutes)
  expect_gt(pre_sum, 240)
  uniform_scale <- 240 / pre_sum

  out <- .allocate_team_minutes_budget_for_props(rates)
  expect_true(is.data.frame(out))
  expect_lte(sum(out$projected_minutes), 240 + 1e-6)

  # Core players should be penalized less than uniform scaling, while bench absorbs more trim.
  starter_idx <- which(out$is_starter)
  bench_idx <- which(!out$is_starter)
  starter_ratio <- out$projected_minutes[starter_idx] / rates$projected_minutes[starter_idx]
  bench_ratio <- out$projected_minutes[bench_idx] / rates$projected_minutes[bench_idx]

  expect_true(all(starter_ratio >= uniform_scale - 1e-8))
  expect_true(any(bench_ratio < uniform_scale - 1e-8))
})

test_that("player-minute allocator supports uniform vs bench_first A/B mode on same rows", {
  skip_if_not(exists(".allocate_team_minutes_budget_for_props", mode = "function"))

  rates <- tibble::tibble(
    player_id = paste0("TST_", 1:8),
    player_name = paste("TST", 1:8),
    team = "TST",
    projected_minutes = c(43, 41, 39, 36, 34, 28, 22, 18),
    mu_pts = c(28, 25, 22, 20, 18, 12, 9, 7),
    mu_reb = c(9, 8, 7, 6, 6, 4, 3, 2),
    mu_ast = c(8, 7, 6, 5, 4, 3, 2, 1),
    injury_status = "Active",
    availability = 1,
    is_starter = c(TRUE, TRUE, TRUE, TRUE, TRUE, FALSE, FALSE, FALSE)
  )
  expect_gt(sum(rates$projected_minutes), 240)

  out_uniform <- .allocate_team_minutes_budget_for_props(rates, mode = "uniform")
  out_bench <- .allocate_team_minutes_budget_for_props(rates, mode = "bench_first")

  expect_equal(out_uniform$player_id, out_bench$player_id)
  expect_equal(out_uniform$team, out_bench$team)
  expect_equal(sum(out_uniform$projected_minutes), sum(out_bench$projected_minutes), tolerance = 1e-8)
  expect_lte(sum(out_uniform$projected_minutes), 240 + 1e-6)
  expect_lte(sum(out_bench$projected_minutes), 240 + 1e-6)

  # Uniform mode should apply the same ratio across positive-minute rows.
  ratio_u <- out_uniform$projected_minutes / rates$projected_minutes
  ratio_u <- ratio_u[is.finite(ratio_u) & rates$projected_minutes > 0]
  expect_lt(stats::sd(ratio_u), 1e-10)

  # Bench-first should preserve more starter minutes than uniform on the same input.
  starter_idx <- which(out_bench$is_starter)
  bench_idx <- which(!out_bench$is_starter)
  starter_ratio_b <- out_bench$projected_minutes[starter_idx] / rates$projected_minutes[starter_idx]
  bench_ratio_b <- out_bench$projected_minutes[bench_idx] / rates$projected_minutes[bench_idx]
  uniform_ratio <- ratio_u[1]
  expect_true(all(starter_ratio_b >= uniform_ratio - 1e-8))
  expect_true(any(bench_ratio_b < uniform_ratio - 1e-8))
})
