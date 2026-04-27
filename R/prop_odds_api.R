## =============================================================================
## NBA Prop Odds API Integration
## =============================================================================
## File: R/prop_odds_api.R
## Purpose: Load NBA player prop odds via The Odds API (primary), website
##          scraping fallbacks (RotoWire/DraftKings), or CSV import (offline).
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

## =============================================================================
## Circuit Breaker for Data Sources
## =============================================================================
## ESPN JSON fetch helper — adds User-Agent to avoid 403/401 blocks.
.espn_fetch_json <- function(url, timeout_sec = 15) {
  resp <- tryCatch(
    httr::GET(url,
      httr::user_agent("Mozilla/5.0 (compatible; NBASimBot/1.0)"),
      httr::timeout(timeout_sec)),
    error = function(e) NULL
  )
  if (is.null(resp) || httr::status_code(resp) != 200) return(NULL)
  jsonlite::fromJSON(
    httr::content(resp, as = "text", encoding = "UTF-8"),
    simplifyVector = FALSE
  )
}

## =============================================================================
## Tracks per-source failure counts. After CIRCUIT_BREAKER_THRESHOLD consecutive
## failures, the source is "open" (tripped) and skipped for
## CIRCUIT_BREAKER_COOLDOWN_SEC seconds.

.circuit_breaker_state <- new.env(parent = emptyenv())
.circuit_breaker_state$sources <- list()

.cb_record_failure <- function(source) {
  source <- as.character(source)
  entry <- .circuit_breaker_state$sources[[source]] %||% list(failures = 0L, last_failure = NULL)
  entry$failures <- as.integer(entry$failures) + 1L
  entry$last_failure <- Sys.time()
  .circuit_breaker_state$sources[[source]] <- entry
  invisible(entry)
}

.cb_record_success <- function(source) {
  source <- as.character(source)
  .circuit_breaker_state$sources[[source]] <- list(failures = 0L, last_failure = NULL)
  invisible(TRUE)
}

.cb_is_open <- function(source) {
  source <- as.character(source)
  threshold <- if (exists("CIRCUIT_BREAKER_THRESHOLD", inherits = TRUE)) {
    suppressWarnings(as.integer(get("CIRCUIT_BREAKER_THRESHOLD")))
  } else {
    3L
  }
  cooldown <- if (exists("CIRCUIT_BREAKER_COOLDOWN_SEC", inherits = TRUE)) {
    suppressWarnings(as.numeric(get("CIRCUIT_BREAKER_COOLDOWN_SEC")))
  } else {
    300
  }
  if (!is.finite(threshold) || threshold < 1L) threshold <- 3L
  if (!is.finite(cooldown) || cooldown < 0) cooldown <- 300

  entry <- .circuit_breaker_state$sources[[source]]
  if (is.null(entry)) return(FALSE)
  if (as.integer(entry$failures %||% 0L) < threshold) return(FALSE)

  # Breaker is tripped -- check cooldown

  if (!is.null(entry$last_failure)) {
    age_sec <- as.numeric(difftime(Sys.time(), entry$last_failure, units = "secs"))
    if (is.finite(age_sec) && age_sec >= cooldown) {
      # Cooldown expired, allow retry (half-open)
      return(FALSE)
    }
  }
  TRUE
}

.cb_reset_all <- function() {
  .circuit_breaker_state$sources <- list()
  invisible(TRUE)
}

.cb_status <- function() {
  sources <- .circuit_breaker_state$sources
  if (length(sources) == 0) return(list())
  lapply(sources, function(entry) {
    list(
      failures = as.integer(entry$failures %||% 0L),
      last_failure = as.character(entry$last_failure %||% NA_character_),
      is_open = .cb_is_open(names(which(vapply(
        .circuit_breaker_state$sources,
        identical, logical(1), entry
      )))[1] %||% "")
    )
  })
}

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
.odds_api_events_store$last_events_status <- NA_integer_
.odds_api_events_store$last_props_status <- NA_integer_
.odds_api_events_store$last_team_status <- NA_integer_
.odds_api_events_store$team_market_health <- list()
.odds_api_events_store$budget_remaining <- NA_integer_
.odds_api_events_store$budget_used <- NA_integer_
.odds_api_events_store$budget_updated_utc <- NULL

## Short-TTL in-memory caches for live loop performance.
.game_status_cache <- new.env(parent = emptyenv())
.game_status_cache$data <- NULL
.game_status_cache$timestamp <- NULL
.game_status_cache$date <- NULL

.team_markets_cache <- new.env(parent = emptyenv())
.team_markets_cache$data <- NULL
.team_markets_cache$timestamp <- NULL
.team_markets_cache$key <- NULL

.live_boxscore_cache <- new.env(parent = emptyenv())
.live_boxscore_cache$entries <- list()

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

get_odds_api_last_events_status <- function() {
  .odds_api_events_store$last_events_status
}

get_odds_api_last_props_status <- function() {
  .odds_api_events_store$last_props_status
}

get_odds_api_last_team_status <- function() {
  .odds_api_events_store$last_team_status
}

get_team_markets_health <- function() {
  .odds_api_events_store$team_market_health
}

get_odds_api_budget <- function() {
  list(
    remaining = .odds_api_events_store$budget_remaining,
    used = .odds_api_events_store$budget_used,
    updated_utc = .odds_api_events_store$budget_updated_utc,
    pct_used = if (!is.na(.odds_api_events_store$budget_used) && exists("ODDS_API_MONTHLY_BUDGET"))
      .odds_api_events_store$budget_used / ODDS_API_MONTHLY_BUDGET else NA_real_
  )
}

.feed_health_log_path <- function() {
  p <- if (exists("FEED_HEALTH_LOG_FILE")) as.character(FEED_HEALTH_LOG_FILE) else file.path("run_logs", "feed_health_log.csv")
  if (length(p) != 1 || is.na(p) || !nzchar(p)) p <- file.path("run_logs", "feed_health_log.csv")
  p
}

log_feed_health_event <- function(component,
                                  requested_date = Sys.Date(),
                                  primary_source = NA_character_,
                                  selected_source = NA_character_,
                                  severity = c("info", "warning", "critical"),
                                  status = NA_character_,
                                  detail = NA_character_) {
  severity <- match.arg(tolower(as.character(severity %||% "info")), c("info", "warning", "critical"))
  row <- tibble(
    timestamp_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    component = as.character(component %||% NA_character_),
    requested_date = as.character(as.Date(requested_date)),
    primary_source = as.character(primary_source %||% NA_character_),
    selected_source = as.character(selected_source %||% NA_character_),
    severity = severity,
    status = as.character(status %||% NA_character_),
    detail = as.character(detail %||% NA_character_)
  )

  log_file <- .feed_health_log_path()
  dir.create(dirname(log_file), showWarnings = FALSE, recursive = TRUE)
  append <- file.exists(log_file)
  tryCatch(
    utils::write.table(
      row,
      file = log_file,
      sep = ",",
      row.names = FALSE,
      col.names = !append,
      append = append,
      quote = TRUE,
      qmethod = "double"
    ),
    error = function(e) {
      log_warn("Feed health log write failed: %s", conditionMessage(e))
      NULL
    }
  )

  msg <- sprintf(
    "Feed health [%s/%s]: primary=%s selected=%s status=%s (%s)",
    as.character(component %||% "unknown"),
    severity,
    as.character(primary_source %||% "NA"),
    as.character(selected_source %||% "NA"),
    as.character(status %||% "NA"),
    as.character(detail %||% "")
  )
  if (severity == "critical") {
    log_error(msg)
  } else if (severity == "warning") {
    log_warn(msg)
  } else {
    log_info(msg)
  }
  invisible(row)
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
      line_opened_utc = character(),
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
    line_opened_utc = as.character(.col(props, c("line_opened_utc", "opening_utc", "line_opened"), NA_character_)),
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
      odds_over, odds_under, bookmaker, last_update_utc, line_opened_utc, source
    )
}

.norm_prop_team_abbrev <- function(x) {
  vals <- as.character(x %||% NA_character_)
  vals[!nzchar(trimws(vals))] <- NA_character_
  if (exists("nba_team_to_abbrev", mode = "function")) {
    vals <- vapply(vals, function(v) {
      if (is.na(v) || !nzchar(trimws(v))) return(NA_character_)
      raw <- trimws(as.character(v))
      out <- tryCatch(as.character(nba_team_to_abbrev(raw)), error = function(e) NA_character_)
      if (length(out) == 0 || is.na(out) || !nzchar(trimws(out))) out <- raw
      toupper(trimws(as.character(out)))
    }, character(1))
  }
  vals <- toupper(trimws(vals))
  vals[!nzchar(vals)] <- NA_character_
  vals
}

.prop_matchup_key <- function(home_team, away_team) {
  h <- .norm_prop_team_abbrev(home_team)
  a <- .norm_prop_team_abbrev(away_team)
  vapply(seq_along(h), function(i) {
    hi <- h[[i]]
    ai <- a[[i]]
    if (is.na(hi) || is.na(ai)) return(NA_character_)
    paste(sort(c(hi, ai)), collapse = "|")
  }, character(1))
}

.prop_required_stats <- function() {
  vals <- if (exists("PUBLISH_REQUIRED_PLAYER_MARKETS")) {
    tolower(as.character(PUBLISH_REQUIRED_PLAYER_MARKETS))
  } else {
    c("points", "rebounds", "assists")
  }
  vals <- vals[!is.na(vals) & nzchar(vals)]
  unique(vals)
}

