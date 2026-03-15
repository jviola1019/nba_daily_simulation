context("Live math and latest renderer")

library(testthat)

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}
test_last_update_utc <- if (exists("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE)) {
  as.character(get("TEST_RUN_LAST_UPDATE_UTC", inherits = TRUE))
} else {
  sprintf("%sT20:00:00Z", format(test_run_date, "%Y-%m-%d"))
}

test_that("expected_value_units matches formula p*(dec-1)-(1-p)", {
  p <- c(0.55, 0.40, 0.63)
  odds <- c(-110, 150, -135)
  dec <- american_to_decimal(odds)
  manual <- p * (dec - 1) - (1 - p)
  got <- expected_value_units(p, odds)
  expect_equal(got, manual, tolerance = 1e-10)
})

test_that("devig odds normalizes to 1", {
  dv <- devig_american_odds(-125, 105)
  expect_equal(dv$over + dv$under, 1, tolerance = 1e-12)
  expect_true(dv$over > 0 && dv$under > 0)
})

test_that("live_seconds_remaining converts period+clock correctly", {
  skip_if_not(exists("live_seconds_remaining", mode = "function"))
  expect_equal(live_seconds_remaining(period = 4, clock = "05:00"), 300)
  expect_equal(live_seconds_remaining(period = 2, clock = "03:00"), 2 * 720 + 180)
  expect_error(live_seconds_remaining(seconds_remaining = -1), "non-negative")
})

test_that("live in-game enablement defaults on for standard runs and can be disabled", {
  skip_if_not(exists(".live_in_game_enabled", mode = "function"))

  old_flag <- if (exists("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", inherits = TRUE)) get("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", envir = .GlobalEnv) else TRUE
  on.exit(assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", old_flag, envir = .GlobalEnv), add = TRUE)

  assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", TRUE, envir = .GlobalEnv)
  expect_true(isTRUE(.live_in_game_enabled(live_mode = FALSE)))
  expect_true(isTRUE(.live_in_game_enabled(live_mode = TRUE)))

  assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", FALSE, envir = .GlobalEnv)
  expect_false(isTRUE(.live_in_game_enabled(live_mode = FALSE)))
  expect_true(isTRUE(.live_in_game_enabled(live_mode = TRUE)))
})

test_that("live odds parity gate suppresses untrusted live prop odds rows", {
  skip_if_not(exists(".assess_live_odds_parity", mode = "function"))

  old_enforce <- if (exists("LIVE_ODDS_PARITY_ENFORCE", inherits = TRUE)) get("LIVE_ODDS_PARITY_ENFORCE", envir = .GlobalEnv) else TRUE
  old_age <- if (exists("LIVE_ODDS_PARITY_MAX_AGE_MIN", inherits = TRUE)) get("LIVE_ODDS_PARITY_MAX_AGE_MIN", envir = .GlobalEnv) else 5
  on.exit({
    assign("LIVE_ODDS_PARITY_ENFORCE", old_enforce, envir = .GlobalEnv)
    assign("LIVE_ODDS_PARITY_MAX_AGE_MIN", old_age, envir = .GlobalEnv)
  }, add = TRUE)
  assign("LIVE_ODDS_PARITY_ENFORCE", TRUE, envir = .GlobalEnv)
  assign("LIVE_ODDS_PARITY_MAX_AGE_MIN", 5, envir = .GlobalEnv)

  live_df <- tibble::tibble(
    game_id = c("g1", "g1"),
    live_type = c("player_prop_live", "team_market_live"),
    bookmaker = c("BettingPros Consensus", "Draft Kings"),
    source = c("bettingpros_scrape", "espn_summary_odds"),
    age_minutes = c(2, 2),
    is_stale = c(FALSE, FALSE)
  )
  results <- list(
    results = list(
      g1 = list(game_id = "g1", live_boxscore_available = TRUE)
    )
  )

  out <- .assess_live_odds_parity(live_df, results = results, ref_time = Sys.time())
  expect_true(is.list(out))
  expect_true(nrow(as_tibble(out$table)) == 1L)
  expect_true(all(as.character(as_tibble(out$table)$live_type) == "team_market_live"))
  expect_true(length(out$blockers) >= 1L)
})

test_that("live odds parity gate suppresses prop rows when boxscore-team match coverage is below threshold", {
  skip_if_not(exists(".assess_live_odds_parity", mode = "function"))

  old_enforce <- if (exists("LIVE_ODDS_PARITY_ENFORCE", inherits = TRUE)) get("LIVE_ODDS_PARITY_ENFORCE", envir = .GlobalEnv) else TRUE
  old_age <- if (exists("LIVE_ODDS_PARITY_MAX_AGE_MIN", inherits = TRUE)) get("LIVE_ODDS_PARITY_MAX_AGE_MIN", envir = .GlobalEnv) else 5
  old_cov <- if (exists("LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE", inherits = TRUE)) get("LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE", envir = .GlobalEnv) else 0.75
  on.exit({
    assign("LIVE_ODDS_PARITY_ENFORCE", old_enforce, envir = .GlobalEnv)
    assign("LIVE_ODDS_PARITY_MAX_AGE_MIN", old_age, envir = .GlobalEnv)
    assign("LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE", old_cov, envir = .GlobalEnv)
  }, add = TRUE)
  assign("LIVE_ODDS_PARITY_ENFORCE", TRUE, envir = .GlobalEnv)
  assign("LIVE_ODDS_PARITY_MAX_AGE_MIN", 5, envir = .GlobalEnv)
  assign("LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE", 0.75, envir = .GlobalEnv)

  live_df <- tibble::tibble(
    game_id = "g1",
    live_type = "player_prop_live",
    bookmaker = "Draft Kings",
    source = "draftkings_scrape",
    age_minutes = 2,
    is_stale = FALSE
  )
  results <- list(
    results = list(
      g1 = list(
        game_id = "g1",
        live_boxscore_available = TRUE,
        live_team_projection = tibble::tibble(
          home_boxscore_match_rate = 0.60,
          away_boxscore_match_rate = 0.55
        )
      )
    )
  )

  out <- .assess_live_odds_parity(live_df, results = results, ref_time = Sys.time())
  expect_equal(nrow(as_tibble(out$table)), 0L)
  rep <- as_tibble(out$report)
  prop <- rep[rep$domain == "player_prop_live", , drop = FALSE]
  expect_equal(as.integer(prop$rows_total[[1]]), 1L)
  expect_equal(as.integer(prop$rows_boxscore_cov_ok[[1]]), 0L)
  expect_equal(as.integer(prop$rows_kept[[1]]), 0L)
  expect_true(length(out$blockers) >= 1L)
})

test_that("late live prop refresh overlays only live-event rows deterministically", {
  skip_if_not(exists(".refresh_live_event_prop_lines_late", mode = "function"))

  old_safe <- if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) get("safe_load_lines", envir = .GlobalEnv) else NULL
  old_live_flag <- if (exists("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", inherits = TRUE)) get("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", envir = .GlobalEnv) else TRUE
  old_refresh_flag <- if (exists("LIVE_IN_GAME_REFRESH_PROPS_LATE", inherits = TRUE)) get("LIVE_IN_GAME_REFRESH_PROPS_LATE", envir = .GlobalEnv) else TRUE
  on.exit({
    if (is.null(old_safe)) {
      if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) rm("safe_load_lines", envir = .GlobalEnv)
    } else {
      assign("safe_load_lines", old_safe, envir = .GlobalEnv)
    }
    assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", old_live_flag, envir = .GlobalEnv)
    assign("LIVE_IN_GAME_REFRESH_PROPS_LATE", old_refresh_flag, envir = .GlobalEnv)
  }, add = TRUE)

  assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", TRUE, envir = .GlobalEnv)
  assign("LIVE_IN_GAME_REFRESH_PROPS_LATE", TRUE, envir = .GlobalEnv)

  calls <- list()
  assign("safe_load_lines", function(date, force_refresh = FALSE, event_ids = NULL, allow_empty = FALSE, live_mode = FALSE, schedule = NULL) {
    calls <<- append(calls, list(list(date = as.Date(date), force_refresh = force_refresh, event_ids = as.character(event_ids), allow_empty = allow_empty, live_mode = live_mode)))
    tibble::tibble(
      event_id = "g_live",
      game_id = "g_live",
      player_id = "p1",
      player_name = "Live P1",
      stat = "points",
      line = 24.5,
      over_odds = -110,
      under_odds = -110,
      source = "mock_live_refresh"
    )
  }, envir = .GlobalEnv)

  base_props <- tibble::tibble(
    event_id = c("g_live", "g_pregame"),
    game_id = c("g_live", "g_pregame"),
    player_id = c("p_old", "p2"),
    player_name = c("Old Live Row", "Pregame Row"),
    stat = c("points", "points"),
    line = c(20.5, 19.5),
    over_odds = c(-120, -110),
    under_odds = c(100, -110)
  )
  sched <- tibble::tibble(
    game_id = c("g_live", "g_pregame"),
    is_live = c(TRUE, FALSE)
  )

  out <- .refresh_live_event_prop_lines_late(
    prop_lines = base_props,
    schedule = sched,
    schedule_date_used = as.Date("2026-02-24"),
    force_refresh = FALSE,
    live_mode = FALSE
  )

  expect_true(isTRUE(out$attempted))
  expect_equal(as.integer(out$refreshed_rows), 1L)
  expect_true(any(out$prop_lines$game_id == "g_pregame"))
  expect_true(any(out$prop_lines$game_id == "g_live"))
  expect_false(any(out$prop_lines$player_name == "Old Live Row"))
  expect_equal(sum(out$prop_lines$game_id == "g_live"), 1L)
  expect_equal(length(calls), 1L)
  expect_true(isTRUE(calls[[1]]$force_refresh))
  expect_true(isTRUE(calls[[1]]$live_mode))
  expect_equal(calls[[1]]$event_ids, "g_live")
})

