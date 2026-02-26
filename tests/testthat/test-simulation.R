context("NBAsimulation core functions")

library(testthat)

## =============================================================================
## simulate_player_stats tests
## =============================================================================

test_that("simulate_player_stats produces reasonable means", {
  set.seed(123)
  mu <- c(20, 10, 5)
  theta <- c(8, 6, 4)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 10000L)
  expect_equal(ncol(sims), 3)
  expect_equal(colnames(sims), c("points", "rebounds", "assists"))
  expect_true(abs(mean(sims[,1]) - mu[1]) / mu[1] < 0.05)
  expect_true(abs(mean(sims[,2]) - mu[2]) / mu[2] < 0.05)
  expect_true(abs(mean(sims[,3]) - mu[3]) / mu[3] < 0.05)
})

test_that("simulate_player_stats handles zero mu", {
  set.seed(42)
  mu <- c(0, 10, 5)
  theta <- c(NA, 6, 4)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 1000L)
  expect_true(all(sims[,1] == 0))
  expect_true(mean(sims[,2]) > 5)
})

test_that("simulate_player_stats falls back to Poisson when theta is NA", {
  set.seed(42)
  mu <- c(20, 10, 5)
  theta <- c(NA, NA, NA)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 5000L)
  # Poisson variance = mean
  expect_true(abs(var(sims[,1]) - mu[1]) / mu[1] < 0.3)
})

test_that("simulate_player_stats produces correlated output with non-identity corr", {
  set.seed(42)
  mu <- c(20, 10, 5)
  theta <- c(8, 6, 4)
  corr <- matrix(c(1, 0.5, 0.3, 0.5, 1, 0.2, 0.3, 0.2, 1), 3, 3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 10000L)
  # Correlation between PTS and REB should be positive
  r <- cor(sims[,1], sims[,2])
  expect_true(r > 0.1)
})

test_that("simulate_player_stats output has correct dimensions", {
  set.seed(42)
  n <- 500L
  sims <- simulate_player_stats(c(15, 8, 3), c(5, 4, 3), diag(3), n_sim = n)
  expect_equal(nrow(sims), n)
  expect_equal(ncol(sims), 3)
})

## =============================================================================
## PRA combo prop tests
## =============================================================================

test_that("PRA column equals sum of PTS + REB + AST in simulate_game_nb", {
  set.seed(42)
  player_rates <- data.frame(
    player_id = c("p1", "p2"),
    player_name = c("Player A", "Player B"),
    mu_pts = c(20, 15), mu_reb = c(8, 6), mu_ast = c(5, 3),
    theta_pts = c(8, 6), theta_reb = c(6, 5), theta_ast = c(4, 3),
    projected_minutes = c(32, 28),
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, n_sim = 1000L)

  # Check PRA summary = PTS + REB + AST means
  for (pid in c("p1", "p2")) {
    sims <- result$sim_list[[pid]]
    expect_equal(ncol(sims), 4)  # pts, reb, ast, pra
    expect_equal(sims[, 4], rowSums(sims[, 1:3]))  # PRA = PTS + REB + AST
  }
})

## =============================================================================
## Calibration tests
## =============================================================================

test_that("apply_calibration adds calibrated column", {
  df <- data.frame(prob_over = c(0.2, 0.5, 0.8))
  out <- apply_calibration(df, method = "iso")
  expect_true("prob_over_cal" %in% names(out))
  # Without trained model, should return identity
  expect_equal(out$prob_over_cal, df$prob_over)
})

test_that("apply_calibration handles missing prob_over gracefully", {
  df <- data.frame(x = 1:3)
  out <- apply_calibration(df, method = "iso")
  expect_false("prob_over_cal" %in% names(out))
})

