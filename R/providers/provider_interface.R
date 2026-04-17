## =============================================================================
## Provider Interface for Historical NBA Data
## =============================================================================
## Provides a lightweight adapter registry for historical player logs and
## schedule data sources. Providers register two functions:
##   - fetch_player_logs(start_date, end_date, ...)
##   - fetch_schedule(date, ...)
##
## This file also registers a cache provider so backtesting remains possible
## when remote providers are unavailable.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(lubridate)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!exists("log_info", mode = "function")) {
  log_info <- function(msg, ...) message(sprintf(paste0("[INFO] ", msg), ...))
  log_warn <- function(msg, ...) warning(sprintf(paste0("[WARN] ", msg), ...), call. = FALSE)
  log_error <- function(msg, ...) message(sprintf(paste0("[ERROR] ", msg), ...))
}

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

## Registry lives in a package-like environment to survive repeated sourcing.
if (!exists(".nba_provider_registry", inherits = FALSE)) {
  .nba_provider_registry <- new.env(parent = emptyenv())
  .nba_provider_registry$providers <- list()
}

## ---------------------------------------------------------------------------
## Shared provider utilities (Sprint 24: consolidated from duplicate impls)
## ---------------------------------------------------------------------------

.pick_col <- function(df, candidates, default = NA) {
  hit <- intersect(candidates, names(df))
  if (length(hit) == 0) return(rep(default, nrow(df)))
  df[[hit[1]]]
}

