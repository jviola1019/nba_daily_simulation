context("Lightweight live loop")

library(testthat)

.source_live_loop_script_for_tests <- function() {
  old_cmd <- if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) get("commandArgs", envir = .GlobalEnv) else NULL
  old_flag <- Sys.getenv("RUN_LIVE_LOOP_SOURCE_ONLY", unset = NA_character_)
  assign("commandArgs", function(trailingOnly = TRUE) character(), envir = .GlobalEnv)
  Sys.setenv(RUN_LIVE_LOOP_SOURCE_ONLY = "true")
  source(file.path(project_root, "scripts", "run_live_loop.R"), local = .GlobalEnv, chdir = TRUE)
  list(old_cmd = old_cmd, old_flag = old_flag)
}

.restore_live_loop_script_for_tests <- function(state) {
  if (is.null(state$old_cmd)) {
    if (exists("commandArgs", envir = .GlobalEnv, inherits = FALSE)) rm("commandArgs", envir = .GlobalEnv)
  } else {
    assign("commandArgs", state$old_cmd, envir = .GlobalEnv)
  }
  if (is.na(state$old_flag)) Sys.unsetenv("RUN_LIVE_LOOP_SOURCE_ONLY") else Sys.setenv(RUN_LIVE_LOOP_SOURCE_ONLY = state$old_flag)
  invisible(NULL)
}

test_that("run_live_loop_once is overwrite-only and uses live scoring contract", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists("run_live_loop_once", mode = "function"))

  td <- tempfile("live_loop_once_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")

  scorer_calls <- list()
  renderer_calls <- list()
  fake_scorer <- function(date, n_sim, force_refresh, live_mode, hide_finished) {
    scorer_calls[[length(scorer_calls) + 1L]] <<- list(
      date = as.Date(date), n_sim = n_sim, force_refresh = force_refresh,
      live_mode = live_mode, hide_finished = hide_finished
    )
    list(
      results = list(),
      schedule = data.frame(game_id = "g1", is_live = TRUE, stringsAsFactors = FALSE),
      live_market_table = data.frame(x = 1, stringsAsFactors = FALSE),
      live_ingame_meta = list(live_games_on_schedule = 1L, live_games_simulated = 1L, late_prop_refresh_rows = 0L, late_prop_refresh_message = "stub"),
      meta = list()
    )
  }
  fake_renderer <- function(results, run_date, output_path, refresh_seconds) {
    renderer_calls[[length(renderer_calls) + 1L]] <<- list(
      run_date = as.Date(run_date), output_path = output_path, refresh_seconds = as.integer(refresh_seconds),
      has_timing = is.data.frame(results$live_loop_timing %||% NULL)
    )
    writeLines(sprintf("<html><body>live %s</body></html>", as.character(run_date)), output_path, useBytes = TRUE)
    invisible(list(full = output_path))
  }

  res1 <- run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    refresh_seconds = 60L,
    scorer_fn = fake_scorer,
    renderer_fn = fake_renderer,
    quiet = TRUE
  )
  res2 <- run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    refresh_seconds = 60L,
    scorer_fn = fake_scorer,
    renderer_fn = fake_renderer,
    quiet = TRUE
  )

  expect_true(file.exists(out_html))
  expect_true(file.exists(file.path(td, "live_loop_latest.log")))
  expect_equal(length(scorer_calls), 2L)
  expect_true(all(vapply(scorer_calls, function(x) isTRUE(x$live_mode), logical(1))))
  expect_true(all(vapply(scorer_calls, function(x) identical(isTRUE(x$force_refresh), FALSE), logical(1))))
  expect_true(all(vapply(scorer_calls, function(x) identical(as.integer(x$n_sim), as.integer(LIVE_SIMULATION_COUNT)), logical(1))))
  expect_gte(length(renderer_calls), 2L)
  expect_true(any(vapply(renderer_calls, function(x) isTRUE(x$has_timing), logical(1))))
  expect_equal(sort(list.files(td)), sort(c("live_latest.html", "live_loop_latest.log")))
  expect_true(is.list(res1))
  expect_true(is.list(res2))
})