test_that("calc_player_rates canonicalizes legacy team abbreviations from logs", {
  skip_if_not(exists("calc_player_rates", mode = "function"))
  skip_if_not(exists("nba_team_to_abbrev", mode = "function"))

  logs <- data.frame(
    player_id = c("p_gs_1", "p_gs_1", "p_no_1", "p_no_1"),
    player_name = c("GS Player", "GS Player", "NO Player", "NO Player"),
    team = c("GS", "GS", "NO", "NO"),
    game_date = as.Date(c("2026-02-20", "2026-02-22", "2026-02-20", "2026-02-22")),
    minutes = c(30, 31, 29, 30),
    points = c(15, 18, 14, 16),
    rebounds = c(5, 6, 7, 8),
    assists = c(4, 5, 3, 4),
    starter = c(TRUE, TRUE, TRUE, TRUE),
    stringsAsFactors = FALSE
  )

  out <- calc_player_rates(logs, injuries = NULL)
  expect_true(is.data.frame(out))
  expect_true(all(c("GSW", "NOP") %in% out$team))
  expect_false(any(out$team %in% c("GS", "NO")))
})

test_that("calc_player_rates keeps most recent team for traded players", {
  skip_if_not(exists("calc_player_rates", mode = "function"))

  logs <- data.frame(
    player_id = rep("p_trade", 4),
    player_name = rep("Trade Guy", 4),
    team = c("BKN", "BKN", "DEN", "DEN"),
    game_date = as.Date(c("2026-01-10", "2026-01-12", "2026-02-20", "2026-02-22")),
    minutes = c(30, 28, 31, 32),
    points = c(14, 12, 18, 20),
    rebounds = c(6, 5, 7, 8),
    assists = c(3, 4, 5, 6),
    starter = c(TRUE, TRUE, TRUE, TRUE),
    stringsAsFactors = FALSE
  )

  out <- calc_player_rates(logs, injuries = NULL)
  expect_equal(nrow(out), 1L)
  expect_equal(as.character(out$team[[1]]), "DEN")
})

test_that("log opponent repair reconstructs opponent from same-game team rows", {
  skip_if_not(exists(".repair_log_opponents_from_game_rows", mode = "function"))

  logs <- data.frame(
    game_id = c("g1", "g1", "g1", "g1", "g2", "g2"),
    game_date = as.Date(c("2026-02-01", "2026-02-01", "2026-02-01", "2026-02-01", "2026-02-02", "2026-02-02")),
    player_id = paste0("p", 1:6),
    player_name = paste("P", 1:6),
    team = c("Boston Celtics", "BOS", "LAL", "Los Angeles Lakers", "NYK", "BKN"),
    opponent = c(NA, "BOS", "", NA, "BKN", "NYK"),
    minutes = c(30, 22, 31, 18, 25, 28),
    points = c(20, 10, 22, 8, 14, 15),
    rebounds = c(5, 3, 6, 2, 4, 5),
    assists = c(6, 2, 4, 1, 3, 4),
    starter = c(TRUE, FALSE, TRUE, FALSE, TRUE, TRUE),
    stringsAsFactors = FALSE
  )

  out <- .repair_log_opponents_from_game_rows(logs)
  expect_equal(nrow(out), nrow(logs))

  # g1 has exactly two teams; missing/invalid opponents should be repaired.
  g1 <- out[out$game_id == "g1", , drop = FALSE]
  expect_true(all(!is.na(g1$opponent)))
  expect_true(all(g1$team != g1$opponent))
  expect_true(all(g1$team %in% c("BOS", "LAL")))
  expect_true(all(g1$opponent %in% c("BOS", "LAL")))

  # already-valid g2 pair stays coherent.
  g2 <- out[out$game_id == "g2", , drop = FALSE]
  expect_setequal(unique(g2$team), c("NYK", "BKN"))
  expect_setequal(unique(g2$opponent), c("NYK", "BKN"))

  expect_gte(as.integer(attr(out, "opponent_repair_n_repaired") %||% 0L), 2L)
})

## =============================================================================
## Utility tests
## =============================================================================

test_that("clamp_probability bounds probabilities", {
  vals <- c(-0.5, 0, 0.5, 1, 1.5, NA)
  clamped <- clamp_probability(vals)
  expect_true(all(clamped >= PROB_EPSILON | is.na(clamped)))
  expect_true(all(clamped <= 1 - PROB_EPSILON | is.na(clamped)))
  expect_equal(clamped[3], 0.5)
})

test_that("nba_season_from_date computes correct season", {
  expect_equal(nba_season_from_date("2024-11-15"), 2025L)  # Nov = next year's season
  expect_equal(nba_season_from_date("2025-02-10"), 2025L)  # Feb = same year's season
  expect_equal(nba_season_from_date("2025-10-20"), 2026L)  # Oct = next year's season
})

