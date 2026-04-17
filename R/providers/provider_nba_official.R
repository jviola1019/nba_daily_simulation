## =============================================================================
## NBA Official Provider (stats.nba.com + liveData scoreboard)
## =============================================================================
## Uses the NBA stats endpoint for historical player game logs and the NBA
## official scoreboard feed for date-level schedule fallback.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(lubridate)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!exists(".nba_cache_root", mode = "function")) {
  .nba_cache_root <- function() {
    root <- get0("NBA_CACHE_DIR", envir = .GlobalEnv, inherits = TRUE, ifnotfound = NULL)
    if (is.character(root) && length(root) == 1L && nzchar(root)) {
      return(root)
    }
    env_root <- Sys.getenv("NBA_CACHE_DIR", unset = "")
    if (nzchar(env_root)) {
      return(env_root)
    }
    file.path("data", "cache")
  }
}

.nba_official_empty_logs <- function() {
  tibble(
    game_id = character(),
    game_date = as.Date(character()),
    season = integer(),
    player_id = character(),
    player_name = character(),
    team = character(),
    opponent = character(),
    is_home = logical(),
    starter = logical(),
    minutes = numeric(),
    points = numeric(),
    rebounds = numeric(),
    assists = numeric(),
    steals = numeric(),
    blocks = numeric(),
    turnovers = numeric(),
    fg_made = numeric(),
    fg_attempted = numeric(),
    ft_made = numeric(),
    fg3_made = numeric()
  )
}

## Alias to shared implementation in provider_interface.R (Sprint 24)
.nba_official_season_from_date <- if (exists(".provider_season_from_date", mode = "function")) {
  .provider_season_from_date
} else {
  function(date) { date <- as.Date(date); if (month(date) >= 10) year(date) + 1L else year(date) }
}

.nba_official_season_label <- function(season_end_year) {
  season_end_year <- suppressWarnings(as.integer(season_end_year))
  if (is.na(season_end_year)) return(NA_character_)
  sprintf("%d-%02d", season_end_year - 1L, season_end_year %% 100L)
}

## Alias to shared implementation in provider_interface.R (Sprint 24)
.nba_official_minutes_to_numeric <- if (exists(".provider_minutes_to_numeric", mode = "function")) {
  .provider_minutes_to_numeric
} else {
  function(min_vec) {
    x <- as.character(min_vec %||% NA_character_)
    out <- suppressWarnings(as.numeric(x))
    needs_parse <- is.na(out) & grepl(":", x, fixed = TRUE)
    if (any(needs_parse, na.rm = TRUE)) {
      parsed <- vapply(strsplit(x[needs_parse], ":", fixed = TRUE), function(parts) {
        if (length(parts) != 2L) return(NA_real_)
        mm <- suppressWarnings(as.numeric(parts[1]))
        ss <- suppressWarnings(as.numeric(parts[2]))
        if (is.na(mm) || is.na(ss)) return(NA_real_)
        mm + ss / 60
      }, numeric(1))
      out[needs_parse] <- parsed
    }
    out
  }
}

## Alias to shared .pick_col (Sprint 24: now supports default param)
.nba_official_pick_col <- function(df, candidates, default = NA_character_) {
  .pick_col(df, candidates, default = default)
}

.nba_official_parse_game_date <- function(x) {
  x <- as.character(x %||% NA_character_)
  out <- as.Date(x)
  need_long <- is.na(out) & !is.na(x) & nzchar(x)
  if (any(need_long)) {
    out[need_long] <- as.Date(x[need_long], format = "%b %d, %Y")
  }
  need_compact <- is.na(out) & !is.na(x) & nzchar(x)
  if (any(need_compact)) {
    out[need_compact] <- as.Date(substr(x[need_compact], 1, 10))
  }
  out
}

