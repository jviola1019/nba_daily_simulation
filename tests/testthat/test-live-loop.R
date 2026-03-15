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
  expect_true(nzchar(as.character(res1$results$publish_state %||% "")))
  expect_true(!is.null(res1$results$execution_enabled))
  expect_true(!is.null(res1$results$staking_enabled))
  expect_true(!is.null(res1$results$meta$publish_state))
  expect_true(!is.null(res1$results$meta$execution_enabled))
  expect_true(!is.null(res1$results$meta$staking_enabled))
  log_txt <- paste(readLines(file.path(td, "live_loop_latest.log"), warn = FALSE), collapse = "\n")
  expect_true(grepl("publish_state=", log_txt, fixed = TRUE))
  expect_true(grepl("execution_enabled=", log_txt, fixed = TRUE))
  expect_true(grepl("execution_enabled_player_props=", log_txt, fixed = TRUE))
  expect_true(grepl("execution_enabled_team_markets=", log_txt, fixed = TRUE))
  expect_true(grepl("live_backtest_meta_source=", log_txt, fixed = TRUE))
  expect_true(grepl("staking_enabled=", log_txt, fixed = TRUE))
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
    publish_policy = list(
      state = "B",
      execution_enabled = FALSE,
      staking_enabled = FALSE,
      recommendations_enabled = FALSE,
      governance_rows = tibble::tibble(metric = c("Publish state", "Execution enabled"), value = c("B", "no")),
      dq_rows = tibble::tibble(severity = "critical", category = "coverage", message = "Coverage gate failed")
    ),
    publish_state = "B",
    execution_enabled = FALSE,
    staking_enabled = FALSE,
    live_loop_timing = tibble::tibble(step = c("score_live", "render_live_html", "cycle_total"), elapsed_sec = c(1.2, 0.3, 1.5)),
    meta = list(
      run_timestamp_utc = "2026-02-24T20:06:00Z",
      score_completed_utc = "2026-02-24T20:05:30Z",
      publish_state = "B",
      execution_enabled = FALSE,
      staking_enabled = FALSE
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
  expect_true(grepl("Live Governance", html, fixed = TRUE))
  expect_true(grepl("Live Domain States", html, fixed = TRUE))
  expect_true(grepl("Team/Player Compatibility", html, fixed = TRUE))
  expect_true(grepl("Publish state", html, fixed = TRUE))
  expect_true(grepl("Execution enabled", html, fixed = TRUE))
  expect_true(grepl("Data Quality Diagnostics", html, fixed = TRUE))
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

test_that("run_live_loop_once completes within wall-clock budget on fixture scorer", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists("run_live_loop_once", mode = "function"))

  td <- tempfile("live_loop_budget_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")

  RUNTIME_BUDGET_SEC <- 5.0
  fake_scorer <- function(date, n_sim, force_refresh, live_mode, hide_finished, ...) {
    list(
      results = list(),
      schedule = data.frame(game_id = "g1", is_live = TRUE, stringsAsFactors = FALSE),
      live_market_table = data.frame(x = 1, stringsAsFactors = FALSE),
      live_ingame_meta = list(live_games_on_schedule = 1L, live_games_simulated = 1L,
                              late_prop_refresh_rows = 0L, late_prop_refresh_message = "stub"),
      meta = list()
    )
  }
  fake_renderer <- function(results, run_date, output_path, refresh_seconds) {
    writeLines("<html><body>budget test</body></html>", output_path, useBytes = TRUE)
    invisible(list(full = output_path))
  }

  t0 <- proc.time()
  run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    scorer_fn = fake_scorer,
    renderer_fn = fake_renderer,
    quiet = TRUE
  )
  elapsed <- as.numeric((proc.time() - t0)[["elapsed"]])

  expect_lt(elapsed, RUNTIME_BUDGET_SEC,
    label = sprintf("live one-shot elapsed %.2fs exceeds budget %.1fs", elapsed, RUNTIME_BUDGET_SEC))
})

## ── Game Status Cache ────────────────────────────────────────────────────────

