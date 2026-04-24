context("Always-on site snapshot and server")

library(testthat)

.mock_snapshot <- function(qa_ok = TRUE, generated_utc = "2026-02-18T18:00:00Z") {
  cycle_id <- paste0("20260218_", gsub("[^0-9TZ]", "", generated_utc))
  list(
    meta = list(
      generated_utc = generated_utc,
      cycle_id = cycle_id,
      source_cycle_utc = generated_utc,
      snapshot_age_seconds = 0,
      audit_cycle_id = cycle_id,
      publish_state = "A",
      execution_enabled = TRUE,
      staking_enabled = TRUE,
      recommendations_enabled = TRUE,
      team_market_domain_disabled = FALSE,
      retraining_pending_due_span = FALSE,
      n_games = 1L,
      n_props = 1L,
      n_team_markets = 1L,
      n_live = 0L,
      is_live = FALSE,
      recommended_poll_seconds = 300L
    ),
    recommendations = list(
      rows = tibble::tibble(
        selection = "Player A POINTS Over 20.5",
        market_type = "player_prop",
        stat_type = "points",
        side = "over",
        line = 20.5,
        odds = 150,
        odds_display = "+150",
        market_prob = 0.45,
        model_prob = 0.55,
        ev = 0.10,
        edge = 0.10,
        raw_edge = 0.12,
        clamped_edge = 0.10,
        rank_score = 17.2,
        rank_reason = "raw_edge=0.120 clamped=0.100 ev=0.100 fresh=0m stake=NA warnings=0",
        display_edge_pct = "10.0%",
        display_ev_pct = "10.0%",
        bookmaker = "draftkings",
        warning_stale_price = "no",
        warning_injury_uncertainty = "no",
        rationale = "Test rationale"
      )
    ),
    props = list(
      rows = tibble::tibble(
        matchup = "MIA @ BOS",
        player_name = "Player A",
        team = "BOS",
        stat_type = "points",
        side = "over",
        line = 20.5,
        odds = 150,
        odds_display = "+150",
        market_prob = 0.45,
        model_prob = 0.55,
        ev = 0.375,
        edge = 0.10,
        bookmaker = "draftkings",
        last_update_utc = "2026-02-18T18:00:00Z",
        is_stale = FALSE,
        game_status = "scheduled"
      )
    ),
    teams = list(
      rows = tibble::tibble(
        matchup = "MIA @ BOS",
        market_type = "h2h",
        side = "home",
        line = NA_real_,
        odds = -120,
        odds_display = "-120",
        market_prob = 0.52,
        model_prob = 0.55,
        ev = 0.008333333,
        edge = 0.03,
        bookmaker = "draftkings",
        last_update_utc = "2026-02-18T18:00:00Z",
        is_stale = FALSE
      ),
      domain_disabled = FALSE,
      message = ""
    ),
    live = list(
      rows = tibble::tibble(),
      message = "No live games detected. Next starts: MIA @ BOS 07:00 PM ET."
    ),
    qa = list(
      ok = isTRUE(qa_ok),
      checks = tibble::tibble(
        check = "snapshot_smoke",
        status = if (isTRUE(qa_ok)) "PASS" else "FAIL",
        detail = "mock",
        severity = "critical"
      ),
      failures = if (isTRUE(qa_ok)) character() else c("snapshot_smoke")
    )
  )
}

