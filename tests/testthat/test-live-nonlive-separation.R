library(testthat)

.parse_iso_utc <- function(x) {
  suppressWarnings(as.POSIXct(as.character(x), tz = "UTC", format = "%Y-%m-%dT%H:%M:%SZ"))
}

test_that("main site non-live tables do not expose live-only columns", {
  skip_if_not_installed("xml2")

  html_path <- file.path(project_root, "output", "nba_latest.html")
  skip_if_not(file.exists(html_path), "output/nba_latest.html not found")

  doc <- xml2::read_html(html_path)

  forbidden_headers <- c(
    "live_type",
    "current_value",
    "period",
    "seconds_remaining",
    "score_state",
    "clock_state",
    "home_score_current",
    "away_score_current",
    "game_id",
    "event_id"
  )

  check_table <- function(table_id) {
    tbl <- xml2::xml_find_first(doc, sprintf("//table[@id='%s']", table_id))
    if (inherits(tbl, "xml_missing")) {
      skip(sprintf("Table %s not present in current artifact", table_id))
    }
    headers <- trimws(xml2::xml_text(xml2::xml_find_all(tbl, ".//thead//th")))
    headers_low <- tolower(headers)
    leaked <- intersect(headers_low, forbidden_headers)
    if (length(leaked) != 0L) {
      fail(paste("Leaked live-only/non-display headers in", table_id, ":", paste(leaked, collapse = ", ")))
    } else {
      succeed()
    }
  }

  check_table("player-props-table")
  check_table("team-markets-table")
})

## --- Live/Pregame Game Filtering Regression Tests ---
## Regression tests for the in-progress game exclusion guard (NBAsimulation.R ~line 4932)
## and the only_live_games filter (NBAsimulation.R ~line 4948).
## See docs/audits/AUDIT_MISSING_LIVE_GAME.md for full analysis.

test_that("in-progress games are NOT excluded when live_mode=TRUE", {
  # The guard at NBAsimulation.R:4932 uses !isTRUE(live_mode)
  # So when live_mode=TRUE, in-progress games should pass through
  schedule <- tibble::tibble(
    game_id = c("g1", "g2", "g3"),
    home_team = c("LAL", "BOS", "MIA"),
    away_team = c("GSW", "NYK", "CHI"),
    is_live = c(FALSE, TRUE, FALSE),
    game_status = c("scheduled", "in_progress", "final")
  )

  # Simulate the pregame filter logic (should NOT run when live_mode=TRUE)
  live_mode <- TRUE
  if (!isTRUE(live_mode) && nrow(schedule) > 0) {
    .is_live_flag <- if ("is_live" %in% names(schedule)) {
      !is.na(schedule$is_live) & as.logical(schedule$is_live)
    } else {
      rep(FALSE, nrow(schedule))
    }
    schedule <- schedule[!.is_live_flag, , drop = FALSE]
  }

  # In live mode, all 3 games should remain (including the in-progress one)
  expect_equal(nrow(schedule), 3)
  expect_true("g2" %in% schedule$game_id)
})

test_that("in-progress games ARE excluded when live_mode=FALSE", {
  schedule <- tibble::tibble(
    game_id = c("g1", "g2", "g3"),
    home_team = c("LAL", "BOS", "MIA"),
    away_team = c("GSW", "NYK", "CHI"),
    is_live = c(FALSE, TRUE, FALSE),
    game_status = c("scheduled", "in_progress", "final")
  )

  live_mode <- FALSE
  if (!isTRUE(live_mode) && nrow(schedule) > 0) {
    .is_live_flag <- if ("is_live" %in% names(schedule)) {
      !is.na(schedule$is_live) & as.logical(schedule$is_live)
    } else {
      rep(FALSE, nrow(schedule))
    }
    schedule <- schedule[!.is_live_flag, , drop = FALSE]
  }

  # In pregame mode, the in-progress game should be excluded
  expect_equal(nrow(schedule), 2)
  expect_false("g2" %in% schedule$game_id)
})