test_that("late active-slate prop refresh overlays scheduled rows on no-live slate", {
  skip_if_not(exists(".refresh_active_slate_prop_lines_late", mode = "function"))

  old_safe <- if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) get("safe_load_lines", envir = .GlobalEnv) else NULL
  old_flag <- if (exists("ACTIVE_SLATE_REFRESH_PROPS_LATE", inherits = TRUE)) get("ACTIVE_SLATE_REFRESH_PROPS_LATE", envir = .GlobalEnv) else TRUE
  on.exit({
    if (is.null(old_safe)) {
      if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) rm("safe_load_lines", envir = .GlobalEnv)
    } else {
      assign("safe_load_lines", old_safe, envir = .GlobalEnv)
    }
    assign("ACTIVE_SLATE_REFRESH_PROPS_LATE", old_flag, envir = .GlobalEnv)
  }, add = TRUE)

  assign("ACTIVE_SLATE_REFRESH_PROPS_LATE", TRUE, envir = .GlobalEnv)
  calls <- list()
  assign("safe_load_lines", function(date, force_refresh = FALSE, event_ids = NULL, allow_empty = FALSE, live_mode = FALSE, schedule = NULL) {
    calls <<- append(calls, list(list(date = as.Date(date), force_refresh = force_refresh, event_ids = as.character(event_ids), live_mode = live_mode)))
    tibble::tibble(
      event_id = c("g1", "g2"),
      game_id = c("g1", "g2"),
      player_id = c("pa", "pb"),
      player_name = c("A", "B"),
      stat = c("points", "points"),
      line = c(10.5, 11.5),
      over_odds = c(-110, -105),
      under_odds = c(-110, -115)
    )
  }, envir = .GlobalEnv)

  base_props <- tibble::tibble(
    event_id = c("g1", "g2"),
    game_id = c("g1", "g2"),
    player_id = c("old_a", "old_b"),
    player_name = c("Old A", "Old B"),
    stat = c("points", "points"),
    line = c(10.5, 11.5),
    over_odds = c(-120, -120),
    under_odds = c(100, 100)
  )
  sched <- tibble::tibble(
    game_id = c("g1", "g2"),
    home_team = c("BOS", "LAL"),
    away_team = c("NYK", "DEN"),
    is_live = c(FALSE, FALSE)
  )

  out <- .refresh_active_slate_prop_lines_late(
    prop_lines = base_props,
    schedule = sched,
    schedule_date_used = as.Date("2026-02-25"),
    active_event_ids = c("g1", "g2"),
    force_refresh = FALSE,
    live_mode = FALSE
  )

  expect_true(isTRUE(out$attempted))
  expect_equal(as.integer(out$refreshed_rows), 2L)
  expect_equal(sort(unique(as.character(out$prop_lines$game_id))), c("g1", "g2"))
  expect_false(any(out$prop_lines$player_name %in% c("Old A", "Old B")))
  expect_equal(length(calls), 1L)
  expect_false(isTRUE(calls[[1]]$live_mode))
  expect_equal(sort(calls[[1]]$event_ids), c("g1", "g2"))
})

