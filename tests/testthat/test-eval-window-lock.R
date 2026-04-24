## Sprint 15 Track 3 — eval-window immutability invariant.
## backtest/eval_windows_sprint15.json pins a SHA-256 on the walk-forward
## CSV. If the CSV mutates after sprint start, the shootout harness refuses
## to run. This test enforces that the registration and the source CSV
## still agree.

context("Sprint 15 eval-window hash lock")

library(testthat)

test_that("eval_windows_sprint15.json hash matches its source CSV", {
  win_path <- file.path("..", "..", "backtest", "eval_windows_sprint15.json")
  skip_if_not(file.exists(win_path), "eval window spec not present")
  skip_if_not_installed("jsonlite")
  skip_if_not_installed("digest")

  spec <- jsonlite::fromJSON(win_path, simplifyVector = TRUE)
  expect_true(!is.null(spec$source_csv$path))
  expect_true(!is.null(spec$source_csv$sha256))
  expect_true(!is.null(spec$folds$seed))

  ## The recorded path is project-relative; tests run from tests/testthat.
  abs_csv <- file.path("..", "..", spec$source_csv$path)
  skip_if_not(file.exists(abs_csv), "source CSV not present on disk")

  obs_hash <- digest::digest(file = abs_csv, algo = "sha256")
  expect_identical(obs_hash, spec$source_csv$sha256,
                   info = "Eval-window CSV has mutated since pre-registration.")
  expect_identical(as.integer(spec$folds$seed), 20260423L)
})

test_that("eval_windows spec keys are present and well-formed", {
  win_path <- file.path("..", "..", "backtest", "eval_windows_sprint15.json")
  skip_if_not(file.exists(win_path), "eval window spec not present")
  skip_if_not_installed("jsonlite")
  spec <- jsonlite::fromJSON(win_path, simplifyVector = TRUE)

  required <- c("source_csv", "folds", "player_props", "team_markets")
  for (k in required) expect_true(!is.null(spec[[k]]), info = paste("missing", k))

  expect_true(is.numeric(spec$player_props$n_rows_resolved) ||
                is.integer(spec$player_props$n_rows_resolved))
  expect_true(is.numeric(spec$team_markets$n_rows_resolved) ||
                is.integer(spec$team_markets$n_rows_resolved))
  expect_true(spec$player_props$n_rows_resolved >= 1000L)
  expect_identical(as.integer(spec$folds$seed), 20260423L)
})
