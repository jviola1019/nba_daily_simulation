## =============================================================================
## NBA Prop Odds API Integration
## =============================================================================
## File: R/prop_odds_api.R
## Purpose: Load NBA player prop odds via The Odds API (primary), DraftKings
##          scraping (fallback), or CSV import (offline fallback).
##
## The Odds API uses EVENT-LEVEL endpoints for player props:
##   1. GET /events         — list today's games (FREE, no quota cost)
##   2. GET /events/{id}/odds — player props per game (1 call/event)
##
## The dispatcher scrape_prop_lines() is called by safe_load_lines()
## in NBAsimulation.R.
##
## API Documentation: https://the-odds-api.com/liveapi/guides/v4/
## Free tier: 500 requests/month
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

## NBA API market keys -> internal stat names
.nba_market_map <- c(
  "player_points"                    = "points",
  "player_rebounds"                  = "rebounds",
  "player_assists"                   = "assists",
  "player_points_rebounds_assists"   = "pra"
)

## Module-level storage for events (used as schedule fallback)
.odds_api_events_store <- new.env(parent = emptyenv())
.odds_api_events_store$events <- NULL
.odds_api_events_store$scores <- NULL
.odds_api_events_store$player_props_excluded <- tibble()
.odds_api_events_store$player_props_freshness <- list()

.store_odds_api_events <- function(events) {
  .odds_api_events_store$events <- events
}

get_odds_api_events <- function() {
  .odds_api_events_store$events
}

get_odds_api_scores <- function() {
  .odds_api_events_store$scores
}

get_odds_api_prop_exclusions <- function() {
  .odds_api_events_store$player_props_excluded
}

get_odds_api_prop_freshness <- function() {
  .odds_api_events_store$player_props_freshness
}

.parse_utc_time <- function(x) {
  out <- suppressWarnings(as.POSIXct(x, tz = "UTC", format = "%Y-%m-%dT%H:%M:%SZ"))
  bad <- is.na(out) & !is.na(x)
  if (any(bad)) {
    out[bad] <- suppressWarnings(as.POSIXct(x[bad], tz = "UTC"))
  }
  out
}

.parse_clock_seconds <- function(clock_value) {
  if (is.null(clock_value) || length(clock_value) == 0 || is.na(clock_value)) return(NA_real_)
  txt <- trimws(as.character(clock_value))
  if (!nzchar(txt)) return(NA_real_)
  if (grepl("^PT", txt)) {
    m <- regmatches(txt, regexpr("[0-9]+(?=M)", txt, perl = TRUE))
    s <- regmatches(txt, regexpr("[0-9]+(\\.[0-9]+)?(?=S)", txt, perl = TRUE))
    mm <- suppressWarnings(as.numeric(ifelse(length(m) == 0, NA_character_, m)))
    ss <- suppressWarnings(as.numeric(ifelse(length(s) == 0, NA_character_, s)))
    return(as.numeric(coalesce(mm, 0) * 60 + coalesce(ss, 0)))
  }
  if (grepl("^[0-9]{1,2}:[0-9]{2}", txt)) {
    p <- strsplit(txt, ":", fixed = TRUE)[[1]]
    mm <- suppressWarnings(as.numeric(p[1]))
    ss <- suppressWarnings(as.numeric(p[2]))
    return(as.numeric(mm * 60 + ss))
  }
  suppressWarnings(as.numeric(txt))
}

.seconds_remaining_from_period_clock <- function(period, clock) {
  p <- suppressWarnings(as.integer(period))
  if (is.na(p) || p < 1L) p <- 1L
  sec_clock <- .parse_clock_seconds(clock)
  if (is.na(sec_clock)) sec_clock <- 12 * 60
  if (p <= 4L) {
    rem <- (4L - p) * (12 * 60) + sec_clock
  } else {
    rem <- (p - 5L) * (5 * 60) + sec_clock
  }
  pmax(rem, 0)
}

.date_window_utc <- function(date = Sys.Date(),
                             tz = if (exists("TIMEZONE")) TIMEZONE else "America/New_York") {
  d <- as.Date(date)
  tz_use <- as.character(tz %||% "America/New_York")
  local_start <- as.POSIXct(sprintf("%s 00:00:00", format(d, "%Y-%m-%d")), tz = tz_use)
  local_end <- local_start + 24 * 60 * 60
  list(
    from = format(local_start, tz = "UTC", usetz = FALSE, format = "%Y-%m-%dT%H:%M:%SZ"),
    to = format(local_end, tz = "UTC", usetz = FALSE, format = "%Y-%m-%dT%H:%M:%SZ")
  )
}

.normalize_game_status <- function(status, completed = NA) {
  s <- tolower(trimws(as.character(status %||% "")))
  if (isTRUE(completed) || s %in% c("final", "completed", "post", "closed")) return("final")
  if (s %in% c("in_progress", "in progress", "live", "in", "halftime")) return("in_progress")
  if (s %in% c("scheduled", "pre", "pregame", "not_started", "not started")) return("scheduled")
  if (nzchar(s)) return(s)
  NA_character_
}

normalize_player_props_schema <- function(props, events = NULL) {
  if (is.null(props) || nrow(props) == 0) {
    return(tibble(
      event_id = character(), game_id = character(),
      commence_time_utc = character(),
      home_team = character(), away_team = character(),
      player_id = character(), player_name = character(), team = character(),
      stat_type = character(), line = numeric(),
      odds_over = numeric(), odds_under = numeric(),
      bookmaker = character(), last_update_utc = character(),
      source = character()
    ))
  }

  .col <- function(df, candidates, default = NA) {
    hit <- intersect(candidates, names(df))
    if (length(hit) == 0) return(rep(default, nrow(df)))
    df[[hit[1]]]
  }

  out <- tibble(
    event_id = as.character(.col(props, c("event_id", "game_id"), NA_character_)),
    game_id = as.character(.col(props, c("game_id", "event_id"), NA_character_)),
    commence_time_utc = as.character(.col(props, c("commence_time_utc", "commence_time"), NA_character_)),
    home_team = as.character(.col(props, c("home_team"), NA_character_)),
    away_team = as.character(.col(props, c("away_team"), NA_character_)),
    player_id = as.character(.col(props, c("player_id"), NA_character_)),
    player_name = as.character(.col(props, c("player_name"), NA_character_)),
    team = as.character(.col(props, c("team"), NA_character_)),
    stat_type = tolower(as.character(.col(props, c("stat_type", "stat"), NA_character_))),
    line = suppressWarnings(as.numeric(.col(props, c("line"), NA_real_))),
    odds_over = suppressWarnings(as.numeric(.col(props, c("odds_over", "over_odds"), NA_real_))),
    odds_under = suppressWarnings(as.numeric(.col(props, c("odds_under", "under_odds"), NA_real_))),
    bookmaker = as.character(.col(props, c("bookmaker", "sportsbook"), NA_character_)),
    last_update_utc = as.character(.col(props, c("last_update_utc", "last_update"), NA_character_)),
    source = as.character(.col(props, c("source"), "odds_api"))
  )

  if (!is.null(events) && nrow(events) > 0) {
    evt <- events %>%
      transmute(
        event_id = as.character(event_id),
        evt_home_team = as.character(home_team),
        evt_away_team = as.character(away_team),
        evt_commence = as.character(if ("commence_time_utc" %in% names(events)) {
          events$commence_time_utc
        } else if ("commence_time" %in% names(events)) {
          events$commence_time
        } else {
          NA_character_
        })
      )
    out <- out %>%
      left_join(evt, by = "event_id") %>%
      mutate(
        home_team = coalesce(home_team, evt_home_team),
        away_team = coalesce(away_team, evt_away_team),
        commence_time_utc = coalesce(commence_time_utc, evt_commence)
      ) %>%
      dplyr::select(-evt_home_team, -evt_away_team, -evt_commence)
  }

  out %>%
    mutate(
      source = ifelse(is.na(source) | !nzchar(source), "odds_api", source)
    ) %>%
    dplyr::select(
      event_id, game_id, commence_time_utc, home_team, away_team,
      player_id, player_name, team, stat_type, line,
      odds_over, odds_under, bookmaker, last_update_utc, source
    )
}