test_that("snapshot writer overwrites latest files and avoids history by default", {
  skip_if_not(exists("nba_write_snapshot_files", mode = "function"))

  td <- tempfile("always_on_write_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  s1 <- .mock_snapshot(qa_ok = TRUE, generated_utc = "2026-02-18T18:00:00Z")
  s2 <- .mock_snapshot(qa_ok = TRUE, generated_utc = "2026-02-18T18:10:00Z")

  w1 <- nba_write_snapshot_files(s1, output_dir = td, keep_history = FALSE)
  expect_true(isTRUE(w1$wrote_latest))
  Sys.sleep(1.1)
  w2 <- nba_write_snapshot_files(s2, output_dir = td, keep_history = FALSE)
  expect_true(isTRUE(w2$wrote_latest))

  files <- sort(list.files(td))
  expect_false(any(grepl("^snapshot_history_", files)))
  expect_true(all(c(
    "latest_snapshot.json", "latest_snapshot.rds",
    "latest_snapshot_lkg.json", "latest_snapshot_lkg.rds",
    "latest_qa.json", "latest_qa.rds"
  ) %in% files))
})

test_that("QA hard-fail keeps last-known-good snapshot", {
  skip_if_not(exists("nba_write_snapshot_files", mode = "function"))

  td <- tempfile("always_on_lkg_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  good <- .mock_snapshot(qa_ok = TRUE, generated_utc = "2026-02-18T18:00:00Z")
  bad <- .mock_snapshot(qa_ok = FALSE, generated_utc = "2026-02-18T18:30:00Z")

  nba_write_snapshot_files(good, output_dir = td, keep_history = FALSE)
  hash_before <- unname(tools::md5sum(file.path(td, "latest_snapshot.json")))

  w <- nba_write_snapshot_files(bad, output_dir = td, keep_history = FALSE)
  expect_false(isTRUE(w$wrote_latest))
  hash_after <- unname(tools::md5sum(file.path(td, "latest_snapshot.json")))
  expect_equal(hash_after, hash_before)

  qa_attempted <- jsonlite::fromJSON(file.path(td, "latest_qa_attempted.json"))
  expect_false(isTRUE(qa_attempted$ok))
})

test_that("published QA stays synced with published snapshot cycle and attempted QA is preserved", {
  skip_if_not(exists("nba_write_snapshot_files", mode = "function"))

  td <- tempfile("always_on_cycle_sync_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  good <- .mock_snapshot(qa_ok = TRUE, generated_utc = "2026-02-18T18:00:00Z")
  bad <- .mock_snapshot(qa_ok = FALSE, generated_utc = "2026-02-18T18:30:00Z")

  nba_write_snapshot_files(good, output_dir = td, keep_history = FALSE)
  nba_write_snapshot_files(bad, output_dir = td, keep_history = FALSE)

  latest_snap <- readRDS(file.path(td, "latest_snapshot.rds"))
  latest_qa <- readRDS(file.path(td, "latest_qa.rds"))
  attempted_qa <- readRDS(file.path(td, "latest_qa_attempted.rds"))

  expect_equal(latest_snap$meta$cycle_id, latest_qa$audit_cycle_id)
  expect_false(isTRUE(attempted_qa$ok))
  expect_false(identical(latest_qa$audit_cycle_id, attempted_qa$audit_cycle_id))
})

test_that("display sanitization strips ID columns and long ID tokens", {
  skip_if_not(exists("nba_sanitize_display_df", mode = "function"))

  df <- tibble::tibble(
    game_id = "c93f72cb146ef69c7bd4a79f03481123",
    player_id = "ply_abcdef12345678",
    event_id = "evt_1234567890abcdef",
    selection = "evt_1234567890abcdef",
    player_name = "c93f72cb146ef69c7bd4a79f03481123",
    matchup = "MIA @ BOS"
  )
  out <- nba_sanitize_display_df(df)
  expect_false(any(grepl("(^|_)id$", names(out), ignore.case = TRUE)))
  flat <- paste(unlist(out), collapse = " ")
  expect_false(grepl("[0-9a-f]{24,64}", flat, perl = TRUE))
})

test_that("odds formatting preserves plus sign for positive American odds", {
  skip_if_not(exists("nba_format_american_odds", mode = "function"))

  out <- nba_format_american_odds(c(150, -110, 100, NA_real_))
  expect_equal(out[[1]], "+150")
  expect_equal(out[[2]], "-110")
  expect_equal(out[[3]], "+100")
  expect_equal(out[[4]], "")

  if (exists(".render_df_table_html", mode = "function")) {
    html <- .render_df_table_html(tibble::tibble(odds = c(150, -110)), "odds-test", "Odds")
    expect_true(grepl(">\\+150<", html))
  }
})

test_that("staleness coherence enforces timestamp when is_stale is FALSE", {
  skip_if_not(exists("nba_apply_staleness_coherence", mode = "function"))

  df <- tibble::tibble(
    last_update_utc = c(NA_character_, "2026-02-18T18:00:00Z"),
    is_stale = c(FALSE, FALSE)
  )
  out <- nba_apply_staleness_coherence(df)
  expect_true(isTRUE(out$is_stale[[1]]))
  expect_false(isTRUE(out$is_stale[[2]]))
  expect_true(isTRUE(out$timestamp_missing[[1]]))
  expect_false(isTRUE(out$timestamp_missing[[2]]))
})

test_that("snapshot QA flags stale snapshots", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  snap <- .mock_snapshot(qa_ok = TRUE, generated_utc = "2026-02-10T18:00:00Z")
  snap$meta$cycle_id <- "20260210_20260210T180000Z"
  snap$meta$audit_cycle_id <- "20260210_20260210T180000Z"
  snap$meta$source_cycle_utc <- "2026-02-10T18:00:00Z"
  snap$meta$snapshot_age_seconds <- 999999
  qa <- nba_snapshot_qa(snap)
  chk <- qa$checks %>% dplyr::filter(check == "snapshot_staleness")
  expect_equal(nrow(chk), 1L)
  expect_equal(chk$status, "FAIL")
})

test_that("snapshot QA fails when team market recovery exists but rows remain empty", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  snap <- .mock_snapshot(qa_ok = TRUE)
  snap$teams$rows <- tibble::tibble()
  snap$meta$providers <- list(team_markets = list(
    available = TRUE,
    selected_source = "espn_summary",
    attempted_sources = c("odds_api", "espn_summary")
  ))
  qa <- nba_snapshot_qa(snap)
  chk <- qa$checks %>% dplyr::filter(check == "team_market_recovery_sync")
  expect_equal(nrow(chk), 1L)
  expect_equal(chk$status, "FAIL")
})

test_that("staleness coherence preserves timestamp_missing without forcing stale by default", {
  skip_if_not(exists("nba_apply_staleness_coherence", mode = "function"))

  had_cfg <- exists("PROP_MISSING_TIMESTAMP_FORCE_STALE", inherits = TRUE)
  old_cfg <- if (had_cfg) get("PROP_MISSING_TIMESTAMP_FORCE_STALE", inherits = TRUE) else NULL
  assign("PROP_MISSING_TIMESTAMP_FORCE_STALE", FALSE, envir = .GlobalEnv)
  on.exit({
    if (had_cfg) {
      assign("PROP_MISSING_TIMESTAMP_FORCE_STALE", old_cfg, envir = .GlobalEnv)
    } else if (exists("PROP_MISSING_TIMESTAMP_FORCE_STALE", envir = .GlobalEnv)) {
      rm("PROP_MISSING_TIMESTAMP_FORCE_STALE", envir = .GlobalEnv)
    }
  }, add = TRUE)

  df <- tibble::tibble(
    last_update_utc = "2026-02-18T18:00:00Z",
    is_stale = FALSE,
    timestamp_missing = TRUE
  )
  out <- nba_apply_staleness_coherence(df)
  expect_true(isTRUE(out$timestamp_missing[[1]]))
  expect_false(isTRUE(out$is_stale[[1]]))
})

test_that("staleness coherence can force missing timestamps stale when configured", {
  skip_if_not(exists("nba_apply_staleness_coherence", mode = "function"))

  had_cfg <- exists("PROP_MISSING_TIMESTAMP_FORCE_STALE", inherits = TRUE)
  old_cfg <- if (had_cfg) get("PROP_MISSING_TIMESTAMP_FORCE_STALE", inherits = TRUE) else NULL
  assign("PROP_MISSING_TIMESTAMP_FORCE_STALE", TRUE, envir = .GlobalEnv)
  on.exit({
    if (had_cfg) {
      assign("PROP_MISSING_TIMESTAMP_FORCE_STALE", old_cfg, envir = .GlobalEnv)
    } else if (exists("PROP_MISSING_TIMESTAMP_FORCE_STALE", envir = .GlobalEnv)) {
      rm("PROP_MISSING_TIMESTAMP_FORCE_STALE", envir = .GlobalEnv)
    }
  }, add = TRUE)

  df <- tibble::tibble(
    last_update_utc = "2026-02-18T18:00:00Z",
    is_stale = FALSE,
    timestamp_missing = TRUE
  )
  out <- nba_apply_staleness_coherence(df)
  expect_true(isTRUE(out$timestamp_missing[[1]]))
  expect_true(isTRUE(out$is_stale[[1]]))
})

test_that("player rows label missing timestamps explicitly", {
  skip_if_not(exists("nba_player_rows_long", mode = "function"))

  player_tbl <- tibble::tibble(
    matchup = "MIA @ BOS",
    player_name = "Player A",
    team = "BOS",
    stat_type = "points",
    line = 20.5,
    odds_over = -110,
    odds_under = -110,
    market_prob_over = 0.5,
    market_prob_under = 0.5,
    prob_over = 0.55,
    prob_under = 0.45,
    ev_over = 0.01,
    ev_under = -0.01,
    bookmaker = "draftkings",
    last_update_utc = NA_character_,
    is_stale = TRUE
  )

  rows <- nba_player_rows_long(player_tbl)
  expect_true(all(rows$last_update_utc == "missing"))
  expect_true(all(rows$is_stale))
})

test_that("live payload message is explicit when no live games are detected", {
  skip_if_not(exists("nba_build_snapshot", mode = "function"))

  old_next <- if (exists("get_next_games_et", mode = "function")) get("get_next_games_et", mode = "function") else NULL
  assign("get_next_games_et", function(days_ahead = 1L) tibble::tibble(), envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_next)) {
      assign("get_next_games_et", old_next, envir = .GlobalEnv)
    } else if (exists("get_next_games_et", mode = "function")) {
      rm("get_next_games_et", envir = .GlobalEnv)
    }
  }, add = TRUE)

  payload <- list(
    results = list(),
    schedule = tibble::tibble(
      game_id = "g1",
      home_team = "BOS",
      away_team = "LAL",
      game_status = "scheduled",
      is_live = FALSE,
      is_finished = FALSE,
      commence_time_utc = "2026-12-25T00:00:00Z"
    ),
    team_market_table = tibble::tibble(),
    publish_policy = list(
      state = "B",
      execution_enabled = FALSE,
      staking_enabled = FALSE,
      recommendations_enabled = FALSE,
      structural_reasons = character(),
      execution_gate_reasons = character(),
      team_market_domain_disabled = FALSE,
      retraining_pending_due_span = FALSE
    )
  )

  snap <- nba_build_snapshot(payload, run_date = as.Date("2026-12-24"))
  expect_true(grepl("No live games detected", snap$live$message))
})

