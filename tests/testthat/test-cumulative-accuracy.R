context("Cumulative accuracy from backtest")

library(testthat)

test_that("postgame_cumulative_from_backtest computes cumulative outputs from resolved rows", {
  skip_if_not(exists("postgame_cumulative_from_backtest", mode = "function"))

  td <- tempfile("cum_acc_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  n <- 48L
  dates <- rep(seq.Date(as.Date("2026-02-19"), by = "day", length.out = 4L), each = 12L)
  idx <- seq_len(n)
  actual_over <- as.integer((idx %% 3L) != 0L)
  prob_raw <- pmin(pmax(0.20 + 0.012 * idx, 0.02), 0.98)
  prob_cal <- pmin(pmax(prob_raw + ifelse(actual_over == 1L, 0.03, -0.02), 0.02), 0.98)
  market <- pmin(pmax(0.50 + sin(idx / 4) * 0.08, 0.05), 0.95)
  prob_blended <- pmin(pmax(0.7 * market + 0.3 * prob_cal, 0.02), 0.98)
  prob_recal <- pmin(pmax(prob_blended + ifelse(actual_over == 1L, 0.015, -0.010), 0.02), 0.98)

  bt <- tibble::tibble(
    game_date = as.character(dates),
    player_name = sprintf("Player %02d", idx),
    stat = rep(c("points", "rebounds", "assists", "points"), length.out = n),
    line = rep(c(19.5, 7.5, 5.5), length.out = n),
    prob_over = prob_raw,
    prob_over_cal = prob_cal,
    blended_prob_over = prob_blended,
    prob_over_recal = prob_recal,
    market_prob_over = market,
    over_odds = rep(c(-110, -105, 120, -125), length.out = n),
    under_odds = rep(c(-110, -115, -140, 105), length.out = n),
    actual_value = rep(c(22, 6, 7, 18), length.out = n),
    actual_over = actual_over,
    actual_push = c(rep(0L, n - 4L), 1L, 1L, 0L, 0L),
    ev = prob_recal - market,
    edge = prob_recal - market,
    stake_units = rep(c(0.2, 0.4, 0.8), length.out = n),
    source = rep("snapshot_archive", n)
  )
  bt_file <- file.path(td, "walk_forward_test.csv")
  utils::write.csv(bt, bt_file, row.names = FALSE)

  out <- postgame_cumulative_from_backtest(backtest_file = bt_file, min_resolved = 10L, max_detail_rows = 500L)

  expect_equal(out$status, "cumulative")
  expect_gt(as.integer(out$total_rows %||% 0L), 0L)
  expect_gt(as.integer(out$resolved_rows %||% 0L), 0L)
  expect_true(all(c(
    "game_date", "n_props", "n_correct", "hit_rate", "cum_props", "cum_correct", "cum_accuracy",
    "profit_rows_covered", "stake_coverage_pct", "total_units_wagered", "profit_units", "roi_units",
    "profit_$", "cumulative_profit_$", "cumulative_roi"
  ) %in% names(out$per_date_summary)))
  expect_true(all(c("game_date", "player_name", "stat", "line", "model_prob_over", "actual_value", "actual_over", "correct") %in% names(out$per_game_detail)))
  expect_true(all(c("stat_type", "n", "coverage", "brier", "logloss", "directional_accuracy", "ece", "cal_slope", "cal_intercept") %in% names(out$cumulative_summary)))
  expect_gt(nrow(out$per_date_summary), 0L)
  expect_gt(nrow(out$per_game_detail), 0L)
  expect_gt(nrow(out$model_comparison), 0L)
  expect_gt(nrow(out$model_paired), 0L)
  expect_gt(nrow(out$roi_by_decile), 0L)
  expect_gt(nrow(out$precision_at_k), 0L)
  expect_true("model_recal" %in% as.character(out$model_comparison$model %||% character()))
  expect_true(all(diff(as.Date(out$per_date_summary$game_date)) >= 0))
  expect_true(all(out$per_date_summary$cum_accuracy >= 0 & out$per_date_summary$cum_accuracy <= 1))
  if (nrow(out$per_date_summary) > 1L) {
    cum_profit <- out$per_date_summary[["cumulative_profit_$"]]
    day_profit <- out$per_date_summary[["profit_$"]]
    delta <- diff(cum_profit)
    expect_equal(delta, day_profit[-1], tolerance = 1e-8)
  }
})

test_that("postgame_cumulative_from_backtest returns no_data when resolved rows are insufficient", {
  skip_if_not(exists("postgame_cumulative_from_backtest", mode = "function"))

  td <- tempfile("cum_acc_small_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    game_date = c("2026-02-19", "2026-02-19"),
    player_name = c("A", "B"),
    stat = c("points", "rebounds"),
    line = c(10.5, 6.5),
    prob_over = c(0.55, 0.45),
    prob_over_cal = c(0.56, 0.44),
    blended_prob_over = c(0.54, 0.46),
    prob_over_recal = c(0.55, 0.45),
    market_prob_over = c(0.52, 0.48),
    over_odds = c(-110, -110),
    under_odds = c(-110, -110),
    actual_value = c(12, 4),
    actual_over = c(1L, 0L),
    actual_push = c(0L, 0L),
    ev = c(0.01, -0.01),
    edge = c(0.03, -0.03),
    stake_units = c(0.2, NA_real_),
    source = c("snapshot_archive", "snapshot_archive")
  )
  bt_file <- file.path(td, "walk_forward_test.csv")
  utils::write.csv(bt, bt_file, row.names = FALSE)

  out <- postgame_cumulative_from_backtest(backtest_file = bt_file, min_resolved = 10L)
  expect_equal(out$status, "no_data")
  expect_equal(as.integer(out$resolved_rows %||% 0L), 0L)
  expect_equal(nrow(out$per_date_summary %||% tibble::tibble()), 0L)
})

test_that("postgame_cumulative_from_backtest computes daily profit accounting from real resolved rows and excludes pushes", {
  skip_if_not(exists("postgame_cumulative_from_backtest", mode = "function"))

  td <- tempfile("cum_profit_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    game_date = c("2026-02-19", "2026-02-19", "2026-02-19", "2026-02-20"),
    player_name = c("A", "B", "C", "D"),
    stat = c("points", "rebounds", "assists", "points"),
    line = c(20.5, 8.5, 5.5, 22.5),
    prob_over = c(0.60, 0.40, 0.55, 0.49),
    prob_over_cal = c(0.61, 0.39, 0.56, 0.48),
    blended_prob_over = c(0.62, 0.38, 0.57, 0.47),
    prob_over_recal = c(0.63, 0.37, 0.58, 0.46),
    market_prob_over = c(0.52, 0.50, 0.51, 0.50),
    over_odds = c(-110, 150, -120, -105),
    under_odds = c(-110, -180, 100, -115),
    actual_value = c(25, 6, 6, 20),
    actual_over = c(1L, 0L, NA, 0L),
    actual_push = c(0L, 0L, 1L, 0L),
    stake_units_over = c(1, NA, 1, 0.5),
    stake_units_under = c(NA, 2, NA, 0.5),
    stake_units = c(NA, NA, NA, NA),
    source = "snapshot_archive"
  )
  bt_file <- file.path(td, "walk_forward_test.csv")
  utils::write.csv(bt, bt_file, row.names = FALSE)

  old_unit <- if (exists("UNIT_VALUE_USD", inherits = TRUE)) get("UNIT_VALUE_USD", envir = .GlobalEnv) else NULL
  on.exit({
    if (!is.null(old_unit)) assign("UNIT_VALUE_USD", old_unit, envir = .GlobalEnv)
  }, add = TRUE)
  assign("UNIT_VALUE_USD", 10, envir = .GlobalEnv)

  out <- postgame_cumulative_from_backtest(backtest_file = bt_file, min_resolved = 2L, max_detail_rows = 500L)
  expect_equal(out$status, "cumulative")

  day1 <- out$per_date_summary[out$per_date_summary$game_date == as.Date("2026-02-19"), , drop = FALSE]
  day2 <- out$per_date_summary[out$per_date_summary$game_date == as.Date("2026-02-20"), , drop = FALSE]
  expect_equal(nrow(day1), 1L)
  expect_equal(nrow(day2), 1L)

  ## Day 1: row1 over wins at -110 on 1u => +0.9090909; row2 under wins at -180 on 2u => +1.1111111
  ## push row excluded entirely
  expect_equal(day1$profit_rows_covered, 2L)
  expect_equal(day1$total_units_wagered, 3, tolerance = 1e-8)
  expect_equal(day1$profit_units, 0.9090909091 + 1.1111111111, tolerance = 1e-6)
  expect_equal(day1$`profit_$`, day1$profit_units * 10, tolerance = 1e-8)

  ## Day 2: pred<0.5 => under chosen, actual_over=0 => under wins at -115 on 0.5u
  expect_equal(day2$profit_rows_covered, 1L)
  expect_equal(day2$total_units_wagered, 0.5, tolerance = 1e-8)
  expect_equal(day2$profit_units, 0.5 * (100 / 115), tolerance = 1e-6)

  expect_equal(
    tail(out$per_date_summary$`cumulative_profit_$`, 1),
    sum(out$per_date_summary$`profit_$`, na.rm = TRUE),
    tolerance = 1e-8
  )
})

test_that("postgame_cumulative_from_backtest appends pending as-of row without altering cumulative metrics", {
  skip_if_not(exists("postgame_cumulative_from_backtest", mode = "function"))

  td <- tempfile("cum_pending_row_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    game_date = c(rep("2026-02-23", 4), rep("2026-02-24", 4)),
    player_name = paste("P", 1:8),
    stat = rep(c("points", "rebounds"), 4),
    line = rep(c(20.5, 8.5), 4),
    prob_over = c(0.55, 0.45, 0.58, 0.42, 0.60, 0.40, 0.52, 0.48),
    prob_over_cal = c(0.56, 0.44, 0.59, 0.41, 0.61, 0.39, 0.53, 0.47),
    blended_prob_over = c(0.57, 0.43, 0.60, 0.40, 0.62, 0.38, 0.54, 0.46),
    prob_over_recal = c(0.58, 0.42, 0.61, 0.39, 0.63, 0.37, 0.55, 0.45),
    market_prob_over = rep(c(0.52, 0.48), 4),
    over_odds = rep(-110, 8),
    under_odds = rep(-110, 8),
    actual_value = c(22, 7, 24, 6, 19, 9, 18, 8),
    actual_over = c(1L, 0L, 1L, 0L, 0L, 1L, 0L, 0L),
    actual_push = rep(0L, 8),
    stake_units = rep(0.5, 8),
    source = "snapshot_archive"
  )
  bt_file <- file.path(td, "walk_forward_test.csv")
  utils::write.csv(bt, bt_file, row.names = FALSE)

  out <- postgame_cumulative_from_backtest(
    backtest_file = bt_file,
    min_resolved = 4L,
    as_of_date = as.Date("2026-02-25")
  )

  expect_equal(out$status, "cumulative")
  expect_true(isTRUE(out$as_of_pending_row_appended))
  expect_equal(as.character(out$resolved_through_date), "2026-02-24")
  expect_equal(as.character(out$as_of_date), "2026-02-25")

  trend <- out$per_date_summary
  expect_true("date_status" %in% names(trend))
  expect_equal(as.character(tail(trend$game_date, 1)), "2026-02-25")
  expect_equal(as.character(tail(trend$date_status, 1)), "pending_unsettled")
  expect_equal(tail(trend$n_props, 1), 0L)
  expect_true(is.na(tail(trend$hit_rate, 1)))

  prev <- trend[nrow(trend) - 1L, , drop = FALSE]
  last <- trend[nrow(trend), , drop = FALSE]
  expect_equal(last$cum_props, prev$cum_props)
  expect_equal(last$cum_correct, prev$cum_correct)
  expect_equal(last$cum_accuracy, prev$cum_accuracy)
  expect_equal(last$`cumulative_profit_$`, prev$`cumulative_profit_$`)
})

test_that("postgame_cumulative_from_backtest emits resolved-only side monitor and team market quality panels", {
  skip_if_not(exists("postgame_cumulative_from_backtest", mode = "function"))

  td <- tempfile("cum_side_team_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    projection_domain = c(rep("player_props", 5), rep("team_markets", 4)),
    game_date = c(rep("2026-02-23", 4), "2026-02-24", rep("2026-02-24", 4)),
    game_id = c(paste0("p", 1:5), rep("t1", 4)),
    event_id = c(paste0("pe", 1:5), rep("te1", 4)),
    player_name = c("A", "B", "C", "D", "E", rep(NA, 4)),
    stat = c("points", "points", "rebounds", "assists", "points", "h2h", "spreads", "totals", "h2h"),
    market_type = c(rep(NA_character_, 5), "h2h", "spreads", "totals", "h2h"),
    side = c("over", "under", NA, "under", "over", "home", "away", "over", "away"),
    line = c(20.5, 21.5, 8.5, 5.5, 18.5, NA, 4.5, 221.5, NA),
    prob_over = c(0.58, 0.40, 0.45, 0.35, 0.62, 0.82, 0.79, 0.76, 0.81),
    prob_over_cal = c(0.60, 0.38, 0.44, 0.34, 0.64, 0.84, 0.80, 0.77, 0.83),
    blended_prob_over = c(0.59, 0.39, 0.43, 0.33, 0.63, 0.58, 0.44, 0.55, 0.42),
    prob_over_recal = c(0.61, 0.37, 0.42, 0.32, 0.65, NA, NA, NA, NA),
    team_model_prob_preblend = c(rep(NA_real_, 5), 0.84, 0.80, 0.77, 0.83),
    market_prob_over = c(0.52, 0.49, 0.51, 0.50, 0.53, 0.56, 0.48, 0.51, 0.44),
    over_odds = c(-110, -115, 125, -120, -105, NA, NA, NA, NA),
    under_odds = c(-110, -105, -150, 100, -115, NA, NA, NA, NA),
    odds = c(rep(NA_real_, 5), -130, -110, -108, 110),
    ev_over = c(0.03, -0.04, -0.02, -0.03, 0.05, rep(NA_real_, 4)),
    ev_under = c(-0.03, 0.04, 0.06, 0.02, -0.05, rep(NA_real_, 4)),
    stake_units_over = c(1.0, NA, 0.5, NA, 1.2, rep(NA_real_, 4)),
    stake_units_under = c(NA, 1.5, 0.8, 1.0, NA, rep(NA_real_, 4)),
    stake_units = c(NA, NA, NA, NA, NA, 0.5, 0.5, 0.5, 0.5),
    actual_value = c(24, 18, 7, 4, 19, NA, NA, NA, NA),
    actual_over = c(1L, 0L, 0L, NA, 1L, 1L, 0L, 1L, 0L),
    actual_push = c(0L, 0L, 0L, 1L, 0L, 0L, 0L, 0L, 0L),
    source = c(rep("snapshot_archive", 5), rep("espn_scoreboard_odds", 4)),
    bookmaker = c(rep("DraftKings", 9))
  )
  bt_file <- file.path(td, "walk_forward_test.csv")
  utils::write.csv(bt, bt_file, row.names = FALSE)

  out <- postgame_cumulative_from_backtest(backtest_file = bt_file, min_resolved = 4L, side_slice_min_n = 2L)
  expect_equal(out$status, "cumulative")

  sb <- out$side_balance_monitor
  expect_true(is.data.frame(sb))
  expect_gt(nrow(sb), 0L)
  expect_true(all(sb$window_days %in% c(7L, 30L)))
  ## Player prop resolved non-push rows are 4 (one push excluded from 5 prop rows)
  sb30 <- sb[sb$window_days == 30L, , drop = FALSE]
  expect_true(nrow(sb30) > 0L)
  expect_equal(sum(sb30$resolved_rows), 4L)
  expect_equal(sum(sb30$pos_ev_over_n), 2L)  # rows A + E
  expect_equal(sum(sb30$pos_ev_under_n), 2L) # rows B + C (push row D excluded)
  expect_equal(sum(sb30$realized_over_rows) + sum(sb30$realized_under_rows), 4L)

  sc <- out$side_calibration_slices
  expect_true(is.data.frame(sc))
  expect_gt(nrow(sc), 0L)
  expect_true(all(sc$status %in% c("ok", "insufficient n (<2)")))

  tq_src <- out$team_market_quality_by_source
  expect_true(is.data.frame(tq_src))
  expect_equal(sum(tq_src$resolved_rows), 4L)
  expect_true(any(tolower(as.character(tq_src$source)) == "espn_scoreboard_odds"))

  tq_blk <- out$team_market_quality_blockers
  expect_true(is.data.frame(tq_blk))
  expect_true(any(grepl("ESPN fallback", tq_blk$value, fixed = TRUE)))
})