test_that("late active-slate prop refresh replaces mismatched-ID rows by team key without duplication", {
  skip_if_not(exists(".refresh_active_slate_prop_lines_late", mode = "function"))

  old_safe <- if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) get("safe_load_lines", envir = .GlobalEnv) else NULL
  old_flag <- if (exists("ACTIVE_SLATE_REFRESH_PROPS_LATE", inherits = TRUE)) get("ACTIVE_SLATE_REFRESH_PROPS_LATE", envir = .GlobalEnv) else TRUE
  on.exit({
    if (is.null(old_safe)) {
      if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) rm("safe_load_lines", envir = .GlobalEnv)
    } else {
      assign("safe_load_lines", old_safe, envir = .GlobalEnv)
    }
    assign("ACTIVE_SLATE_REFRESH_PROPS_LATE", old_flag, envir = .GlobalEnv)
  }, add = TRUE)

  assign("ACTIVE_SLATE_REFRESH_PROPS_LATE", TRUE, envir = .GlobalEnv)
  assign("safe_load_lines", function(...) {
    tibble::tibble(
      event_id = "sched_g1",
      game_id = "sched_g1",
      home_team = "BOS",
      away_team = "NYK",
      player_id = "p_new",
      player_name = "Refresh Row",
      stat = "points",
      line = 21.5,
      over_odds = -110,
      under_odds = -110
    )
  }, envir = .GlobalEnv)

  base_props <- tibble::tibble(
    event_id = "source_g1",
    game_id = "source_g1",
    home_team = "Boston Celtics",
    away_team = "New York Knicks",
    player_id = "p_old",
    player_name = "Old Row",
    stat = "points",
    line = 21.5,
    over_odds = -115,
    under_odds = -105
  )
  sched <- tibble::tibble(
    game_id = "sched_g1",
    home_team = "BOS",
    away_team = "NYK",
    is_live = FALSE
  )

  out <- .refresh_active_slate_prop_lines_late(
    prop_lines = base_props,
    schedule = sched,
    schedule_date_used = as.Date("2026-02-25"),
    active_event_ids = "sched_g1",
    live_mode = FALSE
  )

  expect_equal(nrow(out$prop_lines), 1L)
  expect_equal(as.character(out$prop_lines$player_name[[1]]), "Refresh Row")
  expect_true(grepl("replaced rows", as.character(out$message), fixed = TRUE))
})

test_that("refresh_age_minutes_from_ref recomputes age using render reference UTC", {
  skip_if_not(exists(".refresh_age_minutes_from_ref", mode = "function"))

  df <- tibble::tibble(last_update_utc = c("2026-02-25T20:00:00Z", "missing"))
  ref <- as.POSIXct("2026-02-25 20:05:00", tz = "UTC")
  out <- .refresh_age_minutes_from_ref(df, ref_time = ref)
  expect_equal(round(out$age_minutes[[1]], 6), 5.0)
  expect_true(is.na(out$age_minutes[[2]]))
})

test_that("late live prop refresh skips overlay when refreshed rows do not align to live event IDs", {
  skip_if_not(exists(".refresh_live_event_prop_lines_late", mode = "function"))

  old_safe <- if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) get("safe_load_lines", envir = .GlobalEnv) else NULL
  old_live_flag <- if (exists("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", inherits = TRUE)) get("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", envir = .GlobalEnv) else TRUE
  old_refresh_flag <- if (exists("LIVE_IN_GAME_REFRESH_PROPS_LATE", inherits = TRUE)) get("LIVE_IN_GAME_REFRESH_PROPS_LATE", envir = .GlobalEnv) else TRUE
  on.exit({
    if (is.null(old_safe)) {
      if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) rm("safe_load_lines", envir = .GlobalEnv)
    } else {
      assign("safe_load_lines", old_safe, envir = .GlobalEnv)
    }
    assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", old_live_flag, envir = .GlobalEnv)
    assign("LIVE_IN_GAME_REFRESH_PROPS_LATE", old_refresh_flag, envir = .GlobalEnv)
  }, add = TRUE)

  assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", TRUE, envir = .GlobalEnv)
  assign("LIVE_IN_GAME_REFRESH_PROPS_LATE", TRUE, envir = .GlobalEnv)

  assign("safe_load_lines", function(...) {
    tibble::tibble(
      event_id = c("unknown_1", "unknown_2"),
      game_id = c("unknown_1", "unknown_2"),
      player_id = c("p1", "p2"),
      player_name = c("A", "B"),
      stat = c("points", "rebounds"),
      line = c(20.5, 8.5),
      over_odds = c(-110, -110),
      under_odds = c(-110, -110)
    )
  }, envir = .GlobalEnv)

  base_props <- tibble::tibble(
    event_id = c("g_live", "g_pregame"),
    game_id = c("g_live", "g_pregame"),
    player_id = c("p_old", "p2"),
    player_name = c("Old Live Row", "Pregame Row"),
    stat = c("points", "points"),
    line = c(20.5, 19.5),
    over_odds = c(-120, -110),
    under_odds = c(100, -110)
  )
  sched <- tibble::tibble(game_id = c("g_live", "g_pregame"), is_live = c(TRUE, FALSE))

  out <- .refresh_live_event_prop_lines_late(
    prop_lines = base_props,
    schedule = sched,
    schedule_date_used = as.Date("2026-02-24"),
    live_mode = FALSE
  )

  expect_true(isTRUE(out$attempted))
  expect_equal(nrow(out$prop_lines), nrow(base_props))
  expect_equal(out$prop_lines$player_name, base_props$player_name)
  expect_match(out$message, "overlay skipped", fixed = TRUE)
})

