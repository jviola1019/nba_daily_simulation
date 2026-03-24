context("Feature engineering module")

library(testthat)

## =============================================================================
## compute_opponent_adjustments tests
## =============================================================================

test_that("compute_opponent_adjustments returns factors around 1.0", {
  logs <- data.frame(
    game_id = rep(paste0("g", 1:40), each = 2),
    player_id = rep(c("p1", "p2"), 40),
    opponent = rep(c("LAL", "BOS"), each = 2, length.out = 80),
    minutes = rep(30, 80),
    points = rpois(80, 20),
    rebounds = rpois(80, 7),
    assists = rpois(80, 5),
    stringsAsFactors = FALSE
  )

  result <- compute_opponent_adjustments(logs)
  expect_true(is.data.frame(result))
  expect_true(nrow(result) > 0)
  expect_true(all(c("opponent", "opp_pts_factor") %in% names(result)))
  ## Factors should be centered around 1.0
  expect_true(all(result$opp_pts_factor > 0.5))
  expect_true(all(result$opp_pts_factor < 2.0))
})

test_that("compute_opponent_adjustments returns empty for empty logs", {
  result <- compute_opponent_adjustments(data.frame())
  expect_equal(nrow(result), 0)
})

test_that("compute_opponent_adjustments returns empty for NULL", {
  result <- compute_opponent_adjustments(NULL)
  expect_equal(nrow(result), 0)
})

## =============================================================================
## detect_back_to_backs tests
## =============================================================================

test_that("detect_back_to_backs identifies consecutive games", {
  schedule <- data.frame(
    game_id = c("g1", "g2", "g3"),
    game_date = as.Date(c("2026-01-10", "2026-01-11", "2026-01-15")),
    home_team = c("BOS", "BOS", "BOS"),
    away_team = c("LAL", "NYK", "MIA"),
    stringsAsFactors = FALSE
  )

  result <- detect_back_to_backs(schedule)
  expect_true(is.data.frame(result))
  expect_true("is_b2b" %in% names(result))

  ## Jan 11 should be a B2B for BOS (played Jan 10)
  bos_jan11 <- result %>%
    filter(team == "BOS", game_date == as.Date("2026-01-11"))
  expect_true(nrow(bos_jan11) > 0)
  expect_true(bos_jan11$is_b2b[1])

  ## Jan 15 should NOT be a B2B
  bos_jan15 <- result %>%
    filter(team == "BOS", game_date == as.Date("2026-01-15"))
  expect_false(bos_jan15$is_b2b[1])
})

test_that("detect_back_to_backs returns empty for empty schedule", {
  result <- detect_back_to_backs(data.frame())
  expect_equal(nrow(result), 0)
})

## =============================================================================
## apply_situational_adjustments tests
## =============================================================================

test_that("home players get a boost from apply_situational_adjustments", {
  rates <- data.frame(
    player_id = c("p1", "p2"),
    team = c("BOS", "LAL"),
    mu_pts = c(20, 20),
    mu_reb = c(7, 7),
    mu_ast = c(5, 5),
    stringsAsFactors = FALSE
  )

  schedule_row <- data.frame(
    home_team = "BOS", away_team = "LAL",
    game_date = as.Date("2026-01-10"),
    stringsAsFactors = FALSE
  )

  result <- apply_situational_adjustments(rates, schedule_row = schedule_row)

  ## Home player (BOS) should have slightly higher mu
  expect_true(result$mu_pts[result$team == "BOS"] >
              rates$mu_pts[rates$team == "BOS"])
  ## Away player should be unchanged (no opponent adj, no B2B)
  expect_equal(result$mu_pts[result$team == "LAL"],
               rates$mu_pts[rates$team == "LAL"])
})

test_that("opponent adjustments modify mu values", {
  rates <- data.frame(
    player_id = "p1", team = "BOS",
    mu_pts = 20, mu_reb = 7, mu_ast = 5,
    stringsAsFactors = FALSE
  )

  opp_adj <- tibble::tibble(
    opponent = "LAL",
    opp_pts_factor = 1.10,  # Bad defense (allows 10% more)
    opp_reb_factor = 1.05,
    opp_ast_factor = 0.95
  )

  schedule_row <- data.frame(
    home_team = "BOS", away_team = "LAL",
    game_date = as.Date("2026-01-10"),
    stringsAsFactors = FALSE
  )

  result <- apply_situational_adjustments(
    rates, opp_adjustments = opp_adj, schedule_row = schedule_row
  )

  ## Points should be boosted (bad defense + home court)
  expect_true(result$mu_pts > 20)
  ## Assists should be slightly reduced (good defense vs assists)
  ## but home court adds 1%, so net depends on magnitude
  ## Just verify it's modified
  expect_false(result$mu_ast == 5)
})