qa_filter_player_props <- function(props,
                                   stale_ttl_minutes = if (exists("ODDS_STALENESS_TTL_MINUTES")) ODDS_STALENESS_TTL_MINUTES else 120) {
  if (is.null(props) || nrow(props) == 0) {
    return(list(
      clean = tibble(), excluded = tibble(), has_all_books_stale = FALSE,
      freshness = list(min = NA_real_, median = NA_real_, max = NA_real_, n = 0L)
    ))
  }

  work <- props %>%
    mutate(
      exclusion_reason = NA_character_,
      missing_line = is.na(line),
      missing_over = is.na(odds_over),
      missing_under = is.na(odds_under)
    )

  work$exclusion_reason[work$missing_line] <- "missing_line"
  work$exclusion_reason[!work$missing_line & (work$missing_over | work$missing_under)] <- "missing_odds"

  upd_time <- .parse_utc_time(work$last_update_utc)
  age_min <- suppressWarnings(as.numeric(difftime(Sys.time(), upd_time, units = "mins")))
  is_odds_api <- tolower(work$source) == "odds_api"
  is_stale <- is_odds_api & (is.na(age_min) | age_min > stale_ttl_minutes)

  work <- work %>%
    mutate(
      last_update_time = upd_time,
      last_update_age_min = age_min,
      is_stale = is_stale
    )

  clean <- work %>%
    filter(is.na(exclusion_reason)) %>%
    dplyr::select(-missing_line, -missing_over, -missing_under)
  excluded <- work %>%
    filter(!is.na(exclusion_reason)) %>%
    dplyr::select(-missing_line, -missing_over, -missing_under)

  odds_rows <- clean %>% filter(tolower(source) == "odds_api")
  all_books_stale <- nrow(odds_rows) > 0 && all(odds_rows$is_stale)

  fresh_vals <- odds_rows$last_update_age_min
  fresh_vals <- fresh_vals[!is.na(fresh_vals)]
  freshness <- if (length(fresh_vals) > 0) {
    list(
      min = min(fresh_vals),
      median = median(fresh_vals),
      max = max(fresh_vals),
      n = length(fresh_vals)
    )
  } else {
    list(min = NA_real_, median = NA_real_, max = NA_real_, n = 0L)
  }

  list(
    clean = clean,
    excluded = excluded,
    has_all_books_stale = all_books_stale,
    freshness = freshness
  )
}

## =============================================================================
## PRIMARY: The Odds API — Event-Level Endpoints
## =============================================================================

## List today's NBA events (FREE — does not count against quota)
theodds_list_events <- function(date = Sys.Date(),
                                api_key = ODDS_API_KEY,
                                sport = ODDS_API_SPORT) {
  date <- as.Date(date)

  if (!nzchar(api_key %||% "")) {
    log_info("ODDS_API_KEY not set; skipping The Odds API")
    return(NULL)
  }

  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    log_warn("httr/jsonlite required for The Odds API")
    return(NULL)
  }

  ## Build URL with date filter using configured local timezone window
  window <- .date_window_utc(date)
  from_ts <- window$from
  to_ts <- window$to

  url <- sprintf(
    "https://api.the-odds-api.com/v4/sports/%s/events?apiKey=%s&commenceTimeFrom=%s&commenceTimeTo=%s&dateFormat=iso",
    sport, api_key, from_ts, to_ts
  )

  resp <- tryCatch({
    httr::GET(url, httr::timeout(15))
  }, error = function(e) {
    log_warn("Events request failed: %s", conditionMessage(e))
    return(NULL)
  })

  if (is.null(resp)) return(NULL)

  status <- httr::status_code(resp)
  if (status != 200) {
    if (status == 401) log_warn("Odds API key invalid or expired")
    else if (status == 429) log_warn("Odds API rate limit exceeded")
    else log_warn("Events endpoint returned status %d", status)
    return(NULL)
  }

  content <- tryCatch({
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                       simplifyVector = FALSE)
  }, error = function(e) {
    log_warn("Failed to parse events response: %s", conditionMessage(e))
    NULL
  })

  if (is.null(content) || length(content) == 0) {
    log_info("No NBA events found for %s", date)
    return(NULL)
  }

  events <- bind_rows(lapply(content, function(ev) {
    tibble(
      event_id       = ev$id %||% NA_character_,
      game_id        = ev$id %||% NA_character_,
      home_team      = ev$home_team %||% NA_character_,
      away_team      = ev$away_team %||% NA_character_,
      commence_time_utc = ev$commence_time %||% NA_character_
    )
  }))

  events <- events %>% filter(!is.na(event_id))
  log_info("Found %d NBA events for %s", nrow(events), date)
  events
}

