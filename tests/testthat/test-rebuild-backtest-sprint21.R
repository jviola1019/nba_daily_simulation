library(testthat)

if (!exists("rebuild_backtest_sprint21_main", mode = "function")) {
  src <- file.path(project_root, "scripts", "rebuild_backtest_sprint21.R")
  if (file.exists(src)) {
    source(src, local = .GlobalEnv, chdir = FALSE)
  }
}

test_that("dry-run preview flags no-games historical candidates explicitly", {
  skip_if_not(exists("rebuild_backtest_sprint21_preview_dates", mode = "function"))

  dates <- as.Date(c("2026-02-19", "2026-02-20"))
  seen <- character()
  preview <- rebuild_backtest_sprint21_preview_dates(
    cached_dates = dates,
    probe_date_fn = function(date) {
      seen <<- c(seen, as.character(as.Date(date)))
      if (identical(as.Date(date), as.Date("2026-02-19"))) {
        return(list(
          candidate_status = "no_games_candidate",
          executed_date = as.Date(NA),
          warning = "No schedule events found for requested=2026-02-19 in strict historical mode."
        ))
      }
      list(
        candidate_status = "eligible",
        executed_date = as.Date("2026-02-20"),
        warning = ""
      )
    }
  )

  expect_equal(seen, as.character(dates))
  expect_equal(nrow(preview), 2L)
  expect_equal(as.character(preview$candidate_status[[1]]), "no_games_candidate")
  expect_true(is.na(preview$executed_date[[1]]))
  expect_match(preview$warning[[1]], "No schedule events found", fixed = TRUE)
  expect_equal(as.character(preview$candidate_status[[2]]), "eligible")
  expect_equal(as.character(preview$executed_date[[2]]), "2026-02-20")
})

