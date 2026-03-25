## =============================================================================
## balldontlie Provider (fallback)
## =============================================================================
## Uses the public balldontlie API as a fallback source when hoopR is not
## available. This adapter is intentionally conservative and may be slower than
## hoopR for long backfills.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(lubridate)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

.bdl_base_urls <- c(
  "https://api.balldontlie.io/v1",
  "https://www.balldontlie.io/api/v1"
)

## Alias to shared implementation in provider_interface.R (Sprint 24)
.bdl_minutes_to_numeric <- if (exists(".provider_minutes_to_numeric", mode = "function")) {
  .provider_minutes_to_numeric
} else {
  function(min_str) {
    x <- as.character(min_str %||% NA_character_)
    out <- suppressWarnings(as.numeric(x))
    needs_parse <- is.na(out) & grepl(":", x, fixed = TRUE)
    if (any(needs_parse, na.rm = TRUE)) {
      parsed <- vapply(strsplit(x[needs_parse], ":", fixed = TRUE), function(parts) {
        if (length(parts) != 2L) return(NA_real_)
        m <- suppressWarnings(as.numeric(parts[1]))
        s <- suppressWarnings(as.numeric(parts[2]))
        if (is.na(m) || is.na(s)) return(NA_real_)
        m + s / 60
      }, numeric(1))
      out[needs_parse] <- parsed
    }
    out
  }
}

.bdl_request <- function(path, query = list(), api_key = Sys.getenv("BALLDONTLIE_API_KEY", "")) {
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    stop("httr and jsonlite are required for balldontlie provider")
  }

  for (base in .bdl_base_urls) {
    url <- paste0(base, path)
    req <- tryCatch({
      if (nzchar(api_key)) {
        httr::GET(
          url,
          query = query,
          httr::add_headers(Authorization = api_key),
          httr::timeout(30)
        )
      } else {
        httr::GET(url, query = query, httr::timeout(30))
      }
    }, error = function(e) NULL)

    if (is.null(req)) next
    code <- httr::status_code(req)
    if (code != 200) next

    payload <- tryCatch({
      jsonlite::fromJSON(httr::content(req, "text", encoding = "UTF-8"), simplifyVector = FALSE)
    }, error = function(e) NULL)

    if (!is.null(payload)) return(payload)
  }

  NULL
}

.bdl_paginated <- function(path, query = list(), max_pages = 200L) {
  rows <- list()
  cursor <- NULL
  page <- 1L

  repeat {
    q <- query
    if (!is.null(cursor)) q$cursor <- cursor
    if (is.null(cursor)) q$page <- page
    q$per_page <- q$per_page %||% 100

    payload <- .bdl_request(path, q)
    if (is.null(payload) || is.null(payload$data) || length(payload$data) == 0) break

    rows[[length(rows) + 1]] <- payload$data
    meta <- payload$meta %||% list()

    if (!is.null(meta$next_cursor)) {
      cursor <- meta$next_cursor
      if (is.null(cursor) || !nzchar(as.character(cursor))) break
    } else if (!is.null(meta$current_page) && !is.null(meta$total_pages)) {
      if (meta$current_page >= meta$total_pages) break
      page <- as.integer(meta$current_page) + 1L
    } else if (!is.null(meta$next_page)) {
      if (is.null(meta$next_page) || is.na(meta$next_page)) break
      page <- as.integer(meta$next_page)
    } else {
      break
    }

    if (length(rows) >= max_pages) break
  }

  if (length(rows) == 0) return(list())
  unlist(rows, recursive = FALSE)
}

.bdl_fetch_schedule <- function(date, ...) {
  date <- as.Date(date)
  games <- .bdl_paginated(
    "/games",
    query = list("dates[]" = format(date, "%Y-%m-%d"), per_page = 100)
  )
  if (length(games) == 0) return(NULL)

  bind_rows(lapply(games, function(g) {
    home <- g$home_team
    away <- g$visitor_team %||% g$away_team
    tibble(
      game_id = as.character(g$id %||% NA_character_),
      game_date = as.Date(substr(g$date %||% NA_character_, 1, 10)),
      home_team = as.character(home$abbreviation %||% home$abbrev %||% NA_character_),
      away_team = as.character(away$abbreviation %||% away$abbrev %||% NA_character_)
    )
  }))
}