## List official game status/scores from The Odds API scores endpoint
theodds_list_scores <- function(date = Sys.Date(),
                                api_key = ODDS_API_KEY,
                                sport = ODDS_API_SPORT,
                                days_from = 2L) {
  date <- as.Date(date)
  if (!nzchar(api_key %||% "")) return(NULL)
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)

  url <- sprintf(
    "https://api.the-odds-api.com/v4/sports/%s/scores/?apiKey=%s&daysFrom=%d&dateFormat=iso",
    sport, api_key, as.integer(days_from)
  )

  resp <- tryCatch(httr::GET(url, httr::timeout(20)), error = function(e) NULL)
  if (is.null(resp) || httr::status_code(resp) != 200) return(NULL)

  payload <- tryCatch(
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
    error = function(e) NULL
  )
  if (is.null(payload) || length(payload) == 0) return(NULL)

  out <- bind_rows(lapply(payload, function(ev) {
    status_raw <- ev$status %||% ev$state %||% ev$game_status %||% NA_character_
    completed <- isTRUE(ev$completed)
    home_sc <- suppressWarnings(as.numeric(ev$home_score %||% NA_real_))
    away_sc <- suppressWarnings(as.numeric(ev$away_score %||% NA_real_))
    if ((is.na(home_sc) || is.na(away_sc)) && !is.null(ev$scores) && length(ev$scores) > 0) {
      sc <- ev$scores
      if (is.data.frame(sc)) {
        nm <- tolower(as.character(sc$name %||% NA_character_))
        score_vals <- suppressWarnings(as.numeric(sc$score %||% NA_real_))
        home_name <- tolower(as.character(ev$home_team %||% ""))
        away_name <- tolower(as.character(ev$away_team %||% ""))
        if (is.na(home_sc) && any(nm == home_name, na.rm = TRUE)) home_sc <- score_vals[which(nm == home_name)[1]]
        if (is.na(away_sc) && any(nm == away_name, na.rm = TRUE)) away_sc <- score_vals[which(nm == away_name)[1]]
      }
    }
    tibble(
      event_id = as.character(ev$id %||% NA_character_),
      home_team = as.character(ev$home_team %||% NA_character_),
      away_team = as.character(ev$away_team %||% NA_character_),
      commence_time_utc = as.character(ev$commence_time %||% NA_character_),
      home_score = home_sc,
      away_score = away_sc,
      period = suppressWarnings(as.integer(ev$period %||% NA_integer_)),
      clock_display = as.character(ev$clock %||% NA_character_),
      seconds_remaining = suppressWarnings(as.numeric(ev$seconds_remaining %||% NA_real_)),
      status_raw = as.character(status_raw),
      game_status = .normalize_game_status(status_raw, completed = completed),
      is_final = isTRUE(completed) || .normalize_game_status(status_raw, completed = completed) == "final",
      is_live = .normalize_game_status(status_raw, completed = completed) == "in_progress",
      status_source = "odds_api_scores",
      status_updated_utc = as.character(ev$last_update %||% NA_character_)
    )
  }))

  if (nrow(out) == 0) return(NULL)
  out <- out %>% mutate(
    home_team_abbrev = if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev(home_team) else home_team,
    away_team_abbrev = if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev(away_team) else away_team
  )
  .odds_api_events_store$scores <- out
  out
}

## Official NBA scoreboard status (primary status source for live mode)
nba_list_scores_official <- function(date = Sys.Date()) {
  date <- as.Date(date)
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    return(NULL)
  }

  date_compact <- format(date, "%Y%m%d")
  urls <- c(
    sprintf("https://cdn.nba.com/static/json/liveData/scoreboard/scoreboard_%s.json", date_compact),
    "https://cdn.nba.com/static/json/liveData/scoreboard/todaysScoreboard_00.json"
  )

  payload <- NULL
  for (u in urls) {
    resp <- tryCatch(httr::GET(u, httr::timeout(20)), error = function(e) NULL)
    if (is.null(resp) || httr::status_code(resp) != 200) next
    parsed <- tryCatch(
      jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
      error = function(e) NULL
    )
    if (!is.null(parsed)) {
      payload <- parsed
      break
    }
  }
  if (is.null(payload)) return(NULL)

  games <- payload$scoreboard$games %||% payload$games %||% list()
  if (length(games) == 0) return(NULL)

  rows <- lapply(games, function(g) {
    home <- g$homeTeam %||% list()
    away <- g$awayTeam %||% list()
    status_num <- suppressWarnings(as.integer(g$gameStatus %||% NA_integer_))
    status_txt <- as.character(g$gameStatusText %||% g$gameStatusTextShort %||% NA_character_)
    period_num <- suppressWarnings(as.integer(g$period %||% g$gameLeaders$period %||% g$clockPeriod %||% NA_integer_))
    clock_display <- as.character(g$gameClock %||% g$clock %||% g$clockDisplay %||% NA_character_)
    home_score <- suppressWarnings(as.numeric(home$score %||% g$homeScore %||% NA_real_))
    away_score <- suppressWarnings(as.numeric(away$score %||% g$awayScore %||% NA_real_))

    status_norm <- if (!is.na(status_num)) {
      if (status_num >= 3L) "final" else if (status_num == 2L) "in_progress" else "scheduled"
    } else {
      .normalize_game_status(status_txt, completed = grepl("final", tolower(status_txt %||% "")))
    }

    tibble(
      event_id = as.character(g$gameId %||% NA_character_),
      home_team = as.character(paste(home$teamCity %||% "", home$teamName %||% "")),
      away_team = as.character(paste(away$teamCity %||% "", away$teamName %||% "")),
      home_team_abbrev = as.character(home$teamTricode %||% NA_character_),
      away_team_abbrev = as.character(away$teamTricode %||% NA_character_),
      commence_time_utc = as.character(g$gameEt %||% g$gameTimeUTC %||% NA_character_),
      home_score = home_score,
      away_score = away_score,
      period = period_num,
      clock_display = clock_display,
      seconds_remaining = .seconds_remaining_from_period_clock(period_num, clock_display),
      status_raw = as.character(status_txt),
      game_status = as.character(status_norm),
      is_final = identical(status_norm, "final"),
      is_live = identical(status_norm, "in_progress"),
      status_source = "nba_official_scoreboard",
      status_updated_utc = as.character(format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
    )
  })

  out <- bind_rows(rows)
  if (nrow(out) == 0) return(NULL)
  if (exists("nba_team_to_abbrev", mode = "function")) {
    out <- out %>%
      mutate(
        home_team_abbrev = coalesce(home_team_abbrev, nba_team_to_abbrev(home_team)),
        away_team_abbrev = coalesce(away_team_abbrev, nba_team_to_abbrev(away_team))
      )
  }
  out
}

.parse_minutes_to_decimal <- function(x) {
  if (is.null(x) || length(x) == 0 || is.na(x)) return(NA_real_)
  txt <- trimws(as.character(x))
  if (!nzchar(txt)) return(NA_real_)
  if (grepl("^[0-9]+:[0-9]{2}$", txt)) {
    p <- strsplit(txt, ":", fixed = TRUE)[[1]]
    mm <- suppressWarnings(as.numeric(p[1]))
    ss <- suppressWarnings(as.numeric(p[2]))
    return(mm + ss / 60)
  }
  suppressWarnings(as.numeric(txt))
}