test_that("strict replay records skipped no-games dates and never allows rollover", {
  skip_if_not(exists("rebuild_backtest_sprint21_replay_dates", mode = "function"))

  td <- tempfile("replay_harness_")
  snap_dir <- file.path(td, "snapshots")
  bt_dir <- file.path(td, "results")
  dir.create(snap_dir, recursive = TRUE, showWarnings = FALSE)
  dir.create(bt_dir, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  score_calls <- list()
  build_calls <- list()
  score_fn <- function(date,
                       n_sim,
                       force_refresh,
                       live_mode,
                       hide_finished,
                       allow_rollover,
                       snapshot_dir) {
    score_calls[[length(score_calls) + 1L]] <<- list(
      date = as.Date(date),
      allow_rollover = allow_rollover
    )

    if (identical(as.Date(date), as.Date("2026-02-19"))) {
      return(list(
        results = list(),
        requested_date = as.Date(date),
        schedule_date_used = as.Date(date),
        availability_reason = "No active games remain for requested=2026-02-19 and allow_rollover=FALSE.",
        prop_side_bias_profile_meta = list(
          enabled = FALSE,
          reason = "no_walk_forward_file",
          rows_used = 0L,
          file = NA_character_
        )
      ))
    }

    snapshot_file <- file.path(
      snapshot_dir,
      sprintf("simulation_results_%s.rds", format(as.Date(date), "%Y-%m-%d"))
    )
    saveRDS(
      list(list(
        game_id = "g1",
        home_team = "BOS",
        away_team = "LAL",
        prop_probs = tibble::tibble(stat = "points", line = 25.5)
      )),
      snapshot_file
    )
    list(
      results = list(g1 = list(prop_probs = tibble::tibble(stat = "points", line = 25.5))),
      requested_date = as.Date(date),
      schedule_date_used = as.Date(date),
      availability_reason = NA_character_,
      prop_side_bias_profile_meta = list(
        enabled = FALSE,
        reason = "no_walk_forward_file",
        rows_used = 0L,
        file = NA_character_
      )
    )
  }
  build_fn <- function(snapshot_dir, out_dir, end_date) {
    build_calls[[length(build_calls) + 1L]] <<- as.Date(end_date)
    out_file <- file.path(
      out_dir,
      sprintf("walk_forward_2026-02-20_%s.csv", format(as.Date(end_date), "%Y-%m-%d"))
    )
    utils::write.csv(
      data.frame(
        game_date = as.Date("2026-02-20"),
        actual_over = 1,
        stat = "points",
        prob_over = 0.55,
        prob_over_recal = 0.55,
        market_prob_over = 0.50,
        stringsAsFactors = FALSE
      ),
      out_file,
      row.names = FALSE
    )
    list(
      file = out_file,
      rows = 1L,
      resolved_rows = 1L,
      resolved_non_push = 1L,
      push_rows = 0L,
      push_rate = 0,
      resolved_span_days = 1L
    )
  }

  out <- rebuild_backtest_sprint21_replay_dates(
    cached_dates = as.Date(c("2026-02-19", "2026-02-20")),
    n_sim = 1000L,
    snapshot_dir = snap_dir,
    bt_dir = bt_dir,
    allow_rollover = FALSE,
    score_fn = score_fn,
    build_backtest_fn = build_fn
  )

  expect_equal(length(score_calls), 2L)
  expect_true(all(vapply(score_calls, function(x) identical(x$allow_rollover, FALSE), logical(1))))
  expect_equal(length(build_calls), 1L)
  expect_equal(as.character(build_calls[[1L]]), "2026-02-20")
  expect_equal(out$succeeded, 1L)
  expect_equal(out$skipped, 1L)
  expect_equal(out$failed, 0L)
  expect_equal(nrow(out$manifest), 2L)
  expect_equal(as.character(out$manifest$status[[1]]), "skipped_no_games")
  expect_equal(as.character(out$manifest$status[[2]]), "rebuilt")
  expect_true(is.na(out$manifest$snapshot_file[[1]]))
  expect_true(file.exists(out$manifest$snapshot_file[[2]]))
})

test_that("cumulative replay exposes prior walk-forward state only on later dates", {
  skip_if_not(exists("rebuild_backtest_sprint21_replay_dates", mode = "function"))

  td <- tempfile("replay_side_bias_")
  snap_dir <- file.path(td, "snapshots")
  bt_dir <- file.path(td, "results")
  dir.create(snap_dir, recursive = TRUE, showWarnings = FALSE)
  dir.create(bt_dir, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  visible_bt_counts <- integer()
  score_fn <- function(date,
                       n_sim,
                       force_refresh,
                       live_mode,
                       hide_finished,
                       allow_rollover,
                       snapshot_dir) {
    visible_bt_counts <<- c(
      visible_bt_counts,
      length(list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE))
    )

    snapshot_file <- file.path(
      snapshot_dir,
      sprintf("simulation_results_%s.rds", format(as.Date(date), "%Y-%m-%d"))
    )
    saveRDS(
      list(list(
        game_id = sprintf("g_%s", format(as.Date(date), "%Y%m%d")),
        home_team = "BOS",
        away_team = "LAL",
        prop_probs = tibble::tibble(stat = "points", line = 25.5)
      )),
      snapshot_file
    )
    side_bias_enabled <- length(list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$")) > 0L
    list(
      results = list(g1 = list(prop_probs = tibble::tibble(stat = "points", line = 25.5))),
      requested_date = as.Date(date),
      schedule_date_used = as.Date(date),
      availability_reason = NA_character_,
      prop_side_bias_profile_meta = list(
        enabled = side_bias_enabled,
        reason = if (side_bias_enabled) "profile_loaded" else "no_walk_forward_file",
        rows_used = if (side_bias_enabled) 125L else 0L,
        file = if (side_bias_enabled) list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)[1] else NA_character_
      )
    )
  }
  build_fn <- function(snapshot_dir, out_dir, end_date) {
    out_file <- file.path(
      out_dir,
      sprintf("walk_forward_2026-01-04_%s.csv", format(as.Date(end_date), "%Y-%m-%d"))
    )
    utils::write.csv(
      data.frame(
        game_date = as.Date(end_date),
        actual_over = 1,
        stat = "points",
        prob_over = 0.55,
        prob_over_recal = 0.55,
        market_prob_over = 0.50,
        stringsAsFactors = FALSE
      ),
      out_file,
      row.names = FALSE
    )
    list(
      file = out_file,
      rows = 1L,
      resolved_rows = 1L,
      resolved_non_push = 1L,
      push_rows = 0L,
      push_rate = 0,
      resolved_span_days = 1L
    )
  }

  out <- rebuild_backtest_sprint21_replay_dates(
    cached_dates = as.Date(c("2026-01-04", "2026-01-05")),
    n_sim = 1000L,
    snapshot_dir = snap_dir,
    bt_dir = bt_dir,
    allow_rollover = FALSE,
    score_fn = score_fn,
    build_backtest_fn = build_fn
  )

  expect_equal(visible_bt_counts, c(0L, 1L))
  expect_equal(as.logical(out$manifest$side_bias_profile_enabled), c(FALSE, TRUE))
  expect_equal(as.character(out$manifest$side_bias_profile_reason), c("no_walk_forward_file", "profile_loaded"))
  expect_true(nzchar(as.character(out$manifest$backtest_file_after_date[[2]])))
})
