## =============================================================================
## hoopR Provider
## =============================================================================
## Adapter that pulls historical player box logs and schedules from hoopR.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(lubridate)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

## Alias to shared implementation in provider_interface.R (Sprint 24)
.hoopr_season_from_date <- if (exists(".provider_season_from_date", mode = "function")) {
  .provider_season_from_date
} else {
  function(date) { date <- as.Date(date); if (month(date) >= 10) year(date) + 1L else year(date) }
}

.hoopr_fetch_player_logs <- function(start_date, end_date, ...) {
  if (!requireNamespace("hoopR", quietly = TRUE)) {
    stop("hoopR is not installed")
  }

  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  seasons <- seq(.hoopr_season_from_date(start_date), .hoopr_season_from_date(end_date))

  ## hoopR downloads from sportsdataverse CDN — set a global httr timeout so a
  ## slow CDN on a fresh container (Railway cold start) can't hang indefinitely.
  hoopr_timeout_sec <- suppressWarnings(as.integer(
    Sys.getenv("HOOPR_FETCH_TIMEOUT_SEC", unset = "120")
  ))
  if (is.na(hoopr_timeout_sec) || hoopr_timeout_sec < 1L) hoopr_timeout_sec <- 120L
  old_cfg <- httr::config()
  httr::set_config(httr::timeout(hoopr_timeout_sec), override = FALSE)
  on.exit(httr::reset_config(), add = TRUE)

  logs <- lapply(seasons, function(s) {
    raw <- hoopR::load_nba_player_box(seasons = s)
    if (is.null(raw) || nrow(raw) == 0) return(NULL)
    opp_col <- if ("opponent_abbreviation" %in% names(raw)) {
      raw$opponent_abbreviation
    } else if ("opponent" %in% names(raw)) {
      raw$opponent
    } else {
      rep(NA_character_, nrow(raw))
    }
    tibble(
      game_id = as.character(raw$game_id),
      game_date = as.Date(raw$game_date),
      season = as.integer(raw$season),
      player_id = as.character(raw$athlete_id),
      player_name = as.character(raw$athlete_display_name),
      team = as.character(raw$team_abbreviation),
      opponent = as.character(opp_col),
      is_home = as.logical(raw$home_away == "home"),
      starter = as.logical(raw$starter),
      minutes = suppressWarnings(as.numeric(raw$minutes)),
      points = suppressWarnings(as.numeric(raw$points)),
      rebounds = suppressWarnings(as.numeric(raw$rebounds)),
      assists = suppressWarnings(as.numeric(raw$assists)),
      steals = suppressWarnings(as.numeric(raw$steals)),
      blocks = suppressWarnings(as.numeric(raw$blocks)),
      turnovers = suppressWarnings(as.numeric(raw$turnovers)),
      fg_made = suppressWarnings(as.numeric(raw$field_goals_made)),
      fg_attempted = suppressWarnings(as.numeric(raw$field_goals_attempted)),
      ft_made = suppressWarnings(as.numeric(raw$free_throws_made)),
      fg3_made = suppressWarnings(as.numeric(raw$three_point_field_goals_made))
    )
  })
  logs <- Filter(function(x) !is.null(x) && nrow(x) > 0, logs)
  if (length(logs) == 0) return(NULL)

  bind_rows(logs) %>%
    filter(game_date >= start_date, game_date <= end_date, !is.na(minutes), minutes > 0)
}

.hoopr_fetch_schedule <- function(date, ...) {
  if (!requireNamespace("hoopR", quietly = TRUE)) {
    stop("hoopR is not installed")
  }
  date <- as.Date(date)
  season <- .hoopr_season_from_date(date)
  hoopr_timeout_sec <- suppressWarnings(as.integer(
    Sys.getenv("HOOPR_FETCH_TIMEOUT_SEC", unset = "120")
  ))
  if (is.na(hoopr_timeout_sec) || hoopr_timeout_sec < 1L) hoopr_timeout_sec <- 120L
  httr::set_config(httr::timeout(hoopr_timeout_sec), override = FALSE)
  on.exit(httr::reset_config(), add = TRUE)
  raw <- hoopR::load_nba_schedule(seasons = season)
  if (is.null(raw) || nrow(raw) == 0) return(NULL)

  date_col <- if ("game_date" %in% names(raw)) "game_date" else if ("date" %in% names(raw)) "date" else NA_character_
  if (is.na(date_col)) {
    return(NULL)
  }

  tibble(
    game_id = as.character(raw$id %||% raw$game_id),
    game_date = as.Date(raw[[date_col]]),
    home_team = as.character(raw$home_abbreviation %||% raw$home_team),
    away_team = as.character(raw$away_abbreviation %||% raw$away_team)
  ) %>%
    filter(game_date == date)
}

.hoopr_available <- function() {
  requireNamespace("hoopR", quietly = TRUE)
}

if (exists("register_nba_provider", mode = "function")) {
  register_nba_provider(
    name = "hoopr",
    fetch_player_logs = .hoopr_fetch_player_logs,
    fetch_schedule = .hoopr_fetch_schedule,
    is_available = .hoopr_available,
    description = "hoopR NBA stats provider"
  )
}