.prop_supplement_missing_market_rows <- function(primary_rows,
                                                 supplemental_rows,
                                                 required_stats = .prop_required_stats(),
                                                 expected_matchups = NULL) {
  primary <- normalize_player_props_schema(primary_rows)
  supplemental <- normalize_player_props_schema(supplemental_rows)
  required_stats <- unique(tolower(as.character(required_stats %||% character())))
  required_stats <- required_stats[required_stats %in% c("points", "rebounds", "assists")]
  ## Sprint 25: allow supplement-only flow when expected_matchups covers games
  ## not in primary (e.g., BettingPros returns zero rows for a game)
  has_expected <- !is.null(expected_matchups) && length(expected_matchups) > 0
  if ((nrow(primary) == 0 && !has_expected) || nrow(supplemental) == 0 || length(required_stats) == 0) {
    attr(primary, "supplement_rows_added") <- 0L
    attr(primary, "supplement_missing_after") <- 0L
    return(primary)
  }

  .norm_player <- function(x) {
    y <- tolower(trimws(as.character(x %||% NA_character_)))
    y <- gsub("[^a-z0-9 ]", "", y)
    y <- gsub("\\s+", " ", y)
    y
  }
  .line_key <- function(x) {
    v <- suppressWarnings(as.numeric(x))
    out <- ifelse(is.na(v), NA_character_, formatC(round(v, 3), format = "f", digits = 3))
    as.character(out)
  }

  primary <- primary %>%
    mutate(
      .matchup_key = .prop_matchup_key(home_team, away_team),
      .stat_key = tolower(as.character(stat_type)),
      .player_key = .norm_player(player_name),
      .line_key = .line_key(line),
      .book_key = tolower(trimws(as.character(bookmaker)))
    )

  supplemental <- supplemental %>%
    mutate(
      .matchup_key = .prop_matchup_key(home_team, away_team),
      .stat_key = tolower(as.character(stat_type)),
      .player_key = .norm_player(player_name),
      .line_key = .line_key(line),
      .book_key = tolower(trimws(as.character(bookmaker)))
    ) %>%
    filter(
      !is.na(.matchup_key), nzchar(.matchup_key),
      !is.na(.stat_key), .stat_key %in% required_stats,
      !is.na(.player_key), nzchar(.player_key),
      !is.na(line), !is.na(odds_over), !is.na(odds_under)
    )

  if (nrow(supplemental) == 0) {
    out <- primary %>% dplyr::select(-starts_with("."))
    attr(out, "supplement_rows_added") <- 0L
    attr(out, "supplement_missing_after") <- 0L
    return(out)
  }

  coverage_before <- primary %>%
    filter(!is.na(.matchup_key), nzchar(.matchup_key), .stat_key %in% required_stats) %>%
    distinct(.matchup_key, .stat_key)
  ## Sprint 25: include expected_matchups (from schedule) AND supplemental
  ## matchup keys so games with zero primary rows still enter the supplement
  ## universe (e.g., BettingPros returns nothing for NOP vs NY but RotoWire has rows)
  supp_matchup_keys <- supplemental %>%
    filter(!is.na(.matchup_key), nzchar(.matchup_key)) %>%
    pull(.matchup_key) %>% unique()
  matchup_keys <- sort(unique(c(
    coverage_before$.matchup_key,
    supp_matchup_keys,
    if (has_expected) as.character(expected_matchups) else character()
  )))
  matchup_keys <- matchup_keys[!is.na(matchup_keys) & nzchar(matchup_keys)]

  missing_tbl <- bind_rows(lapply(matchup_keys, function(k) {
    present <- coverage_before$.stat_key[coverage_before$.matchup_key == k]
    miss <- setdiff(required_stats, present)
    if (length(miss) == 0) return(tibble())
    tibble(.matchup_key = k, .stat_key = miss)
  }))

  if (nrow(missing_tbl) == 0) {
    out <- primary %>% dplyr::select(-starts_with("."))
    attr(out, "supplement_rows_added") <- 0L
    attr(out, "supplement_missing_after") <- 0L
    return(out)
  }

  matchup_map <- primary %>%
    filter(!is.na(.matchup_key), nzchar(.matchup_key)) %>%
    group_by(.matchup_key) %>%
    summarise(
      .event_id_primary = dplyr::first(event_id[!is.na(event_id) & nzchar(event_id)] %||% NA_character_),
      .game_id_primary = dplyr::first(game_id[!is.na(game_id) & nzchar(game_id)] %||% NA_character_),
      .home_team_primary = dplyr::first(home_team[!is.na(home_team) & nzchar(home_team)] %||% NA_character_),
      .away_team_primary = dplyr::first(away_team[!is.na(away_team) & nzchar(away_team)] %||% NA_character_),
      .commence_primary = dplyr::first(commence_time_utc[!is.na(commence_time_utc) & nzchar(commence_time_utc)] %||% NA_character_),
      .groups = "drop"
    )

  candidate <- supplemental %>%
    semi_join(missing_tbl, by = c(".matchup_key", ".stat_key")) %>%
    left_join(matchup_map, by = ".matchup_key") %>%
    mutate(
      event_id = coalesce(.event_id_primary, event_id),
      game_id = coalesce(.game_id_primary, game_id),
      home_team = coalesce(.home_team_primary, home_team),
      away_team = coalesce(.away_team_primary, away_team),
      commence_time_utc = coalesce(.commence_primary, commence_time_utc)
    ) %>%
    dplyr::select(
      -starts_with(".event_id_primary"),
      -starts_with(".game_id_primary"),
      -starts_with(".home_team_primary"),
      -starts_with(".away_team_primary"),
      -starts_with(".commence_primary")
    )

  if (nrow(candidate) == 0) {
    out <- primary %>% dplyr::select(-starts_with("."))
    attr(out, "supplement_rows_added") <- 0L
    attr(out, "supplement_missing_after") <- as.integer(nrow(missing_tbl))
    return(out)
  }

  primary <- primary %>% mutate(.merge_key = paste(.matchup_key, .player_key, .stat_key, .line_key, .book_key, sep = "|"))
  candidate <- candidate %>% mutate(.merge_key = paste(.matchup_key, .player_key, .stat_key, .line_key, .book_key, sep = "|"))
  candidate_add <- candidate %>% filter(!(.merge_key %in% primary$.merge_key))

  out <- bind_rows(primary, candidate_add) %>%
    arrange(.matchup_key, .player_key, .stat_key, line, .book_key, source) %>%
    dplyr::select(-starts_with("."))

  coverage_after <- out %>%
    mutate(
      .matchup_key = .prop_matchup_key(home_team, away_team),
      .stat_key = tolower(as.character(stat_type))
    ) %>%
    filter(!is.na(.matchup_key), nzchar(.matchup_key), .stat_key %in% required_stats) %>%
    distinct(.matchup_key, .stat_key)
  missing_after <- bind_rows(lapply(matchup_keys, function(k) {
    present <- coverage_after$.stat_key[coverage_after$.matchup_key == k]
    miss <- setdiff(required_stats, present)
    if (length(miss) == 0) return(tibble())
    tibble(.matchup_key = k, .stat_key = miss)
  }))

  attr(out, "supplement_rows_added") <- as.integer(nrow(candidate_add))
  attr(out, "supplement_missing_after") <- as.integer(nrow(missing_after))
  out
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
  .odds_api_events_store$last_team_status <- NA_integer_
  .odds_api_events_store$last_events_status <- NA_integer_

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
  .odds_api_events_store$last_events_status <- suppressWarnings(as.integer(status))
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
    resp <- tryCatch(httr::GET(u,
      httr::user_agent("Mozilla/5.0 (compatible; NBASimBot/1.0)"),
      httr::timeout(20)), error = function(e) NULL)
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
  resp <- tryCatch(httr::GET(url,
    httr::user_agent("Mozilla/5.0 (compatible; NBASimBot/1.0)"),
    httr::timeout(20)), error = function(e) NULL)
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

espn_fetch_live_player_boxscore <- function(event_id) {
  event_id <- as.character(event_id %||% "")
  if (!nzchar(event_id)) return(tibble())
  if (!requireNamespace("jsonlite", quietly = TRUE)) return(tibble())

  summary_url <- sprintf(
    "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/summary?event=%s",
    event_id
  )
  payload <- .espn_fetch_json(summary_url)
  if (is.null(payload)) return(tibble())

  box <- payload[["boxscore"]] %||% list()
  sides <- box[["players"]] %||% list()
  if (!is.list(sides) || length(sides) == 0) return(tibble())

  .pull_stat <- function(vals, labels, keys) {
    if (is.list(vals)) vals <- unlist(vals, use.names = FALSE)
    if (is.list(labels)) labels <- unlist(labels, use.names = FALSE)
    if (length(vals) == 0 || length(labels) == 0) return(NA_real_)
    idx <- which(toupper(as.character(labels)) %in% toupper(as.character(keys)))
    if (length(idx) == 0) return(NA_real_)
    suppressWarnings(as.numeric(vals[[idx[[1]]]]))
  }

  rows <- list()
  for (side in sides) {
    if (!is.list(side)) next
    team_node <- side[["team"]] %||% list()
    if (!is.list(team_node)) team_node <- list()
    team_abbr <- toupper(as.character(team_node[["abbreviation"]] %||% NA_character_))
    stat_groups <- side[["statistics"]] %||% list()
    if (!is.list(stat_groups) || length(stat_groups) == 0) next
    for (grp in stat_groups) {
      if (!is.list(grp)) next
      labels <- grp[["labels"]] %||% character()
      athletes <- grp[["athletes"]] %||% list()
      if (!is.list(athletes) || length(athletes) == 0) next
      for (a in athletes) {
        if (!is.list(a)) next
        av <- a[["athlete"]] %||% list()
        if (!is.list(av)) av <- list()
        vals <- a[["stats"]] %||% character()
        if (is.list(vals)) vals <- unlist(vals, use.names = FALSE)
        p_name <- as.character(av[["displayName"]] %||% av[["fullName"]] %||% NA_character_)
        p_id <- as.character(av[["id"]] %||% NA_character_)
        mins <- .pull_stat(vals, labels, c("MIN"))
        if (is.na(mins)) {
          min_idx <- which(toupper(as.character(labels)) == "MIN")
          if (length(min_idx) > 0) {
            mins <- .parse_minutes_to_decimal(vals[[min_idx[[1]]]])
          }
        }
        rows[[length(rows) + 1L]] <- tibble(
          player_id = p_id,
          player_name = p_name,
          team = team_abbr,
          current_points = .pull_stat(vals, labels, c("PTS", "POINTS")),
          current_rebounds = .pull_stat(vals, labels, c("REB", "REB_TOTAL", "TREB", "TOTAL REBOUNDS")),
          current_assists = .pull_stat(vals, labels, c("AST", "ASSISTS")),
          minutes_played = mins,
          status = "active"
        )
      }
    }
  }

  out <- if (length(rows) > 0) bind_rows(rows) else tibble()
  if (nrow(out) == 0) return(out)
  .safe_max_num <- function(x, fallback = NA_real_) {
    vals <- suppressWarnings(as.numeric(x))
    vals <- vals[is.finite(vals)]
    if (length(vals) == 0) return(fallback)
    max(vals, na.rm = TRUE)
  }
  out %>%
    group_by(player_id, player_name, team) %>%
    summarise(
      current_points = .safe_max_num(current_points, fallback = 0),
      current_rebounds = .safe_max_num(current_rebounds, fallback = 0),
      current_assists = .safe_max_num(current_assists, fallback = 0),
      minutes_played = .safe_max_num(minutes_played, fallback = NA_real_),
      status = "active",
      .groups = "drop"
    ) %>%
    mutate(
      current_points = ifelse(is.finite(current_points), current_points, 0),
      current_rebounds = ifelse(is.finite(current_rebounds), current_rebounds, 0),
      current_assists = ifelse(is.finite(current_assists), current_assists, 0),
      minutes_played = ifelse(is.finite(minutes_played), minutes_played, NA_real_)
    )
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
  resp <- tryCatch(httr::GET(url,
    httr::user_agent("Mozilla/5.0 (compatible; NBASimBot/1.0)"),
    httr::timeout(20)), error = function(e) NULL)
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

    ## Sprint 13: playoff series context. ESPN returns comp$series with
    ## summary + per-competitor wins. Entire block may be absent for
    ## regular-season games — all fields default to NA then.
    season_type_raw <- suppressWarnings(as.integer(ev$season$type %||% NA_integer_))
    is_playoff_game <- isTRUE(season_type_raw == 3L)
    series_block <- comp$series %||% list()
    series_game_number <- suppressWarnings(as.integer(series_block$summary %||% series_block$currentGame %||% NA_integer_))
    series_competitors <- series_block$competitors %||% list()
    .series_wins <- function(home_away) {
      w <- NA_integer_
      for (sc in series_competitors) {
        if (identical(sc$homeAway %||% "", home_away)) {
          w <- suppressWarnings(as.integer(sc$wins %||% NA_integer_))
          break
        }
      }
      w
    }
    home_series_wins <- .series_wins("home")
    away_series_wins <- .series_wins("away")
    series_type_title <- as.character(series_block$title %||% series_block$description %||% NA_character_)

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
      season_type = season_type_raw,
      is_playoffs_espn = is_playoff_game,
      series_game_number = series_game_number,
      series_home_wins = home_series_wins,
      series_away_wins = away_series_wins,
      series_title = series_type_title,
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

  .odds_api_events_store$last_props_status <- NA_integer_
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

  ## Budget guard: skip Odds API if remaining requests critically low
  if (!is.na(.odds_api_events_store$budget_remaining) &&
      .odds_api_events_store$budget_remaining <= (if (exists("ODDS_API_BUDGET_STOP_REMAINING")) ODDS_API_BUDGET_STOP_REMAINING else 10L)) {
    log_info("[ODDS_API] Budget exhausted (remaining=%d). Skipping API call.", .odds_api_events_store$budget_remaining)
    return(NULL)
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
  .odds_api_events_store$last_props_status <- suppressWarnings(as.integer(status))

  ## Log remaining quota from headers and store in budget tracker
  remaining <- httr::headers(resp)[["x-requests-remaining"]]
  used      <- httr::headers(resp)[["x-requests-used"]]
  if (!is.null(remaining)) {
    log_debug("Odds API quota: %s remaining, %s used", remaining, used)
    .odds_api_events_store$budget_remaining <- suppressWarnings(as.integer(remaining))
    .odds_api_events_store$budget_used <- suppressWarnings(as.integer(used))
    .odds_api_events_store$budget_updated_utc <- Sys.time()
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
    last_status <- suppressWarnings(as.integer(get_odds_api_last_events_status() %||% NA_integer_))
    msg <- sprintf(
      "No Odds API events found for %s. Check sport key/API key/date window or use historical backfill provider.",
      date
    )
    if (!is.na(last_status) && last_status %in% c(401L, 429L)) {
      msg <- sprintf("Odds API unavailable (status %d). Falling back to alternate prop sources.", last_status)
      .store_odds_api_events(tibble())
      return(list(props = tibble(), events = tibble(), hard_stop = FALSE, message = msg))
    }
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
    last_status <- suppressWarnings(as.integer(get_odds_api_last_props_status() %||% NA_integer_))
    msg <- sprintf("Events found for %s but no player props returned from selected bookmakers.", date)
    if (!is.na(last_status) && last_status %in% c(401L, 429L)) {
      msg <- sprintf("Odds API unavailable (status %d). Falling back to alternate prop sources.", last_status)
      return(list(props = tibble(), events = events, hard_stop = FALSE, message = msg))
    }
    if (isTRUE(allow_empty)) {
      return(list(props = tibble(), events = events, hard_stop = FALSE, message = msg))
    }
    return(list(props = NULL, events = events, hard_stop = TRUE, message = msg))
  }

  props <- bind_rows(all_props) %>%
    normalize_player_props_schema(events = events)

  keep_all_books <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES")) {
    isTRUE(INCLUDE_ALL_BOOKMAKER_LINES)
  } else {
    TRUE
  }
  if (!isTRUE(keep_all_books)) {
    ## Collapse to one line per event+player+stat+line when configured.
    props <- .select_best_book(props)
  } else {
    props <- props %>%
      distinct(
        event_id, game_id, player_name, stat_type, line,
        odds_over, odds_under, bookmaker, source, .keep_all = TRUE
      )
  }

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

  is_future_slate <- !is.na(date) && as.Date(date) > as.Date(Sys.Date())

  if (qa$has_all_books_stale && !isTRUE(live_mode) && !isTRUE(is_future_slate)) {
    msg <- sprintf(
      "All Odds API player props are stale beyond TTL (%d min). Hard stop to avoid stale market recommendations.",
      if (exists("ODDS_STALENESS_TTL_MINUTES")) ODDS_STALENESS_TTL_MINUTES else 120
    )
    return(list(props = qa$clean, events = events, hard_stop = TRUE, message = msg))
  }
  if (qa$has_all_books_stale && !isTRUE(live_mode) && isTRUE(is_future_slate)) {
    log_warn(
      "Future slate %s has stale player props beyond TTL (%d min); continuing with warning.",
      as.Date(date),
      if (exists("ODDS_STALENESS_TTL_MINUTES")) ODDS_STALENESS_TTL_MINUTES else 120
    )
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

  ## Budget guard: skip Odds API if remaining requests critically low
  if (!is.na(.odds_api_events_store$budget_remaining) &&
      .odds_api_events_store$budget_remaining <= (if (exists("ODDS_API_BUDGET_STOP_REMAINING")) ODDS_API_BUDGET_STOP_REMAINING else 10L)) {
    log_info("[ODDS_API] Budget exhausted (remaining=%d). Skipping API call.", .odds_api_events_store$budget_remaining)
    return(NULL)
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
  if (!is.null(resp)) {
    .odds_api_events_store$last_team_status <- suppressWarnings(as.integer(httr::status_code(resp)))
  }
  if (is.null(resp) || httr::status_code(resp) != 200) {
    log_warn("Team markets API returned status %s",
             if (!is.null(resp)) httr::status_code(resp) else "NULL")
    return(NULL)
  }

  remaining <- httr::headers(resp)[["x-requests-remaining"]]
  used      <- httr::headers(resp)[["x-requests-used"]]
  if (!is.null(remaining)) {
    log_info("Odds API quota remaining: %s", remaining)
    .odds_api_events_store$budget_remaining <- suppressWarnings(as.integer(remaining))
    .odds_api_events_store$budget_used <- suppressWarnings(as.integer(used))
    .odds_api_events_store$budget_updated_utc <- Sys.time()
  }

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

    ## Keep all bookmaker lines (or all available from requested books)
    for (bk in books) {
      bk_name <- as.character(bk$key %||% bk$title %||% "unknown")
      bk_update <- as.character(bk$last_update %||% NA_character_)
      for (mkt in (bk$markets %||% list())) {
        mkt_key <- mkt$key %||% ""
        mkt_type <- market_map(mkt_key)
        if (is.na(mkt_type)) next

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
      }
    }
  }

  result <- if (length(rows) > 0) bind_rows(rows) else tibble()
  if (!is.null(event_ids) && nrow(result) > 0) {
    ids <- as.character(event_ids)
    result <- result %>% filter(event_id %in% ids | game_id %in% ids)
  }
  if (nrow(result) > 0) {
    keep_all_books <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES")) {
      isTRUE(INCLUDE_ALL_BOOKMAKER_LINES)
    } else {
      TRUE
    }
    result <- result %>%
      distinct(
        event_id, game_id, market_type, side, line, odds,
        bookmaker, last_update_utc, source, .keep_all = TRUE
      )
    if (!isTRUE(keep_all_books)) {
      book_order <- if (exists("ODDS_API_BOOKMAKERS")) {
        tolower(ODDS_API_BOOKMAKERS)
      } else c("draftkings", "fanduel", "betmgm", "caesars")
      result <- result %>%
        mutate(
          .book_rank = match(tolower(bookmaker), book_order),
          .book_rank = ifelse(is.na(.book_rank), 999L, .book_rank)
        ) %>%
        group_by(event_id, game_id, market_type, side, line) %>%
        arrange(.book_rank, .by_group = TRUE) %>%
        slice(1) %>%
        ungroup() %>%
        dplyr::select(-.book_rank)
    }
  }
  log_info("Team markets: %d games loaded for %s", nrow(result), date)

  ## Cache
  tryCatch(saveRDS(result, cache_file), error = function(e) NULL)

  result
}

.parse_american_odd_string <- function(x) {
  txt <- trimws(as.character(x %||% ""))
  if (!nzchar(txt)) return(NA_real_)
  txt <- gsub("[^0-9+\\-]", "", txt)
  suppressWarnings(as.numeric(txt))
}

.parse_line_string <- function(x) {
  txt <- tolower(trimws(as.character(x %||% "")))
  if (!nzchar(txt)) return(NA_real_)
  txt <- gsub("^[ou]", "", txt)
  txt <- gsub("[^0-9+.-]", "", txt)
  suppressWarnings(as.numeric(txt))
}

## ESPN scoreboard odds (website feed) as team-market lines fallback/source.
espn_load_team_markets <- function(date = Sys.Date(), event_ids = NULL) {
  date <- as.Date(date)
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    log_warn("jsonlite required for ESPN team markets")
    return(tibble())
  }

  .first_list_or_empty <- function(x) {
    if (is.null(x) || length(x) < 1) return(list())
    x[[1]] %||% list()
  }

  date_yyyymmdd <- format(date, "%Y%m%d")
  url <- sprintf(
    "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=%s",
    date_yyyymmdd
  )
  payload <- .espn_fetch_json(url)
  events <- payload$events %||% list()
  if (length(events) == 0) return(tibble())

  abbrev_fn <- if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev else identity
  status_ts <- as.character(format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
  rows <- list()

  for (ev in events) {
    comp <- .first_list_or_empty(ev$competitions %||% list())
    odds <- .first_list_or_empty(comp$odds %||% list())
    if (length(odds) == 0) next

    competitors <- comp$competitors %||% list()
    home_name <- NA_character_
    away_name <- NA_character_
    for (c in competitors) {
      ha <- tolower(as.character(c$homeAway %||% ""))
      team_nm <- as.character(c$team$displayName %||% c$team$name %||% NA_character_)
      if (ha == "home") home_name <- team_nm
      if (ha == "away") away_name <- team_nm
    }
    home_abbr <- as.character(abbrev_fn(home_name))
    away_abbr <- as.character(abbrev_fn(away_name))

    event_id <- as.character(ev$id %||% comp$id %||% NA_character_)
    commence <- as.character(comp$date %||% ev$date %||% NA_character_)
    bookmaker <- as.character(
      odds$provider$displayName %||%
      odds$provider$name %||%
      payload$provider$displayName %||%
      "espn_odds"
    )

    ## Moneyline
    ml_home <- .parse_american_odd_string(odds$moneyline$home$close$odds %||% odds$moneyline$home$open$odds)
    ml_away <- .parse_american_odd_string(odds$moneyline$away$close$odds %||% odds$moneyline$away$open$odds)
    if (!is.na(ml_home)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = event_id, game_id = event_id, commence_time_utc = commence,
        home_team = home_abbr, away_team = away_abbr,
        market_type = "h2h", side = "home", line = NA_real_, odds = ml_home,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_scoreboard_odds"
      )
    }
    if (!is.na(ml_away)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = event_id, game_id = event_id, commence_time_utc = commence,
        home_team = home_abbr, away_team = away_abbr,
        market_type = "h2h", side = "away", line = NA_real_, odds = ml_away,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_scoreboard_odds"
      )
    }

    ## Spreads
    sp_home_line <- .parse_line_string(odds$pointSpread$home$close$line %||% odds$pointSpread$home$open$line)
    sp_home_odds <- .parse_american_odd_string(odds$pointSpread$home$close$odds %||% odds$pointSpread$home$open$odds)
    sp_away_line <- .parse_line_string(odds$pointSpread$away$close$line %||% odds$pointSpread$away$open$line)
    sp_away_odds <- .parse_american_odd_string(odds$pointSpread$away$close$odds %||% odds$pointSpread$away$open$odds)
    if (!is.na(sp_home_line) || !is.na(sp_home_odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = event_id, game_id = event_id, commence_time_utc = commence,
        home_team = home_abbr, away_team = away_abbr,
        market_type = "spreads", side = "home", line = sp_home_line, odds = sp_home_odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_scoreboard_odds"
      )
    }
    if (!is.na(sp_away_line) || !is.na(sp_away_odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = event_id, game_id = event_id, commence_time_utc = commence,
        home_team = home_abbr, away_team = away_abbr,
        market_type = "spreads", side = "away", line = sp_away_line, odds = sp_away_odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_scoreboard_odds"
      )
    }

    ## Totals
    tot_over_line <- .parse_line_string(odds$total$over$close$line %||% odds$total$over$open$line)
    tot_over_odds <- .parse_american_odd_string(odds$total$over$close$odds %||% odds$total$over$open$odds)
    tot_under_line <- .parse_line_string(odds$total$under$close$line %||% odds$total$under$open$line)
    tot_under_odds <- .parse_american_odd_string(odds$total$under$close$odds %||% odds$total$under$open$odds)
    if (!is.na(tot_over_line) || !is.na(tot_over_odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = event_id, game_id = event_id, commence_time_utc = commence,
        home_team = home_abbr, away_team = away_abbr,
        market_type = "totals", side = "over", line = tot_over_line, odds = tot_over_odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_scoreboard_odds"
      )
    }
    if (!is.na(tot_under_line) || !is.na(tot_under_odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = event_id, game_id = event_id, commence_time_utc = commence,
        home_team = home_abbr, away_team = away_abbr,
        market_type = "totals", side = "under", line = tot_under_line, odds = tot_under_odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_scoreboard_odds"
      )
    }
  }

  out <- if (length(rows) > 0) bind_rows(rows) else tibble()
  if (!is.null(event_ids) && nrow(out) > 0) {
    ids <- as.character(event_ids)
    out <- out %>% filter(event_id %in% ids | game_id %in% ids)
  }
  if (nrow(out) > 0) {
    out <- out %>%
      distinct(
        event_id, game_id, market_type, side, line, odds,
        bookmaker, source, .keep_all = TRUE
      )
  }
  out
}