.provider_minutes_to_numeric <- function(min_vec) {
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

.provider_season_from_date <- function(date) {
  date <- as.Date(date)
  if (month(date) >= 10) year(date) + 1L else year(date)
}

standardize_player_logs <- function(df) {
  if (is.null(df) || nrow(df) == 0) {
    return(tibble(
      game_id = character(), game_date = as.Date(character()), season = integer(),
      player_id = character(), player_name = character(), team = character(),
      opponent = character(), is_home = logical(), starter = logical(),
      minutes = numeric(), points = numeric(), rebounds = numeric(),
      assists = numeric(), steals = numeric(), blocks = numeric(),
      turnovers = numeric(), fg_made = numeric(), fg_attempted = numeric(),
      ft_made = numeric(), fg3_made = numeric()
    ))
  }

  out <- tibble(
    game_id = as.character(.pick_col(df, c("game_id", "id", "GAME_ID"))),
    game_date = as.Date(.pick_col(df, c("game_date", "date", "gameDate", "GAME_DATE"))),
    season = suppressWarnings(as.integer(.pick_col(df, c("season", "SEASON_YEAR", "season_year")))),
    player_id = as.character(.pick_col(df, c("player_id", "athlete_id", "playerId", "PLAYER_ID"))),
    player_name = as.character(.pick_col(df, c("player_name", "athlete_display_name", "playerName", "PLAYER_NAME"))),
    team = as.character(.pick_col(df, c("team", "team_abbreviation", "TEAM_ABBREVIATION"))),
    opponent = as.character(.pick_col(df, c("opponent", "opponent_abbreviation", "OPPONENT_ABBREVIATION"))),
    is_home = as.logical(.pick_col(df, c("is_home", "home", "HOME"))),
    starter = as.logical(.pick_col(df, c("starter", "is_starter", "STARTER"))),
    minutes = suppressWarnings(as.numeric(.pick_col(df, c("minutes", "min", "MIN")))),
    points = suppressWarnings(as.numeric(.pick_col(df, c("points", "pts", "PTS")))),
    rebounds = suppressWarnings(as.numeric(.pick_col(df, c("rebounds", "reb", "REB")))),
    assists = suppressWarnings(as.numeric(.pick_col(df, c("assists", "ast", "AST")))),
    steals = suppressWarnings(as.numeric(.pick_col(df, c("steals", "stl", "STL")))),
    blocks = suppressWarnings(as.numeric(.pick_col(df, c("blocks", "blk", "BLK")))),
    turnovers = suppressWarnings(as.numeric(.pick_col(df, c("turnovers", "tov", "TURNOVERS", "TO")))),
    fg_made = suppressWarnings(as.numeric(.pick_col(df, c("fg_made", "field_goals_made", "FGM")))),
    fg_attempted = suppressWarnings(as.numeric(.pick_col(df, c("fg_attempted", "field_goals_attempted", "FGA")))),
    ft_made = suppressWarnings(as.numeric(.pick_col(df, c("ft_made", "free_throws_made", "FTM")))),
    fg3_made = suppressWarnings(as.numeric(.pick_col(df, c("fg3_made", "three_point_field_goals_made", "FG3M"))))
  ) %>%
    mutate(
      game_id = if_else(is.na(game_id), "", game_id),
      player_id = if_else(is.na(player_id), "", player_id),
      player_name = if_else(is.na(player_name), "", player_name),
      team = if_else(is.na(team), "", team),
      opponent = if_else(is.na(opponent), NA_character_, opponent),
      minutes = if_else(is.na(minutes), 0, minutes)
    ) %>%
    filter(nzchar(game_id), nzchar(player_id), !is.na(game_date), minutes >= 0)

  out
}

standardize_schedule <- function(df, date = NULL) {
  if (is.null(df) || nrow(df) == 0) {
    return(tibble(
      game_id = character(), game_date = as.Date(character()),
      home_team = character(), away_team = character()
    ))
  }

  out <- tibble(
    game_id = as.character(.pick_col(df, c("game_id", "id", "event_id", "GAME_ID"))),
    game_date = as.Date(.pick_col(df, c("game_date", "date", "gameDate", "commence_time", "start_time"))),
    home_team = as.character(.pick_col(df, c("home_team", "home_abbreviation", "home_team_abbreviation", "HOME_TEAM_ABBREVIATION"))),
    away_team = as.character(.pick_col(df, c("away_team", "away_abbreviation", "away_team_abbreviation", "VISITOR_TEAM_ABBREVIATION")))
  ) %>%
    filter(!is.na(game_date), nzchar(game_id))

  if (!is.null(date)) {
    out <- out %>% filter(game_date == as.Date(date))
  }
  out
}

register_nba_provider <- function(name,
                                  fetch_player_logs,
                                  fetch_schedule = NULL,
                                  is_available = NULL,
                                  description = "") {
  stopifnot(is.character(name), length(name) == 1, nzchar(name))
  .nba_provider_registry$providers[[tolower(name)]] <- list(
    name = tolower(name),
    fetch_player_logs = fetch_player_logs,
    fetch_schedule = fetch_schedule,
    is_available = is_available,
    description = description
  )
  invisible(TRUE)
}

list_nba_providers <- function() {
  if (length(.nba_provider_registry$providers) == 0) {
    return(tibble(name = character(), available = logical(), description = character()))
  }

  rows <- lapply(.nba_provider_registry$providers, function(p) {
    available <- TRUE
    if (is.function(p$is_available)) {
      available <- isTRUE(tryCatch(p$is_available(), error = function(e) FALSE))
    }
    tibble(name = p$name, available = available, description = p$description %||% "")
  })
  bind_rows(rows) %>% arrange(desc(available), name)
}

provider_is_available <- function(name) {
  p <- .nba_provider_registry$providers[[tolower(name)]]
  if (is.null(p)) return(FALSE)
  if (!is.function(p$is_available)) return(TRUE)
  isTRUE(tryCatch(p$is_available(), error = function(e) FALSE))
}

.provider_candidates <- function(preferred = c("hoopr", "nba_official", "balldontlie", "cache")) {
  known <- names(.nba_provider_registry$providers)
  if (length(known) == 0) return(character())

  preferred <- tolower(as.character(preferred %||% character()))
  preferred <- preferred[nzchar(preferred)]
  c(intersect(preferred, known), setdiff(known, preferred))
}

.provider_attempt_row <- function(provider, operation, status, rows = NA_integer_, message = NA_character_) {
  tibble(
    provider = as.character(provider %||% NA_character_),
    operation = as.character(operation %||% ""),
    status = as.character(status %||% ""),
    rows = suppressWarnings(as.integer(rows)),
    message = as.character(message %||% NA_character_)
  )
}

select_nba_provider <- function(preferred = c("hoopr", "nba_official", "balldontlie", "cache")) {
  for (nm in tolower(preferred)) {
    if (provider_is_available(nm)) return(nm)
  }
  avail <- list_nba_providers()
  if (nrow(avail) > 0 && any(avail$available)) {
    return(avail$name[which(avail$available)[1]])
  }
  NULL
}

provider_fetch_player_logs <- function(start_date,
                                       end_date,
                                       preferred = c("hoopr", "nba_official", "balldontlie", "cache"),
                                       ...) {
  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  if (is.na(start_date) || is.na(end_date) || start_date > end_date) {
    stop("Invalid date range for provider_fetch_player_logs")
  }

  candidates <- .provider_candidates(preferred)
  if (length(candidates) == 0) {
    stop("No NBA data provider available. Run R/install_deps.R to install providers.")
  }

  attempts <- list()
  for (nm in candidates) {
    provider <- .nba_provider_registry$providers[[nm]]
    if (is.null(provider) || !is.function(provider$fetch_player_logs)) {
      attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
        provider = nm,
        operation = "player_logs",
        status = "unsupported",
        rows = 0L,
        message = "Provider missing fetch_player_logs()"
      )
      next
    }
    if (!provider_is_available(nm)) {
      attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
        provider = nm,
        operation = "player_logs",
        status = "unavailable",
        rows = 0L,
        message = "Provider dependencies unavailable"
      )
      next
    }

    had_error <- FALSE
    raw <- tryCatch(
      provider$fetch_player_logs(start_date = start_date, end_date = end_date, ...),
      error = function(e) {
        msg <- conditionMessage(e)
        had_error <<- TRUE
        log_warn("Provider '%s' failed for player logs: %s", nm, msg)
        attempts[[length(attempts) + 1L]] <<- .provider_attempt_row(
          provider = nm,
          operation = "player_logs",
          status = "error",
          rows = 0L,
          message = msg
        )
        NULL
      }
    )
    if (is.null(raw)) {
      if (!isTRUE(had_error)) {
        attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
          provider = nm,
          operation = "player_logs",
          status = "empty",
          rows = 0L,
          message = "Provider returned NULL"
        )
      }
      next
    }

    logs <- standardize_player_logs(raw)
    if (nrow(logs) == 0) {
      attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
        provider = nm,
        operation = "player_logs",
        status = "empty",
        rows = 0L,
        message = "Provider returned no usable rows"
      )
      next
    }

    attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
      provider = nm,
      operation = "player_logs",
      status = "ok",
      rows = nrow(logs),
      message = NA_character_
    )
    return(list(provider = nm, data = logs, attempts = bind_rows(attempts)))
  }

  list(
    provider = NA_character_,
    data = standardize_player_logs(NULL),
    attempts = bind_rows(attempts)
  )
}