.nba_official_extract_result_set <- function(payload) {
  sets <- payload$resultSets %||% payload$resultSet
  if (is.null(sets)) return(NULL)

  target <- NULL
  if (is.list(sets) && !is.null(sets$headers) && !is.null(sets$rowSet)) {
    target <- sets
  } else if (is.list(sets) && length(sets) > 0) {
    for (item in sets) {
      if (is.list(item) && !is.null(item$headers) && !is.null(item$rowSet)) {
        target <- item
        break
      }
    }
  }
  if (is.null(target)) return(NULL)

  headers <- as.character(target$headers %||% character())
  rows <- target$rowSet %||% list()
  if (length(headers) == 0) return(NULL)
  if (length(rows) == 0) {
    out <- as_tibble(setNames(replicate(length(headers), character(0), simplify = FALSE), headers))
    return(out)
  }

  mat <- do.call(rbind, lapply(rows, function(r) {
    vals <- as.list(r)
    length(vals) <- length(headers)
    unlist(vals, use.names = FALSE)
  }))
  out <- as_tibble(as.data.frame(mat, stringsAsFactors = FALSE))
  names(out) <- headers
  out
}

.nba_official_request_gamefinder <- function(season_label,
                                             season_type = "Regular Season") {
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    return(NULL)
  }

  url <- "https://stats.nba.com/stats/leaguegamefinder"
  resp <- tryCatch(
    httr::GET(
      url,
      query = list(
        LeagueID = "00",
        PlayerOrTeam = "P",
        SeasonType = season_type,
        Season = season_label
      ),
      httr::add_headers(
        `User-Agent` = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
        Referer = "https://www.nba.com/",
        Origin = "https://www.nba.com",
        Accept = "application/json, text/plain, */*",
        `Accept-Language` = "en-US,en;q=0.9",
        `x-nba-stats-origin` = "stats",
        `x-nba-stats-token` = "true"
      ),
      httr::timeout(30)
    ),
    error = function(e) NULL
  )
  if (is.null(resp) || httr::status_code(resp) != 200) return(NULL)

  payload <- tryCatch(
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
    error = function(e) NULL
  )
  if (is.null(payload)) return(NULL)
  .nba_official_extract_result_set(payload)
}

.espn_request_json <- function(url) {
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    return(NULL)
  }
  resp <- tryCatch(
    httr::GET(url, httr::timeout(20)),
    error = function(e) NULL
  )
  if (is.null(resp) || httr::status_code(resp) != 200) return(NULL)
  tryCatch(
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE),
    error = function(e) NULL
  )
}

.espn_scoreboard_events <- function(date) {
  date <- as.Date(date)
  if (is.na(date)) return(tibble())

  url <- sprintf(
    "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=%s",
    format(date, "%Y%m%d")
  )
  payload <- .espn_request_json(url)
  events <- payload$events %||% list()
  if (length(events) == 0) return(tibble())

  rows <- lapply(events, function(ev) {
    comp <- (ev$competitions %||% list())[[1]] %||% list()
    competitors <- comp$competitors %||% list()
    home <- competitors[vapply(competitors, function(x) identical(x$homeAway %||% "", "home"), logical(1))]
    away <- competitors[vapply(competitors, function(x) identical(x$homeAway %||% "", "away"), logical(1))]
    home <- if (length(home) > 0) home[[1]] else list()
    away <- if (length(away) > 0) away[[1]] else list()

    home_abbrev <- as.character(home$team$abbreviation %||% home$team$displayName %||% NA_character_)
    away_abbrev <- as.character(away$team$abbreviation %||% away$team$displayName %||% NA_character_)
    if (exists("nba_team_to_abbrev", mode = "function")) {
      home_abbrev <- nba_team_to_abbrev(home_abbrev)
      away_abbrev <- nba_team_to_abbrev(away_abbrev)
    }

    tibble(
      event_id = as.character(ev$id %||% NA_character_),
      game_date = as.Date(substr(as.character(comp$date %||% ev$date %||% NA_character_), 1, 10)),
      home_team = as.character(home_abbrev),
      away_team = as.character(away_abbrev)
    )
  })

  bind_rows(rows) %>%
    filter(!is.na(event_id), nzchar(event_id), !is.na(game_date))
}

.espn_parse_made_attempt <- function(x) {
  txt <- as.character(x %||% NA_character_)
  if (is.na(txt) || !nzchar(txt) || !grepl("-", txt, fixed = TRUE)) {
    return(c(NA_real_, NA_real_))
  }
  parts <- strsplit(txt, "-", fixed = TRUE)[[1]]
  if (length(parts) != 2L) return(c(NA_real_, NA_real_))
  c(suppressWarnings(as.numeric(parts[1])), suppressWarnings(as.numeric(parts[2])))
}