nba_fetch_live_player_boxscore <- function(game_id) {
  game_id <- as.character(game_id %||% "")
  if (!nzchar(game_id)) return(tibble())
  if (!requireNamespace("httr", quietly = TRUE) || !requireNamespace("jsonlite", quietly = TRUE)) {
    return(tibble())
  }

  url <- sprintf("https://cdn.nba.com/static/json/liveData/boxscore/boxscore_%s.json", game_id)
  resp <- tryCatch(httr::GET(url, httr::timeout(20)), error = function(e) NULL)
  if (is.null(resp) || httr::status_code(resp) != 200) return(tibble())
  payload <- tryCatch(
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
    error = function(e) NULL
  )
  if (is.null(payload)) return(tibble())

  game <- payload$game %||% payload
  home <- game$homeTeam %||% list()
  away <- game$awayTeam %||% list()

  parse_side <- function(side_obj, team_abbrev) {
    players <- side_obj$players %||% list()
    if (length(players) == 0) return(tibble())
    bind_rows(lapply(players, function(p) {
      stats <- p$statistics %||% p$stats %||% list()
      pname <- p$name %||% p$familyName %||% p$firstName %||% NA_character_
      if (!is.null(p$firstName) && !is.null(p$familyName)) {
        pname <- paste(p$firstName, p$familyName)
      }
      tibble(
        player_id = as.character(p$personId %||% p$playerId %||% NA_character_),
        player_name = as.character(pname),
        team = as.character(team_abbrev %||% NA_character_),
        current_points = suppressWarnings(as.numeric(stats$points %||% stats$pts %||% 0)),
        current_rebounds = suppressWarnings(as.numeric(stats$reboundsTotal %||% stats$rebounds %||% stats$reb %||% 0)),
        current_assists = suppressWarnings(as.numeric(stats$assists %||% stats$ast %||% 0)),
        minutes_played = .parse_minutes_to_decimal(stats$minutes %||% stats$min %||% NA_character_),
        status = tolower(as.character(p$status %||% "active"))
      )
    }))
  }

  home_abbrev <- as.character(home$teamTricode %||% NA_character_)
  away_abbrev <- as.character(away$teamTricode %||% NA_character_)
  bind_rows(parse_side(home, home_abbrev), parse_side(away, away_abbrev))
}

## ESPN scoreboard fallback for official game status
espn_list_scores <- function(date = Sys.Date()) {
  date <- as.Date(date)
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    return(NULL)
  }
  date_yyyymmdd <- format(date, "%Y%m%d")
  url <- sprintf(
    "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=%s",
    date_yyyymmdd
  )
  resp <- tryCatch(httr::GET(url, httr::timeout(20)), error = function(e) NULL)
  if (is.null(resp) || httr::status_code(resp) != 200) return(NULL)
  payload <- tryCatch(
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
    error = function(e) NULL
  )
  if (is.null(payload) || is.null(payload$events) || length(payload$events) == 0) return(NULL)

  rows <- lapply(payload$events, function(ev) {
    comp <- (ev$competitions %||% list())[[1]] %||% list()
    competitors <- comp$competitors %||% list()
    home <- competitors[vapply(competitors, function(x) identical(x$homeAway %||% "", "home"), logical(1))]
    away <- competitors[vapply(competitors, function(x) identical(x$homeAway %||% "", "away"), logical(1))]
    home <- if (length(home) > 0) home[[1]] else list()
    away <- if (length(away) > 0) away[[1]] else list()

    st <- comp$status %||% ev$status %||% list()
    st_type <- st$type %||% list()
    status_raw <- st_type$state %||% st_type$name %||% st_type$description %||% st$type %||% NA_character_
    completed <- isTRUE(st_type$completed) || isTRUE(st$completed)
    status_norm <- .normalize_game_status(status_raw, completed = completed)
    period_num <- suppressWarnings(as.integer(st_type$period %||% st$period %||% NA_integer_))
    clock_display <- as.character(st$displayClock %||% st_type$shortDetail %||% NA_character_)

    tibble(
      event_id = as.character(ev$id %||% comp$id %||% NA_character_),
      home_team = as.character(home$team$displayName %||% home$team$shortDisplayName %||% NA_character_),
      away_team = as.character(away$team$displayName %||% away$team$shortDisplayName %||% NA_character_),
      home_team_abbrev = as.character(home$team$abbreviation %||% NA_character_),
      away_team_abbrev = as.character(away$team$abbreviation %||% NA_character_),
      commence_time_utc = as.character(comp$date %||% ev$date %||% NA_character_),
      home_score = suppressWarnings(as.numeric(home$score %||% NA_real_)),
      away_score = suppressWarnings(as.numeric(away$score %||% NA_real_)),
      period = period_num,
      clock_display = clock_display,
      seconds_remaining = .seconds_remaining_from_period_clock(period_num, clock_display),
      status_raw = as.character(status_raw),
      game_status = as.character(status_norm),
      is_final = status_norm == "final",
      is_live = status_norm == "in_progress",
      status_source = "espn_scoreboard",
      status_updated_utc = as.character(format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
    )
  })
  out <- bind_rows(rows)
  if (nrow(out) == 0) return(NULL)
  if (exists("nba_team_to_abbrev", mode = "function")) {
    out <- out %>% mutate(
      home_team_abbrev = coalesce(home_team_abbrev, nba_team_to_abbrev(home_team)),
      away_team_abbrev = coalesce(away_team_abbrev, nba_team_to_abbrev(away_team))
    )
  }
  out
}

