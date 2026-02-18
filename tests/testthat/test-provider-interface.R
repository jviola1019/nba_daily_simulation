context("Provider interface retries and diagnostics")

library(testthat)

if (!exists("register_nba_provider", mode = "function")) {
  root <- if (exists("project_root", inherits = TRUE)) {
    get("project_root", inherits = TRUE)
  } else {
    normalizePath(file.path(dirname(getwd()), ".."), winslash = "/")
  }
  iface <- file.path(root, "R", "providers", "provider_interface.R")
  if (file.exists(iface)) {
    tryCatch(source(iface), error = function(e) NULL)
  }
}

test_that("provider_fetch_player_logs retries preferred providers until rows are found", {
  skip_if_not(exists("register_nba_provider", mode = "function"))
  skip_if_not(exists("provider_fetch_player_logs", mode = "function"))

  register_nba_provider(
    name = "test_empty_logs_provider",
    fetch_player_logs = function(start_date, end_date, ...) tibble::tibble(),
    fetch_schedule = function(date, ...) tibble::tibble(),
    is_available = function() TRUE,
    description = "test empty logs provider"
  )

  register_nba_provider(
    name = "test_good_logs_provider",
    fetch_player_logs = function(start_date, end_date, ...) {
      tibble::tibble(
        game_id = "g1",
        game_date = as.Date(start_date),
        season = 2026L,
        player_id = "p1",
        player_name = "Test Player",
        team = "BOS",
        opponent = "LAL",
        is_home = TRUE,
        starter = TRUE,
        minutes = 31,
        points = 22,
        rebounds = 7,
        assists = 5,
        steals = 1,
        blocks = 0,
        turnovers = 2,
        fg_made = 8,
        fg_attempted = 16,
        ft_made = 4,
        fg3_made = 2
      )
    },
    fetch_schedule = function(date, ...) tibble::tibble(),
    is_available = function() TRUE,
    description = "test good logs provider"
  )

  out <- provider_fetch_player_logs(
    start_date = as.Date("2026-02-01"),
    end_date = as.Date("2026-02-02"),
    preferred = c("test_empty_logs_provider", "test_good_logs_provider")
  )

  expect_equal(out$provider, "test_good_logs_provider")
  expect_true(is.data.frame(out$data))
  expect_equal(nrow(out$data), 1)
  expect_true(is.data.frame(out$attempts))
  expect_true(any(out$attempts$provider == "test_empty_logs_provider" & out$attempts$status == "empty"))
  expect_true(any(out$attempts$provider == "test_good_logs_provider" & out$attempts$status == "ok"))
})

test_that("provider_fetch_schedule retries providers until a schedule is returned", {
  skip_if_not(exists("register_nba_provider", mode = "function"))
  skip_if_not(exists("provider_fetch_schedule", mode = "function"))

  register_nba_provider(
    name = "test_empty_schedule_provider",
    fetch_player_logs = function(start_date, end_date, ...) tibble::tibble(),
    fetch_schedule = function(date, ...) tibble::tibble(),
    is_available = function() TRUE,
    description = "test empty schedule provider"
  )

  register_nba_provider(
    name = "test_good_schedule_provider",
    fetch_player_logs = function(start_date, end_date, ...) tibble::tibble(),
    fetch_schedule = function(date, ...) {
      tibble::tibble(
        game_id = "g_sched_1",
        game_date = as.Date(date),
        home_team = "BOS",
        away_team = "LAL"
      )
    },
    is_available = function() TRUE,
    description = "test good schedule provider"
  )

  out <- provider_fetch_schedule(
    date = as.Date("2026-02-19"),
    preferred = c("test_empty_schedule_provider", "test_good_schedule_provider")
  )

  expect_equal(out$provider, "test_good_schedule_provider")
  expect_true(is.data.frame(out$data))
  expect_equal(nrow(out$data), 1)
  expect_true(is.data.frame(out$attempts))
  expect_true(any(out$attempts$provider == "test_empty_schedule_provider" & out$attempts$status == "empty"))
  expect_true(any(out$attempts$provider == "test_good_schedule_provider" & out$attempts$status == "ok"))
})

