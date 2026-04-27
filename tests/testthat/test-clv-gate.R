test_that("CLV ledgers and log use corrected side-probability sign", {
  skip_if_not(exists("clv_append_opening_lines", mode = "function"))
  td <- tempfile("clv_")
  dir.create(td)
  opening <- file.path(td, "opening.csv")
  closing <- file.path(td, "closing.csv")
  logf <- file.path(td, "clv.csv")
  props_open <- tibble::tibble(
    event_id = "g1", game_id = "g1", player_id = "p1", player_name = "Test Player",
    stat_type = "points", line = 20.5, bookmaker = "draftkings",
    odds_over = -110, odds_under = -110, market_prob_over = 0.50, market_prob_under = 0.50,
    line_opened_utc = "2026-04-24T18:00:00Z", last_update_utc = "2026-04-24T18:00:00Z"
  )
  props_close <- props_open
  props_close$market_prob_over <- 0.56
  props_close$market_prob_under <- 0.44
  clv_append_opening_lines(props_open, ledger_file = opening, now_utc = "2026-04-24T18:00:00Z")
  clv_append_closing_lines(props_close, ledger_file = closing, now_utc = "2026-04-24T23:00:00Z")
  rec <- tibble::tibble(
    event_id = "g1", game_id = "g1", player_id = "p1", player_name = "Test Player",
    stat_type = "points", side = "over", line = 20.5, bookmaker = "draftkings",
    model_prob = 0.52, odds = -110, recommendation_type = "single_leg"
  )
  rows <- clv_write_log(rec, closing_lines = read.csv(closing), opening_lines = read.csv(opening),
                        log_file = logf, cycle_id = "cyc1", now_utc = "2026-04-24T23:01:00Z")
  expect_true(file.exists(logf))
  expect_equal(round(rows$clv_bps[1]), 400)
  audit <- clv_audit(log_file = logf, min_picks = 1, min_mean_bps = 100)
  expect_true(audit$overall$promotion_ok[1])
})

