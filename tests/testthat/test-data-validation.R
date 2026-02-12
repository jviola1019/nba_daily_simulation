context("Data validation module")

library(testthat)

## =============================================================================
## validate_required_columns tests
## =============================================================================

test_that("validate_required_columns passes for valid data frame", {
  df <- data.frame(a = 1, b = 2, c = 3)
  expect_true(validate_required_columns(df, c("a", "b"), "test"))
})

test_that("validate_required_columns fails for missing columns (strict)", {
  df <- data.frame(a = 1, b = 2)
  expect_error(validate_required_columns(df, c("a", "b", "c"), "test", strict = TRUE),
               "missing required columns.*c")
})

test_that("validate_required_columns returns FALSE for missing columns (non-strict)", {
  df <- data.frame(a = 1, b = 2)
  expect_warning(
    result <- validate_required_columns(df, c("a", "c"), "test", strict = FALSE)
  )
  expect_false(result)
})

test_that("validate_required_columns fails for NULL input (strict)", {
  expect_error(validate_required_columns(NULL, c("a"), "test", strict = TRUE), "NULL")
})

test_that("validate_required_columns returns FALSE for NULL input (non-strict)", {
  result <- validate_required_columns(NULL, c("a"), "test", strict = FALSE)
  expect_false(result)
})

test_that("validate_required_columns fails for empty data frame (strict)", {
  df <- data.frame(a = numeric(0), b = numeric(0))
  expect_error(validate_required_columns(df, c("a"), "test", strict = TRUE), "zero rows")
})

test_that("validate_required_columns fails for non-data-frame (strict)", {
  expect_error(validate_required_columns(list(a = 1), c("a"), "test", strict = TRUE),
               "not a data frame")
})

## =============================================================================
## validate_numeric_column tests
## =============================================================================

test_that("validate_numeric_column passes for valid numeric vector", {
  expect_true(validate_numeric_column(c(1, 2, 3), "test"))
})

test_that("validate_numeric_column fails for character input", {
  expect_error(validate_numeric_column(c("a", "b"), "test"), "must be numeric")
})

test_that("validate_numeric_column enforces min_val", {
  expect_error(validate_numeric_column(c(-1, 5), "test", min_val = 0), "below minimum")
})

test_that("validate_numeric_column enforces max_val", {
  expect_error(validate_numeric_column(c(5, 200), "test", max_val = 100), "above maximum")
})

test_that("validate_numeric_column allows NA by default", {
  expect_true(validate_numeric_column(c(1, NA, 3), "test"))
})

test_that("validate_numeric_column fails on NA when allow_na = FALSE", {
  expect_error(validate_numeric_column(c(1, NA, 3), "test", allow_na = FALSE), "NA values")
})

test_that("validate_numeric_column ignores NA for min/max checks", {
  expect_true(validate_numeric_column(c(NA, 5, 10), "test", min_val = 0, max_val = 15))
})

## =============================================================================
## validate_probability_column tests
## =============================================================================

test_that("validate_probability_column passes for valid probabilities", {
  expect_true(validate_probability_column(c(0.1, 0.5, 0.9), "test"))
})

test_that("validate_probability_column fails for values > 1", {
  expect_error(validate_probability_column(c(0.5, 1.5), "test"), "above maximum")
})

test_that("validate_probability_column fails for values < 0", {
  expect_error(validate_probability_column(c(-0.1, 0.5), "test"), "below minimum")
})

## =============================================================================
## validate_player_logs tests
## =============================================================================

test_that("validate_player_logs passes for valid data", {
  df <- data.frame(
    game_id = "g1", game_date = as.Date("2025-01-15"),
    player_id = "p1", player_name = "Test Player", team = "BOS",
    minutes = 30, points = 20, rebounds = 8, assists = 5,
    stringsAsFactors = FALSE
  )
  expect_true(validate_player_logs(df))
})

test_that("validate_player_logs fails for missing columns", {
  df <- data.frame(game_id = "g1", player_id = "p1", minutes = 30)
  expect_error(validate_player_logs(df), "missing required columns")
})