.bdl_fetch_player_logs <- function(start_date, end_date, ...) {
  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  dates <- seq.Date(start_date, end_date, by = "day")
  if (length(dates) == 0) return(NULL)

  all_rows <- list()
  for (d in dates) {
    d_date <- as.Date(d, origin = "1970-01-01")
    stats <- .bdl_paginated(
      "/stats",
      query = list("dates[]" = format(d_date, "%Y-%m-%d"), per_page = 100)
    )
    if (length(stats) == 0) next

    rows <- bind_rows(lapply(stats, function(s) {
      game <- s$game %||% list()
      player <- s$player %||% list()
      team <- s$team %||% list()

      first_name <- player$first_name %||% ""
      last_name <- player$last_name %||% ""
      if (length(first_name) == 0) first_name <- ""
      if (length(last_name) == 0) last_name <- ""
      first_name <- as.character(first_name)[1]
      last_name <- as.character(last_name)[1]
      player_name <- trimws(paste(first_name, last_name))

      home_team_id <- game$home_team_id %||% NA_integer_
      visitor_team_id <- game$visitor_team_id %||% game$away_team_id %||% NA_integer_
      team_id <- team$id %||% NA_integer_
      is_home <- if (!is.na(team_id) && !is.na(home_team_id)) team_id == home_team_id else NA

      tibble(
        game_id = as.character(game$id %||% NA_character_),
        game_date = as.Date(substr(game$date %||% as.character(d_date), 1, 10)),
        season = suppressWarnings(as.integer(game$season %||% year(d_date))),
        player_id = as.character(player$id %||% NA_character_),
        player_name = player_name,
        team = as.character(team$abbreviation %||% NA_character_),
        opponent = as.character(if (!is.na(team_id) && !is.na(home_team_id) && !is.na(visitor_team_id)) {
          if (team_id == home_team_id) game$visitor_team$abbreviation %||% NA_character_ else game$home_team$abbreviation %||% NA_character_
        } else NA_character_),
        is_home = as.logical(is_home),
        starter = as.logical(NA),
        minutes = .bdl_minutes_to_numeric(s$min %||% s$minutes),
        points = suppressWarnings(as.numeric(s$pts %||% s$points)),
        rebounds = suppressWarnings(as.numeric(s$reb %||% s$rebounds)),
        assists = suppressWarnings(as.numeric(s$ast %||% s$assists)),
        steals = suppressWarnings(as.numeric(s$stl %||% s$steals)),
        blocks = suppressWarnings(as.numeric(s$blk %||% s$blocks)),
        turnovers = suppressWarnings(as.numeric(s$turnover %||% s$turnovers)),
        fg_made = suppressWarnings(as.numeric(s$fgm %||% s$field_goals_made)),
        fg_attempted = suppressWarnings(as.numeric(s$fga %||% s$field_goals_attempted)),
        ft_made = suppressWarnings(as.numeric(s$ftm %||% s$free_throws_made)),
        fg3_made = suppressWarnings(as.numeric(s$fg3m %||% s$three_point_field_goals_made))
      )
    }))

    rows <- rows %>% filter(!is.na(game_id), !is.na(player_id))
    if (nrow(rows) > 0) {
      all_rows[[length(all_rows) + 1]] <- rows
    }
  }

  if (length(all_rows) == 0) return(NULL)
  bind_rows(all_rows)
}

.bdl_available <- function() {
  requireNamespace("httr", quietly = TRUE) &&
    requireNamespace("jsonlite", quietly = TRUE)
}

if (exists("register_nba_provider", mode = "function")) {
  register_nba_provider(
    name = "balldontlie",
    fetch_player_logs = .bdl_fetch_player_logs,
    fetch_schedule = .bdl_fetch_schedule,
    is_available = .bdl_available,
    description = "balldontlie public API fallback provider"
  )
}