## Fetch player props for a single event
theodds_event_props <- function(event_id,
                                api_key = ODDS_API_KEY,
                                sport = ODDS_API_SPORT,
                                markets = ODDS_API_MARKETS,
                                bookmakers = ODDS_API_BOOKMAKERS,
                                force_refresh = FALSE,
                                cache_ttl_minutes = ODDS_CACHE_TTL_MINUTES) {

  if (!nzchar(api_key %||% "")) return(NULL)
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)

  ## Check per-event cache
  cache_dir <- file.path("data", "cache", "odds_api")
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("%s.rds", event_id))
  ttl <- suppressWarnings(as.numeric(cache_ttl_minutes %||% if (exists("ODDS_CACHE_TTL_MINUTES")) ODDS_CACHE_TTL_MINUTES else 5))
  if (is.na(ttl) || ttl < 0) ttl <- 5

  if (!isTRUE(force_refresh) && file.exists(cache_file)) {
    age_min <- as.numeric(difftime(Sys.time(), file.mtime(cache_file),
                                   units = "mins"))
    if (age_min < ttl) {
      log_debug("Using cached props for event %s (%.1f min old)", event_id, age_min)
      return(normalize_player_props_schema(readRDS(cache_file)))
    }
  }

  ## Batch all markets in one call
  markets_str <- paste(markets, collapse = ",")
  books_str   <- paste(bookmakers, collapse = ",")

  url <- sprintf(
    "https://api.the-odds-api.com/v4/sports/%s/events/%s/odds?apiKey=%s&regions=us&markets=%s&oddsFormat=american&bookmakers=%s",
    sport, event_id, api_key, markets_str, books_str
  )

  resp <- tryCatch({
    httr::GET(url, httr::timeout(20))
  }, error = function(e) {
    log_warn("Props request failed for event %s: %s", event_id, conditionMessage(e))
    return(NULL)
  })

  if (is.null(resp)) return(NULL)

  status <- httr::status_code(resp)

  ## Log remaining quota from headers
  remaining <- httr::headers(resp)[["x-requests-remaining"]]
  used      <- httr::headers(resp)[["x-requests-used"]]
  if (!is.null(remaining)) {
    log_debug("Odds API quota: %s remaining, %s used", remaining, used)
  }

  if (status != 200) {
    if (status == 401) log_warn("Odds API key invalid or expired")
    else if (status == 429) log_warn("Odds API rate limit exceeded")
    else log_debug("Event %s odds returned status %d", event_id, status)
    return(NULL)
  }

  event_data <- tryCatch({
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                       simplifyVector = FALSE)
  }, error = function(e) {
    log_warn("Failed to parse event odds: %s", conditionMessage(e))
    NULL
  })

  if (is.null(event_data) || is.null(event_data$bookmakers)) {
    return(tibble())
  }

  home_team <- event_data$home_team %||% NA_character_
  away_team <- event_data$away_team %||% NA_character_
  commence_time_utc <- event_data$commence_time %||% NA_character_

  all_props <- list()

  for (book in event_data$bookmakers) {
    if (is.null(book$markets)) next
    book_name    <- book$key %||% book$title %||% "unknown"
    last_update  <- book$last_update %||% NA_character_

    for (mkt in book$markets) {
      if (is.null(mkt$outcomes)) next
      market_key   <- mkt$key %||% ""
      internal_stat <- .nba_market_map[[market_key]] %||% market_key

      ## Group outcomes by player (Over/Under pairs)
      player_outcomes <- list()
      for (outcome in mkt$outcomes) {
        if (is.null(outcome$description)) next
        pname <- outcome$description
        if (is.null(player_outcomes[[pname]])) {
          player_outcomes[[pname]] <- list(
            line = NA_real_, over_odds = NA_real_, under_odds = NA_real_
          )
        }
        if (outcome$name == "Over") {
          player_outcomes[[pname]]$over_odds <- outcome$price
          player_outcomes[[pname]]$line <- outcome$point
        } else if (outcome$name == "Under") {
          player_outcomes[[pname]]$under_odds <- outcome$price
          if (is.na(player_outcomes[[pname]]$line)) {
            player_outcomes[[pname]]$line <- outcome$point
          }
        }
      }

      for (pname in names(player_outcomes)) {
        po <- player_outcomes[[pname]]
        all_props[[length(all_props) + 1]] <- tibble(
          event_id = as.character(event_id),
          game_id = as.character(event_id),
          commence_time_utc = as.character(commence_time_utc),
          home_team = as.character(home_team),
          away_team = as.character(away_team),
          player_id   = NA_character_,
          player_name = pname,
          team        = NA_character_,
          stat_type   = internal_stat,
          line        = as.numeric(po$line),
          odds_over   = as.numeric(po$over_odds),
          odds_under  = as.numeric(po$under_odds),
          bookmaker   = as.character(book_name),
          last_update_utc = as.character(last_update),
          source      = "odds_api"
        )
      }
    }
  }

  result <- if (length(all_props) > 0) bind_rows(all_props) else tibble()

  ## Cache result
  if (nrow(result) > 0) {
    tryCatch(saveRDS(result, cache_file), error = function(e) NULL)
  }

  result
}

## Orchestrator: list events + fetch props for each
theodds_load_all_props <- function(date = Sys.Date(),
                                   api_key = ODDS_API_KEY,
                                   event_ids = NULL,
                                   allow_empty = FALSE,
                                   force_refresh = FALSE,
                                   live_mode = FALSE) {
  date <- as.Date(date)

  ## Step 1: List events (FREE)
  events <- theodds_list_events(date, api_key)
  if (is.null(events) || nrow(events) == 0) {
    msg <- sprintf(
      "No Odds API events found for %s. Check sport key/API key/date window or use historical backfill provider.",
      date
    )
    if (isTRUE(allow_empty)) {
      .store_odds_api_events(tibble())
      return(list(props = tibble(), events = tibble(), hard_stop = FALSE, message = msg))
    }
    return(list(props = NULL, events = NULL, hard_stop = TRUE, message = msg))
  }

  if (!is.null(event_ids)) {
    event_ids <- as.character(event_ids)
    events <- events %>% filter(event_id %in% event_ids)
    if (nrow(events) == 0) {
      msg <- sprintf("No active events matched event_ids for %s.", date)
      if (isTRUE(allow_empty)) {
        .store_odds_api_events(events)
        return(list(props = tibble(), events = events, hard_stop = FALSE, message = msg))
      }
      return(list(props = NULL, events = events, hard_stop = TRUE, message = msg))
    }
  }

  ## Store events for schedule fallback
  .store_odds_api_events(events)

  ## Step 2: Fetch props for each event (1 API call per event)
  all_props <- list()
  for (i in seq_len(nrow(events))) {
    eid  <- events$event_id[i]
    home <- events$home_team[i]
    away <- events$away_team[i]
    log_info("Fetching props for %s @ %s (event %s)", away, home, eid)

    event_props <- tryCatch(
      theodds_event_props(
        eid,
        api_key,
        force_refresh = force_refresh,
        cache_ttl_minutes = if (isTRUE(live_mode) && exists("ODDS_CACHE_TTL_MINUTES_LIVE")) ODDS_CACHE_TTL_MINUTES_LIVE else ODDS_CACHE_TTL_MINUTES
      ),
      error = function(e) {
        log_warn("Failed to fetch props for event %s: %s", eid, conditionMessage(e))
        tibble()
      }
    )

    if (!is.null(event_props) && nrow(event_props) > 0) {
      all_props[[length(all_props) + 1]] <- event_props
    }
  }

  if (length(all_props) == 0) {
    msg <- sprintf("Events found for %s but no player props returned from selected bookmakers.", date)
    if (isTRUE(allow_empty)) {
      return(list(props = tibble(), events = events, hard_stop = FALSE, message = msg))
    }
    return(list(props = NULL, events = events, hard_stop = TRUE, message = msg))
  }

  props <- bind_rows(all_props) %>%
    normalize_player_props_schema(events = events)

  ## Select best book per event+player+stat+line
  props <- .select_best_book(props)

  qa <- qa_filter_player_props(props)
  .odds_api_events_store$player_props_excluded <- qa$excluded
  .odds_api_events_store$player_props_freshness <- qa$freshness

  if (nrow(qa$excluded) > 0) {
    reason_counts <- qa$excluded %>% count(exclusion_reason, sort = TRUE)
    for (i in seq_len(nrow(reason_counts))) {
      log_warn("Excluded %d prop rows: %s", reason_counts$n[i], reason_counts$exclusion_reason[i])
    }
  }

  if (!is.na(qa$freshness$min)) {
    log_info(
      "Props freshness: min=%.0fm, median=%.0fm, max=%.0fm ago",
      qa$freshness$min, qa$freshness$median, qa$freshness$max
    )
  }

  if (qa$has_all_books_stale && !isTRUE(live_mode)) {
    msg <- sprintf(
      "All Odds API player props are stale beyond TTL (%d min). Hard stop to avoid stale market recommendations.",
      if (exists("ODDS_STALENESS_TTL_MINUTES")) ODDS_STALENESS_TTL_MINUTES else 120
    )
    return(list(props = qa$clean, events = events, hard_stop = TRUE, message = msg))
  }

  log_info("Loaded %d props for %d players from %d events via Odds API",
           nrow(qa$clean), length(unique(qa$clean$player_name)), nrow(events))

  list(props = qa$clean, events = events, hard_stop = FALSE, message = NULL)
}