test_that("game status cache returns cached data within TTL", {
  skip_if_not(exists("load_official_game_status", mode = "function"))
  skip_if_not(exists(".game_status_cache", mode = "environment"))

  ## Clear cache.
  .game_status_cache$data <- NULL
  .game_status_cache$timestamp <- NULL
  .game_status_cache$date <- NULL
  on.exit({
    .game_status_cache$data <- NULL
    .game_status_cache$timestamp <- NULL
    .game_status_cache$date <- NULL
  }, add = TRUE)

  ## Populate cache with synthetic data.
  fake_status <- tibble::tibble(
    event_id = "g1",
    home_team = "Boston Celtics", away_team = "Miami Heat",
    home_team_abbrev = "BOS", away_team_abbrev = "MIA",
    commence_time_utc = NA_character_,
    home_score = 55, away_score = 50,
    period = 2L, clock_display = "5:00",
    seconds_remaining = 1500, status_raw = "in_progress",
    game_status = "in_progress", status_detail = "in_progress",
    status_source = "nba_official_scoreboard",
    status_updated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    is_live = TRUE, is_final = FALSE,
    .team_key = "BOS__MIA",
    .source_rank = 1L
  )
  .game_status_cache$data <- fake_status
  .game_status_cache$timestamp <- Sys.time()
  .game_status_cache$date <- as.Date("2026-02-20")

  ## Should return cached data immediately without network calls.
  old_ttl <- if (exists("GAME_STATUS_CACHE_TTL_SECONDS")) GAME_STATUS_CACHE_TTL_SECONDS else NULL
  GAME_STATUS_CACHE_TTL_SECONDS <<- 60
  on.exit({
    if (is.null(old_ttl)) suppressWarnings(rm("GAME_STATUS_CACHE_TTL_SECONDS", envir = .GlobalEnv))
    else GAME_STATUS_CACHE_TTL_SECONDS <<- old_ttl
  }, add = TRUE)

  result <- load_official_game_status(date = as.Date("2026-02-20"))
  expect_true(nrow(result) > 0)
  expect_equal(result$event_id[[1]], "g1")
})

test_that("game status cache misses on different date", {
  skip_if_not(exists("load_official_game_status", mode = "function"))
  skip_if_not(exists(".game_status_cache", mode = "environment"))

  .game_status_cache$data <- tibble::tibble(event_id = "old")
  .game_status_cache$timestamp <- Sys.time()
  .game_status_cache$date <- as.Date("2026-01-01")
  on.exit({
    .game_status_cache$data <- NULL
    .game_status_cache$timestamp <- NULL
    .game_status_cache$date <- NULL
  }, add = TRUE)

  ## Different date should bypass cache (returns empty since no network in tests).
  result <- load_official_game_status(date = as.Date("2026-02-20"))
  ## It won't have our fake "old" event_id since cache key (date) doesn't match.
  if (nrow(result) > 0) {
    expect_false(any(result$event_id == "old"))
  }
})

## ── Live Boxscore Cache ──────────────────────────────────────────────────────

test_that("boxscore cache env exists with entries list", {
  skip_if_not(exists(".live_boxscore_cache", mode = "environment"))
  expect_true(is.list(.live_boxscore_cache$entries))
})

## ── Team Markets Cache ───────────────────────────────────────────────────────

test_that("team markets cache env exists with data/timestamp/key fields", {
  skip_if_not(exists(".team_markets_cache", mode = "environment"))
  expect_true(is.null(.team_markets_cache$data) || is.data.frame(.team_markets_cache$data))
})

## ── Single Render Call ───────────────────────────────────────────────────────

test_that("run_live_loop_once calls renderer exactly once", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists("run_live_loop_once", mode = "function"))

  td <- tempfile("live_single_render_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")

  render_count <- 0L
  fake_scorer <- function(date, n_sim, force_refresh, live_mode, hide_finished, ...) {
    list(
      results = list(),
      schedule = data.frame(game_id = "g1", is_live = TRUE, stringsAsFactors = FALSE),
      live_market_table = data.frame(x = 1, stringsAsFactors = FALSE),
      live_ingame_meta = list(live_games_on_schedule = 1L, live_games_simulated = 1L,
                              late_prop_refresh_rows = 0L, late_prop_refresh_message = "stub"),
      meta = list()
    )
  }
  counting_renderer <- function(results, run_date, output_path, refresh_seconds) {
    render_count <<- render_count + 1L
    writeLines("<html><body>render count test</body></html>", output_path, useBytes = TRUE)
    invisible(list(full = output_path))
  }

  run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    scorer_fn = fake_scorer,
    renderer_fn = counting_renderer,
    quiet = TRUE
  )

  expect_equal(render_count, 1L, label = "renderer should be called exactly once per cycle")
})

## ── Config Validation ────────────────────────────────────────────────────────

test_that("LIVE_SIMULATION_COUNT config is valid (>= 1000)", {
  skip_if_not(exists("LIVE_SIMULATION_COUNT"))
  expect_true(is.numeric(LIVE_SIMULATION_COUNT))
  expect_gte(LIVE_SIMULATION_COUNT, 1000)
})

test_that("live cache TTL configs are valid non-negative numerics", {
  skip_if_not(exists("TEAM_MARKETS_CACHE_TTL_SECONDS"))
  expect_true(is.numeric(TEAM_MARKETS_CACHE_TTL_SECONDS))
  expect_gte(TEAM_MARKETS_CACHE_TTL_SECONDS, 0)

  skip_if_not(exists("GAME_STATUS_CACHE_TTL_SECONDS"))
  expect_true(is.numeric(GAME_STATUS_CACHE_TTL_SECONDS))
  expect_gte(GAME_STATUS_CACHE_TTL_SECONDS, 0)

  skip_if_not(exists("LIVE_BOXSCORE_CACHE_TTL_SECONDS"))
  expect_true(is.numeric(LIVE_BOXSCORE_CACHE_TTL_SECONDS))
  expect_gte(LIVE_BOXSCORE_CACHE_TTL_SECONDS, 0)
})