test_that("apply_situational_adjustments handles NULL inputs", {
  rates <- data.frame(
    player_id = "p1", team = "BOS",
    mu_pts = 20, mu_reb = 7, mu_ast = 5,
    stringsAsFactors = FALSE
  )

  result <- apply_situational_adjustments(rates)
  expect_equal(result$mu_pts, 20)
})

test_that("apply_situational_adjustments handles empty rates", {
  rates <- data.frame(
    player_id = character(), team = character(),
    mu_pts = numeric(), mu_reb = numeric(), mu_ast = numeric(),
    stringsAsFactors = FALSE
  )
  result <- apply_situational_adjustments(rates)
  expect_equal(nrow(result), 0)
})

## =============================================================================
## Sprint 19: detect_back_to_backs days_rest column
## =============================================================================

test_that("detect_back_to_backs returns days_rest column", {
  schedule <- data.frame(
    game_id = c("g1", "g2", "g3"),
    game_date = as.Date(c("2026-01-10", "2026-01-11", "2026-01-15")),
    home_team = c("BOS", "BOS", "BOS"),
    away_team = c("LAL", "NYK", "MIA"),
    stringsAsFactors = FALSE
  )
  result <- detect_back_to_backs(schedule)
  expect_true("days_rest" %in% names(result))

  ## Jan 11: days_rest = 1 (B2B)
  bos_jan11 <- result %>% filter(team == "BOS", game_date == as.Date("2026-01-11"))
  expect_equal(bos_jan11$days_rest[1], 1)

  ## Jan 15: days_rest = 4
  bos_jan15 <- result %>% filter(team == "BOS", game_date == as.Date("2026-01-15"))
  expect_equal(bos_jan15$days_rest[1], 4)
})

## =============================================================================
## Sprint 19: Stat-specific B2B penalties
## =============================================================================

test_that("stat-specific B2B penalties apply different multipliers per stat", {
  old_b2b_stat <- get0("B2B_RATE_MULTIPLIER_BY_STAT", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_b2b_stat)) {
      suppressWarnings(rm("B2B_RATE_MULTIPLIER_BY_STAT", envir = .GlobalEnv))
    } else {
      assign("B2B_RATE_MULTIPLIER_BY_STAT", old_b2b_stat, envir = .GlobalEnv)
    }
  })
  assign("B2B_RATE_MULTIPLIER_BY_STAT",
         list(points = 0.90, rebounds = 0.95, assists = 0.92),
         envir = .GlobalEnv)

  rates <- data.frame(
    player_id = "p1", team = "BOS",
    mu_pts = 20, mu_reb = 10, mu_ast = 6,
    stringsAsFactors = FALSE
  )
  schedule_row <- data.frame(
    home_team = "LAL", away_team = "BOS",
    game_date = as.Date("2026-01-11"),
    stringsAsFactors = FALSE
  )
  b2b_info <- tibble::tibble(
    team = "BOS", game_date = as.Date("2026-01-11"),
    is_b2b = TRUE, days_rest = 1
  )

  result <- apply_situational_adjustments(rates, schedule_row = schedule_row,
                                          b2b_info = b2b_info)
  expect_equal(result$mu_pts[1], 20 * 0.90, tolerance = 0.01)
  expect_equal(result$mu_reb[1], 10 * 0.95, tolerance = 0.01)
  expect_equal(result$mu_ast[1], 6 * 0.92, tolerance = 0.01)
})

## =============================================================================
## Sprint 19: Extended rest bonus
## =============================================================================

