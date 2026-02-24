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

