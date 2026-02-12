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
