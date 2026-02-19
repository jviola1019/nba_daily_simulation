context("Math QA hard-fail checks")

library(testthat)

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