## Legacy wrapper: sport-level endpoint (kept for backward compatibility)
load_prop_odds <- function(sport = "basketball_nba",
                           markets = names(.nba_market_map),
                           api_key = Sys.getenv("ODDS_API_KEY"),
                           bookmakers = c("draftkings", "fanduel",
                                          "betmgm", "caesars", "bovada")) {
  ## Delegate to event-level orchestrator
  result <- theodds_load_all_props(date = Sys.Date(), api_key = api_key)
  result$props
}

## =============================================================================
## TEAM-LEVEL MARKETS (h2h, spreads, totals) — Featured Markets Endpoint
## =============================================================================

## Fetch team-level odds for all games on a date.
## Uses the featured markets endpoint (1 API call for all games).
## Returns one row per game/market/side in normalized schema.
theodds_load_team_markets <- function(date = Sys.Date(),
                                      api_key = ODDS_API_KEY,
                                      sport = ODDS_API_SPORT,
                                      event_ids = NULL,
                                      force_refresh = FALSE,
                                      live_mode = FALSE) {
  date <- as.Date(date)
  if (!nzchar(api_key)) {
    log_warn("No ODDS_API_KEY — cannot load team markets")
    return(NULL)
  }

  ## Cache check
  cache_dir <- file.path("data", "cache", "odds_api")
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("team_markets_%s.rds", date))
  ttl <- if (isTRUE(live_mode) && exists("ODDS_CACHE_TTL_MINUTES_LIVE")) ODDS_CACHE_TTL_MINUTES_LIVE else if (exists("ODDS_CACHE_TTL_MINUTES")) ODDS_CACHE_TTL_MINUTES else 5
  if (!isTRUE(force_refresh) && file.exists(cache_file)) {
    age_min <- as.numeric(difftime(Sys.time(), file.mtime(cache_file), units = "mins"))
    if (age_min < ttl) {
      log_info("Team markets cache hit (%s, %.1f min old)", date, age_min)
      return(readRDS(cache_file))
    }
  }

  window <- .date_window_utc(date)
  url <- sprintf(
    "https://api.the-odds-api.com/v4/sports/%s/odds?apiKey=%s&regions=us&markets=h2h,spreads,totals&oddsFormat=american&commenceTimeFrom=%s&commenceTimeTo=%s&dateFormat=iso",
    sport, api_key, window$from, window$to
  )

  resp <- tryCatch(httr::GET(url, httr::timeout(30)), error = function(e) {
    log_warn("Team markets API request failed: %s", conditionMessage(e))
    return(NULL)
  })
  if (is.null(resp) || httr::status_code(resp) != 200) {
    log_warn("Team markets API returned status %s",
             if (!is.null(resp)) httr::status_code(resp) else "NULL")
    return(NULL)
  }

  remaining <- httr::headers(resp)[["x-requests-remaining"]]
  if (!is.null(remaining)) log_info("Odds API quota remaining: %s", remaining)

  data <- jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                             simplifyVector = FALSE)
  if (length(data) == 0) {
    log_info("No team market events for %s", date)
    return(NULL)
  }

  market_map <- function(key) {
    k <- tolower(key %||% "")
    if (k == "h2h") return("h2h")
    if (k == "spreads") return("spreads")
    if (k == "totals") return("totals")
    if (grepl("team_totals", k, fixed = TRUE)) return("team_totals")
    NA_character_
  }

  rows <- list()
  for (event in data) {
    eid <- as.character(event$id %||% NA_character_)
    home <- as.character(event$home_team %||% NA_character_)
    away <- as.character(event$away_team %||% NA_character_)
    commence <- as.character(event$commence_time %||% NA_character_)

    ## Parse bookmaker markets — prefer DraftKings
    book_order <- if (exists("ODDS_API_BOOKMAKERS")) {
      tolower(ODDS_API_BOOKMAKERS)
    } else c("draftkings", "fanduel", "betmgm", "caesars")

    ## Sort bookmakers by priority
    books <- event$bookmakers %||% list()
    book_keys <- vapply(books, function(b) tolower(b$key %||% ""), character(1))
    book_ranks <- match(book_keys, book_order)
    book_ranks[is.na(book_ranks)] <- 999L
    books <- books[order(book_ranks)]

    ## Select first available bookmaker per market type (DK -> FD -> others)
    seen_market <- character(0)
    for (bk in books) {
      bk_name <- as.character(bk$key %||% bk$title %||% "unknown")
      bk_update <- as.character(bk$last_update %||% NA_character_)
      for (mkt in (bk$markets %||% list())) {
        mkt_key <- mkt$key %||% ""
        mkt_type <- market_map(mkt_key)
        if (is.na(mkt_type)) next
        if (mkt_type %in% seen_market) next

        outcomes <- mkt$outcomes %||% list()
        if (length(outcomes) == 0) next

        for (o in outcomes) {
          o_name <- as.character(o$name %||% NA_character_)
          o_desc <- as.character(o$description %||% NA_character_)
          side <- NA_character_
          line <- suppressWarnings(as.numeric(o$point %||% NA_real_))
          odds <- suppressWarnings(as.numeric(o$price %||% NA_real_))

          if (mkt_type == "h2h") {
            if (identical(o_name, home)) side <- "home"
            if (identical(o_name, away)) side <- "away"
          } else if (mkt_type == "spreads") {
            if (identical(o_name, home)) side <- "home"
            if (identical(o_name, away)) side <- "away"
          } else if (mkt_type == "totals") {
            side <- tolower(o_name)
          } else if (mkt_type == "team_totals") {
            base <- if (!is.na(o_desc) && nzchar(o_desc)) o_desc else "team"
            side <- tolower(sprintf("%s_%s", gsub("\\s+", "_", base), o_name))
          }

          rows[[length(rows) + 1]] <- tibble(
            event_id = eid,
            game_id = eid,
            commence_time_utc = commence,
            home_team = home,
            away_team = away,
            market_type = mkt_type,
            side = side,
            line = line,
            odds = odds,
            bookmaker = bk_name,
            last_update_utc = bk_update,
            source = "odds_api"
          )
        }

        seen_market <- c(seen_market, mkt_type)
      }
    }
  }

  result <- if (length(rows) > 0) bind_rows(rows) else tibble()
  if (!is.null(event_ids) && nrow(result) > 0) {
    ids <- as.character(event_ids)
    result <- result %>% filter(event_id %in% ids | game_id %in% ids)
  }
  log_info("Team markets: %d games loaded for %s", nrow(result), date)

  ## Cache
  tryCatch(saveRDS(result, cache_file), error = function(e) NULL)

  result
}