.espn_pick_line_odds_node <- function(node, line_keys = c("line"), odds_keys = c("odds")) {
  x <- node %||% list()
  if (!is.list(x)) x <- list()
  candidate <- x$live %||% x$close %||% x$open %||% x

  .pick_first <- function(src, keys) {
    for (k in keys) {
      v <- src[[k]]
      if (!is.null(v) && length(v) > 0) return(v)
    }
    NA_character_
  }

  list(
    line = .parse_line_string(.pick_first(candidate, line_keys)),
    odds = .parse_american_odd_string(.pick_first(candidate, odds_keys))
  )
}

espn_load_team_markets_summary <- function(date = Sys.Date(), event_ids = NULL, schedule = NULL) {
  date <- as.Date(date)
  if (!requireNamespace("jsonlite", quietly = TRUE)) return(tibble())

  date_yyyymmdd <- format(date, "%Y%m%d")
  scoreboard_url <- sprintf(
    "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=%s",
    date_yyyymmdd
  )
  scoreboard <- .espn_fetch_json(scoreboard_url)
  events <- scoreboard$events %||% list()
  if (!is.list(events) || length(events) == 0) {
    message(sprintf("[team_markets] ESPN scoreboard returned 0 events for %s", date))
    return(tibble())
  }

  abbrev_fn <- if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev else identity
  .team_key <- function(home, away) {
    h <- toupper(trimws(as.character(home %||% NA_character_)))
    a <- toupper(trimws(as.character(away %||% NA_character_)))
    ifelse(is.na(h) | is.na(a) | !nzchar(h) | !nzchar(a), NA_character_, paste(sort(c(h, a)), collapse = "|"))
  }

  scoreboard_tbl <- bind_rows(lapply(events, function(ev) {
    comp <- (ev$competitions %||% list())[[1]] %||% list()
    competitors <- comp$competitors %||% list()
    home <- competitors[vapply(competitors, function(x) identical(tolower(as.character(x$homeAway %||% "")), "home"), logical(1))]
    away <- competitors[vapply(competitors, function(x) identical(tolower(as.character(x$homeAway %||% "")), "away"), logical(1))]
    home <- if (length(home) > 0) home[[1]] else list()
    away <- if (length(away) > 0) away[[1]] else list()
    home_abbr <- toupper(as.character(abbrev_fn(home$team$abbreviation %||% home$team$displayName %||% home$team$name %||% NA_character_)))
    away_abbr <- toupper(as.character(abbrev_fn(away$team$abbreviation %||% away$team$displayName %||% away$team$name %||% NA_character_)))
    tibble(
      event_id = as.character(ev$id %||% comp$id %||% NA_character_),
      commence_time_utc = as.character(comp$date %||% ev$date %||% NA_character_),
      home_team = home_abbr,
      away_team = away_abbr,
      .team_key = .team_key(home_abbr, away_abbr)
    )
  }))

  scoreboard_tbl <- scoreboard_tbl %>%
    filter(!is.na(event_id), nzchar(event_id), !is.na(.team_key), nzchar(.team_key))
  if (nrow(scoreboard_tbl) == 0) {
    message(sprintf("[team_markets] ESPN scoreboard: %d events parsed, 0 valid rows after filter for %s", length(events), date))
    return(tibble())
  }

  if (!is.null(schedule) && is.data.frame(schedule) && nrow(schedule) > 0 &&
      all(c("home_team", "away_team") %in% names(schedule))) {
    wanted_keys <- unique(.team_key(schedule$home_team, schedule$away_team))
    wanted_keys <- wanted_keys[!is.na(wanted_keys) & nzchar(wanted_keys)]
    if (length(wanted_keys) > 0) {
      scoreboard_tbl <- scoreboard_tbl %>% filter(.team_key %in% wanted_keys)
    }
  }

  if (!is.null(event_ids)) {
    ids <- unique(as.character(event_ids))
    ids <- ids[!is.na(ids) & nzchar(ids)]
    if (length(ids) > 0) {
      scoreboard_tbl <- scoreboard_tbl %>% filter(event_id %in% ids)
    }
  }
  if (nrow(scoreboard_tbl) == 0) return(tibble())

  status_ts <- as.character(format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
  rows <- list()
  for (i in seq_len(nrow(scoreboard_tbl))) {
    eid <- as.character(scoreboard_tbl$event_id[[i]])
    summary_url <- sprintf(
      "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/summary?event=%s",
      eid
    )
    payload <- .espn_fetch_json(summary_url)
    if (is.null(payload)) next
    pc <- payload[["pickcenter"]]
    if (!is.list(pc) || length(pc) == 0 || !is.list(pc[[1]])) next
    pick <- pc[[1]]

    bookmaker <- as.character(
      pick$provider$displayName %||%
        pick$provider$name %||%
        "espn_summary_odds"
    )

    home_team <- as.character(scoreboard_tbl$home_team[[i]])
    away_team <- as.character(scoreboard_tbl$away_team[[i]])
    commence <- as.character(scoreboard_tbl$commence_time_utc[[i]])

    ml_home <- .espn_pick_line_odds_node(pick$moneyline$home, line_keys = c("line"), odds_keys = c("odds"))$odds
    ml_away <- .espn_pick_line_odds_node(pick$moneyline$away, line_keys = c("line"), odds_keys = c("odds"))$odds
    if (is.na(ml_home)) ml_home <- .parse_american_odd_string(pick$homeTeamOdds$moneyLine %||% NA_character_)
    if (is.na(ml_away)) ml_away <- .parse_american_odd_string(pick$awayTeamOdds$moneyLine %||% NA_character_)

    sp_home <- .espn_pick_line_odds_node(pick$pointSpread$home, line_keys = c("line"), odds_keys = c("odds"))
    sp_away <- .espn_pick_line_odds_node(pick$pointSpread$away, line_keys = c("line"), odds_keys = c("odds"))
    if (is.na(sp_home$odds)) sp_home$odds <- .parse_american_odd_string(pick$homeTeamOdds$spreadOdds %||% NA_character_)
    if (is.na(sp_away$odds)) sp_away$odds <- .parse_american_odd_string(pick$awayTeamOdds$spreadOdds %||% NA_character_)

    tot_over <- .espn_pick_line_odds_node(pick$total$over, line_keys = c("line"), odds_keys = c("odds"))
    tot_under <- .espn_pick_line_odds_node(pick$total$under, line_keys = c("line"), odds_keys = c("odds"))
    if (is.na(tot_over$line)) tot_over$line <- .parse_line_string(pick$overUnder %||% NA_character_)
    if (is.na(tot_under$line)) tot_under$line <- .parse_line_string(pick$overUnder %||% NA_character_)

    if (!is.na(ml_home)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = eid, game_id = eid, commence_time_utc = commence,
        home_team = home_team, away_team = away_team,
        market_type = "h2h", side = "home", line = NA_real_, odds = ml_home,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_summary_odds"
      )
    }
    if (!is.na(ml_away)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = eid, game_id = eid, commence_time_utc = commence,
        home_team = home_team, away_team = away_team,
        market_type = "h2h", side = "away", line = NA_real_, odds = ml_away,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_summary_odds"
      )
    }
    if (!is.na(sp_home$line) || !is.na(sp_home$odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = eid, game_id = eid, commence_time_utc = commence,
        home_team = home_team, away_team = away_team,
        market_type = "spreads", side = "home", line = sp_home$line, odds = sp_home$odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_summary_odds"
      )
    }
    if (!is.na(sp_away$line) || !is.na(sp_away$odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = eid, game_id = eid, commence_time_utc = commence,
        home_team = home_team, away_team = away_team,
        market_type = "spreads", side = "away", line = sp_away$line, odds = sp_away$odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_summary_odds"
      )
    }
    if (!is.na(tot_over$line) || !is.na(tot_over$odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = eid, game_id = eid, commence_time_utc = commence,
        home_team = home_team, away_team = away_team,
        market_type = "totals", side = "over", line = tot_over$line, odds = tot_over$odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_summary_odds"
      )
    }
    if (!is.na(tot_under$line) || !is.na(tot_under$odds)) {
      rows[[length(rows) + 1L]] <- tibble(
        event_id = eid, game_id = eid, commence_time_utc = commence,
        home_team = home_team, away_team = away_team,
        market_type = "totals", side = "under", line = tot_under$line, odds = tot_under$odds,
        bookmaker = bookmaker, last_update_utc = status_ts, source = "espn_summary_odds"
      )
    }
  }

  out <- if (length(rows) > 0) bind_rows(rows) else tibble()
  if (nrow(out) == 0) {
    message(sprintf("[team_markets] ESPN summary: %d events queried, 0 market rows extracted for %s (pickcenter may be empty)", nrow(scoreboard_tbl), date))
    return(out)
  }
  out %>%
    distinct(
      event_id, game_id, market_type, side, line, odds,
      bookmaker, source, .keep_all = TRUE
    )
}

load_team_markets_multi_source <- function(date = Sys.Date(),
                                           event_ids = NULL,
                                           schedule = NULL,
                                           force_refresh = FALSE,
                                           live_mode = FALSE,
                                           sources = if (exists("GAME_LINE_SOURCES")) GAME_LINE_SOURCES else c("espn_summary", "espn", "odds_api")) {
  src_order <- unique(tolower(as.character(sources %||% c("espn_summary", "espn", "odds_api"))))
  src_order <- src_order[src_order %in% c("odds_api", "espn", "espn_summary")]
  if (length(src_order) == 0) src_order <- c("espn_summary", "espn", "odds_api")

  ## Short-TTL in-memory cache: team markets change slowly; avoids N+2 ESPN GETs every cycle.
  cache_ttl <- if (exists("TEAM_MARKETS_CACHE_TTL_SECONDS")) {
    suppressWarnings(as.numeric(TEAM_MARKETS_CACHE_TTL_SECONDS))
  } else {
    120
  }
  eid_sig <- paste(sort(unique(as.character(event_ids %||% "ALL"))), collapse = ",")
  cache_key <- paste(as.character(date), as.character(isTRUE(live_mode)),
                     paste(src_order, collapse = ","), eid_sig, sep = "|")
  ## Only cache in live_mode (purpose: avoid redundant GETs in live loop's 60s cycle).
  if (isTRUE(live_mode) && !isTRUE(force_refresh) &&
      !is.null(.team_markets_cache$data) &&
      !is.null(.team_markets_cache$timestamp) &&
      identical(.team_markets_cache$key, cache_key)) {
    age_sec <- as.numeric(difftime(Sys.time(), .team_markets_cache$timestamp, units = "secs"))
    if (is.finite(age_sec) && age_sec < cache_ttl) {
      return(.team_markets_cache$data)
    }
  }

  .norm_tm_team <- function(x) {
    vals <- as.character(x %||% NA_character_)
    vals[!nzchar(trimws(vals))] <- NA_character_
    if (exists("nba_team_to_abbrev", mode = "function")) {
      vals <- vapply(vals, function(v) {
        if (is.na(v) || !nzchar(trimws(v))) return(NA_character_)
        raw <- trimws(as.character(v))
        out <- tryCatch(as.character(nba_team_to_abbrev(raw)), error = function(e) NA_character_)
        if (length(out) == 0 || is.na(out) || !nzchar(trimws(out))) out <- raw
        toupper(trimws(as.character(out)))
      }, character(1))
    }
    vals <- toupper(trimws(vals))
    vals[!nzchar(vals)] <- NA_character_
    vals
  }

  .team_key <- function(home, away, directional = TRUE) {
    h <- .norm_tm_team(home)
    a <- .norm_tm_team(away)
    if (isTRUE(directional)) {
      return(ifelse(is.na(h) | is.na(a), NA_character_, paste0(h, "|", a)))
    }
    vapply(seq_along(h), function(i) {
      hi <- h[[i]]
      ai <- a[[i]]
      if (is.na(hi) || is.na(ai)) return(NA_character_)
      paste(sort(c(hi, ai)), collapse = "|")
    }, character(1))
  }

  .align_market_ids <- function(dat, schedule = NULL, event_ids = NULL) {
    out <- as_tibble(dat %||% tibble())
    if (nrow(out) == 0) return(out)

    if (!"event_id" %in% names(out)) out$event_id <- NA_character_
    if (!"game_id" %in% names(out)) out$game_id <- out$event_id
    if (!"home_team" %in% names(out)) out$home_team <- NA_character_
    if (!"away_team" %in% names(out)) out$away_team <- NA_character_

    out <- out %>%
      mutate(
        event_id = as.character(event_id),
        game_id = as.character(game_id),
        home_team = .norm_tm_team(home_team),
        away_team = .norm_tm_team(away_team)
      )

    if (!is.null(schedule) && nrow(schedule) > 0 &&
        all(c("game_id", "home_team", "away_team") %in% names(schedule))) {
      sch <- as_tibble(schedule) %>%
        dplyr::transmute(
          .sched_gid = as.character(game_id),
          .sched_home = .norm_tm_team(home_team),
          .sched_away = .norm_tm_team(away_team),
          .sched_key_dir = .team_key(.sched_home, .sched_away, directional = TRUE),
          .sched_key_any = .team_key(.sched_home, .sched_away, directional = FALSE)
        ) %>%
        dplyr::distinct(.sched_gid, .sched_key_dir, .sched_key_any, .keep_all = TRUE)

      gids <- unique(sch$.sched_gid)
      out <- out %>%
        mutate(
          .matched_gid = ifelse(game_id %in% gids, game_id, ifelse(event_id %in% gids, event_id, NA_character_)),
          .key_dir = .team_key(home_team, away_team, directional = TRUE),
          .key_any = .team_key(home_team, away_team, directional = FALSE)
        )

      if (any(is.na(out$.matched_gid))) {
        map_dir <- sch %>% dplyr::select(.sched_key_dir, .sched_gid) %>% dplyr::distinct()
        map_any <- sch %>% dplyr::select(.sched_key_any, .sched_gid) %>% dplyr::distinct()

        out <- out %>%
          dplyr::left_join(map_dir, by = c(".key_dir" = ".sched_key_dir")) %>%
          dplyr::mutate(.matched_gid = ifelse(is.na(.matched_gid), .sched_gid, .matched_gid)) %>%
          dplyr::select(-.sched_gid) %>%
          dplyr::left_join(map_any, by = c(".key_any" = ".sched_key_any")) %>%
          dplyr::mutate(.matched_gid = ifelse(is.na(.matched_gid), .sched_gid, .matched_gid)) %>%
          dplyr::select(-.sched_gid)
      }

      out <- out %>%
        dplyr::mutate(
          source_event_id = ifelse(is.na(event_id) | event_id == .matched_gid, NA_character_, event_id),
          event_id = ifelse(!is.na(.matched_gid), .matched_gid, event_id),
          game_id = ifelse(!is.na(.matched_gid), .matched_gid, game_id)
        ) %>%
        dplyr::select(-.matched_gid, -.key_dir, -.key_any)
    }

    if (!is.null(event_ids) && length(event_ids) > 0) {
      ids <- unique(as.character(event_ids))
      out <- out %>% dplyr::filter(event_id %in% ids | game_id %in% ids)
    }

    out
  }

  batches <- list()
  source_rows <- setNames(rep(0L, length(src_order)), src_order)
  stop_on_first_success <- if (isTRUE(live_mode) && exists("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE")) {
    isTRUE(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE)
  } else if (exists("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS")) {
    isTRUE(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS)
  } else {
    FALSE
  }
  attempted_sources <- character(0)
  for (src in src_order) {
    attempted_sources <- c(attempted_sources, src)
    dat <- switch(
      src,
      odds_api = tryCatch(
        theodds_load_team_markets(
          date = as.Date(date),
          event_ids = event_ids,
          force_refresh = isTRUE(force_refresh),
          live_mode = isTRUE(live_mode)
        ),
        error = function(e) {
          log_warn("Team markets source '%s' failed: %s", src, conditionMessage(e))
          tibble()
        }
      ),
      espn = tryCatch(
        ## ESPN event IDs differ from Odds API IDs; align by schedule after load.
        espn_load_team_markets(date = as.Date(date), event_ids = NULL),
        error = function(e) {
          log_warn("Team markets source '%s' failed: %s", src, conditionMessage(e))
          tibble()
        }
      ),
      espn_summary = tryCatch(
        espn_load_team_markets_summary(
          date = as.Date(date),
          event_ids = NULL,
          schedule = schedule
        ),
        error = function(e) {
          log_warn("Team markets source '%s' failed: %s", src, conditionMessage(e))
          tibble()
        }
      ),
      tibble()
    )
    dat <- .align_market_ids(dat, schedule = schedule, event_ids = event_ids)
    source_rows[[src]] <- if (!is.null(dat)) nrow(dat) else 0L
    if (!is.null(dat) && nrow(dat) > 0) {
      batches[[length(batches) + 1L]] <- dat
      if (isTRUE(stop_on_first_success)) {
        break
      }
    }
  }

  primary_src <- as.character(src_order[[1]])
  hit_idx <- which(source_rows > 0)
  selected_src <- if (length(hit_idx) > 0) as.character(names(source_rows)[hit_idx[[1]]]) else NA_character_
  rows_detail <- paste(sprintf("%s=%d", names(source_rows), as.integer(source_rows)), collapse = ";")
  if (length(attempted_sources) < length(src_order)) {
    skipped <- setdiff(src_order, attempted_sources)
    rows_detail <- paste0(
      rows_detail,
      sprintf("; attempted=%s", paste(attempted_sources, collapse = ",")),
      sprintf("; skipped_after_success=%s", paste(skipped, collapse = ","))
    )
  }
  ## Only attribute Odds API status when odds_api is the primary source;

  ## otherwise the 401 from odds_api is misleadingly labeled "primary_status".
  team_status <- if (primary_src == "odds_api" && "odds_api" %in% attempted_sources) {
    suppressWarnings(as.integer(get_odds_api_last_team_status() %||% NA_integer_))
  } else {
    NA_integer_
  }
  auth_401 <- !is.na(team_status) && team_status == 401L

  if (length(batches) == 0) {
    fail_status <- if (isTRUE(auth_401)) "auth_401_degraded" else "all_sources_exhausted"
    fail_severity <- if (isTRUE(auth_401)) "warning" else "critical"
    health <- list(
      requested_date = as.Date(date),
      primary_source = primary_src,
      selected_source = NA_character_,
      attempted_sources = as.character(attempted_sources),
      source_rows = as.list(as.integer(source_rows)),
      primary_status = team_status,
      status = fail_status,
      severity = fail_severity,
      detail = ifelse(is.na(team_status), rows_detail, sprintf("primary_status=%d; %s", team_status, rows_detail)),
      recovery_reason = if (isTRUE(auth_401)) "primary_auth_401_no_secondary_success" else "all_sources_exhausted",
      domain_disabled = TRUE,
      available = FALSE
    )
    .odds_api_events_store$team_market_health <- health
    log_feed_health_event(
      component = "team_markets",
      requested_date = as.Date(date),
      primary_source = primary_src,
      selected_source = NA_character_,
      severity = fail_severity,
      status = fail_status,
      detail = health$detail
    )
    out <- tibble()
    attr(out, "team_market_health") <- health
    return(out)
  }

  out <- bind_rows(batches) %>%
    distinct(
      event_id, game_id, market_type, side, line,
      bookmaker, .keep_all = TRUE
    )

  keep_all_books <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES")) {
    isTRUE(INCLUDE_ALL_BOOKMAKER_LINES)
  } else {
    TRUE
  }
  if (!isTRUE(keep_all_books)) {
    book_order <- if (exists("ODDS_API_BOOKMAKERS")) tolower(ODDS_API_BOOKMAKERS) else c("draftkings", "fanduel", "betmgm", "caesars")
    out <- out %>%
      mutate(
        .source_rank = match(tolower(as.character(source)), src_order),
        .source_rank = ifelse(is.na(.source_rank), 999L, .source_rank),
        .book_rank = match(tolower(as.character(bookmaker)), book_order),
        .book_rank = ifelse(is.na(.book_rank), 999L, .book_rank)
      ) %>%
      group_by(event_id, game_id, market_type, side, line) %>%
      arrange(.source_rank, .book_rank, .by_group = TRUE) %>%
      slice(1) %>%
      ungroup() %>%
      dplyr::select(-.source_rank, -.book_rank)
  }

  if (!is.na(selected_src) && !identical(selected_src, primary_src)) {
    health <- list(
      requested_date = as.Date(date),
      primary_source = primary_src,
      selected_source = selected_src,
      attempted_sources = as.character(attempted_sources),
      source_rows = as.list(as.integer(source_rows)),
      primary_status = team_status,
      status = "primary_unavailable_promoted_secondary",
      severity = "warning",
      detail = ifelse(is.na(team_status), rows_detail, sprintf("primary_status=%d; %s", team_status, rows_detail)),
      recovery_reason = sprintf("promoted_secondary_after_%s", primary_src),
      domain_disabled = FALSE,
      available = TRUE
    )
    .odds_api_events_store$team_market_health <- health
    log_feed_health_event(
      component = "team_markets",
      requested_date = as.Date(date),
      primary_source = primary_src,
      selected_source = selected_src,
      severity = "warning",
      status = "primary_unavailable_promoted_secondary",
      detail = health$detail
    )
  } else {
    health <- list(
      requested_date = as.Date(date),
      primary_source = primary_src,
      selected_source = selected_src %||% primary_src,
      attempted_sources = as.character(attempted_sources),
      source_rows = as.list(as.integer(source_rows)),
      primary_status = team_status,
      status = "primary_active",
      severity = "info",
      detail = rows_detail,
      recovery_reason = "primary_active",
      domain_disabled = FALSE,
      available = TRUE
    )
    .odds_api_events_store$team_market_health <- health
    log_feed_health_event(
      component = "team_markets",
      requested_date = as.Date(date),
      primary_source = primary_src,
      selected_source = selected_src %||% primary_src,
      severity = "info",
      status = "primary_active",
      detail = rows_detail
    )
  }

  attr(out, "team_market_health") <- health

  ## Store in team markets cache.
  .team_markets_cache$data <- out
  .team_markets_cache$timestamp <- Sys.time()
  .team_markets_cache$key <- cache_key

  out
}