test_that("run_live_loop_once explicit force_refresh override is respected", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists("run_live_loop_once", mode = "function"))

  td <- tempfile("live_loop_force_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")

  calls <- list()
  fake_scorer <- function(date, n_sim, force_refresh, live_mode, hide_finished) {
    calls[[length(calls) + 1L]] <<- list(force_refresh = force_refresh, n_sim = n_sim, live_mode = live_mode)
    list(results = list(), schedule = tibble::tibble(game_id = "g1", is_live = TRUE), live_market_table = tibble::tibble(x = 1))
  }
  fake_renderer <- function(results, run_date, output_path, refresh_seconds) {
    writeLines("<html></html>", output_path, useBytes = TRUE)
    invisible(list(full = output_path))
  }

  run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    force_refresh = TRUE,
    scorer_fn = fake_scorer,
    renderer_fn = fake_renderer,
    quiet = TRUE
  )

  expect_equal(length(calls), 1L)
  expect_true(isTRUE(calls[[1]]$force_refresh))
  expect_true(isTRUE(calls[[1]]$live_mode))
})

test_that("render_live_latest_html emits timing split and skew diagnostic panels", {
  skip_if_not(exists("render_live_latest_html", mode = "function"))
  skip_if_not_installed("xml2")

  old_enforce <- if (exists("LIVE_ODDS_PARITY_ENFORCE", inherits = TRUE)) get("LIVE_ODDS_PARITY_ENFORCE", envir = .GlobalEnv) else TRUE
  on.exit(assign("LIVE_ODDS_PARITY_ENFORCE", old_enforce, envir = .GlobalEnv), add = TRUE)
  assign("LIVE_ODDS_PARITY_ENFORCE", FALSE, envir = .GlobalEnv)

  td <- tempfile("live_render_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")

  game <- list(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    status_updated_utc = "2026-02-24T20:05:00Z",
    live_boxscore_available = TRUE,
    live_prop_probs = tibble::tibble(
      player_id = "p1",
      player_name = "Tester",
      stat = "points",
      line = 22.5,
      over_odds = -110,
      under_odds = -110,
      market_prob_over = 0.52,
      market_prob_under = 0.48,
      blended_prob_over = 0.57,
      blended_prob_under = 0.43,
      ev_over = 0.088181818,
      ev_under = -0.088181818,
      edge_over = 0.05,
      edge_under = -0.05,
      stake_units_over = 1,
      stake_usd_over = 25,
      stake_units_under = 0,
      stake_usd_under = 0,
      bookmaker = "draftkings",
      last_update_utc = "2026-02-24T20:04:00Z",
      is_stale = FALSE,
      current_value = 12,
      period = 2L,
      seconds_remaining = 480,
      score_state = "trailing",
      clock_state = "live",
      home_score_current = 45,
      away_score_current = 41
    )
  )
  results <- list(
    results = list(g1 = game),
    schedule = tibble::tibble(game_id = "g1", is_live = TRUE),
    live_ingame_meta = list(enabled = TRUE, live_games_on_schedule = 1L, live_games_simulated = 1L, late_prop_refresh_rows = 1L, late_prop_refresh_message = "ok"),
    live_loop_timing = tibble::tibble(step = c("score_live", "render_live_html", "cycle_total"), elapsed_sec = c(1.2, 0.3, 1.5)),
    meta = list(
      run_timestamp_utc = "2026-02-24T20:06:00Z",
      score_completed_utc = "2026-02-24T20:05:30Z"
    )
  )

  render_live_latest_html(results, run_date = as.Date("2026-02-24"), output_path = out_html, refresh_seconds = 60L)
  expect_true(file.exists(out_html))

  html <- paste(readLines(out_html, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  expect_true(grepl("Live Skew Diagnostic", html, fixed = TRUE))
  expect_true(grepl("Live Game State Summary", html, fixed = TRUE))
  expect_true(grepl("Live Source / Book Coverage", html, fixed = TRUE))
  expect_true(grepl("Live Model vs Market Gap Buckets", html, fixed = TRUE))
  expect_true(grepl("Live Freshness Split", html, fixed = TRUE))
  expect_true(grepl("Feed Age vs Pipeline Latency", html, fixed = TRUE))
  expect_true(grepl("id=\"live-table\"", html, fixed = TRUE))

  doc <- xml2::read_html(html)
  tbl <- xml2::xml_find_first(doc, "//table[@id='live-freshness-domain-table']")
  expect_false(inherits(tbl, "xml_missing"))
})

test_that("render_live_latest_html falls back to projection-only when odds parity fails", {
  skip_if_not(exists("render_live_latest_html", mode = "function"))

  td <- tempfile("live_render_parity_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")

  old_enforce <- if (exists("LIVE_ODDS_PARITY_ENFORCE", inherits = TRUE)) get("LIVE_ODDS_PARITY_ENFORCE", envir = .GlobalEnv) else TRUE
  old_age <- if (exists("LIVE_ODDS_PARITY_MAX_AGE_MIN", inherits = TRUE)) get("LIVE_ODDS_PARITY_MAX_AGE_MIN", envir = .GlobalEnv) else 5
  on.exit({
    assign("LIVE_ODDS_PARITY_ENFORCE", old_enforce, envir = .GlobalEnv)
    assign("LIVE_ODDS_PARITY_MAX_AGE_MIN", old_age, envir = .GlobalEnv)
  }, add = TRUE)
  assign("LIVE_ODDS_PARITY_ENFORCE", TRUE, envir = .GlobalEnv)
  assign("LIVE_ODDS_PARITY_MAX_AGE_MIN", 5, envir = .GlobalEnv)

  game <- list(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    status_updated_utc = "2026-02-24T20:05:00Z",
    live_boxscore_available = TRUE,
    live_player_summary = tibble::tibble(
      player_id = "p1", player_name = "Tester", team = "BOS", stat_type = "points",
      current_value = 12, expected_final = 24, p10_final = 18, p90_final = 30, period = 2L, seconds_remaining = 480
    ),
    live_team_projection = tibble::tibble(
      home_team = "BOS", away_team = "LAL",
      home_score_current = 45, away_score_current = 41,
      expected_home_final = 109, expected_away_final = 104,
      expected_total_final = 213, expected_margin_home = 5,
      p10_home_final = 101, p90_home_final = 118,
      p10_away_final = 96, p90_away_final = 112,
      period = 2L, seconds_remaining = 480
    ),
    live_prop_probs = tibble::tibble(
      player_id = "p1",
      player_name = "Tester",
      stat = "points",
      line = 22.5,
      over_odds = -110,
      under_odds = -110,
      market_prob_over = 0.52,
      market_prob_under = 0.48,
      blended_prob_over = 0.57,
      blended_prob_under = 0.43,
      ev_over = 0.08,
      ev_under = -0.08,
      edge_over = 0.05,
      edge_under = -0.05,
      stake_units_over = 1,
      stake_usd_over = 25,
      stake_units_under = 0,
      stake_usd_under = 0,
      bookmaker = "BettingPros Consensus",
      source = "bettingpros_scrape",
      last_update_utc = "2026-02-24T20:04:00Z",
      is_stale = FALSE,
      current_value = 12,
      period = 2L,
      seconds_remaining = 480,
      score_state = "trailing",
      clock_state = "live",
      home_score_current = 45,
      away_score_current = 41
    )
  )
  results <- list(
    results = list(g1 = game),
    schedule = tibble::tibble(game_id = "g1", is_live = TRUE),
    live_ingame_meta = list(enabled = TRUE, live_games_on_schedule = 1L, live_games_simulated = 1L, late_prop_refresh_rows = 0L, late_prop_refresh_message = "ok"),
    live_loop_timing = tibble::tibble(step = c("score_live", "render_live_html", "cycle_total"), elapsed_sec = c(1.2, 0.3, 1.5)),
    meta = list(
      run_timestamp_utc = "2026-02-24T20:06:00Z",
      score_completed_utc = "2026-02-24T20:05:30Z"
    )
  )

  render_live_latest_html(results, run_date = as.Date("2026-02-24"), output_path = out_html, refresh_seconds = 60L)
  html <- paste(readLines(out_html, warn = FALSE, encoding = "UTF-8"), collapse = "\n")

  expect_true(grepl("Live odds rows suppressed by parity gate", html, fixed = TRUE))
  expect_true(grepl("id=\"live-team-proj-table\"", html, fixed = TRUE))
  expect_true(grepl("id=\"live-player-proj-table\"", html, fixed = TRUE))
})

test_that("run_live_loop_once reuses bounded runtime heavy context cache when scorer supports it", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists("run_live_loop_once", mode = "function"))

  td <- tempfile("live_loop_cache_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")
  cache_env <- new.env(parent = emptyenv())

  call_meta <- list()
  fake_scorer <- function(date, n_sim, force_refresh, live_mode, hide_finished,
                          only_live_games = FALSE,
                          allow_rollover = TRUE,
                          runtime_context_cache = NULL,
                          runtime_context_cache_ttl_sec = NULL) {
    had_cache <- is.environment(runtime_context_cache) &&
      exists("heavy_ctx", envir = runtime_context_cache, inherits = FALSE)
    if (is.environment(runtime_context_cache)) {
      assign("heavy_ctx", TRUE, envir = runtime_context_cache)
    }
    call_meta[[length(call_meta) + 1L]] <<- list(
      only_live_games = only_live_games,
      allow_rollover = allow_rollover,
      had_cache = had_cache,
      ttl = runtime_context_cache_ttl_sec
    )
    list(
      results = list(),
      schedule = data.frame(game_id = "g1", is_live = TRUE, stringsAsFactors = FALSE),
      live_market_table = data.frame(x = 1, stringsAsFactors = FALSE),
      live_ingame_meta = list(live_games_on_schedule = 1L, live_games_simulated = 1L, late_prop_refresh_rows = 0L, late_prop_refresh_message = "stub"),
      runtime_context_cache = list(hit = had_cache, age_sec = if (had_cache) 1 else 0, ttl_sec = runtime_context_cache_ttl_sec),
      meta = list()
    )
  }
  fake_renderer <- function(results, run_date, output_path, refresh_seconds) {
    writeLines(sprintf("<html><body>%s</body></html>", as.character(run_date)), output_path, useBytes = TRUE)
    invisible(list(full = output_path))
  }

  res1 <- run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    scorer_fn = fake_scorer,
    renderer_fn = fake_renderer,
    runtime_context_cache = cache_env,
    runtime_context_cache_ttl_sec = 900,
    quiet = TRUE
  )
  res2 <- run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    scorer_fn = fake_scorer,
    renderer_fn = fake_renderer,
    runtime_context_cache = cache_env,
    runtime_context_cache_ttl_sec = 900,
    quiet = TRUE
  )

  expect_equal(length(call_meta), 2L)
  expect_false(isTRUE(call_meta[[1]]$had_cache))
  expect_true(isTRUE(call_meta[[2]]$had_cache))
  expect_false(isTRUE(call_meta[[1]]$allow_rollover))
  expect_false(isTRUE(call_meta[[2]]$allow_rollover))
  expect_true(isTRUE(call_meta[[1]]$only_live_games))
  expect_true(isTRUE(call_meta[[2]]$only_live_games))
  expect_true(isTRUE(res2$results$live_loop_meta$heavy_context_cache$hit))

  log_txt <- paste(readLines(file.path(td, "live_loop_latest.log"), warn = FALSE), collapse = "\n")
  expect_true(grepl("heavy_context_cache_hit=TRUE", log_txt, fixed = TRUE))
  expect_true(grepl("scoring_scope=only_live_games", log_txt, fixed = TRUE))
})