test_that("late live prop refresh aligns by schedule team keys when source IDs differ", {
  skip_if_not(exists(".refresh_live_event_prop_lines_late", mode = "function"))

  old_safe <- if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) get("safe_load_lines", envir = .GlobalEnv) else NULL
  old_live_flag <- if (exists("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", inherits = TRUE)) get("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", envir = .GlobalEnv) else TRUE
  old_refresh_flag <- if (exists("LIVE_IN_GAME_REFRESH_PROPS_LATE", inherits = TRUE)) get("LIVE_IN_GAME_REFRESH_PROPS_LATE", envir = .GlobalEnv) else TRUE
  on.exit({
    if (is.null(old_safe)) {
      if (exists("safe_load_lines", envir = .GlobalEnv, inherits = FALSE)) rm("safe_load_lines", envir = .GlobalEnv)
    } else {
      assign("safe_load_lines", old_safe, envir = .GlobalEnv)
    }
    assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", old_live_flag, envir = .GlobalEnv)
    assign("LIVE_IN_GAME_REFRESH_PROPS_LATE", old_refresh_flag, envir = .GlobalEnv)
  }, add = TRUE)

  assign("LIVE_IN_GAME_ENABLE_STANDARD_RUNS", TRUE, envir = .GlobalEnv)
  assign("LIVE_IN_GAME_REFRESH_PROPS_LATE", TRUE, envir = .GlobalEnv)

  assign("safe_load_lines", function(...) {
    tibble::tibble(
      event_id = "bp_evt_1",
      game_id = "bp_evt_1",
      home_team = "BOS",
      away_team = "LAL",
      player_id = "p1",
      player_name = "Live P1",
      stat = "points",
      line = 24.5,
      over_odds = 115,
      under_odds = -140,
      source = "mock_live_refresh"
    )
  }, envir = .GlobalEnv)

  base_props <- tibble::tibble(
    event_id = c("g_live", "g_pregame"),
    game_id = c("g_live", "g_pregame"),
    home_team = c("BOS", "NYK"),
    away_team = c("LAL", "MIA"),
    player_id = c("p_old", "p2"),
    player_name = c("Old Live Row", "Pregame Row"),
    stat = c("points", "points"),
    line = c(20.5, 19.5),
    over_odds = c(-120, -110),
    under_odds = c(100, -110)
  )
  sched <- tibble::tibble(
    game_id = c("g_live", "g_pregame"),
    home_team = c("BOS", "NYK"),
    away_team = c("LAL", "MIA"),
    is_live = c(TRUE, FALSE)
  )

  out <- .refresh_live_event_prop_lines_late(
    prop_lines = base_props,
    schedule = sched,
    schedule_date_used = as.Date("2026-02-24"),
    live_mode = FALSE
  )

  expect_true(isTRUE(out$attempted))
  expect_true(any(out$prop_lines$game_id == "g_live"))
  expect_true(any(out$prop_lines$player_name == "Live P1"))
  expect_false(any(out$prop_lines$player_name == "Old Live Row"))
  live_rows <- subset(out$prop_lines, game_id == "g_live")
  expect_true(all(as.character(live_rows$event_id) == "g_live"))
  expect_true(any("source_event_id" %in% names(out$prop_lines)))
  expect_match(out$message, "replaced rows", fixed = TRUE)
})

test_that("simulate_live_game_state enforces monotonic over when already above line", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  player_rates <- data.frame(
    player_id = "p1",
    player_name = "Live Tester",
    team = "BOS",
    projected_minutes = 34,
    mu_pts = 24,
    mu_reb = 7,
    mu_ast = 5,
    theta_pts = 10,
    theta_reb = 6,
    theta_ast = 5,
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    home_score = 98,
    away_score = 94,
    period = 4,
    clock_display = "02:00",
    seconds_remaining = NA,
    stringsAsFactors = FALSE
  )
  player_state <- data.frame(
    player_id = "p1",
    player_name = "Live Tester",
    current_points = 31,
    current_rebounds = 8,
    current_assists = 4,
    minutes_played = 31,
    status = "active",
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1",
    player_name = "Live Tester",
    stat = "points",
    line = 29.5,
    over_odds = -110,
    under_odds = -110,
    stringsAsFactors = FALSE
  )

  out <- simulate_live_game_state(
    player_rates = player_rates,
    home_team = "BOS",
    away_team = "LAL",
    game_state = game_state,
    player_state = player_state,
    prop_lines = prop_lines,
    n_sim = 2000L
  )

  expect_true(nrow(out$live_prop_probs) == 1)
  expect_equal(out$live_prop_probs$prob_over[[1]], 1.0, tolerance = 1e-12)
  expect_true(out$live_player_summary$expected_final[[1]] >= out$live_player_summary$current_value[[1]])
})