.espn_summary_player_logs <- function(event_id, game_date, home_team, away_team) {
  event_id <- as.character(event_id %||% "")
  if (!nzchar(event_id)) return(.nba_official_empty_logs())

  url <- sprintf(
    "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/summary?event=%s",
    event_id
  )
  payload <- .espn_request_json(url)
  players_blocks <- payload$boxscore$players %||% list()
  if (length(players_blocks) == 0) return(.nba_official_empty_logs())

  rows <- list()
  for (block in players_blocks) {
    team_abbrev <- as.character(block$team$abbreviation %||% NA_character_)
    if (exists("nba_team_to_abbrev", mode = "function")) {
      team_abbrev <- nba_team_to_abbrev(team_abbrev)
    }
    stat_block <- (block$statistics %||% list())[[1]] %||% list()
    keys <- as.character(unlist(stat_block$keys %||% character()))
    athletes <- stat_block$athletes %||% list()
    if (length(keys) == 0 || length(athletes) == 0) next

    for (a in athletes) {
      if (isTRUE(a$didNotPlay)) next
      athlete <- a$athlete %||% list()
      pid <- as.character(athlete$id %||% NA_character_)
      pname <- as.character(athlete$displayName %||% NA_character_)
      stat_vals <- as.character(unlist(a$stats %||% character()))
      if (length(stat_vals) == 0) next
      if (length(keys) < length(stat_vals)) {
        keys_use <- c(keys, rep(NA_character_, length(stat_vals) - length(keys)))
      } else {
        keys_use <- keys[seq_along(stat_vals)]
      }
      names(stat_vals) <- keys_use

      fg_pair <- .espn_parse_made_attempt(stat_vals[["fieldGoalsMade-fieldGoalsAttempted"]] %||% NA_character_)
      ft_pair <- .espn_parse_made_attempt(stat_vals[["freeThrowsMade-freeThrowsAttempted"]] %||% NA_character_)
      fg3_pair <- .espn_parse_made_attempt(stat_vals[["threePointFieldGoalsMade-threePointFieldGoalsAttempted"]] %||% NA_character_)

      is_home <- !is.na(team_abbrev) && identical(as.character(team_abbrev), as.character(home_team))
      opp <- if (isTRUE(is_home)) as.character(away_team) else as.character(home_team)

      rows[[length(rows) + 1L]] <- tibble(
        game_id = as.character(event_id),
        game_date = as.Date(game_date),
        season = suppressWarnings(as.integer(.nba_official_season_from_date(game_date))),
        player_id = as.character(pid),
        player_name = as.character(pname),
        team = as.character(team_abbrev),
        opponent = as.character(opp),
        is_home = as.logical(is_home),
        starter = isTRUE(a$starter),
        minutes = .nba_official_minutes_to_numeric(stat_vals[["minutes"]] %||% NA_character_),
        points = suppressWarnings(as.numeric(stat_vals[["points"]] %||% NA_real_)),
        rebounds = suppressWarnings(as.numeric(stat_vals[["rebounds"]] %||% NA_real_)),
        assists = suppressWarnings(as.numeric(stat_vals[["assists"]] %||% NA_real_)),
        steals = suppressWarnings(as.numeric(stat_vals[["steals"]] %||% NA_real_)),
        blocks = suppressWarnings(as.numeric(stat_vals[["blocks"]] %||% NA_real_)),
        turnovers = suppressWarnings(as.numeric(stat_vals[["turnovers"]] %||% NA_real_)),
        fg_made = fg_pair[1],
        fg_attempted = fg_pair[2],
        ft_made = ft_pair[1],
        fg3_made = fg3_pair[1]
      )
    }
  }

  if (length(rows) == 0) return(.nba_official_empty_logs())

  bind_rows(rows) %>%
    filter(!is.na(player_id), nzchar(player_id), !is.na(game_date))
}

