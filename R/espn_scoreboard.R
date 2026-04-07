## =============================================================================
## ESPN NBA Scoreboard API
## =============================================================================
## File: R/espn_scoreboard.R
## Purpose: Query ESPN's free public NBA scoreboard API to determine game
##          completion status for slate rollover logic.
##
## Endpoint (no API key required):
##   https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard
## =============================================================================

suppressPackageStartupMessages({
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

## Fetch NBA scoreboard from ESPN for a given date.
## Returns tibble: espn_id, home, away, status, clock, period, home_score, away_score
espn_nba_scoreboard <- function(date = Sys.Date()) {
  date <- as.Date(date)
  url <- sprintf(
    "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=%s",
    format(date, "%Y%m%d")
  )

  resp <- tryCatch({
    if (!requireNamespace("httr", quietly = TRUE)) {
      stop("httr required for ESPN API")
    }
    ## Use httr::GET with explicit timeout — jsonlite::fromJSON(url) has infinite
    ## timeout and hangs indefinitely on slow/unreachable networks (Railway cold start).
    timeout_sec <- suppressWarnings(as.integer(
      Sys.getenv("ESPN_API_TIMEOUT_SEC", unset = "20")
    ))
    if (is.na(timeout_sec) || timeout_sec < 1L) timeout_sec <- 20L
    r <- httr::GET(url, httr::timeout(timeout_sec))
    if (httr::http_error(r)) stop("ESPN API returned HTTP ", httr::status_code(r))
    jsonlite::fromJSON(httr::content(r, as = "text", encoding = "UTF-8"),
                       simplifyVector = FALSE)
  }, error = function(e) {
    NULL
  })

  if (is.null(resp) || is.null(resp$events) || length(resp$events) == 0) {
    return(tibble(
      espn_id = character(), home = character(), away = character(),
      status = character(), detail = character(),
      clock = character(), period = integer(),
      home_score = numeric(), away_score = numeric()
    ))
  }

  rows <- lapply(resp$events, function(evt) {
    comp <- evt$competitions[[1]]
    status_obj <- comp$status %||% list()
    status_type <- status_obj$type %||% list()
    status_name <- status_type$name %||% "STATUS_UNKNOWN"

    ## Map ESPN status to readable string
    status_label <- switch(status_name,
      STATUS_FINAL     = "Final",
      STATUS_IN_PROGRESS = "In Progress",
      STATUS_SCHEDULED = "Scheduled",
      STATUS_HALFTIME  = "In Progress",
      STATUS_END_PERIOD = "In Progress",
      STATUS_DELAYED   = "Delayed",
      STATUS_POSTPONED = "Postponed",
      status_name
    )

    detail_txt <- status_type$detail %||% status_type$shortDetail %||% ""
    clock_txt <- status_obj$displayClock %||% ""
    period_val <- suppressWarnings(as.integer(status_obj$period %||% NA_integer_))

    competitors <- comp$competitors %||% list()
    home_info <- NULL
    away_info <- NULL
    for (c in competitors) {
      if (identical(c$homeAway, "home")) home_info <- c
      if (identical(c$homeAway, "away")) away_info <- c
    }

    tibble(
      espn_id    = as.character(evt$id %||% NA_character_),
      home       = as.character(home_info$team$displayName %||% NA_character_),
      away       = as.character(away_info$team$displayName %||% NA_character_),
      status     = status_label,
      detail     = as.character(detail_txt),
      clock      = as.character(clock_txt),
      period     = period_val,
      home_score = suppressWarnings(as.numeric(home_info$score %||% NA_real_)),
      away_score = suppressWarnings(as.numeric(away_info$score %||% NA_real_))
    )
  })

  dplyr::bind_rows(rows)
}

## Check if ALL games for a date are Final.
## Returns TRUE if no games or all games Final,
## FALSE if any game is not Final,
## NA on error.
espn_all_games_final <- function(date = Sys.Date()) {
  sb <- tryCatch(espn_nba_scoreboard(date), error = function(e) NULL)
  if (is.null(sb)) return(NA)
  if (nrow(sb) == 0) return(TRUE)
  all(sb$status == "Final")
}