test_that("simulate_live_game_state applies team context asymmetrically by score state", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  set.seed(42)
  player_rates <- data.frame(
    player_id = c("h1", "a1"),
    player_name = c("Home Guy", "Away Guy"),
    team = c("BOS", "LAL"),
    projected_minutes = c(34, 34),
    mu_pts = c(24, 24),
    mu_reb = c(7, 7),
    mu_ast = c(5, 5),
    theta_pts = c(8, 8),
    theta_reb = c(6, 6),
    theta_ast = c(5, 5),
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g_ctx",
    home_team = "BOS",
    away_team = "LAL",
    home_score = 104,
    away_score = 94,
    period = 4,
    clock_display = "06:00",
    seconds_remaining = NA,
    stringsAsFactors = FALSE
  )
  player_state <- data.frame(
    player_id = c("h1", "a1"),
    player_name = c("Home Guy", "Away Guy"),
    current_points = c(0, 0),
    current_rebounds = c(0, 0),
    current_assists = c(0, 0),
    minutes_played = c(24, 24),
    status = c("active", "active"),
    stringsAsFactors = FALSE
  )

  out <- simulate_live_game_state(
    player_rates = player_rates,
    home_team = "BOS",
    away_team = "LAL",
    game_state = game_state,
    player_state = player_state,
    prop_lines = NULL,
    n_sim = 4000L
  )

  pts <- out$live_player_summary
  pts <- pts[pts$stat_type == "points", , drop = FALSE]
  expect_equal(nrow(pts), 2L)
  home_exp <- pts$expected_final[pts$player_id == "h1"][1]
  away_exp <- pts$expected_final[pts$player_id == "a1"][1]
  expect_true(is.finite(home_exp))
  expect_true(is.finite(away_exp))
  expect_gt(away_exp, home_exp)
})

test_that(".normalize_live_player_state deduplicates duplicate player boxscore rows deterministically", {
  skip_if_not(exists(".normalize_live_player_state", mode = "function"))

  player_rates <- data.frame(
    player_id = c("p1", "p2"),
    player_name = c("Dup Tester", "Name Match"),
    team = c("BOS", "LAL"),
    projected_minutes = c(32, 30),
    mu_pts = c(22, 18),
    mu_reb = c(6, 5),
    mu_ast = c(4, 6),
    theta_pts = c(8, 8),
    theta_reb = c(6, 6),
    theta_ast = c(5, 5),
    stringsAsFactors = FALSE
  )

  player_state <- data.frame(
    player_id = c("p1", "p1", NA),
    player_name = c("Dup Tester", "Dup Tester", "Name Match"),
    current_points = c(9, 11, 7),
    current_rebounds = c(3, 4, 2),
    current_assists = c(2, 3, 5),
    minutes_played = c(11, 14, 12),
    status = c("active", "active", "active"),
    stringsAsFactors = FALSE
  )

  out <- .normalize_live_player_state(player_state, player_rates, elapsed_fraction = 0.5)
  expect_equal(nrow(out), 2L)
  p1 <- out[out$player_id == "p1", , drop = FALSE]
  expect_equal(nrow(p1), 1L)
  expect_equal(as.numeric(p1$current_points[[1]]), 11)
  expect_equal(as.numeric(p1$current_rebounds[[1]]), 4)
  expect_equal(as.numeric(p1$minutes_played[[1]]), 14)
  expect_true(any(as.character(out$player_name) == "Name Match"))
})

test_that("simulate_live_game_state aligns matchup teams via normalization for boxscore coverage", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  set.seed(123)
  player_rates <- data.frame(
    player_id = c("h1", "a1"),
    player_name = c("Home Full Name", "Away Full Name"),
    team = c("Boston Celtics", "Los Angeles Lakers"),
    projected_minutes = c(34, 34),
    mu_pts = c(24, 22),
    mu_reb = c(7, 8),
    mu_ast = c(6, 5),
    theta_pts = c(8, 8),
    theta_reb = c(6, 6),
    theta_ast = c(5, 5),
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g_norm",
    home_team = "BOS",
    away_team = "LAL",
    home_score = 76,
    away_score = 70,
    period = 3,
    clock_display = "06:30",
    stringsAsFactors = FALSE
  )
  player_state <- data.frame(
    player_id = c("h1", "a1"),
    player_name = c("Home Full Name", "Away Full Name"),
    current_points = c(18, 16),
    current_rebounds = c(5, 6),
    current_assists = c(4, 3),
    minutes_played = c(24, 23),
    status = c("active", "active"),
    stringsAsFactors = FALSE
  )

  out <- simulate_live_game_state(
    player_rates = player_rates,
    home_team = "BOS",
    away_team = "LAL",
    game_state = game_state,
    player_state = player_state,
    n_sim = 1500L
  )

  expect_equal(nrow(out$live_team_projection), 1L)
  tp <- out$live_team_projection[1, , drop = FALSE]
  expect_gte(as.numeric(tp$home_boxscore_match_rows[[1]]), 1)
  expect_gte(as.numeric(tp$away_boxscore_match_rows[[1]]), 1)
  expect_gt(as.numeric(tp$home_boxscore_match_rate[[1]]), 0)
  expect_gt(as.numeric(tp$away_boxscore_match_rate[[1]]), 0)
})