## =============================================================================
## FALLBACK 1: RotoWire HTML Scraping
## =============================================================================

.rotowire_team_key <- function(home_abbr, away_abbr) {
  h <- toupper(trimws(as.character(home_abbr %||% "")))
  a <- toupper(trimws(as.character(away_abbr %||% "")))
  if (!nzchar(h) || !nzchar(a)) return(NA_character_)
  pair <- sort(c(h, a))
  paste(pair, collapse = "|")
}

.build_rotowire_event_map <- function(events) {
  if (is.null(events) || nrow(events) == 0) return(tibble())
  ev <- as_tibble(events)
  if (!"event_id" %in% names(ev) && "game_id" %in% names(ev)) ev$event_id <- ev$game_id
  if (!"game_id" %in% names(ev) && "event_id" %in% names(ev)) ev$game_id <- ev$event_id
  if (!all(c("event_id", "game_id", "home_team", "away_team") %in% names(ev))) return(tibble())

  to_abbr <- if (exists("nba_team_to_abbrev", mode = "function")) {
    nba_team_to_abbrev
  } else {
    function(x) toupper(as.character(x))
  }

  out <- ev %>%
    mutate(
      event_id = as.character(event_id),
      game_id = as.character(game_id),
      home_team = as.character(home_team),
      away_team = as.character(away_team),
      home_abbr = toupper(as.character(to_abbr(home_team))),
      away_abbr = toupper(as.character(to_abbr(away_team))),
      team_key = vapply(seq_len(n()), function(i) .rotowire_team_key(home_abbr[[i]], away_abbr[[i]]), character(1))
    ) %>%
    filter(!is.na(team_key), nzchar(team_key)) %>%
    distinct(team_key, .keep_all = TRUE)

  out
}

.parse_rotowire_props_html <- function(html_text,
                                       date = Sys.Date(),
                                       events = NULL) {
  date <- as.Date(date)
  if (is.null(html_text) || !nzchar(as.character(html_text))) return(NULL)
  ## Capture scrape time once for all rows (RotoWire HTML has no per-row timestamps)
  .fetch_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  stat_map <- c(
    "pts" = "points",
    "reb" = "rebounds",
    "ast" = "assists"
  )
  book_map <- c(
    "draftkings" = "draftkings",
    "fanduel" = "fanduel",
    "mgm" = "betmgm",
    "betrivers" = "betrivers",
    "caesars" = "caesars",
    "hardrock" = "hardrock",
    "thescore" = "thescore"
  )

  lines <- unlist(strsplit(as.character(html_text), "\n", fixed = TRUE), use.names = FALSE)
  if (length(lines) == 0) return(NULL)
  global_days <- unique(
    sub(
      '.*const\\s+dayNBA\\s*=\\s*"([0-9]{4}-[0-9]{2}-[0-9]{2})".*',
      "\\1",
      lines[grepl('const\\s+dayNBA\\s*=\\s*"[0-9]{4}-[0-9]{2}-[0-9]{2}"', lines, perl = TRUE)],
      perl = TRUE
    )
  )

  blocks <- list()
  i <- 1L
  while (i <= length(lines)) {
    ln <- lines[[i]]
    if (!grepl('const\\s+prop\\s*=\\s*"', ln, perl = TRUE)) {
      i <- i + 1L
      next
    }

    prop_code <- sub('.*const\\s+prop\\s*=\\s*"([^"]+)".*', "\\1", ln, perl = TRUE)
    if (!prop_code %in% names(stat_map)) {
      i <- i + 1L
      next
    }

    day_val <- NA_character_
    data_json <- NA_character_
    j <- i
    while (j <= length(lines)) {
      l2 <- lines[[j]]
      if (is.na(day_val) && grepl('const\\s+dayNBA\\s*=\\s*"[0-9]{4}-[0-9]{2}-[0-9]{2}"', l2, perl = TRUE)) {
        day_val <- sub('.*const\\s+dayNBA\\s*=\\s*"([0-9]{4}-[0-9]{2}-[0-9]{2})".*', "\\1", l2, perl = TRUE)
      }
      if (grepl('data\\s*:\\s*\\[', l2, perl = TRUE)) {
        data_json <- sub('^.*data\\s*:\\s*', "", l2, perl = TRUE)
        data_json <- sub(',\\s*$', "", data_json, perl = TRUE)
        break
      }
      if (grepl("</script>", l2, fixed = TRUE)) break
      j <- j + 1L
    }

    if (!is.na(data_json) && nzchar(data_json)) {
      blocks[[length(blocks) + 1L]] <- list(
        prop_code = prop_code,
        day = day_val,
        data_json = data_json
      )
    }
    i <- j + 1L
  }

  if (length(blocks) == 0) return(NULL)

  page_dates <- unique(na.omit(c(
    global_days,
    vapply(blocks, function(x) as.character(x$day %||% NA_character_), character(1))
  )))
  if (length(page_dates) > 0 && !as.character(date) %in% page_dates) {
    log_warn("RotoWire props date mismatch: requested=%s, page=%s", as.character(date), paste(page_dates, collapse = ","))
    return(NULL)
  }

  event_map <- .build_rotowire_event_map(events)
  join_cols <- intersect(c("team_key", "event_id", "game_id", "home_team", "away_team", "commence_time_utc"), names(event_map))
  event_mapped <- 0L
  event_total <- 0L
  out_rows <- list()

  for (blk in blocks) {
    raw <- tryCatch(
      jsonlite::fromJSON(blk$data_json, simplifyVector = TRUE),
      error = function(e) NULL
    )
    if (is.null(raw) || nrow(raw) == 0) next
    dat <- as_tibble(raw)
    if (!"name" %in% names(dat)) dat$name <- NA_character_
    if (!"firstName" %in% names(dat)) dat$firstName <- NA_character_
    if (!"lastName" %in% names(dat)) dat$lastName <- NA_character_
    if (!"gameID" %in% names(dat)) dat$gameID <- NA_character_
    prop_code <- as.character(blk$prop_code)
    stat_type <- as.character(stat_map[[prop_code]])

    for (book in names(book_map)) {
      line_col <- paste0(book, "_", prop_code)
      over_col <- paste0(line_col, "Over")
      under_col <- paste0(line_col, "Under")
      needed <- c(line_col, over_col, under_col, "team", "opp")
      if (!all(needed %in% names(dat))) next

      sub <- dat %>%
        mutate(
          .player_name = dplyr::coalesce(as.character(name), trimws(paste(as.character(firstName), as.character(lastName)))),
          .team_abbr = toupper(trimws(as.character(team))),
          .opp_raw = toupper(trimws(as.character(opp))),
          .is_away = grepl("^@", .opp_raw),
          .opp_abbr = toupper(gsub("^@", "", .opp_raw)),
          .home_abbr = ifelse(.is_away, .opp_abbr, .team_abbr),
          .away_abbr = ifelse(.is_away, .team_abbr, .opp_abbr),
          .team_key = vapply(seq_len(n()), function(k) .rotowire_team_key(.home_abbr[[k]], .away_abbr[[k]]), character(1)),
          .line = suppressWarnings(as.numeric(.data[[line_col]])),
          .over = suppressWarnings(as.numeric(.data[[over_col]])),
          .under = suppressWarnings(as.numeric(.data[[under_col]])),
          .source_game_id = as.character(gameID %||% NA_character_)
        ) %>%
        filter(
          !is.na(.line), is.finite(.line),
          !is.na(.over), is.finite(.over),
          !is.na(.under), is.finite(.under),
          !is.na(.player_name), nzchar(.player_name),
          !is.na(.team_abbr), nzchar(.team_abbr),
          !is.na(.opp_abbr), nzchar(.opp_abbr)
        )

      if (nrow(sub) == 0) next

      event_total <- event_total + nrow(sub)
      if (length(join_cols) > 0) {
        sub <- sub %>% left_join(event_map %>% dplyr::select(all_of(join_cols)), by = c(".team_key" = "team_key"))
      }
      if (!"event_id" %in% names(sub)) sub$event_id <- NA_character_
      if (!"game_id" %in% names(sub)) sub$game_id <- NA_character_
      if (!"home_team" %in% names(sub)) sub$home_team <- NA_character_
      if (!"away_team" %in% names(sub)) sub$away_team <- NA_character_
      if (!"commence_time_utc" %in% names(sub)) sub$commence_time_utc <- NA_character_

      sub <- sub %>%
        mutate(
          .mapped_event = !is.na(event_id) & nzchar(as.character(event_id)),
          game_id = ifelse(
            is.na(game_id) | !nzchar(as.character(game_id)),
            ifelse(!is.na(.source_game_id) & nzchar(.source_game_id),
                   paste0("rw_", .source_game_id),
                   paste0("rw_", format(date, "%Y%m%d"), "_", .away_abbr, "_", .home_abbr)),
            as.character(game_id)
          ),
          event_id = ifelse(is.na(event_id) | !nzchar(as.character(event_id)), as.character(game_id), as.character(event_id)),
          home_team = ifelse(is.na(home_team) | !nzchar(as.character(home_team)), .home_abbr, as.character(home_team)),
          away_team = ifelse(is.na(away_team) | !nzchar(as.character(away_team)), .away_abbr, as.character(away_team)),
          commence_time_utc = as.character(commence_time_utc),
          player_name = .player_name,
          team = .team_abbr,
          line = .line,
          odds_over = .over,
          odds_under = .under,
          stat_type = stat_type,
          bookmaker = unname(book_map[[book]]),
          source = "rotowire_scrape",
          player_id = NA_character_,
          last_update_utc = .fetch_utc
        )

      event_mapped <- event_mapped + sum(sub$.mapped_event, na.rm = TRUE)

      out_rows[[length(out_rows) + 1L]] <- sub %>%
        dplyr::select(
          event_id, game_id, commence_time_utc, home_team, away_team,
          player_id, player_name, team, stat_type, line,
          odds_over, odds_under, bookmaker, last_update_utc, source,
          .mapped_event
        )
    }
  }

  if (length(out_rows) == 0) return(NULL)
  out <- bind_rows(out_rows) %>%
    distinct(
      event_id, game_id, player_name, stat_type, line, odds_over, odds_under, bookmaker, source,
      .keep_all = TRUE
    )
  event_ids_aligned <- event_total > 0 && event_mapped > 0
  attr(out, "event_ids_aligned") <- isTRUE(event_ids_aligned)
  out %>%
    dplyr::select(-.mapped_event)
}

scrape_prop_lines_rotowire <- function(date = Sys.Date(),
                                       events = NULL,
                                       html_text = NULL) {
  date <- as.Date(date)

  ## RotoWire always serves today's lines regardless of query date.
  ## Skip the HTTP request entirely for historical dates — it always fails
  ## with a date-mismatch warning and wastes ~17s per call.
  if (is.null(html_text) && !is.na(date) && date < as.Date(Sys.Date())) {
    return(NULL)
  }

  if (is.null(html_text)) {
    if (!requireNamespace("httr", quietly = TRUE)) {
      log_warn("httr required for RotoWire scraping")
      return(NULL)
    }
    url <- "https://www.rotowire.com/betting/nba/player-props.php"
    ua <- "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"
    resp <- tryCatch(
      httr::GET(
        url,
        httr::timeout(25),
        httr::user_agent(ua),
        httr::add_headers(Accept = "text/html")
      ),
      error = function(e) {
        log_debug("RotoWire request failed: %s", conditionMessage(e))
        NULL
      }
    )
    if (is.null(resp) || httr::status_code(resp) != 200) {
      log_debug("RotoWire returned status %s",
                if (!is.null(resp)) httr::status_code(resp) else "NULL")
      return(NULL)
    }
    html_text <- httr::content(resp, "text", encoding = "UTF-8")
  }

  out <- .parse_rotowire_props_html(html_text = html_text, date = date, events = events)
  if (!is.null(out) && nrow(out) > 0) {
    log_info("Scraped %d prop lines from RotoWire", nrow(out))
    return(out)
  }
  log_info("No prop lines scraped from RotoWire")
  NULL
}