test_that("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE is valid logical", {
  skip_if_not(exists("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE"))
  expect_true(is.logical(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE))
  expect_length(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE, 1)
})

## ── Error Classification ──────────────────────────────────────────────────────

test_that(".classify_live_error recognizes 'reached elapsed time limit' as transient", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists(".classify_live_error", mode = "function"))

  e_elapsed <- simpleError("reached elapsed time limit")
  expect_equal(.classify_live_error(e_elapsed), "transient")
})

test_that(".classify_live_error classifies timeout/connection errors as transient", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists(".classify_live_error", mode = "function"))

  transient_msgs <- c(
    "connection timeout after 30s",
    "HTTP 429 Too Many Requests",
    "HTTP 503 Service Unavailable",
    "could not resolve host",
    "connection reset by peer",
    "connection refused",
    "timed out waiting for response",
    "reached elapsed time limit"
  )
  for (msg in transient_msgs) {
    e <- simpleError(msg)
    expect_equal(.classify_live_error(e), "transient",
      label = sprintf("'%s' should be transient", msg))
  }
})

test_that(".classify_live_error classifies config/schema errors as fatal", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists(".classify_live_error", mode = "function"))

  fatal_msgs <- c(
    "config validation failed",
    "schema mismatch in output",
    "missing function: score_games_today",
    "could not find function 'foo'"
  )
  for (msg in fatal_msgs) {
    e <- simpleError(msg)
    expect_equal(.classify_live_error(e), "fatal",
      label = sprintf("'%s' should be fatal", msg))
  }
})

test_that(".classify_live_error returns 'unknown' for unrecognized errors", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists(".classify_live_error", mode = "function"))

  e <- simpleError("unexpected column format in results")
  expect_equal(.classify_live_error(e), "unknown")
})

## ── Timeout Scoping ───────────────────────────────────────────────────────────

test_that("LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC config exists and is reasonable", {
  skip_if_not(exists("LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC"))
  expect_true(is.numeric(LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC))
  expect_gte(LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC, 30)
  expect_lte(LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC, 300)
})

test_that("LIVE_PROP_LINE_SOURCES config exists and has valid entries", {
  skip_if_not(exists("LIVE_PROP_LINE_SOURCES"))
  expect_true(is.character(LIVE_PROP_LINE_SOURCES))
  expect_gte(length(LIVE_PROP_LINE_SOURCES), 1)
  expect_true(all(nzchar(LIVE_PROP_LINE_SOURCES)))
})

test_that("LIVE_PROP_CACHE_TTL_SECONDS config exists and is shorter than pregame", {
  skip_if_not(exists("LIVE_PROP_CACHE_TTL_SECONDS"))
  expect_true(is.numeric(LIVE_PROP_CACHE_TTL_SECONDS))
  expect_gte(LIVE_PROP_CACHE_TTL_SECONDS, 30)
  expect_lte(LIVE_PROP_CACHE_TTL_SECONDS, 300)
})

test_that("heavy_context_timeout_sec is passed through to scorer", {
  state <- .source_live_loop_script_for_tests()
  on.exit(.restore_live_loop_script_for_tests(state), add = TRUE)
  skip_if_not(exists("run_live_loop_once", mode = "function"))

  td <- tempfile("live_timeout_pass_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)
  out_html <- file.path(td, "live_latest.html")

  received_timeout <- NULL
  fake_scorer <- function(date, n_sim, force_refresh, live_mode, hide_finished, ...) {
    dots <- list(...)
    received_timeout <<- dots$heavy_context_timeout_sec
    list(
      results = list(),
      schedule = data.frame(game_id = "g1", is_live = TRUE, stringsAsFactors = FALSE),
      live_market_table = data.frame(x = 1, stringsAsFactors = FALSE),
      live_ingame_meta = list(live_games_on_schedule = 1L, live_games_simulated = 1L,
                              late_prop_refresh_rows = 0L, late_prop_refresh_message = "stub"),
      meta = list()
    )
  }
  fake_renderer <- function(results, run_date, output_path, refresh_seconds) {
    writeLines("<html><body>timeout test</body></html>", output_path, useBytes = TRUE)
    invisible(list(full = output_path))
  }

  run_live_loop_once(
    run_date = as.Date("2026-02-24"),
    output_path = out_html,
    scorer_fn = fake_scorer,
    renderer_fn = fake_renderer,
    quiet = TRUE
  )

  expect_true(!is.null(received_timeout), label = "heavy_context_timeout_sec should be passed to scorer")
  expect_true(is.numeric(received_timeout))
  expect_gte(received_timeout, 30)
})
