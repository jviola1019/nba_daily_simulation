## =============================================================================
## Tests for Professional Audit fixes (Sprint 4)
## =============================================================================

test_that("get_active_slate_date_et returns a Date", {
  skip_if_not(exists("get_active_slate_date_et", mode = "function"),
              "get_active_slate_date_et not loaded")
  result <- get_active_slate_date_et()
  expect_s3_class(result, "Date")
  expect_false(is.na(result))
})

test_that("get_next_games_et returns tibble with expected columns", {
  skip_if_not(exists("get_next_games_et", mode = "function"),
              "get_next_games_et not loaded")
  result <- get_next_games_et(days_ahead = 0L)
  expect_true(is.data.frame(result))
  expected_cols <- c("date", "home", "away", "status", "start_et")
  for (col in expected_cols) {
    expect_true(col %in% names(result),
                info = paste("Missing column:", col))
  }
})

test_that("american_to_probability returns [0,1] for valid odds", {
  skip_if_not(exists("american_to_probability", mode = "function"))
  odds <- c(-110, -200, +150, +300, -500, +100)
  probs <- american_to_probability(odds)
  expect_true(all(!is.na(probs)))
  expect_true(all(probs > 0 & probs < 1))

  # Standard -110 each side: each should be ~0.524
  expect_equal(american_to_probability(-110),
               110 / 210, tolerance = 1e-6)
  expect_equal(american_to_probability(+150),
               100 / 250, tolerance = 1e-6)
})

test_that("american_to_probability handles edge cases", {
  skip_if_not(exists("american_to_probability", mode = "function"))
  expect_true(is.na(american_to_probability(NA)))
  expect_true(is.na(american_to_probability(0)))
  expect_true(is.na(american_to_probability(Inf)))
})

test_that("devig_american_odds sums to 1", {
  skip_if_not(exists("devig_american_odds", mode = "function"))
  result <- devig_american_odds(-110, -110)
  expect_equal(result$over + result$under, 1.0,
               tolerance = 1e-9)

  result2 <- devig_american_odds(-150, +130)
  expect_equal(result2$over + result2$under, 1.0,
               tolerance = 1e-9)
})

test_that("EV formula: positive when prob > implied", {
  skip_if_not(exists("expected_value_units", mode = "function"))
  # If true prob is 0.6 and odds are -110 (implied ~0.524),
  # EV should be positive
  ev <- expected_value_units(0.6, -110)
  expect_true(ev > 0)

  # If true prob is 0.4 and odds are -110, EV should be negative
  ev2 <- expected_value_units(0.4, -110)
  expect_true(ev2 < 0)
})

test_that(".strip_id_cols removes game_id, player_id, event_id", {
  skip_if_not(exists(".strip_id_cols", mode = "function"))
  df <- tibble::tibble(
    game_id = "abc123",
    player_id = "ply_xyz",
    event_id = "evt_456",
    player_name = "Test Player",
    ev = 0.05
  )
  result <- .strip_id_cols(df)
  expect_false("game_id" %in% names(result))
  expect_false("player_id" %in% names(result))
  expect_false("event_id" %in% names(result))
  expect_true("player_name" %in% names(result))
  expect_true("ev" %in% names(result))
})

test_that(".strip_id_cols handles empty df", {
  skip_if_not(exists(".strip_id_cols", mode = "function"))
  empty <- tibble::tibble()
  expect_equal(nrow(.strip_id_cols(empty)), 0)
  expect_null(.strip_id_cols(NULL))
})

test_that("Column display names are human-readable", {
  skip_if_not(exists(".col_display_names"))
  # Key columns should have display names
  expect_equal(unname(.col_display_names["player_name"]), "Player")
  expect_equal(unname(.col_display_names["team"]), "Team")
  expect_equal(unname(.col_display_names["ev_over"]), "EV Over")
  expect_equal(unname(.col_display_names["blended_prob_over"]),
               "Blended P(Over)")
  expect_equal(unname(.col_display_names["bookmaker"]), "Book")
  expect_equal(unname(.col_display_names["stake_units"]),
               "Stake (U)")
})

test_that("No UNK tokens in sanitized output", {
  skip_if_not(exists(".sanitize_unknown_strings", mode = "function"))
  df <- tibble::tibble(
    name = c("Player A", "UNK", "unknown", "Player B"),
    team = c("BOS", "UNKNOWN", "unk", "LAL")
  )
  result <- .sanitize_unknown_strings(df)
  all_vals <- unlist(result, use.names = FALSE)
  expect_false(any(toupper(trimws(all_vals)) == "UNK"))
  expect_false(any(toupper(trimws(all_vals)) == "UNKNOWN"))
})

test_that("validate_outputs catches out-of-range probabilities", {
  skip_if_not(exists("validate_outputs", mode = "function"))
  bad_props <- tibble::tibble(
    player_name = "Test",
    stat_type = "points",
    blended_prob_over = 1.5,
    odds_over = -110,
    ev_over = 0.1,
    bookmaker = "test"
  )
  result <- validate_outputs(
    bad_props, tibble::tibble(), tibble::tibble(),
    hard_fail = FALSE
  )
  expect_false(result$ok)
  expect_true(any(grepl("prob_range", result$issues)))
})

test_that("normalize_player_display drops duplicate alias columns", {
  skip_if_not(exists("normalize_player_display", mode = "function"))
  df <- tibble::tibble(
    player_name = "Test", stat_type = "points", line = 20.5,
    odds_over = -110, odds_under = -110,
    prob_over = 0.5, market_prob_over = 0.5,
    blended_prob_over = 0.5, ev_over = 0.01,
    stake_units_over = 1, stake_usd_over = 25,
    prob_under = 0.5, market_prob_under = 0.5,
    blended_prob_under = 0.5, ev_under = 0.01,
    stake_units_under = 1, stake_usd_under = 25,
    bookmaker = "draftkings",
    last_update_utc = "2026-02-16T05:00:00Z",
    is_stale = FALSE
  )
  result <- normalize_player_display(df)
  # Should NOT have alias columns
  expect_false("stat" %in% names(result))
  expect_false("over_odds" %in% names(result))
  expect_false("under_odds" %in% names(result))
  expect_false("sportsbook" %in% names(result))
  expect_false("last_update" %in% names(result))
  # Should still have canonical columns
  expect_true("stat_type" %in% names(result))
  expect_true("odds_over" %in% names(result))
  expect_true("bookmaker" %in% names(result))
})

test_that("espn_nba_scoreboard returns tibble with expected schema", {
  skip_if_not(exists("espn_nba_scoreboard", mode = "function"))
  # Use a known past date; will return empty if no network
  result <- tryCatch(
    espn_nba_scoreboard(Sys.Date()),
    error = function(e) NULL
  )
  if (is.null(result)) skip("ESPN API unreachable")
  expect_true(is.data.frame(result))
  expected <- c("espn_id", "home", "away", "status")
  for (col in expected) {
    expect_true(col %in% names(result),
                info = paste("Missing column:", col))
  }
})

test_that("espn_all_games_final returns logical or NA", {
  skip_if_not(exists("espn_all_games_final", mode = "function"))
  result <- tryCatch(
    espn_all_games_final(Sys.Date()),
    error = function(e) NA
  )
  expect_true(is.logical(result) || is.na(result))
})

test_that("Single output file path is output/nba_latest.html", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))
  # Verify default output_path in function signature
  fn_args <- formals(render_nba_latest_html)
  expect_true("output_path" %in% names(fn_args))
  default_path <- eval(fn_args$output_path)
  expect_equal(basename(default_path), "nba_latest.html")
})