## =============================================================================
## FALLBACK 2: DraftKings HTML Scraping
## =============================================================================

scrape_prop_lines_dk <- function(date = Sys.Date()) {
  date <- as.Date(date)
  ## Capture scrape time once for all rows (DK API has no per-row update timestamps)
  .fetch_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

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
            last_update_utc = .fetch_utc,
            source = "dk_scrape"
          )
        }
      }
    }
  }

  if (length(rows) > 0) bind_rows(rows) else tibble()
}

## =============================================================================
## FALLBACK 3: CSV Import
## =============================================================================

load_prop_odds_from_csv <- function(date = Sys.Date(), path = NULL) {
  date <- as.Date(date)
  explicit_path <- !is.null(path)
  allow_undated_generic <- if (exists("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", inherits = TRUE)) {
    isTRUE(get("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", inherits = TRUE))
  } else {
    FALSE
  }

  if (is.null(path)) {
    candidates <- c(
      file.path("data", "props", sprintf("prop_lines_%s.csv", format(date, "%Y-%m-%d"))),
      file.path("data", sprintf("prop_lines_%s.csv", format(date, "%Y-%m-%d")))
    )
    if (isTRUE(allow_undated_generic)) {
      candidates <- c(candidates, file.path("data", "props", "prop_lines.csv"))
    }
    for (p in candidates) {
      if (file.exists(p)) { path <- p; break }
    }
  }

  if (is.null(path) || !file.exists(path)) {
    log_debug("No prop lines CSV found")
    return(NULL)
  }

  ## Guard against stale implicit fallback from undated generic files.
  ## Explicit path loads are allowed for manual/offline workflows.
  if (!isTRUE(explicit_path) && identical(basename(path), "prop_lines.csv") && !isTRUE(allow_undated_generic)) {
    log_warn("Skipping undated generic CSV fallback (%s); provide dated CSV or set CSV_FALLBACK_ALLOW_UNDATED_GENERIC=TRUE.", path)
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

  row_date <- NULL
  if ("date" %in% names(raw)) {
    row_date <- suppressWarnings(as.Date(raw$date))
  } else if ("game_date" %in% names(raw)) {
    row_date <- suppressWarnings(as.Date(raw$game_date))
  } else if ("commence_time_utc" %in% names(raw)) {
    ts <- suppressWarnings(as.POSIXct(raw$commence_time_utc, tz = "UTC"))
    row_date <- suppressWarnings(as.Date(format(ts, tz = "America/New_York", format = "%Y-%m-%d")))
  }
  if (!is.null(row_date)) {
    keep <- !is.na(row_date) & row_date == as.Date(date)
    raw <- raw[keep, , drop = FALSE]
    if (nrow(raw) == 0) {
      log_warn("Prop CSV rows did not match requested date %s; ignoring fallback file.", as.character(date))
      return(NULL)
    }
  } else if (!isTRUE(explicit_path)) {
    log_warn("Implicit prop CSV fallback has no date metadata; ignoring to avoid stale lines.")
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

load_prop_odds_from_snapshot <- function(date = Sys.Date(), snapshot_dir = file.path("data", "snapshots")) {
  date <- as.Date(date)
  if (is.na(date) || !dir.exists(snapshot_dir)) return(NULL)

  snap_file <- file.path(snapshot_dir, sprintf("simulation_results_%s.rds", format(date, "%Y-%m-%d")))
  if (!file.exists(snap_file)) return(NULL)

  snap <- tryCatch(readRDS(snap_file), error = function(e) NULL)
  if (is.null(snap) || length(snap) == 0) return(NULL)

  rows <- list()
  for (g in snap) {
    if (!is.list(g) || length(g) == 0) next
    props <- g[["prop_probs"]] %||% if (length(g) >= 2L && is.data.frame(g[[2]])) g[[2]] else NULL
    if (is.null(props) || !is.data.frame(props) || nrow(props) == 0) next

    game_id <- as.character(g[["game_id"]] %||% NA_character_)
    home_team_game <- as.character(g[["home_team"]] %||% NA_character_)
    away_team_game <- as.character(g[["away_team"]] %||% NA_character_)

    stat_col <- if ("stat_type" %in% names(props)) "stat_type" else if ("stat" %in% names(props)) "stat" else NA_character_
    if (is.na(stat_col)) next

    over_col <- if ("odds_over" %in% names(props)) "odds_over" else if ("over_odds" %in% names(props)) "over_odds" else NA_character_
    under_col <- if ("odds_under" %in% names(props)) "odds_under" else if ("under_odds" %in% names(props)) "under_odds" else NA_character_
    if (is.na(over_col) || is.na(under_col) || !"line" %in% names(props)) next

    n <- nrow(props)
    event_vals <- if ("event_id" %in% names(props)) as.character(props$event_id) else rep(game_id, n)
    game_vals <- if ("game_id" %in% names(props)) as.character(props$game_id) else event_vals
    commence_vals <- if ("commence_time_utc" %in% names(props)) as.character(props$commence_time_utc) else rep(NA_character_, n)
    home_vals <- if ("home_team" %in% names(props)) as.character(props$home_team) else rep(home_team_game, n)
    away_vals <- if ("away_team" %in% names(props)) as.character(props$away_team) else rep(away_team_game, n)
    pid_vals <- if ("player_id" %in% names(props)) as.character(props$player_id) else rep(NA_character_, n)
    pname_vals <- if ("player_name" %in% names(props)) as.character(props$player_name) else rep(NA_character_, n)
    team_vals <- if ("team" %in% names(props)) as.character(props$team) else rep(NA_character_, n)
    book_vals <- if ("bookmaker" %in% names(props)) as.character(props$bookmaker) else if ("sportsbook" %in% names(props)) as.character(props$sportsbook) else rep("snapshot", n)
    updated_vals <- if ("last_update_utc" %in% names(props)) as.character(props$last_update_utc) else rep(NA_character_, n)

    rows[[length(rows) + 1L]] <- tibble(
      event_id = event_vals,
      game_id = game_vals,
      commence_time_utc = commence_vals,
      home_team = home_vals,
      away_team = away_vals,
      player_id = pid_vals,
      player_name = pname_vals,
      team = team_vals,
      stat_type = tolower(as.character(props[[stat_col]])),
      line = suppressWarnings(as.numeric(props$line)),
      odds_over = suppressWarnings(as.numeric(props[[over_col]])),
      odds_under = suppressWarnings(as.numeric(props[[under_col]])),
      bookmaker = book_vals,
      last_update_utc = updated_vals,
      source = "snapshot_archive"
    )
  }

  if (length(rows) == 0) return(NULL)
  out <- bind_rows(rows) %>%
    normalize_player_props_schema(events = NULL) %>%
    filter(!is.na(line), !is.na(odds_over), !is.na(odds_under)) %>%
    mutate(
      stat = stat_type,
      over_odds = odds_over,
      under_odds = odds_under,
      sportsbook = bookmaker,
      last_update = last_update_utc
    ) %>%
    distinct(
      event_id, game_id, player_name, stat_type, line, odds_over, odds_under, bookmaker, source,
      .keep_all = TRUE
    )

  if (nrow(out) == 0) return(NULL)
  out
}

.props_local_date <- function(x, tz = if (exists("TIMEZONE")) TIMEZONE else "America/Chicago") {
  ts <- .parse_utc_time(x)
  out <- suppressWarnings(as.Date(format(ts, tz = as.character(tz %||% "America/Chicago"), format = "%Y-%m-%d")))
  out
}

.resolve_schedule_for_props <- function(date) {
  d <- as.Date(date)
  if (is.na(d)) return(tibble())
  if (!exists("provider_fetch_schedule", mode = "function")) return(tibble())
  sched <- tryCatch(
    provider_fetch_schedule(
      date = d,
      preferred = c("cache", "nba_official", "hoopr", "balldontlie")
    ),
    error = function(e) list(data = tibble())
  )
  out <- if (is.data.frame(sched)) sched else (sched$data %||% tibble())
  if (!is.data.frame(out) || nrow(out) == 0) return(tibble())
  out %>% mutate(game_date = as.Date(game_date))
}

.schedule_lookup_from_tbl <- function(schedule_tbl) {
  if (is.null(schedule_tbl) || !is.data.frame(schedule_tbl) || nrow(schedule_tbl) == 0) return(tibble())
  out <- tibble()
  if ("game_id" %in% names(schedule_tbl)) {
    out <- bind_rows(out, schedule_tbl %>% transmute(
      lookup_id = as.character(game_id),
      sched_game_date = as.Date(game_date),
      sched_home_team = as.character(home_team %||% NA_character_),
      sched_away_team = as.character(away_team %||% NA_character_)
    ))
  }
  if ("event_id" %in% names(schedule_tbl)) {
    out <- bind_rows(out, schedule_tbl %>% transmute(
      lookup_id = as.character(event_id),
      sched_game_date = as.Date(game_date),
      sched_home_team = as.character(home_team %||% NA_character_),
      sched_away_team = as.character(away_team %||% NA_character_)
    ))
  }
  out %>%
    filter(!is.na(lookup_id), nzchar(lookup_id)) %>%
    group_by(lookup_id) %>%
    summarise(
      sched_game_date = first(sched_game_date),
      sched_home_team = first(sched_home_team),
      sched_away_team = first(sched_away_team),
      .groups = "drop"
    )
}

.archive_event_lookup_from_team_markets <- function(archive_dir) {
  if (is.null(archive_dir) || !nzchar(as.character(archive_dir)) || !dir.exists(archive_dir)) {
    return(tibble())
  }
  files <- list.files(archive_dir, pattern = "^team_markets_\\d{4}-\\d{2}-\\d{2}\\.rds$", full.names = TRUE)
  if (length(files) == 0) return(tibble())

  rows <- lapply(files, function(f) {
    tm <- tryCatch(readRDS(f), error = function(e) NULL)
    if (is.null(tm) || !is.data.frame(tm) || nrow(tm) == 0) return(NULL)
    cols <- names(tm)
    id_col <- if ("event_id" %in% cols) "event_id" else if ("game_id" %in% cols) "game_id" else NA_character_
    if (is.na(id_col)) return(NULL)
    tibble(
      lookup_id = as.character(tm[[id_col]]),
      archive_commence_time_utc = as.character(if ("commence_time_utc" %in% cols) tm$commence_time_utc else if ("commence_time" %in% cols) tm$commence_time else NA_character_),
      archive_home_team = as.character(if ("home_team" %in% cols) tm$home_team else NA_character_),
      archive_away_team = as.character(if ("away_team" %in% cols) tm$away_team else NA_character_)
    ) %>%
      filter(!is.na(lookup_id), nzchar(lookup_id))
  })
  rows <- rows[!vapply(rows, is.null, logical(1))]
  if (length(rows) == 0) return(tibble())
  bind_rows(rows) %>%
    group_by(lookup_id) %>%
    summarise(
      archive_commence_time_utc = dplyr::first(archive_commence_time_utc[!is.na(archive_commence_time_utc) & nzchar(archive_commence_time_utc)], default = NA_character_),
      archive_home_team = dplyr::first(archive_home_team[!is.na(archive_home_team) & nzchar(archive_home_team)], default = NA_character_),
      archive_away_team = dplyr::first(archive_away_team[!is.na(archive_away_team) & nzchar(archive_away_team)], default = NA_character_),
      .groups = "drop"
    )
}

load_prop_odds_from_odds_api_archive <- function(date = Sys.Date(),
                                                 archive_dir = if (exists("HISTORICAL_PROP_ARCHIVE_DIR")) HISTORICAL_PROP_ARCHIVE_DIR else file.path("data", "cache", "odds_api"),
                                                 schedule_tbl = NULL) {
  date <- as.Date(date)
  if (is.na(date) || !dir.exists(archive_dir)) return(NULL)

  files <- list.files(archive_dir, pattern = "\\.rds$", full.names = TRUE)
  files <- files[!grepl("^team_markets_", basename(files), ignore.case = TRUE)]
  if (length(files) == 0) return(NULL)

  sched <- schedule_tbl %||% .resolve_schedule_for_props(date)
  sched_lookup <- .schedule_lookup_from_tbl(sched)
  archive_lookup <- .archive_event_lookup_from_team_markets(archive_dir)

  rows <- list()
  for (f in files) {
    raw <- tryCatch(readRDS(f), error = function(e) NULL)
    if (is.null(raw) || !is.data.frame(raw) || nrow(raw) == 0) next

    df <- tryCatch(normalize_player_props_schema(raw, events = NULL), error = function(e) NULL)
    if (is.null(df) || nrow(df) == 0) next

    lookup_id <- as.character(df$event_id %||% df$game_id %||% NA_character_)
    lookup_id[is.na(lookup_id) | !nzchar(lookup_id)] <- as.character(df$game_id[is.na(lookup_id) | !nzchar(lookup_id)] %||% NA_character_)
    if (!"lookup_id" %in% names(df)) df$lookup_id <- lookup_id else df$lookup_id <- as.character(df$lookup_id)

    if (nrow(sched_lookup) > 0) {
      df <- df %>%
        left_join(sched_lookup, by = c("lookup_id")) %>%
        mutate(
          home_team = coalesce(home_team, sched_home_team),
          away_team = coalesce(away_team, sched_away_team)
        )
    } else {
      df$sched_game_date <- as.Date(NA)
      df$sched_home_team <- NA_character_
      df$sched_away_team <- NA_character_
    }
    if (nrow(archive_lookup) > 0) {
      df <- df %>%
        left_join(archive_lookup, by = "lookup_id") %>%
        mutate(
          commence_time_utc = coalesce(commence_time_utc, archive_commence_time_utc),
          home_team = coalesce(home_team, archive_home_team),
          away_team = coalesce(away_team, archive_away_team)
        ) %>%
        dplyr::select(-archive_commence_time_utc, -archive_home_team, -archive_away_team)
    }

    event_date <- .props_local_date(df$commence_time_utc)
    row_date <- suppressWarnings(coalesce(event_date, as.Date(df$sched_game_date)))
    keep <- !is.na(row_date) & row_date == as.Date(date)

    if (!any(keep) && nrow(sched_lookup) > 0) {
      keep <- !is.na(df$lookup_id) & df$lookup_id %in% sched_lookup$lookup_id[sched_lookup$sched_game_date == as.Date(date)]
    }
    if (!any(keep)) next

    file_ts <- tryCatch(file.info(f)$mtime[[1]], error = function(e) NA)
    file_ts_utc <- if (is.na(file_ts)) {
      NA_character_
    } else {
      format(as.POSIXct(file_ts, tz = "UTC"), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
    }

    sub <- df[keep, , drop = FALSE] %>%
      mutate(
        last_update_utc = ifelse(is.na(last_update_utc) | !nzchar(as.character(last_update_utc)), file_ts_utc, as.character(last_update_utc)),
        source = "odds_api_archive"
      ) %>%
      filter(!is.na(line), !is.na(odds_over), !is.na(odds_under))
    if (nrow(sub) == 0) next
    rows[[length(rows) + 1L]] <- sub %>%
      dplyr::select(event_id, game_id, commence_time_utc, home_team, away_team, player_id, player_name, team, stat_type, line,
                    odds_over, odds_under, bookmaker, last_update_utc, source)
  }

  if (length(rows) == 0) return(NULL)
  out <- bind_rows(rows) %>%
    distinct(event_id, game_id, player_name, stat_type, line, odds_over, odds_under, bookmaker, .keep_all = TRUE) %>%
    mutate(
      stat = stat_type,
      over_odds = odds_over,
      under_odds = odds_under,
      sportsbook = bookmaker,
      last_update = last_update_utc
    )
  if (nrow(out) == 0) return(NULL)
  out
}

.flatten_payload_rows <- function(payload) {
  if (is.null(payload)) return(tibble())
  if (is.data.frame(payload)) return(as_tibble(payload))
  if (is.list(payload) && !is.null(payload$data) && is.data.frame(payload$data)) return(as_tibble(payload$data))
  if (is.list(payload) && !is.null(payload$data) && is.list(payload$data)) return(bind_rows(payload$data))
  if (is.list(payload)) return(bind_rows(payload))
  tibble()
}

.bettingpros_store <- new.env(parent = emptyenv())
.bettingpros_store$api_key <- NA_character_
.bettingpros_store$markets <- NULL
.bettingpros_store$books <- NULL

.bettingpros_extract_api_key_from_js <- function(js_text) {
  if (is.null(js_text) || !nzchar(as.character(js_text))) return(NA_character_)
  m <- regexec('x-api-key":"([^"]+)"', as.character(js_text), perl = TRUE)
  hit <- regmatches(as.character(js_text), m)[[1]]
  if (length(hit) < 2) return(NA_character_)
  as.character(hit[[2]])
}

.bettingpros_resolve_api_key <- function(date = Sys.Date(), force_refresh = FALSE) {
  cached <- as.character(.bettingpros_store$api_key %||% NA_character_)
  if (!isTRUE(force_refresh) && nzchar(cached) && !is.na(cached)) return(cached)

  env_key <- Sys.getenv("BETTINGPROS_PUBLIC_API_KEY", unset = "")
  if (nzchar(env_key)) {
    .bettingpros_store$api_key <- env_key
    return(env_key)
  }

  fallback <- if (exists("BETTINGPROS_PUBLIC_API_KEY")) as.character(BETTINGPROS_PUBLIC_API_KEY %||% "") else ""
  if (nzchar(fallback)) {
    .bettingpros_store$api_key <- fallback
  }

  if (!requireNamespace("httr", quietly = TRUE)) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }

  page_url <- sprintf(
    "https://www.bettingpros.com/nba/odds/player-props/points/?date=%s",
    format(as.Date(date), "%Y-%m-%d")
  )
  page_resp <- tryCatch(
    httr::GET(
      page_url,
      httr::timeout(20),
      httr::user_agent("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
    ),
    error = function(e) NULL
  )
  if (is.null(page_resp) || httr::status_code(page_resp) != 200) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }
  html <- tryCatch(httr::content(page_resp, "text", encoding = "UTF-8"), error = function(e) "")
  if (!nzchar(as.character(html))) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }

  odds_asset <- NA_character_
  odds_match <- regexec('/dist/assets/odds-[A-Za-z0-9]+\\.js', html, perl = TRUE)
  odds_hit <- regmatches(html, odds_match)[[1]]
  if (length(odds_hit) >= 1) {
    odds_asset <- as.character(odds_hit[[1]])
  }
  if (!nzchar(as.character(odds_asset))) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }

  odds_js_url <- paste0("https://www.bettingpros.com", odds_asset)
  odds_resp <- tryCatch(httr::GET(odds_js_url, httr::timeout(20)), error = function(e) NULL)
  if (is.null(odds_resp) || httr::status_code(odds_resp) != 200) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }
  odds_js <- tryCatch(httr::content(odds_resp, "text", encoding = "UTF-8"), error = function(e) "")
  if (!nzchar(as.character(odds_js))) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }

  api_asset <- NA_character_
  api_match <- regexec('\\./api-[A-Za-z0-9]+\\.js', odds_js, perl = TRUE)
  api_hit <- regmatches(odds_js, api_match)[[1]]
  if (length(api_hit) >= 1) {
    api_asset <- gsub("^\\./", "", as.character(api_hit[[1]]))
  }
  if (!nzchar(as.character(api_asset))) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }

  api_js_url <- sprintf("https://www.bettingpros.com/dist/assets/%s", api_asset)
  api_resp <- tryCatch(httr::GET(api_js_url, httr::timeout(20)), error = function(e) NULL)
  if (is.null(api_resp) || httr::status_code(api_resp) != 200) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }
  api_js <- tryCatch(httr::content(api_resp, "text", encoding = "UTF-8"), error = function(e) "")
  extracted <- .bettingpros_extract_api_key_from_js(api_js)
  if (is.na(extracted) || !nzchar(extracted)) {
    return(as.character(.bettingpros_store$api_key %||% NA_character_))
  }
  .bettingpros_store$api_key <- extracted
  extracted
}

