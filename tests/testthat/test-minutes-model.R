context("Minutes uncertainty model")

library(testthat)

## =============================================================================
## get_minutes_sd tests
## =============================================================================

test_that("get_minutes_sd returns correct SD for known statuses", {
  sds <- get_minutes_sd(c("Active", "Questionable", "Out"))
  expect_equal(sds[1], MINUTES_SD_HEALTHY)
  expect_equal(sds[2], MINUTES_SD_QUESTIONABLE)
  expect_equal(sds[3], 0.0)
})

test_that("get_minutes_sd returns healthy SD for unknown status", {
  sd <- get_minutes_sd("UnknownStatus")
  expect_equal(sd, MINUTES_SD_HEALTHY)
})

test_that("get_minutes_sd is vectorized", {
  statuses <- c("Active", "Probable", "Doubtful")
  sds <- get_minutes_sd(statuses)
  expect_length(sds, 3)
  expect_true(sds[1] < sds[2])
  expect_true(sds[2] < sds[3])
})

## =============================================================================
## simulate_minutes tests
## =============================================================================

test_that("simulate_minutes returns correct length", {
  sims <- simulate_minutes(32, "Active", n_sim = 1000L)
  expect_length(sims, 1000)
})

test_that("simulate_minutes is non-negative and capped at 48", {
  set.seed(42)
  sims <- simulate_minutes(32, "Questionable", n_sim = 5000L)
  expect_true(all(sims >= 0))
  expect_true(all(sims <= 48))
})

test_that("simulate_minutes mean is close to projected for healthy", {
  set.seed(42)
  sims <- simulate_minutes(32, "Active", n_sim = 10000L)
  expect_equal(mean(sims), 32, tolerance = 0.5)
})

test_that("simulate_minutes has wider spread for questionable", {
  set.seed(42)
  healthy <- simulate_minutes(32, "Active", n_sim = 5000L)
  set.seed(42)
  quest <- simulate_minutes(32, "Questionable", n_sim = 5000L)
  expect_true(sd(quest) > sd(healthy))
})

test_that("simulate_minutes returns constant for Out status", {
  sims <- simulate_minutes(0, "Out", n_sim = 100L)
  expect_true(all(sims == 0))
})

test_that("simulate_minutes returns constant for zero projected", {
  sims <- simulate_minutes(0, "Active", n_sim = 100L)
  expect_true(all(sims == 0))
})

## =============================================================================
## simulate_all_minutes tests
## =============================================================================

test_that("simulate_all_minutes returns matrix with correct dimensions", {
  rates <- data.frame(
    player_id = c("p1", "p2", "p3"),
    projected_minutes = c(32, 28, 25),
    injury_status = c("Active", "Probable", "Questionable"),
    stringsAsFactors = FALSE
  )

  min_mat <- simulate_all_minutes(rates, n_sim = 500L)
  expect_true(is.matrix(min_mat))
  expect_equal(nrow(min_mat), 500)
  expect_equal(ncol(min_mat), 3)
  expect_equal(colnames(min_mat), c("p1", "p2", "p3"))
})

test_that("simulate_all_minutes handles missing injury_status", {
  rates <- data.frame(
    player_id = c("p1", "p2"),
    projected_minutes = c(32, 28),
    stringsAsFactors = FALSE
  )

  min_mat <- simulate_all_minutes(rates, n_sim = 100L)
  expect_equal(ncol(min_mat), 2)
  ## Should default to Active (healthy SD)
  expect_true(all(min_mat >= 0))
})