test_that("simulate_live_game_state dampens early blowout pace to avoid unrealistic team finals", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  set.seed(99)
  player_rates <- data.frame(
    player_id = c("h1", "h2", "a1", "a2"),
    player_name = c("H1", "H2", "A1", "A2"),
    team = c("BOS", "BOS", "LAL", "LAL"),
    projected_minutes = c(34, 30, 34, 30),
    mu_pts = c(26, 18, 24, 17),
    mu_reb = c(7, 6, 8, 6),
    mu_ast = c(5, 4, 6, 4),
    theta_pts = c(8, 8, 8, 8),
    theta_reb = c(6, 6, 6, 6),
    theta_ast = c(5, 5, 5, 5),
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g_blowout",
    home_team = "BOS",
    away_team = "LAL",
    home_score = 40,
    away_score = 18,
    period = 1,
    clock_display = "00:30",
    stringsAsFactors = FALSE
  )
  player_state <- data.frame(
    player_id = c("h1", "h2", "a1", "a2"),
    player_name = c("H1", "H2", "A1", "A2"),
    current_points = c(12, 8, 7, 4),
    current_rebounds = c(3, 2, 2, 1),
    current_assists = c(2, 1, 2, 1),
    minutes_played = c(10, 10, 10, 10),
    status = c("active", "active", "active", "active"),
    stringsAsFactors = FALSE
  )

  out <- simulate_live_game_state(
    player_rates = player_rates,
    home_team = "BOS",
    away_team = "LAL",
    game_state = game_state,
    player_state = player_state,
    n_sim = 2000L
  )

  tp <- out$live_team_projection[1, , drop = FALSE]
  base_ppm <- if (exists("LIVE_BASE_PPM")) LIVE_BASE_PPM else (230 / 48)
  expect_lt(as.numeric(tp$pace_factor_live[[1]]), as.numeric(tp$observed_combined_ppm[[1]]) / base_ppm)
  expect_lt(as.numeric(tp$expected_home_final[[1]]), 150)
  expect_lt(as.numeric(tp$expected_total_final[[1]]), 245)
})

test_that("simulate_live_game_state disables live player props when live boxscore is unavailable", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  player_rates <- data.frame(
    player_id = "p1",
    player_name = "No Boxscore Player",
    team = "BOS",
    projected_minutes = 32,
    mu_pts = 20,
    mu_reb = 6,
    mu_ast = 5,
    theta_pts = 8,
    theta_reb = 6,
    theta_ast = 5,
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g_live_missing_box",
    home_team = "BOS",
    away_team = "LAL",
    home_score = 70,
    away_score = 68,
    period = 3,
    clock_display = "08:00",
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1",
    player_name = "No Boxscore Player",
    stat = "points",
    line = 19.5,
    over_odds = -110,
    under_odds = -110,
    stringsAsFactors = FALSE
  )

  out <- simulate_live_game_state(
    player_rates = player_rates,
    home_team = "BOS",
    away_team = "LAL",
    game_state = game_state,
    prop_lines = prop_lines,
    player_state = NULL,
    n_sim = 250L
  )

  expect_false(isTRUE(out$player_state_available))
  expect_equal(as.integer(out$player_state_rows), 0L)
  expect_equal(as.character(out$live_prop_blocker_reason), "live_player_boxscore_unavailable")
  expect_equal(nrow(out$live_prop_probs), 0L)
})

test_that("simulate_live_game_state formats live clock as MM:SS instead of raw seconds", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  player_rates <- data.frame(
    player_id = "p1",
    player_name = "Clock Tester",
    team = "BOS",
    projected_minutes = 34,
    mu_pts = 20,
    mu_reb = 6,
    mu_ast = 5,
    theta_pts = 8,
    theta_reb = 6,
    theta_ast = 5,
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g_clock",
    home_team = "BOS",
    away_team = "LAL",
    home_score = 80,
    away_score = 78,
    period = 4,
    clock_display = NA_character_,
    seconds_remaining = 185,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1",
    player_name = "Clock Tester",
    stat = "points",
    line = 19.5,
    over_odds = -110,
    under_odds = -110,
    stringsAsFactors = FALSE
  )
  player_state <- data.frame(
    player_id = "p1",
    player_name = "Clock Tester",
    current_points = 12,
    current_rebounds = 3,
    current_assists = 2,
    minutes_played = 20,
    status = "active",
    stringsAsFactors = FALSE
  )

  out <- simulate_live_game_state(
    player_rates = player_rates,
    home_team = "BOS",
    away_team = "LAL",
    game_state = game_state,
    prop_lines = prop_lines,
    player_state = player_state,
    n_sim = 250L
  )

  expect_true(nrow(out$live_prop_probs) >= 1L)
  clk <- as.character(out$live_prop_probs$clock_state[[1]])
  expect_true(grepl("^P4 \\| 03:05$", clk))
  expect_false(grepl("sec$", clk))
})

test_that("live clock formatter handles vector inputs for mutate usage", {
  skip_if_not(exists(".format_live_clock_state", mode = "function"))

  out <- .format_live_clock_state(c(3L, 4L), c(837, NA_real_))
  expect_equal(length(out), 2L)
  expect_equal(as.character(out[[1]]), "P3 | 13:57")
  expect_equal(as.character(out[[2]]), "P4 | --:--")
})

test_that("live empty-state message is explicit when live games exist but no live rows were generated", {
  skip_if_not(exists(".live_empty_state_message", mode = "function"))

  results <- list(
    schedule = tibble::tibble(
      game_id = "g1",
      home_team = "BOS",
      away_team = "LAL",
      commence_time_utc = sprintf("%sT00:00:00Z", format(test_run_date, "%Y-%m-%d")),
      game_status = "in_progress",
      is_live = TRUE,
      is_finished = FALSE
    ),
    live_market_table = tibble::tibble(),
    live_ingame_meta = list(
      late_prop_refresh_message = "Late live prop refresh returned 0 rows for 1 live event(s).",
      live_boxscore_missing_games = 1L,
      live_boxscore_rows_total = 0L
    ),
    team_market_health = list(status = "auth_401_degraded", detail = "primary_status=401; espn=0;odds_api=0")
  )

  msg <- .live_empty_state_message(results)
  expect_match(msg, "Live games detected \\(1 in progress\\)")
  expect_match(msg, "Late prop refresh", fixed = TRUE)
  expect_match(msg, "Live boxscore unavailable", fixed = TRUE)
  expect_match(msg, "Team feed:", fixed = TRUE)
})