test_that("validate_player_logs fails for out-of-range points", {
  df <- data.frame(
    game_id = "g1", game_date = as.Date("2025-01-15"),
    player_id = "p1", player_name = "Test", team = "BOS",
    minutes = 30, points = 150, rebounds = 8, assists = 5,
    stringsAsFactors = FALSE
  )
  expect_error(validate_player_logs(df), "above maximum")
})

test_that("validate_player_logs fails for negative minutes", {
  df <- data.frame(
    game_id = "g1", game_date = as.Date("2025-01-15"),
    player_id = "p1", player_name = "Test", team = "BOS",
    minutes = -5, points = 20, rebounds = 8, assists = 5,
    stringsAsFactors = FALSE
  )
  expect_error(validate_player_logs(df), "below minimum")
})

## =============================================================================
## validate_prop_lines tests
## =============================================================================

test_that("validate_prop_lines passes for valid data", {
  df <- data.frame(
    player_id = "p1", player_name = "Test",
    stat = "points", line = 20.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  expect_true(validate_prop_lines(df))
})

test_that("validate_prop_lines accepts PRA stat type", {
  df <- data.frame(
    player_id = "p1", player_name = "Test",
    stat = "pra", line = 30.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  expect_true(validate_prop_lines(df))
})

test_that("validate_prop_lines fails for unknown stat type (strict)", {
  df <- data.frame(
    player_id = "p1", player_name = "Test",
    stat = "steals", line = 1.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  expect_error(validate_prop_lines(df, strict = TRUE), "unknown stat")
})

## =============================================================================
## validate_player_rates tests
## =============================================================================

test_that("validate_player_rates passes for valid data", {
  df <- data.frame(
    player_id = "p1", mu_pts = 20, mu_reb = 8, mu_ast = 5,
    theta_pts = 8, theta_reb = 6, theta_ast = 4,
    projected_minutes = 32,
    stringsAsFactors = FALSE
  )
  expect_true(validate_player_rates(df))
})

test_that("validate_player_rates fails for negative mu", {
  df <- data.frame(
    player_id = "p1", mu_pts = -5, mu_reb = 8, mu_ast = 5,
    theta_pts = 8, theta_reb = 6, theta_ast = 4,
    projected_minutes = 32,
    stringsAsFactors = FALSE
  )
  expect_error(validate_player_rates(df), "below minimum")
})

test_that("validate_player_rates fails for projected_minutes > 48", {
  df <- data.frame(
    player_id = "p1", mu_pts = 20, mu_reb = 8, mu_ast = 5,
    theta_pts = 8, theta_reb = 6, theta_ast = 4,
    projected_minutes = 55,
    stringsAsFactors = FALSE
  )
  expect_error(validate_player_rates(df), "above maximum")
})

## =============================================================================
## check_data_freshness tests
## =============================================================================

test_that("check_data_freshness returns FALSE for non-existent file", {
  expect_false(check_data_freshness("nonexistent_file_xyz.rds", 24))
})

test_that("check_data_freshness returns TRUE for fresh file", {
  tmp <- tempfile()
  writeLines("test", tmp)
  on.exit(unlink(tmp))
  ## File just created; should be fresh within 24 hours
  expect_true(check_data_freshness(tmp, 24))
})

test_that("check_data_freshness returns FALSE for stale file", {
  tmp <- tempfile()
  writeLines("test", tmp)
  on.exit(unlink(tmp))
  ## 0 max age hours => file is always stale unless created in the same second
  Sys.sleep(0.1)
  expect_false(check_data_freshness(tmp, 0))
})

## =============================================================================
## Required column constants exist
## =============================================================================

test_that("required column constants are defined", {
  expect_true(is.character(PLAYER_LOG_REQUIRED_COLS))
  expect_true(length(PLAYER_LOG_REQUIRED_COLS) > 0)
  expect_true(is.character(PROP_LINE_REQUIRED_COLS))
  expect_true(is.character(INJURY_REQUIRED_COLS))
  expect_true(is.character(PLAYER_RATE_REQUIRED_COLS))
  expect_true(is.character(SCHEDULE_REQUIRED_COLS))
})