provider_fetch_schedule <- function(date,
                                    preferred = c("hoopr", "nba_official", "balldontlie", "cache"),
                                    ...) {
  date <- as.Date(date)
  if (is.na(date)) {
    return(list(provider = NA_character_, data = standardize_schedule(NULL), attempts = tibble()))
  }

  candidates <- .provider_candidates(preferred)
  if (length(candidates) == 0) {
    return(list(provider = NA_character_, data = standardize_schedule(NULL), attempts = tibble()))
  }

  attempts <- list()
  for (nm in candidates) {
    provider <- .nba_provider_registry$providers[[nm]]
    if (is.null(provider) || !is.function(provider$fetch_schedule)) {
      attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
        provider = nm,
        operation = "schedule",
        status = "unsupported",
        rows = 0L,
        message = "Provider missing fetch_schedule()"
      )
      next
    }
    if (!provider_is_available(nm)) {
      attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
        provider = nm,
        operation = "schedule",
        status = "unavailable",
        rows = 0L,
        message = "Provider dependencies unavailable"
      )
      next
    }

    had_error <- FALSE
    raw <- tryCatch(
      provider$fetch_schedule(date = date, ...),
      error = function(e) {
        msg <- conditionMessage(e)
        had_error <<- TRUE
        log_warn("Provider '%s' failed for schedule: %s", nm, msg)
        attempts[[length(attempts) + 1L]] <<- .provider_attempt_row(
          provider = nm,
          operation = "schedule",
          status = "error",
          rows = 0L,
          message = msg
        )
        NULL
      }
    )
    if (is.null(raw)) {
      if (!isTRUE(had_error)) {
        attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
          provider = nm,
          operation = "schedule",
          status = "empty",
          rows = 0L,
          message = "Provider returned NULL"
        )
      }
      next
    }

    sched <- standardize_schedule(raw, date = date)
    if (nrow(sched) == 0) {
      attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
        provider = nm,
        operation = "schedule",
        status = "empty",
        rows = 0L,
        message = "Provider returned no games for date"
      )
      next
    }

    attempts[[length(attempts) + 1L]] <- .provider_attempt_row(
      provider = nm,
      operation = "schedule",
      status = "ok",
      rows = nrow(sched),
      message = NA_character_
    )
    return(list(provider = nm, data = sched, attempts = bind_rows(attempts)))
  }

  list(provider = NA_character_, data = standardize_schedule(NULL), attempts = bind_rows(attempts))
}

## -----------------------------------------------------------------------------
## Built-in cache provider
## -----------------------------------------------------------------------------