.bettingpros_api_get <- function(path,
                                 query = list(),
                                 api_key = NULL,
                                 timeout_sec = if (exists("BETTINGPROS_TIMEOUT_SECONDS")) suppressWarnings(as.numeric(BETTINGPROS_TIMEOUT_SECONDS)) else 45) {
  if (!requireNamespace("httr", quietly = TRUE) || !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)
  if (is.null(path) || !nzchar(as.character(path))) return(NULL)
  if (is.na(timeout_sec) || !is.finite(timeout_sec) || timeout_sec <= 0) timeout_sec <- 45

  key <- as.character(api_key %||% .bettingpros_resolve_api_key())
  if (!nzchar(key) || is.na(key)) return(NULL)

  base <- if (exists("BETTINGPROS_API_BASE_URL")) as.character(BETTINGPROS_API_BASE_URL %||% "") else "https://api.bettingpros.com/v3"
  if (!nzchar(base)) base <- "https://api.bettingpros.com/v3"
  path_chr <- as.character(path)
  if (!startsWith(path_chr, "/")) path_chr <- paste0("/", path_chr)
  url <- paste0(gsub("/+$", "", base), path_chr)

  resp <- tryCatch(
    httr::GET(
      url,
      query = query,
      httr::timeout(timeout_sec),
      httr::add_headers(
        "x-api-key" = key,
        Accept = "application/json"
      )
    ),
    error = function(e) NULL
  )
  if (is.null(resp)) return(NULL)
  status <- suppressWarnings(as.integer(httr::status_code(resp)))
  if (!is.na(status) && status == 403L && is.null(api_key)) {
    refreshed <- as.character(.bettingpros_resolve_api_key(force_refresh = TRUE))
    if (nzchar(refreshed) && !is.na(refreshed) && !identical(refreshed, key)) {
      return(.bettingpros_api_get(path = path, query = query, api_key = refreshed, timeout_sec = timeout_sec))
    }
  }
  if (is.na(status) || status != 200L) {
    log_warn("BettingPros API returned status %s for %s", as.character(status %||% "NA"), path_chr)
    return(NULL)
  }
  payload <- tryCatch(
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
    error = function(e) NULL
  )
  payload
}