## =============================================================================
## estimate_correlation_matrix tests
## =============================================================================

test_that("estimate_correlation_matrix returns 3x3 PD matrix", {
  logs <- data.frame(
    player_id = rep("p1", 50),
    minutes = rep(30, 50),
    points = rnorm(50, 20, 5),
    rebounds = rnorm(50, 8, 3),
    assists = rnorm(50, 5, 2)
  )
  corr <- estimate_correlation_matrix(logs)
  expect_equal(dim(corr), c(3, 3))
  expect_equal(unname(diag(corr)), c(1, 1, 1))
  # Check positive definiteness
  eigenvalues <- eigen(corr)$values
  expect_true(all(eigenvalues > 0))
})

test_that("estimate_correlation_matrix returns default for small data", {
  logs <- data.frame(
    player_id = rep("p1", 5),
    minutes = rep(30, 5),
    points = rnorm(5, 20, 5),
    rebounds = rnorm(5, 8, 3),
    assists = rnorm(5, 5, 2)
  )
  corr <- estimate_correlation_matrix(logs)
  expect_equal(dim(corr), c(3, 3))
  # With only 5 games, should use default correlation values
  expect_true(corr[1, 2] > 0)  # PTS-REB correlation should be positive
})

## =============================================================================
## Devig and market probability tests
## =============================================================================

test_that("simulate_game_nb devigs market probabilities (sum to 1)", {
  set.seed(42)
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 20L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 25.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 5000L)
  pp <- result$prop_probs
  expect_true(!is.null(pp))
  expect_true(nrow(pp) > 0)
  ## Devigged: market_prob_over + market_prob_under ≈ 1.0 (not 1.048)
  expect_equal(pp$market_prob_over + pp$market_prob_under, 1.0,
               tolerance = 1e-6)
  ## For -110/-110 devigged = 0.50/0.50
  expect_equal(pp$market_prob_over, 0.5, tolerance = 1e-6)
  expect_equal(pp$market_prob_under, 0.5, tolerance = 1e-6)
})

test_that("simulate_game_nb devigs asymmetric odds correctly", {
  set.seed(42)
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 20L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 25.5,
    over_odds = -150, under_odds = 130,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 5000L)
  pp <- result$prop_probs
  ## Devigged probs must sum to 1
  expect_equal(pp$market_prob_over + pp$market_prob_under, 1.0,
               tolerance = 1e-6)
  ## -150 implied = 0.60, +130 implied = 0.4348
  ## Total = 1.0348, devigged: 0.60/1.0348 = 0.5798, 0.4348/1.0348 = 0.4202
  expect_equal(pp$market_prob_over, 0.6 / (0.6 + 100/230),
               tolerance = 1e-4)
})

test_that("market-anchored mode uses SHRINKAGE_MARKET_ANCHORED", {
  set.seed(42)
  ## Market-anchored: n_games = 0
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 0L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 25.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)

  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 5000L)
  pp <- result$prop_probs
  ## With market-anchored shrinkage (0.85), blended should be closer to
  ## market (0.50) than model is. Market-anchored shrinkage pulls harder
  ## toward market than standard shrinkage (0.60).
  model_dist <- abs(pp$prob_over - 0.50)
  blended_dist <- abs(pp$blended_prob_over - 0.50)
  expect_true(blended_dist <= model_dist + 0.01)
  ## Blended should be within 0.05 of market (0.50) given 85% shrinkage
  expect_true(abs(pp$blended_prob_over - 0.50) < 0.05)
})

test_that("no phantom positive EV on both sides after devig", {
  set.seed(42)
  ## When model mean = market line and odds are -110/-110,
  ## neither side should show positive EV (no genuine edge)
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 0L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 24.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 10000L)
  pp <- result$prop_probs
  ## At least one side must be negative EV (vig ensures this)
  expect_true(pp$ev_over < 0 || pp$ev_under < 0)
})