.cache_fetch_player_logs <- function(start_date, end_date, ...) {
  cache_dir <- .nba_cache_root()
  files <- list.files(cache_dir, pattern = "^player_box_\\d+\\.rds$", full.names = TRUE)

  backfill_dir <- file.path(cache_dir, "backfill")
  if (dir.exists(backfill_dir)) {
    bf_files <- list.files(backfill_dir, pattern = "^player_logs_\\d{4}-\\d{2}-\\d{2}\\.rds$", full.names = TRUE)
    files <- c(files, bf_files)
  }
  espn_dir <- file.path(cache_dir, "espn_logs")
  if (dir.exists(espn_dir)) {
    espn_files <- list.files(espn_dir, pattern = "^player_logs_\\d{4}-\\d{2}-\\d{2}\\.rds$", full.names = TRUE)
    files <- c(files, espn_files)
  }
  if (length(files) == 0) return(NULL)

  frames <- lapply(files, function(f) {
    tryCatch(readRDS(f), error = function(e) NULL)
  })
  frames <- Filter(function(x) !is.null(x) && nrow(x) > 0, frames)
  if (length(frames) == 0) return(NULL)

  bind_rows(frames) %>%
    mutate(game_date = as.Date(game_date)) %>%
    filter(game_date >= as.Date(start_date), game_date <= as.Date(end_date))
}

.cache_fetch_schedule <- function(date, ...) {
  date <- as.Date(date)
  if (is.na(date)) return(NULL)

  season <- if (month(date) >= 10) year(date) + 1L else year(date)
  cache_root <- .nba_cache_root()
  cache_file <- file.path(cache_root, sprintf("schedule_%d.rds", season))
  backfill_dir <- file.path(cache_root, "backfill")

  frames <- list()
  if (file.exists(cache_file)) {
    frames[[length(frames) + 1L]] <- tryCatch(readRDS(cache_file), error = function(e) NULL)
  }

  if (dir.exists(backfill_dir)) {
    date_file <- file.path(backfill_dir, sprintf("schedule_%s.rds", format(date, "%Y-%m-%d")))
    if (file.exists(date_file)) {
      frames[[length(frames) + 1L]] <- tryCatch(readRDS(date_file), error = function(e) NULL)
    }

    range_files <- list.files(
      backfill_dir,
      pattern = "^schedule_\\d{4}-\\d{2}-\\d{2}_\\d{4}-\\d{2}-\\d{2}.*\\.rds$",
      full.names = TRUE
    )
    if (length(range_files) > 0) {
      range_frames <- lapply(range_files, function(f) tryCatch(readRDS(f), error = function(e) NULL))
      frames <- c(frames, range_frames)
    }
  }

  frames <- Filter(function(x) !is.null(x) && nrow(x) > 0, frames)
  if (length(frames) == 0) return(NULL)

  ## Sprint 13: coerce ID columns to character before binding. Older cached
  ## schedule RDS files may have game_id stored as integer while newer ones
  ## use character; bind_rows rejects the mismatch.
  .id_cols <- c("game_id", "event_id", "home_team_id", "away_team_id",
                "home_team", "away_team")
  frames <- lapply(frames, function(x) {
    for (cc in intersect(.id_cols, names(x))) {
      x[[cc]] <- as.character(x[[cc]])
    }
    x
  })

  bind_rows(frames) %>%
    mutate(game_date = as.Date(game_date)) %>%
    filter(game_date == as.Date(date)) %>%
    distinct(game_id, .keep_all = TRUE)
}

.cache_available <- function() {
  cache_root <- .nba_cache_root()
  files <- list.files(cache_root, pattern = "^player_box_\\d+\\.rds$", full.names = TRUE)
  sched_files <- list.files(cache_root, pattern = "^schedule_\\d+\\.rds$", full.names = TRUE)
  bf_dir <- file.path(cache_root, "backfill")
  espn_dir <- file.path(cache_root, "espn_logs")
  bf <- if (dir.exists(bf_dir)) {
    list.files(bf_dir, pattern = "^(player_logs|schedule)_.*\\.rds$", full.names = TRUE)
  } else character(0)
  espn <- if (dir.exists(espn_dir)) {
    list.files(espn_dir, pattern = "^player_logs_\\d{4}-\\d{2}-\\d{2}\\.rds$", full.names = TRUE)
  } else character(0)
  length(c(files, sched_files, bf, espn)) > 0
}

register_nba_provider(
  name = "cache",
  fetch_player_logs = .cache_fetch_player_logs,
  fetch_schedule = .cache_fetch_schedule,
  is_available = .cache_available,
  description = "Local cached historical data"
)