## =============================================================================
## FALLBACK 1: DraftKings HTML Scraping
## =============================================================================

scrape_prop_lines_dk <- function(date = Sys.Date()) {
  date <- as.Date(date)

  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    log_warn("httr/jsonlite required for DraftKings scraping")
    return(NULL)
  }

  ## DraftKings sportsbook API endpoint for NBA player props
  base_url <- "https://sportsbook-nash.draftkings.com/sites/US-SB/api/v5/eventgroups/42648/categories/1215"
  ua <- "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"

  all_props <- tibble()
  delay <- if (exists("PROP_ODDS_SCRAPE_DELAY_SEC")) PROP_ODDS_SCRAPE_DELAY_SEC else 0.5

  subcategories <- list(
    points   = "9524",
    rebounds = "9525",
    assists  = "9526",
    pra      = "9531"
  )

  for (stat_name in names(subcategories)) {
    subcat_id <- subcategories[[stat_name]]
    url <- sprintf("%s/subcategories/%s", base_url, subcat_id)

    resp <- tryCatch({
      httr::GET(url, httr::timeout(15), httr::user_agent(ua),
                httr::add_headers(Accept = "application/json"))
    }, error = function(e) {
      log_debug("DK request failed for %s: %s", stat_name, conditionMessage(e))
      NULL
    })

    if (is.null(resp) || httr::status_code(resp) != 200) {
      log_debug("DK returned status %s for %s",
                if (!is.null(resp)) httr::status_code(resp) else "NULL", stat_name)
      next
    }

    content <- tryCatch({
      jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                         simplifyVector = FALSE)
    }, error = function(e) NULL)

    if (is.null(content)) next

    rows <- .parse_dk_response(content, stat_name)
    if (!is.null(rows) && nrow(rows) > 0) {
      all_props <- bind_rows(all_props, rows)
    }

    if (delay > 0) Sys.sleep(delay)
  }

  if (nrow(all_props) > 0) {
    log_info("Scraped %d prop lines from DraftKings", nrow(all_props))
  } else {
    log_info("No prop lines scraped from DraftKings")
    return(NULL)
  }

  all_props
}

## Parse DraftKings API response JSON into prop lines
.parse_dk_response <- function(content, stat_name) {
  rows <- list()

  events <- content$eventGroup$offerCategories
  if (is.null(events)) events <- content$offerCategories
  if (is.null(events)) return(tibble())

  for (cat in events) {
    subcats <- cat$offerSubcategoryDescriptors %||% list()
    for (subcat in subcats) {
      offers <- subcat$offerSubcategory$offers %||% list()
      for (offer_group in offers) {
        for (offer in offer_group) {
          if (is.null(offer$outcomes)) next

          over_outcome <- NULL
          under_outcome <- NULL
          for (oc in offer$outcomes) {
            label <- tolower(oc$label %||% "")
            if (grepl("over", label)) over_outcome <- oc
            else if (grepl("under", label)) under_outcome <- oc
          }

          if (is.null(over_outcome) && is.null(under_outcome)) next

          pname <- over_outcome$participant %||%
            under_outcome$participant %||%
            over_outcome$label %||% NA_character_

          line_val <- over_outcome$line %||% under_outcome$line %||% NA_real_
          over_price <- over_outcome$oddsAmerican %||% NA_character_
          under_price <- under_outcome$oddsAmerican %||% NA_character_

          rows[[length(rows) + 1]] <- tibble(
            event_id = NA_character_,
            game_id = NA_character_,
            commence_time_utc = NA_character_,
            home_team = NA_character_,
            away_team = NA_character_,
            player_id = NA_character_,
            player_name = pname,
            team = NA_character_,
            stat_type = stat_name,
            line = suppressWarnings(as.numeric(line_val)),
            odds_over = suppressWarnings(as.numeric(over_price)),
            odds_under = suppressWarnings(as.numeric(under_price)),
            bookmaker = "draftkings",
            last_update_utc = NA_character_,
            source = "dk_scrape"
          )
        }
      }
    }
  }

  if (length(rows) > 0) bind_rows(rows) else tibble()
}

## =============================================================================
## FALLBACK 2: CSV Import
## =============================================================================

