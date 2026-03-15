context("Publish policy immutability assertions")

library(testthat)

test_that("assert_publish_policy_immutable passes when runtime mirrors policy", {
  skip_if_not(exists("assert_publish_policy_immutable", mode = "function"))

  results <- list(
    publish_state = "A",
    execution_enabled = TRUE,
    execution_enabled_player_props = TRUE,
    execution_enabled_team_markets = TRUE,
    staking_enabled = TRUE,
    recommendations_enabled = TRUE,
    publish_policy = list(
      state = "A",
      execution_enabled = TRUE,
      execution_enabled_player_props = TRUE,
      execution_enabled_team_markets = TRUE,
      staking_enabled = TRUE,
      recommendations_enabled = TRUE
    ),
    meta = list(
      publish_state = "A",
      execution_enabled = TRUE,
      execution_enabled_player_props = TRUE,
      execution_enabled_team_markets = TRUE,
      staking_enabled = TRUE,
      recommendations_enabled = TRUE
    )
  )

  expect_invisible(assert_publish_policy_immutable(results, context = "unit_test"))
})

test_that("assert_publish_policy_immutable fails on mutation mismatch", {
  skip_if_not(exists("assert_publish_policy_immutable", mode = "function"))

  results <- list(
    publish_state = "A",
    execution_enabled = FALSE,
    publish_policy = list(
      state = "A",
      execution_enabled = TRUE,
      staking_enabled = TRUE,
      recommendations_enabled = TRUE
    ),
    meta = list(
      publish_state = "A",
      execution_enabled = FALSE,
      staking_enabled = TRUE,
      recommendations_enabled = TRUE
    )
  )

  expect_error(
    assert_publish_policy_immutable(results, context = "unit_test"),
    regexp = "immutability assertion failed",
    ignore.case = TRUE
  )
})