.bettingpros_to_iso_utc <- function(x) {
  x <- as.character(x %||% NA_character_)
  ts <- suppressWarnings(as.POSIXct(x, tz = "UTC", format = "%Y-%m-%d %H:%M:%S"))
  bad <- is.na(ts) & !is.na(x)
  if (any(bad)) {
    ts[bad] <- suppressWarnings(as.POSIXct(x[bad], tz = "UTC", format = "%Y-%m-%dT%H:%M:%SZ"))
  }
  bad <- is.na(ts) & !is.na(x)
  if (any(bad)) {
    ts[bad] <- suppressWarnings(as.POSIXct(x[bad], tz = "UTC"))
  }
  out <- ifelse(
    is.na(ts),
    NA_character_,
    format(ts, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  )
  as.character(out)
}

.bettingpros_abbrev_to_team <- function(abbrev) {
  vapply(abbrev, function(a) {
    a <- toupper(trimws(as.character(a %||% "")))
    if (!nzchar(a)) return(NA_character_)
    if (exists(".nba_team_abbrev")) {
      vals <- toupper(unname(.nba_team_abbrev))
      idx <- match(a, vals)
      if (!is.na(idx)) return(as.character(names(.nba_team_abbrev)[idx]))
    }
    a
  }, character(1), USE.NAMES = FALSE)
}

.bettingpros_books_lookup <- function(api_key = NULL, force_refresh = FALSE) {
  if (!isTRUE(force_refresh) && is.list(.bettingpros_store$books) && length(.bettingpros_store$books) > 0) {
    return(.bettingpros_store$books)
  }
  payload <- .bettingpros_api_get("/books", api_key = api_key)
  books <- payload$books %||% list()
  if (!is.list(books) || length(books) == 0) return(list())
  out <- setNames(vector("list", length(books)), rep("", length(books)))
  for (i in seq_along(books)) {
    b <- books[[i]]
    id <- as.character(b$id %||% "")
    if (!nzchar(id)) next
    nm <- as.character(b$name %||% b$display_name %||% b$short_name %||% b$slug %||% paste0("book_", id))
    out[[id]] <- nm
  }
  .bettingpros_store$books <- out
  out
}

.bettingpros_markets_lookup <- function(api_key = NULL, force_refresh = FALSE) {
  if (!isTRUE(force_refresh) && is.data.frame(.bettingpros_store$markets) && nrow(.bettingpros_store$markets) > 0) {
    return(.bettingpros_store$markets)
  }
  payload <- .bettingpros_api_get(
    "/markets",
    query = list(sport = "NBA", market_category = "player-props"),
    api_key = api_key
  )
  mk <- payload$markets %||% list()
  if (!is.list(mk) || length(mk) == 0) return(tibble())
  out <- bind_rows(lapply(mk, function(m) {
    stat <- tolower(as.character(m$stat %||% m$slug %||% NA_character_))
    tibble(
      market_id = as.character(m$id %||% NA_character_),
      slug = tolower(as.character(m$slug %||% NA_character_)),
      stat_type = dplyr::case_when(
        stat %in% c("points", "point") ~ "points",
        stat %in% c("rebounds", "rebound") ~ "rebounds",
        stat %in% c("assists", "assist") ~ "assists",
        TRUE ~ NA_character_
      ),
      category = tolower(as.character(m$category %||% NA_character_)),
      period = tolower(as.character(m$period %||% NA_character_)),
      active = isTRUE(m$active)
    )
  })) %>%
    filter(
      !is.na(market_id), nzchar(market_id),
      category == "player-props",
      period %in% c("game", "full", ""),
      stat_type %in% c("points", "rebounds", "assists")
    ) %>%
    distinct(market_id, stat_type, .keep_all = TRUE)
  .bettingpros_store$markets <- out
  out
}

.bettingpros_events_tbl <- function(date = Sys.Date(), api_key = NULL) {
  d <- as.Date(date)
  payload <- .bettingpros_api_get(
    "/events",
    query = list(sport = "NBA", date = format(d, "%Y-%m-%d")),
    api_key = api_key
  )
  events <- payload$events %||% list()
  if (!is.list(events) || length(events) == 0) return(tibble())
  out <- bind_rows(lapply(events, function(ev) {
    participants <- ev$participants %||% list()
    home_abbr <- toupper(as.character(ev$home %||% NA_character_))
    away_abbr <- toupper(as.character(ev$visitor %||% NA_character_))
    home_name <- NA_character_
    away_name <- NA_character_
    if (length(participants) > 0) {
      for (p in participants) {
        pid <- toupper(as.character(p$id %||% NA_character_))
        pname <- as.character(p$name %||% NA_character_)
        if (!is.na(pid) && pid == home_abbr && is.na(home_name)) home_name <- pname
        if (!is.na(pid) && pid == away_abbr && is.na(away_name)) away_name <- pname
      }
    }
    tibble(
      event_id = as.character(ev$id %||% NA_character_),
      game_id = as.character(ev$id %||% NA_character_),
      commence_time_utc = .bettingpros_to_iso_utc(ev$scheduled %||% NA_character_),
      home_team = coalesce(.bettingpros_abbrev_to_team(home_abbr), as.character(home_name), home_abbr),
      away_team = coalesce(.bettingpros_abbrev_to_team(away_abbr), as.character(away_name), away_abbr),
      home_team_abbrev = home_abbr,
      away_team_abbrev = away_abbr
    )
  })) %>%
    filter(!is.na(event_id), nzchar(event_id)) %>%
    distinct(event_id, .keep_all = TRUE)
  out
}

.bettingpros_pick_line <- function(lines) {
  if (!is.list(lines) || length(lines) == 0) return(NULL)
  score <- function(x) {
    a <- ifelse(isTRUE(x$active), 2L, 0L)
    m <- ifelse(isTRUE(x$main), 1L, 0L)
    as.integer(a + m)
  }
  scores <- vapply(lines, score, integer(1))
  idx <- which.max(scores)
  lines[[idx]]
}

.bettingpros_parse_offer_rows <- function(offers,
                                          events_tbl,
                                          market_lookup,
                                          books_lookup,
                                          source_tag = "bettingpros_scrape") {
  if (!is.list(offers) || length(offers) == 0) return(tibble())
  if (!is.data.frame(events_tbl) || nrow(events_tbl) == 0) return(tibble())
  if (!is.data.frame(market_lookup) || nrow(market_lookup) == 0) return(tibble())

  ## Fetch time used as timestamp fallback when BettingPros API omits updated field.
  ## Must be defined here — this is a standalone function, not a closure over
  ## load_prop_odds_from_bettingpros() where .fetch_utc was previously placed.
  .fetch_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  market_key <- setNames(as.character(market_lookup$stat_type), as.character(market_lookup$market_id))
  rows <- list()

  for (of in offers) {
    event_id <- as.character(of$event_id %||% NA_character_)
    market_id <- as.character(of$market_id %||% NA_character_)
    if (!nzchar(event_id) || is.na(event_id)) next
    stat_type <- unname(market_key[[market_id]])
    if (is.null(stat_type) || is.na(stat_type) || !nzchar(stat_type)) next

    evt <- events_tbl %>% filter(event_id == !!event_id) %>% slice(1)
    if (nrow(evt) == 0) next

    participants <- of$participants %||% list()
    participant <- if (length(participants) > 0) participants[[1]] else list()
    player_name <- as.character(participant$name %||% NA_character_)
    player_team <- as.character((participant$player %||% list())$team %||% NA_character_)
    player_id <- as.character(of$player_id %||% participant$id %||% NA_character_)

    if (!nzchar(player_name) || is.na(player_name)) next

    sel_rows <- list()
    selections <- of$selections %||% list()
    for (sel in selections) {
      side <- tolower(as.character(sel$selection %||% sel$label %||% NA_character_))
      if (!side %in% c("over", "under")) next
      books <- sel$books %||% list()
      for (bk in books) {
        line_obj <- .bettingpros_pick_line(bk$lines %||% list())
        if (is.null(line_obj)) next
        line_val <- suppressWarnings(as.numeric(line_obj$line %||% NA_real_))
        odds_val <- suppressWarnings(as.numeric(line_obj$cost %||% NA_real_))
        if (is.na(line_val) || is.na(odds_val) || !is.finite(line_val) || !is.finite(odds_val)) next
        book_id <- as.character(bk$id %||% NA_character_)
        updated_val <- .bettingpros_to_iso_utc(line_obj$updated %||% (sel$opening_line %||% list())$created %||% NA_character_)
        sel_rows[[length(sel_rows) + 1L]] <- tibble(
          side = side,
          book_id = book_id,
          line = line_val,
          odds = odds_val,
          updated = updated_val,
          link = as.character(line_obj$link %||% NA_character_)
        )
      }
    }
    if (length(sel_rows) == 0) next
    sel_tbl <- bind_rows(sel_rows) %>% filter(!is.na(book_id), nzchar(book_id))
    if (nrow(sel_tbl) == 0) next

    over_tbl <- sel_tbl %>% filter(side == "over")
    under_tbl <- sel_tbl %>% filter(side == "under")
    if (nrow(over_tbl) == 0 || nrow(under_tbl) == 0) next

    for (bid in intersect(unique(over_tbl$book_id), unique(under_tbl$book_id))) {
      o <- over_tbl %>% filter(book_id == !!bid)
      u <- under_tbl %>% filter(book_id == !!bid)
      if (nrow(o) == 0 || nrow(u) == 0) next

      common_lines <- intersect(o$line, u$line)
      if (length(common_lines) > 0) {
        line_pick <- common_lines[[1]]
        o_row <- o %>% filter(line == !!line_pick) %>% slice(1)
        u_row <- u %>% filter(line == !!line_pick) %>% slice(1)
      } else {
        cross <- expand.grid(oi = seq_len(nrow(o)), ui = seq_len(nrow(u)))
        if (nrow(cross) == 0) next
        diffs <- abs(o$line[cross$oi] - u$line[cross$ui])
        idx <- which.min(diffs)
        o_row <- o[cross$oi[[idx]], , drop = FALSE]
        u_row <- u[cross$ui[[idx]], , drop = FALSE]
        line_pick <- suppressWarnings(as.numeric(o_row$line[[1]]))
      }

      update_candidates <- .bettingpros_to_iso_utc(c(o_row$updated[[1]], u_row$updated[[1]]))
      update_candidates <- update_candidates[!is.na(update_candidates) & nzchar(update_candidates)]
      ## Default to fetch time so is_stale reflects actual line age, not missing-timestamp state
      last_update_utc <- .fetch_utc
      if (length(update_candidates) > 0) {
        upd_ts <- suppressWarnings(as.POSIXct(update_candidates, tz = "UTC", format = "%Y-%m-%dT%H:%M:%SZ"))
        upd_ts <- upd_ts[!is.na(upd_ts)]
        if (length(upd_ts) > 0) {
          last_update_utc <- format(max(upd_ts), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
        }
      }
      ## Capture opening line creation time when available (for CLV analysis)
      opening_created_raw <- (sel$opening_line %||% list())$created %||% NA_character_
      line_opened_utc <- .bettingpros_to_iso_utc(opening_created_raw)

      book_name <- if (length(books_lookup[[bid]]) > 0 && nzchar(as.character(books_lookup[[bid]]))) {
        as.character(books_lookup[[bid]])
      } else {
        paste0("book_", bid)
      }

      rows[[length(rows) + 1L]] <- tibble(
        event_id = event_id,
        game_id = as.character(evt$game_id[[1]] %||% event_id),
        commence_time_utc = as.character(evt$commence_time_utc[[1]] %||% NA_character_),
        home_team = as.character(evt$home_team[[1]] %||% NA_character_),
        away_team = as.character(evt$away_team[[1]] %||% NA_character_),
        player_id = player_id,
        player_name = player_name,
        team = toupper(as.character(player_team %||% NA_character_)),
        stat_type = stat_type,
        line = suppressWarnings(as.numeric(line_pick)),
        odds_over = suppressWarnings(as.numeric(o_row$odds[[1]])),
        odds_under = suppressWarnings(as.numeric(u_row$odds[[1]])),
        bookmaker = book_name,
        last_update_utc = as.character(last_update_utc),
        line_opened_utc = as.character(line_opened_utc),
        source = source_tag
      )
    }
  }

  if (length(rows) == 0) return(tibble())
  bind_rows(rows) %>%
    filter(!is.na(line), !is.na(odds_over), !is.na(odds_under)) %>%
    distinct(event_id, player_name, stat_type, line, bookmaker, .keep_all = TRUE)
}

load_prop_odds_from_bettingpros <- function(date = Sys.Date(),
                                            api_key = NULL,
                                            book_id = if (exists("BETTINGPROS_BOOK_ID")) as.character(BETTINGPROS_BOOK_ID %||% "") else "",
                                            timeout_sec = if (exists("BETTINGPROS_TIMEOUT_SECONDS")) suppressWarnings(as.numeric(BETTINGPROS_TIMEOUT_SECONDS)) else 45,
                                            request_delay_sec = if (exists("BETTINGPROS_REQUEST_DELAY_SECONDS")) suppressWarnings(as.numeric(BETTINGPROS_REQUEST_DELAY_SECONDS)) else 0,
                                            max_pages_per_market = if (exists("BETTINGPROS_MAX_PAGES_PER_MARKET")) suppressWarnings(as.integer(BETTINGPROS_MAX_PAGES_PER_MARKET)) else 40L) {
  d <- as.Date(date)
  if (is.na(d)) return(NULL)
  if (is.na(timeout_sec) || !is.finite(timeout_sec) || timeout_sec <= 0) timeout_sec <- 45
  if (is.na(request_delay_sec) || !is.finite(request_delay_sec) || request_delay_sec < 0) request_delay_sec <- 0
  if (is.na(max_pages_per_market) || max_pages_per_market < 1L) max_pages_per_market <- 40L
  ## Capture fetch time as fallback when API does not provide per-row update timestamps
  .fetch_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  key <- as.character(api_key %||% .bettingpros_resolve_api_key(date = d))
  if (!nzchar(key) || is.na(key)) return(NULL)

  events_tbl <- .bettingpros_events_tbl(d, api_key = key)
  if (!is.data.frame(events_tbl) || nrow(events_tbl) == 0) return(NULL)

  market_lookup <- .bettingpros_markets_lookup(api_key = key)
  if (!is.data.frame(market_lookup) || nrow(market_lookup) == 0) return(NULL)
  market_lookup <- market_lookup %>%
    filter(stat_type %in% c("points", "rebounds", "assists")) %>%
    distinct(market_id, stat_type, .keep_all = TRUE)
  if (nrow(market_lookup) == 0) return(NULL)

  books_lookup <- .bettingpros_books_lookup(api_key = key)
  event_ids <- unique(as.character(events_tbl$event_id))
  event_ids <- event_ids[!is.na(event_ids) & nzchar(event_ids)]
  if (length(event_ids) == 0) return(NULL)
  event_id_query <- paste(event_ids, collapse = ":")
  offers_limit <- if (exists("BETTINGPROS_OFFERS_PAGE_LIMIT")) suppressWarnings(as.integer(BETTINGPROS_OFFERS_PAGE_LIMIT)) else 10L
  if (is.na(offers_limit) || offers_limit < 1L || offers_limit > 10L) offers_limit <- 10L

  out_rows <- list()
  for (i in seq_len(nrow(market_lookup))) {
    market_id <- as.character(market_lookup$market_id[[i]])
    stat_type <- as.character(market_lookup$stat_type[[i]])
    if (!nzchar(market_id) || !nzchar(stat_type)) next

    page <- 1L
    repeat {
      query <- list(
        sport = "NBA",
        market_id = market_id,
        event_id = event_id_query,
        limit = as.integer(offers_limit),
        page = as.integer(page)
      )
      if (!is.na(book_id) && nzchar(book_id)) {
        query$book_id <- as.character(book_id)
      }

      payload <- .bettingpros_api_get(
        "/offers",
        query = query,
        api_key = key,
        timeout_sec = timeout_sec
      )
      offers <- payload$offers %||% list()
      if (!is.list(offers) || length(offers) == 0) break

      parsed <- .bettingpros_parse_offer_rows(
        offers = offers,
        events_tbl = events_tbl,
        market_lookup = market_lookup,
        books_lookup = books_lookup,
        source_tag = "bettingpros_scrape"
      )
      if (is.data.frame(parsed) && nrow(parsed) > 0) {
        out_rows[[length(out_rows) + 1L]] <- parsed
      }

      total_pages <- suppressWarnings(as.integer(payload$`_pagination`$total_pages %||% NA_integer_))
      if (is.na(total_pages) || page >= total_pages || page >= max_pages_per_market) break
      page <- page + 1L
      if (request_delay_sec > 0) Sys.sleep(request_delay_sec)
    }
  }

  if (length(out_rows) == 0) return(NULL)
  out <- bind_rows(out_rows) %>%
    normalize_player_props_schema(events = events_tbl) %>%
    filter(!is.na(line), !is.na(odds_over), !is.na(odds_under)) %>%
    mutate(
      source = "bettingpros_scrape",
      stat = stat_type,
      over_odds = odds_over,
      under_odds = odds_under,
      sportsbook = bookmaker,
      last_update = last_update_utc
    ) %>%
    distinct(event_id, player_name, stat_type, line, bookmaker, .keep_all = TRUE)
  if (nrow(out) == 0) return(NULL)
  out
}

load_prop_odds_from_prop_odds_api <- function(date = Sys.Date(),
                                              api_key = if (exists("PROP_ODDS_API_KEY")) PROP_ODDS_API_KEY else Sys.getenv("PROP_ODDS_API_KEY", unset = "")) {
  date <- as.Date(date)
  if (is.na(date) || !nzchar(api_key %||% "")) return(NULL)
  if (!requireNamespace("httr", quietly = TRUE) || !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)

  base_urls <- c(
    sprintf("https://api.prop-odds.com/beta/player-props/nba?date=%s", format(date, "%Y-%m-%d")),
    sprintf("https://api.prop-odds.com/beta/odds/nba/player-props?date=%s", format(date, "%Y-%m-%d"))
  )

  payload <- NULL
  for (u in base_urls) {
    resp <- tryCatch(
      httr::GET(
        u,
        httr::timeout(25),
        httr::add_headers(
          Authorization = paste("Bearer", api_key),
          "x-api-key" = api_key,
          Accept = "application/json"
        )
      ),
      error = function(e) NULL
    )
    if (is.null(resp) || httr::status_code(resp) != 200) next
    payload <- tryCatch(
      jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
      error = function(e) NULL
    )
    if (!is.null(payload)) break
  }
  if (is.null(payload)) return(NULL)

  raw <- .flatten_payload_rows(payload)
  if (nrow(raw) == 0) return(NULL)
  names(raw) <- tolower(names(raw))

  out <- raw %>%
    transmute(
      event_id = as.character(if ("event_id" %in% names(raw)) event_id else if ("game_id" %in% names(raw)) game_id else NA_character_),
      game_id = as.character(if ("game_id" %in% names(raw)) game_id else event_id),
      commence_time_utc = as.character(if ("commence_time_utc" %in% names(raw)) commence_time_utc else if ("start_time_utc" %in% names(raw)) start_time_utc else NA_character_),
      home_team = as.character(if ("home_team" %in% names(raw)) home_team else NA_character_),
      away_team = as.character(if ("away_team" %in% names(raw)) away_team else NA_character_),
      player_id = as.character(if ("player_id" %in% names(raw)) player_id else NA_character_),
      player_name = as.character(if ("player_name" %in% names(raw)) player_name else if ("player" %in% names(raw)) player else NA_character_),
      team = as.character(if ("team" %in% names(raw)) team else NA_character_),
      stat_type = tolower(as.character(if ("stat_type" %in% names(raw)) stat_type else if ("stat" %in% names(raw)) stat else NA_character_)),
      line = suppressWarnings(as.numeric(if ("line" %in% names(raw)) line else if ("value" %in% names(raw)) value else NA_real_)),
      odds_over = suppressWarnings(as.numeric(if ("odds_over" %in% names(raw)) odds_over else if ("over_odds" %in% names(raw)) over_odds else NA_real_)),
      odds_under = suppressWarnings(as.numeric(if ("odds_under" %in% names(raw)) odds_under else if ("under_odds" %in% names(raw)) under_odds else NA_real_)),
      bookmaker = as.character(if ("bookmaker" %in% names(raw)) bookmaker else if ("sportsbook" %in% names(raw)) sportsbook else "prop_odds"),
      last_update_utc = as.character(if ("last_update_utc" %in% names(raw)) last_update_utc else if ("updated_utc" %in% names(raw)) updated_utc else NA_character_),
      source = "prop_odds_api"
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
  if (nrow(out) == 0) return(NULL)
  out
}

load_prop_odds_from_sportsdataio_api <- function(date = Sys.Date(),
                                                 api_key = if (exists("SPORTSDATAIO_API_KEY")) SPORTSDATAIO_API_KEY else Sys.getenv("SPORTSDATAIO_API_KEY", unset = ""),
                                                 endpoint_template = if (exists("SPORTSDATAIO_PLAYER_PROPS_URL")) SPORTSDATAIO_PLAYER_PROPS_URL else "https://api.sportsdata.io/v3/nba/odds/json/PlayerPropsByDate/{date}") {
  date <- as.Date(date)
  if (is.na(date) || !nzchar(api_key %||% "")) return(NULL)
  if (!requireNamespace("httr", quietly = TRUE) || !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)

  endpoint <- gsub("\\{date\\}", format(date, "%Y-%m-%d"), as.character(endpoint_template))
  resp <- tryCatch(
    httr::GET(
      endpoint,
      httr::timeout(25),
      httr::add_headers(
        "Ocp-Apim-Subscription-Key" = api_key,
        Accept = "application/json"
      )
    ),
    error = function(e) NULL
  )
  if (is.null(resp) || httr::status_code(resp) != 200) return(NULL)
  payload <- tryCatch(
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = TRUE),
    error = function(e) NULL
  )
  raw <- .flatten_payload_rows(payload)
  if (nrow(raw) == 0) return(NULL)
  names(raw) <- tolower(names(raw))

  out <- raw %>%
    transmute(
      event_id = as.character(if ("gameid" %in% names(raw)) gameid else if ("event_id" %in% names(raw)) event_id else NA_character_),
      game_id = as.character(if ("gameid" %in% names(raw)) gameid else if ("game_id" %in% names(raw)) game_id else event_id),
      commence_time_utc = as.character(if ("date" %in% names(raw)) date else if ("commence_time_utc" %in% names(raw)) commence_time_utc else NA_character_),
      home_team = as.character(if ("hometeam" %in% names(raw)) hometeam else if ("home_team" %in% names(raw)) home_team else NA_character_),
      away_team = as.character(if ("awayteam" %in% names(raw)) awayteam else if ("away_team" %in% names(raw)) away_team else NA_character_),
      player_id = as.character(if ("playerid" %in% names(raw)) playerid else if ("player_id" %in% names(raw)) player_id else NA_character_),
      player_name = as.character(if ("playername" %in% names(raw)) playername else if ("player_name" %in% names(raw)) player_name else NA_character_),
      team = as.character(if ("team" %in% names(raw)) team else if ("teamabbreviation" %in% names(raw)) teamabbreviation else NA_character_),
      stat_type = tolower(as.character(if ("bettingmarkettype" %in% names(raw)) bettingmarkettype else if ("stat_type" %in% names(raw)) stat_type else NA_character_)),
      line = suppressWarnings(as.numeric(if ("bettingline" %in% names(raw)) bettingline else if ("line" %in% names(raw)) line else NA_real_)),
      odds_over = suppressWarnings(as.numeric(if ("overpayout" %in% names(raw)) overpayout else if ("odds_over" %in% names(raw)) odds_over else if ("over_odds" %in% names(raw)) over_odds else NA_real_)),
      odds_under = suppressWarnings(as.numeric(if ("underpayout" %in% names(raw)) underpayout else if ("odds_under" %in% names(raw)) odds_under else if ("under_odds" %in% names(raw)) under_odds else NA_real_)),
      bookmaker = as.character(if ("sportsbook" %in% names(raw)) sportsbook else if ("bookmaker" %in% names(raw)) bookmaker else "sportsdataio"),
      last_update_utc = as.character(if ("created" %in% names(raw)) created else if ("last_update_utc" %in% names(raw)) last_update_utc else NA_character_),
      source = "sportsdataio_api"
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
  if (nrow(out) == 0) return(NULL)
  out
}

backfill_historical_prop_lines <- function(start_date,
                                           end_date,
                                           cache_dir = file.path("data", "cache"),
                                           source_order = if (exists("HISTORICAL_PROP_SOURCES")) HISTORICAL_PROP_SOURCES else c("bettingpros_scrape", "odds_api_archive", "rotowire_scrape"),
                                           rate_limit_seconds = if (exists("HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS")) suppressWarnings(as.numeric(HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS)) else 0) {
  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  if (is.na(start_date) || is.na(end_date) || end_date < start_date) {
    return(tibble(date = as.Date(character()), status = character(), source = character(), rows = integer(), cache_file = character()))
  }
  if (is.na(rate_limit_seconds) || rate_limit_seconds < 0) rate_limit_seconds <- 0
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  source_order <- tolower(as.character(source_order))
  if (!nzchar(if (exists("PROP_ODDS_API_KEY")) as.character(PROP_ODDS_API_KEY %||% "") else Sys.getenv("PROP_ODDS_API_KEY", unset = ""))) {
    source_order <- setdiff(source_order, "prop_odds_api")
  }
  if (!nzchar(if (exists("SPORTSDATAIO_API_KEY")) as.character(SPORTSDATAIO_API_KEY %||% "") else Sys.getenv("SPORTSDATAIO_API_KEY", unset = ""))) {
    source_order <- setdiff(source_order, "sportsdataio_api")
  }
  if (!nzchar(if (exists("ODDS_API_KEY")) as.character(ODDS_API_KEY %||% "") else Sys.getenv("ODDS_API_KEY", unset = ""))) {
    source_order <- setdiff(source_order, "odds_api")
  }
  if (length(source_order) == 0) {
    source_order <- c("bettingpros_scrape", "odds_api_archive", "rotowire_scrape")
  }

  dates <- seq.Date(start_date, end_date, by = "day")
  out_rows <- list()

  for (d in dates) {
    d <- as.Date(d, origin = "1970-01-01")
    cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(d, "%Y-%m-%d")))
    existing <- if (file.exists(cache_file)) tryCatch(readRDS(cache_file), error = function(e) NULL) else NULL
    existing_n <- if (is.data.frame(existing)) nrow(existing) else 0L
    existing_source <- if (is.data.frame(existing) && "source" %in% names(existing)) {
      unique(tolower(as.character(existing$source)))
    } else {
      character(0)
    }
    if (existing_n > 0) {
      out_rows[[length(out_rows) + 1L]] <- tibble(
        date = d,
        status = "kept_existing_real",
        source = if (length(existing_source) > 0) paste(existing_source, collapse = "|") else NA_character_,
        rows = as.integer(existing_n),
        cache_file = cache_file
      )
      next
    }

    selected <- NA_character_
    result <- NULL
    for (src in tolower(as.character(source_order))) {
      result <- tryCatch({
        if (identical(src, "odds_api_archive")) {
          load_prop_odds_from_odds_api_archive(d)
        } else if (identical(src, "bettingpros_scrape")) {
          load_prop_odds_from_bettingpros(d)
        } else if (identical(src, "prop_odds_api")) {
          load_prop_odds_from_prop_odds_api(d)
        } else if (identical(src, "sportsdataio_api")) {
          load_prop_odds_from_sportsdataio_api(d)
        } else if (identical(src, "rotowire_scrape")) {
          scrape_prop_lines_rotowire(date = d, events = NULL)
        } else if (identical(src, "snapshot_archive")) {
          load_prop_odds_from_snapshot(d)
        } else if (identical(src, "csv")) {
          load_prop_odds_from_csv(d)
        } else if (identical(src, "draftkings_scrape")) {
          scrape_prop_lines_dk(d)
        } else {
          NULL
        }
      }, error = function(e) NULL)

      if (!is.null(result) && is.data.frame(result) && nrow(result) > 0) {
        selected <- src
        break
      }
      if (rate_limit_seconds > 0) Sys.sleep(rate_limit_seconds)
    }

    if (is.null(result) || !is.data.frame(result) || nrow(result) == 0) {
      out_rows[[length(out_rows) + 1L]] <- tibble(
        date = d,
        status = "no_data",
        source = NA_character_,
        rows = 0L,
        cache_file = cache_file
      )
      next
    }

    norm <- normalize_player_props_schema(result, events = NULL) %>%
      filter(!is.na(line), !is.na(odds_over), !is.na(odds_under)) %>%
      mutate(
        source = ifelse(is.na(source) | !nzchar(as.character(source)), selected, as.character(source)),
        stat = stat_type,
        over_odds = odds_over,
        under_odds = odds_under,
        sportsbook = bookmaker,
        last_update = last_update_utc
      ) %>%
      distinct(event_id, game_id, player_name, stat_type, line, odds_over, odds_under, bookmaker, source, .keep_all = TRUE)

    if (nrow(norm) == 0) {
      out_rows[[length(out_rows) + 1L]] <- tibble(
        date = d,
        status = "no_valid_rows",
        source = selected,
        rows = 0L,
        cache_file = cache_file
      )
      next
    }

    saveRDS(norm, cache_file)
    out_rows[[length(out_rows) + 1L]] <- tibble(
      date = d,
      status = ifelse(existing_n > 0, "replaced", "created"),
      source = selected,
      rows = as.integer(nrow(norm)),
      cache_file = cache_file
    )
    if (rate_limit_seconds > 0) Sys.sleep(rate_limit_seconds)
  }

  bind_rows(out_rows)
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
  selected_source <- NA_character_
  attempt_rows <- list()
  api_key <- if (exists("ODDS_API_KEY")) ODDS_API_KEY else Sys.getenv("ODDS_API_KEY", unset = "")

  is_historical <- !is.na(date) && date < as.Date(Sys.Date())
  source_order <- if (is_historical && exists("HISTORICAL_PROP_SOURCES")) {
    tolower(as.character(HISTORICAL_PROP_SOURCES))
  } else if (isTRUE(live_mode) && exists("LIVE_PROP_LINE_SOURCES")) {
    tolower(as.character(LIVE_PROP_LINE_SOURCES))
  } else if (exists("PROP_LINE_SOURCES")) {
    tolower(as.character(PROP_LINE_SOURCES))
  } else {
    c("bettingpros_scrape", "rotowire_scrape", "draftkings_scrape", "odds_api", "csv")
  }
  ## Only real sources allowed — no snapshot_archive
  real_sources <- c("bettingpros_scrape", "rotowire_scrape", "odds_api", "draftkings_scrape", "csv", "odds_api_archive", "prop_odds_api", "sportsdataio_api")
  source_order <- source_order[source_order %in% real_sources]
  ## Historical dates: live scrapers (RotoWire/BettingPros/DK) always return today's
  ## lines and fail with date-mismatch. Default to cache/csv only for past dates.
  if (length(source_order) == 0) {
    source_order <- if (is_historical) {
      c("csv")
    } else {
      c("bettingpros_scrape", "rotowire_scrape", "draftkings_scrape", "odds_api", "csv")
    }
  }
  primary_source <- as.character(source_order[[1]])

  add_attempt <- function(source, status, rows = 0L, detail = NA_character_) {
    attempt_rows[[length(attempt_rows) + 1L]] <<- tibble(
      source = as.character(source),
      status = as.character(status),
      rows = suppressWarnings(as.integer(rows %||% 0L)),
      detail = as.character(detail %||% NA_character_)
    )
  }

  for (src in source_order) {
    ## Circuit breaker: skip source if tripped
    if (.cb_is_open(src)) {
      if (exists("log_info", mode = "function")) {
        log_info("Circuit breaker open for source '%s' — skipping (cooldown active)", src)
      }
      add_attempt(src, "circuit_breaker_open", 0L, "skipped by circuit breaker")
      next
    }

    if (identical(src, "bettingpros_scrape")) {
      log_info("Trying BettingPros props source...")
      bp_rows <- tryCatch(load_prop_odds_from_bettingpros(date = date), error = function(e) {
        log_warn("BettingPros props source failed: %s", conditionMessage(e))
        .cb_record_failure(src)
        NULL
      })
      bp_n <- if (!is.null(bp_rows)) nrow(bp_rows) else 0L
      add_attempt(src, ifelse(bp_n > 0, "ok", "no_rows"), bp_n, NA_character_)
      if (!is.null(bp_rows) && bp_n > 0) {
        .cb_record_success(src)
        result <- bp_rows
        selected_source <- src
        break
      }
      if (is.null(bp_rows)) .cb_record_failure(src)
      next
    }

    if (identical(src, "prop_odds_api")) {
      log_info("Trying Prop Odds API...")
      pa_rows <- tryCatch(load_prop_odds_from_prop_odds_api(date = date), error = function(e) {
        log_warn("Prop Odds API failed: %s", conditionMessage(e))
        .cb_record_failure(src)
        NULL
      })
      pa_n <- if (!is.null(pa_rows)) nrow(pa_rows) else 0L
      pa_status <- if (!nzchar(if (exists("PROP_ODDS_API_KEY")) as.character(PROP_ODDS_API_KEY %||% "") else "")) "skipped_no_api_key" else ifelse(pa_n > 0, "ok", "no_rows")
      add_attempt(src, pa_status, pa_n, NA_character_)
      if (!is.null(pa_rows) && pa_n > 0) {
        .cb_record_success(src)
        result <- pa_rows
        selected_source <- src
        break
      }
      next
    }

    if (identical(src, "sportsdataio_api")) {
      log_info("Trying SportsDataIO API...")
      sd_rows <- tryCatch(load_prop_odds_from_sportsdataio_api(date = date), error = function(e) {
        log_warn("SportsDataIO API failed: %s", conditionMessage(e))
        .cb_record_failure(src)
        NULL
      })
      sd_n <- if (!is.null(sd_rows)) nrow(sd_rows) else 0L
      sd_status <- if (!nzchar(if (exists("SPORTSDATAIO_API_KEY")) as.character(SPORTSDATAIO_API_KEY %||% "") else "")) "skipped_no_api_key" else ifelse(sd_n > 0, "ok", "no_rows")
      add_attempt(src, sd_status, sd_n, NA_character_)
      if (!is.null(sd_rows) && sd_n > 0) {
        .cb_record_success(src)
        result <- sd_rows
        selected_source <- src
        break
      }
      next
    }

    if (identical(src, "odds_api_archive")) {
      log_info("Trying historical odds archive...")
      arch_rows <- tryCatch(load_prop_odds_from_odds_api_archive(date = date), error = function(e) {
        log_warn("Odds archive load failed: %s", conditionMessage(e))
        .cb_record_failure(src)
        NULL
      })
      arch_n <- if (!is.null(arch_rows)) nrow(arch_rows) else 0L
      add_attempt(src, ifelse(arch_n > 0, "ok", "no_rows"), arch_n, NA_character_)
      if (!is.null(arch_rows) && arch_n > 0) {
        .cb_record_success(src)
        result <- arch_rows
        selected_source <- src
        break
      }
      next
    }

    if (identical(src, "rotowire_scrape")) {
      log_info("Trying RotoWire scraping...")
      map_events <- tryCatch(get_odds_api_events(), error = function(e) NULL)
      if ((is.null(map_events) || nrow(map_events) == 0) && nzchar(api_key %||% "")) {
        map_events <- tryCatch(theodds_list_events(date = date, api_key = api_key), error = function(e) NULL)
        if (!is.null(map_events) && nrow(map_events) > 0) {
          tryCatch(.store_odds_api_events(map_events), error = function(e) NULL)
        }
      }
      rw_rows <- tryCatch(
        scrape_prop_lines_rotowire(date = date, events = map_events),
        error = function(e) {
          log_warn("RotoWire scrape failed: %s", conditionMessage(e))
          .cb_record_failure(src)
          NULL
        }
      )
      rw_n <- if (!is.null(rw_rows)) nrow(rw_rows) else 0L
      add_attempt(src, ifelse(rw_n > 0, "ok", "no_rows"), rw_n, NA_character_)
      if (!is.null(rw_rows) && rw_n > 0) {
        .cb_record_success(src)
        result <- rw_rows
        selected_source <- src
        break
      }
      next
    }

    if (identical(src, "odds_api")) {
      if (!nzchar(api_key %||% "")) {
        add_attempt(src, "skipped_no_api_key", 0L, "ODDS_API_KEY not set")
        next
      }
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
          .cb_record_failure(src)
          list(props = NULL, events = NULL, hard_stop = FALSE, message = conditionMessage(e))
        }
      )
      if (isTRUE(api_result$hard_stop)) {
        msg <- api_result$message %||% "Odds API quality gate failed"
        add_attempt(src, "hard_stop", 0L, msg)
        .cb_record_failure(src)
        if (isTRUE(live_mode) || isTRUE(allow_empty)) {
          log_warn("Odds API quality gate in live mode: %s", msg)
        } else {
          stop(sprintf("[HARD_STOP] %s", msg))
        }
      } else {
        odds_rows <- api_result$props %||% tibble()
        add_attempt(src, ifelse(nrow(odds_rows) > 0, "ok", "no_rows"), nrow(odds_rows), api_result$message %||% NA_character_)
        if (nrow(odds_rows) > 0) {
          .cb_record_success(src)
          result <- odds_rows
          selected_source <- src
          break
        }
      }
      next
    }

    if (identical(src, "draftkings_scrape")) {
      log_info("Trying DraftKings scraping...")
      dk_rows <- tryCatch(scrape_prop_lines_dk(date), error = function(e) {
        log_warn("DraftKings scrape failed: %s", conditionMessage(e))
        .cb_record_failure(src)
        NULL
      })
      dk_n <- if (!is.null(dk_rows)) nrow(dk_rows) else 0L
      add_attempt(src, ifelse(dk_n > 0, "ok", "no_rows"), dk_n, NA_character_)
      if (!is.null(dk_rows) && dk_n > 0) {
        .cb_record_success(src)
        result <- dk_rows
        selected_source <- src
        break
      }
      next
    }

    if (identical(src, "csv")) {
      log_info("Trying CSV fallback...")
      csv_rows <- tryCatch(load_prop_odds_from_csv(date), error = function(e) {
        log_warn("CSV fallback failed: %s", conditionMessage(e))
        .cb_record_failure(src)
        NULL
      })
      csv_n <- if (!is.null(csv_rows)) nrow(csv_rows) else 0L
      add_attempt(src, ifelse(csv_n > 0, "ok", "no_rows"), csv_n, NA_character_)
      if (!is.null(csv_rows) && csv_n > 0) {
        .cb_record_success(src)
        result <- csv_rows
        selected_source <- src
        break
      }
      next
    }

    if (identical(src, "snapshot_archive")) {
      if (is.na(date) || date >= as.Date(Sys.Date())) {
        add_attempt(src, "skipped_non_historical", 0L, "snapshot fallback disabled for current/future dates")
        next
      }
      log_info("Trying snapshot archive fallback...")
      snap_rows <- tryCatch(load_prop_odds_from_snapshot(date), error = function(e) {
        log_warn("Snapshot archive fallback failed: %s", conditionMessage(e))
        NULL
      })
      snap_n <- if (!is.null(snap_rows)) nrow(snap_rows) else 0L
      add_attempt(src, ifelse(snap_n > 0, "ok", "no_rows"), snap_n, NA_character_)
      if (!is.null(snap_rows) && snap_n > 0) {
        result <- snap_rows
        selected_source <- src
        break
      }
    }

  }

  attempts_tbl <- if (length(attempt_rows) > 0) bind_rows(attempt_rows) else tibble(
    source = character(),
    status = character(),
    rows = integer(),
    detail = character()
  )
  attempts_detail <- if (nrow(attempts_tbl) > 0) {
    paste(sprintf("%s:%s(%d)", attempts_tbl$source, attempts_tbl$status, attempts_tbl$rows), collapse = ";")
  } else {
    "none"
  }

  ## Return NULL gracefully if all sources fail
  if (is.null(result) || nrow(result) == 0) {
    log_warn("All prop line sources exhausted for %s", date)
    log_feed_health_event(
      component = "player_props",
      requested_date = date,
      primary_source = primary_source,
      selected_source = NA_character_,
      severity = "critical",
      status = "all_sources_exhausted",
      detail = attempts_detail
    )
    if (isTRUE(allow_empty)) return(tibble())
    return(NULL)
  }

  ## Canonical schema + backward-compatible aliases
  ids_aligned <- attr(result, "event_ids_aligned")
  result <- normalize_player_props_schema(result)
  if (!is.null(event_ids) && nrow(result) > 0) {
    ids <- as.character(event_ids)
    filtered <- result %>% filter(event_id %in% ids | game_id %in% ids)
    if (nrow(filtered) > 0 || isTRUE(ids_aligned)) {
      result <- filtered
    } else {
      log_debug("Prop source IDs not aligned to schedule IDs; retaining rows for team-based alignment upstream")
    }
  }

  ## Deterministic pregame supplement: preserve primary rows, only fill
  ## matchup-level missing stats from secondary scraped sources.
  supplement_added <- 0L
  supplement_sources <- character()
  supplement_rows_by_source <- integer(0)
  if (!isTRUE(live_mode) &&
      !is.na(selected_source) &&
      identical(as.character(selected_source), "bettingpros_scrape")) {
    supplement_order <- source_order[source_order %in% c("rotowire_scrape", "draftkings_scrape")]
    supplement_order <- supplement_order[supplement_order != "bettingpros_scrape"]
    if (length(supplement_order) > 0) {
      api_events <- tryCatch(get_odds_api_events(), error = function(e) NULL)
      if ((is.null(api_events) || nrow(api_events) == 0) && nzchar(api_key %||% "")) {
        api_events <- tryCatch(theodds_list_events(date = date, api_key = api_key), error = function(e) NULL)
      }

      for (supp_src in supplement_order) {
        supp_rows <- if (identical(supp_src, "rotowire_scrape")) {
          tryCatch(scrape_prop_lines_rotowire(date = date, events = api_events), error = function(e) {
            log_warn("Prop supplement source rotowire_scrape failed: %s", conditionMessage(e))
            NULL
          })
        } else if (identical(supp_src, "draftkings_scrape")) {
          tryCatch(scrape_prop_lines_dk(date), error = function(e) {
            log_warn("Prop supplement source draftkings_scrape failed: %s", conditionMessage(e))
            NULL
          })
        } else {
          NULL
        }
        if (is.null(supp_rows) || nrow(supp_rows) == 0) next

        ## Sprint 25: pass expected matchup keys from schedule so games
        ## with zero primary rows still get supplemented
        expected_mk <- if (!is.null(api_events) && nrow(api_events) > 0 &&
                           all(c("home_team", "away_team") %in% names(api_events))) {
          .prop_matchup_key(api_events$home_team, api_events$away_team)
        } else NULL
        merged <- .prop_supplement_missing_market_rows(
          primary_rows = result,
          supplemental_rows = supp_rows,
          expected_matchups = expected_mk
        )
        added_n <- suppressWarnings(as.integer(attr(merged, "supplement_rows_added") %||% 0L))
        missing_after <- suppressWarnings(as.integer(attr(merged, "supplement_missing_after") %||% NA_integer_))
        if (is.finite(added_n) && added_n > 0) {
          result <- merged
          supplement_added <- supplement_added + added_n
          supplement_sources <- unique(c(supplement_sources, supp_src))
          prev_n <- suppressWarnings(as.integer(supplement_rows_by_source[[supp_src]] %||% 0L))
          supplement_rows_by_source[[supp_src]] <- as.integer(prev_n + added_n)
        }
        if (is.finite(missing_after) && missing_after == 0L) break
      }
    }
  }

  if (supplement_added > 0L) {
    log_info(
      "Prop supplement merge added %d rows from %s for missing matchup-stat coverage",
      supplement_added,
      paste(supplement_sources, collapse = ",")
    )
  }

  result <- result %>%
    mutate(
      stat = stat_type,
      over_odds = odds_over,
      under_odds = odds_under,
      sportsbook = bookmaker,
      last_update = last_update_utc
    )
  if (isTRUE(get0("CLV_TRACKING_ENABLED") %||% FALSE) &&
      exists("clv_append_opening_lines", mode = "function")) {
    tryCatch(clv_append_opening_lines(result), error = function(e) {
      log_warn("CLV opening-line ledger write failed: %s", conditionMessage(e))
    })
  }

  if (!is.na(selected_source) && !identical(selected_source, primary_source)) {
    log_feed_health_event(
      component = "player_props",
      requested_date = date,
      primary_source = primary_source,
      selected_source = selected_source,
      severity = "warning",
      status = "primary_unavailable_promoted_secondary",
      detail = attempts_detail
    )
  } else {
    log_feed_health_event(
      component = "player_props",
      requested_date = date,
      primary_source = primary_source,
      selected_source = ifelse(is.na(selected_source), primary_source, selected_source),
      severity = "info",
      status = "primary_active",
      detail = attempts_detail
    )
  }
  attr(result, "active_prop_source") <- selected_source
  attr(result, "supplement_rows_added") <- as.integer(supplement_added %||% 0L)
  attr(result, "supplement_sources") <- as.character(supplement_sources %||% character())
  attr(result, "supplement_rows_by_source") <- supplement_rows_by_source
  if (!is.null(ids_aligned)) {
    attr(result, "event_ids_aligned") <- isTRUE(ids_aligned)
  }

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
  x <- trimws(x)
  ## ASCII transliteration: ć→c, č→c, ü→u, ñ→n, etc.
  x <- iconv(x, from = "UTF-8", to = "ASCII//TRANSLIT", sub = "")
  x[is.na(x)] <- ""
  x <- tolower(x)
  x <- gsub("[^a-z ]", "", x)       # strip non-alpha
  x <- gsub("\\s+", " ", x)         # collapse whitespace
  trimws(x)
}