.espn_fetch_player_logs <- function(start_date, end_date, max_days = 60L) {
  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  if (is.na(start_date) || is.na(end_date) || start_date > end_date) return(NULL)

  max_days <- suppressWarnings(as.integer(max_days))
  if (is.na(max_days) || max_days < 7L) max_days <- 60L
  all_dates <- seq.Date(start_date, end_date, by = "day")
  if (length(all_dates) > max_days) {
    all_dates <- tail(all_dates, max_days)
  }

  cache_dir <- file.path(.nba_cache_root(), "espn_logs")
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)

  daily_frames <- lapply(all_dates, function(d) {
    d <- as.Date(d)
    cache_file <- file.path(cache_dir, sprintf("player_logs_%s.rds", format(d, "%Y-%m-%d")))
    if (file.exists(cache_file)) {
      cached <- tryCatch(readRDS(cache_file), error = function(e) NULL)
      if (!is.null(cached) && nrow(cached) > 0) return(cached)
    }

    ev <- .espn_scoreboard_events(d)
    if (is.null(ev) || nrow(ev) == 0) {
      empty <- .nba_official_empty_logs()
      tryCatch(saveRDS(empty, cache_file), error = function(e) NULL)
      return(empty)
    }

    rows <- bind_rows(lapply(seq_len(nrow(ev)), function(i) {
      .espn_summary_player_logs(
        event_id = ev$event_id[i],
        game_date = ev$game_date[i],
        home_team = ev$home_team[i],
        away_team = ev$away_team[i]
      )
    }))
    if (nrow(rows) > 0) {
      rows <- rows %>% distinct(game_id, player_id, .keep_all = TRUE)
    } else {
      rows <- .nba_official_empty_logs()
    }
    tryCatch(saveRDS(rows, cache_file), error = function(e) NULL)
    rows
  })

  out <- bind_rows(daily_frames)
  if (nrow(out) == 0) return(NULL)
  out %>%
    filter(game_date >= start_date, game_date <= end_date)
}

.nba_official_fetch_player_logs <- function(start_date, end_date, ...) {
  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  if (is.na(start_date) || is.na(end_date) || start_date > end_date) return(NULL)

  seasons <- seq(.nba_official_season_from_date(start_date), .nba_official_season_from_date(end_date))
  season_labels <- unique(vapply(seasons, .nba_official_season_label, character(1)))

  ## Sprint 13: if the requested window reaches into playoff territory,
  ## fetch both Regular Season + Playoffs so downstream game logs are complete.
  season_types <- c("Regular Season")
  include_playoffs <- tryCatch(
    exists("is_playoffs") && (isTRUE(is_playoffs(end_date)) || isTRUE(is_playoffs(start_date))),
    error = function(e) FALSE
  )
  if (isTRUE(include_playoffs)) {
    season_types <- c(season_types, "Playoffs")
  }

  frames <- unlist(lapply(season_labels, function(lbl) {
    if (is.na(lbl) || !nzchar(lbl)) return(list())
    lapply(season_types, function(st) .nba_official_request_gamefinder(lbl, season_type = st))
  }), recursive = FALSE)
  frames <- Filter(function(x) !is.null(x) && nrow(x) > 0, frames)
  if (length(frames) == 0) {
    max_days <- if (exists("ESPN_LOG_PROVIDER_MAX_DAYS")) ESPN_LOG_PROVIDER_MAX_DAYS else 60L
    return(.espn_fetch_player_logs(start_date, end_date, max_days = max_days))
  }

  raw <- bind_rows(frames)
  if (nrow(raw) == 0) return(NULL)

  game_date <- .nba_official_parse_game_date(.nba_official_pick_col(raw, c("GAME_DATE", "GAME_DATE_EST")))
  matchup <- as.character(.nba_official_pick_col(raw, c("MATCHUP"), NA_character_))
  is_home <- ifelse(grepl(" vs\\. ", matchup), TRUE, ifelse(grepl(" @ ", matchup), FALSE, NA))
  opponent <- ifelse(
    grepl(" vs\\. ", matchup),
    sub("^.* vs\\. ", "", matchup),
    ifelse(grepl(" @ ", matchup), sub("^.* @ ", "", matchup), NA_character_)
  )
  start_position <- as.character(.nba_official_pick_col(raw, c("START_POSITION"), NA_character_))

  out <- tibble(
    game_id = as.character(.nba_official_pick_col(raw, c("GAME_ID"), "")),
    game_date = as.Date(game_date),
    season = suppressWarnings(as.integer(vapply(game_date, .nba_official_season_from_date, integer(1)))),
    player_id = as.character(.nba_official_pick_col(raw, c("PLAYER_ID"), "")),
    player_name = as.character(.nba_official_pick_col(raw, c("PLAYER_NAME"), "")),
    team = as.character(.nba_official_pick_col(raw, c("TEAM_ABBREVIATION", "TEAM_ABBREV"), NA_character_)),
    opponent = as.character(opponent),
    is_home = as.logical(is_home),
    starter = !is.na(start_position) & nzchar(start_position),
    minutes = .nba_official_minutes_to_numeric(.nba_official_pick_col(raw, c("MIN"), NA_character_)),
    points = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("PTS"), NA_real_))),
    rebounds = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("REB"), NA_real_))),
    assists = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("AST"), NA_real_))),
    steals = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("STL"), NA_real_))),
    blocks = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("BLK"), NA_real_))),
    turnovers = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("TOV"), NA_real_))),
    fg_made = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("FGM"), NA_real_))),
    fg_attempted = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("FGA"), NA_real_))),
    ft_made = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("FTM"), NA_real_))),
    fg3_made = suppressWarnings(as.numeric(.nba_official_pick_col(raw, c("FG3M"), NA_real_)))
  ) %>%
    filter(
      !is.na(game_date),
      game_date >= start_date,
      game_date <= end_date,
      nzchar(game_id),
      nzchar(player_id)
    )

  if (nrow(out) == 0) {
    max_days <- if (exists("ESPN_LOG_PROVIDER_MAX_DAYS")) ESPN_LOG_PROVIDER_MAX_DAYS else 60L
    return(.espn_fetch_player_logs(start_date, end_date, max_days = max_days))
  }
  out
}