test_that("cache provider loads backfilled date-keyed schedule files", {
  skip_if_not(exists("provider_fetch_schedule", mode = "function"))

  old_wd <- getwd()
  old_cache_dir <- if (exists("NBA_CACHE_DIR", inherits = TRUE)) get("NBA_CACHE_DIR", envir = .GlobalEnv) else NULL
  td <- tempfile("provider_cache_sched_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit({
    setwd(old_wd)
    if (is.null(old_cache_dir)) {
      if (exists("NBA_CACHE_DIR", envir = .GlobalEnv, inherits = FALSE)) rm("NBA_CACHE_DIR", envir = .GlobalEnv)
    } else {
      assign("NBA_CACHE_DIR", old_cache_dir, envir = .GlobalEnv)
    }
  }, add = TRUE)
  setwd(td)
  assign("NBA_CACHE_DIR", file.path(td, "data", "cache"), envir = .GlobalEnv)

  dir.create(file.path("data", "cache", "backfill"), recursive = TRUE, showWarnings = FALSE)
  sched <- tibble::tibble(
    game_id = "g_backfill_1",
    game_date = as.Date("2026-01-15"),
    home_team = "BOS",
    away_team = "LAL"
  )
  saveRDS(sched, file.path("data", "cache", "backfill", "schedule_2026-01-15.rds"))

  out <- provider_fetch_schedule(
    date = as.Date("2026-01-15"),
    preferred = c("cache")
  )

  expect_equal(out$provider, "cache")
  expect_true(is.data.frame(out$data))
  expect_equal(nrow(out$data), 1)
  expect_true(any(out$data$game_id == "g_backfill_1"))
  expect_true(any(out$attempts$provider == "cache" & out$attempts$status == "ok"))
})

test_that("cache provider loads ESPN date-keyed player logs when season cache is missing", {
  skip_if_not(exists("provider_fetch_player_logs", mode = "function"))

  old_wd <- getwd()
  old_cache_dir <- if (exists("NBA_CACHE_DIR", inherits = TRUE)) get("NBA_CACHE_DIR", envir = .GlobalEnv) else NULL
  td <- tempfile("provider_cache_espn_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit({
    setwd(old_wd)
    if (is.null(old_cache_dir)) {
      if (exists("NBA_CACHE_DIR", envir = .GlobalEnv, inherits = FALSE)) rm("NBA_CACHE_DIR", envir = .GlobalEnv)
    } else {
      assign("NBA_CACHE_DIR", old_cache_dir, envir = .GlobalEnv)
    }
  }, add = TRUE)
  setwd(td)
  assign("NBA_CACHE_DIR", file.path(td, "data", "cache"), envir = .GlobalEnv)

  dir.create(file.path("data", "cache", "espn_logs"), recursive = TRUE, showWarnings = FALSE)
  logs <- tibble::tibble(
    game_id = "g_espn_1",
    game_date = as.Date("2026-01-15"),
    season = 2026L,
    player_id = "p_espn_1",
    player_name = "ESPN Cache Player",
    team = "BOS",
    opponent = "LAL",
    is_home = TRUE,
    starter = TRUE,
    minutes = 30,
    points = 21,
    rebounds = 7,
    assists = 6,
    steals = 1,
    blocks = 0,
    turnovers = 2,
    fg_made = 8,
    fg_attempted = 16,
    ft_made = 3,
    fg3_made = 2
  )
  saveRDS(logs, file.path("data", "cache", "espn_logs", "player_logs_2026-01-15.rds"))

  out <- provider_fetch_player_logs(
    start_date = as.Date("2026-01-15"),
    end_date = as.Date("2026-01-15"),
    preferred = c("cache")
  )

  expect_equal(out$provider, "cache")
  expect_true(is.data.frame(out$data))
  expect_equal(nrow(out$data), 1)
  expect_equal(as.character(out$data$player_name[[1]]), "ESPN Cache Player")
  expect_true(any(out$attempts$provider == "cache" & out$attempts$status == "ok"))
})