test_that("live empty-state uses schedule_all fallback to report upcoming starts when no games are live yet", {
  skip_if_not(exists(".live_empty_state_message", mode = "function"))

  results <- list(
    schedule = tibble::tibble(),
    schedule_all = tibble::tibble(
      game_id = c("g1", "g2"),
      home_team = c("BOS", "DEN"),
      away_team = c("LAL", "OKC"),
      commence_time_utc = c(
        sprintf("%sT23:00:00Z", format(test_run_date, "%Y-%m-%d")),
        sprintf("%sT01:30:00Z", format(test_run_date + 1, "%Y-%m-%d"))
      ),
      game_status = c("scheduled", "unknown"),
      is_live = c(FALSE, FALSE),
      is_finished = c(FALSE, FALSE)
    ),
    live_market_table = tibble::tibble()
  )

  msg <- .live_empty_state_message(results, max_games = 2L)
  expect_match(msg, "No live games detected\\. Next starts:", perl = TRUE)
  expect_false(grepl("No scheduled games are currently available", msg, fixed = TRUE))
  expect_true(grepl("LAL @ BOS", msg, fixed = TRUE))
})

test_that("live empty-state mentions status lag near tip-off when no game is flagged live yet", {
  skip_if_not(exists(".live_empty_state_message", mode = "function"))

  now_utc <- Sys.time()
  tip_soon <- format(now_utc - 60, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  results <- list(
    schedule = tibble::tibble(),
    schedule_all = tibble::tibble(
      game_id = "g_tip",
      home_team = "BOS",
      away_team = "LAL",
      commence_time_utc = tip_soon,
      game_status = "scheduled",
      is_live = FALSE,
      is_finished = FALSE
    ),
    live_market_table = tibble::tibble()
  )

  msg <- .live_empty_state_message(results, max_games = 1L)
  expect_match(msg, "Status feeds can lag around tip-off", fixed = TRUE)
  expect_match(msg, "LAL @ BOS", fixed = TRUE)
})

test_that("display helpers exclude live games from pregame tables", {
  skip_if_not(exists(".live_game_ids_from_schedule", mode = "function"))
  skip_if_not(exists(".live_matchup_keys_from_schedule", mode = "function"))
  skip_if_not(exists(".exclude_live_games_from_table", mode = "function"))

  results <- list(
    schedule = tibble::tibble(
      game_id = c("g_live", "g_sched", "g_final"),
      home_team = c("BOS", "NYK", "LAL"),
      away_team = c("MIA", "CHI", "GSW"),
      commence_time_utc = c(NA_character_, NA_character_, NA_character_),
      game_status = c("in_progress", "scheduled", "final"),
      is_live = c(TRUE, FALSE, FALSE),
      is_finished = c(FALSE, FALSE, TRUE)
    )
  )
  ids <- .live_game_ids_from_schedule(results)
  keys <- .live_matchup_keys_from_schedule(results)
  expect_equal(ids, "g_live")
  expect_equal(keys, "BOS|MIA")

  props <- tibble::tibble(
    game_id = c("g_live", "g_sched", "g_final"),
    home_team = c("BOS", "NYK", "LAL"),
    away_team = c("MIA", "CHI", "GSW"),
    player_id = c("p1", "p2", "p3"),
    stat_type = c("points", "points", "rebounds")
  )
  teams <- tibble::tibble(
    event_id = c("g_live", "g_sched"),
    game_id = c("g_live", "g_sched"),
    home_team = c("BOS", "NYK"),
    away_team = c("MIA", "CHI"),
    market_type = c("h2h", "totals")
  )

  props_out <- .exclude_live_games_from_table(props, ids, keys)
  teams_out <- .exclude_live_games_from_table(teams, ids, keys)
  expect_false(any(props_out$game_id == "g_live"))
  expect_false(any(teams_out$game_id == "g_live"))
  expect_true(any(props_out$game_id == "g_sched"))
  expect_true(any(props_out$game_id == "g_final"))
})

test_that("display helpers exclude started games and matchup-key fallbacks", {
  skip_if_not(exists(".live_game_ids_from_schedule", mode = "function"))
  skip_if_not(exists(".live_matchup_keys_from_schedule", mode = "function"))
  skip_if_not(exists(".exclude_live_games_from_table", mode = "function"))

  now_utc <- Sys.time()
  started_ts <- format(now_utc - 600, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  future_ts <- format(now_utc + 1800, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  results <- list(
    schedule = tibble::tibble(
      game_id = c("g_started", "g_future"),
      event_id = c("evt_started", "evt_future"),
      home_team = c("BOS", "NYK"),
      away_team = c("MIA", "CHI"),
      commence_time_utc = c(started_ts, future_ts),
      game_status = c("scheduled", "scheduled"),
      is_live = c(FALSE, FALSE),
      is_finished = c(FALSE, FALSE)
    )
  )

  ids <- .live_game_ids_from_schedule(results, ref_time = now_utc, started_grace_min = 0)
  keys <- .live_matchup_keys_from_schedule(results, ref_time = now_utc, started_grace_min = 0)
  expect_true("g_started" %in% ids)
  expect_true("evt_started" %in% ids)
  expect_true("BOS|MIA" %in% keys)
  expect_false("g_future" %in% ids)

  props <- tibble::tibble(
    game_id = c("unmatched_id", "g_future"),
    event_id = c("unmatched_evt", "evt_future"),
    home_team = c("MIA", "NYK"),
    away_team = c("BOS", "CHI"),
    player_id = c("p1", "p2"),
    stat_type = c("points", "rebounds")
  )
  out <- .exclude_live_games_from_table(props, live_game_ids = ids, live_matchup_keys = keys)
  expect_equal(nrow(out), 1L)
  expect_equal(as.character(out$game_id[[1]]), "g_future")
})

test_that("collect_live_table dedupes duplicate live rows by best odds across books", {
  skip_if_not(exists(".collect_live_table", mode = "function"))

  live_props <- tibble::tibble(
    player_id = c("p1", "p1"),
    player_name = c("Live Tester", "Live Tester"),
    stat = c("points", "points"),
    line = c(24.5, 24.5),
    over_odds = c(-110, 105),
    under_odds = c(-110, -130),
    market_prob_over = c(0.52, 0.48),
    market_prob_under = c(0.48, 0.52),
    blended_prob_over = c(0.55, 0.56),
    blended_prob_under = c(0.45, 0.44),
    ev_over = c(0.02, 0.03),
    ev_under = c(-0.02, -0.03),
    edge_over = c(0.03, 0.08),
    edge_under = c(-0.03, -0.08),
    stake_units_over = c(0.5, 0.8),
    stake_units_under = c(0, 0),
    stake_usd_over = c(12.5, 20),
    stake_usd_under = c(0, 0),
    bookmaker = c("BookA", "BookB"),
    last_update_utc = c("2026-02-24T20:00:00Z", "2026-02-24T20:01:00Z"),
    is_stale = c(FALSE, FALSE),
    current_value = c(18, 18),
    period = c(4L, 4L),
    seconds_remaining = c(180, 180),
    score_state = c("LAL 90 - 95 BOS", "LAL 90 - 95 BOS"),
    clock_state = c("P4 | 180 sec", "P4 | 180 sec"),
    home_score_current = c(95, 95),
    away_score_current = c(90, 90),
    live_type = c("player_prop_live", "player_prop_live")
  )
  results <- list(
    results = list(
      g1 = list(
        game_id = "g1",
        home_team = "BOS",
        away_team = "LAL",
        status_updated_utc = "2026-02-24T20:02:00Z",
        live_prop_probs = live_props,
        live_team_market_probs = tibble::tibble()
      )
    )
  )

  out <- .collect_live_table(results)
  key_rows <- subset(out, live_type == "player_prop_live" & player_id == "p1" & stat_type == "points" & side == "over" & line == 24.5)
  expect_equal(nrow(key_rows), 1L)
  expect_equal(as.character(key_rows$bookmaker[[1]]), "BookB")
  expect_equal(as.numeric(key_rows$odds[[1]]), 105)
})

test_that("render_nba_latest_html writes one overwrite file with required sections", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))

  td <- tempfile("latest_html_")
  dir.create(td, recursive = TRUE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  prop_probs <- data.frame(
    game_id = "g1",
    player_id = "p1",
    player_name = "Alpha Player",
    team = "UNK",
    stat_type = "points",
    line = 24.5,
    odds_over = -110,
    odds_under = -110,
    prob_over = 0.57,
    prob_over_cal = 0.56,
    market_prob_over = 0.50,
    blended_prob_over = 0.53,
    ev_over = 0.011,
    stake_units_over = 0.3,
    stake_usd_over = 7.5,
    prob_under = 0.43,
    market_prob_under = 0.50,
    blended_prob_under = 0.47,
    ev_under = -0.02,
    stake_units_under = NA_real_,
    stake_usd_under = NA_real_,
    bookmaker = "draftkings",
    last_update_utc = test_last_update_utc,
    is_stale = FALSE,
    stringsAsFactors = FALSE
  )
  team_probs <- data.frame(
    event_id = "g1",
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    market_type = "h2h",
    side = "home",
    line = NA_real_,
    odds = -120,
    market_prob = 0.52,
    model_prob = 0.55,
    blended_prob = 0.54,
    ev = 0.01,
    edge = 0.02,
    stake = 0.01,
    stake_units = 1.0,
    stake_usd = 25.0,
    bookmaker = "draftkings",
    last_update_utc = test_last_update_utc,
    source = "odds_api",
    is_stale = FALSE,
    stringsAsFactors = FALSE
  )
  game <- list(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    prop_probs = prop_probs,
    team_market_probs = team_probs
  )
  results <- list(
    results = list(g1 = game),
    team_market_table = team_probs,
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list(min = 2, median = 4, max = 6)
  )

  out_path <- file.path(td, "nba_latest.html")
  render_nba_latest_html(results, run_date = test_run_date, output_path = out_path)
  expect_true(file.exists(out_path))
  m1 <- file.info(out_path)$mtime

  Sys.sleep(1.1)
  prop_probs$ev_over <- 0.02
  results$results$g1$prop_probs <- prop_probs
  render_nba_latest_html(results, run_date = test_run_date, output_path = out_path)
  m2 <- file.info(out_path)$mtime
  expect_true(m2 > m1)

  html <- paste(readLines(out_path, warn = FALSE), collapse = "\n")
  expect_true(grepl("Player Props", html, fixed = TRUE))
  expect_true(grepl("Team Markets", html, fixed = TRUE))
  expect_true(grepl("Live In-Game", html, fixed = TRUE))
  expect_true(grepl("Data Quality", html, fixed = TRUE))
  expect_true(grepl("Statistics", html, fixed = TRUE))
  expect_true(grepl("Backtesting accuracy note:", html, fixed = TRUE))
  note_hits <- gregexpr("Backtesting accuracy note:", html, fixed = TRUE)[[1]]
  expect_gte(sum(note_hits > 0), 2L)
  expect_true(grepl("Methodology", html, fixed = TRUE))
  expect_false(grepl("UNK", html, fixed = TRUE))
  expect_true(grepl("data-sort=", html, fixed = TRUE))
  expect_true(grepl("data-type=\"num\"", html, fixed = TRUE))

  html_files <- list.files(td, pattern = "\\.html$", full.names = TRUE)
  expect_equal(length(html_files), 1)
  expect_equal(basename(html_files[[1]]), "nba_latest.html")
})

test_that("render_nba_latest_html handles empty slate outputs", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))

  td <- tempfile("latest_html_empty_")
  dir.create(td, recursive = TRUE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  results <- list(
    results = list(),
    team_market_table = tibble::tibble(),
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list()
  )

  out_path <- file.path(td, "nba_latest.html")
  expect_error(
    suppressMessages(suppressWarnings(render_nba_latest_html(
      results = results,
      run_date = as.Date("2099-12-25"),
      output_path = out_path
    ))),
    NA
  )
  expect_true(file.exists(out_path))

  html <- paste(readLines(out_path, warn = FALSE), collapse = "\n")
  expect_true(grepl("No rows available", html, fixed = TRUE))
  expect_true(grepl("Statistics", html, fixed = TRUE))
})