test_that("HTTP /live endpoint returns no-live message when rows are empty", {
  skip_if_not(exists("nba_build_http_app", mode = "function"))
  skip_if_not(exists("nba_write_snapshot_files", mode = "function"))

  td <- tempfile("always_on_http_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  snap <- .mock_snapshot(qa_ok = TRUE)
  nba_write_snapshot_files(snap, output_dir = td, keep_history = FALSE)
  app <- nba_build_http_app(output_dir = td, html_path = file.path(project_root, "reporting", "always_on_site.html"))
  res <- app$call(list(PATH_INFO = "/live"))
  body <- rawToChar(res$body)
  expect_true(grepl("No live games detected", body, fixed = TRUE))
})

test_that("domain isolation check fails only when degraded team domain poisons state C", {
  skip_if_not(exists("nba_snapshot_qa", mode = "function"))

  bad <- .mock_snapshot(qa_ok = TRUE)
  bad$meta$team_market_domain_disabled <- TRUE
  bad$meta$publish_state <- "C"
  qa_bad <- nba_snapshot_qa(bad)
  expect_false(isTRUE(qa_bad$ok))
  expect_true("domain_isolation" %in% qa_bad$failures)

  good <- .mock_snapshot(qa_ok = TRUE)
  good$meta$team_market_domain_disabled <- TRUE
  good$meta$publish_state <- "A"
  qa_good <- nba_snapshot_qa(good)
  expect_true(isTRUE(qa_good$ok))
})
