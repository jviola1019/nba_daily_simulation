context("Postgame accuracy pipeline")

library(testthat)

test_run_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
  as.Date(get("TEST_RUN_DATE", inherits = TRUE))
} else {
  as.Date(Sys.Date() - 1)
}
test_prev_date <- as.Date(test_run_date - 1)

test_that("postgame projection artifacts overwrite latest by default", {
  skip_if_not(exists("postgame_write_projection_snapshots", mode = "function"))
  skip_if_not(exists("postgame_empty_player_projection", mode = "function"))
  skip_if_not(exists("postgame_empty_team_projection", mode = "function"))

  td <- tempfile("postgame_proj_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  player <- postgame_empty_player_projection() %>%
    add_row(
      slate_date = test_run_date,
      game_id = "g1",
      game_key = "LAL@BOS",
      matchup = "LAL@BOS",
      home_team = "BOS",
      away_team = "LAL",
      player_id = "p1",
      player_name = "Alpha Player",
      player_name_canonical = "alpha player",
      team_abbrev = "BOS",
      opponent_abbrev = "LAL",
      stat_type = "points",
      line = 20.5,
      model_mean = 22,
      model_median = 22,
      model_sd = 5,
      model_p10 = 15,
      model_p90 = 29,
      model_prob_over_raw = 0.58,
      model_prob_over_cal = 0.57,
      model_prob_over_final = 0.56,
      market_prob_over = 0.51,
      market_prob_over_final = 0.51,
      market_odds_over = -110,
      market_odds_under = -110,
      bookmaker = "draftkings",
      blend_weight_market = 0.6,
      blend_weight_model = 0.4,
      projected_minutes = 34,
      injury_status = "Active",
      last_update_utc = sprintf("%sT18:00:00Z", format(test_run_date, "%Y-%m-%d")),
      is_stale = FALSE,
      timestamp_missing = FALSE,
      age_minutes = 5
    )

  team <- postgame_empty_team_projection() %>%
    add_row(
      slate_date = test_run_date,
      game_id = "g1",
      game_key = "LAL@BOS",
      matchup = "LAL@BOS",
      home_team = "BOS",
      away_team = "LAL",
      team_abbrev = "BOS",
      opponent_abbrev = "LAL",
      side = "home",
      predicted_points_mean = 114,
      predicted_points_sd = 11,
      predicted_points_p10 = 101,
      predicted_points_p50 = 114,
      predicted_points_p90 = 127,
      predicted_total_mean = 226
    )

  postgame_write_projection_snapshots(
    player_projection = player,
    team_projection = team,
    run_date = test_run_date,
    output_dir = td,
    keep_history = FALSE
  )
  Sys.sleep(1.1)
  player$model_mean[[1]] <- 23
  postgame_write_projection_snapshots(
    player_projection = player,
    team_projection = team,
    run_date = test_run_date,
    output_dir = td,
    keep_history = FALSE
  )

  proj_dir <- file.path(td, "projections")
  files <- sort(list.files(proj_dir))
  expect_true(all(c(
    "projections_latest.csv",
    "team_projections_latest.csv",
    "projections_context_latest.txt"
  ) %in% files))
  expect_false(any(grepl("^projections_\\d{4}-\\d{2}-\\d{2}\\.csv$", files)))
  expect_false(any(grepl("^team_projections_\\d{4}-\\d{2}-\\d{2}\\.csv$", files)))
})

test_that("postgame resolver computes resolved values and metrics", {
  skip_if_not(exists("postgame_resolve_player_accuracy", mode = "function"))
  skip_if_not(exists("postgame_resolve_team_accuracy", mode = "function"))
  skip_if_not(exists("postgame_build_summary", mode = "function"))

  player_proj <- tibble::tibble(
    slate_date = test_prev_date,
    game_id = "g1",
    game_key = "LAL@BOS",
    matchup = "LAL@BOS",
    team_abbrev = "BOS",
    opponent_abbrev = "LAL",
    player_name = "Alpha Player",
    player_name_canonical = "alpha player",
    stat_type = "points",
    line = 20.5,
    model_mean = 22,
    model_p10 = 15,
    model_p90 = 29,
    model_prob_over_final = 0.60,
    market_prob_over_final = 0.52,
    market_odds_over = -110,
    market_odds_under = -110,
    bookmaker = "draftkings",
    projected_minutes = 34
  )
  player_actual <- tibble::tibble(
    game_date = test_prev_date,
    game_id = "g1",
    player_id = "p1",
    player_name = "Alpha Player",
    player_name_canonical = "alpha player",
    team_abbrev = "BOS",
    opponent_abbrev = "LAL",
    minutes = 36,
    stat_type = "points",
    actual_value = 25
  )
  team_proj <- tibble::tibble(
    slate_date = test_prev_date,
    game_id = "g1",
    game_key = "LAL@BOS",
    matchup = "LAL@BOS",
    team_abbrev = "BOS",
    opponent_abbrev = "LAL",
    side = "home",
    predicted_points_mean = 114,
    predicted_points_sd = 11,
    predicted_points_p10 = 101,
    predicted_points_p90 = 127
  )
  team_actual <- tibble::tibble(
    slate_date = test_prev_date,
    game_id = "g1",
    team_abbrev = "BOS",
    opponent_abbrev = "LAL",
    actual_points = 120,
    opponent_points = 110,
    actual_total_points = 230
  )

  pr <- postgame_resolve_player_accuracy(player_proj, player_actual, run_date = test_prev_date)
  tr <- postgame_resolve_team_accuracy(team_proj, team_actual)
  expect_equal(nrow(pr), 1)
  expect_equal(pr$actual_value_resolved[[1]], 25)
  expect_equal(pr$match_reason[[1]], "date_team_player")
  expect_equal(pr$actual_over[[1]], 1)
  expect_equal(round(pr$abs_error[[1]], 6), 3)
  expect_equal(nrow(tr), 1)
  expect_equal(tr$actual_points_resolved[[1]], 120)

  sm <- postgame_build_summary(
    player_resolved = pr,
    team_resolved = tr,
    final_state = list(n_games = 1L, n_final = 1L),
    thresholds = postgame_thresholds()
  )
  expect_true(any(sm$scope == "player_overall"))
  expect_true(any(sm$scope == "team_overall"))
})

test_that("team actual fallback uses boxscore logs when schedule scores are missing", {
  skip_if_not(exists("postgame_team_actuals_from_schedule", mode = "function"))

  run_date <- as.Date("2099-01-03")
  schedule_tbl <- tibble::tibble(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    home_score = NA_real_,
    away_score = NA_real_,
    game_status = "final",
    is_finished = TRUE
  )

  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  assign("safe_load_player_logs", function(start_date, end_date, force_refresh = FALSE) {
    tibble::tibble(
      game_date = c(run_date, run_date, run_date, run_date),
      game_id = c("g1", "g1", "g1", "g1"),
      player_id = c("p1", "p2", "p3", "p4"),
      player_name = c("A", "B", "C", "D"),
      team = c("BOS", "BOS", "LAL", "LAL"),
      opponent = c("LAL", "LAL", "BOS", "BOS"),
      minutes = c(30, 28, 31, 27),
      points = c(60, 50, 55, 45),
      rebounds = c(5, 6, 4, 5),
      assists = c(7, 4, 5, 3)
    )
  }, envir = .GlobalEnv)
  on.exit({
    if (is.null(old_logs)) {
      if (exists("safe_load_player_logs", envir = .GlobalEnv)) rm("safe_load_player_logs", envir = .GlobalEnv)
    } else {
      assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
    }
  }, add = TRUE)

  out <- postgame_team_actuals_from_schedule(schedule_tbl, run_date)
  expect_equal(nrow(out), 2)
  expect_equal(out$actual_points[out$team_abbrev == "BOS"][[1]], 110)
  expect_equal(out$actual_points[out$team_abbrev == "LAL"][[1]], 100)
})

test_that("team actual fallback uses provided preloaded logs without reloading", {
  skip_if_not(exists("postgame_team_actuals_from_schedule", mode = "function"))

  run_date <- as.Date("2099-01-04")
  schedule_tbl <- tibble::tibble(
    game_id = "g1",
    home_team = "BOS",
    away_team = "LAL",
    home_score = NA_real_,
    away_score = NA_real_,
    game_status = "final",
    is_finished = TRUE
  )
  preloaded_logs <- tibble::tibble(
    game_date = c(run_date, run_date, run_date, run_date),
    game_id = c("g1", "g1", "g1", "g1"),
    player_id = c("p1", "p2", "p3", "p4"),
    player_name = c("A", "B", "C", "D"),
    team = c("BOS", "BOS", "LAL", "LAL"),
    opponent = c("LAL", "LAL", "BOS", "BOS"),
    minutes = c(30, 28, 31, 27),
    points = c(60, 50, 55, 45),
    rebounds = c(5, 6, 4, 5),
    assists = c(7, 4, 5, 3)
  )

  called <- FALSE
  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  assign("safe_load_player_logs", function(start_date, end_date, force_refresh = FALSE) {
    called <<- TRUE
    tibble::tibble()
  }, envir = .GlobalEnv)
  on.exit({
    if (is.null(old_logs)) {
      if (exists("safe_load_player_logs", envir = .GlobalEnv)) rm("safe_load_player_logs", envir = .GlobalEnv)
    } else {
      assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
    }
  }, add = TRUE)

  out <- postgame_team_actuals_from_schedule(schedule_tbl, run_date, preloaded_logs = preloaded_logs)
  expect_equal(nrow(out), 2)
  expect_equal(out$actual_points[out$team_abbrev == "BOS"][[1]], 110)
  expect_equal(out$actual_points[out$team_abbrev == "LAL"][[1]], 100)
  expect_false(called)
})

test_that("team projection snapshot fallback avoids zero-score artifacts", {
  skip_if_not(exists("postgame_extract_team_projection_snapshot", mode = "function"))

  sim_points <- matrix(c(10, 11, 12), ncol = 1)
  colnames(sim_points) <- "points"

  payload <- list(
    results = list(
      g1 = list(
        game_id = "g1",
        home_team = "BOS",
        away_team = "LAL",
        sim_list = list(p1 = sim_points),
        prop_probs = tibble::tibble(
          player_id = c("p1", "p2"),
          team = c("BOS", "LAL")
        ),
        summaries = tibble::tibble(
          player_id = c("p1", "p2"),
          stat = c("points", "points"),
          mean = c(25, 20)
        )
      )
    )
  )

  out <- postgame_extract_team_projection_snapshot(payload, run_date = test_run_date)
  expect_equal(nrow(out), 2)
  expect_equal(out$predicted_points_mean[out$team_abbrev == "BOS"][[1]], 25)
  expect_equal(out$predicted_points_mean[out$team_abbrev == "LAL"][[1]], 20)
  expect_true(all(is.finite(out$predicted_points_mean)))
})

test_that("postgame_process_run writes pending summary when slate not final", {
  skip_if_not(exists("postgame_process_run", mode = "function"))

  td <- tempfile("postgame_pending_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  payload <- list(
    results = list(),
    schedule = tibble::tibble(
      game_id = "g1",
      game_date = test_run_date,
      home_team = "BOS",
      away_team = "LAL",
      game_status = "scheduled",
      is_finished = FALSE,
      home_score = NA_real_,
      away_score = NA_real_
    ),
    schedule_all = tibble::tibble(
      game_id = "g1",
      game_date = test_run_date,
      home_team = "BOS",
      away_team = "LAL",
      game_status = "scheduled",
      is_finished = FALSE,
      home_score = NA_real_,
      away_score = NA_real_
    )
  )

  out <- postgame_process_run(
    results_payload = payload,
    run_date = test_run_date,
    output_dir = td,
    keep_history = FALSE
  )
  expect_equal(out$status, "pending")
  expect_true(file.exists(file.path(td, "accuracy", "accuracy_summary_latest.csv")))
  summary_tbl <- utils::read.csv(file.path(td, "accuracy", "accuracy_summary_latest.csv"), stringsAsFactors = FALSE)
  expect_true("meta" %in% summary_tbl$scope)
})

test_that("postgame_process_run uses same-date stored projections when simulation rolls forward", {
  skip_if_not(exists("postgame_process_run", mode = "function"))
  skip_if_not(exists("postgame_write_projection_snapshots", mode = "function"))
  skip_if_not(exists("postgame_empty_player_projection", mode = "function"))
  skip_if_not(exists("postgame_empty_team_projection", mode = "function"))

  td <- tempfile("postgame_cross_date_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  run_date <- as.Date("2099-01-01")
  rolled_date <- as.Date("2099-01-02")

  stored_player <- postgame_empty_player_projection() %>%
    add_row(
      slate_date = run_date,
      game_id = "g1",
      game_key = "LAL@BOS",
      matchup = "LAL@BOS",
      home_team = "BOS",
      away_team = "LAL",
      player_id = "p1",
      player_name = "Alpha Player",
      player_name_canonical = "alpha player",
      team_abbrev = "BOS",
      opponent_abbrev = "LAL",
      stat_type = "points",
      line = 20.5,
      model_mean = 22,
      model_median = 22,
      model_sd = 5,
      model_p10 = 15,
      model_p90 = 29,
      model_prob_over_raw = 0.58,
      model_prob_over_cal = 0.57,
      model_prob_over_final = 0.56,
      market_prob_over = 0.51,
      market_prob_over_final = 0.51,
      market_odds_over = -110,
      market_odds_under = -110,
      bookmaker = "draftkings",
      blend_weight_market = 0.6,
      blend_weight_model = 0.4,
      projected_minutes = 34,
      injury_status = "Active",
      last_update_utc = sprintf("%sT18:00:00Z", format(run_date, "%Y-%m-%d")),
      is_stale = FALSE,
      timestamp_missing = FALSE,
      age_minutes = 3
    )
  stored_team <- postgame_empty_team_projection() %>%
    add_row(
      slate_date = run_date,
      game_id = "g1",
      game_key = "LAL@BOS",
      matchup = "LAL@BOS",
      home_team = "BOS",
      away_team = "LAL",
      team_abbrev = "BOS",
      opponent_abbrev = "LAL",
      side = "home",
      predicted_points_mean = 112,
      predicted_points_sd = 11,
      predicted_points_p10 = 100,
      predicted_points_p50 = 112,
      predicted_points_p90 = 124,
      predicted_total_mean = 222
    ) %>%
    add_row(
      slate_date = run_date,
      game_id = "g1",
      game_key = "LAL@BOS",
      matchup = "LAL@BOS",
      home_team = "BOS",
      away_team = "LAL",
      team_abbrev = "LAL",
      opponent_abbrev = "BOS",
      side = "away",
      predicted_points_mean = 108,
      predicted_points_sd = 10,
      predicted_points_p10 = 96,
      predicted_points_p50 = 108,
      predicted_points_p90 = 120,
      predicted_total_mean = 222
    )

  postgame_write_projection_snapshots(
    player_projection = stored_player,
    team_projection = stored_team,
    run_date = run_date,
    output_dir = td,
    keep_history = TRUE,
    history_retention = 5L
  )

  old_sched <- if (exists("safe_load_schedule", mode = "function")) get("safe_load_schedule", mode = "function") else NULL
  old_logs <- if (exists("safe_load_player_logs", mode = "function")) get("safe_load_player_logs", mode = "function") else NULL
  assign("safe_load_schedule", function(date, force_refresh = FALSE) {
    tibble::tibble(
      game_id = "g1",
      game_date = as.Date(date),
      home_team = "BOS",
      away_team = "LAL",
      game_status = "final",
      is_finished = TRUE,
      home_score = 110,
      away_score = 100
    )
  }, envir = .GlobalEnv)
  assign("safe_load_player_logs", function(start_date, end_date, force_refresh = FALSE) {
    tibble::tibble(
      game_date = run_date,
      game_id = "g1",
      player_id = "p1",
      player_name = "Alpha Player",
      team = "BOS",
      opponent = "LAL",
      minutes = 36,
      points = 24,
      rebounds = 8,
      assists = 6
    )
  }, envir = .GlobalEnv)
  on.exit({
    if (is.null(old_sched)) {
      if (exists("safe_load_schedule", envir = .GlobalEnv)) rm("safe_load_schedule", envir = .GlobalEnv)
    } else {
      assign("safe_load_schedule", old_sched, envir = .GlobalEnv)
    }
    if (is.null(old_logs)) {
      if (exists("safe_load_player_logs", envir = .GlobalEnv)) rm("safe_load_player_logs", envir = .GlobalEnv)
    } else {
      assign("safe_load_player_logs", old_logs, envir = .GlobalEnv)
    }
  }, add = TRUE)

  rolled_payload <- list(
    requested_date = run_date,
    schedule_date_used = rolled_date,
    results = list(
      g2 = list(
        game_id = "g2",
        home_team = "NYK",
        away_team = "MIA",
        prop_probs = tibble::tibble(
          player_id = "p2",
          player_name = "Rolled Player",
          team = "NYK",
          stat_type = "points",
          line = 21.5,
          prob_over = 0.55
        )
      )
    )
  )

  out <- postgame_process_run(
    results_payload = rolled_payload,
    run_date = run_date,
    output_dir = td,
    keep_history = FALSE,
    history_retention = 5L
  )
  expect_equal(out$status, "resolved")
  sm <- out$summary %>% dplyr::filter(scope == "player_overall")
  expect_equal(sm$resolved_rows[[1]], 1)

  detail <- utils::read.csv(file.path(td, "accuracy", "accuracy_latest.csv"), stringsAsFactors = FALSE)
  player_rows <- detail[detail$projection_domain == "player_prop", , drop = FALSE]
  expect_equal(nrow(player_rows), 1)
  expect_equal(player_rows$player_name[[1]], "Alpha Player")
})

test_that("always-on HTTP app exposes /accuracy endpoint", {
  skip_if_not(exists("nba_write_snapshot_files", mode = "function"))
  skip_if_not(exists("nba_build_http_app", mode = "function"))

  td <- tempfile("postgame_http_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  snap <- list(
    meta = list(
      generated_utc = sprintf("%sT18:00:00Z", format(test_run_date, "%Y-%m-%d")),
      publish_state = "A"
    ),
    recommendations = list(rows = tibble::tibble()),
    props = list(rows = tibble::tibble()),
    teams = list(rows = tibble::tibble(), domain_disabled = FALSE, message = ""),
    live = list(rows = tibble::tibble(), message = "No live games detected."),
    accuracy = list(
      status = "resolved",
      message = "All games final.",
      run_date = as.character(test_prev_date),
      low_accuracy = FALSE,
      summary = tibble::tibble(scope = "player_overall", rows = 10),
      team_summary = tibble::tibble(),
      player_summary = tibble::tibble(),
      worst_misses = tibble::tibble(),
      diagnostics = tibble::tibble()
    ),
    qa = list(ok = TRUE, checks = tibble::tibble(), failures = character())
  )
  nba_write_snapshot_files(snap, output_dir = td, keep_history = FALSE)

  app <- nba_build_http_app(output_dir = td, html_path = file.path(project_root, "reporting", "always_on_site.html"))
  res <- app$call(list(PATH_INFO = "/accuracy"))
  body <- rawToChar(res$body)
  expect_true(grepl("\"status\"\\s*:\\s*\"resolved\"", body))
  expect_true(grepl("player_overall", body, fixed = TRUE))
})

test_that("latest HTML report includes Overall Accuracy panel with stable postgame id", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))

  old_stats <- if (exists("build_statistics_panel_data", mode = "function")) {
    get("build_statistics_panel_data", mode = "function")
  } else {
    NULL
  }
  assign(
    "build_statistics_panel_data",
    function(results, run_date) {
      list(details = tibble::tibble(), summary = tibble::tibble(), by_stat = tibble::tibble(), kfold = tibble::tibble(), anova = tibble::tibble(), ttest = tibble::tibble())
    },
    envir = .GlobalEnv
  )
  on.exit({
    if (!is.null(old_stats)) {
      assign("build_statistics_panel_data", old_stats, envir = .GlobalEnv)
    } else if (exists("build_statistics_panel_data", envir = .GlobalEnv)) {
      rm("build_statistics_panel_data", envir = .GlobalEnv)
    }
  }, add = TRUE)

  td <- tempfile("postgame_html_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  prop_probs <- data.frame(
    game_id = "g1",
    player_id = "p1",
    player_name = "Alpha Player",
    team = "BOS",
    stat_type = "points",
    line = 20.5,
    odds_over = -110,
    odds_under = -110,
    prob_over = 0.55,
    prob_over_cal = 0.55,
    market_prob_over = 0.50,
    blended_prob_over = 0.54,
    ev_over = 0.03,
    stake_units_over = NA_real_,
    stake_usd_over = NA_real_,
    prob_under = 0.45,
    market_prob_under = 0.50,
    blended_prob_under = 0.46,
    ev_under = -0.03,
    stake_units_under = NA_real_,
    stake_usd_under = NA_real_,
    bookmaker = "draftkings",
    last_update_utc = sprintf("%sT19:00:00Z", format(test_run_date, "%Y-%m-%d")),
    is_stale = FALSE,
    stringsAsFactors = FALSE
  )
  results <- list(
    results = list(g1 = list(game_id = "g1", home_team = "BOS", away_team = "LAL", prop_probs = prop_probs)),
    team_market_table = tibble::tibble(),
    prop_excluded_rows = tibble::tibble(),
    prop_freshness = list(min = 2, median = 2, max = 2),
    postgame_accuracy = list(
      status = "resolved",
      message = "All games final.",
      run_date = as.character(test_prev_date),
      low_accuracy = FALSE,
      summary = tibble::tibble(scope = "player_overall", rows = 5, resolved_rows = 5, mae = 2.1, rmse = 2.8, coverage_p10_p90 = 0.8, brier_over = 0.2, logloss_over = 0.62, low_accuracy_flag = FALSE),
      diagnostics = tibble::tibble(category = "calibration", metric = "brier_over", value = 0.2, threshold = 0.27, severity = "info", finding = "ok", remediation = "none"),
      worst_misses = tibble::tibble(game_key = "LAL@BOS", player_name = "Alpha Player", team_abbrev = "BOS", stat_type = "points", line = 20.5, model_mean = 22, actual_value_resolved = 25, prediction_error = 3, abs_error = 3, match_reason = "date_team_player")
    )
  )

  out_path <- file.path(td, "nba_latest.html")
  suppressMessages(suppressWarnings(render_nba_latest_html(results, run_date = test_run_date, output_path = out_path)))
  html <- paste(readLines(out_path, warn = FALSE), collapse = "\n")
  expect_true(grepl("Overall Accuracy", html, fixed = TRUE))
  expect_true(grepl("data-panel=\"postgame-accuracy\"", html, fixed = TRUE))
  expect_true(grepl("postgame-summary-table", html, fixed = TRUE))
})