test_that("extended rest bonus applies for 3+ days rest", {
  old_thresh <- get0("REST_DAYS_BONUS_THRESHOLD", envir = .GlobalEnv)
  old_mult   <- get0("REST_DAYS_BONUS_MULTIPLIER", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_thresh)) suppressWarnings(rm("REST_DAYS_BONUS_THRESHOLD", envir = .GlobalEnv))
    else assign("REST_DAYS_BONUS_THRESHOLD", old_thresh, envir = .GlobalEnv)
    if (is.null(old_mult)) suppressWarnings(rm("REST_DAYS_BONUS_MULTIPLIER", envir = .GlobalEnv))
    else assign("REST_DAYS_BONUS_MULTIPLIER", old_mult, envir = .GlobalEnv)
  })
  assign("REST_DAYS_BONUS_THRESHOLD", 3L, envir = .GlobalEnv)
  assign("REST_DAYS_BONUS_MULTIPLIER", 1.05, envir = .GlobalEnv)

  rates <- data.frame(
    player_id = "p1", team = "BOS",
    mu_pts = 20, mu_reb = 10, mu_ast = 6,
    stringsAsFactors = FALSE
  )
  schedule_row <- data.frame(
    home_team = "LAL", away_team = "BOS",
    game_date = as.Date("2026-01-15"),
    stringsAsFactors = FALSE
  )
  b2b_info <- tibble::tibble(
    team = "BOS", game_date = as.Date("2026-01-15"),
    is_b2b = FALSE, days_rest = 5
  )

  result <- apply_situational_adjustments(rates, schedule_row = schedule_row,
                                          b2b_info = b2b_info)
  expect_equal(result$mu_pts[1], 20 * 1.05, tolerance = 0.01)
  expect_equal(result$mu_reb[1], 10 * 1.05, tolerance = 0.01)
})

## =============================================================================
## Sprint 19: Home/away rate splits
## =============================================================================

test_that("home/away rate splits adjust mu based on venue-specific rates", {
  old_ha <- get0("USE_HOME_AWAY_RATE_SPLIT", envir = .GlobalEnv)
  old_min <- get0("HOME_AWAY_MIN_GAMES_PER_SPLIT", envir = .GlobalEnv)
  old_shrink <- get0("HOME_AWAY_SHRINK_TOWARD_OVERALL", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_ha)) suppressWarnings(rm("USE_HOME_AWAY_RATE_SPLIT", envir = .GlobalEnv))
    else assign("USE_HOME_AWAY_RATE_SPLIT", old_ha, envir = .GlobalEnv)
    if (is.null(old_min)) suppressWarnings(rm("HOME_AWAY_MIN_GAMES_PER_SPLIT", envir = .GlobalEnv))
    else assign("HOME_AWAY_MIN_GAMES_PER_SPLIT", old_min, envir = .GlobalEnv)
    if (is.null(old_shrink)) suppressWarnings(rm("HOME_AWAY_SHRINK_TOWARD_OVERALL", envir = .GlobalEnv))
    else assign("HOME_AWAY_SHRINK_TOWARD_OVERALL", old_shrink, envir = .GlobalEnv)
  })
  assign("USE_HOME_AWAY_RATE_SPLIT", TRUE, envir = .GlobalEnv)
  assign("HOME_AWAY_MIN_GAMES_PER_SPLIT", 5L, envir = .GlobalEnv)
  assign("HOME_AWAY_SHRINK_TOWARD_OVERALL", 0.50, envir = .GlobalEnv)

  ## Player performs better at home: rate_pts_home = 0.70 vs overall 0.60
  rates <- data.frame(
    player_id = "p1", team = "BOS",
    mu_pts = 20, mu_reb = 7, mu_ast = 5,
    rate_pts = 0.60, rate_reb = 0.22, rate_ast = 0.15,
    rate_pts_home = 0.70, rate_reb_home = 0.24, rate_ast_home = 0.16,
    n_home = 15L,
    rate_pts_away = 0.50, rate_reb_away = 0.20, rate_ast_away = 0.14,
    n_away = 15L,
    stringsAsFactors = FALSE
  )
  schedule_row <- data.frame(
    home_team = "BOS", away_team = "LAL",
    game_date = as.Date("2026-01-10"),
    stringsAsFactors = FALSE
  )

  result <- apply_situational_adjustments(rates, schedule_row = schedule_row)

  ## Home rate for pts: blended = 0.50 * 0.70 + 0.50 * 0.60 = 0.65
  ## Adjustment = 0.65 / 0.60 = 1.0833
  ## mu_pts = 20 * 1.0833 = 21.67
  expect_true(result$mu_pts[1] > 20)  # home boost
  expect_equal(result$mu_pts[1], 20 * (0.65 / 0.60), tolerance = 0.01)
})