.nba_official_fetch_schedule <- function(date, ...) {
  date <- as.Date(date)
  if (is.na(date)) return(NULL)

  scores <- NULL
  if (exists("nba_list_scores_official", mode = "function")) {
    scores <- tryCatch(nba_list_scores_official(date = date), error = function(e) NULL)
  }
  if (is.null(scores) || nrow(scores) == 0) {
    ev <- .espn_scoreboard_events(date)
    if (is.null(ev) || nrow(ev) == 0) return(NULL)
    return(ev %>%
      transmute(
        game_id = as.character(event_id),
        ## ESPN event timestamps are UTC and can drift to next day relative to
        ## requested league date; pin to requested date for schedule matching.
        game_date = as.Date(date),
        home_team = as.character(home_team),
        away_team = as.character(away_team),
        commence_time_utc = NA_character_
      ))
  }

  home <- if ("home_team_abbrev" %in% names(scores)) scores$home_team_abbrev else scores$home_team
  away <- if ("away_team_abbrev" %in% names(scores)) scores$away_team_abbrev else scores$away_team
  if (exists("nba_team_to_abbrev", mode = "function")) {
    home <- nba_team_to_abbrev(home)
    away <- nba_team_to_abbrev(away)
  }

  tibble(
    game_id = as.character(scores$event_id %||% NA_character_),
    game_date = as.Date(date),
    home_team = as.character(home %||% NA_character_),
    away_team = as.character(away %||% NA_character_),
    commence_time_utc = as.character(scores$commence_time_utc %||% NA_character_)
  ) %>%
    filter(!is.na(game_id), nzchar(game_id))
}

.nba_official_available <- function() {
  requireNamespace("httr", quietly = TRUE) &&
    requireNamespace("jsonlite", quietly = TRUE)
}

if (exists("register_nba_provider", mode = "function")) {
  register_nba_provider(
    name = "nba_official",
    fetch_player_logs = .nba_official_fetch_player_logs,
    fetch_schedule = .nba_official_fetch_schedule,
    is_available = .nba_official_available,
    description = "NBA official stats/schedule provider (stats.nba.com + scoreboard)"
  )
}