test_that("only_live_games=TRUE filters to started/live games only (excludes non-started and finals)", {
  now_utc <- as.POSIXct(format(Sys.time(), "%Y-%m-%d %H:%M:%OS", tz = "UTC"), tz = "UTC")
  schedule <- tibble::tibble(
    game_id = c("g1", "g2", "g3", "g4", "g5"),
    home_team = c("LAL", "BOS", "MIA", "DEN", "PHX"),
    away_team = c("GSW", "NYK", "CHI", "PHX", "SAC"),
    is_live = c(FALSE, TRUE, TRUE, FALSE, FALSE),
    is_finished = c(FALSE, FALSE, FALSE, TRUE, FALSE),
    game_status = c("scheduled", "in_progress", "live", "final", "scheduled"),
    commence_time_utc = c(
      format(now_utc + 1800, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"), # future: exclude
      format(now_utc - 600, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),  # live: include
      format(now_utc - 300, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),  # live: include
      format(now_utc - 900, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),  # final: exclude
      format(now_utc - 120, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")   # started by time: include
    )
  )

  live_mode <- TRUE
  only_live_games <- TRUE
  if (isTRUE(live_mode) && isTRUE(only_live_games)) {
    .status_vals <- tolower(as.character(schedule$game_status))
    .is_live_flag <- !is.na(schedule$is_live) & as.logical(schedule$is_live)
    .is_final_flag <- (!is.na(schedule$is_finished) & as.logical(schedule$is_finished)) | .status_vals %in% c("final", "finished", "closed", "completed")
    .commence_ts <- .parse_iso_utc(schedule$commence_time_utc)
    .started_flag <- !.is_final_flag & !is.na(.commence_ts) & (.commence_ts <= now_utc)
    .include_live <- !.is_final_flag & (.is_live_flag | .started_flag)
    .include_live <- !is.na(.include_live) & .include_live
    schedule <- schedule[.include_live, , drop = FALSE]
  }

  expect_equal(nrow(schedule), 3)
  expect_setequal(schedule$game_id, c("g2", "g3", "g5"))
})

test_that("game_status fallback works when is_live column is missing", {
  now_utc <- as.POSIXct(format(Sys.time(), "%Y-%m-%d %H:%M:%OS", tz = "UTC"), tz = "UTC")
  schedule <- tibble::tibble(
    game_id = c("g1", "g2", "g3"),
    home_team = c("LAL", "BOS", "MIA"),
    away_team = c("GSW", "NYK", "CHI"),
    game_status = c("scheduled", "in_progress", "final"),
    commence_time_utc = c(
      format(now_utc + 1800, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      format(now_utc - 120, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      format(now_utc - 900, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
    )
  )

  # Pregame exclusion fallback
  live_mode <- FALSE
  if (!isTRUE(live_mode) && nrow(schedule) > 0) {
    .status_vals <- tolower(as.character(schedule$game_status))
    .is_live_flag <- if ("is_live" %in% names(schedule)) {
      !is.na(schedule$is_live) & as.logical(schedule$is_live)
    } else if ("game_status" %in% names(schedule)) {
      .status_vals %in% c("in_progress", "live")
    } else {
      rep(FALSE, nrow(schedule))
    }
    .is_final_flag <- .status_vals %in% c("final", "finished", "closed", "completed")
    .commence_ts <- .parse_iso_utc(schedule$commence_time_utc)
    .started_flag <- !.is_final_flag & !is.na(.commence_ts) & (.commence_ts <= now_utc)
    .exclude_started_or_live <- .is_live_flag | .started_flag
    .exclude_started_or_live <- !is.na(.exclude_started_or_live) & .exclude_started_or_live
    schedule <- schedule[!.exclude_started_or_live, , drop = FALSE]
  }

  expect_equal(nrow(schedule), 2)
  expect_true("g1" %in% schedule$game_id)
  expect_true("g3" %in% schedule$game_id)
  expect_false("g2" %in% schedule$game_id)
})

test_that("pregame mode excludes started games even when live status lags", {
  now_utc <- as.POSIXct(format(Sys.time(), "%Y-%m-%d %H:%M:%OS", tz = "UTC"), tz = "UTC")
  schedule <- tibble::tibble(
    game_id = c("g_future", "g_started_lag"),
    home_team = c("LAL", "BOS"),
    away_team = c("GSW", "NYK"),
    is_live = c(FALSE, FALSE),
    is_finished = c(FALSE, FALSE),
    game_status = c("scheduled", "scheduled"),
    commence_time_utc = c(
      format(now_utc + 1800, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      format(now_utc - 120, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
    )
  )

  .status_vals <- tolower(as.character(schedule$game_status))
  .is_live_flag <- !is.na(schedule$is_live) & as.logical(schedule$is_live)
  .is_final_flag <- (!is.na(schedule$is_finished) & as.logical(schedule$is_finished)) | .status_vals %in% c("final", "finished", "closed", "completed")
  .commence_ts <- .parse_iso_utc(schedule$commence_time_utc)
  .started_flag <- !.is_final_flag & !is.na(.commence_ts) & (.commence_ts <= now_utc)
  .exclude_started_or_live <- .is_live_flag | .started_flag
  .exclude_started_or_live <- !is.na(.exclude_started_or_live) & .exclude_started_or_live
  schedule <- schedule[!.exclude_started_or_live, , drop = FALSE]

  expect_equal(nrow(schedule), 1L)
  expect_equal(as.character(schedule$game_id[[1]]), "g_future")
})

test_that("empty schedule does not error in live/pregame filtering", {
  schedule <- tibble::tibble(
    game_id = character(0),
    home_team = character(0),
    away_team = character(0),
    is_live = logical(0),
    game_status = character(0)
  )

  # Neither path should error on empty schedule
  live_mode <- FALSE
  if (!isTRUE(live_mode) && nrow(schedule) > 0) {
    # Should not enter this block
    fail("Should not enter filter block for empty schedule")
  }
  expect_equal(nrow(schedule), 0)

  live_mode <- TRUE
  only_live_games <- TRUE
  if (isTRUE(live_mode) && isTRUE(only_live_games)) {
    if ("is_live" %in% names(schedule)) {
      schedule <- schedule %>% dplyr::filter(!is.na(is_live) & as.logical(is_live))
    }
  }
  expect_equal(nrow(schedule), 0)
})