test_that("home/away rate splits fall back to flat multiplier for low-sample players", {
  old_ha <- get0("USE_HOME_AWAY_RATE_SPLIT", envir = .GlobalEnv)
  old_min <- get0("HOME_AWAY_MIN_GAMES_PER_SPLIT", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_ha)) suppressWarnings(rm("USE_HOME_AWAY_RATE_SPLIT", envir = .GlobalEnv))
    else assign("USE_HOME_AWAY_RATE_SPLIT", old_ha, envir = .GlobalEnv)
    if (is.null(old_min)) suppressWarnings(rm("HOME_AWAY_MIN_GAMES_PER_SPLIT", envir = .GlobalEnv))
    else assign("HOME_AWAY_MIN_GAMES_PER_SPLIT", old_min, envir = .GlobalEnv)
  })
  assign("USE_HOME_AWAY_RATE_SPLIT", TRUE, envir = .GlobalEnv)
  assign("HOME_AWAY_MIN_GAMES_PER_SPLIT", 5L, envir = .GlobalEnv)

  ## Player with only 3 home games (below threshold)
  rates <- data.frame(
    player_id = "p1", team = "BOS",
    mu_pts = 20, mu_reb = 7, mu_ast = 5,
    rate_pts = 0.60, rate_reb = 0.22, rate_ast = 0.15,
    rate_pts_home = 0.70, rate_reb_home = 0.24, rate_ast_home = 0.16,
    n_home = 3L,  # below threshold
    rate_pts_away = 0.50, rate_reb_away = 0.20, rate_ast_away = 0.14,
    n_away = 15L,
    stringsAsFactors = FALSE
  )
  schedule_row <- data.frame(
    home_team = "BOS", away_team = "LAL",
    game_date = as.Date("2026-01-10"),
    stringsAsFactors = FALSE
  )

  home_mult <- if (exists("HOME_COURT_MULTIPLIER")) HOME_COURT_MULTIPLIER else 1.01
  result <- apply_situational_adjustments(rates, schedule_row = schedule_row)

  ## Should fall back to flat multiplier
  expect_equal(result$mu_pts[1], 20 * home_mult, tolerance = 0.01)
})

test_that("home/away safety clamp limits adjustment to [0.85, 1.15]", {
  old_ha <- get0("USE_HOME_AWAY_RATE_SPLIT", envir = .GlobalEnv)
  old_min <- get0("HOME_AWAY_MIN_GAMES_PER_SPLIT", envir = .GlobalEnv)
  old_shrink <- get0("HOME_AWAY_SHRINK_TOWARD_OVERALL", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_ha)) suppressWarnings(rm("USE_HOME_AWAY_RATE_SPLIT", envir = .GlobalEnv))
    else assign("USE_HOME_AWAY_RATE_SPLIT", old_ha, envir = .GlobalEnv)
    if (is.null(old_min)) suppressWarnings(rm("HOME_AWAY_MIN_GAMES_PER_SPLIT", envir = .GlobalEnv))
    else assign("HOME_AWAY_MIN_GAMES_PER_SPLIT", old_min, envir = .GlobalEnv)
    if (is.null(old_shrink)) suppressWarnings(rm("HOME_AWAY_SHRINK_TOWARD_OVERALL", envir = .GlobalEnv))
    else assign("HOME_AWAY_SHRINK_TOWARD_OVERALL", old_shrink, envir = .GlobalEnv)
  })
  assign("USE_HOME_AWAY_RATE_SPLIT", TRUE, envir = .GlobalEnv)
  assign("HOME_AWAY_MIN_GAMES_PER_SPLIT", 5L, envir = .GlobalEnv)
  assign("HOME_AWAY_SHRINK_TOWARD_OVERALL", 0.0, envir = .GlobalEnv)  # No blending (extreme)

  ## Player with extreme home/away split (home rate 2x overall)
  rates <- data.frame(
    player_id = "p1", team = "BOS",
    mu_pts = 20, mu_reb = 7, mu_ast = 5,
    rate_pts = 0.50, rate_reb = 0.22, rate_ast = 0.15,
    rate_pts_home = 1.00, rate_reb_home = 0.22, rate_ast_home = 0.15,
    n_home = 10L,
    rate_pts_away = 0.50, rate_reb_away = 0.22, rate_ast_away = 0.15,
    n_away = 10L,
    stringsAsFactors = FALSE
  )
  schedule_row <- data.frame(
    home_team = "BOS", away_team = "LAL",
    game_date = as.Date("2026-01-10"),
    stringsAsFactors = FALSE
  )

  result <- apply_situational_adjustments(rates, schedule_row = schedule_row)

  ## pts adjustment = 1.00/0.50 = 2.0, clamped to 1.15
  expect_equal(result$mu_pts[1], 20 * 1.15, tolerance = 0.01)
  ## reb/ast: rate_home == rate_overall, so adjustment = 1.0, no change
  expect_equal(result$mu_reb[1], 7, tolerance = 0.01)
})

