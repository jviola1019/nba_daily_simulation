test_that("backtest integrity label alignment supports mixed player and team market semantics", {
  if (!exists("audit_backtest_integrity", mode = "function")) {
    source(file.path(project_root, "R", "backtest_integrity.R"))
  }

  bt <- data.frame(
    game_date = as.Date(c("2026-02-21", "2026-02-21", "2026-02-21", "2026-02-21", "2026-02-21", "2026-02-21")),
    projection_domain = c("player_props", "team_markets", "team_markets", "team_markets", "team_markets", "team_markets"),
    market_type = c(NA, "spreads", "spreads", "totals", "totals", "h2h"),
    side = c(NA, "away", "home", "under", "over", "home"),
    player_name = c("Test Player", NA, NA, NA, NA, NA),
    stat = c("points", "spreads", "spreads", "totals", "totals", "h2h"),
    line = c(10.5, 18.5, -18.5, 219.5, 219.5, 0),
    actual_value = c(12, -17, 17, 214, 230, 5),
    actual_over = c(1, 1, 0, 1, 1, 1),
    actual_push = c(0L, 0L, 0L, 0L, 0L, 0L),
    prob_over_recal = c(0.60, 0.55, 0.45, 0.52, 0.57, 0.61),
    stringsAsFactors = FALSE
  )

  res <- audit_backtest_integrity(
    backtest_df = bt,
    resolve_label_sample = FALSE,
    write_log = FALSE
  )

  expect_true(is.list(res))
  expect_true(is.data.frame(res$checks))
  label_row <- res$checks[res$checks$check_id == "label_alignment_rows", , drop = FALSE]
  expect_equal(nrow(label_row), 1L)
  expect_false(isTRUE(label_row$failed[[1]]))
  expect_equal(as.integer(label_row$n_issue[[1]]), 0L)
})

test_that("backtest integrity label mismatch includes row-level diagnostic detail (Sprint 24)", {
  if (!exists("audit_backtest_integrity", mode = "function")) {
    source(file.path(project_root, "R", "backtest_integrity.R"))
  }

  bt <- data.frame(
    game_date = as.Date(c("2026-02-21", "2026-02-21", "2026-02-21")),
    projection_domain = c("player_props", "player_props", "player_props"),
    player_name = c("LeBron James", "Stephen Curry", "Nikola Jokic"),
    stat = c("points", "assists", "rebounds"),
    line = c(25.5, 8.5, 12.5),
    actual_value = c(28, 10, 15),
    actual_over = c(0, 1, 1),    # row 1: actual=28 > line=25.5, should be 1 but stored 0 = MISMATCH
    actual_push = c(0L, 0L, 0L),
    prob_over_recal = c(0.55, 0.60, 0.65),
    stringsAsFactors = FALSE
  )

  res <- audit_backtest_integrity(
    backtest_df = bt,
    resolve_label_sample = FALSE,
    write_log = FALSE
  )

  label_row <- res$checks[res$checks$check_id == "label_alignment_rows", , drop = FALSE]
  expect_equal(nrow(label_row), 1L)
  expect_true(isTRUE(label_row$failed[[1]]))
  expect_equal(as.integer(label_row$n_issue[[1]]), 1L)

  ## Sprint 24: detail string should include player name and stat for debugging
  detail_str <- as.character(label_row$detail[[1]])
  expect_true(grepl("LeBron James", detail_str, fixed = TRUE),
              label = "Mismatch detail must include player name")
  expect_true(grepl("points", detail_str, fixed = TRUE),
              label = "Mismatch detail must include stat type")
  expect_true(grepl("25.5", detail_str, fixed = TRUE),
              label = "Mismatch detail must include line value")
})