test_that("nba_official schedule falls back to ESPN events when official scoreboard helper is unavailable", {
  skip_if_not(exists(".nba_official_fetch_schedule", mode = "function"))
  skip_if_not(exists(".espn_scoreboard_events", mode = "function"))

  old_nba_scores <- if (exists("nba_list_scores_official", inherits = TRUE)) {
    get("nba_list_scores_official", envir = .GlobalEnv)
  } else NULL
  old_espn_events <- get(".espn_scoreboard_events", envir = .GlobalEnv)

  on.exit({
    if (is.null(old_nba_scores)) {
      if (exists("nba_list_scores_official", envir = .GlobalEnv, inherits = FALSE)) {
        rm("nba_list_scores_official", envir = .GlobalEnv)
      }
    } else {
      assign("nba_list_scores_official", old_nba_scores, envir = .GlobalEnv)
    }
    assign(".espn_scoreboard_events", old_espn_events, envir = .GlobalEnv)
  }, add = TRUE)

  assign(".espn_scoreboard_events", function(date) {
    tibble::tibble(
      event_id = "espn_evt_1",
      game_date = as.Date(date),
      home_team = "BOS",
      away_team = "LAL"
    )
  }, envir = .GlobalEnv)
  if (exists("nba_list_scores_official", envir = .GlobalEnv, inherits = FALSE)) {
    rm("nba_list_scores_official", envir = .GlobalEnv)
  }

  ref_date <- if (exists("TEST_RUN_DATE", inherits = TRUE)) {
    as.Date(get("TEST_RUN_DATE", inherits = TRUE))
  } else {
    as.Date(Sys.Date() - 1)
  }
  out <- .nba_official_fetch_schedule(ref_date)
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$game_id[[1]]), "espn_evt_1")
})

test_that("nba_official ESPN log cache respects NBA_CACHE_DIR sandbox", {
  skip_if_not(exists(".espn_fetch_player_logs", mode = "function"))

  old_wd <- getwd()
  td <- tempfile("nba_cache_sandbox_")
  cache_root <- file.path(td, "sandbox_cache")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  dir.create(cache_root, recursive = TRUE, showWarnings = FALSE)
  setwd(td)

  old_cache_dir <- if (exists("NBA_CACHE_DIR", inherits = TRUE)) get("NBA_CACHE_DIR", envir = .GlobalEnv) else NULL
  old_events <- if (exists(".espn_scoreboard_events", mode = "function")) get(".espn_scoreboard_events", envir = .GlobalEnv) else NULL
  on.exit({
    setwd(old_wd)
    if (is.null(old_cache_dir)) {
      if (exists("NBA_CACHE_DIR", envir = .GlobalEnv, inherits = FALSE)) rm("NBA_CACHE_DIR", envir = .GlobalEnv)
    } else {
      assign("NBA_CACHE_DIR", old_cache_dir, envir = .GlobalEnv)
    }
    if (!is.null(old_events)) assign(".espn_scoreboard_events", old_events, envir = .GlobalEnv)
    if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)

  assign("NBA_CACHE_DIR", cache_root, envir = .GlobalEnv)
  assign(".espn_scoreboard_events", function(date) tibble::tibble(), envir = .GlobalEnv)

  d <- as.Date(if (exists("TEST_PREV_DATE", inherits = TRUE)) get("TEST_PREV_DATE", inherits = TRUE) else Sys.Date() - 2)
  out <- .espn_fetch_player_logs(start_date = d, end_date = d, max_days = 7L)

  expected_file <- file.path(cache_root, "espn_logs", sprintf("player_logs_%s.rds", format(d, "%Y-%m-%d")))
  leaked_file <- file.path("data", "cache", "espn_logs", sprintf("player_logs_%s.rds", format(d, "%Y-%m-%d")))

  expect_true(is.data.frame(out) || is.null(out))
  expect_true(file.exists(expected_file))
  expect_false(file.exists(leaked_file))
})