## =============================================================================
## Sprint 19: Opponent defense shrinkage
## =============================================================================

test_that("opponent defense factors shrink toward 1.0 for small samples", {
  old_shrink_n <- get0("OPP_ADJ_SHRINKAGE_N", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_shrink_n)) suppressWarnings(rm("OPP_ADJ_SHRINKAGE_N", envir = .GlobalEnv))
    else assign("OPP_ADJ_SHRINKAGE_N", old_shrink_n, envir = .GlobalEnv)
  })
  assign("OPP_ADJ_SHRINKAGE_N", 20L, envir = .GlobalEnv)

  ## Create logs where LAL is a very bad defense (allows 2x league avg in pts)
  ## but only has 5 games (should be shrunk toward 1.0)
  set.seed(42)
  logs <- data.frame(
    game_id = paste0("g", 1:100),
    player_id = paste0("p", rep(1:10, each = 10)),
    opponent = c(rep("LAL", 10), rep("BOS", 30), rep("CHI", 30), rep("MIA", 30)),
    minutes = rep(30, 100),
    points = c(rpois(10, 40), rpois(90, 20)),  # LAL allows 40 pts vs 20
    rebounds = rpois(100, 7),
    assists = rpois(100, 5),
    stringsAsFactors = FALSE
  )

  result <- compute_opponent_adjustments(logs)

  ## LAL should have opp_pts_factor > 1.0 but shrunk toward 1.0
  lal <- result %>% filter(opponent == "LAL")
  if (nrow(lal) > 0) {
    ## With shrinkage at n=5/20 = 0.25 weight, raw factor ~2.0:
    ## shrunk = 0.25 * 2.0 + 0.75 * 1.0 = 1.25
    expect_true(lal$opp_pts_factor < 1.60)  # well below raw ~2.0
    expect_true(lal$opp_pts_factor > 1.0)   # but still above neutral
  }

  ## Teams with many games should retain most of their raw factor
  bos <- result %>% filter(opponent == "BOS")
  if (nrow(bos) > 0) {
    ## With n≈10-15 games / 20 = 0.50-0.75 weight, raw factor close to 1.0
    ## shrunk should also be close to 1.0
    expect_true(abs(bos$opp_pts_factor - 1.0) < 0.3)
  }
})

## =============================================================================
## Sprint 19: Config validation
## =============================================================================

test_that("Sprint 19 config params are present and valid", {
  ## B2B stat-specific
  expect_true(exists("B2B_RATE_MULTIPLIER_BY_STAT"))
  expect_true(is.list(B2B_RATE_MULTIPLIER_BY_STAT))
  for (stat in c("points", "rebounds", "assists")) {
    v <- B2B_RATE_MULTIPLIER_BY_STAT[[stat]]
    expect_true(is.numeric(v) && v >= 0.80 && v <= 1.00,
                info = paste("B2B_RATE_MULTIPLIER_BY_STAT$", stat))
  }

  ## Rest bonus
  expect_true(exists("REST_DAYS_BONUS_THRESHOLD"))
  expect_true(REST_DAYS_BONUS_THRESHOLD >= 2)
  expect_true(exists("REST_DAYS_BONUS_MULTIPLIER"))
  expect_true(REST_DAYS_BONUS_MULTIPLIER >= 1.0 && REST_DAYS_BONUS_MULTIPLIER <= 1.10)

  ## Home/away rate splits
  expect_true(exists("USE_HOME_AWAY_RATE_SPLIT"))
  expect_true(is.logical(USE_HOME_AWAY_RATE_SPLIT))
  expect_true(exists("HOME_AWAY_MIN_GAMES_PER_SPLIT"))
  expect_true(HOME_AWAY_MIN_GAMES_PER_SPLIT >= 3)
  expect_true(exists("HOME_AWAY_SHRINK_TOWARD_OVERALL"))
  expect_true(HOME_AWAY_SHRINK_TOWARD_OVERALL >= 0 && HOME_AWAY_SHRINK_TOWARD_OVERALL <= 1)

  ## Opponent shrinkage
  expect_true(exists("OPP_ADJ_SHRINKAGE_N"))
  expect_true(OPP_ADJ_SHRINKAGE_N >= 5)
})