test_that("team-market stake sizing uses shared Kelly and unit config (no silent domain constants)", {
  skip_if_not(exists("score_team_markets", mode = "function"))

  old_vals <- list(
    KELLY_FRACTION = KELLY_FRACTION,
    MAX_EDGE = MAX_EDGE,
    MAX_STAKE = MAX_STAKE,
    UNIT_SIZE = UNIT_SIZE,
    UNIT_VALUE_USD = UNIT_VALUE_USD,
    SHRINKAGE_TEAM_MARKETS = if (exists("SHRINKAGE_TEAM_MARKETS", inherits = TRUE)) get("SHRINKAGE_TEAM_MARKETS", envir = .GlobalEnv) else 0.92,
    TEAM_MODEL_MARKET_MAX_GAP = if (exists("TEAM_MODEL_MARKET_MAX_GAP", inherits = TRUE)) get("TEAM_MODEL_MARKET_MAX_GAP", envir = .GlobalEnv) else 0.15
  )
  on.exit({
    assign("KELLY_FRACTION", old_vals$KELLY_FRACTION, envir = .GlobalEnv)
    assign("MAX_EDGE", old_vals$MAX_EDGE, envir = .GlobalEnv)
    assign("MAX_STAKE", old_vals$MAX_STAKE, envir = .GlobalEnv)
    assign("UNIT_SIZE", old_vals$UNIT_SIZE, envir = .GlobalEnv)
    assign("UNIT_VALUE_USD", old_vals$UNIT_VALUE_USD, envir = .GlobalEnv)
    assign("SHRINKAGE_TEAM_MARKETS", old_vals$SHRINKAGE_TEAM_MARKETS, envir = .GlobalEnv)
    assign("TEAM_MODEL_MARKET_MAX_GAP", old_vals$TEAM_MODEL_MARKET_MAX_GAP, envir = .GlobalEnv)
  }, add = TRUE)

  assign("KELLY_FRACTION", 0.17, envir = .GlobalEnv)
  assign("MAX_EDGE", 0.09, envir = .GlobalEnv)
  assign("MAX_STAKE", 0.013, envir = .GlobalEnv)
  assign("UNIT_SIZE", 2.0, envir = .GlobalEnv)
  assign("UNIT_VALUE_USD", 40, envir = .GlobalEnv)
  assign("SHRINKAGE_TEAM_MARKETS", 0.85, envir = .GlobalEnv)
  assign("TEAM_MODEL_MARKET_MAX_GAP", 0.20, envir = .GlobalEnv)

  n_sim <- 200L
  home_pts <- c(rep(112, 130), rep(104, 70))
  away_pts <- c(rep(105, 130), rep(110, 70))
  mk_sim <- function(pts) {
    m <- cbind(points = pts, rebounds = rep(5, length(pts)), assists = rep(5, length(pts)), pra = pts + 10)
    colnames(m) <- c("points", "rebounds", "assists", "pra")
    m
  }
  game_result <- list(sim_list = list(h1 = mk_sim(home_pts), a1 = mk_sim(away_pts)))
  game_players <- data.frame(player_id = c("h1", "a1"), team = c("BOS", "LAL"), stringsAsFactors = FALSE)
  team_markets <- data.frame(
    event_id = c("evt1", "evt1"),
    game_id = c("g1", "g1"),
    home_team = c("BOS", "BOS"),
    away_team = c("LAL", "LAL"),
    market_type = c("h2h", "h2h"),
    side = c("home", "away"),
    line = c(NA_real_, NA_real_),
    odds = c(-110, -110),
    bookmaker = c("draftkings", "draftkings"),
    last_update_utc = c("2026-02-24T00:00:00Z", "2026-02-24T00:00:00Z"),
    source = c("test_fixture", "test_fixture"),
    stringsAsFactors = FALSE
  )

  out <- score_team_markets(game_result, game_players, team_markets, home_team = "BOS", away_team = "LAL")
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 2L)

  expected_stake <- conservative_kelly_stake(out$blended_prob, out$odds, KELLY_FRACTION, MAX_EDGE, MAX_STAKE)
  expected_units <- compute_stake_units(expected_stake, UNIT_SIZE)
  expected_usd <- compute_stake_usd(expected_units, UNIT_VALUE_USD)

  expect_equal(out$stake, expected_stake, tolerance = 1e-12)
  expect_equal(out$stake_units, expected_units, tolerance = 1e-12)
  expect_equal(out$stake_usd, expected_usd, tolerance = 1e-12)
})