load_prop_odds_from_csv <- function(date = Sys.Date(), path = NULL) {
  date <- as.Date(date)

  if (is.null(path)) {
    candidates <- c(
      file.path("data", "props", sprintf("prop_lines_%s.csv", format(date, "%Y-%m-%d"))),
      file.path("data", "props", "prop_lines.csv"),
      file.path("data", sprintf("prop_lines_%s.csv", format(date, "%Y-%m-%d")))
    )
    for (p in candidates) {
      if (file.exists(p)) { path <- p; break }
    }
  }

  if (is.null(path) || !file.exists(path)) {
    log_debug("No prop lines CSV found")
    return(NULL)
  }

  log_info("Loading prop lines from CSV: %s", path)

  raw <- tryCatch({
    utils::read.csv(path, stringsAsFactors = FALSE)
  }, error = function(e) {
    log_warn("Failed to read prop CSV: %s", conditionMessage(e))
    NULL
  })

  if (is.null(raw) || nrow(raw) == 0) return(NULL)

  required <- c("player_name", "stat", "line", "over_odds", "under_odds")
  names(raw) <- tolower(names(raw))

  if ("player" %in% names(raw) && !"player_name" %in% names(raw)) {
    raw$player_name <- raw$player
  }
  if ("prop_type" %in% names(raw) && !"stat" %in% names(raw)) {
    raw$stat <- raw$prop_type
  }

  missing <- setdiff(required, names(raw))
  if (length(missing) > 0) {
    log_warn("Prop CSV missing columns: %s", paste(missing, collapse = ", "))
    return(NULL)
  }

  out <- raw %>%
    transmute(
      event_id = if ("event_id" %in% names(raw)) as.character(event_id) else NA_character_,
      game_id = if ("game_id" %in% names(raw)) as.character(game_id) else event_id,
      commence_time_utc = if ("commence_time_utc" %in% names(raw)) as.character(commence_time_utc) else NA_character_,
      home_team = if ("home_team" %in% names(raw)) as.character(home_team) else NA_character_,
      away_team = if ("away_team" %in% names(raw)) as.character(away_team) else NA_character_,
      player_id = if ("player_id" %in% names(raw)) as.character(player_id) else NA_character_,
      player_name = as.character(player_name),
      team = if ("team" %in% names(raw)) as.character(team) else NA_character_,
      stat_type = tolower(as.character(stat)),
      line = suppressWarnings(as.numeric(line)),
      odds_over = suppressWarnings(as.numeric(over_odds)),
      odds_under = suppressWarnings(as.numeric(under_odds)),
      bookmaker = if ("sportsbook" %in% names(raw)) as.character(sportsbook) else "csv",
      last_update_utc = if ("last_update_utc" %in% names(raw)) as.character(last_update_utc) else NA_character_,
      source = "csv"
    ) %>%
    normalize_player_props_schema(events = NULL) %>%
    filter(!is.na(line), !is.na(odds_over), !is.na(odds_under)) %>%
    mutate(
      stat = stat_type,
      over_odds = odds_over,
      under_odds = odds_under,
      sportsbook = bookmaker,
      last_update = last_update_utc
    )

  if (nrow(out) == 0) {
    return(NULL)
  }
  out
}

## =============================================================================
## DISPATCHER: Called by safe_load_lines() in NBAsimulation.R
## =============================================================================

scrape_prop_lines <- function(book = "DraftKings",
                              date = Sys.Date(),
                              event_ids = NULL,
                              allow_empty = FALSE,
                              force_refresh = FALSE,
                              live_mode = FALSE) {
  date <- as.Date(date)
  log_info("scrape_prop_lines: book=%s, date=%s", book, date)

  result <- NULL

  ## 1. Try The Odds API event-level (if key is set)
  api_key <- if (exists("ODDS_API_KEY")) ODDS_API_KEY else Sys.getenv("ODDS_API_KEY", unset = "")
  if (nzchar(api_key)) {
    log_info("Trying The Odds API (event-level)...")
      api_result <- tryCatch(
        theodds_load_all_props(
          date = date,
          api_key = api_key,
          event_ids = event_ids,
          allow_empty = allow_empty,
          force_refresh = force_refresh,
          live_mode = live_mode
        ),
        error = function(e) {
          log_warn("Odds API failed: %s", conditionMessage(e))
          list(props = NULL, events = NULL)
        }
      )
    if (isTRUE(api_result$hard_stop)) {
      msg <- api_result$message %||% "Odds API quality gate failed"
      if (isTRUE(live_mode) || isTRUE(allow_empty)) {
        log_warn("Odds API quality gate in live mode: %s", msg)
      } else {
        stop(sprintf("[HARD_STOP] %s", msg))
      }
    }
    result <- api_result$props %||% tibble()
  }

  ## 2. Try DraftKings scraping
  if (is.null(result) || nrow(result) == 0) {
    if (tolower(book) %in% c("draftkings", "dk")) {
      log_info("Trying DraftKings scraping...")
      result <- tryCatch(scrape_prop_lines_dk(date), error = function(e) {
        log_warn("DraftKings scrape failed: %s", conditionMessage(e))
        NULL
      })
    }
  }

  ## 3. Try CSV fallback
  if (is.null(result) || nrow(result) == 0) {
    log_info("Trying CSV fallback...")
    result <- tryCatch(load_prop_odds_from_csv(date), error = function(e) {
      log_warn("CSV fallback failed: %s", conditionMessage(e))
      NULL
    })
  }

  ## Return NULL gracefully if all sources fail
  if (is.null(result) || nrow(result) == 0) {
    log_warn("All prop line sources exhausted for %s", date)
    if (isTRUE(allow_empty)) return(tibble())
    return(NULL)
  }

  ## Canonical schema + backward-compatible aliases
  result <- normalize_player_props_schema(result)
  if (!is.null(event_ids) && nrow(result) > 0) {
    ids <- as.character(event_ids)
    result <- result %>% filter(event_id %in% ids | game_id %in% ids)
  }
  result <- result %>%
    mutate(
      stat = stat_type,
      over_odds = odds_over,
      under_odds = odds_under,
      sportsbook = bookmaker,
      last_update = last_update_utc
    )

  result
}

## =============================================================================
## INTERNAL HELPERS
## =============================================================================

## Select best book per player+stat using ordinal priority (DK > FD > BetMGM > Caesars),
## then lowest vig as tiebreaker.
.select_best_book <- function(props) {
  if (nrow(props) == 0) return(props)

  book_order <- if (exists("ODDS_API_BOOKMAKERS")) {
    tolower(ODDS_API_BOOKMAKERS)
  } else {
    c("draftkings", "fanduel", "betmgm", "caesars")
  }

  book_col <- if ("bookmaker" %in% names(props)) "bookmaker" else "sportsbook"
  over_col <- if ("odds_over" %in% names(props)) "odds_over" else "over_odds"
  under_col <- if ("odds_under" %in% names(props)) "odds_under" else "under_odds"
  stat_col <- if ("stat_type" %in% names(props)) "stat_type" else "stat"

  group_cols <- c("player_name", stat_col)
  if ("event_id" %in% names(props)) group_cols <- c("event_id", group_cols)
  if ("line" %in% names(props)) group_cols <- c(group_cols, "line")

  props %>%
    mutate(
      .book_lower = tolower(.data[[book_col]]),
      .book_rank  = match(.book_lower, book_order),
      .book_rank  = ifelse(is.na(.book_rank), 999L, .book_rank),
      .has_prices = !is.na(.data[[over_col]]) & !is.na(.data[[under_col]]),
      .vig = {
        p_over  <- american_to_probability(.data[[over_col]])
        p_under <- american_to_probability(.data[[under_col]])
        ifelse(is.na(p_over) | is.na(p_under), Inf, p_over + p_under)
      }
    ) %>%
    group_by(across(all_of(group_cols))) %>%
    arrange(desc(.has_prices), .book_rank, .vig, .by_group = TRUE) %>%
    slice(1) %>%
    ungroup() %>%
    dplyr::select(-.book_lower, -.book_rank, -.has_prices, -.vig)
}

## Normalize player names for fuzzy matching
.normalize_player_name <- function(x) {
  x <- tolower(trimws(x))
  x <- gsub("[^a-z ]", "", x)       # strip non-alpha
  x <- gsub("\\s+", " ", x)         # collapse whitespace
  x
}
