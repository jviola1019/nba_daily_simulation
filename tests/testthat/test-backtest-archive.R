context("Backtest archive builder")

library(testthat)

if (!exists("build_backtest_csv_from_snapshots", mode = "function")) {
  root <- if (exists("project_root", inherits = TRUE)) {
    get("project_root", inherits = TRUE)
  } else {
    normalizePath(file.path(dirname(getwd()), ".."), winslash = "/")
  }
  src <- file.path(root, "R", "backtest_archive.R")
  if (file.exists(src)) {
    tryCatch(source(src), error = function(e) NULL)
  }
}

test_that("build_backtest_csv_from_snapshots writes resolved walk_forward CSV", {
  skip_if_not(exists("build_backtest_csv_from_snapshots", mode = "function"))
  anchor_date <- as.Date(if (exists("TEST_PREV_DATE", inherits = TRUE)) {
    get("TEST_PREV_DATE", inherits = TRUE)
  } else {
    Sys.Date() - 2
  })
  anchor_year <- as.integer(format(anchor_date, "%Y"))

  old_safe_logs <- if (exists("safe_load_player_logs", inherits = TRUE)) {
    get("safe_load_player_logs", envir = .GlobalEnv)
  } else NULL
  old_wd <- getwd()

  td <- tempfile("bt_archive_")
  td_snap <- file.path(td, "snapshots")
  td_out <- file.path(td, "results")
  dir.create(td_snap, recursive = TRUE, showWarnings = FALSE)
  dir.create(td_out, recursive = TRUE, showWarnings = FALSE)

  on.exit({
    if (is.null(old_safe_logs)) {
      if (exists("safe_load_player_logs", envir = .GlobalEnv, inherits = FALSE)) {
        rm("safe_load_player_logs", envir = .GlobalEnv)
      }
    } else {
      assign("safe_load_player_logs", old_safe_logs, envir = .GlobalEnv)
    }
    setwd(old_wd)
    if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  setwd(td)

  snap <- list(
    list(
      summaries = tibble::tibble(),
      prop_probs = tibble::tibble(
        event_id = "gid_1",
        player_id = "p_1",
        player_name = "Test Player",
        stat = "points",
        line = 20.5,
        over_odds = -110,
        under_odds = -110,
        prob_over = 0.56,
        prob_over_cal = 0.57,
        blended_prob_over = 0.55,
        market_prob_over = 0.50,
        n_games = 12,
        sportsbook = "draftkings",
        source = "csv"
      ),
      sim_list = list(),
      game_id = "gid_1",
      home_team = "BOS",
      away_team = "LAL"
    )
  )
  saveRDS(snap, file.path(td_snap, sprintf("simulation_results_%s.rds", format(anchor_date, "%Y-%m-%d"))))

  assign("safe_load_player_logs", function(start_date, end_date, force_refresh = FALSE) {
    tibble::tibble(
      game_id = "gid_1",
      game_date = anchor_date,
      season = anchor_year,
      player_id = "p_1",
      player_name = "Test Player",
      team = "BOS",
      opponent = "LAL",
      is_home = TRUE,
      starter = TRUE,
      minutes = 34,
      points = 25,
      rebounds = 6,
      assists = 5,
      steals = 1,
      blocks = 0,
      turnovers = 2,
      fg_made = 8,
      fg_attempted = 16,
      ft_made = 5,
      fg3_made = 2
    )
  }, envir = .GlobalEnv)

  meta <- build_backtest_csv_from_snapshots(
    snapshot_dir = td_snap,
    out_dir = td_out,
    start_date = anchor_date,
    end_date = anchor_date,
    min_rows = 1L
  )

  expect_true(file.exists(meta$file))
  expect_equal(meta$rows, 1)
  expect_equal(meta$resolved_rows, 1)

  out <- utils::read.csv(meta$file, stringsAsFactors = FALSE)
  expect_true("actual_over" %in% names(out))
  expect_true("resolution_method" %in% names(out))
  expect_true("n_games" %in% names(out))
  expect_equal(as.integer(out$actual_over[[1]]), 1L)
  expect_equal(as.integer(out$n_games[[1]]), 12L)
})

test_that("build_backtest_csv_from_snapshots resolves team market rows from snapshot team_market_probs", {
  skip_if_not(exists("build_backtest_csv_from_snapshots", mode = "function"))
  anchor_date <- as.Date("2026-02-21")
  anchor_year <- as.integer(format(anchor_date, "%Y"))

  old_safe_logs <- if (exists("safe_load_player_logs", inherits = TRUE)) {
    get("safe_load_player_logs", envir = .GlobalEnv)
  } else NULL
  old_wd <- getwd()

  td <- tempfile("bt_team_archive_")
  td_snap <- file.path(td, "snapshots")
  td_out <- file.path(td, "results")
  dir.create(td_snap, recursive = TRUE, showWarnings = FALSE)
  dir.create(td_out, recursive = TRUE, showWarnings = FALSE)

  on.exit({
    if (is.null(old_safe_logs)) {
      if (exists("safe_load_player_logs", envir = .GlobalEnv, inherits = FALSE)) {
        rm("safe_load_player_logs", envir = .GlobalEnv)
      }
    } else {
      assign("safe_load_player_logs", old_safe_logs, envir = .GlobalEnv)
    }
    setwd(old_wd)
    if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  setwd(td)

  team_probs <- tibble::tibble(
    event_id = rep("gid_team_1", 8),
    game_id = rep("gid_team_1", 8),
    home_team = rep("BOS", 8),
    away_team = rep("LAL", 8),
    market_type = c("h2h", "h2h", "spreads", "spreads", "totals", "totals", "team_totals", "team_totals"),
    side = c("home", "away", "home", "away", "over", "under", "home_over", "away_under"),
    line = c(NA_real_, NA_real_, -5.5, 5.5, 205.5, 205.5, 107.5, 101.5),
    odds = c(-140, 120, -110, -110, -110, -110, -110, -110),
    raw_model_prob = c(0.60, 0.40, 0.58, 0.42, 0.57, 0.43, 0.62, 0.55),
    model_prob = c(0.60, 0.40, 0.58, 0.42, 0.57, 0.43, 0.62, 0.55),
    blended_prob = c(0.58, 0.42, 0.56, 0.44, 0.55, 0.45, 0.60, 0.53),
    market_prob = c(0.57, 0.43, 0.52, 0.48, 0.51, 0.49, 0.50, 0.50),
    ev = c(0.01, -0.01, 0.02, -0.02, 0.01, -0.01, 0.04, 0.02),
    edge = c(0.01, -0.01, 0.04, -0.04, 0.04, -0.04, 0.10, 0.03),
    stake = c(NA, NA, NA, NA, NA, NA, 0.01, 0.01),
    stake_units = c(NA, NA, NA, NA, NA, NA, 1.0, 1.0),
    stake_usd = c(NA, NA, NA, NA, NA, NA, 25, 25),
    bookmaker = rep("DraftKings", 8),
    last_update_utc = rep("2026-02-21T18:08:39Z", 8),
    source = rep("espn_scoreboard_odds", 8),
    is_stale = rep(FALSE, 8)
  )

  snap <- list(
    list(
      summaries = tibble::tibble(),
      prop_probs = tibble::tibble(),
      sim_list = list(),
      team_market_probs = team_probs,
      game_id = "gid_team_1",
      home_team = "BOS",
      away_team = "LAL",
      commence_time_utc = "2026-02-21T23:00:00Z"
    )
  )
  saveRDS(snap, file.path(td_snap, sprintf("simulation_results_%s.rds", format(anchor_date, "%Y-%m-%d"))))

  assign("safe_load_player_logs", function(start_date, end_date, force_refresh = FALSE) {
    tibble::tibble(
      game_id = c("gid_team_1", "gid_team_1"),
      game_date = c(anchor_date, anchor_date),
      season = c(anchor_year, anchor_year),
      player_id = c("home_1", "away_1"),
      player_name = c("Home Scorer", "Away Scorer"),
      team = c("BOS", "LAL"),
      opponent = c("LAL", "BOS"),
      is_home = c(TRUE, FALSE),
      starter = c(TRUE, TRUE),
      minutes = c(36, 36),
      points = c(110, 100),
      rebounds = c(10, 8),
      assists = c(8, 7),
      steals = c(1, 1),
      blocks = c(1, 0),
      turnovers = c(2, 2),
      fg_made = c(40, 38),
      fg_attempted = c(80, 78),
      ft_made = c(20, 16),
      fg3_made = c(10, 8)
    )
  }, envir = .GlobalEnv)

  meta <- build_backtest_csv_from_snapshots(
    snapshot_dir = td_snap,
    out_dir = td_out,
    start_date = anchor_date,
    end_date = anchor_date,
    min_rows = 1L
  )

  expect_true(file.exists(meta$file))
  out <- utils::read.csv(meta$file, stringsAsFactors = FALSE)
  tm <- dplyr::as_tibble(out) %>% dplyr::filter(projection_domain == "team_markets")
  expect_equal(nrow(tm), 8L)
  expect_equal(sum(!is.na(tm$actual_over)), 8L)

  expect_equal(as.integer(tm$actual_over[tm$market_type == "h2h" & tm$side == "home"][[1]]), 1L)
  expect_equal(as.integer(tm$actual_over[tm$market_type == "h2h" & tm$side == "away"][[1]]), 0L)
  expect_equal(as.integer(tm$actual_over[tm$market_type == "spreads" & tm$side == "home"][[1]]), 1L)
  expect_equal(as.integer(tm$actual_over[tm$market_type == "spreads" & tm$side == "away"][[1]]), 0L)
  expect_equal(as.integer(tm$actual_over[tm$market_type == "totals" & tm$side == "over"][[1]]), 1L)
  expect_equal(as.integer(tm$actual_over[tm$market_type == "totals" & tm$side == "under"][[1]]), 0L)
  expect_equal(as.integer(tm$actual_over[tm$market_type == "team_totals" & tm$side == "home_over"][[1]]), 1L)
  expect_equal(as.integer(tm$actual_over[tm$market_type == "team_totals" & tm$side == "away_under"][[1]]), 1L)
  expect_true(all(!is.na(tm$odds)))
  expect_true("team_model_prob_preblend" %in% names(tm))
  expect_true(all(is.na(tm$prob_over_recal)))
  expect_equal(
    suppressWarnings(as.numeric(tm$team_model_prob_preblend)),
    suppressWarnings(as.numeric(tm$prob_over_cal)),
    tolerance = 1e-12
  )
})

test_that("backtest resolver matches by game_id, date-team-player, rollover, and blocks wrong-team joins", {
  skip_if_not(exists(".bt_resolve_actuals", mode = "function"))

  make_bt_row <- function(game_date,
                          game_id,
                          event_id = game_id,
                          home_team,
                          away_team,
                          player_id = NA_character_,
                          player_name,
                          team = NA_character_,
                          stat = "points",
                          line = 20.5,
                          commence_time_utc = NA_character_,
                          market_key = NA_character_) {
    tibble::tibble(
      game_date = as.Date(game_date),
      game_id = as.character(game_id),
      event_id = as.character(event_id),
      home_team = as.character(home_team),
      away_team = as.character(away_team),
      player_id = as.character(player_id),
      player_name = as.character(player_name),
      team = as.character(team),
      stat = tolower(as.character(stat)),
      line = as.numeric(line),
      over_odds = -110,
      under_odds = -110,
      prob_over = 0.55,
      prob_over_cal = 0.55,
      blended_prob_over = 0.55,
      prob_over_recal = NA_real_,
      market_prob_over = 0.50,
      bookmaker = "draftkings",
      commence_time_utc = as.character(commence_time_utc),
      line_timestamp_utc = NA_character_,
      market_key = as.character(market_key %||% paste(game_id, player_name, stat, line, sep = "|")),
      source = "unit_test",
      snapshot_file = "simulation_results_2026-01-01.rds"
    )
  }

  bt <- dplyr::bind_rows(
    make_bt_row(
      game_date = "2026-01-10",
      game_id = "gid_exact",
      home_team = "BOS",
      away_team = "LAL",
      player_id = "p_exact",
      player_name = "Exact Match",
      team = "BOS",
      market_key = "k_exact"
    ),
    make_bt_row(
      game_date = "2026-01-11",
      game_id = "gid_missing",
      home_team = "BKN",
      away_team = "MIA",
      player_name = "Nicolas Claxton Jr.",
      team = "BKN",
      market_key = "k_name_norm"
    ),
    make_bt_row(
      game_date = "2026-01-12",
      game_id = "gid_prev_day",
      home_team = "DEN",
      away_team = "LAL",
      player_name = "Rollover Player",
      team = "DEN",
      commence_time_utc = "2026-01-13 05:00:00",
      market_key = "k_rollover"
    ),
    make_bt_row(
      game_date = "2026-01-14",
      game_id = "gid_no_match",
      home_team = "BOS",
      away_team = "LAL",
      player_name = "Shared Name",
      team = "BOS",
      market_key = "k_negative"
    ),
    make_bt_row(
      game_date = "2026-01-15",
      game_id = "gid_dnp",
      home_team = "PHX",
      away_team = "UTA",
      player_name = "DNP Player",
      team = "PHX",
      market_key = "k_dnp"
    )
  )

  logs <- tibble::tibble(
    game_id = c("gid_exact", "gid_team_norm", "gid_rollover", "gid_other", "gid_dnp"),
    game_date = as.Date(c("2026-01-10", "2026-01-11", "2026-01-13", "2026-01-14", "2026-01-15")),
    player_id = c("p_exact", NA_character_, NA_character_, NA_character_, NA_character_),
    player_name = c("Exact Match", "Nic Claxton", "Rollover Player", "Shared Name", "DNP Player"),
    team = c("BOS", "BKN", "DEN", "CHI", "PHX"),
    opponent = c("LAL", "MIA", "LAL", "NYK", "UTA"),
    minutes = c(32, 31, 34, 28, 0),
    points = c(24, 22, 19, 27, NA_real_),
    rebounds = c(6, 9, 5, 5, NA_real_),
    assists = c(7, 3, 4, 4, NA_real_)
  )

  out <- .bt_resolve_actuals(bt, logs)

  exact <- out[out$market_key == "k_exact", , drop = FALSE]
  expect_equal(exact$match_reason[[1]], "game_id")
  expect_equal(as.numeric(exact$actual_value[[1]]), 24)

  norm_join <- out[out$market_key == "k_name_norm", , drop = FALSE]
  expect_equal(norm_join$match_reason[[1]], "date_team_player")
  expect_equal(as.numeric(norm_join$actual_value[[1]]), 22)

  roll <- out[out$market_key == "k_rollover", , drop = FALSE]
  expect_equal(roll$match_reason[[1]], "rollover_date_team_player")
  expect_equal(as.Date(roll$resolved_game_date[[1]]), as.Date("2026-01-13"))

  neg <- out[out$market_key == "k_negative", , drop = FALSE]
  expect_true(is.na(neg$actual_value[[1]]))
  expect_true(is.na(neg$match_reason[[1]]))

  dnp <- out[out$market_key == "k_dnp", , drop = FALSE]
  expect_true(is.na(dnp$actual_value[[1]]))
  expect_true(is.na(dnp$match_reason[[1]]))
})

test_that("backtest resolver rejects stale game_id pointing at wrong-night game (back-to-back)", {
  skip_if_not(exists(".bt_resolve_actuals", mode = "function"))

  ## Scenario: OKC plays Jan 4 and Jan 5. The prop scrape for the Jan 5
  ## game cached game_id="b2b_jan04" (the prior night). The resolver
  ## must NOT trust the stale id; it must fall through to
  ## date_team_player and pick the Jan 5 stats.
  bt <- tibble::tibble(
    game_date = as.Date("2026-01-05"),
    game_id = "b2b_jan04",
    event_id = "b2b_jan04",
    home_team = "OKC",
    away_team = "DAL",
    player_id = "p_aw",
    player_name = "Aaron Wiggins",
    team = "OKC",
    stat = "points",
    line = 8.5,
    over_odds = -110, under_odds = -110,
    prob_over = 0.55, prob_over_cal = 0.55,
    blended_prob_over = 0.55, prob_over_recal = NA_real_,
    market_prob_over = 0.50,
    bookmaker = "draftkings",
    commence_time_utc = NA_character_,
    line_timestamp_utc = NA_character_,
    market_key = "k_b2b",
    source = "unit_test",
    snapshot_file = "simulation_results_2026-01-05.rds"
  )

  logs <- tibble::tibble(
    game_id = c("b2b_jan04", "b2b_jan05"),
    game_date = as.Date(c("2026-01-04", "2026-01-05")),
    player_id = c("p_aw", "p_aw"),
    player_name = c("Aaron Wiggins", "Aaron Wiggins"),
    team = c("OKC", "OKC"),
    opponent = c("LAL", "DAL"),
    minutes = c(19, 25),
    points = c(5, 11),
    rebounds = c(4, 2),
    assists = c(0, 0)
  )

  out <- .bt_resolve_actuals(bt, logs)

  expect_equal(out$match_reason[[1]], "date_team_player")
  expect_equal(as.numeric(out$actual_value[[1]]), 11)
  expect_equal(as.Date(out$resolved_game_date[[1]]), as.Date("2026-01-05"))
  expect_true(grepl("id_date_skew", out$match_mismatch_flags[[1]] %||% ""))
})

test_that("snapshot rebuild over a synthetic 45-day cache yields >=30 resolved span days", {
  skip_if_not(exists("build_backtest_csv_from_snapshots", mode = "function"))

  old_safe_logs <- if (exists("safe_load_player_logs", inherits = TRUE)) {
    get("safe_load_player_logs", envir = .GlobalEnv)
  } else NULL
  old_wd <- getwd()

  td <- tempfile("bt_span_")
  td_snap <- file.path(td, "snapshots")
  td_out <- file.path(td, "results")
  dir.create(td_snap, recursive = TRUE, showWarnings = FALSE)
  dir.create(td_out, recursive = TRUE, showWarnings = FALSE)

  on.exit({
    if (is.null(old_safe_logs)) {
      if (exists("safe_load_player_logs", envir = .GlobalEnv, inherits = FALSE)) {
        rm("safe_load_player_logs", envir = .GlobalEnv)
      }
    } else {
      assign("safe_load_player_logs", old_safe_logs, envir = .GlobalEnv)
    }
    setwd(old_wd)
    if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  setwd(td)

  days <- seq.Date(as.Date("2026-01-01"), as.Date("2026-02-14"), by = "day")
  for (d in days) {
    d_date <- as.Date(d, origin = "1970-01-01")
    gid <- paste0("gid_", format(d_date, "%Y%m%d"))
    snap <- list(
      list(
        summaries = tibble::tibble(),
        prop_probs = tibble::tibble(
          event_id = gid,
          game_id = gid,
          player_id = "p_span",
          player_name = "Span Player",
          team = "BOS",
          home_team = "BOS",
          away_team = "LAL",
          stat = "points",
          line = 20.5,
          over_odds = -110,
          under_odds = -110,
          prob_over = 0.56,
          prob_over_cal = 0.56,
          blended_prob_over = 0.56,
          market_prob_over = 0.50,
          sportsbook = "draftkings",
          source = "synthetic_cache"
        ),
        sim_list = list(),
        game_id = gid,
        home_team = "BOS",
        away_team = "LAL"
      )
    )
    saveRDS(snap, file.path(td_snap, sprintf("simulation_results_%s.rds", d_date)))
  }

  assign("safe_load_player_logs", function(start_date, end_date, force_refresh = FALSE) {
    seq_days <- seq.Date(as.Date(start_date), as.Date(end_date), by = "day")
    tibble::tibble(
      game_id = paste0("gid_", format(seq_days, "%Y%m%d")),
      game_date = seq_days,
      season = 2026L,
      player_id = "p_span",
      player_name = "Span Player",
      team = "BOS",
      opponent = "LAL",
      is_home = TRUE,
      starter = TRUE,
      minutes = 31,
      points = 23,
      rebounds = 6,
      assists = 5,
      steals = 1,
      blocks = 0,
      turnovers = 2,
      fg_made = 8,
      fg_attempted = 16,
      ft_made = 5,
      fg3_made = 2
    )
  }, envir = .GlobalEnv)

  meta <- build_backtest_csv_from_snapshots(
    snapshot_dir = td_snap,
    out_dir = td_out,
    start_date = min(days),
    end_date = max(days),
    min_rows = 1L
  )

  expect_true(file.exists(meta$file))
  expect_gte(as.integer(meta$resolved_non_push %||% meta$resolved_rows %||% 0L), 30L)
  expect_gte(as.integer(meta$resolved_span_days %||% 0L), 30L)
})
