## =============================================================================
## NBAsimulation.R
##
## PURPOSE:  Core prediction engine for NBA player prop simulations using
## negative binomial distributions and Gaussian copula correlation.
##
## VERSION: 1.0.0
## LAST UPDATED: tracked via git history
##
## DEPENDENCIES:
##   dplyr, tidyr, purrr, tibble, lubridate, MASS, mvtnorm, Matrix
##   hoopR (optional - for historical NBA data), httr/jsonlite (for APIs)
##   R/nba_utils.R, R/logging.R, R/data_validation.R, R/prop_odds_api.R,
##   NBAmetrics.R
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(purrr)
  library(tibble)
  library(lubridate)
  library(MASS)
  library(mvtnorm)
}))

## Source support modules
`%||%` <- function(x, y) if (!is.null(x)) x else y

local({
  base_dir <- dirname(sys.frame(1)$ofile %||% getwd())
  sources <- c(
    file.path(base_dir, "R", "nba_utils.R"),
    file.path(base_dir, "R", "id_registry.R"),
    file.path(base_dir, "R", "logging.R"),
    file.path(base_dir, "R", "data_validation.R"),
    file.path(base_dir, "R", "prop_odds_api.R"),
    file.path(base_dir, "R", "providers", "provider_interface.R"),
    file.path(base_dir, "R", "providers", "provider_hoopr.R"),
    file.path(base_dir, "R", "providers", "provider_nba_official.R"),
    file.path(base_dir, "R", "providers", "provider_balldontlie.R"),
    file.path(base_dir, "R", "feature_engineering.R"),
    file.path(base_dir, "R", "minutes_model.R"),
    file.path(base_dir, "R", "blowout_model.R"),
    file.path(base_dir, "R", "sgp_engine.R"),
    file.path(base_dir, "R", "referee_ingestion.R"),
    file.path(base_dir, "R", "late_news_detector.R"),
    file.path(base_dir, "R", "usage_reallocation.R"),
    file.path(base_dir, "R", "clv_tracking.R"),
    file.path(base_dir, "R", "metrics_eval.R"),
    file.path(base_dir, "R", "calibration_apply.R"),
    file.path(base_dir, "R", "gating_calibration.R"),
    file.path(base_dir, "R", "backtest_integrity.R"),
    file.path(base_dir, "NBAmetrics.R")
  )
  for (src in sources) {
    if (file.exists(src)) {
      tryCatch(source(src), error = function(e) {
        message(sprintf("Note: Could not source %s: %s", basename(src), conditionMessage(e)))
      })
    }
  }
})

## Ensure logging functions exist (fallback if logging.R not loaded)
if (!exists("log_info", mode = "function")) {
  log_info  <- function(msg, ...) message(sprintf(paste0("[INFO] ", msg), ...))
  log_warn  <- function(msg, ...) warning(sprintf(paste0("[WARN] ", msg), ...))
  log_error <- function(msg, ...) message(sprintf(paste0("[ERROR] ", msg), ...))
  log_debug <- function(msg, ...) invisible(NULL)
}

## =============================================================================
## NAME NORMALISATION (for playerÃ¢â€ â€prop matching)
## =============================================================================

.normalize_name <- function(x) {
  x <- trimws(x)
  ## ASCII transliteration: ć→c, č→c, ü→u, ñ→n, etc.
  x <- iconv(x, from = "UTF-8", to = "ASCII//TRANSLIT", sub = "")
  x[is.na(x)] <- ""
  x <- tolower(x)
  x <- gsub("[^a-z ]", "", x)   # strip non-alpha (handles Jr., III, periods)
  x <- gsub("\\s+", " ", x)     # collapse whitespace
  trimws(x)
}

## Canonical team-name normalizer: converts full names or abbreviations to
## uppercase 3-letter abbreviations via nba_team_to_abbrev() when available.
.norm_team_vector <- function(x) {
  vals <- as.character(x %||% NA_character_)
  vals[!nzchar(trimws(vals))] <- NA_character_
  if (exists("nba_team_to_abbrev", mode = "function")) {
    vals <- vapply(vals, function(v) {
      if (is.na(v) || !nzchar(trimws(v))) return(NA_character_)
      raw <- trimws(as.character(v))
      out_abbr <- tryCatch(as.character(nba_team_to_abbrev(raw)), error = function(e) NA_character_)
      if (length(out_abbr) == 0 || is.na(out_abbr) || !nzchar(trimws(out_abbr))) out_abbr <- raw
      toupper(trimws(as.character(out_abbr)))
    }, character(1), USE.NAMES = FALSE)
  } else {
    vals <- toupper(trimws(vals))
  }
  vals[!nzchar(vals)] <- NA_character_
  vals
}

## =============================================================================
## DATA LOADING
## =============================================================================

## Determine NBA season from a date (NBA seasons span two calendar years;
## e.g. the 2024-25 season is referenced as "2025" in hoopR).
nba_season_from_date <- function(date) {
  date <- as.Date(date)
  m <- month(date)
  y <- year(date)
  if (m >= 10) y + 1L else as.integer(y)
}

nba_cache_dir <- function() {
  if (exists(".nba_cache_root", mode = "function")) {
    root <- tryCatch(.nba_cache_root(), error = function(e) NULL)
    if (is.character(root) && length(root) == 1L && nzchar(root)) {
      return(root)
    }
  }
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

nba_prop_csv_dir <- function() {
  root <- get0("NBA_PROP_CSV_DIR", envir = .GlobalEnv, inherits = TRUE, ifnotfound = NULL)
  if (is.character(root) && length(root) == 1L && nzchar(root)) {
    return(root)
  }
  env_root <- Sys.getenv("NBA_PROP_CSV_DIR", unset = "")
  if (nzchar(env_root)) {
    return(env_root)
  }
  cfg_root <- if (exists("PROP_LINES_CSV_DIR", inherits = TRUE)) as.character(PROP_LINES_CSV_DIR) else ""
  if (is.character(cfg_root) && length(cfg_root) == 1L && nzchar(cfg_root)) {
    return(cfg_root)
  }
  file.path("data", "props")
}

.refresh_prop_csv_artifacts <- function(lines, date, source_hint = NA_character_) {
  date <- as.Date(date)
  if (length(date) < 1 || is.na(date[[1]])) return(invisible(NULL))
  date <- as.Date(date[[1]])
  auto_refresh <- if (exists("PROP_CSV_AUTO_REFRESH", inherits = TRUE)) isTRUE(PROP_CSV_AUTO_REFRESH) else TRUE
  if (!isTRUE(auto_refresh)) return(invisible(NULL))
  if (is.null(lines) || !is.data.frame(lines)) return(invisible(NULL))

  n <- nrow(lines)
  run_date_chr <- as.character(date)
  pick_col <- function(df, candidates, default = NA_character_) {
    for (nm in candidates) if (nm %in% names(df)) return(df[[nm]])
    rep(default, nrow(df))
  }

  out <- tibble(
    date = rep(run_date_chr, n),
    game_date = rep(run_date_chr, n),
    event_id = as.character(pick_col(lines, c("event_id"), NA_character_)),
    game_id = as.character(pick_col(lines, c("game_id"), NA_character_)),
    commence_time_utc = as.character(pick_col(lines, c("commence_time_utc"), NA_character_)),
    home_team = as.character(pick_col(lines, c("home_team"), NA_character_)),
    away_team = as.character(pick_col(lines, c("away_team"), NA_character_)),
    player_id = as.character(pick_col(lines, c("player_id"), NA_character_)),
    player_name = as.character(pick_col(lines, c("player_name"), NA_character_)),
    team = as.character(pick_col(lines, c("team"), NA_character_)),
    stat = tolower(as.character(pick_col(lines, c("stat", "stat_type"), NA_character_))),
    line = suppressWarnings(as.numeric(pick_col(lines, c("line"), NA_real_))),
    over_odds = suppressWarnings(as.numeric(pick_col(lines, c("over_odds", "odds_over"), NA_real_))),
    under_odds = suppressWarnings(as.numeric(pick_col(lines, c("under_odds", "odds_under"), NA_real_))),
    sportsbook = as.character(pick_col(lines, c("sportsbook", "bookmaker"), NA_character_)),
    bookmaker = as.character(pick_col(lines, c("bookmaker", "sportsbook"), NA_character_)),
    last_update_utc = as.character(pick_col(lines, c("last_update_utc", "last_update"), NA_character_)),
    timestamp_missing = as.logical(pick_col(lines, c("timestamp_missing"), NA)),
    age_minutes = suppressWarnings(as.numeric(pick_col(lines, c("age_minutes"), NA_real_))),
    source = as.character(pick_col(lines, c("source"), source_hint %||% NA_character_))
  ) %>%
    mutate(
      stat = ifelse(is.na(stat) | !nzchar(stat), tolower(as.character(pick_col(lines, c("stat_type"), NA_character_))), stat),
      source = ifelse(is.na(source) | !nzchar(source), as.character(source_hint %||% "unknown"), source)
    ) %>%
    filter(!is.na(player_name), nzchar(trimws(player_name)), !is.na(stat), nzchar(trimws(stat))) %>%
    distinct(event_id, game_id, player_name, team, stat, line, over_odds, under_odds, sportsbook, .keep_all = TRUE)

  out_dir <- nba_prop_csv_dir()
  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
  write_dated <- if (exists("PROP_CSV_WRITE_DATED", inherits = TRUE)) isTRUE(PROP_CSV_WRITE_DATED) else TRUE
  write_latest <- if (exists("PROP_CSV_WRITE_LATEST", inherits = TRUE)) isTRUE(PROP_CSV_WRITE_LATEST) else TRUE

  if (isTRUE(write_dated)) {
    dated_file <- file.path(out_dir, sprintf("prop_lines_%s.csv", format(date, "%Y-%m-%d")))
    tryCatch(utils::write.csv(out, dated_file, row.names = FALSE), error = function(e) {
      log_warn("Could not refresh dated prop CSV %s: %s", dated_file, conditionMessage(e))
    })
  }
  if (isTRUE(write_latest)) {
    latest_file <- file.path(out_dir, "prop_lines.csv")
    tryCatch(utils::write.csv(out, latest_file, row.names = FALSE), error = function(e) {
      log_warn("Could not refresh latest prop CSV %s: %s", latest_file, conditionMessage(e))
    })
  }
  invisible(NULL)
}

.parse_utc_time_safe <- function(x) {
  suppressWarnings(as.POSIXct(
    as.character(x),
    tz = "UTC",
    tryFormats = c(
      "%Y-%m-%dT%H:%M:%OSZ",
      "%Y-%m-%dT%H:%M:%S%z",
      "%Y-%m-%dT%H:%MZ",
      "%Y-%m-%d %H:%M:%OS",
      "%Y-%m-%d %H:%M:%S"
    )
  ))
}

.format_utc_safe <- function(x) {
  if (length(x) == 0) return(character())
  ts <- .parse_utc_time_safe(x)
  out <- rep(NA_character_, length(ts))
  ok <- !is.na(ts)
  if (any(ok)) {
    out[ok] <- format(ts[ok], "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  }
  out
}

.cache_file_mtime_utc <- function(path) {
  if (is.null(path) || !nzchar(path) || !file.exists(path)) return(NA_character_)
  mt <- tryCatch(file.info(path)$mtime[[1]], error = function(e) NA)
  if (is.na(mt)) return(NA_character_)
  format(as.POSIXct(mt, tz = "UTC"), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}

.prop_missing_timestamp_force_stale <- function() {
  if (exists("PROP_MISSING_TIMESTAMP_FORCE_STALE")) {
    return(isTRUE(PROP_MISSING_TIMESTAMP_FORCE_STALE))
  }
  FALSE
}

.cohere_prop_line_metadata <- function(lines,
                                       fallback_timestamp_utc = NA_character_,
                                       force_missing_stale = FALSE) {
  if (is.null(lines) || !is.data.frame(lines)) return(lines)
  out <- as_tibble(lines)
  n <- nrow(out)
  if (n == 0) return(out)

  if (!"last_update_utc" %in% names(out)) {
    if ("last_update" %in% names(out)) {
      out$last_update_utc <- as.character(out$last_update)
    } else {
      out$last_update_utc <- NA_character_
    }
  }
  if (!"last_update" %in% names(out)) {
    out$last_update <- as.character(out$last_update_utc)
  }
  if (!"is_stale" %in% names(out)) out$is_stale <- NA
  if (!"timestamp_missing" %in% names(out)) out$timestamp_missing <- NA

  lu_raw <- as.character(out$last_update_utc %||% NA_character_)
  lu_raw <- trimws(lu_raw)
  lu_raw[lu_raw %in% c("", "NA", "NULL", "null")] <- NA_character_
  parsed <- .parse_utc_time_safe(lu_raw)

  fallback_ts <- .parse_utc_time_safe(fallback_timestamp_utc %||% NA_character_)
  if (length(fallback_ts) == 0 || is.na(fallback_ts[[1]])) {
    fallback_ts <- as.POSIXct(Sys.time(), tz = "UTC")
  } else {
    fallback_ts <- fallback_ts[[1]]
  }
  fallback_chr <- format(fallback_ts, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

  raw_missing <- is.na(parsed)
  lu_final <- lu_raw
  lu_final[raw_missing] <- fallback_chr
  parsed_final <- .parse_utc_time_safe(lu_final)
  age_min <- suppressWarnings(as.numeric(difftime(Sys.time(), parsed_final, units = "mins")))

  ts_missing_existing <- as.logical(out$timestamp_missing)
  ts_missing_final <- ifelse(is.na(ts_missing_existing), raw_missing, ts_missing_existing | raw_missing)

  stale_existing <- as.logical(out$is_stale)
  ttl <- if (exists("ODDS_STALENESS_TTL_MINUTES")) {
    suppressWarnings(as.numeric(ODDS_STALENESS_TTL_MINUTES))
  } else {
    120
  }
  if (is.na(ttl) || ttl <= 0) ttl <- 120

  stale_by_age <- is.na(age_min) | age_min > ttl
  stale_final <- ifelse(is.na(stale_existing), stale_by_age, stale_existing | stale_by_age)
  if (isTRUE(force_missing_stale)) stale_final <- stale_final | ts_missing_final

  out$last_update_utc <- lu_final
  out$last_update <- lu_final
  out$timestamp_missing <- as.logical(ts_missing_final)
  out$age_minutes <- suppressWarnings(as.numeric(age_min))
  out$is_stale <- as.logical(stale_final)
  out
}

## Canonical repair for standardized player logs when providers/caches omit
## opponent abbreviations. Uses only same-game team membership (exactly two teams)
## and leaves ambiguous games untouched.
.repair_log_opponents_from_game_rows <- function(logs) {
  if (is.null(logs) || !is.data.frame(logs) || nrow(logs) == 0) return(logs)
  out <- as_tibble(logs)
  if (!all(c("game_id", "team") %in% names(out))) return(out)
  if (!"opponent" %in% names(out)) out$opponent <- NA_character_

  out$game_id <- as.character(out$game_id)
  out$team <- .norm_team_vector(out$team)
  out$opponent <- .norm_team_vector(out$opponent)

  invalid_opp <- is.na(out$opponent) | !nzchar(out$opponent) | out$opponent == out$team
  if (!any(invalid_opp, na.rm = TRUE)) return(out)

  team_pairs <- out %>%
    filter(!is.na(game_id), nzchar(game_id), !is.na(team), nzchar(team)) %>%
    distinct(game_id, team) %>%
    group_by(game_id) %>%
    summarise(
      teams = list(sort(unique(team))),
      n_teams = length(unique(team)),
      .groups = "drop"
    ) %>%
    filter(n_teams == 2L) %>%
    transmute(
      game_id,
      team_a = vapply(teams, function(x) x[[1]], character(1)),
      team_b = vapply(teams, function(x) x[[2]], character(1))
    )

  if (nrow(team_pairs) == 0) return(out)

  before_missing <- sum(invalid_opp, na.rm = TRUE)
  out <- out %>%
    left_join(team_pairs, by = "game_id") %>%
    mutate(
      .opp_inferred = dplyr::case_when(
        !is.na(team_a) & !is.na(team) & team == team_a ~ team_b,
        !is.na(team_b) & !is.na(team) & team == team_b ~ team_a,
        TRUE ~ NA_character_
      ),
      opponent = if_else(
        invalid_opp & !is.na(.opp_inferred) & nzchar(.opp_inferred) & .opp_inferred != team,
        .opp_inferred,
        opponent
      )
    ) %>%
    dplyr::select(-team_a, -team_b, -.opp_inferred)

  after_invalid <- is.na(out$opponent) | !nzchar(out$opponent) | out$opponent == out$team
  attr(out, "opponent_repair_n_repaired") <- as.integer(before_missing - sum(after_invalid, na.rm = TRUE))
  attr(out, "opponent_repair_n_invalid_remaining") <- as.integer(sum(after_invalid, na.rm = TRUE))
  out
}

.prop_minutes_bucket <- function(x) {
  mins <- suppressWarnings(as.numeric(x))
  out <- rep("unknown", length(mins))
  out[is.finite(mins) & mins < 18] <- "<18"
  out[is.finite(mins) & mins >= 18 & mins < 26] <- "18-26"
  out[is.finite(mins) & mins >= 26 & mins < 34] <- "26-34"
  out[is.finite(mins) & mins >= 34] <- "34+"
  out
}

.latest_walk_forward_file <- function(backtest_dir = NULL) {
  bt_dir <- as.character(
    backtest_dir %||%
      if (exists("PROP_SIDE_BIAS_BACKTEST_DIR")) PROP_SIDE_BIAS_BACKTEST_DIR else
        if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else
          file.path("backtest", "results")
  )
  if (!nzchar(bt_dir) || !dir.exists(bt_dir)) return(NA_character_)
  files <- list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0) return(NA_character_)
  info <- file.info(files)
  files[[which.max(info$mtime)]]
}

.build_prop_side_bias_profile <- function(as_of_date = Sys.Date(),
                                          backtest_file = NULL,
                                          backtest_dir = NULL) {
  empty <- list(
    enabled = FALSE,
    reason = "disabled_or_unavailable",
    file = NA_character_,
    generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    lookback_days = as.integer(NA),
    reference_col = NA_character_,
    rows_used = 0L,
    train_rows_used = 0L,
    holdout_rows_used = 0L,
    stale_attenuation_enable = NA,
    stale_max_line_age_minutes = NA_real_,
    stale_half_life_minutes = NA_real_,
    bucket = tibble(),
    stat = tibble(),
    guard = tibble(),
    allowed_stats = character()
  )
  if (!exists("PROP_SIDE_BIAS_ADJUST_ENABLE") || !isTRUE(PROP_SIDE_BIAS_ADJUST_ENABLE)) {
    empty$reason <- "PROP_SIDE_BIAS_ADJUST_ENABLE=FALSE"
    return(empty)
  }

  bt_file <- as.character(backtest_file %||% .latest_walk_forward_file(backtest_dir))
  if (!nzchar(bt_file) || !file.exists(bt_file)) {
    empty$reason <- "no_walk_forward_file"
    return(empty)
  }

  bt <- tryCatch(utils::read.csv(bt_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(bt) || nrow(bt) == 0L) {
    empty$reason <- "walk_forward_empty_or_unreadable"
    empty$file <- bt_file
    return(empty)
  }
  if (!"actual_over" %in% names(bt)) {
    empty$reason <- "walk_forward_missing_actual_over"
    empty$file <- bt_file
    return(empty)
  }
  if ("projection_domain" %in% names(bt)) {
    bt <- bt[tolower(as.character(bt$projection_domain)) == "player_props", , drop = FALSE]
  }
  if (nrow(bt) == 0L) {
    empty$reason <- "no_player_prop_rows"
    empty$file <- bt_file
    return(empty)
  }

  actual <- suppressWarnings(as.numeric(bt$actual_over))
  keep <- !is.na(actual) & actual %in% c(0, 1)
  if ("actual_push" %in% names(bt)) {
    push <- suppressWarnings(as.integer(bt$actual_push))
    keep <- keep & (is.na(push) | push != 1L)
  }
  bt <- bt[keep, , drop = FALSE]
  if (nrow(bt) == 0L) {
    empty$reason <- "no_resolved_non_push_rows"
    empty$file <- bt_file
    return(empty)
  }

  as_of <- as.Date(as_of_date)
  if (is.na(as_of)) as_of <- Sys.Date()
  lookback_days <- suppressWarnings(as.integer(
    if (exists("PROP_SIDE_BIAS_LOOKBACK_DAYS")) PROP_SIDE_BIAS_LOOKBACK_DAYS else 45L
  ))
  if (is.na(lookback_days) || lookback_days < 7L) lookback_days <- 45L
  date_col <- c("resolved_game_date", "game_date", "date")[c("resolved_game_date", "game_date", "date") %in% names(bt)][1]
  if (!is.na(date_col)) {
    d <- suppressWarnings(as.Date(bt[[date_col]]))
    bt <- bt[!is.na(d) & d <= as_of & d >= as.Date(as_of - lookback_days + 1L), , drop = FALSE]
  }
  if (nrow(bt) == 0L) {
    empty$reason <- "no_rows_in_lookback_window"
    empty$file <- bt_file
    empty$lookback_days <- lookback_days
    return(empty)
  }

  preferred_col <- tolower(trimws(as.character(
    if (exists("PROP_SIDE_BIAS_REFERENCE_COL")) PROP_SIDE_BIAS_REFERENCE_COL else "prob_over_cal"
  )))
  cand <- unique(c(preferred_col, "prob_over_cal", "prob_over_recal", "prob_over", "blended_prob_over"))
  ref_col <- cand[cand %in% names(bt)][1]
  if (is.na(ref_col) || !nzchar(ref_col)) {
    empty$reason <- "no_reference_probability_column"
    empty$file <- bt_file
    empty$lookback_days <- lookback_days
    return(empty)
  }

  target_stats <- if (exists("PROP_SIDE_BIAS_TARGET_STATS")) {
    tolower(trimws(as.character(PROP_SIDE_BIAS_TARGET_STATS)))
  } else {
    c("points", "rebounds", "assists")
  }
  target_stats <- target_stats[!is.na(target_stats) & nzchar(target_stats)]
  if (length(target_stats) == 0L) target_stats <- c("points", "rebounds", "assists")

  stat_col <- c("stat", "stat_type")[c("stat", "stat_type") %in% names(bt)][1]
  if (is.na(stat_col)) {
    empty$reason <- "no_stat_column"
    empty$file <- bt_file
    empty$lookback_days <- lookback_days
    return(empty)
  }
  stat <- tolower(as.character(bt[[stat_col]]))
  pred <- suppressWarnings(as.numeric(bt[[ref_col]]))
  actual <- suppressWarnings(as.numeric(bt$actual_over))
  work_date <- rep(as.Date(NA), nrow(bt))
  if (!is.na(date_col)) {
    work_date <- suppressWarnings(as.Date(bt[[date_col]]))
  }
  line_ts_col <- c("line_timestamp_utc", "last_update_utc")[c("line_timestamp_utc", "last_update_utc") %in% names(bt)][1]
  commence_col <- c("commence_time_utc", "game_start_utc")[c("commence_time_utc", "game_start_utc") %in% names(bt)][1]
  line_ts_raw <- if (!is.na(line_ts_col)) as.character(bt[[line_ts_col]]) else rep(NA_character_, nrow(bt))
  commence_raw <- if (!is.na(commence_col)) as.character(bt[[commence_col]]) else rep(NA_character_, nrow(bt))
  line_ts <- .parse_utc_time_safe(line_ts_raw)
  commence_ts <- .parse_utc_time_safe(commence_raw)
  line_age_minutes <- suppressWarnings(as.numeric(difftime(commence_ts, line_ts, units = "mins")))

  stale_attn_enable <- exists("PROP_SIDE_BIAS_STALE_ATTENUATION_ENABLE") && isTRUE(PROP_SIDE_BIAS_STALE_ATTENUATION_ENABLE)
  stale_max_age <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_STALE_MAX_LINE_AGE_MINUTES")) PROP_SIDE_BIAS_STALE_MAX_LINE_AGE_MINUTES else 120
  ))
  stale_half_life <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_STALE_HALF_LIFE_MINUTES")) PROP_SIDE_BIAS_STALE_HALF_LIFE_MINUTES else 240
  ))
  if (!is.finite(stale_max_age) || stale_max_age < 0) stale_max_age <- 120
  if (!is.finite(stale_half_life) || stale_half_life <= 0) stale_half_life <- 240
  empty$stale_attenuation_enable <- isTRUE(stale_attn_enable)
  empty$stale_max_line_age_minutes <- suppressWarnings(as.numeric(stale_max_age))
  empty$stale_half_life_minutes <- suppressWarnings(as.numeric(stale_half_life))

  fit_weight <- rep(1.0, nrow(bt))
  if (isTRUE(stale_attn_enable)) {
    age <- line_age_minutes
    penalize <- is.finite(age) & age > stale_max_age
    fit_weight[penalize] <- exp(-(age[penalize] - stale_max_age) / stale_half_life)
    fit_weight[!is.finite(fit_weight) | fit_weight <= 0] <- 0.01
    fit_weight <- pmin(pmax(fit_weight, 0.01), 1.0)
  }

  minutes_src <- rep(NA_real_, nrow(bt))
  min_col <- c("context_minutes_recent_mean", "projected_minutes", "minutes", "model_minutes")[c("context_minutes_recent_mean", "projected_minutes", "minutes", "model_minutes") %in% names(bt)][1]
  if (!is.na(min_col)) minutes_src <- suppressWarnings(as.numeric(bt[[min_col]]))
  minute_bucket <- .prop_minutes_bucket(minutes_src)

  work <- tibble(
    stat = stat,
    pred = pred,
    actual = actual,
    minute_bucket = minute_bucket,
    work_date = work_date,
    line_age_minutes = suppressWarnings(as.numeric(line_age_minutes)),
    fit_weight = suppressWarnings(as.numeric(fit_weight)),
    over_odds = if ("over_odds" %in% names(bt)) suppressWarnings(as.numeric(bt$over_odds)) else NA_real_,
    under_odds = if ("under_odds" %in% names(bt)) suppressWarnings(as.numeric(bt$under_odds)) else NA_real_
  ) %>%
    filter(stat %in% target_stats, is.finite(pred), pred > 0, pred < 1, actual %in% c(0, 1))

  if (nrow(work) == 0L) {
    empty$reason <- "no_rows_after_filters"
    empty$file <- bt_file
    empty$lookback_days <- lookback_days
    empty$reference_col <- ref_col
    return(empty)
  }

  min_bucket_n <- suppressWarnings(as.integer(
    if (exists("PROP_SIDE_BIAS_MIN_ROWS_BUCKET")) PROP_SIDE_BIAS_MIN_ROWS_BUCKET else 80L
  ))
  min_stat_n <- suppressWarnings(as.integer(
    if (exists("PROP_SIDE_BIAS_MIN_ROWS_STAT")) PROP_SIDE_BIAS_MIN_ROWS_STAT else 200L
  ))
  shrink_k <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_SHRINK_K")) PROP_SIDE_BIAS_SHRINK_K else 150
  ))
  max_shift <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_MAX_LOGIT_SHIFT")) PROP_SIDE_BIAS_MAX_LOGIT_SHIFT else 0.35
  ))
  if (!is.finite(min_bucket_n) || min_bucket_n < 20L) min_bucket_n <- 80L
  if (!is.finite(min_stat_n) || min_stat_n < 50L) min_stat_n <- 200L
  if (!is.finite(shrink_k) || shrink_k < 1) shrink_k <- 150
  if (!is.finite(max_shift) || max_shift <= 0) max_shift <- 0.35

  .clamp <- function(p) pmin(pmax(p, 1e-6), 1 - 1e-6)
  .summ <- function(df, minute_bucket_value = NULL) {
    if (nrow(df) == 0L) {
      return(tibble(
        stat = character(),
        minute_bucket = character(),
        n = integer(),
        n_eff = numeric(),
        mean_pred = numeric(),
        hit_rate = numeric(),
        residual = numeric(),
        raw_logit_shift = numeric(),
        shrink_w = numeric(),
        shift_logit = numeric()
      ))
    }
    if (!is.null(minute_bucket_value)) df$minute_bucket <- minute_bucket_value
    df %>%
      group_by(stat, minute_bucket) %>%
      summarise(
        n = n(),
        n_eff = sum(pmax(suppressWarnings(as.numeric(fit_weight)), 0), na.rm = TRUE),
        mean_pred = {
          w <- pmax(suppressWarnings(as.numeric(fit_weight)), 0)
          ifelse(sum(w, na.rm = TRUE) > 0, stats::weighted.mean(pred, w, na.rm = TRUE), mean(pred, na.rm = TRUE))
        },
        hit_rate = {
          w <- pmax(suppressWarnings(as.numeric(fit_weight)), 0)
          ifelse(sum(w, na.rm = TRUE) > 0, stats::weighted.mean(actual, w, na.rm = TRUE), mean(actual, na.rm = TRUE))
        },
        residual = hit_rate - mean_pred,
        raw_logit_shift = qlogis(pmin(pmax(hit_rate, 1e-6), 1 - 1e-6)) - qlogis(pmin(pmax(mean_pred, 1e-6), 1 - 1e-6)),
        .groups = "drop"
      ) %>%
      mutate(
        shrink_w = pmin(1, n_eff / (n_eff + shrink_k)),
        shift_logit = pmax(pmin(raw_logit_shift * shrink_w, max_shift), -max_shift)
      ) %>%
      arrange(stat, minute_bucket)
  }

  .apply_shift_rows <- function(df_eval, bucket_tbl_in, stat_tbl_in, stat_scale_tbl = NULL) {
    if (nrow(df_eval) == 0L) return(tibble())
    b_tbl <- as_tibble(bucket_tbl_in) %>%
      transmute(
        stat = tolower(as.character(stat)),
        minute_bucket = as.character(minute_bucket),
        shift_bucket = suppressWarnings(as.numeric(shift_logit)),
        n_bucket = suppressWarnings(as.integer(n))
      )
    s_tbl <- as_tibble(stat_tbl_in) %>%
      transmute(
        stat = tolower(as.character(stat)),
        shift_stat = suppressWarnings(as.numeric(shift_logit)),
        n_stat = suppressWarnings(as.integer(n))
      )
    scale_tbl <- tibble()
    if (is.data.frame(stat_scale_tbl) &&
        nrow(stat_scale_tbl) > 0L &&
        all(c("stat", "shift_scale") %in% names(stat_scale_tbl))) {
      scale_tbl <- as_tibble(stat_scale_tbl) %>%
        transmute(
          stat = tolower(as.character(stat)),
          shift_scale = suppressWarnings(as.numeric(shift_scale))
        ) %>%
        filter(!is.na(stat), nzchar(stat), is.finite(shift_scale)) %>%
        distinct(stat, .keep_all = TRUE)
    }
    out <- as_tibble(df_eval) %>%
      left_join(b_tbl, by = c("stat", "minute_bucket")) %>%
      left_join(s_tbl, by = "stat")
    if (nrow(scale_tbl) > 0L) {
      out <- out %>% left_join(scale_tbl, by = "stat")
    }
    if (!"shift_scale" %in% names(out)) out$shift_scale <- 1.0
    out <- out %>%
      mutate(
        shift_scale = ifelse(is.finite(shift_scale), pmin(pmax(shift_scale, 0), 1), 1.0),
        .use_bucket = !is.na(shift_bucket) & is.finite(shift_bucket) & !is.na(n_bucket) & n_bucket >= min_bucket_n,
        .use_stat = !.use_bucket & !is.na(shift_stat) & is.finite(shift_stat) & !is.na(n_stat) & n_stat >= min_stat_n,
        shift_logit = ifelse(.use_bucket, shift_bucket, ifelse(.use_stat, shift_stat, 0)) * shift_scale
      )
    p0 <- suppressWarnings(as.numeric(out$pred))
    p1 <- p0
    ok <- is.finite(p0) & is.finite(out$shift_logit)
    p1[ok] <- plogis(qlogis(.clamp(p0[ok])) + out$shift_logit[ok])
    y <- suppressWarnings(as.numeric(out$actual))
    out$pred_adj <- p1
    out$logloss_base <- -(y * log(.clamp(p0)) + (1 - y) * log(1 - .clamp(p0)))
    out$logloss_adj <- -(y * log(.clamp(p1)) + (1 - y) * log(1 - .clamp(p1)))
    out$brier_base <- (p0 - y)^2
    out$brier_adj <- (p1 - y)^2
    out
  }

  .summarize_holdout <- function(df_rows) {
    if (nrow(df_rows) == 0L) {
      return(tibble(
        holdout_n = 0L,
        holdout_n_eff = NA_real_,
        delta_logloss = NA_real_,
        delta_brier = NA_real_,
        holdout_odds_n = 0L,
        base_pos_over_n = 0L,
        base_pos_under_n = 0L,
        adj_pos_over_n = 0L,
        adj_pos_under_n = 0L,
        base_ev_imbalance = NA_real_,
        adj_ev_imbalance = NA_real_,
        delta_ev_imbalance = NA_real_
      ))
    }
    h <- as_tibble(df_rows) %>%
      mutate(
        over_odds = suppressWarnings(as.numeric(over_odds)),
        under_odds = suppressWarnings(as.numeric(under_odds)),
        .has_odds_pair = is.finite(over_odds) & is.finite(under_odds),
        .w = pmax(suppressWarnings(as.numeric(fit_weight)), 0.01),
        .ev_over_base = ifelse(.has_odds_pair, expected_value_units(pred, over_odds), NA_real_),
        .ev_under_base = ifelse(.has_odds_pair, expected_value_units(1 - pred, under_odds), NA_real_),
        .ev_over_adj = ifelse(.has_odds_pair, expected_value_units(pred_adj, over_odds), NA_real_),
        .ev_under_adj = ifelse(.has_odds_pair, expected_value_units(1 - pred_adj, under_odds), NA_real_)
      )
    holdout_odds_n <- sum(h$.has_odds_pair, na.rm = TRUE)
    base_pos_over_n <- sum(h$.has_odds_pair & h$.ev_over_base > 0, na.rm = TRUE)
    base_pos_under_n <- sum(h$.has_odds_pair & h$.ev_under_base > 0, na.rm = TRUE)
    adj_pos_over_n <- sum(h$.has_odds_pair & h$.ev_over_adj > 0, na.rm = TRUE)
    adj_pos_under_n <- sum(h$.has_odds_pair & h$.ev_under_adj > 0, na.rm = TRUE)
    base_ev_imbalance <- if (holdout_odds_n > 0L) {
      abs(base_pos_over_n - base_pos_under_n) / holdout_odds_n
    } else {
      NA_real_
    }
    adj_ev_imbalance <- if (holdout_odds_n > 0L) {
      abs(adj_pos_over_n - adj_pos_under_n) / holdout_odds_n
    } else {
      NA_real_
    }
    tibble(
      holdout_n = as.integer(nrow(h)),
      holdout_n_eff = sum(h$.w, na.rm = TRUE),
      delta_logloss = ifelse(sum(h$.w, na.rm = TRUE) > 0, stats::weighted.mean(h$logloss_adj - h$logloss_base, h$.w, na.rm = TRUE), mean(h$logloss_adj - h$logloss_base, na.rm = TRUE)),
      delta_brier = ifelse(sum(h$.w, na.rm = TRUE) > 0, stats::weighted.mean(h$brier_adj - h$brier_base, h$.w, na.rm = TRUE), mean(h$brier_adj - h$brier_base, na.rm = TRUE)),
      holdout_odds_n = as.integer(holdout_odds_n),
      base_pos_over_n = as.integer(base_pos_over_n),
      base_pos_under_n = as.integer(base_pos_under_n),
      adj_pos_over_n = as.integer(adj_pos_over_n),
      adj_pos_under_n = as.integer(adj_pos_under_n),
      base_ev_imbalance = suppressWarnings(as.numeric(base_ev_imbalance)),
      adj_ev_imbalance = suppressWarnings(as.numeric(adj_ev_imbalance)),
      delta_ev_imbalance = suppressWarnings(as.numeric(adj_ev_imbalance - base_ev_imbalance))
    )
  }

  guard_enable <- exists("PROP_SIDE_BIAS_GUARD_ENABLE") && isTRUE(PROP_SIDE_BIAS_GUARD_ENABLE)
  holdout_days <- suppressWarnings(as.integer(
    if (exists("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS")) PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS else 7L
  ))
  holdout_min_n <- suppressWarnings(as.integer(
    if (exists("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT")) PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT else 80L
  ))
  guard_max_dll <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS")) PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS else 0
  ))
  guard_max_dbrier <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER")) PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER else 0
  ))
  guard_max_dimb <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE")) PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE else 0
  ))
  guard_scale_grid <- suppressWarnings(as.numeric(
    if (exists("PROP_SIDE_BIAS_GUARD_SCALE_GRID")) PROP_SIDE_BIAS_GUARD_SCALE_GRID else c(1.0, 0.75, 0.5, 0.35, 0.25, 0.15, 0.1)
  ))
  if (!is.finite(holdout_days) || holdout_days < 1L) holdout_days <- 7L
  if (!is.finite(holdout_min_n) || holdout_min_n < 1L) holdout_min_n <- 80L
  if (!is.finite(guard_max_dll)) guard_max_dll <- 0
  if (!is.finite(guard_max_dbrier)) guard_max_dbrier <- 0
  if (!is.finite(guard_max_dimb)) guard_max_dimb <- 0
  guard_scale_grid <- unique(guard_scale_grid[is.finite(guard_scale_grid) & guard_scale_grid > 0 & guard_scale_grid <= 1])
  guard_scale_grid <- sort(guard_scale_grid, decreasing = TRUE)
  if (length(guard_scale_grid) == 0L) guard_scale_grid <- c(1.0, 0.5, 0.25, 0.1)

  train_df <- work
  holdout_df <- work[0, , drop = FALSE]
  if (isTRUE(guard_enable) && any(!is.na(work$work_date))) {
    holdout_start <- as.Date(as_of - holdout_days + 1L)
    holdout_df <- work %>%
      filter(!is.na(work_date), work_date >= holdout_start, work_date <= as_of)
    train_df <- work %>%
      filter(is.na(work_date) | work_date < holdout_start)
  }

  fit_df <- if (nrow(train_df) > 0) train_df else work
  bucket_tbl <- .summ(fit_df)
  stat_tbl <- .summ(fit_df, minute_bucket_value = "all")

  all_target_tbl <- tibble(stat = sort(unique(target_stats)))
  guard_tbl <- all_target_tbl %>%
    mutate(
      holdout_n = as.integer(NA),
      delta_logloss = NA_real_,
      delta_brier = NA_real_,
      guard_shift_scale = NA_real_,
      allow = TRUE,
      reason = "guard_disabled"
    )
  allowed_stats <- as.character(all_target_tbl$stat)
  if (isTRUE(guard_enable)) {
    if (nrow(train_df) == 0L) {
      guard_tbl <- all_target_tbl %>%
        mutate(
          holdout_n = 0L,
          delta_logloss = NA_real_,
          delta_brier = NA_real_,
          guard_shift_scale = 0,
          allow = FALSE,
          reason = "no_train_rows"
        )
      allowed_stats <- character()
    } else if (nrow(holdout_df) == 0L) {
      guard_tbl <- all_target_tbl %>%
        mutate(
          holdout_n = 0L,
          delta_logloss = NA_real_,
          delta_brier = NA_real_,
          guard_shift_scale = 0,
          allow = FALSE,
          reason = "no_holdout_rows"
        )
      allowed_stats <- character()
    } else {
      split_holdout <- split(holdout_df, holdout_df$stat)
      guard_rows <- lapply(as.character(all_target_tbl$stat), function(stat_name) {
        stat_holdout <- as_tibble(split_holdout[[stat_name]] %||% tibble())
        if (nrow(stat_holdout) == 0L) {
          return(tibble(
            stat = stat_name,
            holdout_n = 0L,
            holdout_n_eff = NA_real_,
            delta_logloss = NA_real_,
            delta_brier = NA_real_,
            holdout_odds_n = 0L,
            base_pos_over_n = 0L,
            base_pos_under_n = 0L,
            adj_pos_over_n = 0L,
            adj_pos_under_n = 0L,
            base_ev_imbalance = NA_real_,
            adj_ev_imbalance = NA_real_,
            delta_ev_imbalance = NA_real_,
            guard_shift_scale = 0,
            allow = FALSE,
            reason = "no_holdout_rows"
          ))
        }
        if (nrow(stat_holdout) < holdout_min_n) {
          m <- .summarize_holdout(.apply_shift_rows(
            stat_holdout,
            bucket_tbl,
            stat_tbl,
            stat_scale_tbl = tibble(stat = stat_name, shift_scale = 1.0)
          ))
          return(m %>%
                   mutate(
                     stat = stat_name,
                     guard_shift_scale = 0,
                     allow = FALSE,
                     reason = sprintf("insufficient_holdout_n(<%d)", holdout_min_n)
                   ) %>%
                   dplyr::select(stat, everything()))
        }

        scale_eval <- lapply(guard_scale_grid, function(sc) {
          .summarize_holdout(.apply_shift_rows(
            stat_holdout,
            bucket_tbl,
            stat_tbl,
            stat_scale_tbl = tibble(stat = stat_name, shift_scale = sc)
          )) %>%
            mutate(guard_shift_scale = suppressWarnings(as.numeric(sc)))
        })
        eval_tbl <- bind_rows(scale_eval)
        if (nrow(eval_tbl) == 0L) {
          return(tibble(
            stat = stat_name,
            holdout_n = nrow(stat_holdout),
            holdout_n_eff = NA_real_,
            delta_logloss = NA_real_,
            delta_brier = NA_real_,
            holdout_odds_n = 0L,
            base_pos_over_n = 0L,
            base_pos_under_n = 0L,
            adj_pos_over_n = 0L,
            adj_pos_under_n = 0L,
            base_ev_imbalance = NA_real_,
            adj_ev_imbalance = NA_real_,
            delta_ev_imbalance = NA_real_,
            guard_shift_scale = 0,
            allow = FALSE,
            reason = "missing_holdout_metrics"
          ))
        }

        eval_tbl <- eval_tbl %>%
          mutate(
            .imbalance_ok = ifelse(
              holdout_odds_n > 0L,
              is.finite(delta_ev_imbalance) & delta_ev_imbalance <= guard_max_dimb,
              TRUE
            ),
            .pass = is.finite(delta_logloss) & is.finite(delta_brier) &
              delta_logloss <= guard_max_dll &
              delta_brier <= guard_max_dbrier &
              .imbalance_ok
          )
        pass_tbl <- eval_tbl %>%
          filter(.pass) %>%
          arrange(desc(guard_shift_scale))

        if (nrow(pass_tbl) > 0L) {
          chosen <- pass_tbl[1, , drop = FALSE]
          chosen_reason <- ifelse(
            suppressWarnings(as.numeric(chosen$guard_shift_scale[[1]])) < 0.999999,
            sprintf("pass_scaled(%.2f)", suppressWarnings(as.numeric(chosen$guard_shift_scale[[1]]))),
            "pass"
          )
          return(chosen %>%
                   mutate(
                     stat = stat_name,
                     allow = TRUE,
                     reason = chosen_reason
                   ) %>%
                   dplyr::select(-.imbalance_ok, -.pass) %>%
                   dplyr::select(stat, everything()))
        }

        full_tbl <- eval_tbl %>%
          arrange(desc(guard_shift_scale))
        chosen <- full_tbl[1, , drop = FALSE]
        fail_reason <- dplyr::case_when(
          !is.finite(chosen$delta_logloss[[1]]) | !is.finite(chosen$delta_brier[[1]]) ~ "missing_holdout_metrics",
          chosen$delta_logloss[[1]] > guard_max_dll ~ sprintf("delta_logloss>%.6f", guard_max_dll),
          chosen$delta_brier[[1]] > guard_max_dbrier ~ sprintf("delta_brier>%.6f", guard_max_dbrier),
          chosen$holdout_odds_n[[1]] > 0L & !is.finite(chosen$delta_ev_imbalance[[1]]) ~ "missing_ev_imbalance",
          chosen$holdout_odds_n[[1]] > 0L & chosen$delta_ev_imbalance[[1]] > guard_max_dimb ~ sprintf("delta_ev_imbalance>%.6f", guard_max_dimb),
          TRUE ~ "no_nonworsening_scale"
        )
        chosen$guard_shift_scale <- 0
        chosen %>%
          mutate(
            stat = stat_name,
            allow = FALSE,
            reason = fail_reason
          ) %>%
          dplyr::select(-.imbalance_ok, -.pass) %>%
          dplyr::select(stat, everything())
      })
      guard_tbl <- bind_rows(guard_rows) %>%
        mutate(
          holdout_n = ifelse(is.na(holdout_n), 0L, as.integer(holdout_n)),
          holdout_odds_n = ifelse(is.na(holdout_odds_n), 0L, as.integer(holdout_odds_n)),
          guard_shift_scale = ifelse(is.finite(guard_shift_scale), pmin(pmax(guard_shift_scale, 0), 1), 0)
        )
      allowed_stats <- as.character(guard_tbl$stat[guard_tbl$allow %in% TRUE])
    }
  }

  empty$enabled <- TRUE
  empty$reason <- if (isTRUE(guard_enable) && length(allowed_stats) == 0L) {
    "ok_guard_blocked_all_stats"
  } else {
    "ok"
  }
  empty$file <- bt_file
  empty$lookback_days <- lookback_days
  empty$reference_col <- ref_col
  empty$rows_used <- as.integer(nrow(work))
  empty$train_rows_used <- as.integer(nrow(train_df))
  empty$holdout_rows_used <- as.integer(nrow(holdout_df))
  empty$bucket <- bucket_tbl
  empty$stat <- stat_tbl
  empty$guard <- guard_tbl
  empty$allowed_stats <- allowed_stats
  empty
}

.apply_prop_side_bias_adjustment <- function(prop_df,
                                             player_rates = NULL,
                                             profile = NULL,
                                             prob_col = "prob_over_model_for_blend") {
  out <- as_tibble(prop_df %||% tibble())
  if (nrow(out) == 0L) return(out)
  if (!prob_col %in% names(out)) return(out)

  if (!is.list(profile) || !isTRUE(profile$enabled) ||
      !is.data.frame(profile$bucket) || nrow(profile$bucket) == 0L ||
      !is.data.frame(profile$stat) || nrow(profile$stat) == 0L) {
    out$side_bias_minutes_bucket <- .prop_minutes_bucket(if ("projected_minutes" %in% names(out)) out$projected_minutes else NA_real_)
    out$side_bias_shift_source <- "none"
    out$side_bias_shift_logit <- 0
    out$side_bias_n <- NA_integer_
    out[[paste0(prob_col, "_pre_side_bias")]] <- suppressWarnings(as.numeric(out[[prob_col]]))
    return(out)
  }

  stat_col <- c("stat", "stat_type")[c("stat", "stat_type") %in% names(out)][1]
  if (is.na(stat_col)) return(out)
  out$stat <- tolower(as.character(out[[stat_col]]))

  if (!"projected_minutes" %in% names(out) || all(!is.finite(suppressWarnings(as.numeric(out$projected_minutes))))) {
    if (is.data.frame(player_rates) && nrow(player_rates) > 0 &&
        all(c("player_id", "projected_minutes") %in% names(player_rates)) && "player_id" %in% names(out)) {
      if (!"projected_minutes" %in% names(out)) out$projected_minutes <- NA_real_
      mins_map <- as_tibble(player_rates) %>%
        transmute(
          player_id = as.character(player_id),
          projected_minutes_rate = suppressWarnings(as.numeric(projected_minutes))
        ) %>%
        distinct(player_id, .keep_all = TRUE)
      out <- out %>%
        mutate(player_id = as.character(player_id)) %>%
        left_join(mins_map, by = "player_id") %>%
        mutate(projected_minutes = dplyr::coalesce(projected_minutes, projected_minutes_rate)) %>%
        dplyr::select(-dplyr::any_of("projected_minutes_rate"))
    } else if (!"projected_minutes" %in% names(out)) {
      out$projected_minutes <- NA_real_
    }
  }

  out$side_bias_minutes_bucket <- .prop_minutes_bucket(out$projected_minutes)
  base_prob <- suppressWarnings(as.numeric(out[[prob_col]]))
  out[[paste0(prob_col, "_pre_side_bias")]] <- base_prob

  min_bucket_n <- suppressWarnings(as.integer(
    if (exists("PROP_SIDE_BIAS_MIN_ROWS_BUCKET")) PROP_SIDE_BIAS_MIN_ROWS_BUCKET else 80L
  ))
  min_stat_n <- suppressWarnings(as.integer(
    if (exists("PROP_SIDE_BIAS_MIN_ROWS_STAT")) PROP_SIDE_BIAS_MIN_ROWS_STAT else 200L
  ))
  if (!is.finite(min_bucket_n) || min_bucket_n < 20L) min_bucket_n <- 80L
  if (!is.finite(min_stat_n) || min_stat_n < 50L) min_stat_n <- 200L

  allowed_stats <- unique(tolower(as.character(profile$allowed_stats %||% character())))
  allowed_stats <- allowed_stats[!is.na(allowed_stats) & nzchar(allowed_stats)]
  has_allowlist <- length(allowed_stats) > 0L
  guard_tbl <- as_tibble(profile$guard %||% tibble())
  guard_scale_col <- if ("guard_shift_scale" %in% names(guard_tbl)) {
    "guard_shift_scale"
  } else if ("shift_scale" %in% names(guard_tbl)) {
    "shift_scale"
  } else {
    NA_character_
  }
  if (nrow(guard_tbl) > 0L && all(c("stat", "allow") %in% names(guard_tbl))) {
    guard_tbl <- guard_tbl %>%
      transmute(
        stat = tolower(as.character(stat)),
        side_bias_guard_allow = as.logical(allow),
        side_bias_guard_reason = as.character(reason %||% ""),
        side_bias_guard_scale = if (!is.na(guard_scale_col)) {
          suppressWarnings(as.numeric(.data[[guard_scale_col]]))
        } else {
          1.0
        }
      )
  } else {
    guard_tbl <- tibble()
  }

  bucket_tbl <- as_tibble(profile$bucket) %>%
    transmute(
      stat = tolower(as.character(stat)),
      side_bias_minutes_bucket = as.character(minute_bucket),
      shift_bucket = suppressWarnings(as.numeric(shift_logit)),
      n_bucket = suppressWarnings(as.integer(n))
    )
  stat_tbl <- as_tibble(profile$stat) %>%
    transmute(
      stat = tolower(as.character(stat)),
      shift_stat = suppressWarnings(as.numeric(shift_logit)),
      n_stat = suppressWarnings(as.integer(n))
    )

  out <- out %>%
    mutate(.stat_allowed = if (has_allowlist) stat %in% allowed_stats else TRUE) %>%
    left_join(bucket_tbl, by = c("stat", "side_bias_minutes_bucket")) %>%
    left_join(stat_tbl, by = "stat")
  if (nrow(guard_tbl) > 0L) {
    out <- out %>% left_join(guard_tbl, by = "stat")
  }
  if (!"side_bias_guard_allow" %in% names(out)) out$side_bias_guard_allow <- NA
  if (!"side_bias_guard_reason" %in% names(out)) out$side_bias_guard_reason <- NA_character_
  if (!"side_bias_guard_scale" %in% names(out)) out$side_bias_guard_scale <- NA_real_
  out <- out %>%
    mutate(
      side_bias_guard_scale = ifelse(
        is.finite(side_bias_guard_scale),
        pmin(pmax(suppressWarnings(as.numeric(side_bias_guard_scale)), 0), 1),
        1.0
      ),
      side_bias_guard_allow = ifelse(
        is.na(side_bias_guard_allow),
        .stat_allowed,
        .stat_allowed & as.logical(side_bias_guard_allow)
      ),
      side_bias_guard_reason = ifelse(
        !is.na(side_bias_guard_allow) & side_bias_guard_allow,
        ifelse(is.na(side_bias_guard_reason) | !nzchar(side_bias_guard_reason), "pass", side_bias_guard_reason),
        ifelse(!.stat_allowed, "not_allowlisted", ifelse(is.na(side_bias_guard_reason) | !nzchar(side_bias_guard_reason), "guard_blocked", side_bias_guard_reason))
      ),
      .use_bucket = side_bias_guard_allow & !is.na(shift_bucket) & is.finite(shift_bucket) & !is.na(n_bucket) & n_bucket >= min_bucket_n,
      .use_stat = side_bias_guard_allow & !.use_bucket & !is.na(shift_stat) & is.finite(shift_stat) & !is.na(n_stat) & n_stat >= min_stat_n,
      side_bias_shift_logit = ifelse(.use_bucket, shift_bucket, ifelse(.use_stat, shift_stat, 0)) * side_bias_guard_scale,
      side_bias_n = ifelse(.use_bucket, n_bucket, ifelse(.use_stat, n_stat, NA_integer_)),
      side_bias_shift_source = ifelse(!side_bias_guard_allow, "guard_blocked", ifelse(.use_bucket, "bucket", ifelse(.use_stat, "stat", "none")))
    )

  clamp <- function(p) pmin(pmax(p, 1e-6), 1 - 1e-6)
  adj_prob <- base_prob
  ok <- is.finite(base_prob) & is.finite(out$side_bias_shift_logit)
  adj_prob[ok] <- plogis(qlogis(clamp(base_prob[ok])) + out$side_bias_shift_logit[ok])
  out[[prob_col]] <- adj_prob

  out %>%
    dplyr::select(-dplyr::any_of(c(".use_bucket", ".use_stat", ".stat_allowed", "shift_bucket", "n_bucket", "shift_stat", "n_stat")))
}

## Load historical player game logs via multi-provider interface with RDS caching.
safe_load_player_logs <- function(start_date, end_date, force_refresh = FALSE) {
  start_date <- as.Date(start_date)
  end_date   <- as.Date(end_date)
  log_info("Loading player logs from %s to %s", start_date, end_date)

  .empty_logs <- function() {
    tibble(
      game_id = character(), game_date = as.Date(character()),
      season = integer(), player_id = character(),
      player_name = character(), team = character(),
      opponent = character(), is_home = logical(),
      starter = logical(), minutes = numeric(),
      points = numeric(), rebounds = numeric(),
      assists = numeric(), steals = numeric(),
      blocks = numeric(), turnovers = numeric(),
      fg_made = numeric(), fg_attempted = numeric(),
      ft_made = numeric(), fg3_made = numeric()
    )
  }

  ## Determine seasons to load
  start_season <- nba_season_from_date(start_date)
  end_season   <- nba_season_from_date(end_date)
  seasons      <- seq(start_season, end_season)

  cache_dir <- nba_cache_dir()
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)

  cached_logs <- list()
  stale_logs <- list()
  missing_or_stale <- integer(0)

  for (s in seasons) {
    cache_file <- file.path(cache_dir, sprintf("player_box_%d.rds", s))
    is_fresh <- (!force_refresh &&
      file.exists(cache_file) &&
      check_data_freshness(cache_file, FRESHNESS_LOGS_HOURS))

    if (is_fresh) {
      cached_logs[[as.character(s)]] <- tryCatch(readRDS(cache_file), error = function(e) NULL)
    } else {
      missing_or_stale <- c(missing_or_stale, s)
      if (file.exists(cache_file)) {
        stale_logs[[as.character(s)]] <- tryCatch(readRDS(cache_file), error = function(e) NULL)
      }
    }
  }

  fetched_logs <- tibble()
  provider_attempts <- tibble()
  provider_used <- NA_character_
  if (length(missing_or_stale) > 0 && exists("provider_fetch_player_logs", mode = "function")) {
    provider_result <- tryCatch(
      provider_fetch_player_logs(
        start_date,
        end_date,
        preferred = c("hoopr", "nba_official", "balldontlie", "cache")
      ),
      error = function(e) {
        log_warn("Provider fetch failed: %s", conditionMessage(e))
        list(provider = NA_character_, data = tibble(), attempts = tibble())
      }
    )
    fetched_logs <- provider_result$data %||% tibble()
    provider_attempts <- provider_result$attempts %||% tibble()
    provider_used <- provider_result$provider %||% NA_character_

    if (nrow(fetched_logs) > 0 && exists(".repair_log_opponents_from_game_rows", mode = "function")) {
      fetched_logs <- .repair_log_opponents_from_game_rows(fetched_logs)
    }

    if (nrow(provider_attempts) > 0) {
      attempt_line <- provider_attempts %>%
        mutate(
          provider = as.character(provider),
          status = as.character(status),
          rows = suppressWarnings(as.integer(rows))
        ) %>%
        transmute(
          part = if_else(
            is.na(rows),
            sprintf("%s:%s", provider, status),
            sprintf("%s:%s(%d)", provider, status, rows)
          )
        ) %>%
        pull(part) %>%
        unique() %>%
        paste(collapse = ", ")
      if (nzchar(attempt_line)) {
        log_info("Historical log provider attempts: %s", attempt_line)
      }
    }

    if (nrow(fetched_logs) > 0) {
      log_info("Fetched %d player-game rows via provider '%s'",
               nrow(fetched_logs), provider_result$provider %||% "unknown")
      for (s in seasons) {
        season_rows <- fetched_logs %>% filter(season == s)
        if (nrow(season_rows) == 0) next
        cache_file <- file.path(cache_dir, sprintf("player_box_%d.rds", s))
        tryCatch(saveRDS(season_rows, cache_file), error = function(e) {
          log_warn("Could not write cache for season %d: %s", s, conditionMessage(e))
        })
      }
    }
  }

  all_frames <- c(
    Filter(function(x) !is.null(x) && nrow(x) > 0, cached_logs),
    list(fetched_logs),
    Filter(function(x) !is.null(x) && nrow(x) > 0, stale_logs)
  )
  all_frames <- Filter(function(x) !is.null(x) && nrow(x) > 0, all_frames)

  if (length(all_frames) == 0) {
    log_warn("No player log data available from cache/providers in requested date range")
    out <- .empty_logs()
    attr(out, "provider_attempts") <- provider_attempts
    attr(out, "provider_used") <- provider_used
    return(out)
  }

  result <- bind_rows(all_frames) %>%
    mutate(game_date = as.Date(game_date)) %>%
    filter(game_date >= start_date, game_date <= end_date) %>%
    distinct(game_id, player_id, .keep_all = TRUE) %>%
    arrange(game_date, game_id, player_id)

  if (exists("resolve_player_ids", mode = "function") && nrow(result) > 0) {
    result <- resolve_player_ids(
      result,
      player_name_col = "player_name",
      team_col = "team",
      source_player_id_col = "player_id"
    )
  }

  if (exists(".repair_log_opponents_from_game_rows", mode = "function") && nrow(result) > 0) {
    result <- .repair_log_opponents_from_game_rows(result)
    n_rep <- suppressWarnings(as.integer(attr(result, "opponent_repair_n_repaired")))
    n_left <- suppressWarnings(as.integer(attr(result, "opponent_repair_n_invalid_remaining")))
    if (is.finite(n_rep) && n_rep > 0) {
      log_info("Repaired missing/invalid log opponents from game rows: repaired=%d remaining_invalid=%d",
               n_rep, ifelse(is.finite(n_left), n_left, NA_integer_))
    }
  }

  log_info("Loaded %d player-game rows across %d seasons", nrow(result), length(seasons))

  if (exists("validate_player_logs", mode = "function") && nrow(result) > 0) {
    validate_player_logs(result, strict = FALSE)
  }
  attr(result, "provider_attempts") <- provider_attempts
  attr(result, "provider_used") <- provider_used
  result
}

.normalize_injury_status_label <- function(status_raw) {
  status <- as.character(status_raw %||% "Active")
  status <- gsub("[_\\-]+", " ", status)
  status <- trimws(status)
  if (!nzchar(status)) return("Active")
  low <- tolower(status)
  if (low %in% c("out", "o")) return("Out")
  if (low %in% c("doubtful", "d")) return("Doubtful")
  if (low %in% c("questionable", "q")) return("Questionable")
  if (low %in% c("probable", "p")) return("Probable")
  if (low %in% c("day to day", "day-to-day", "daytoday", "dtd")) return("Day_To_Day")
  if (low %in% c("active", "healthy")) return("Active")
  if (low %in% c("suspended", "suspension")) return("Suspended")
  if (grepl("injured reserve|\\bir\\b", low)) return("IR")
  tools::toTitleCase(low)
}

.injury_availability <- function(status_raw) {
  status <- .normalize_injury_status_label(status_raw)
  avail <- INJURY_AVAILABILITY_MAP[[status]] %||% NA_real_
  if (!is.finite(avail)) {
    low <- tolower(status)
    avail <- dplyr::case_when(
      grepl("out|suspend|ir", low) ~ 0.0,
      grepl("doubt", low) ~ 0.2,
      grepl("question", low) ~ 0.65,
      grepl("probable|day", low) ~ 0.75,
      TRUE ~ 1.0
    )
  }
  as.numeric(avail)
}

.normalize_runtime_team_abbrev <- function(team_vec) {
  t <- as.character(team_vec %||% NA_character_)
  if (exists("nba_team_to_abbrev", mode = "function")) {
    t <- nba_team_to_abbrev(t)
  }
  t <- toupper(trimws(as.character(t)))
  t[!nzchar(t)] <- NA_character_
  t
}

.reconcile_injury_registry <- function(injuries) {
  out <- as_tibble(injuries %||% tibble())
  if (nrow(out) == 0) return(out)
  if (!"player_name" %in% names(out) || !"team" %in% names(out)) return(out)
  if (!"player_id" %in% names(out)) out$player_id <- NA_character_
  if (exists("resolve_player_ids", mode = "function")) {
    out <- tryCatch(
      resolve_player_ids(out, player_name_col = "player_name", team_col = "team", source_player_id_col = "player_id"),
      error = function(e) {
        log_warn("Injury registry reconciliation failed: %s", conditionMessage(e))
        out
      }
    )
  }
  out$team <- .normalize_runtime_team_abbrev(out$team)
  out
}

.override_teams_from_injuries <- function(df, injuries, df_label = "data", require_columns = c("player_id", "team")) {
  out <- as_tibble(df %||% tibble())
  inj <- as_tibble(injuries %||% tibble())
  if (nrow(out) == 0 || nrow(inj) == 0) return(out)
  if (!all(require_columns %in% names(out))) return(out)
  if (!all(c("player_id", "team") %in% names(inj))) return(out)

  inj_map <- inj %>%
    transmute(
      player_id = as.character(player_id),
      inj_team = .normalize_runtime_team_abbrev(team)
    ) %>%
    filter(!is.na(player_id), nzchar(player_id), !is.na(inj_team), nzchar(inj_team)) %>%
    distinct(player_id, .keep_all = TRUE)
  if (nrow(inj_map) == 0) return(out)

  if (!"team" %in% names(out)) return(out)
  out <- out %>%
    mutate(
      player_id = as.character(player_id),
      team = .normalize_runtime_team_abbrev(team)
    ) %>%
    left_join(inj_map, by = "player_id")

  changed_n <- sum(!is.na(out$inj_team) & !is.na(out$team) & out$team != out$inj_team, na.rm = TRUE)
  filled_n <- sum(!is.na(out$inj_team) & (is.na(out$team) | !nzchar(out$team)), na.rm = TRUE)
  matched_n <- sum(!is.na(out$inj_team), na.rm = TRUE)
  out <- out %>%
    mutate(team = dplyr::coalesce(inj_team, team)) %>%
    dplyr::select(-inj_team)

  if ((changed_n + filled_n) > 0) {
    log_info(
      "Roster team reconciliation (%s): matched=%d changed=%d filled_missing=%d",
      as.character(df_label),
      as.integer(matched_n),
      as.integer(changed_n),
      as.integer(filled_n)
    )
  }
  out
}

.allocate_team_minutes_budget_for_props <- function(player_rates,
                                                    mode = c("bench_first", "uniform"),
                                                    target_team_minutes = 240,
                                                    fill_up_cap = 1.08,
                                                    down_floor = 0.50,
                                                    min_active_players_for_fill = 7L,
                                                    min_team_minutes_for_fill = 180,
                                                    tolerance_minutes = 1) {
  out <- as_tibble(player_rates %||% tibble())
  if (nrow(out) == 0) return(out)
  if (!all(c("team", "projected_minutes") %in% names(out))) return(out)
  mode <- suppressWarnings(as.character(mode %||% "bench_first"))
  if (length(mode) == 0L || is.na(mode[1]) || !nzchar(mode[1])) mode <- "bench_first"
  mode <- tolower(trimws(mode[1]))
  if (!mode %in% c("bench_first", "uniform")) mode <- "bench_first"

  target_team_minutes <- suppressWarnings(as.numeric(target_team_minutes))
  if (!is.finite(target_team_minutes) || target_team_minutes <= 0) target_team_minutes <- 240
  fill_up_cap <- suppressWarnings(as.numeric(fill_up_cap))
  if (!is.finite(fill_up_cap) || fill_up_cap < 1) fill_up_cap <- 1.08
  down_floor <- suppressWarnings(as.numeric(down_floor))
  if (!is.finite(down_floor) || down_floor <= 0 || down_floor > 1) down_floor <- 0.50
  min_active_players_for_fill <- suppressWarnings(as.integer(min_active_players_for_fill))
  if (is.na(min_active_players_for_fill) || min_active_players_for_fill < 1L) min_active_players_for_fill <- 7L
  min_team_minutes_for_fill <- suppressWarnings(as.numeric(min_team_minutes_for_fill))
  if (!is.finite(min_team_minutes_for_fill) || min_team_minutes_for_fill < 0) min_team_minutes_for_fill <- 180
  tolerance_minutes <- suppressWarnings(as.numeric(tolerance_minutes))
  if (!is.finite(tolerance_minutes) || tolerance_minutes < 0) tolerance_minutes <- 1

  out <- out %>%
    mutate(
      team = as.character(team),
      projected_minutes = suppressWarnings(as.numeric(projected_minutes))
    )
  if (!"injury_status" %in% names(out)) out$injury_status <- "Active"
  if (!"availability" %in% names(out)) out$availability <- 1.0
  if (!"is_starter" %in% names(out)) out$is_starter <- FALSE
  out$injury_status <- as.character(out$injury_status)
  out$availability <- suppressWarnings(as.numeric(out$availability))
  out$is_starter <- as.logical(out$is_starter)

  inactive_mask <- grepl("out|inactive|suspended|\\bir\\b", tolower(trimws(out$injury_status %||% "")))
  active_mask <- is.finite(out$projected_minutes) & out$projected_minutes > 0 &
    (is.na(out$availability) | out$availability > 0.01) &
    !inactive_mask &
    !is.na(out$team) & nzchar(out$team)

  if (!any(active_mask)) return(out)

  if (!"team_minutes_allocator_applied" %in% names(out)) out$team_minutes_allocator_applied <- FALSE
  if (!"team_projected_minutes_pre" %in% names(out)) out$team_projected_minutes_pre <- NA_real_
  if (!"team_projected_minutes_post" %in% names(out)) out$team_projected_minutes_post <- NA_real_
  if (!"team_projected_minutes_scale" %in% names(out)) out$team_projected_minutes_scale <- NA_real_
  if (!"team_projected_minutes_target" %in% names(out)) out$team_projected_minutes_target <- target_team_minutes

  mu_cols <- intersect(c("mu_pts", "mu_reb", "mu_ast"), names(out))
  team_vals <- unique(out$team[active_mask])
  team_vals <- team_vals[!is.na(team_vals) & nzchar(team_vals)]

  .bench_first_trim_minutes <- function(minutes_vec,
                                        target_sum,
                                        min_floor = 0.5,
                                        starter_flag = NULL) {
    mins <- suppressWarnings(as.numeric(minutes_vec))
    mins[!is.finite(mins)] <- 0
    target_sum <- suppressWarnings(as.numeric(target_sum))
    if (!is.finite(target_sum) || target_sum < 0) target_sum <- sum(mins, na.rm = TRUE)
    pre_sum <- sum(mins, na.rm = TRUE)
    if (!is.finite(pre_sum) || pre_sum <= target_sum + 1e-9) return(mins)

    min_floor <- suppressWarnings(as.numeric(min_floor))
    if (!is.finite(min_floor) || min_floor < 0) min_floor <- 0
    floors <- rep(min_floor, length(mins))
    floors <- pmin(floors, pmax(mins, 0))

    sf <- if (is.null(starter_flag)) rep(FALSE, length(mins)) else as.logical(starter_flag)
    sf[is.na(sf)] <- FALSE

    ord <- order(sf, mins, decreasing = FALSE, na.last = TRUE)
    out_m <- mins
    excess <- pre_sum - target_sum
    if (!is.finite(excess) || excess <= 1e-9) return(out_m)

    for (j in ord) {
      removable <- out_m[j] - floors[j]
      if (!is.finite(removable) || removable <= 1e-9) next
      take <- min(removable, excess)
      out_m[j] <- out_m[j] - take
      excess <- excess - take
      if (excess <= 1e-9) break
    }

    if (excess > 1e-9) {
      above <- which(out_m > floors + 1e-9)
      if (length(above) > 0L) {
        room <- out_m[above] - floors[above]
        room_sum <- sum(room, na.rm = TRUE)
        if (is.finite(room_sum) && room_sum > 1e-9) {
          shrink <- pmin(1, excess / room_sum)
          out_m[above] <- out_m[above] - room * shrink
        }
      }
    }

    pmax(out_m, 0)
  }

  for (tm in team_vals) {
    idx <- which(active_mask & out$team == tm)
    if (length(idx) == 0L) next

    pre_sum <- sum(out$projected_minutes[idx], na.rm = TRUE)
    if (!is.finite(pre_sum) || pre_sum <= 0) next

    raw_scale <- target_team_minutes / pre_sum
    apply_scale <- 1.0
    reason <- ""

    if (abs(pre_sum - target_team_minutes) <= tolerance_minutes) {
      apply_scale <- 1.0
      reason <- "within_tolerance"
    } else if (raw_scale < 1) {
      apply_scale <- max(raw_scale, down_floor)
      if (apply_scale < 0.999) {
        reason <- if (identical(mode, "bench_first")) "downscale_bench_first" else "downscale_uniform"
      } else {
        reason <- "no_downscale"
      }
    } else {
      if (length(idx) < min_active_players_for_fill || pre_sum < min_team_minutes_for_fill) {
        apply_scale <- 1.0
        reason <- "skip_fill_insufficient_coverage"
      } else {
        apply_scale <- min(raw_scale, fill_up_cap)
        reason <- if (apply_scale > 1.001) "bounded_fill_up" else "no_fill_up"
      }
    }

    old_min <- out$projected_minutes[idx]
    new_min <- old_min
    if (is.finite(apply_scale) && abs(apply_scale - 1) > 1e-9) {
      if (identical(mode, "bench_first") && identical(reason, "downscale_bench_first")) {
        target_sum_effective <- pre_sum * apply_scale
        new_min <- .bench_first_trim_minutes(
          minutes_vec = old_min,
          target_sum = target_sum_effective,
          min_floor = 0.5,
          starter_flag = out$is_starter[idx]
        )
        new_min <- pmax(pmin(new_min, 48), 0)
      } else {
        new_min <- pmax(pmin(old_min * apply_scale, 48), 0)
      }
      ratio <- ifelse(old_min > 0, new_min / old_min, 1.0)
      out$projected_minutes[idx] <- new_min
      if (length(mu_cols) > 0L) {
        for (mc in mu_cols) {
          out[[mc]][idx] <- suppressWarnings(as.numeric(out[[mc]][idx])) * ratio
        }
      }
      out$team_minutes_allocator_applied[idx] <- TRUE
    }

    post_sum <- sum(out$projected_minutes[idx], na.rm = TRUE)
    eff_scale <- if (is.finite(pre_sum) && pre_sum > 0) post_sum / pre_sum else NA_real_
    out$team_projected_minutes_pre[idx] <- pre_sum
    out$team_projected_minutes_post[idx] <- post_sum
    out$team_projected_minutes_scale[idx] <- eff_scale
    out$team_projected_minutes_target[idx] <- target_team_minutes

    if (isTRUE(any(out$team_minutes_allocator_applied[idx], na.rm = TRUE))) {
      log_info(
        "Player-minute allocator (%s): %s %.1fm -> %.1fm (raw_scale=%.3f applied_scale=%.3f; n_active=%d; %s)",
        "props",
        tm,
        pre_sum,
        post_sum,
        raw_scale,
        eff_scale %||% NA_real_,
        length(idx),
        reason
      )
    }
  }

  out
}

.load_espn_injuries <- function() {
  enabled <- if (exists("INJURY_ENABLE_ESPN_OVERRIDE")) isTRUE(INJURY_ENABLE_ESPN_OVERRIDE) else TRUE
  if (!isTRUE(enabled)) {
    return(tibble(
      player_id = character(),
      player_name = character(),
      team = character(),
      injury_status = character(),
      availability = numeric(),
      source = character(),
      status_timestamp_utc = character()
    ))
  }
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("jsonlite package required for ESPN injuries endpoint")
  }
  endpoint <- if (exists("INJURY_ESPN_URL")) INJURY_ESPN_URL else "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/injuries"
  payload <- jsonlite::fromJSON(endpoint, simplifyVector = FALSE)
  team_nodes <- payload$injuries %||% list()
  rows <- list()

  for (team_node in team_nodes) {
    injuries <- team_node$injuries %||% list()
    for (inj in injuries) {
      athlete <- inj$athlete %||% list()
      team_raw <- athlete$team$abbreviation %||% team_node$displayName %||% NA_character_
      team_abbrev <- if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev(team_raw) else toupper(trimws(as.character(team_raw)))
      player_name <- athlete$displayName %||% paste(athlete$firstName %||% "", athlete$lastName %||% "")
      status_raw <- inj$status %||% inj$type$description %||% athlete$status$type$name %||% "Active"
      status_norm <- .normalize_injury_status_label(status_raw)
      rows[[length(rows) + 1L]] <- tibble(
        player_name = as.character(player_name),
        player_name_norm = if (exists(".normalize_registry_name", mode = "function")) .normalize_registry_name(player_name) else tolower(trimws(as.character(player_name))),
        team = as.character(team_abbrev),
        injury_status = status_norm,
        availability = .injury_availability(status_norm),
        source = "espn",
        status_timestamp_utc = as.character(inj$date %||% payload$timestamp %||% NA_character_)
      )
    }
  }

  out <- bind_rows(rows)
  if (nrow(out) == 0) {
    return(tibble(
      player_id = character(),
      player_name = character(),
      team = character(),
      injury_status = character(),
      availability = numeric(),
      source = character(),
      status_timestamp_utc = character()
    ))
  }

  out <- out %>%
    filter(!is.na(player_name), nzchar(player_name), !is.na(team), nzchar(team)) %>%
    distinct(player_name_norm, team, .keep_all = TRUE)

  out$player_id <- NA_character_
  if (exists("load_player_registry", mode = "function")) {
    reg <- tryCatch(load_player_registry(), error = function(e) tibble())
    if (is.data.frame(reg) && nrow(reg) > 0) {
      if (!"player_name_norm" %in% names(reg) && "player_name" %in% names(reg)) {
        reg$player_name_norm <- if (exists(".normalize_registry_name", mode = "function")) {
          .normalize_registry_name(reg$player_name)
        } else {
          tolower(trimws(as.character(reg$player_name)))
        }
      }
      if (!"team" %in% names(reg)) reg$team <- NA_character_
      reg <- reg %>%
        transmute(
          player_id = as.character(player_id),
          player_name_norm = as.character(player_name_norm),
          team = if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev(team) else toupper(trimws(as.character(team)))
        ) %>%
        filter(!is.na(player_id), nzchar(player_id), !is.na(player_name_norm), nzchar(player_name_norm))

      by_name_team <- out %>%
        left_join(reg, by = c("player_name_norm", "team"), suffix = c("", "_reg")) %>%
        mutate(player_id = dplyr::coalesce(player_id, player_id_reg)) %>%
        dplyr::select(-player_id_reg)

      unresolved <- is.na(by_name_team$player_id) | !nzchar(by_name_team$player_id)
      if (any(unresolved)) {
        reg_name <- reg %>%
          group_by(player_name_norm) %>%
          summarise(player_id_name = if (n_distinct(player_id) == 1L) first(player_id) else NA_character_, .groups = "drop")
        by_name_team <- by_name_team %>%
          left_join(reg_name, by = "player_name_norm") %>%
          mutate(player_id = dplyr::coalesce(player_id, player_id_name)) %>%
          dplyr::select(-player_id_name)
      }
      out <- by_name_team
    }
  }

  out %>%
    transmute(
      player_id = as.character(player_id),
      player_name = as.character(player_name),
      team = as.character(team),
      injury_status = as.character(injury_status),
      availability = suppressWarnings(as.numeric(availability)),
      source = as.character(source),
      status_timestamp_utc = as.character(status_timestamp_utc)
    )
}
## Load injury reports from Sleeper API with caching.
safe_load_injuries <- function(date = Sys.Date(), force_refresh = FALSE) {
  date <- as.Date(date)
  log_info("Loading injury data for %s (mode: %s)", date, INJURY_MODE)

  if (INJURY_MODE == "off") {
    log_info("Injury mode is OFF; returning empty frame")
    return(tibble(player_id = character(), injury_status = character(),
                  availability = numeric()))
  }

  cache_dir <- nba_cache_dir()
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("injuries_%s.rds", format(date, "%Y-%m-%d")))

  if (!force_refresh && file.exists(cache_file) &&
      check_data_freshness(cache_file, SLEEPER_CACHE_EXPIRY_HOURS)) {
    log_debug("Loading injuries from cache")
    cached_inj <- tryCatch(readRDS(cache_file), error = function(e) tibble())
    return(.reconcile_injury_registry(cached_inj))
  }

  injuries <- tryCatch({
    if (!requireNamespace("jsonlite", quietly = TRUE)) {
      stop("jsonlite package required for Sleeper API")
    }
    log_info("Fetching Sleeper NBA injury data")
    raw_json <- jsonlite::fromJSON(SLEEPER_PLAYERS_URL, simplifyVector = FALSE)

    ## Parse player injury statuses
    injury_rows <- list()
    for (pid in names(raw_json)) {
      player <- raw_json[[pid]]
      if (!is.null(player$sport) && player$sport == "nba") {
        status <- player$injury_status %||% "Active"
        avail  <- INJURY_AVAILABILITY_MAP[[status]] %||% 1.0
        injury_rows[[length(injury_rows) + 1]] <- tibble(
          player_id    = as.character(pid),
          player_name  = paste(player$first_name %||% "", player$last_name %||% ""),
          team         = player$team %||% NA_character_,
          position     = player$position %||% NA_character_,
          injury_status = status,
          availability  = avail
        )
      }
    }
    bind_rows(injury_rows)
  }, error = function(e) {
    log_warn("Sleeper API failed: %s", conditionMessage(e))
    ## Fallback to stale cache
    if (file.exists(cache_file)) {
      log_warn("Using stale injury cache")
      stale_inj <- tryCatch(readRDS(cache_file), error = function(e) tibble())
      return(.reconcile_injury_registry(stale_inj))
    }
    log_warn("No injury data available; returning empty frame")
    tibble(player_id = character(), injury_status = character(), availability = numeric())
  })

  injuries <- .reconcile_injury_registry(injuries)

  ## Cache result
  tryCatch(saveRDS(injuries, cache_file), error = function(e) {
    log_warn("Could not cache injury data: %s", conditionMessage(e))
  })

  log_info("Loaded %d player injury records", nrow(injuries))
  injuries
}

## Apply post-gating slope recalibration in logit space.
## Corrects compressed calibration slopes (e.g., 0.57 for points → target 1.0).
## Parameters: logit_corrected = intercept + slope * logit(p)
.apply_slope_recalibration <- function(prob_over, stat_type) {
  if (!isTRUE(exists("SLOPE_RECAL_ENABLE") && SLOPE_RECAL_ENABLE)) return(prob_over)
  params <- if (exists("SLOPE_RECAL_PARAMS")) SLOPE_RECAL_PARAMS else list()
  if (length(params) == 0) return(prob_over)

  p <- clamp_probability(prob_over)
  st <- tolower(trimws(as.character(stat_type)))
  out <- p

  for (i in seq_along(p)) {
    s <- st[min(i, length(st))]
    par <- params[[s]]
    if (is.null(par)) next
    slope <- as.numeric(par$slope %||% 1.0)
    intercept <- as.numeric(par$intercept %||% 0.0)
    if (!is.finite(slope) || !is.finite(intercept)) next
    if (slope == 1.0 && intercept == 0.0) next
    logit_p <- qlogis(p[i])
    if (!is.finite(logit_p)) next
    out[i] <- plogis(intercept + slope * logit_p)
  }
  clamp_probability(out)
}

## =============================================================================
## Sprint 24: Shared helpers extracted from pregame + live probability pipelines
## =============================================================================

## Compute dynamic shrinkage based on median n_games across the slate.
## Returns a single numeric shrinkage value.
.compute_dynamic_shrinkage <- function(player_rates) {
  median_n_games <- suppressWarnings(
    median(as.integer(player_rates$n_games), na.rm = TRUE)
  )
  eff <- if (exists("SHRINKAGE_MARKET_ANCHORED") &&
             all(player_rates$n_games == 0)) {
    SHRINKAGE_MARKET_ANCHORED
  } else if (isTRUE(get0("USE_DYNAMIC_SHRINKAGE")) && is.finite(median_n_games)) {
    base_s  <- if (exists("SHRINKAGE_BASE"))             SHRINKAGE_BASE             else SHRINKAGE
    early_a <- if (exists("SHRINKAGE_EARLY_SEASON_ADJ")) SHRINKAGE_EARLY_SEASON_ADJ else 0
    late_a  <- if (exists("SHRINKAGE_LATE_SEASON_ADJ"))  SHRINKAGE_LATE_SEASON_ADJ  else 0
    e_cut   <- max(1L, as.integer(get0("SHRINKAGE_EARLY_GAMES_CUTOFF") %||% 20L))
    l_cut   <- max(e_cut + 1L, as.integer(get0("SHRINKAGE_LATE_GAMES_CUTOFF") %||% 60L))
    adj <- if (median_n_games < e_cut) {
      early_a
    } else if (median_n_games >= l_cut) {
      late_a
    } else {
      t_frac <- (median_n_games - e_cut) / (l_cut - e_cut)
      early_a * (1 - t_frac) + late_a * t_frac
    }
    .floor_s <- if (exists("SHRINKAGE_FLOOR") && is.numeric(SHRINKAGE_FLOOR)) SHRINKAGE_FLOOR else 0.0
    max(.floor_s, min(1, base_s + adj))
  } else {
    SHRINKAGE
  }
  list(effective = eff, median_n_games = median_n_games)
}

## Apply slope recalibration with per-stat mean-shift safety guard.
## Returns prop_df with updated prob_over_recal/prob_under_recal.
.apply_slope_recal_guarded <- function(prop_df, stat_col = "stat_type") {
  if (!isTRUE(exists("SLOPE_RECAL_ENABLE") && SLOPE_RECAL_ENABLE)) return(prop_df)
  if (!exists(".apply_slope_recalibration", mode = "function")) return(prop_df)
  if (nrow(prop_df) == 0) return(prop_df)
  .sr_max_shift <- if (exists("SLOPE_RECAL_MAX_MEAN_SHIFT")) SLOPE_RECAL_MAX_MEAN_SHIFT else 0.03
  .sr_before <- prop_df$prob_over_recal
  prop_df <- prop_df %>%
    mutate(.prob_over_sr = .apply_slope_recalibration(prob_over_recal, .data[[stat_col]]))
  for (.sr_stat in unique(tolower(trimws(prop_df[[stat_col]])))) {
    .sr_idx <- which(tolower(trimws(prop_df[[stat_col]])) == .sr_stat)
    if (length(.sr_idx) == 0) next
    .sr_delta <- abs(mean(prop_df$.prob_over_sr[.sr_idx], na.rm = TRUE) -
                     mean(.sr_before[.sr_idx], na.rm = TRUE))
    if (is.finite(.sr_delta) && .sr_delta > .sr_max_shift) {
      if (exists("log_warn", mode = "function")) {
        log_warn("Slope recal shifted %s mean by %.4f (> %.4f); reverting",
                 .sr_stat, .sr_delta, .sr_max_shift)
      }
      prop_df$.prob_over_sr[.sr_idx] <- .sr_before[.sr_idx]
    }
  }
  prop_df %>%
    mutate(
      prob_over_recal  = .prob_over_sr,
      prob_under_recal = 1 - prob_over_recal
    ) %>%
    dplyr::select(-dplyr::any_of(".prob_over_sr"))
}

## Remap prop event_ids to schedule game_ids using normalized team-name matching.
## Returns props with event_id/game_id overwritten to schedule IDs where teams match.
.align_prop_ids_by_teams <- function(props, schedule) {
  if (is.null(props) || nrow(props) == 0) return(props)
  if (is.null(schedule) || !is.data.frame(schedule) || nrow(schedule) == 0) return(props)
  if (!all(c("home_team", "away_team") %in% names(props))) return(props)
  if (!all(c("game_id", "home_team", "away_team") %in% names(schedule))) return(props)
  props <- as_tibble(props)
  if (!"event_id" %in% names(props)) props$event_id <- as.character(props$game_id %||% NA_character_)
  if (!"game_id" %in% names(props)) props$game_id <- as.character(props$event_id %||% NA_character_)

  .team_key <- function(home, away, directional = TRUE) {
    h <- .norm_team_vector(home)
    a <- .norm_team_vector(away)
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

  sched_map <- schedule %>%
    transmute(
      .sched_gid = as.character(game_id),
      .sched_home = .norm_team_vector(home_team),
      .sched_away = .norm_team_vector(away_team),
      .sched_key_dir = .team_key(.sched_home, .sched_away, directional = TRUE),
      .sched_key_any = .team_key(.sched_home, .sched_away, directional = FALSE)
    ) %>%
    filter(!is.na(.sched_home), !is.na(.sched_away), !is.na(.sched_gid), nzchar(.sched_gid)) %>%
    distinct(.sched_gid, .sched_key_dir, .sched_key_any, .keep_all = TRUE)

  if (nrow(sched_map) == 0) return(props)

  sched_dir <- sched_map %>%
    arrange(.sched_gid) %>%
    distinct(.sched_key_dir, .keep_all = TRUE) %>%
    dplyr::select(.sched_key_dir, .sched_gid)
  sched_any <- sched_map %>%
    arrange(.sched_gid) %>%
    distinct(.sched_key_any, .keep_all = TRUE) %>%
    dplyr::select(.sched_key_any, .sched_gid_any = .sched_gid)

  props <- props %>%
    mutate(
      .prop_home = .norm_team_vector(home_team),
      .prop_away = .norm_team_vector(away_team),
      .prop_key_dir = .team_key(.prop_home, .prop_away, directional = TRUE),
      .prop_key_any = .team_key(.prop_home, .prop_away, directional = FALSE)
    ) %>%
    left_join(sched_dir, by = c(".prop_key_dir" = ".sched_key_dir")) %>%
    left_join(sched_any, by = c(".prop_key_any" = ".sched_key_any")) %>%
    mutate(.matched_gid = dplyr::coalesce(.sched_gid, .sched_gid_any)) %>%
    mutate(
      event_id = ifelse(!is.na(.matched_gid), .matched_gid, event_id),
      game_id  = ifelse(!is.na(.matched_gid), .matched_gid, game_id)
    ) %>%
    dplyr::select(-any_of(c(
      ".prop_home", ".prop_away", ".prop_key_dir", ".prop_key_any",
      ".sched_gid", ".sched_gid_any", ".matched_gid"
    )))

  n_matched <- sum(!is.na(as.character(props$game_id)) & as.character(props$game_id) %in% as.character(sched_map$.sched_gid), na.rm = TRUE)
  n_unmatched <- nrow(props) - n_matched
  if (n_matched > 0) {
    attr(props, "event_ids_aligned") <- TRUE
    log_info("Aligned %d/%d prop rows to schedule IDs by team-name matching", n_matched, nrow(props))
  }
  if (n_unmatched > 0) {
    log_info("Prop alignment: %d/%d unmatched (likely from excluded/non-scheduled games)", n_unmatched, nrow(props))
  }
  props
}

## Load player prop lines from sportsbooks via web scraping.
## Attempts each source in MARKET_PRIORITY order.
safe_load_lines <- function(date = Sys.Date(),
                            force_refresh = FALSE,
                            event_ids = NULL,
                            allow_empty = FALSE,
                            live_mode = FALSE,
                            schedule = NULL) {
  date <- as.Date(date)
  log_info("Loading prop lines for %s", date)
  allow_empty_effective <- isTRUE(allow_empty) || (!is.na(date) && date > as.Date(Sys.Date()))
  if (!identical(isTRUE(allow_empty), isTRUE(allow_empty_effective)) && !is.na(date) && date > as.Date(Sys.Date())) {
    log_info("Future-date prop load (%s): allowing empty real-source result until markets are posted", date)
  }
  primary_prop_source <- if (exists("PROP_LINE_SOURCES")) {
    src <- tolower(as.character(PROP_LINE_SOURCES))
    if (length(src) > 0) as.character(src[[1]]) else "odds_api"
  } else {
    "odds_api"
  }
  .log_prop_feed_event <- function(severity = "info", status = NA_character_, detail = NA_character_, selected_source = NA_character_) {
    if (!exists("log_feed_health_event", mode = "function")) return(invisible(NULL))
    log_feed_health_event(
      component = "player_props",
      requested_date = date,
      primary_source = primary_prop_source,
      selected_source = selected_source,
      severity = severity,
      status = status,
      detail = detail
    )
  }

  cache_dir <- nba_cache_dir()
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(date, "%Y-%m-%d")))
  cache_ttl_hours <- if (isTRUE(live_mode) && exists("ODDS_CACHE_TTL_MINUTES_LIVE")) {
    as.numeric(ODDS_CACHE_TTL_MINUTES_LIVE) / 60
  } else {
    as.numeric(FRESHNESS_PROPS_HOURS)
  }
  if (is.na(cache_ttl_hours) || cache_ttl_hours < 0) cache_ttl_hours <- as.numeric(FRESHNESS_PROPS_HOURS)

  .load_cached_lines <- function(path, event_ids = NULL) {
    if (!file.exists(path)) return(NULL)
    cached <- tryCatch(readRDS(path), error = function(e) NULL)
    if (is.null(cached)) return(NULL)
    cached_meta <- list(
      active_prop_source = as.character(attr(cached, "active_prop_source") %||% "cache"),
      supplement_rows_added = suppressWarnings(as.integer(attr(cached, "supplement_rows_added") %||% 0L)),
      supplement_sources = as.character(attr(cached, "supplement_sources") %||% character()),
      supplement_rows_by_source = attr(cached, "supplement_rows_by_source")
    )
    if (is.null(cached_meta$supplement_rows_by_source)) cached_meta$supplement_rows_by_source <- integer(0)
    if (exists("normalize_player_props_schema", mode = "function")) {
      cached <- normalize_player_props_schema(cached)
      cached <- cached %>%
        mutate(
          stat = stat_type,
          over_odds = odds_over,
          under_odds = odds_under,
          sportsbook = bookmaker,
          last_update = last_update_utc
        )
    }
    if (exists("resolve_player_ids", mode = "function")) {
      cached <- resolve_player_ids(cached, player_name_col = "player_name", team_col = "team", source_player_id_col = "player_id")
    }
    if (!is.null(event_ids) && nrow(cached) > 0 && ("event_id" %in% names(cached) || "game_id" %in% names(cached))) {
      ids <- as.character(event_ids)
      keep <- rep(FALSE, nrow(cached))
      if ("event_id" %in% names(cached)) {
        keep <- keep | (as.character(cached$event_id) %in% ids)
      }
      if ("game_id" %in% names(cached)) {
        keep <- keep | (as.character(cached$game_id) %in% ids)
      }
      filtered <- cached[keep, , drop = FALSE]
      id_aligned <- isTRUE(attr(cached, "event_ids_aligned"))
      if (nrow(filtered) > 0 || id_aligned) {
        cached <- filtered
      } else if (!is.null(schedule) && is.data.frame(schedule) && nrow(schedule) > 0) {
        cached <- .align_prop_ids_by_teams(cached, schedule)
        keep2 <- rep(FALSE, nrow(cached))
        if ("event_id" %in% names(cached)) keep2 <- keep2 | (as.character(cached$event_id) %in% ids)
        if ("game_id" %in% names(cached)) keep2 <- keep2 | (as.character(cached$game_id) %in% ids)
        filtered2 <- cached[keep2, , drop = FALSE]
        if (nrow(filtered2) > 0) {
          cached <- filtered2
        } else {
          log_debug("Cached prop IDs not aligned to schedule IDs; retaining cache rows for name-based matching")
        }
      } else {
        log_debug("Cached prop IDs not aligned to schedule IDs; retaining cache rows for name-based matching")
      }
    }
    cached <- .cohere_prop_line_metadata(
      cached,
      fallback_timestamp_utc = .cache_file_mtime_utc(path),
      force_missing_stale = .prop_missing_timestamp_force_stale()
    )
    attr(cached, "active_prop_source") <- as.character(cached_meta$active_prop_source %||% "cache")
    attr(cached, "supplement_rows_added") <- suppressWarnings(as.integer(cached_meta$supplement_rows_added %||% 0L))
    attr(cached, "supplement_sources") <- as.character(cached_meta$supplement_sources %||% character())
    attr(cached, "supplement_rows_by_source") <- cached_meta$supplement_rows_by_source
    cached
  }

  is_past_date <- !is.na(date) && date < as.Date(Sys.Date())
  cache_is_fresh <- !force_refresh && file.exists(cache_file) &&
    check_data_freshness(cache_file, cache_ttl_hours)
  cache_usable <- cache_is_fresh || (!force_refresh && is_past_date && file.exists(cache_file))

  if (cache_usable) {
    if (isTRUE(cache_is_fresh)) {
      log_debug("Loading prop lines from fresh cache")
    } else if (isTRUE(is_past_date)) {
      log_info("Loading prop lines from historical cache for past date %s", date)
    }
    cached <- .load_cached_lines(cache_file, event_ids = event_ids)
    if (!is.null(cached) && nrow(cached) > 0) {
      cache_status <- if (isTRUE(cache_is_fresh)) "cache_hit_fresh" else if (isTRUE(is_past_date)) "cache_hit_historical" else "cache_hit"
      .log_prop_feed_event(
        severity = "info",
        status = cache_status,
        detail = sprintf("cache_file=%s; rows=%d", cache_file, nrow(cached)),
        selected_source = "cache"
      )
      .refresh_prop_csv_artifacts(cached, date = date, source_hint = "cache")
      return(cached)
    }
    if (!is.null(cached) && nrow(cached) == 0) {
      log_warn("Ignoring empty prop cache at %s; refreshing from live sources", cache_file)
      .log_prop_feed_event(
        severity = "warning",
        status = "cache_empty_ignored",
        detail = sprintf("cache_file=%s; rows=0", cache_file),
        selected_source = "cache"
      )
    }
  }

  ## Offline-mode guard: when NBA_OFFLINE_MODE is set, block live scrapes for
  ## historical dates where a cache file already exists (even if it was empty).
  ## Preserves production behaviour on current-day live runs (is_past_date=FALSE)
  ## and always honours force_refresh=TRUE as an operator override.
  if (!isTRUE(force_refresh) && isTRUE(is_past_date) && file.exists(cache_file)) {
    .offline_active <- if (exists("NBA_OFFLINE_MODE", envir = .GlobalEnv)) {
      isTRUE(get("NBA_OFFLINE_MODE", envir = .GlobalEnv))
    } else {
      tolower(trimws(Sys.getenv("NBA_OFFLINE_MODE", unset = ""))) %in% c("1", "true", "yes", "y")
    }
    if (isTRUE(.offline_active)) {
      log_warn("[offline_mode] NBA_OFFLINE_MODE=TRUE; skipping live scrape for historical date %s (cache file present but returned no rows)", date)
      .log_prop_feed_event(
        severity = "warning",
        status   = "offline_mode_blocked",
        detail   = sprintf("NBA_OFFLINE_MODE blocked live scrape; cache_file=%s", cache_file),
        selected_source = "cache"
      )
      empty_lines <- tibble(
        event_id = character(), game_id = character(), commence_time_utc = character(),
        home_team = character(), away_team = character(),
        player_id = character(), player_name = character(), team = character(),
        stat_type = character(), stat = character(), line = numeric(),
        odds_over = numeric(), odds_under = numeric(),
        over_odds = numeric(), under_odds = numeric(),
        bookmaker = character(), sportsbook = character(),
        last_update_utc = character(), last_update = character(),
        source = character()
      )
      .refresh_prop_csv_artifacts(empty_lines, date = date, source_hint = "offline_mode_empty")
      return(empty_lines)
    }
  }

  ## Single governed source pass per slate (avoids repeated failed API calls).
  preferred_book <- if (length(MARKET_PRIORITY) > 0) as.character(MARKET_PRIORITY[[1]]) else "DraftKings"
  log_info("Attempting to load lines via source policy (preferred book=%s)", preferred_book)
  lines <- tryCatch({
    scraper_path <- file.path("R", "prop_odds_api.R")
    if (file.exists(scraper_path) && !exists("scrape_prop_lines", mode = "function")) {
      source(scraper_path)
    }
    if (exists("scrape_prop_lines", mode = "function")) {
      scrape_prop_lines(
        book = preferred_book,
        date = date,
        event_ids = event_ids,
        allow_empty = allow_empty_effective,
        force_refresh = force_refresh,
        live_mode = live_mode
      )
    } else {
      log_debug("No scraper module found; prop_odds_api.R not yet implemented")
      NULL
    }
  }, error = function(e) {
    msg <- conditionMessage(e)
    if (grepl("\\[HARD_STOP\\]", msg)) {
      stop(msg)
    }
    log_warn("Failed to load lines via source policy: %s", conditionMessage(e))
    NULL
  })

  if (!is.null(lines) && nrow(lines) > 0) {
    selected_source <- as.character(attr(lines, "active_prop_source") %||% "source_policy")
    line_meta <- list(
      active_prop_source = selected_source,
      supplement_rows_added = suppressWarnings(as.integer(attr(lines, "supplement_rows_added") %||% 0L)),
      supplement_sources = as.character(attr(lines, "supplement_sources") %||% character()),
      supplement_rows_by_source = attr(lines, "supplement_rows_by_source")
    )
    if (is.null(line_meta$supplement_rows_by_source)) line_meta$supplement_rows_by_source <- integer(0)

    ## Filter by minimum probability
    lines <- lines %>%
      mutate(
        implied_over  = odds_to_implied_probability(over_odds),
        implied_under = odds_to_implied_probability(under_odds)
      ) %>%
      filter(implied_over >= MIN_MARKET_PROBABILITY | implied_under >= MIN_MARKET_PROBABILITY) %>%
      dplyr::select(-implied_over, -implied_under)
    if (exists("resolve_player_ids", mode = "function")) {
      lines <- resolve_player_ids(lines, player_name_col = "player_name", team_col = "team", source_player_id_col = "player_id")
    }
    log_info("Loaded %d prop lines via source policy", nrow(lines))
    if (!is.null(event_ids) && nrow(lines) > 0 && "event_id" %in% names(lines)) {
      ids <- as.character(event_ids)
      filtered <- lines %>% filter(event_id %in% ids | game_id %in% ids)
      id_aligned <- isTRUE(attr(lines, "event_ids_aligned"))
      if (nrow(filtered) > 0 || id_aligned) {
        lines <- filtered
      } else if (!is.null(schedule) && is.data.frame(schedule) && nrow(schedule) > 0) {
        lines <- .align_prop_ids_by_teams(lines, schedule)
        filtered2 <- lines %>% filter(event_id %in% ids | game_id %in% ids)
        if (nrow(filtered2) > 0) {
          lines <- filtered2
        } else {
          log_debug("Prop source IDs not aligned to schedule IDs; retaining rows for name-based matching")
        }
      } else {
        log_debug("Prop source IDs not aligned to schedule IDs; retaining rows for name-based matching")
      }
    }
    lines <- .cohere_prop_line_metadata(
      lines,
      fallback_timestamp_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      force_missing_stale = .prop_missing_timestamp_force_stale()
    )
    attr(lines, "active_prop_source") <- as.character(line_meta$active_prop_source %||% selected_source)
    attr(lines, "supplement_rows_added") <- suppressWarnings(as.integer(line_meta$supplement_rows_added %||% 0L))
    attr(lines, "supplement_sources") <- as.character(line_meta$supplement_sources %||% character())
    attr(lines, "supplement_rows_by_source") <- line_meta$supplement_rows_by_source
    tryCatch(saveRDS(lines, cache_file), error = function(e) NULL)
    .refresh_prop_csv_artifacts(lines, date = date, source_hint = selected_source)
    return(lines)
  }

  log_warn("No prop lines available from any source")
  if (isTRUE(is_past_date) && file.exists(cache_file)) {
    log_warn("Using stale historical prop cache for %s after source exhaustion", date)
    cached <- .load_cached_lines(cache_file, event_ids = event_ids)
    if (!is.null(cached) && nrow(cached) > 0) {
      .log_prop_feed_event(
        severity = "warning",
        status = "cache_hit_stale_after_exhaustion",
        detail = sprintf("cache_file=%s; rows=%d", cache_file, nrow(cached)),
        selected_source = "cache"
      )
      .refresh_prop_csv_artifacts(cached, date = date, source_hint = "cache_stale_after_exhaustion")
      return(cached)
    }
  }
  if (isTRUE(allow_empty_effective)) {
    empty_lines <- tibble()
    .refresh_prop_csv_artifacts(empty_lines, date = date, source_hint = "empty")
    return(empty_lines)
  }
  empty_lines <- tibble(
    event_id = character(), game_id = character(), commence_time_utc = character(),
    home_team = character(), away_team = character(),
    player_id = character(), player_name = character(), team = character(),
    stat_type = character(), stat = character(), line = numeric(),
    odds_over = numeric(), odds_under = numeric(),
    over_odds = numeric(), under_odds = numeric(),
    bookmaker = character(), sportsbook = character(),
    last_update_utc = character(), last_update = character(),
    source = character()
  )
  .refresh_prop_csv_artifacts(empty_lines, date = date, source_hint = "empty")
  empty_lines
}

## =============================================================================
## PLAYER RATE ESTIMATION
## =============================================================================

calc_player_rates <- function(logs, injuries = NULL, rate_prior_mode = NULL, referee_prior = NULL) {
  log_info("Estimating player rates from %d game logs", nrow(logs))

  if (nrow(logs) == 0) {
    log_warn("Cannot estimate rates from empty logs Ã¢â‚¬â€ returning empty frame")
    return(tibble(
      player_id = character(), player_name = character(), team = character(),
      n_games = integer(), projected_minutes = numeric(),
      mu_pts = numeric(), mu_reb = numeric(), mu_ast = numeric(),
      theta_pts = numeric(), theta_reb = numeric(), theta_ast = numeric(),
      is_starter = logical(), injury_status = character(), availability = numeric()
    ))
  }

  weighted_var <- function(x, w) {
    x <- suppressWarnings(as.numeric(x))
    w <- suppressWarnings(as.numeric(w))
    ok <- !is.na(x) & !is.na(w) & is.finite(w) & w > 0
    x <- x[ok]
    w <- w[ok]
    if (length(x) < 2 || length(w) < 2) return(NA_real_)

    if (requireNamespace("Hmisc", quietly = TRUE)) {
      return(Hmisc::wtd.var(x, w, na.rm = TRUE))
    }

    w <- w / sum(w)
    mu <- sum(w * x)
    var_pop <- sum(w * (x - mu)^2)
    correction <- 1 - sum(w^2)
    if (!is.finite(correction) || correction <= 0) return(var_pop)
    var_pop / correction
  }

  ## Compute exponential decay weights per player (most recent game = highest weight)
  lambda <- log(2) / FORM_HALFLIFE_GAMES
  rates <- logs %>%
    filter(minutes > 0) %>%
    group_by(player_id) %>%
    arrange(desc(game_date), .by_group = TRUE) %>%
    mutate(
      game_num = row_number(),
      decay_weight = exp(-lambda * (game_num - 1))
    ) %>%
    summarise(
      player_name = first(player_name),
      ## Rows are arranged desc(game_date); use most recent team assignment.
      team        = first(team),
      n_games     = n(),
      ## Weighted per-minute rates
      avg_min     = weighted.mean(minutes, decay_weight, na.rm = TRUE),
      rate_pts    = weighted.mean(points / minutes, decay_weight, na.rm = TRUE),
      rate_reb    = weighted.mean(rebounds / minutes, decay_weight, na.rm = TRUE),
      rate_ast    = weighted.mean(assists / minutes, decay_weight, na.rm = TRUE),
      ## Raw variance for dispersion estimation (method of moments fallback)
      var_pts     = if (n() > 2) weighted_var(points, decay_weight) else NA_real_,
      var_reb     = if (n() > 2) weighted_var(rebounds, decay_weight) else NA_real_,
      var_ast     = if (n() > 2) weighted_var(assists, decay_weight) else NA_real_,
      mean_pts    = weighted.mean(points, decay_weight, na.rm = TRUE),
      mean_reb    = weighted.mean(rebounds, decay_weight, na.rm = TRUE),
      mean_ast    = weighted.mean(assists, decay_weight, na.rm = TRUE),
      ## MLE theta estimation (Sprint 16): uses raw game counts + MASS::theta.ml
      ## suppressWarnings: theta.ml warns (not errors) on iteration limit convergence
      .theta_mle_pts = {
        y <- points; mu <- weighted.mean(y, decay_weight, na.rm = TRUE)
        if (n() >= 5 && is.finite(mu) && mu > 0) {
          suppressWarnings(tryCatch(as.numeric(MASS::theta.ml(y, mu, limit = 50)), error = function(e) NA_real_))
        } else NA_real_
      },
      .theta_mle_reb = {
        y <- rebounds; mu <- weighted.mean(y, decay_weight, na.rm = TRUE)
        if (n() >= 5 && is.finite(mu) && mu > 0) {
          suppressWarnings(tryCatch(as.numeric(MASS::theta.ml(y, mu, limit = 50)), error = function(e) NA_real_))
        } else NA_real_
      },
      .theta_mle_ast = {
        y <- assists; mu <- weighted.mean(y, decay_weight, na.rm = TRUE)
        if (n() >= 5 && is.finite(mu) && mu > 0) {
          suppressWarnings(tryCatch(as.numeric(MASS::theta.ml(y, mu, limit = 50)), error = function(e) NA_real_))
        } else NA_real_
      },
      ## Empirical minutes SD for Phase 3
      sd_min      = if (n() > 4) sd(minutes) else NA_real_,
      is_starter  = mean(starter, na.rm = TRUE) > 0.5,
      .groups = "drop"
    )

  ## Sprint 19: Compute home/away rate splits for venue-specific adjustments
  if (isTRUE(get0("USE_HOME_AWAY_RATE_SPLIT")) && "is_home" %in% names(logs)) {
    ha_rates <- logs %>%
      filter(minutes > 0, !is.na(is_home)) %>%
      group_by(player_id) %>%
      arrange(desc(game_date), .by_group = TRUE) %>%
      mutate(
        .ha_game_num = row_number(),
        .ha_decay = exp(-lambda * (.ha_game_num - 1))
      ) %>%
      group_by(player_id, is_home) %>%
      summarise(
        n_split = n(),
        rate_pts_split = weighted.mean(points / minutes, .ha_decay, na.rm = TRUE),
        rate_reb_split = weighted.mean(rebounds / minutes, .ha_decay, na.rm = TRUE),
        rate_ast_split = weighted.mean(assists / minutes, .ha_decay, na.rm = TRUE),
        .groups = "drop"
      )

    rates <- rates %>%
      left_join(
        ha_rates %>% filter(is_home == TRUE) %>%
          transmute(player_id, n_home = n_split,
                    rate_pts_home = rate_pts_split, rate_reb_home = rate_reb_split,
                    rate_ast_home = rate_ast_split),
        by = "player_id"
      ) %>%
      left_join(
        ha_rates %>% filter(is_home == FALSE) %>%
          transmute(player_id, n_away = n_split,
                    rate_pts_away = rate_pts_split, rate_reb_away = rate_reb_split,
                    rate_ast_away = rate_ast_split),
        by = "player_id"
      )
  }

  rate_prior_mode <- as.character(
    rate_prior_mode %||%
      if (exists("PROP_RATE_PRIOR_MODE")) PROP_RATE_PRIOR_MODE else "global_minutes_weighted"
  )
  if (!length(rate_prior_mode) || is.na(rate_prior_mode[[1]]) || !nzchar(rate_prior_mode[[1]])) {
    rate_prior_mode <- "global_minutes_weighted"
  }
  rate_prior_mode <- tolower(trimws(rate_prior_mode[[1]]))
  if (!rate_prior_mode %in% c("global_minutes_weighted", "role_minute_hier")) {
    log_warn("Unknown rate_prior_mode='%s'; falling back to global_minutes_weighted", rate_prior_mode)
    rate_prior_mode <- "global_minutes_weighted"
  }

  ## Compute league priors for shrinkage.
  ## Use minutes-weighted priors for points/rebounds to avoid bench-heavy
  ## downward bias when shrinking low-sample players.
  prior_w <- suppressWarnings(as.numeric(rates$avg_min))
  prior_w[!is.finite(prior_w) | prior_w <= 0] <- 1
  league_rate_pts <- suppressWarnings(weighted.mean(rates$rate_pts, prior_w, na.rm = TRUE))
  league_rate_reb <- suppressWarnings(weighted.mean(rates$rate_reb, prior_w, na.rm = TRUE))
  if (!is.finite(league_rate_pts)) league_rate_pts <- median(rates$rate_pts, na.rm = TRUE)
  if (!is.finite(league_rate_reb)) league_rate_reb <- median(rates$rate_reb, na.rm = TRUE)
  league_rate_ast <- median(rates$rate_ast, na.rm = TRUE)
  league_avg_min  <- median(rates$avg_min, na.rm = TRUE)

  ## Optional hierarchical rate priors by role/minutes bucket for points/rebounds.
  ## This targets low-minute bench under-bias without changing governance thresholds.
  prior_rate_pts_target <- rep(league_rate_pts, nrow(rates))
  prior_rate_reb_target <- rep(league_rate_reb, nrow(rates))
  if (rate_prior_mode == "role_minute_hier" && nrow(rates) > 0) {
    rates <- rates %>%
      mutate(
        .prior_role = if_else(dplyr::coalesce(as.logical(is_starter), FALSE), "starter", "bench"),
        .prior_min_bucket = dplyr::case_when(
          !is.finite(avg_min) ~ "unknown",
          avg_min < 18 ~ "<18",
          avg_min < 26 ~ "18-26",
          avg_min < 34 ~ "26-34",
          TRUE ~ "34+"
        )
      )

    role_tbl <- rates %>%
      group_by(.prior_role) %>%
      summarise(
        role_n = n(),
        role_rate_pts = mean(rate_pts, na.rm = TRUE),
        role_rate_reb = mean(rate_reb, na.rm = TRUE),
        .groups = "drop"
      )

    bucket_tbl <- rates %>%
      group_by(.prior_role, .prior_min_bucket) %>%
      summarise(
        bucket_n = n(),
        bucket_rate_pts = mean(rate_pts, na.rm = TRUE),
        bucket_rate_reb = mean(rate_reb, na.rm = TRUE),
        .groups = "drop"
      )
    low_q <- suppressWarnings(as.numeric(
      if (exists("PROP_LOW_MINUTE_PRIOR_QUANTILE")) PROP_LOW_MINUTE_PRIOR_QUANTILE else 0.65
    ))
    mid_q <- suppressWarnings(as.numeric(
      if (exists("PROP_BENCH_18_26_PRIOR_QUANTILE")) PROP_BENCH_18_26_PRIOR_QUANTILE else 0.60
    ))
    if (!is.finite(low_q) || low_q <= 0 || low_q >= 1) low_q <- 0.65
    if (!is.finite(mid_q) || mid_q <= 0 || mid_q >= 1) mid_q <- 0.60
    low_uplift_pts <- suppressWarnings(as.numeric(
      if (exists("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS")) PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS else
        if (exists("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT")) PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT else 0.35
    ))
    low_uplift_reb <- suppressWarnings(as.numeric(
      if (exists("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS")) PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS else
        if (exists("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT")) PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT else 0.35
    ))
    mid_uplift_pts <- suppressWarnings(as.numeric(
      if (exists("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS")) PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS else
        if (exists("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT")) PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT else 0.20
    ))
    mid_uplift_reb <- suppressWarnings(as.numeric(
      if (exists("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS")) PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS else
        if (exists("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT")) PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT else 0.20
    ))
    if (!is.finite(low_uplift_pts) || low_uplift_pts < 0 || low_uplift_pts > 1) low_uplift_pts <- 0.35
    if (!is.finite(low_uplift_reb) || low_uplift_reb < 0 || low_uplift_reb > 1) low_uplift_reb <- 0.35
    if (!is.finite(mid_uplift_pts) || mid_uplift_pts < 0 || mid_uplift_pts > 1) mid_uplift_pts <- 0.20
    if (!is.finite(mid_uplift_reb) || mid_uplift_reb < 0 || mid_uplift_reb > 1) mid_uplift_reb <- 0.20

    bucket_quant_tbl <- rates %>%
      group_by(.prior_role, .prior_min_bucket) %>%
      summarise(
        bucket_pts_q_low = suppressWarnings(as.numeric(stats::quantile(rate_pts, probs = low_q, na.rm = TRUE, type = 8))),
        bucket_reb_q_low = suppressWarnings(as.numeric(stats::quantile(rate_reb, probs = low_q, na.rm = TRUE, type = 8))),
        bucket_pts_q_mid = suppressWarnings(as.numeric(stats::quantile(rate_pts, probs = mid_q, na.rm = TRUE, type = 8))),
        bucket_reb_q_mid = suppressWarnings(as.numeric(stats::quantile(rate_reb, probs = mid_q, na.rm = TRUE, type = 8))),
        .groups = "drop"
      )

    rates <- rates %>%
      left_join(role_tbl, by = ".prior_role") %>%
      left_join(bucket_tbl, by = c(".prior_role", ".prior_min_bucket")) %>%
      left_join(bucket_quant_tbl, by = c(".prior_role", ".prior_min_bucket"))

    role_n <- suppressWarnings(as.numeric(rates$role_n))
    bucket_n <- suppressWarnings(as.numeric(rates$bucket_n))
    role_strength <- pmin(pmax((role_n - 1) / 40, 0), 1)
    bucket_strength <- pmin(pmax((bucket_n - 1) / 20, 0), 1)
    role_strength[!is.finite(role_strength)] <- 0
    bucket_strength[!is.finite(bucket_strength)] <- 0

    role_prior_pts <- role_strength * rates$role_rate_pts + (1 - role_strength) * league_rate_pts
    role_prior_reb <- role_strength * rates$role_rate_reb + (1 - role_strength) * league_rate_reb
    role_prior_pts[!is.finite(role_prior_pts)] <- league_rate_pts
    role_prior_reb[!is.finite(role_prior_reb)] <- league_rate_reb

    prior_rate_pts_target <- bucket_strength * rates$bucket_rate_pts + (1 - bucket_strength) * role_prior_pts
    prior_rate_reb_target <- bucket_strength * rates$bucket_rate_reb + (1 - bucket_strength) * role_prior_reb
    prior_rate_pts_target[!is.finite(prior_rate_pts_target)] <- league_rate_pts
    prior_rate_reb_target[!is.finite(prior_rate_reb_target)] <- league_rate_reb

    ## Bench low-minute priors can be overly conservative (systematic under-skew).
    ## Lift only the shrinkage target (not raw observations) using in-sample
    ## bucket quantiles computed from real logs each run.
    low_mask <- rates$.prior_role == "bench" & rates$.prior_min_bucket == "<18"
    mid_mask <- rates$.prior_role == "bench" & rates$.prior_min_bucket == "18-26"
    if (any(low_mask, na.rm = TRUE)) {
      q_pts <- suppressWarnings(as.numeric(rates$bucket_pts_q_low))
      q_reb <- suppressWarnings(as.numeric(rates$bucket_reb_q_low))
      q_pts[!is.finite(q_pts)] <- prior_rate_pts_target[!is.finite(q_pts)]
      q_reb[!is.finite(q_reb)] <- prior_rate_reb_target[!is.finite(q_reb)]
      tgt_pts <- pmax(prior_rate_pts_target, q_pts)
      tgt_reb <- pmax(prior_rate_reb_target, q_reb)
      prior_rate_pts_target[low_mask] <- (1 - low_uplift_pts) * prior_rate_pts_target[low_mask] + low_uplift_pts * tgt_pts[low_mask]
      prior_rate_reb_target[low_mask] <- (1 - low_uplift_reb) * prior_rate_reb_target[low_mask] + low_uplift_reb * tgt_reb[low_mask]
    }
    if (any(mid_mask, na.rm = TRUE)) {
      q_pts <- suppressWarnings(as.numeric(rates$bucket_pts_q_mid))
      q_reb <- suppressWarnings(as.numeric(rates$bucket_reb_q_mid))
      q_pts[!is.finite(q_pts)] <- prior_rate_pts_target[!is.finite(q_pts)]
      q_reb[!is.finite(q_reb)] <- prior_rate_reb_target[!is.finite(q_reb)]
      tgt_pts <- pmax(prior_rate_pts_target, q_pts)
      tgt_reb <- pmax(prior_rate_reb_target, q_reb)
      prior_rate_pts_target[mid_mask] <- (1 - mid_uplift_pts) * prior_rate_pts_target[mid_mask] + mid_uplift_pts * tgt_pts[mid_mask]
      prior_rate_reb_target[mid_mask] <- (1 - mid_uplift_reb) * prior_rate_reb_target[mid_mask] + mid_uplift_reb * tgt_reb[mid_mask]
    }
  }

  ## Apply shrinkage for small-sample players
  rates <- rates %>%
    mutate(
      shrink_w = pmin(n_games / MIN_GAMES_FOR_PLAYER, 1.0),
      rate_pts = shrink_w * rate_pts + (1 - shrink_w) * prior_rate_pts_target,
      rate_reb = shrink_w * rate_reb + (1 - shrink_w) * prior_rate_reb_target,
      rate_ast = shrink_w * rate_ast + (1 - shrink_w) * league_rate_ast,
      avg_min  = shrink_w * avg_min  + (1 - shrink_w) * league_avg_min
    )

  rates <- rates %>% dplyr::select(-dplyr::matches("^\\.prior_"), -any_of(c(
    "role_n", "role_rate_pts", "role_rate_reb",
    "bucket_n", "bucket_rate_pts", "bucket_rate_reb",
    "bucket_pts_q_low", "bucket_reb_q_low", "bucket_pts_q_mid", "bucket_reb_q_mid"
  )))

  ## Estimate dispersion (theta) — MLE preferred (Sprint 16), MoM fallback.
  ## MLE via MASS::theta.ml computed in summarise above (.theta_mle_* columns).
  ## Empirical Bayes shrinkage pulls per-player theta toward stat-specific league median.
  estimate_theta_mom <- function(mu, var) {
    if (is.na(mu) || is.na(var) || var <= mu || mu <= 0) return(NA_real_)
    mu^2 / (var - mu)
  }

  .use_mle <- identical(
    tolower(trimws(
      if (exists("THETA_ESTIMATION_METHOD")) as.character(THETA_ESTIMATION_METHOD) else "mle"
    )), "mle")
  .eb_pseudocount <- suppressWarnings(as.numeric(
    if (exists("EB_THETA_PSEUDOCOUNT")) EB_THETA_PSEUDOCOUNT else 10
  ))
  if (!is.finite(.eb_pseudocount) || .eb_pseudocount < 0) .eb_pseudocount <- 10

  rates <- rates %>%
    rowwise() %>%
    mutate(
      ## MoM fallback
      .theta_mom_pts = estimate_theta_mom(mean_pts, var_pts),
      .theta_mom_reb = estimate_theta_mom(mean_reb, var_reb),
      .theta_mom_ast = estimate_theta_mom(mean_ast, var_ast),
      ## Select MLE if available and valid, else MoM
      theta_pts = if (.use_mle && is.finite(.theta_mle_pts) && .theta_mle_pts > 0) .theta_mle_pts else .theta_mom_pts,
      theta_reb = if (.use_mle && is.finite(.theta_mle_reb) && .theta_mle_reb > 0) .theta_mle_reb else .theta_mom_reb,
      theta_ast = if (.use_mle && is.finite(.theta_mle_ast) && .theta_mle_ast > 0) .theta_mle_ast else .theta_mom_ast
    ) %>%
    ungroup()

  ## Empirical Bayes shrinkage toward stat-specific league median theta
  if (.eb_pseudocount > 0) {
    .theta_league_median_pts <- median(rates$theta_pts, na.rm = TRUE)
    .theta_league_median_reb <- median(rates$theta_reb, na.rm = TRUE)
    .theta_league_median_ast <- median(rates$theta_ast, na.rm = TRUE)
    rates <- rates %>%
      mutate(
        .eb_w = n_games / (n_games + .eb_pseudocount),
        theta_pts = ifelse(is.finite(theta_pts) & is.finite(.theta_league_median_pts),
                           .eb_w * theta_pts + (1 - .eb_w) * .theta_league_median_pts,
                           theta_pts),
        theta_reb = ifelse(is.finite(theta_reb) & is.finite(.theta_league_median_reb),
                           .eb_w * theta_reb + (1 - .eb_w) * .theta_league_median_reb,
                           theta_reb),
        theta_ast = ifelse(is.finite(theta_ast) & is.finite(.theta_league_median_ast),
                           .eb_w * theta_ast + (1 - .eb_w) * .theta_league_median_ast,
                           theta_ast)
      ) %>%
      dplyr::select(-dplyr::any_of(c(".eb_w", ".theta_mom_pts", ".theta_mom_reb", ".theta_mom_ast",
                                      ".theta_mle_pts", ".theta_mle_reb", ".theta_mle_ast")))
  } else {
    rates <- rates %>%
      dplyr::select(-dplyr::any_of(c(".theta_mom_pts", ".theta_mom_reb", ".theta_mom_ast",
                                      ".theta_mle_pts", ".theta_mle_reb", ".theta_mle_ast")))
  }

  ## Project minutes (base = recent average)
  rates$projected_minutes <- rates$avg_min
  rates$pts_per_36 <- ifelse(is.finite(rates$avg_min) & rates$avg_min > 0,
                             rates$mean_pts / rates$avg_min * 36, NA_real_)
  .fta_col <- intersect(c("fta", "free_throws_attempted", "ft_attempts"), names(logs))[1] %||% NA_character_
  if (!is.na(.fta_col)) {
    fta_tbl <- logs %>%
      filter(minutes > 0) %>%
      group_by(player_id) %>%
      summarise(fta_per_36 = mean(suppressWarnings(as.numeric(.data[[.fta_col]]) / minutes * 36), na.rm = TRUE),
                .groups = "drop")
    rates <- rates %>% left_join(fta_tbl, by = "player_id")
  } else {
    rates$fta_per_36 <- NA_real_
  }

  ## Apply injury adjustments if available
  if (!is.null(injuries) && nrow(injuries) > 0) {
    log_info("Applying injury adjustments for %d players", nrow(injuries))
    rates <- rates %>%
      left_join(injuries %>% dplyr::select(player_id, injury_status, availability),
                by = "player_id") %>%
      mutate(
        injury_status = if_else(is.na(injury_status), "Active", injury_status),
        availability  = if_else(is.na(availability), 1.0, availability),
        projected_minutes = projected_minutes * availability
      )
  } else {
    rates$injury_status <- "Active"
    rates$availability  <- 1.0
  }

  ## Compute expected stats (mu = rate * projected_minutes)
  rates <- rates %>%
    mutate(
      mu_pts = rate_pts * projected_minutes,
      mu_reb = rate_reb * projected_minutes,
      mu_ast = rate_ast * projected_minutes
    ) %>%
    ## Apply situational adjustments
    mutate(
      mu_pts = pmax(mu_pts, 0),
      mu_reb = pmax(mu_reb, 0),
      mu_ast = pmax(mu_ast, 0)
    )
  if (isTRUE(get0("REF_CREW_PRIOR_ENABLE") %||% FALSE) &&
      !is.null(referee_prior) &&
      exists("apply_referee_ft_prior", mode = "function")) {
    rates <- tryCatch(
      apply_referee_ft_prior(rates, referee_prior),
      error = function(e) {
        log_warn("Referee FT prior application failed: %s", conditionMessage(e))
        rates
      }
    )
  }

  ## Sprint 18: Clamp theta relative to mu (floor prevents extreme overdispersion,
  ## ceiling prevents near-Poisson collapse).
  if (exists("THETA_FLOOR_MULT") && is.list(THETA_FLOOR_MULT)) {
    .tf_pts <- as.numeric(THETA_FLOOR_MULT$points %||% 0)
    .tf_reb <- as.numeric(THETA_FLOOR_MULT$rebounds %||% 0)
    .tf_ast <- as.numeric(THETA_FLOOR_MULT$assists %||% 0)
    rates <- rates %>%
      mutate(
        theta_pts = ifelse(is.finite(theta_pts) & is.finite(mu_pts) & mu_pts > 0,
                           pmax(theta_pts, mu_pts * .tf_pts), theta_pts),
        theta_reb = ifelse(is.finite(theta_reb) & is.finite(mu_reb) & mu_reb > 0,
                           pmax(theta_reb, mu_reb * .tf_reb), theta_reb),
        theta_ast = ifelse(is.finite(theta_ast) & is.finite(mu_ast) & mu_ast > 0,
                           pmax(theta_ast, mu_ast * .tf_ast), theta_ast)
      )
  }
  if (exists("THETA_CEILING_MULT") && is.list(THETA_CEILING_MULT)) {
    .tc_pts <- as.numeric(THETA_CEILING_MULT$points %||% Inf)
    .tc_reb <- as.numeric(THETA_CEILING_MULT$rebounds %||% Inf)
    .tc_ast <- as.numeric(THETA_CEILING_MULT$assists %||% Inf)
    rates <- rates %>%
      mutate(
        theta_pts = ifelse(is.finite(theta_pts) & is.finite(mu_pts) & mu_pts > 0,
                           pmin(theta_pts, mu_pts * .tc_pts), theta_pts),
        theta_reb = ifelse(is.finite(theta_reb) & is.finite(mu_reb) & mu_reb > 0,
                           pmin(theta_reb, mu_reb * .tc_reb), theta_reb),
        theta_ast = ifelse(is.finite(theta_ast) & is.finite(mu_ast) & mu_ast > 0,
                           pmin(theta_ast, mu_ast * .tc_ast), theta_ast)
      )
  }

  ## Filter to players meeting minimum minutes threshold
  rates <- rates %>% filter(projected_minutes >= MIN_PROJECTED_MINUTES)

  result <- rates %>%
    mutate(
      team = if (exists("nba_team_to_abbrev", mode = "function")) {
        nba_team_to_abbrev(team)
      } else {
        toupper(trimws(as.character(team)))
      }
    ) %>%
    dplyr::select(player_id, player_name, team, n_games, projected_minutes,
           mu_pts, mu_reb, mu_ast, theta_pts, theta_reb, theta_ast,
           is_starter, injury_status, availability,
           ## Sprint 19: Home/away splits + overall rates for venue adjustments
            any_of(c("rate_pts", "rate_reb", "rate_ast", "fta_per_36", "pts_per_36",
                      "ref_ft_sensitivity_weight", "ref_ft_multiplier_applied",
                      "rate_pts_home", "rate_reb_home", "rate_ast_home", "n_home",
                     "rate_pts_away", "rate_reb_away", "rate_ast_away", "n_away")))

  log_info("Estimated rates for %d players", nrow(result))
  result
}

## =============================================================================
## MARKET-ANCHORED RATE ESTIMATION (fallback when no historical logs)
## =============================================================================

## Derive player rates from prop lines alone (no historical logs required).
## Market lines Ã¢â€°Ë† expected value for count props (NegBin is slightly
## right-skewed, but books set lines near the mean).
build_market_anchored_rates <- function(prop_lines) {
  if (is.null(prop_lines) || nrow(prop_lines) == 0) {
    stop("Cannot build market-anchored rates: no prop lines available")
  }

  log_info("Building market-anchored rates from %d prop lines", nrow(prop_lines))

  if ("stat_type" %in% names(prop_lines) && !"stat" %in% names(prop_lines)) {
    prop_lines$stat <- prop_lines$stat_type
  }

  ## Pivot: one row per player with stat columns
  players <- prop_lines %>%
    mutate(
      player_id = as.character(player_id),
      .player_key = ifelse(
        !is.na(player_id) & nzchar(player_id),
        player_id,
        paste0(.normalize_name(player_name), "|", ifelse(is.na(team) | !nzchar(team), "UNK", team))
      )
    ) %>%
    dplyr::select(.player_key, player_id, player_name, team, stat, line) %>%
    distinct(.player_key, stat, .keep_all = TRUE) %>%
    tidyr::pivot_wider(names_from = stat, values_from = line)

  ## Build rates table matching calc_player_rates() output schema
  default_min <- if (exists("MARKET_ANCHOR_DEFAULT_MINUTES")) {
    MARKET_ANCHOR_DEFAULT_MINUTES
  } else 33
  theta_mult_pts <- if (exists("MARKET_ANCHOR_THETA_MULT_PTS")) {
    MARKET_ANCHOR_THETA_MULT_PTS
  } else 1.5
  theta_mult_reb <- if (exists("MARKET_ANCHOR_THETA_MULT_REB")) {
    MARKET_ANCHOR_THETA_MULT_REB
  } else 2.0
  theta_mult_ast <- if (exists("MARKET_ANCHOR_THETA_MULT_AST")) {
    MARKET_ANCHOR_THETA_MULT_AST
  } else 2.0

  result <- players %>%
    mutate(
      player_id = if ("player_id" %in% names(players)) as.character(player_id) else NA_character_,
      player_id = ifelse(
        is.na(player_id) | !nzchar(player_id),
        vapply(
          seq_len(n()),
          function(i) {
            nm <- player_name[i]
            tm <- if ("team" %in% names(players)) players$team[i] else "UNK"
            if (exists(".deterministic_player_hash", mode = "function")) {
              .deterministic_player_hash(nm, tm)
            } else {
              key <- paste0(tolower(trimws(nm)), "|", tolower(trimws(tm)))
              if (requireNamespace("digest", quietly = TRUE)) {
                paste0("ply_", substr(digest::digest(key, algo = "sha1"), 1, 12))
              } else {
                paste0("ply_", gsub("[^a-z]", "", tolower(trimws(nm))))
              }
            }
          },
          character(1)
        ),
        player_id
      ),
      projected_minutes = default_min,
      mu_pts   = if ("points" %in% names(.)) coalesce(points, 15) else 15,
      mu_reb   = if ("rebounds" %in% names(.)) coalesce(rebounds, 5) else 5,
      mu_ast   = if ("assists" %in% names(.)) coalesce(assists, 4) else 4,
      theta_pts = mu_pts * theta_mult_pts,
      theta_reb = mu_reb * theta_mult_reb,
      theta_ast = mu_ast * theta_mult_ast,
      n_games   = 0L,
      is_starter = TRUE,
      injury_status = "Active",
      availability = 1.0
    ) %>%
    dplyr::select(player_id, player_name, team, n_games, projected_minutes,
                  mu_pts, mu_reb, mu_ast, theta_pts, theta_reb, theta_ast,
                  is_starter, injury_status, availability,
                  any_of(c("rate_pts", "rate_reb", "rate_ast",
                            "rate_pts_home", "rate_reb_home", "rate_ast_home", "n_home",
                            "rate_pts_away", "rate_reb_away", "rate_ast_away", "n_away")))

  if (exists("resolve_player_ids", mode = "function")) {
    result <- resolve_player_ids(result, player_name_col = "player_name", team_col = "team", source_player_id_col = "player_id")
  }

  log_info("Market-anchored rates: %d players", nrow(result))
  result
}

## =============================================================================
## DATA COVERAGE REPORT
## =============================================================================

print_data_coverage <- function(schedule, prop_lines, player_rates, date,
                                data_source = "unknown") {
  n_games   <- if (!is.null(schedule)) nrow(schedule) else 0L
  n_players <- if (!is.null(player_rates)) nrow(player_rates) else 0L
  n_props   <- if (!is.null(prop_lines)) nrow(prop_lines) else 0L

  cat("\n")
  cat(sprintf("=== Data Coverage Report: %s ===\n", date))
  cat(sprintf("  Events:       %d games\n", n_games))
  cat(sprintf("  Players:      %d with rates\n", n_players))
  cat(sprintf("  Props:        %d total\n", n_props))

  if (n_props > 0 && !is.null(prop_lines)) {
    unique_prop_players <- length(unique(prop_lines$player_name))
    stat_counts <- prop_lines %>% count(stat)
    for (i in seq_len(nrow(stat_counts))) {
      pct <- if (unique_prop_players > 0) {
        prop_lines %>%
          filter(stat == stat_counts$stat[i]) %>%
          summarise(n_p = length(unique(player_name))) %>%
          pull(n_p) / unique_prop_players * 100
      } else 0
      cat(sprintf("    %-12s %d (%.0f%% of players)\n",
                  paste0(stat_counts$stat[i], ":"),
                  stat_counts$n[i], pct))
    }

    book_col <- if ("bookmaker" %in% names(prop_lines)) "bookmaker" else if ("sportsbook" %in% names(prop_lines)) "sportsbook" else NA_character_
    if (!is.na(book_col)) {
      book_counts <- prop_lines %>% count(.data[[book_col]], sort = TRUE)
      primary_book <- book_counts[[book_col]][1]
      cat(sprintf("  Bookmaker:    %s (%d/%d = %.0f%%)\n",
                  primary_book, book_counts$n[1], n_props,
                  book_counts$n[1] / n_props * 100))
    }
  }

  ## Rate source
  rate_source <- if (n_players > 0 && all(player_rates$n_games == 0)) {
    "market-anchored (no historical logs)"
  } else if (n_players > 0) {
    sprintf("historical logs (%d-%d games per player)",
            min(player_rates$n_games), max(player_rates$n_games))
  } else {
    "none"
  }
  cat(sprintf("  Data source:  %s\n", data_source))
  cat(sprintf("  Player rates: %s\n", rate_source))
  cat("=======================================\n\n")

  log_info("Coverage: %d games, %d players, %d props, source=%s",
           n_games, n_players, n_props, data_source)
}

.build_prop_market_coverage_breakdown <- function(prop_lines,
                                                  schedule,
                                                  required_stats = if (exists("PUBLISH_REQUIRED_PLAYER_MARKETS")) tolower(as.character(PUBLISH_REQUIRED_PLAYER_MARKETS)) else c("points", "rebounds", "assists")) {
  out <- list(
    definition_denominator = "Non-live scheduled games in the active slate.",
    definition_numerator = "Games with all required player markets present (points, rebounds, assists) in prop rows matched to schedule IDs.",
    required_stats = unique(tolower(as.character(required_stats %||% c("points", "rebounds", "assists")))),
    numerator_games_required = 0L,
    denominator_games = 0L,
    coverage_pct = NA_real_,
    by_game = tibble(),
    source_breakdown = tibble(),
    book_breakdown = tibble(),
    source_book_breakdown = tibble(),
    backfilled_by_source = tibble(),
    backfilled_rows_total = 0L,
    primary_source = NA_character_
  )

  sch <- as_tibble(schedule %||% tibble())
  props <- as_tibble(prop_lines %||% tibble())
  if (nrow(sch) == 0) return(out)
  if (!"game_id" %in% names(sch)) return(out)

  if (!"is_live" %in% names(sch)) sch$is_live <- FALSE
  status_col <- intersect(c("game_status", "status", "status_raw"), names(sch))
  status_vec <- if (length(status_col) > 0) tolower(trimws(as.character(sch[[status_col[[1]]]] %||% NA_character_))) else rep(NA_character_, nrow(sch))
  live_mask <- as.logical(sch$is_live %||% FALSE) | (status_vec %in% c("in_progress", "live"))
  live_mask[is.na(live_mask)] <- FALSE
  sch <- sch[!live_mask, , drop = FALSE]
  if (nrow(sch) == 0) return(out)

  gids <- unique(as.character(sch$game_id))
  out$denominator_games <- as.integer(length(gids))
  req <- out$required_stats
  req <- req[!is.na(req) & nzchar(req)]
  if (length(req) == 0) req <- c("points", "rebounds", "assists")
  out$required_stats <- req

  if (!"game_id" %in% names(props) && "event_id" %in% names(props)) props$game_id <- as.character(props$event_id)
  if (!"event_id" %in% names(props) && "game_id" %in% names(props)) props$event_id <- as.character(props$game_id)
  if (!"stat_type" %in% names(props) && "stat" %in% names(props)) props$stat_type <- props$stat

  by_game <- bind_rows(lapply(gids, function(gid) {
    pg <- props %>% filter(as.character(game_id) == gid | as.character(event_id) == gid)
    stats_present <- unique(tolower(as.character(pg$stat_type %||% NA_character_)))
    stats_present <- stats_present[!is.na(stats_present) & nzchar(stats_present)]
    missing_stats <- setdiff(req, stats_present)
    tibble(
      game_id = gid,
      prop_rows = nrow(pg),
      has_required_stats = length(missing_stats) == 0,
      missing_stats = if (length(missing_stats) == 0) "" else paste(missing_stats, collapse = ",")
    )
  }))
  out$by_game <- by_game
  out$numerator_games_required <- as.integer(sum(by_game$has_required_stats, na.rm = TRUE))
  out$coverage_pct <- if (out$denominator_games > 0) out$numerator_games_required / out$denominator_games else NA_real_

  if (nrow(props) > 0) {
    src_tbl <- props %>%
      mutate(source = tolower(trimws(as.character(source %||% "unknown")))) %>%
      mutate(source = ifelse(is.na(source) | !nzchar(source), "unknown", source)) %>%
      count(source, name = "rows", sort = TRUE)
    total_src <- sum(src_tbl$rows, na.rm = TRUE)
    if (total_src > 0) src_tbl <- src_tbl %>% mutate(share = rows / total_src)
    out$source_breakdown <- src_tbl

    bk_col <- if ("bookmaker" %in% names(props)) "bookmaker" else if ("sportsbook" %in% names(props)) "sportsbook" else NA_character_
    if (!is.na(bk_col)) {
      bk_tbl <- props %>%
        mutate(bookmaker = tolower(trimws(as.character(.data[[bk_col]] %||% "unknown")))) %>%
        mutate(bookmaker = ifelse(is.na(bookmaker) | !nzchar(bookmaker), "unknown", bookmaker)) %>%
        count(bookmaker, name = "rows", sort = TRUE)
      total_bk <- sum(bk_tbl$rows, na.rm = TRUE)
      if (total_bk > 0) bk_tbl <- bk_tbl %>% mutate(share = rows / total_bk)
      out$book_breakdown <- bk_tbl

      out$source_book_breakdown <- props %>%
        mutate(
          source = tolower(trimws(as.character(source %||% "unknown"))),
          source = ifelse(is.na(source) | !nzchar(source), "unknown", source),
          bookmaker = tolower(trimws(as.character(.data[[bk_col]] %||% "unknown"))),
          bookmaker = ifelse(is.na(bookmaker) | !nzchar(bookmaker), "unknown", bookmaker)
        ) %>%
        count(source, bookmaker, name = "rows", sort = TRUE)
    }
  }

  supp_by_source <- attr(prop_lines, "supplement_rows_by_source")
  supp_added <- suppressWarnings(as.integer(attr(prop_lines, "supplement_rows_added") %||% 0L))
  out$primary_source <- as.character(attr(prop_lines, "active_prop_source") %||% NA_character_)

  if (is.null(supp_by_source) || length(supp_by_source) == 0) {
    supp_sources <- as.character(attr(prop_lines, "supplement_sources") %||% character())
    if (length(supp_sources) > 0 && is.finite(supp_added) && supp_added > 0L) {
      base_n <- as.integer(floor(supp_added / length(supp_sources)))
      rem_n <- as.integer(supp_added %% length(supp_sources))
      counts <- rep(base_n, length(supp_sources))
      if (rem_n > 0) counts[seq_len(rem_n)] <- counts[seq_len(rem_n)] + 1L
      names(counts) <- supp_sources
      supp_by_source <- counts
    }
  }
  if (!is.null(supp_by_source) && length(supp_by_source) > 0) {
    sb <- tibble(
      source = names(supp_by_source) %||% rep("supplement", length(supp_by_source)),
      backfilled_rows = as.integer(supp_by_source)
    ) %>%
      filter(!is.na(backfilled_rows), backfilled_rows > 0) %>%
      arrange(desc(backfilled_rows), source)
    out$backfilled_by_source <- sb
    out$backfilled_rows_total <- as.integer(sum(sb$backfilled_rows, na.rm = TRUE))
  }

  out
}

## =============================================================================
## CORRELATION ESTIMATION
## =============================================================================

estimate_correlation_matrix <- function(logs, player_id = NULL) {
  ## If player_id specified, use only that player's data; else use all
  if (!is.null(player_id)) {
    player_logs <- logs %>% filter(.data$player_id == !!player_id, minutes > 0)
  } else {
    player_logs <- logs %>% filter(minutes > 0)
  }

  if (nrow(player_logs) < 10) {
    ## Insufficient data; return weak default correlation
    log_debug("Insufficient data for correlation; using default matrix")
    .cr_pr <- if (exists("DEFAULT_CORR_PTS_REB")) DEFAULT_CORR_PTS_REB else 0.15
    .cr_pa <- if (exists("DEFAULT_CORR_PTS_AST")) DEFAULT_CORR_PTS_AST else 0.20
    .cr_ra <- if (exists("DEFAULT_CORR_REB_AST")) DEFAULT_CORR_REB_AST else 0.10
    return(matrix(c(1.0,    .cr_pr, .cr_pa,
                    .cr_pr, 1.0,    .cr_ra,
                    .cr_pa, .cr_ra, 1.0), nrow = 3, ncol = 3,
                  dimnames = list(c("pts", "reb", "ast"), c("pts", "reb", "ast"))))
  }

  ## Compute correlation matrix with optimal shrinkage
  stat_matrix <- player_logs %>%
    dplyr::select(points, rebounds, assists) %>%
    as.matrix()

  .corr_method <- tolower(trimws(
    if (exists("CORRELATION_SHRINKAGE_METHOD")) as.character(CORRELATION_SHRINKAGE_METHOD) else "ledoit_wolf"
  ))

  if (.corr_method == "ledoit_wolf" && requireNamespace("corpcor", quietly = TRUE)) {
    ## Ledoit-Wolf optimal shrinkage (Sprint 16): analytically optimal intensity,
    ## automatic positive-definiteness, no ad-hoc w=n/30 needed.
    corr_matrix <- tryCatch({
      shrunk <- corpcor::cor.shrink(stat_matrix, verbose = FALSE)
      ## cor.shrink returns class "shrinkage" — strip it to plain numeric matrix
      ## so downstream mvtnorm::rmvnorm/isSymmetric don't fail on unknown class.
      m <- unclass(shrunk)
      matrix(as.numeric(m), nrow = nrow(m), ncol = ncol(m))
    }, error = function(e) {
      ## Fallback to Spearman + nearPD
      raw_corr <- cor(stat_matrix, method = "spearman", use = "pairwise.complete.obs")
      if (!is.null(raw_corr) && all(is.finite(raw_corr)) && requireNamespace("Matrix", quietly = TRUE)) {
        as.matrix(Matrix::nearPD(raw_corr, corr = TRUE)$mat)
      } else {
        diag(3)
      }
    })
  } else {
    ## Legacy linear shrinkage path
    raw_corr <- cor(stat_matrix, method = "spearman", use = "pairwise.complete.obs")
    if (!is.null(raw_corr) && all(is.finite(raw_corr))) {
      if (requireNamespace("Matrix", quietly = TRUE)) {
        pd <- Matrix::nearPD(raw_corr, corr = TRUE)
        corr_matrix <- as.matrix(pd$mat)
      } else {
        corr_matrix <- raw_corr
      }
    } else {
      corr_matrix <- diag(3)
    }

    ## Legacy: shrink toward default for small samples (n < 30)
    if (nrow(player_logs) < 30) {
      .cr_pr <- if (exists("DEFAULT_CORR_PTS_REB")) DEFAULT_CORR_PTS_REB else 0.15
      .cr_pa <- if (exists("DEFAULT_CORR_PTS_AST")) DEFAULT_CORR_PTS_AST else 0.20
      .cr_ra <- if (exists("DEFAULT_CORR_REB_AST")) DEFAULT_CORR_REB_AST else 0.10
      default_corr <- matrix(c(1.0,    .cr_pr, .cr_pa,
                               .cr_pr, 1.0,    .cr_ra,
                               .cr_pa, .cr_ra, 1.0), nrow = 3, ncol = 3)
      w <- nrow(player_logs) / 30
      corr_matrix <- w * corr_matrix + (1 - w) * default_corr
      diag(corr_matrix) <- 1.0
    }
  }

  dimnames(corr_matrix) <- list(c("pts", "reb", "ast"), c("pts", "reb", "ast"))
  corr_matrix
}

## =============================================================================
## SIMULATION ENGINE
## =============================================================================

## Simulate a single player's stats via Gaussian copula + NegBin.
simulate_player_stats <- function(mu, theta, corr, n_sim = SIMULATION_COUNT) {
  z <- rmvnorm(n_sim, sigma = corr)
  u <- pnorm(z)
  sims <- matrix(NA_integer_, nrow = n_sim, ncol = length(mu))
  for (j in seq_along(mu)) {
    if (is.na(mu[j]) || mu[j] <= 0) {
      sims[, j] <- rep(0L, n_sim)
    } else if (is.na(theta[j]) || theta[j] <= 0) {
      ## Fallback: use config theta multiplier to preserve overdispersion
      .theta_mults <- c(MARKET_ANCHOR_THETA_MULT_PTS, MARKET_ANCHOR_THETA_MULT_REB, MARKET_ANCHOR_THETA_MULT_AST)
      .fb_theta <- mu[j] * .theta_mults[min(j, length(.theta_mults))]
      if (is.finite(.fb_theta) && .fb_theta > 0) {
        sims[, j] <- qnbinom(u[, j], mu = mu[j], size = .fb_theta)
      } else {
        sims[, j] <- qpois(u[, j], lambda = mu[j])
      }
    } else {
      sims[, j] <- qnbinom(u[, j], mu = mu[j], size = theta[j])
    }
  }
  colnames(sims) <- c("points", "rebounds", "assists")[seq_along(mu)]
  sims
}

## Simulate an entire game with PRA combo prop support.
## Incorporates minutes uncertainty (B5) and game-level pace factor (B6).
simulate_game_nb <- function(player_rates,
                             corr_matrix,
                             prop_lines = NULL,
                             calibration_method = CALIBRATION_METHOD,
                             n_sim = SIMULATION_COUNT,
                             prop_side_bias_profile = NULL,
                             game_spread = NA_real_) {
  log_info("Simulating %d players with %d iterations", nrow(player_rates), n_sim)

  ## --- B6: Game-level pace factor (cross-player correlation) ---
  ## All players in this game share a common pace draw. This induces

  ## positive correlation between teammates and opponents.
  pace_sd <- if (exists("GAME_PACE_SD")) GAME_PACE_SD else 0.03
  pace_factor <- rnorm(n_sim, mean = 1.0, sd = pace_sd)
  pace_factor <- pmax(pace_factor, 0.7)  # Floor to avoid extreme draws

  ## Sprint 16: pregame blowout-minutes discount is applied before market
  ## shrinkage so a priced-in market can still pull the effect back.
  if (exists("apply_blowout_discounts", mode = "function")) {
    player_rates <- tryCatch(
      apply_blowout_discounts(player_rates, spread = game_spread),
      error = function(e) {
        log_warn("Blowout discount failed: %s", conditionMessage(e))
        player_rates
      }
    )
  }
  if (!"blowout_damp" %in% names(player_rates)) player_rates$blowout_damp <- 0

  ## --- Market-informed mu shrinkage (Sprint 18) ---
  ## Shrink model mu toward prop line for players with lines and sufficient history.
  ## This fixes the root cause: per-minute rates systematically underestimate expected stats.
  if (!is.null(prop_lines) && nrow(prop_lines) > 0 &&
      exists("MU_MARKET_SHRINKAGE") && is.numeric(MU_MARKET_SHRINKAGE) && MU_MARKET_SHRINKAGE > 0) {
    .mu_shrink_by_stat <- if (exists("MU_MARKET_SHRINKAGE_BY_STAT") && is.list(MU_MARKET_SHRINKAGE_BY_STAT)) {
      MU_MARKET_SHRINKAGE_BY_STAT
    } else {
      list()
    }
    .mu_min_n <- as.integer(get0("MU_MARKET_SHRINKAGE_MIN_N_GAMES") %||% 10L)
    .mu_lines <- prop_lines %>%
      mutate(player_id = as.character(player_id), stat = tolower(stat)) %>%
      filter(stat %in% c("points", "rebounds", "assists")) %>%
      group_by(player_id, stat) %>%
      summarise(market_line = median(line, na.rm = TRUE), .groups = "drop")
    .mu_n_adjusted <- 0L
    for (.mi in seq_len(nrow(player_rates))) {
      .pid <- player_rates$player_id[.mi]
      .ng_raw <- if ("n_games" %in% names(player_rates)) player_rates$n_games[.mi] else NA_integer_
      .ng <- if (is.null(.ng_raw) || length(.ng_raw) == 0 || !is.finite(suppressWarnings(as.numeric(.ng_raw)))) NA_integer_ else suppressWarnings(as.integer(.ng_raw))
      if (is.na(.ng) || .ng < .mu_min_n) next
      for (.stat_info in list(
        list(stat = "points", mu_col = "mu_pts"),
        list(stat = "rebounds", mu_col = "mu_reb"),
        list(stat = "assists", mu_col = "mu_ast")
      )) {
        .ml_row <- .mu_lines %>% filter(player_id == .pid, stat == .stat_info$stat)
        if (nrow(.ml_row) == 0 || is.na(.ml_row$market_line[1]) || .ml_row$market_line[1] <= 0) next
        .mu_shrink_val <- as.numeric(.mu_shrink_by_stat[[.stat_info$stat]] %||% MU_MARKET_SHRINKAGE)
        .mu_model <- player_rates[[.stat_info$mu_col]][.mi]
        if (!is.finite(.mu_model) || .mu_model <= 0) next
        .mu_blended <- (1 - .mu_shrink_val) * .mu_model + .mu_shrink_val * .ml_row$market_line[1]
        player_rates[[.stat_info$mu_col]][.mi] <- .mu_blended
        .mu_n_adjusted <- .mu_n_adjusted + 1L
      }
    }
    if (.mu_n_adjusted > 0) {
      log_info("Mu market shrinkage: adjusted %d player-stat mu values (shrink=%.2f, min_n=%d)",
               .mu_n_adjusted, MU_MARKET_SHRINKAGE, .mu_min_n)
    }
  }

  ## --- B5: Minutes uncertainty ---
  use_min_uncertainty <- exists("simulate_minutes", mode = "function")

  ## Hoist loop-invariant config lookups (read once, not per-player)
  .cfg_sc_ceil <- if (exists("SIM_MIN_SCALE_CEILING")) SIM_MIN_SCALE_CEILING else 1.5
  .cfg_sc_flr  <- if (exists("SIM_MIN_SCALE_FLOOR"))   SIM_MIN_SCALE_FLOOR   else 0.3
  .cfg_mu_flr  <- if (exists("SIM_MU_FLOOR"))           SIM_MU_FLOOR           else 1e-6
  .cfg_use_emp_sd <- isTRUE(exists("USE_EMPIRICAL_MINUTES_SD") && USE_EMPIRICAL_MINUTES_SD)

  ## Preallocate
  sim_list <- vector("list", length = nrow(player_rates))
  names(sim_list) <- player_rates$player_id

  for (i in seq_len(nrow(player_rates))) {
    base_mu <- c(player_rates$mu_pts[i], player_rates$mu_reb[i], player_rates$mu_ast[i])
    theta   <- c(player_rates$theta_pts[i], player_rates$theta_reb[i], player_rates$theta_ast[i])
    proj_min <- player_rates$projected_minutes[i]
    inj_status <- if ("injury_status" %in% names(player_rates)) {
      player_rates$injury_status[i]
    } else "Active"

    if (use_min_uncertainty && proj_min > 0) {
      ## Simulate minutes: use empirical SD when available (Sprint 16)
      .emp_sd <- if (.cfg_use_emp_sd &&
                     "sd_min" %in% names(player_rates) &&
                     is.finite(player_rates$sd_min[i]) &&
                     player_rates$sd_min[i] > 0) {
        player_rates$sd_min[i]
      } else {
        NA_real_
      }
      .bo_discount <- if ("blowout_damp" %in% names(player_rates)) {
        suppressWarnings(as.numeric(player_rates$blowout_damp[i]))
      } else {
        0
      }
      sim_min <- simulate_minutes(proj_min, inj_status, n_sim,
                                  empirical_sd = .emp_sd,
                                  blowout_discount_pct = .bo_discount)
      ## Apply pace factor to minutes
      sim_min <- sim_min * pace_factor
      sim_min <- pmax(pmin(sim_min, 48), 0)
      ## Scale mu per-draw: mu_stat = rate_stat * simulated_minutes
      ## (base_mu already = rate * projected_minutes, so rescale)
      min_scale <- ifelse(proj_min > 0, sim_min / proj_min, 1.0)
      min_scale <- pmax(pmin(min_scale, .cfg_sc_ceil), .cfg_sc_flr)
    } else {
      ## No minutes uncertainty; still apply pace factor
      min_scale <- pace_factor
      min_scale <- pmax(pmin(min_scale, .cfg_sc_ceil), .cfg_sc_flr)
    }

    ## Simulate stats for each draw with per-draw mu scaling
    z <- rmvnorm(n_sim, sigma = corr_matrix)
    u <- pnorm(z)
    sim_mat <- matrix(NA_integer_, nrow = n_sim, ncol = length(base_mu))
    for (j in seq_along(base_mu)) {
      mu_j <- base_mu[j] * min_scale
      mu_j <- pmax(mu_j, .cfg_mu_flr)
      if (is.na(base_mu[j]) || base_mu[j] <= 0) {
        sim_mat[, j] <- rep(0L, n_sim)
      } else if (is.na(theta[j]) || !is.finite(theta[j]) || theta[j] <= 0) {
        ## Fallback: use config theta multiplier to preserve overdispersion
        ## Use scalar base_mu[j] (not vector mu_j) for theta estimation —
        ## qnbinom accepts vector mu with scalar size.
        .theta_mults <- c(MARKET_ANCHOR_THETA_MULT_PTS, MARKET_ANCHOR_THETA_MULT_REB, MARKET_ANCHOR_THETA_MULT_AST)
        .fb_theta <- base_mu[j] * .theta_mults[min(j, length(.theta_mults))]
        if (is.finite(.fb_theta) && .fb_theta > 0) {
          sim_mat[, j] <- qnbinom(u[, j], mu = mu_j, size = .fb_theta)
        } else {
          sim_mat[, j] <- qpois(u[, j], lambda = mu_j)
        }
      } else {
        sim_mat[, j] <- qnbinom(u[, j], mu = mu_j, size = theta[j])
      }
    }
    colnames(sim_mat) <- c("points", "rebounds", "assists")[seq_along(base_mu)]

    ## Add PRA column (sum of PTS + REB + AST)
    pra <- rowSums(sim_mat)
    sim_mat <- cbind(sim_mat, pra = pra)
    sim_list[[i]] <- sim_mat
  }

  ## Summarise simulations
  stat_names <- c("points", "rebounds", "assists", "pra")
  summaries <- bind_rows(lapply(names(sim_list), function(pid) {
    sims <- sim_list[[pid]]
    bind_rows(lapply(seq_along(stat_names), function(j) {
      col <- sims[, j]
      tibble(
        player_id = pid,
        stat      = stat_names[j],
        mean      = mean(col),
        median    = median(col),
        sd        = sd(col),
        q10       = quantile(col, 0.10),
        q90       = quantile(col, 0.90)
      )
    }))
  }))

  ## Compute prop probabilities
  prop_probs <- NULL
  if (!is.null(prop_lines) && nrow(prop_lines) > 0) {
    prop_probs <- prop_lines %>%
      mutate(
        player_id = as.character(player_id),
        stat      = tolower(stat)
      )

    if (!is.null(player_rates) &&
        is.data.frame(player_rates) &&
        nrow(player_rates) > 0 &&
        "player_id" %in% names(player_rates)) {
      .rate_cols <- c("player_id")
      .rename_map <- c()
      if ("projected_minutes" %in% names(player_rates)) {
        .rate_cols <- c(.rate_cols, "projected_minutes")
        .rename_map <- c(.rename_map, projected_minutes_rate = "projected_minutes")
      }
      if ("n_games" %in% names(player_rates)) {
        .rate_cols <- c(.rate_cols, "n_games")
        .rename_map <- c(.rename_map, n_games_rate = "n_games")
      }
      .rate_cols <- unique(c(.rate_cols, intersect(c("blowout_damp", "blowout_prob", "blowout_archetype",
                                                     "ref_ft_multiplier_applied"), names(player_rates))))
      .rate_lookup <- player_rates %>%
        mutate(player_id = as.character(player_id)) %>%
        dplyr::select(dplyr::any_of(.rate_cols)) %>%
        {if (length(.rename_map) > 0) dplyr::rename(., !!!.rename_map) else .} %>%
        dplyr::distinct(player_id, .keep_all = TRUE)
      if (!"projected_minutes_rate" %in% names(.rate_lookup)) .rate_lookup$projected_minutes_rate <- NA_real_
      if (!"n_games_rate" %in% names(.rate_lookup)) .rate_lookup$n_games_rate <- NA_integer_
      .rate_idx <- match(prop_probs$player_id, .rate_lookup$player_id)
      .proj_existing <- if ("projected_minutes" %in% names(prop_probs)) {
        suppressWarnings(as.numeric(prop_probs$projected_minutes))
      } else {
        rep(NA_real_, nrow(prop_probs))
      }
      .n_games_existing <- if ("n_games" %in% names(prop_probs)) {
        suppressWarnings(as.numeric(prop_probs$n_games))
      } else {
        rep(NA_real_, nrow(prop_probs))
      }
      prop_probs$projected_minutes <- dplyr::coalesce(
        .proj_existing,
        suppressWarnings(as.numeric(.rate_lookup$projected_minutes_rate[.rate_idx]))
      )
      prop_probs$n_games <- dplyr::coalesce(
        .n_games_existing,
        suppressWarnings(as.numeric(.rate_lookup$n_games_rate[.rate_idx]))
      )
      for (.extra_col in intersect(c("blowout_damp", "blowout_prob", "blowout_archetype",
                                     "ref_ft_multiplier_applied"), names(.rate_lookup))) {
        if (!.extra_col %in% names(prop_probs)) {
          prop_probs[[.extra_col]] <- .rate_lookup[[.extra_col]][.rate_idx]
        }
      }
    }

    ## Compute P(over) for each prop
    prop_probs$prob_over <- NA_real_

    ## Phase 1: Analytical NegBin CDF for individual stats (Sprint 17).
    ## Eliminates minutes-uncertainty-induced variance inflation and simulation
    ## noise.  Markets set lines against expected totals, so the CDF at base
    ## mu/theta is the appropriate comparison point.
    .use_analytical <- isTRUE(exists("USE_ANALYTICAL_CDF_PROPS") && USE_ANALYTICAL_CDF_PROPS)
    if (.use_analytical) {
      indiv_mask <- prop_probs$stat %in% c("points", "rebounds", "assists") &
                    prop_probs$player_id %in% names(sim_list)
      if (any(indiv_mask)) {
        idx <- which(indiv_mask)
        lookup <- prop_probs[idx, ] %>%
          left_join(player_rates %>% dplyr::select(player_id, mu_pts, mu_reb, mu_ast,
                                                    theta_pts, theta_reb, theta_ast),
                    by = "player_id")
        mu_vals <- ifelse(lookup$stat == "points", lookup$mu_pts,
                    ifelse(lookup$stat == "rebounds", lookup$mu_reb, lookup$mu_ast))
        th_vals <- ifelse(lookup$stat == "points", lookup$theta_pts,
                    ifelse(lookup$stat == "rebounds", lookup$theta_reb, lookup$theta_ast))
        valid <- is.finite(mu_vals) & mu_vals > 0 & is.finite(th_vals) & th_vals > 0 &
                 is.finite(lookup$line)
        prop_probs$prob_over[idx[valid]] <- pmax(0.001, pmin(0.999,
          1 - pnbinom(floor(lookup$line[valid]), mu = mu_vals[valid], size = th_vals[valid])
        ))
      }
    }

    ## Phase 2: Simulation-based P(over) for PRA and any remaining NA rows.
    for (r in which(is.na(prop_probs$prob_over))) {
      pid  <- prop_probs$player_id[r]
      stat <- prop_probs$stat[r]
      line <- prop_probs$line[r]

      if (!pid %in% names(sim_list)) {
        log_debug("Player %s not in simulation; skipping prop", pid)
        next
      }

      col_idx <- match(stat, stat_names)
      if (is.na(col_idx)) {
        log_debug("Unknown stat type '%s' for player %s", stat, pid)
        next
      }

      sims_col <- sim_list[[pid]][, col_idx]
      prop_probs$prob_over[r] <- mean(sims_col > line, na.rm = TRUE)
    }

    prop_probs <- prop_probs %>%
      filter(!is.na(prob_over)) %>%
      mutate(prob_under = 1 - prob_over)

    ## =========================================================================
    ## Scope 1: Per-stat production model dispatcher.
    ## Overwrites raw NegBin prob_over with GLM-prod output for stats listed in
    ## MODEL_SELECTION_PER_STAT.  Feature set (prob_over, market_prob_over,
    ## line, projected_minutes, n_games) is available *after* market devig —
    ## so we defer the dispatch until then.  A sentinel is raised here so the
    ## call site is obvious; the actual apply runs once market probs exist.
    ## =========================================================================

    ## Skew diagnostic logging (Sprint 17)
    if (nrow(prop_probs) > 0) {
      .skew_summary <- prop_probs %>%
        group_by(stat) %>%
        summarise(n = n(),
                  mean_p_over = mean(prob_over, na.rm = TRUE),
                  pct_over_fav = mean(prob_over > 0.5, na.rm = TRUE) * 100,
                  .groups = "drop")
      for (.si in seq_len(nrow(.skew_summary))) {
        log_info("Prop skew [%s]: n=%d, mean_p_over=%.3f, pct_over_favored=%.1f%%",
                 .skew_summary$stat[.si], .skew_summary$n[.si],
                 .skew_summary$mean_p_over[.si], .skew_summary$pct_over_fav[.si])
      }
      ## Sprint 21: raw model P(over) balance diagnostic
      .raw_mean_po <- mean(prop_probs$prob_over, na.rm = TRUE)
      if (is.finite(.raw_mean_po) && .raw_mean_po > 0.53) {
        log_warn("Raw P(over) mean=%.3f > 0.53 — possible over-correction from mu shrinkage",
                 .raw_mean_po)
      }
    }

    ## Apply calibration
    prop_probs <- apply_calibration(prop_probs, calibration_method)

    ## If calibrated column exists, use it; else use raw
    if ("prob_over_cal" %in% names(prop_probs)) {
      prob_over_col <- suppressWarnings(as.numeric(prop_probs$prob_over_cal))
    } else {
      prob_over_col <- suppressWarnings(as.numeric(prop_probs$prob_over))
    }
    prop_probs$prob_over_model_for_blend <- prob_over_col
    prop_probs$prob_under_model_for_blend <- 1 - prop_probs$prob_over_model_for_blend
    prop_probs$prop_side_bias_profile_file <- as.character(
      if (is.list(prop_side_bias_profile)) prop_side_bias_profile$file %||% NA_character_ else NA_character_
    )
    prop_probs$prop_side_bias_profile_rows <- suppressWarnings(as.integer(
      if (is.list(prop_side_bias_profile)) prop_side_bias_profile$rows_used %||% NA_integer_ else NA_integer_
    ))
    ## Sprint 20: Side-bias moved AFTER market blend (was here, now at step [H])

    ## Market probabilities Ã¢â‚¬â€ DEVIG before shrinkage.
    ## Raw american_to_probability() includes vig (~4.76% for -110/-110).
    ## Proportional normalization: p_fair = p_raw / (p_raw_over + p_raw_under)
    prop_probs <- prop_probs %>%
      mutate(
        .raw_over    = odds_to_implied_probability(over_odds),
        .raw_under   = odds_to_implied_probability(under_odds),
        .total_impl  = .raw_over + .raw_under,
        .has_pair = !is.na(.raw_over) & !is.na(.raw_under) & (.total_impl > 0),
        raw_implied_prob_over = .raw_over,
        raw_implied_prob_under = .raw_under,
        no_vig_prob_over  = ifelse(.has_pair, .raw_over / .total_impl, .raw_over),
        no_vig_prob_under = ifelse(.has_pair, .raw_under / .total_impl, .raw_under),
        vig_unknown = !.has_pair,
        market_prob_over = no_vig_prob_over,
        market_prob_under = no_vig_prob_under
      ) %>%
      dplyr::select(-.raw_over, -.raw_under, -.total_impl, -.has_pair)

    ## Sanity check: devigged probs should sum to ~1
    devig_sum <- prop_probs$market_prob_over + prop_probs$market_prob_under
    n_bad <- sum(abs(devig_sum - 1.0) > 0.01, na.rm = TRUE)
    if (n_bad > 0) {
      log_warn("Devig probabilities don't sum to 1 for %d/%d props", n_bad, nrow(prop_probs))
    }

    ## Scope 1: apply per-stat model dispatcher *after* market devig so the
    ## production GLM has access to both raw model prob_over and devigged
    ## market_prob_over.  Falls back silently to raw prob_over on any failure.
    if (exists("apply_prop_model_dispatch", mode = "function")) {
      prop_probs <- tryCatch(
        apply_prop_model_dispatch(prop_probs, stat_col = "stat"),
        error = function(e) {
          log_warn("apply_prop_model_dispatch failed: %s", conditionMessage(e))
          prop_probs
        }
      )
      ## Rebuild the model-for-blend columns so downstream gating cal / market
      ## blend / side-bias see the dispatched probabilities.
      prop_probs$prob_under <- 1 - prop_probs$prob_over
      prop_probs$prob_over_model_for_blend <- prop_probs$prob_over
      prop_probs$prob_under_model_for_blend <- 1 - prop_probs$prob_over
      if ("prob_over_cal" %in% names(prop_probs)) {
        prop_probs$prob_over_cal <- prop_probs$prob_over
      }
    }

    ## Benchmark market anchoring (DraftKings by default) for shrinkage/governance.
    benchmark_book <- if (exists("SHRINKAGE_BENCHMARK_BOOK")) {
      tolower(as.character(SHRINKAGE_BENCHMARK_BOOK))
    } else {
      "draftkings"
    }
    use_benchmark <- if (exists("SHRINKAGE_USE_BENCHMARK_BOOK")) {
      isTRUE(SHRINKAGE_USE_BENCHMARK_BOOK)
    } else {
      TRUE
    }
    if (!"bookmaker" %in% names(prop_probs) && "sportsbook" %in% names(prop_probs)) {
      prop_probs$bookmaker <- prop_probs$sportsbook
    }
    if (!"bookmaker" %in% names(prop_probs)) prop_probs$bookmaker <- NA_character_
    if (!"stat_type" %in% names(prop_probs) && "stat" %in% names(prop_probs)) prop_probs$stat_type <- prop_probs$stat

    group_cols <- intersect(c("event_id", "game_id", "player_id", "player_name", "stat_type", "line"), names(prop_probs))
    if (length(group_cols) == 0) {
      prop_probs$.benchmark_row_id <- seq_len(nrow(prop_probs))
      group_cols <- ".benchmark_row_id"
    }

    bench_lookup <- prop_probs %>%
      mutate(
        .book_lower = tolower(as.character(bookmaker)),
        .has_market = !is.na(market_prob_over) & !is.na(market_prob_under),
        .is_benchmark = .book_lower == benchmark_book
      ) %>%
      group_by(across(all_of(group_cols))) %>%
      arrange(desc(.is_benchmark), desc(.has_market), .by_group = TRUE) %>%
      slice(1L) %>%
      ungroup() %>%
      transmute(
        !!!rlang::syms(group_cols),
        benchmark_market_prob_over = market_prob_over,
        benchmark_market_prob_under = market_prob_under,
        benchmark_bookmaker = as.character(bookmaker),
        benchmark_is_draftkings = tolower(as.character(bookmaker)) == benchmark_book
      )

    prop_probs <- prop_probs %>%
      left_join(bench_lookup, by = group_cols) %>%
      mutate(
        benchmark_market_prob_over = suppressWarnings(as.numeric(benchmark_market_prob_over)),
        benchmark_market_prob_under = suppressWarnings(as.numeric(benchmark_market_prob_under)),
        benchmark_available = !is.na(benchmark_market_prob_over) & !is.na(benchmark_market_prob_under),
        market_anchor_over = ifelse(isTRUE(use_benchmark) & benchmark_available, benchmark_market_prob_over, market_prob_over),
        market_anchor_under = ifelse(isTRUE(use_benchmark) & benchmark_available, benchmark_market_prob_under, market_prob_under),
        final_market_prob_over = market_anchor_over,
        final_market_prob_under = market_anchor_under
      )

    ## Determine effective shrinkage (Sprint 24: shared helper)
    .ds_result <- .compute_dynamic_shrinkage(player_rates)
    effective_shrinkage <- .ds_result$effective
    median_n_games <- .ds_result$median_n_games
    log_info("Shrinkage: median_n_games=%d effective=%.3f dynamic=%s",
             as.integer(median_n_games %||% NA_integer_),
             effective_shrinkage,
             if (isTRUE(get0("USE_DYNAMIC_SHRINKAGE"))) "ON" else "OFF")

    ## =========================================================================
    ## Sprint 20: RESTRUCTURED PROBABILITY PIPELINE
    ## Order: [E] Gating cal on raw model → [F] Market blend → [G] Side-bias
    ##        → [H] Slope recal → [I] EV
    ## Rationale: mu market shrinkage (step [B]) already incorporates market
    ## information at the distribution level. Gating calibration should train/apply
    ## on raw model probs to avoid double-counting market. Market blend is now a
    ## LIGHT smoothing step (20-40% market, was 55-75%).
    ## =========================================================================

    ## [E] Gating calibration on RAW model probability (pre-market-blend)
    if (exists("apply_gating_calibration_vector", mode = "function")) {
      prop_probs <- prop_probs %>%
        mutate(
          prob_over_recal = tryCatch(
            apply_gating_calibration_vector(
              pred = prob_over_model_for_blend,
              stat_type = stat_type,
              preferred_method = {
                pm <- if (exists("GATING_CALIBRATION_PREFERRED_METHOD")) {
                  tolower(trimws(as.character(GATING_CALIBRATION_PREFERRED_METHOD %||% "")))
                } else {
                  ""
                }
                if (nzchar(pm)) pm else NULL
              }
            ),
            error = function(e) prob_over_model_for_blend
          ),
          prob_under_recal = 1 - prob_over_recal
        )
    } else {
      prop_probs <- prop_probs %>%
        mutate(
          prob_over_recal = prob_over_model_for_blend,
          prob_under_recal = prob_under_model_for_blend
        )
    }

    ## [F] Market blend: light smoothing using gating-calibrated model prob
    .stat_offsets <- if (exists("SHRINKAGE_STAT_OFFSET") && is.list(SHRINKAGE_STAT_OFFSET)) {
      SHRINKAGE_STAT_OFFSET
    } else {
      list()
    }
    prop_probs <- prop_probs %>%
      mutate(
        .eff_shrinkage = pmax(0, pmin(1, effective_shrinkage + vapply(
          tolower(trimws(as.character(stat_type))),
          function(s) as.numeric(.stat_offsets[[s]] %||% 0),
          numeric(1), USE.NAMES = FALSE
        ))),
        blended_prob_over  = shrink_probability_toward_market(
          prob_over_recal,
          final_market_prob_over, .eff_shrinkage),
        blended_prob_under = shrink_probability_toward_market(
          prob_under_recal,
          final_market_prob_under, .eff_shrinkage)
      ) %>%
      dplyr::select(-.eff_shrinkage)

    ## [G] Side-bias correction AFTER market blend (full correction reaches final prob)
    prop_probs <- .apply_prop_side_bias_adjustment(
      prop_df = prop_probs,
      player_rates = player_rates,
      profile = prop_side_bias_profile,
      prob_col = "blended_prob_over"
    ) %>%
      mutate(
        blended_prob_under = 1 - blended_prob_over
      )

    ## Update prob_over_recal to reflect final blended + side-bias-corrected value
    prop_probs <- prop_probs %>%
      mutate(
        prob_over_recal = blended_prob_over,
        prob_under_recal = blended_prob_under
      )

    ## [H] Slope recalibration with per-stat mean-shift safety guard (Sprint 24: shared helper)
    prop_probs <- .apply_slope_recal_guarded(prop_probs, stat_col = "stat_type")

    ## Sprint 20: Pending shrinkage removed (redundant with reduced prob-level shrinkage)
    prop_probs <- prop_probs %>%
      mutate(
        research_pending_shrinkage_applied = FALSE,
        research_pending_shrinkage_target = effective_shrinkage
      )

    ## [Sprint 33] Edge clamp: cap model prob so |model - market| <= MAX_PROP_EDGE
    .max_pe <- if (exists("MAX_PROP_EDGE")) MAX_PROP_EDGE else 0.10
    prop_probs <- prop_probs %>%
      mutate(
        prob_over_recal = pmin(pmax(prob_over_recal,
                                    market_prob_over - .max_pe),
                               market_prob_over + .max_pe),
        prob_over_recal = clamp_probability(prob_over_recal),
        prob_under_recal = 1 - prob_over_recal
      )

    ## EV and staking
    .max_ev <- if (exists("MAX_DISPLAY_EV")) MAX_DISPLAY_EV else 0.15
    prop_probs <- prop_probs %>%
      mutate(
        ev_over  = pmin(pmax(expected_value_units(prob_over_recal, over_odds), -.max_ev), .max_ev),
        ev_under = pmin(pmax(expected_value_units(prob_under_recal, under_odds), -.max_ev), .max_ev),
        edge_over_class  = classify_edge_magnitude(ev_over),
        edge_under_class = classify_edge_magnitude(ev_under),
        stake_over  = conservative_kelly_stake(prob_over_recal, over_odds,
                                               KELLY_FRACTION, MAX_EDGE, MAX_STAKE),
        stake_under = conservative_kelly_stake(prob_under_recal, under_odds,
                                               KELLY_FRACTION, MAX_EDGE, MAX_STAKE)
      )

    ## Unit-based staking columns
    u_size <- if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0
    u_val  <- if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 25
    prop_probs <- prop_probs %>%
      mutate(
        stake_units_over  = compute_stake_units(stake_over, u_size),
        stake_usd_over    = compute_stake_usd(stake_units_over, u_val),
        stake_units_under = compute_stake_units(stake_under, u_size),
        stake_usd_under   = compute_stake_usd(stake_units_under, u_val)
      )
  }

  ## EV balance diagnostic: log over/under counts per stat for skew monitoring
  if (nrow(prop_probs) > 0 && "stat_type" %in% names(prop_probs) &&
      exists("log_info", mode = "function")) {
    .ev_diag <- tryCatch({
      prop_probs %>%
        group_by(stat_type) %>%
        summarise(
          n_over  = sum(ev_over > 0, na.rm = TRUE),
          n_under = sum(ev_under > 0, na.rm = TRUE),
          ratio   = ifelse(n_over > 0, round(n_under / n_over, 2), Inf),
          .groups = "drop"
        )
    }, error = function(e) NULL)
    if (!is.null(.ev_diag) && nrow(.ev_diag) > 0) {
      for (.i in seq_len(nrow(.ev_diag))) {
        log_info("EV balance [%s]: +EV over=%d, +EV under=%d, under/over ratio=%.2f",
                 .ev_diag$stat_type[.i], .ev_diag$n_over[.i],
                 .ev_diag$n_under[.i], .ev_diag$ratio[.i])
      }
    }
  }

  ## Sprint 18: Skew diagnostic summary for governance
  .skew_diag <- tryCatch({
    if (nrow(prop_probs) > 0 && all(c("ev_over", "ev_under") %in% names(prop_probs))) {
      .st_col <- if ("stat_type" %in% names(prop_probs)) "stat_type" else "stat"
      .by_stat <- prop_probs %>%
        group_by(.stat = tolower(trimws(.data[[.st_col]]))) %>%
        summarise(
          n = n(),
          n_over_ev = sum(ev_over > 0, na.rm = TRUE),
          n_under_ev = sum(ev_under > 0, na.rm = TRUE),
          mean_prob_over = mean(prob_over_recal, na.rm = TRUE),
          .groups = "drop"
        ) %>%
        mutate(ratio = ifelse(pmin(n_over_ev, n_under_ev) > 0,
                              pmax(n_over_ev, n_under_ev) / pmin(n_over_ev, n_under_ev), Inf))
      list(
        by_stat = .by_stat,
        total_n_over_ev = sum(.by_stat$n_over_ev),
        total_n_under_ev = sum(.by_stat$n_under_ev),
        total_ratio = {
          .to <- sum(.by_stat$n_over_ev); .tu <- sum(.by_stat$n_under_ev)
          if (min(.to, .tu) > 0) max(.to, .tu) / min(.to, .tu) else Inf
        },
        overall_mean_prob_over = mean(prop_probs$prob_over_recal, na.rm = TRUE)
      )
    } else {
      list(by_stat = tibble(), total_n_over_ev = 0L, total_n_under_ev = 0L, total_ratio = NA_real_, overall_mean_prob_over = NA_real_)
    }
  }, error = function(e) list(by_stat = tibble(), total_n_over_ev = 0L, total_n_under_ev = 0L, total_ratio = NA_real_, overall_mean_prob_over = NA_real_))

  log_info("Simulation complete")
  list(summaries = summaries, prop_probs = prop_probs, sim_list = sim_list, skew_diagnostic = .skew_diag)
}

## =============================================================================
## TEAM MARKET SCORING
## =============================================================================

score_team_markets <- function(game_result,
                               game_players,
                               team_markets,
                               home_team,
                               away_team) {
  if (is.null(team_markets) || nrow(team_markets) == 0) return(tibble())
  if (is.null(game_result$sim_list) || length(game_result$sim_list) == 0) return(tibble())

  first_sim <- game_result$sim_list[[1]]
  n_sim <- if (!is.null(dim(first_sim))) nrow(first_sim) else length(first_sim)
  if (is.null(n_sim) || n_sim <= 0) return(tibble())

  home_points <- rep(0, n_sim)
  away_points <- rep(0, n_sim)
  home_team_minutes <- NA_real_
  away_team_minutes <- NA_real_
  home_scale <- 1.0
  away_scale <- 1.0
  team_minutes_norm_applied <- FALSE

  pid_team <- game_players %>% dplyr::select(player_id, team)
  for (i in seq_len(nrow(pid_team))) {
    pid <- pid_team$player_id[i]
    tm <- pid_team$team[i]
    sims <- game_result$sim_list[[pid]]
    if (is.null(sims) || nrow(sims) != n_sim) next
    pts <- as.numeric(sims[, "points"])
    if (identical(tm, home_team)) home_points <- home_points + pts
    if (identical(tm, away_team)) away_points <- away_points + pts
  }

  ## Team-market normalization: player simulations can over-allocate total team minutes
  ## because prop scoring does not enforce a strict 240-minute team budget. Normalize
  ## only the aggregated team-market points so team totals/spreads remain consistent
  ## with a plausible full-game minutes cap while preserving player-level prop outputs.
  if ("projected_minutes" %in% names(game_players)) {
    target_team_minutes <- 240
    mins_tbl <- game_players %>%
      transmute(
        team = as.character(team),
        projected_minutes = suppressWarnings(as.numeric(projected_minutes))
      ) %>%
      filter(!is.na(projected_minutes), is.finite(projected_minutes), projected_minutes > 0) %>%
      group_by(team) %>%
      summarise(team_projected_minutes = sum(projected_minutes, na.rm = TRUE), .groups = "drop")
    home_team_minutes <- suppressWarnings(as.numeric(mins_tbl$team_projected_minutes[match(home_team, mins_tbl$team)]))
    away_team_minutes <- suppressWarnings(as.numeric(mins_tbl$team_projected_minutes[match(away_team, mins_tbl$team)]))
    ## Sprint 20: Symmetric normalization — both upscale and downscale toward 240 min
    home_scale <- if (is.finite(home_team_minutes) && home_team_minutes > 0) target_team_minutes / home_team_minutes else 1.0
    away_scale <- if (is.finite(away_team_minutes) && away_team_minutes > 0) target_team_minutes / away_team_minutes else 1.0
    home_scale <- pmax(pmin(home_scale, 1.20), 0.70)
    away_scale <- pmax(pmin(away_scale, 1.20), 0.70)
    if (abs(home_scale - 1.0) > 0.001 || abs(away_scale - 1.0) > 0.001) {
      team_minutes_norm_applied <- TRUE
      log_info(
        "Team-market points normalized to 240m budget: %s %.1fm x%.3f | %s %.1fm x%.3f",
        home_team, home_team_minutes %||% NA_real_, home_scale,
        away_team, away_team_minutes %||% NA_real_, away_scale
      )
      home_points <- home_points * home_scale
      away_points <- away_points * away_scale
    }
  }

  margin <- home_points - away_points
  total_pts <- home_points + away_points
  home_win_prob <- mean(margin > 0, na.rm = TRUE)
  away_win_prob <- 1 - home_win_prob

  ## Sprint 20: Analytical Normal CDF for stable team market probabilities.
  ## Empirical CDF from aggregated player sims produces extreme model probs
  ## (0.10-0.90) due to compounding player-level errors. Normal CDF using
  ## simulation means + TEAM_TOTAL_SD is the professional standard.
  sim_home_mean <- mean(home_points, na.rm = TRUE)
  sim_away_mean <- mean(away_points, na.rm = TRUE)
  sim_total_mean <- sim_home_mean + sim_away_mean
  sim_margin_mean <- sim_home_mean - sim_away_mean
  team_sd <- if (exists("TEAM_TOTAL_SD") && is.finite(TEAM_TOTAL_SD) && TEAM_TOTAL_SD > 0) TEAM_TOTAL_SD else 12.0
  ## For margin/team-level: SD of difference or single-team ≈ team_sd / sqrt(2)
  margin_sd <- team_sd * sqrt(2)  # SD of (home - away) when both ∼ N(mu, team_sd/√2)

  tm <- team_markets %>%
    mutate(
      odds = suppressWarnings(as.numeric(odds)),
      line = suppressWarnings(as.numeric(line)),
      side = tolower(as.character(side)),
      market_type = tolower(as.character(market_type)),
      implied_prob = odds_to_implied_probability(odds),
      event_id = as.character(event_id),
      game_id = as.character(game_id)
    )

  tm <- tm %>%
    mutate(
      .group_key = case_when(
        market_type == "h2h" ~ paste0("h2h_", event_id),
        market_type == "spreads" ~ paste0("spreads_", event_id, "_", round(abs(line), 4)),
        market_type == "totals" ~ paste0("totals_", event_id, "_", round(line, 4)),
        market_type == "team_totals" ~ paste0("team_totals_", event_id, "_", round(line, 4), "_", gsub("_(over|under)$", "", side)),
        TRUE ~ paste0("other_", event_id, "_", row_number())
      )
    ) %>%
    group_by(.group_key) %>%
    mutate(
      .valid_prob_n = sum(!is.na(implied_prob) & is.finite(implied_prob)),
      .pair_available = .valid_prob_n >= 2L,
      .implied_sum = ifelse(.pair_available, sum(implied_prob, na.rm = TRUE), NA_real_),
      raw_implied_prob = implied_prob,
      no_vig_prob = ifelse(.pair_available & .implied_sum > 0, implied_prob / .implied_sum, implied_prob),
      vig_unknown = !.pair_available,
      final_market_prob = no_vig_prob,
      market_prob = final_market_prob
    ) %>%
    ungroup()

  ## Sprint 20: Analytical Normal CDF (primary) with empirical fallback
  model_prob <- rep(NA_real_, nrow(tm))
  model_prob_empirical <- rep(NA_real_, nrow(tm))
  for (r in seq_len(nrow(tm))) {
    mkt <- tm$market_type[r]
    side <- tm$side[r]
    line <- tm$line[r]

    if (mkt == "h2h") {
      ## H2H: P(home wins) = P(margin > 0) via Normal CDF
      model_prob[r] <- if (side == "home") {
        pnorm(0, mean = sim_margin_mean, sd = margin_sd, lower.tail = FALSE)
      } else if (side == "away") {
        pnorm(0, mean = sim_margin_mean, sd = margin_sd, lower.tail = TRUE)
      } else NA_real_
      model_prob_empirical[r] <- if (side == "home") home_win_prob else away_win_prob
    } else if (mkt == "spreads") {
      ## Spreads: P(team + spread > opponent) via Normal CDF
      if (side == "home") {
        model_prob[r] <- pnorm(0, mean = sim_margin_mean + line, sd = margin_sd, lower.tail = FALSE)
        model_prob_empirical[r] <- mean((home_points + line) > away_points, na.rm = TRUE)
      } else if (side == "away") {
        model_prob[r] <- pnorm(0, mean = -sim_margin_mean + line, sd = margin_sd, lower.tail = FALSE)
        model_prob_empirical[r] <- mean((away_points + line) > home_points, na.rm = TRUE)
      }
    } else if (mkt == "totals") {
      ## Totals: P(total > line) via Normal CDF
      if (grepl("over", side)) {
        model_prob[r] <- pnorm(line, mean = sim_total_mean, sd = team_sd, lower.tail = FALSE)
        model_prob_empirical[r] <- mean(total_pts > line, na.rm = TRUE)
      } else if (grepl("under", side)) {
        model_prob[r] <- pnorm(line, mean = sim_total_mean, sd = team_sd, lower.tail = TRUE)
        model_prob_empirical[r] <- mean(total_pts < line, na.rm = TRUE)
      }
    } else if (mkt == "team_totals") {
      ## Team totals: P(team score > line) via Normal CDF
      team_mean <- if (grepl("home", side) || grepl(tolower(home_team), side)) {
        sim_home_mean
      } else if (grepl("away", side) || grepl(tolower(away_team), side)) {
        sim_away_mean
      } else NA_real_
      team_draws <- if (grepl("home", side) || grepl(tolower(home_team), side)) {
        home_points
      } else if (grepl("away", side) || grepl(tolower(away_team), side)) {
        away_points
      } else {
        rep(NA_real_, n_sim)
      }
      single_team_sd <- team_sd / sqrt(2)
      if (grepl("over", side) && is.finite(team_mean)) {
        model_prob[r] <- pnorm(line, mean = team_mean, sd = single_team_sd, lower.tail = FALSE)
        model_prob_empirical[r] <- mean(team_draws > line, na.rm = TRUE)
      } else if (grepl("under", side) && is.finite(team_mean)) {
        model_prob[r] <- pnorm(line, mean = team_mean, sd = single_team_sd, lower.tail = TRUE)
        model_prob_empirical[r] <- mean(team_draws < line, na.rm = TRUE)
      }
    }
  }

  max_gap_default <- if (exists("TEAM_MODEL_MARKET_MAX_GAP")) {
    suppressWarnings(as.numeric(TEAM_MODEL_MARKET_MAX_GAP))
  } else {
    0.15
  }
  if (!is.finite(max_gap_default) || max_gap_default <= 0 || max_gap_default >= 1) {
    max_gap_default <- 0.15
  }
  shrink_default <- if (exists("SHRINKAGE_TEAM_MARKETS")) {
    suppressWarnings(as.numeric(SHRINKAGE_TEAM_MARKETS))
  } else {
    0.92
  }
  if (!is.finite(shrink_default) || shrink_default < 0 || shrink_default > 1) {
    shrink_default <- 0.92
  }

  market_type_key <- tolower(as.character(tm$market_type))
  gap_map <- if (exists("TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE")) TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE else numeric(0)
  shrink_map <- if (exists("SHRINKAGE_TEAM_MARKETS_BY_TYPE")) SHRINKAGE_TEAM_MARKETS_BY_TYPE else numeric(0)
  gap_lookup <- rep(max_gap_default, length(market_type_key))
  shrink_lookup <- rep(shrink_default, length(market_type_key))
  if (length(gap_map) > 0) {
    gm <- suppressWarnings(as.numeric(gap_map))
    names(gm) <- tolower(trimws(names(gap_map)))
    ok_names <- !is.na(names(gm)) & nzchar(names(gm))
    gm <- gm[ok_names]
    gm <- gm[is.finite(gm) & gm > 0 & gm < 1]
    idx <- match(market_type_key, names(gm))
    hit <- !is.na(idx)
    if (any(hit)) gap_lookup[hit] <- gm[idx[hit]]
  }
  if (length(shrink_map) > 0) {
    sm <- suppressWarnings(as.numeric(shrink_map))
    names(sm) <- tolower(trimws(names(shrink_map)))
    ok_names <- !is.na(names(sm)) & nzchar(names(sm))
    sm <- sm[ok_names]
    sm <- sm[is.finite(sm) & sm >= 0 & sm <= 1]
    idx <- match(market_type_key, names(sm))
    hit <- !is.na(idx)
    if (any(hit)) shrink_lookup[hit] <- sm[idx[hit]]
  }

  ## [Sprint 33] EV clamp for team markets
  .max_ev <- if (exists("MAX_DISPLAY_EV")) MAX_DISPLAY_EV else 0.15

  out <- tm %>%
    mutate(
      raw_model_prob = clamp_probability(model_prob),
      model_prob = raw_model_prob,
      model_prob = ifelse(!is.na(market_prob), {
        pmin(
          pmax(model_prob, pmax(PROB_EPSILON, market_prob - gap_lookup)),
          pmin(1 - PROB_EPSILON, market_prob + gap_lookup)
        )
      }, model_prob),
      model_prob = ifelse(is.na(odds) | is.na(market_prob), NA_real_, model_prob),
      blended_prob = shrink_probability_toward_market(
        model_prob, market_prob, shrink_lookup
      ),
      team_market_max_gap_applied = suppressWarnings(as.numeric(gap_lookup)),
      team_market_shrinkage_applied = suppressWarnings(as.numeric(shrink_lookup)),
      ev = pmin(pmax(expected_value_units(blended_prob, odds), -.max_ev), .max_ev),
      edge = blended_prob - market_prob,
      stake = conservative_kelly_stake(blended_prob, odds, KELLY_FRACTION, MAX_EDGE, MAX_STAKE),
      stake_units = compute_stake_units(stake, if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0),
      stake_usd = compute_stake_usd(stake_units, if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 25),
      team_minutes_norm_applied = as.logical(team_minutes_norm_applied),
      home_team_projected_minutes = suppressWarnings(as.numeric(home_team_minutes)),
      away_team_projected_minutes = suppressWarnings(as.numeric(away_team_minutes)),
      home_team_points_scale = suppressWarnings(as.numeric(home_scale)),
      away_team_points_scale = suppressWarnings(as.numeric(away_scale)),
      is_stale = if ("last_update_utc" %in% names(tm)) {
        ages <- as.numeric(difftime(Sys.time(), .parse_utc_time(last_update_utc), units = "mins"))
        is.na(ages) | ages > (if (exists("ODDS_STALENESS_TTL_MINUTES")) ODDS_STALENESS_TTL_MINUTES else 120)
      } else FALSE
    ) %>%
    dplyr::select(
      event_id, game_id, home_team, away_team,
      market_type, side, line, odds,
      raw_implied_prob, no_vig_prob, final_market_prob, vig_unknown,
      market_prob, raw_model_prob, model_prob, blended_prob,
      team_market_max_gap_applied, team_market_shrinkage_applied,
      ev, edge, stake, stake_units, stake_usd,
      team_minutes_norm_applied, home_team_projected_minutes, away_team_projected_minutes,
      home_team_points_scale, away_team_points_scale,
      bookmaker, last_update_utc, source, is_stale
    )

  out
}

## =============================================================================
## LIVE IN-GAME SIMULATION
## =============================================================================

## .parse_clock_seconds() defined in R/prop_odds_api.R (shared utility)

live_seconds_remaining <- function(period = NA_integer_,
                                   clock = NA_character_,
                                   seconds_remaining = NA_real_,
                                   reg_period_seconds = 12 * 60,
                                   overtime_seconds = 5 * 60,
                                   regulation_periods = 4L) {
  total_reg <- as.numeric(reg_period_seconds * regulation_periods)
  if (!is.na(seconds_remaining)) {
    sec <- as.numeric(seconds_remaining)
    if (!is.finite(sec) || sec < 0) stop("live_seconds_remaining: seconds_remaining must be non-negative")
    return(sec)
  }

  p <- suppressWarnings(as.integer(period))
  if (is.na(p) || p < 1L) p <- 1L
  clock_sec <- .parse_clock_seconds(clock)
  if (is.na(clock_sec) || !is.finite(clock_sec)) clock_sec <- reg_period_seconds
  if (clock_sec < 0) stop("live_seconds_remaining: parsed clock seconds is negative")

  if (p <= regulation_periods) {
    remaining_future_periods <- regulation_periods - p
    sec <- remaining_future_periods * reg_period_seconds + clock_sec
  } else {
    ot_done <- p - regulation_periods - 1L
    sec <- ot_done * overtime_seconds + clock_sec
  }
  as.numeric(pmax(sec, 0))
}

.format_live_clock_state <- function(period, seconds_remaining) {
  p <- suppressWarnings(as.integer(period))
  sec <- suppressWarnings(as.numeric(seconds_remaining))
  n <- max(length(p), length(sec), 1L)
  if (length(p) == 0L) p <- rep(NA_integer_, n) else if (length(p) != n) p <- rep_len(p, n)
  if (length(sec) == 0L) sec <- rep(NA_real_, n) else if (length(sec) != n) sec <- rep_len(sec, n)
  vapply(seq_len(n), function(i) {
    p_i <- p[[i]]
    sec_i <- sec[[i]]
    p_txt <- if (is.na(p_i) || p_i < 1L) "?" else as.character(p_i)
    if (!is.finite(sec_i)) return(sprintf("P%s | --:--", p_txt))
    sec_int <- as.integer(round(pmax(sec_i, 0)))
    mm <- sec_int %/% 60L
    ss <- sec_int %% 60L
    sprintf("P%s | %02d:%02d", p_txt, mm, ss)
  }, character(1))
}

.normalize_live_player_state <- function(player_state, player_rates, elapsed_fraction) {
  if (is.null(player_state) || nrow(player_state) == 0) {
    return(player_rates %>%
             transmute(
               player_id = as.character(player_id),
               player_name = as.character(player_name),
               current_points = 0,
               current_rebounds = 0,
               current_assists = 0,
               minutes_played = pmax(projected_minutes * elapsed_fraction, 0),
               status = "active"
             ))
  }

  .safe_max_num <- function(x) {
    v <- suppressWarnings(as.numeric(x))
    if (!any(is.finite(v))) return(NA_real_)
    max(v[is.finite(v)], na.rm = TRUE)
  }
  .first_non_empty_chr <- function(x) {
    v <- trimws(as.character(x %||% NA_character_))
    v <- v[!is.na(v) & nzchar(v)]
    if (length(v) == 0L) NA_character_ else v[[1]]
  }
  .last_non_empty_chr <- function(x) {
    v <- trimws(as.character(x %||% NA_character_))
    v <- v[!is.na(v) & nzchar(v)]
    if (length(v) == 0L) NA_character_ else v[[length(v)]]
  }

  ps <- player_state %>%
    mutate(
      player_id = as.character(player_id %||% NA_character_),
      player_name = as.character(player_name %||% NA_character_),
      current_points = suppressWarnings(as.numeric(current_points %||% points %||% pts %||% 0)),
      current_rebounds = suppressWarnings(as.numeric(current_rebounds %||% rebounds %||% reb %||% 0)),
      current_assists = suppressWarnings(as.numeric(current_assists %||% assists %||% ast %||% 0)),
      minutes_played = suppressWarnings(as.numeric(minutes_played %||% minutes %||% min %||% 0)),
      status = tolower(as.character(status %||% "active"))
    ) %>%
    mutate(
      player_id = trimws(player_id),
      player_id = ifelse(!nzchar(player_id), NA_character_, player_id),
      player_name = trimws(player_name),
      .name_norm = .normalize_name(player_name),
      .name_norm = ifelse(!is.na(.name_norm) & nzchar(.name_norm), .name_norm, NA_character_),
      .entity_key = case_when(
        !is.na(player_id) ~ paste0("id:", player_id),
        !is.na(.name_norm) ~ paste0("name:", .name_norm),
        TRUE ~ NA_character_
      )
    ) %>%
    filter(!is.na(.entity_key)) %>%
    group_by(.entity_key) %>%
    summarise(
      player_id = .first_non_empty_chr(player_id),
      player_name = .first_non_empty_chr(player_name),
      .name_norm = .first_non_empty_chr(.name_norm),
      current_points = .safe_max_num(current_points),
      current_rebounds = .safe_max_num(current_rebounds),
      current_assists = .safe_max_num(current_assists),
      minutes_played = .safe_max_num(minutes_played),
      status = .last_non_empty_chr(status),
      .groups = "drop"
    ) %>%
    mutate(
      status = dplyr::coalesce(status, "active")
    )

  if (nrow(ps) == 0) {
    return(player_rates %>%
             transmute(
               player_id = as.character(player_id),
               player_name = as.character(player_name),
               current_points = 0,
               current_rebounds = 0,
               current_assists = 0,
               minutes_played = pmax(projected_minutes * elapsed_fraction, 0),
               status = "active"
             ))
  }

  # Join by id first, then by normalized name fallback.
  id_join <- player_rates %>%
    mutate(player_id = as.character(player_id)) %>%
    left_join(ps %>% dplyr::select(player_id, current_points, current_rebounds, current_assists, minutes_played, status),
              by = "player_id")

  missing_idx <- which(is.na(id_join$current_points) & !is.na(id_join$player_name))
  if (length(missing_idx) > 0) {
    ps_name <- ps %>%
      mutate(.name_norm = .normalize_name(player_name)) %>%
      distinct(.name_norm, .keep_all = TRUE)
    id_join <- id_join %>%
      mutate(.name_norm = .normalize_name(player_name)) %>%
      left_join(
        ps_name %>% dplyr::select(.name_norm, cp2 = current_points, cr2 = current_rebounds, ca2 = current_assists, mp2 = minutes_played, st2 = status),
        by = ".name_norm"
      ) %>%
      mutate(
        current_points = coalesce(current_points, cp2),
        current_rebounds = coalesce(current_rebounds, cr2),
        current_assists = coalesce(current_assists, ca2),
        minutes_played = coalesce(minutes_played, mp2),
        status = coalesce(status, st2, "active")
      ) %>%
      dplyr::select(-.name_norm, -cp2, -cr2, -ca2, -mp2, -st2)
  }

  id_join %>%
    transmute(
      player_id = as.character(player_id),
      player_name = as.character(player_name),
      current_points = coalesce(current_points, 0),
      current_rebounds = coalesce(current_rebounds, 0),
      current_assists = coalesce(current_assists, 0),
      minutes_played = pmax(coalesce(minutes_played, projected_minutes * elapsed_fraction), 0),
      status = coalesce(status, "active")
    )
}

.live_in_game_enabled <- function(live_mode = FALSE) {
  if (isTRUE(live_mode)) return(TRUE)
  if (exists("LIVE_IN_GAME_ENABLE_STANDARD_RUNS")) return(isTRUE(LIVE_IN_GAME_ENABLE_STANDARD_RUNS))
  FALSE
}

.overlay_event_rows_by_id <- function(base_df, refresh_df, event_ids) {
  base_df <- base_df %||% tibble()
  refresh_df <- refresh_df %||% tibble()
  event_ids <- unique(as.character(event_ids %||% character()))
  event_ids <- event_ids[nzchar(event_ids)]
  if (length(event_ids) == 0L || nrow(refresh_df) == 0L) return(base_df)

  has_event_col <- "event_id" %in% names(base_df)
  has_game_col <- "game_id" %in% names(base_df)
  if (nrow(base_df) == 0L || (!has_event_col && !has_game_col)) {
    return(bind_rows(base_df, refresh_df))
  }

  keep_mask <- rep(TRUE, nrow(base_df))
  if (has_event_col) keep_mask <- keep_mask & !(as.character(base_df$event_id) %in% event_ids)
  if (has_game_col) keep_mask <- keep_mask & !(as.character(base_df$game_id) %in% event_ids)
  bind_rows(base_df[keep_mask, , drop = FALSE], refresh_df)
}

.refresh_live_event_prop_lines_late <- function(prop_lines,
                                                schedule,
                                                schedule_date_used,
                                                force_refresh = FALSE,
                                                live_mode = FALSE) {
  out <- list(
    prop_lines = prop_lines %||% tibble(),
    attempted = FALSE,
    refreshed_rows = 0L,
    live_event_ids = character(),
    message = "Late live prop refresh not attempted."
  )
  if (!.live_in_game_enabled(live_mode = live_mode)) {
    out$message <- "Live in-game simulation disabled."
    return(out)
  }
  if (!exists("LIVE_IN_GAME_REFRESH_PROPS_LATE") || !isTRUE(LIVE_IN_GAME_REFRESH_PROPS_LATE)) {
    out$message <- "LIVE_IN_GAME_REFRESH_PROPS_LATE=FALSE"
    return(out)
  }
  sched <- suppressWarnings(as_tibble(schedule %||% tibble()))
  if (nrow(sched) == 0L || !"is_live" %in% names(sched)) {
    out$message <- "No schedule rows with live status available."
    return(out)
  }
  live_mask <- suppressWarnings(as.logical(sched$is_live))
  live_mask[is.na(live_mask)] <- FALSE
  live_ids <- unique(as.character(sched$game_id[live_mask]))
  live_ids <- live_ids[nzchar(live_ids)]
  if (length(live_ids) == 0L) {
    out$message <- "No in-progress games on current slate."
    return(out)
  }
  out$attempted <- TRUE
  out$live_event_ids <- live_ids
  if (!exists("safe_load_lines", mode = "function")) {
    out$message <- "safe_load_lines unavailable."
    return(out)
  }

  refreshed <- tryCatch(
    safe_load_lines(
      date = as.Date(schedule_date_used),
      force_refresh = TRUE,
      event_ids = live_ids,
      allow_empty = TRUE,
      live_mode = TRUE,
      schedule = sched
    ),
    error = function(e) {
      log_warn("Late live prop refresh failed: %s", conditionMessage(e))
      tibble()
    }
  )
  if (is.null(refreshed)) refreshed <- tibble()
  out$refreshed_rows <- as.integer(nrow(refreshed))

  if (nrow(refreshed) == 0L) {
    out$message <- sprintf("Late live prop refresh returned 0 rows for %d live event(s).", length(live_ids))
    return(out)
  }

  .norm_live_team <- function(x) {
    vals <- as.character(x %||% NA_character_)
    vals[!nzchar(trimws(vals))] <- NA_character_
    if (exists("nba_team_to_abbrev", mode = "function")) {
      vals <- vapply(vals, function(v) {
        if (is.na(v) || !nzchar(trimws(v))) return(NA_character_)
        raw <- trimws(as.character(v))
        out_abbr <- tryCatch(as.character(nba_team_to_abbrev(raw)), error = function(e) NA_character_)
        if (length(out_abbr) == 0 || is.na(out_abbr) || !nzchar(trimws(out_abbr))) out_abbr <- raw
        toupper(trimws(as.character(out_abbr)))
      }, character(1))
    } else {
      vals <- toupper(trimws(vals))
    }
    vals[!nzchar(vals)] <- NA_character_
    vals
  }
  .team_key_dir <- function(home, away) {
    h <- .norm_live_team(home)
    a <- .norm_live_team(away)
    ifelse(is.na(h) | is.na(a), NA_character_, paste0(h, "|", a))
  }

  matched_refresh <- refreshed
  has_event_col <- "event_id" %in% names(matched_refresh)
  has_game_col <- "game_id" %in% names(matched_refresh)
  if (has_event_col || has_game_col) {
    keep <- rep(FALSE, nrow(matched_refresh))
    if (has_event_col) keep <- keep | (as.character(matched_refresh$event_id) %in% live_ids)
    if (has_game_col) keep <- keep | (as.character(matched_refresh$game_id) %in% live_ids)
    matched_refresh <- matched_refresh[keep, , drop = FALSE]
  } else {
    matched_refresh <- tibble()
  }

  if (nrow(matched_refresh) == 0L &&
      all(c("home_team", "away_team") %in% names(refreshed)) &&
      all(c("home_team", "away_team", "game_id") %in% names(sched))) {
    live_sched <- sched[live_mask, , drop = FALSE] %>%
      mutate(
        .sched_gid = as.character(game_id),
        .team_key_dir = .team_key_dir(home_team, away_team)
      ) %>%
      filter(!is.na(.team_key_dir), nzchar(.sched_gid)) %>%
      distinct(.team_key_dir, .sched_gid, .keep_all = TRUE)

    if (nrow(live_sched) > 0) {
      matched_refresh <- as_tibble(refreshed) %>%
        mutate(
          .team_key_dir = .team_key_dir(home_team, away_team)
        ) %>%
        left_join(live_sched %>% dplyr::select(.team_key_dir, .sched_gid), by = ".team_key_dir") %>%
        filter(!is.na(.sched_gid)) %>%
        mutate(
          source_event_id = if ("event_id" %in% names(.)) as.character(event_id) else NA_character_,
          source_game_id = if ("game_id" %in% names(.)) as.character(game_id) else NA_character_,
          event_id = .sched_gid,
          game_id = .sched_gid
        ) %>%
        dplyr::select(-.team_key_dir, -.sched_gid)
    }
  }

  if (nrow(matched_refresh) == 0L) {
    out$message <- sprintf(
      "Late live prop refresh returned %d row(s) but none aligned to live event IDs or schedule team keys; overlay skipped to avoid duplication.",
      nrow(refreshed)
    )
    return(out)
  }

  .overlay_with_team_key_fallback <- function(base_df, refresh_df, event_ids) {
    base_df <- as_tibble(base_df %||% tibble())
    refresh_df <- as_tibble(refresh_df %||% tibble())
    if (nrow(refresh_df) == 0L) return(base_df)
    out_df <- .overlay_event_rows_by_id(base_df, refresh_df, event_ids = event_ids)
    if (nrow(out_df) <= nrow(base_df)) return(out_df)
    if (!all(c("home_team", "away_team") %in% names(base_df)) || !all(c("home_team", "away_team") %in% names(refresh_df))) {
      return(out_df)
    }
    refresh_keys <- unique(.team_key_dir(refresh_df$home_team, refresh_df$away_team))
    refresh_keys <- refresh_keys[!is.na(refresh_keys) & nzchar(refresh_keys)]
    if (length(refresh_keys) == 0L) return(out_df)
    base_keys <- .team_key_dir(base_df$home_team, base_df$away_team)
    keep_mask <- !(base_keys %in% refresh_keys)
    bind_rows(base_df[keep_mask %in% TRUE | is.na(keep_mask), , drop = FALSE], refresh_df)
  }
  out$prop_lines <- .overlay_with_team_key_fallback(prop_lines, matched_refresh, event_ids = live_ids)
  out$message <- sprintf(
    "Late live prop refresh replaced rows for %d live event(s); refreshed_rows=%d (matched=%d)",
    length(live_ids), nrow(refreshed), nrow(matched_refresh)
  )
  out
}

.refresh_active_slate_prop_lines_late <- function(prop_lines,
                                                  schedule,
                                                  schedule_date_used,
                                                  active_event_ids = NULL,
                                                  force_refresh = FALSE,
                                                  live_mode = FALSE) {
  out <- list(
    prop_lines = prop_lines %||% tibble(),
    attempted = FALSE,
    refreshed_rows = 0L,
    event_ids = character(),
    message = "Late active-slate prop refresh not attempted."
  )
  if (!exists("ACTIVE_SLATE_REFRESH_PROPS_LATE") || !isTRUE(ACTIVE_SLATE_REFRESH_PROPS_LATE)) {
    out$message <- "ACTIVE_SLATE_REFRESH_PROPS_LATE=FALSE"
    return(out)
  }
  if (!exists("safe_load_lines", mode = "function")) {
    out$message <- "safe_load_lines unavailable."
    return(out)
  }
  sched <- suppressWarnings(as_tibble(schedule %||% tibble()))
  if (nrow(sched) == 0L) {
    out$message <- "No schedule rows available."
    return(out)
  }
  ids <- unique(as.character(active_event_ids %||% sched$game_id %||% character()))
  ids <- ids[nzchar(ids)]
  if (length(ids) == 0L) {
    out$message <- "No active event IDs available."
    return(out)
  }
  out$attempted <- TRUE
  out$event_ids <- ids

  refreshed <- tryCatch(
    safe_load_lines(
      date = as.Date(schedule_date_used),
      force_refresh = TRUE,
      event_ids = ids,
      allow_empty = TRUE,
      live_mode = isTRUE(live_mode),
      schedule = sched
    ),
    error = function(e) {
      log_warn("Late active-slate prop refresh failed: %s", conditionMessage(e))
      tibble()
    }
  )
  if (is.null(refreshed)) refreshed <- tibble()
  out$refreshed_rows <- as.integer(nrow(refreshed))
  if (nrow(refreshed) == 0L) {
    out$message <- sprintf("Late active-slate prop refresh returned 0 rows for %d event(s).", length(ids))
    return(out)
  }

  .team_key_dir <- function(home, away) {
    h <- .norm_team_vector(home)
    a <- .norm_team_vector(away)
    ifelse(is.na(h) | is.na(a), NA_character_, paste0(h, "|", a))
  }

  matched_refresh <- refreshed
  has_event_col <- "event_id" %in% names(matched_refresh)
  has_game_col <- "game_id" %in% names(matched_refresh)
  if (has_event_col || has_game_col) {
    keep <- rep(FALSE, nrow(matched_refresh))
    if (has_event_col) keep <- keep | (as.character(matched_refresh$event_id) %in% ids)
    if (has_game_col) keep <- keep | (as.character(matched_refresh$game_id) %in% ids)
    matched_refresh <- matched_refresh[keep, , drop = FALSE]
  } else {
    matched_refresh <- tibble()
  }

  if (nrow(matched_refresh) == 0L &&
      all(c("home_team", "away_team") %in% names(refreshed)) &&
      all(c("home_team", "away_team", "game_id") %in% names(sched))) {
    sched_keys <- sched %>%
      mutate(
        .sched_gid = as.character(game_id),
        .team_key_dir = .team_key_dir(home_team, away_team)
      ) %>%
      filter(!is.na(.team_key_dir), nzchar(.sched_gid)) %>%
      distinct(.team_key_dir, .sched_gid, .keep_all = TRUE)
    if (nrow(sched_keys) > 0) {
      matched_refresh <- as_tibble(refreshed) %>%
        mutate(.team_key_dir = .team_key_dir(home_team, away_team)) %>%
        left_join(sched_keys %>% dplyr::select(.team_key_dir, .sched_gid), by = ".team_key_dir") %>%
        filter(!is.na(.sched_gid)) %>%
        mutate(
          source_event_id = if ("event_id" %in% names(.)) as.character(event_id) else NA_character_,
          source_game_id = if ("game_id" %in% names(.)) as.character(game_id) else NA_character_,
          event_id = .sched_gid,
          game_id = .sched_gid
        ) %>%
        dplyr::select(-.team_key_dir, -.sched_gid)
    }
  }

  if (nrow(matched_refresh) == 0L) {
    out$message <- sprintf(
      "Late active-slate prop refresh returned %d row(s) but none aligned to active event IDs or schedule team keys; overlay skipped to avoid duplication.",
      nrow(refreshed)
    )
    return(out)
  }

  .overlay_with_team_key_fallback <- function(base_df, refresh_df, event_ids) {
    base_df <- as_tibble(base_df %||% tibble())
    refresh_df <- as_tibble(refresh_df %||% tibble())
    if (nrow(refresh_df) == 0L) return(base_df)
    out_df <- .overlay_event_rows_by_id(base_df, refresh_df, event_ids = event_ids)
    if (nrow(out_df) <= nrow(base_df)) return(out_df)
    if (!all(c("home_team", "away_team") %in% names(base_df)) || !all(c("home_team", "away_team") %in% names(refresh_df))) {
      return(out_df)
    }
    refresh_keys <- unique(.team_key_dir(refresh_df$home_team, refresh_df$away_team))
    refresh_keys <- refresh_keys[!is.na(refresh_keys) & nzchar(refresh_keys)]
    if (length(refresh_keys) == 0L) return(out_df)
    base_keys <- .team_key_dir(base_df$home_team, base_df$away_team)
    keep_mask <- !(base_keys %in% refresh_keys)
    bind_rows(base_df[keep_mask %in% TRUE | is.na(keep_mask), , drop = FALSE], refresh_df)
  }
  out$prop_lines <- .overlay_with_team_key_fallback(prop_lines, matched_refresh, event_ids = ids)
  out$message <- sprintf(
    "Late active-slate prop refresh replaced rows for %d event(s); refreshed_rows=%d (matched=%d)",
    length(ids), nrow(refreshed), nrow(matched_refresh)
  )
  out
}

simulate_live_game_state <- function(player_rates,
                                     home_team,
                                     away_team,
                                     game_state,
                                     prop_lines = NULL,
                                     team_markets = NULL,
                                     player_state = NULL,
                                     corr_matrix = diag(3),
                                     n_sim = SIMULATION_COUNT,
                                     prop_side_bias_profile = NULL) {
  if (is.null(player_rates) || nrow(player_rates) == 0) {
    return(list(live_prop_probs = tibble(), live_team_market_probs = tibble(), live_player_summary = tibble(), sim_list = list()))
  }

  gs <- as_tibble(game_state)
  if (nrow(gs) == 0) stop("simulate_live_game_state: game_state must have at least one row")

  ## Live path: apply market-informed mu shrinkage (Sprint 18 parity with pregame)
  if (!is.null(prop_lines) && nrow(prop_lines) > 0 &&
      exists("MU_MARKET_SHRINKAGE") && is.numeric(MU_MARKET_SHRINKAGE) && MU_MARKET_SHRINKAGE > 0) {
    .mu_shrink_by_stat <- if (exists("MU_MARKET_SHRINKAGE_BY_STAT") && is.list(MU_MARKET_SHRINKAGE_BY_STAT)) {
      MU_MARKET_SHRINKAGE_BY_STAT
    } else {
      list()
    }
    .mu_min_n <- as.integer(get0("MU_MARKET_SHRINKAGE_MIN_N_GAMES") %||% 10L)
    .mu_lines <- prop_lines %>%
      mutate(player_id = as.character(player_id),
             stat = tolower(as.character(stat %||% stat_type))) %>%
      filter(stat %in% c("points", "rebounds", "assists")) %>%
      group_by(player_id, stat) %>%
      summarise(market_line = median(line, na.rm = TRUE), .groups = "drop")
    for (.mi in seq_len(nrow(player_rates))) {
      .pid <- player_rates$player_id[.mi]
      .ng_raw <- if ("n_games" %in% names(player_rates)) player_rates$n_games[.mi] else NA_integer_
      .ng <- if (is.null(.ng_raw) || length(.ng_raw) == 0 || !is.finite(suppressWarnings(as.numeric(.ng_raw)))) NA_integer_ else suppressWarnings(as.integer(.ng_raw))
      if (is.na(.ng) || .ng < .mu_min_n) next
      for (.stat_info in list(
        list(stat = "points", mu_col = "mu_pts"),
        list(stat = "rebounds", mu_col = "mu_reb"),
        list(stat = "assists", mu_col = "mu_ast")
      )) {
        .ml_row <- .mu_lines %>% filter(player_id == .pid, stat == .stat_info$stat)
        if (nrow(.ml_row) == 0 || is.na(.ml_row$market_line[1]) || .ml_row$market_line[1] <= 0) next
        .mu_shrink_val <- as.numeric(.mu_shrink_by_stat[[.stat_info$stat]] %||% MU_MARKET_SHRINKAGE)
        .mu_model <- player_rates[[.stat_info$mu_col]][.mi]
        if (!is.finite(.mu_model) || .mu_model <= 0) next
        player_rates[[.stat_info$mu_col]][.mi] <- (1 - .mu_shrink_val) * .mu_model + .mu_shrink_val * .ml_row$market_line[1]
      }
    }
  }

  period <- suppressWarnings(as.integer(gs$period %||% gs$quarter %||% 1L))
  sec_rem <- live_seconds_remaining(
    period = period,
    clock = gs$clock_display %||% gs$clock %||% NA_character_,
    seconds_remaining = suppressWarnings(as.numeric(gs$seconds_remaining %||% NA_real_))
  )
  sec_total <- 48 * 60
  sec_rem <- pmax(pmin(sec_rem, sec_total), 0)
  rem_frac <- sec_rem / sec_total
  elapsed_frac <- pmax(1 - rem_frac, 0)

  home_score <- suppressWarnings(as.numeric(gs$home_score %||% 0))
  away_score <- suppressWarnings(as.numeric(gs$away_score %||% 0))
  score_diff <- home_score - away_score

  home_team_norm <- .norm_team_vector(home_team)
  away_team_norm <- .norm_team_vector(away_team)
  home_team_norm <- if (length(home_team_norm) > 0) home_team_norm[[1]] else NA_character_
  away_team_norm <- if (length(away_team_norm) > 0) away_team_norm[[1]] else NA_character_

  elapsed_minutes <- pmax(elapsed_frac * 48, 1)
  observed_combined_ppm <- (home_score + away_score) / elapsed_minutes
  base_ppm <- if (exists("LIVE_BASE_PPM")) LIVE_BASE_PPM else (230 / 48)
  pace_obs_weight <- pmax(pmin((elapsed_minutes - 6) / 30, 1), 0)
  anchored_combined_ppm <- base_ppm + pace_obs_weight * (observed_combined_ppm - base_ppm)
  .bo_start <- if (exists("LIVE_BLOWOUT_START_MARGIN")) LIVE_BLOWOUT_START_MARGIN else 10
  .bo_full  <- if (exists("LIVE_BLOWOUT_FULL_MARGIN"))  LIVE_BLOWOUT_FULL_MARGIN  else 20
  .bo_damp  <- if (exists("LIVE_BLOWOUT_DAMP_FACTOR"))  LIVE_BLOWOUT_DAMP_FACTOR  else 0.08
  blowout_pressure <- pmin(pmax((abs(score_diff) - .bo_start) / .bo_full, 0), 1)
  blowout_damp <- 1 - (.bo_damp * blowout_pressure * pmax(rem_frac, 0))
  combined_ppm <- anchored_combined_ppm * blowout_damp
  pace_factor <- pmax(pmin(combined_ppm / base_ppm, 1.12), 0.88)

  .cs_base    <- if (exists("LIVE_CONTEXT_SHIFT_BASE"))        LIVE_CONTEXT_SHIFT_BASE        else 0.02
  .cs_scale   <- if (exists("LIVE_CONTEXT_SHIFT_SCALE"))       LIVE_CONTEXT_SHIFT_SCALE       else 0.03
  .cs_mcap    <- if (exists("LIVE_CONTEXT_SHIFT_MARGIN_CAP"))  LIVE_CONTEXT_SHIFT_MARGIN_CAP  else 18
  .cs_ecap    <- if (exists("LIVE_CONTEXT_SHIFT_ELAPSED_CAP")) LIVE_CONTEXT_SHIFT_ELAPSED_CAP else 0.75
  context_shift <- .cs_base + (.cs_scale * pmin(abs(score_diff) / .cs_mcap, 1) * pmin(elapsed_frac / .cs_ecap, 1))
  home_context <- if (score_diff < 0) (1 + context_shift) else if (score_diff > 0) (1 - context_shift) else 1.00
  away_context <- if (score_diff > 0) (1 + context_shift) else if (score_diff < 0) (1 - context_shift) else 1.00

  foul_home <- suppressWarnings(as.numeric(gs$team_fouls_home %||% NA_real_))
  foul_away <- suppressWarnings(as.numeric(gs$team_fouls_away %||% NA_real_))
  .fa_thresh <- if (exists("LIVE_FOUL_ADJ_THRESHOLD")) LIVE_FOUL_ADJ_THRESHOLD else 4
  .fa_per    <- if (exists("LIVE_FOUL_ADJ_PER_FOUL"))  LIVE_FOUL_ADJ_PER_FOUL  else 0.01
  .fa_max    <- if (exists("LIVE_FOUL_ADJ_MAX"))        LIVE_FOUL_ADJ_MAX        else 0.06
  foul_adj_home <- if (!is.na(foul_away) && period >= 4) 1 + pmin(pmax(foul_away - .fa_thresh, 0) * .fa_per, .fa_max) else 1
  foul_adj_away <- if (!is.na(foul_home) && period >= 4) 1 + pmin(pmax(foul_home - .fa_thresh, 0) * .fa_per, .fa_max) else 1

  player_state_available <- !is.null(player_state) && nrow(as_tibble(player_state)) > 0
  player_state_rows <- if (isTRUE(player_state_available)) nrow(as_tibble(player_state)) else 0L
  live_prop_blocker_reason <- if (!isTRUE(player_state_available) && !is.null(prop_lines) && nrow(as_tibble(prop_lines)) > 0) {
    "live_player_boxscore_unavailable"
  } else {
    NA_character_
  }

  player_live <- .normalize_live_player_state(player_state, player_rates, elapsed_fraction = elapsed_frac)
  player_state_rows_unique <- as.integer(nrow(player_live))
  work <- player_rates %>%
    left_join(player_live, by = c("player_id", "player_name")) %>%
    mutate(
      team = as.character(team),
      team_norm = .norm_team_vector(team),
      has_live_boxscore = !is.na(current_points) | !is.na(current_rebounds) | !is.na(current_assists) | !is.na(minutes_played),
      current_points = pmax(coalesce(current_points, 0), 0),
      current_rebounds = pmax(coalesce(current_rebounds, 0), 0),
      current_assists = pmax(coalesce(current_assists, 0), 0),
      minutes_played = pmax(coalesce(minutes_played, projected_minutes * elapsed_frac), 0),
      status = tolower(coalesce(status, "active")),
      pre_rate_pts = ifelse(projected_minutes > 0, mu_pts / projected_minutes, 0),
      pre_rate_reb = ifelse(projected_minutes > 0, mu_reb / projected_minutes, 0),
      pre_rate_ast = ifelse(projected_minutes > 0, mu_ast / projected_minutes, 0),
      obs_rate_pts = ifelse(minutes_played > 0, current_points / minutes_played, pre_rate_pts),
      obs_rate_reb = ifelse(minutes_played > 0, current_rebounds / minutes_played, pre_rate_reb),
      obs_rate_ast = ifelse(minutes_played > 0, current_assists / minutes_played, pre_rate_ast),
      obs_weight = pmin(0.75, minutes_played / (minutes_played + (if (exists("LIVE_OBS_WEIGHT_SCALING")) LIVE_OBS_WEIGHT_SCALING else 16))),
      rem_minutes = pmax(projected_minutes - minutes_played, 0),
      pre_mu_rem_pts = pmax(mu_pts * rem_frac, 0),
      pre_mu_rem_reb = pmax(mu_reb * rem_frac, 0),
      pre_mu_rem_ast = pmax(mu_ast * rem_frac, 0),
      obs_mu_rem_pts = pmax(obs_rate_pts * rem_minutes, 0),
      obs_mu_rem_reb = pmax(obs_rate_reb * rem_minutes, 0),
      obs_mu_rem_ast = pmax(obs_rate_ast * rem_minutes, 0),
      mu_rem_pts = (1 - obs_weight) * pre_mu_rem_pts + obs_weight * obs_mu_rem_pts,
      mu_rem_reb = (1 - obs_weight) * pre_mu_rem_reb + obs_weight * obs_mu_rem_reb,
      mu_rem_ast = (1 - obs_weight) * pre_mu_rem_ast + obs_weight * obs_mu_rem_ast,
      team_adj = case_when(
        !is.na(team_norm) & !is.na(home_team_norm) & team_norm == home_team_norm ~ home_context * foul_adj_home,
        !is.na(team_norm) & !is.na(away_team_norm) & team_norm == away_team_norm ~ away_context * foul_adj_away,
        TRUE ~ 1
      ),
      mu_rem_pts = pmax(mu_rem_pts * pace_factor * team_adj, 0),
      mu_rem_reb = pmax(mu_rem_reb * pace_factor, 0),
      mu_rem_ast = pmax(mu_rem_ast * pace_factor, 0),
      inactive = status %in% c("out", "inactive", "dnp"),
      mu_rem_pts = ifelse(inactive, 0, mu_rem_pts),
      mu_rem_reb = ifelse(inactive, 0, mu_rem_reb),
      mu_rem_ast = ifelse(inactive, 0, mu_rem_ast)
    )

  .pace_sd <- if (exists("LIVE_PACE_LATENT_SD")) LIVE_PACE_LATENT_SD else 0.06
  pace_latent <- pmax(rnorm(n_sim, 1, .pace_sd), 0.75)

  sim_list <- vector("list", length = nrow(work))
  names(sim_list) <- work$player_id

  for (i in seq_len(nrow(work))) {
    mu_vec <- c(work$mu_rem_pts[i], work$mu_rem_reb[i], work$mu_rem_ast[i])
    theta_vec <- c(work$theta_pts[i], work$theta_reb[i], work$theta_ast[i])
    z <- rmvnorm(n_sim, sigma = corr_matrix)
    u <- pnorm(z)
    rem_mat <- matrix(0, nrow = n_sim, ncol = 3)
    for (j in 1:3) {
      mu_j <- pmax(mu_vec[j] * pace_latent, 1e-9)
      if (mu_vec[j] <= 0) {
        rem_mat[, j] <- 0
      } else if (is.na(theta_vec[j]) || !is.finite(theta_vec[j]) || theta_vec[j] <= 0) {
        ## Fallback: use config theta multiplier to preserve overdispersion
        ## Use scalar mu_vec[j] (not vector mu_j) for theta estimation
        .theta_mults <- c(MARKET_ANCHOR_THETA_MULT_PTS, MARKET_ANCHOR_THETA_MULT_REB, MARKET_ANCHOR_THETA_MULT_AST)
        .fb_theta <- mu_vec[j] * .theta_mults[min(j, length(.theta_mults))]
        if (is.finite(.fb_theta) && .fb_theta > 0) {
          rem_mat[, j] <- qnbinom(u[, j], mu = mu_j, size = .fb_theta)
        } else {
          rem_mat[, j] <- qpois(u[, j], lambda = mu_j)
        }
      } else {
        rem_mat[, j] <- qnbinom(u[, j], mu = mu_j, size = pmax(theta_vec[j] * pmax(rem_frac, 0.25), 0.25))
      }
    }
    colnames(rem_mat) <- c("points", "rebounds", "assists")
    final_mat <- cbind(
      points = rem_mat[, "points"] + work$current_points[i],
      rebounds = rem_mat[, "rebounds"] + work$current_rebounds[i],
      assists = rem_mat[, "assists"] + work$current_assists[i]
    )
    final_mat <- cbind(final_mat, pra = rowSums(final_mat))
    sim_list[[i]] <- final_mat
  }

  stat_names <- c("points", "rebounds", "assists", "pra")
  live_player_summary <- if (isTRUE(player_state_available)) {
    bind_rows(lapply(seq_len(nrow(work)), function(i) {
      pid <- work$player_id[i]
      mat <- sim_list[[i]]
      bind_rows(lapply(seq_along(stat_names), function(j) {
        col <- mat[, j]
        tibble(
          player_id = pid,
          player_name = work$player_name[i],
          team = work$team[i],
          stat_type = stat_names[j],
          current_value = if (j == 1) work$current_points[i] else if (j == 2) work$current_rebounds[i] else if (j == 3) work$current_assists[i] else work$current_points[i] + work$current_rebounds[i] + work$current_assists[i],
          expected_final = mean(col, na.rm = TRUE),
          p10_final = quantile(col, 0.10, na.rm = TRUE),
          p90_final = quantile(col, 0.90, na.rm = TRUE),
          seconds_remaining = sec_rem,
          period = period
        )
      }))
    }))
  } else {
    tibble()
  }

  live_prop_probs <- tibble()
  if (isTRUE(player_state_available) && !is.null(prop_lines) && nrow(prop_lines) > 0) {
    prop <- prop_lines %>%
      mutate(
        player_id = as.character(player_id),
        stat = tolower(as.character(stat %||% stat_type)),
        line = suppressWarnings(as.numeric(line)),
        over_odds = suppressWarnings(as.numeric(over_odds %||% odds_over)),
        under_odds = suppressWarnings(as.numeric(under_odds %||% odds_under))
      )

    prop$prob_over <- NA_real_
    prop$current_value <- NA_real_
    prop$seconds_remaining <- sec_rem
    prop$period <- period

    ## Analytical CDF flag for live path (Sprint 17)
    .use_live_analytical <- isTRUE(exists("USE_ANALYTICAL_CDF_PROPS") && USE_ANALYTICAL_CDF_PROPS)

    for (r in seq_len(nrow(prop))) {
      pid <- prop$player_id[r]
      stat <- prop$stat[r]
      line <- prop$line[r]
      if (!pid %in% names(sim_list)) next
      idx <- match(stat, stat_names)
      if (is.na(idx)) next
      draws <- sim_list[[pid]][, idx]
      curr <- live_player_summary %>% filter(player_id == pid, stat_type == stat) %>% pull(current_value)
      if (length(curr) == 0) curr <- 0
      prop$current_value[r] <- curr[[1]]
      # Monotonic guard: once already over, over probability must be 1.
      if (!is.na(curr[[1]]) && !is.na(line) && curr[[1]] > line) {
        prop$prob_over[r] <- 1.0
      } else if (sec_rem <= 0) {
        prop$prob_over[r] <- ifelse(curr[[1]] > line, 1.0, 0.0)
      } else if (.use_live_analytical && stat %in% c("points", "rebounds", "assists")) {
        ## Analytical CDF: P(remaining > line - current)
        wi <- match(pid, work$player_id)
        if (!is.na(wi)) {
          mu_rem_col <- paste0("mu_rem_", substr(stat, 1, 3))
          th_col <- paste0("theta_", substr(stat, 1, 3))
          mu_rem <- if (mu_rem_col %in% names(work)) work[[mu_rem_col]][wi] else NA_real_
          th <- if (th_col %in% names(work)) work[[th_col]][wi] else NA_real_
          .rem_frac_live <- if (exists("rem_frac") && is.finite(rem_frac)) rem_frac else 0.5
          th_adj <- if (is.finite(th) && th > 0) pmax(th * pmax(.rem_frac_live, 0.25), 0.25) else NA_real_
          remaining_needed <- line - curr[[1]]
          if (is.finite(mu_rem) && mu_rem > 0 && is.finite(th_adj) && th_adj > 0 &&
              is.finite(remaining_needed) && remaining_needed >= 0) {
            prop$prob_over[r] <- pmax(0.001, pmin(0.999,
              1 - pnbinom(floor(remaining_needed), mu = mu_rem, size = th_adj)
            ))
          } else {
            prop$prob_over[r] <- mean(draws > line, na.rm = TRUE)
          }
        } else {
          prop$prob_over[r] <- mean(draws > line, na.rm = TRUE)
        }
      } else {
        prop$prob_over[r] <- mean(draws > line, na.rm = TRUE)
      }
    }

    live_prop_probs <- prop %>%
      filter(!is.na(prob_over)) %>%
      mutate(
        # Preserve exact 0/1 for deterministic live states (already over, game complete).
        prob_over = pmax(pmin(prob_over, 1), 0),
        prob_over_model_for_blend = prob_over
      )

    if (!is.null(player_rates) &&
        is.data.frame(player_rates) &&
        nrow(player_rates) > 0 &&
        "player_id" %in% names(player_rates)) {
      .rate_cols_live <- c("player_id")
      .rename_map_live <- c()
      if ("projected_minutes" %in% names(player_rates)) {
        .rate_cols_live <- c(.rate_cols_live, "projected_minutes")
        .rename_map_live <- c(.rename_map_live, projected_minutes_rate = "projected_minutes")
      }
      if ("n_games" %in% names(player_rates)) {
        .rate_cols_live <- c(.rate_cols_live, "n_games")
        .rename_map_live <- c(.rename_map_live, n_games_rate = "n_games")
      }
      .rate_lookup_live <- player_rates %>%
        mutate(player_id = as.character(player_id)) %>%
        dplyr::select(dplyr::any_of(.rate_cols_live)) %>%
        {if (length(.rename_map_live) > 0) dplyr::rename(., !!!.rename_map_live) else .} %>%
        dplyr::distinct(player_id, .keep_all = TRUE)
      if (!"projected_minutes_rate" %in% names(.rate_lookup_live)) .rate_lookup_live$projected_minutes_rate <- NA_real_
      if (!"n_games_rate" %in% names(.rate_lookup_live)) .rate_lookup_live$n_games_rate <- NA_integer_
      .rate_idx_live <- match(live_prop_probs$player_id, .rate_lookup_live$player_id)
      .proj_existing_live <- if ("projected_minutes" %in% names(live_prop_probs)) {
        suppressWarnings(as.numeric(live_prop_probs$projected_minutes))
      } else {
        rep(NA_real_, nrow(live_prop_probs))
      }
      .n_games_existing_live <- if ("n_games" %in% names(live_prop_probs)) {
        suppressWarnings(as.numeric(live_prop_probs$n_games))
      } else {
        rep(NA_real_, nrow(live_prop_probs))
      }
      live_prop_probs$projected_minutes <- dplyr::coalesce(
        .proj_existing_live,
        suppressWarnings(as.numeric(.rate_lookup_live$projected_minutes_rate[.rate_idx_live]))
      )
      live_prop_probs$n_games <- dplyr::coalesce(
        .n_games_existing_live,
        suppressWarnings(as.numeric(.rate_lookup_live$n_games_rate[.rate_idx_live]))
      )
    }

    ## Live path: dynamic shrinkage (Sprint 24: shared helper)
    .ds_result_live <- .compute_dynamic_shrinkage(player_rates)
    effective_shrinkage <- .ds_result_live$effective
    .live_median_n_games <- .ds_result_live$median_n_games
    log_info("Live shrinkage: median_n_games=%d effective=%.3f dynamic=%s",
             as.integer(.live_median_n_games %||% NA_integer_),
             effective_shrinkage,
             if (isTRUE(get0("USE_DYNAMIC_SHRINKAGE"))) "ON" else "OFF")

    ## =========================================================================
    ## Sprint 20: RESTRUCTURED LIVE PROBABILITY PIPELINE (mirrors pregame)
    ## Order: [E] Gating cal on raw model → [F] Market blend → [G] Side-bias → EV
    ## =========================================================================

    ## [E] Gating calibration on RAW model probability (pre-market-blend)
    if (nrow(live_prop_probs) > 0 &&
        exists("apply_gating_calibration_vector", mode = "function")) {
      live_prop_probs <- live_prop_probs %>%
        mutate(
          prob_over_model_for_blend = tryCatch(
            apply_gating_calibration_vector(
              pred = prob_over_model_for_blend,
              stat_type = stat,
              preferred_method = {
                pm <- tolower(trimws(as.character(
                  get0("GATING_CALIBRATION_PREFERRED_METHOD") %||% "")))
                if (nzchar(pm)) pm else NULL
              }
            ),
            error = function(e) prob_over_model_for_blend
          )
        )
    }

    .stat_offsets <- if (exists("SHRINKAGE_STAT_OFFSET") && is.list(SHRINKAGE_STAT_OFFSET)) {
      SHRINKAGE_STAT_OFFSET
    } else {
      list()
    }

    ## [F] Market devig + light market blend
    live_prop_probs <- live_prop_probs %>%
      mutate(
        prob_under = 1 - prob_over,
        prob_under_model_for_blend = 1 - prob_over_model_for_blend,
        .raw_over = odds_to_implied_probability(over_odds),
        .raw_under = odds_to_implied_probability(under_odds),
        .total_impl = .raw_over + .raw_under,
        .has_pair = !is.na(.raw_over) & !is.na(.raw_under) & (.total_impl > 0),
        raw_implied_prob_over = .raw_over,
        raw_implied_prob_under = .raw_under,
        no_vig_prob_over = ifelse(.has_pair, .raw_over / .total_impl, .raw_over),
        no_vig_prob_under = ifelse(.has_pair, .raw_under / .total_impl, .raw_under),
        vig_unknown = !.has_pair,
        market_prob_over = no_vig_prob_over,
        market_prob_under = no_vig_prob_under,
        final_market_prob_over = market_prob_over,
        final_market_prob_under = market_prob_under,
        .eff_shrinkage = pmax(0, pmin(1, effective_shrinkage + vapply(
          tolower(trimws(as.character(stat))),
          function(s) as.numeric(.stat_offsets[[s]] %||% 0),
          numeric(1), USE.NAMES = FALSE
        ))),
        blended_prob_over = shrink_probability_toward_market(prob_over_model_for_blend, market_prob_over, .eff_shrinkage),
        blended_prob_under = shrink_probability_toward_market(prob_under_model_for_blend, market_prob_under, .eff_shrinkage)
      ) %>%
      dplyr::select(-.raw_over, -.raw_under, -.total_impl, -.has_pair, -.eff_shrinkage)

    ## [G] Side-bias correction AFTER market blend (full correction reaches final)
    live_prop_probs <- .apply_prop_side_bias_adjustment(
      prop_df = live_prop_probs,
      player_rates = player_rates,
      profile = prop_side_bias_profile,
      prob_col = "blended_prob_over"
    ) %>%
      mutate(
        blended_prob_under = 1 - blended_prob_over
      )

    ## Final: set recal = blended (post-side-bias), compute EV/staking
    ## [Sprint 33] Edge clamp for live path
    .max_pe <- if (exists("MAX_PROP_EDGE")) MAX_PROP_EDGE else 0.10
    .max_ev <- if (exists("MAX_DISPLAY_EV")) MAX_DISPLAY_EV else 0.15
    live_prop_probs <- live_prop_probs %>%
      mutate(
        prob_over_recal = blended_prob_over,
        prob_under_recal = blended_prob_under,
        prob_over_recal = pmin(pmax(prob_over_recal, market_prob_over - .max_pe), market_prob_over + .max_pe),
        prob_over_recal = clamp_probability(prob_over_recal),
        prob_under_recal = 1 - prob_over_recal,
        ev_over    = pmin(pmax(expected_value_units(prob_over_recal,  over_odds), -.max_ev), .max_ev),
        ev_under   = pmin(pmax(expected_value_units(prob_under_recal, under_odds), -.max_ev), .max_ev),
        edge_over  = prob_over_recal  - market_prob_over,
        edge_under = prob_under_recal - market_prob_under,
        stake_over  = conservative_kelly_stake(prob_over_recal,  over_odds,  KELLY_FRACTION, MAX_EDGE, MAX_STAKE),
        stake_under = conservative_kelly_stake(prob_under_recal, under_odds, KELLY_FRACTION, MAX_EDGE, MAX_STAKE),
        stake_units_over  = compute_stake_units(stake_over,  if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0),
        stake_units_under = compute_stake_units(stake_under, if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0),
        stake_usd_over  = compute_stake_usd(stake_units_over,  if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 25),
        stake_usd_under = compute_stake_usd(stake_units_under, if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 25),
        home_score_current = home_score,
        away_score_current = away_score,
        score_state = sprintf("%s %d - %d %s", away_team, away_score, home_score, home_team),
        clock_state = .format_live_clock_state(period, sec_rem),
        live_type = "player_prop_live"
      )

    ## Live path: post-gating slope recalibration (Sprint 24: shared helper)
    .sr_stat_col <- if ("stat" %in% names(live_prop_probs)) "stat" else "stat_type"
    live_prop_probs <- .apply_slope_recal_guarded(live_prop_probs, stat_col = .sr_stat_col)
    ## Recompute EV/staking if slope recal changed probabilities
    if (nrow(live_prop_probs) > 0 &&
        isTRUE(exists("SLOPE_RECAL_ENABLE") && SLOPE_RECAL_ENABLE)) {
      live_prop_probs <- live_prop_probs %>%
        mutate(
          ev_over    = expected_value_units(prob_over_recal,  over_odds),
          ev_under   = expected_value_units(prob_under_recal, under_odds),
          edge_over  = prob_over_recal  - market_prob_over,
          edge_under = prob_under_recal - market_prob_under,
          stake_over  = conservative_kelly_stake(prob_over_recal,  over_odds,  KELLY_FRACTION, MAX_EDGE, MAX_STAKE),
          stake_under = conservative_kelly_stake(prob_under_recal, under_odds, KELLY_FRACTION, MAX_EDGE, MAX_STAKE),
          stake_units_over  = compute_stake_units(stake_over,  if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0),
          stake_units_under = compute_stake_units(stake_under, if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0),
          stake_usd_over  = compute_stake_usd(stake_units_over,  if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 25),
          stake_usd_under = compute_stake_usd(stake_units_under, if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 25)
        )
    }

    ## Live prop snapshot logging (opt-in; off by default)
    if (nrow(live_prop_probs) > 0 &&
        exists("LIVE_PROP_LOG_ENABLE") && isTRUE(LIVE_PROP_LOG_ENABLE)) {
      log_dir <- if (exists("LIVE_PROP_LOG_DIR") && nzchar(LIVE_PROP_LOG_DIR)) {
        LIVE_PROP_LOG_DIR
      } else {
        file.path("run_logs", "live_props")
      }
      if (!dir.exists(log_dir)) dir.create(log_dir, recursive = TRUE)

      ## Bounded retention cleanup — remove log files older than retention window
      retention_days <- if (exists("LIVE_PROP_LOG_RETENTION_DAYS")) {
        LIVE_PROP_LOG_RETENTION_DAYS
      } else {
        30
      }
      cutoff_date <- Sys.Date() - retention_days
      existing_logs <- list.files(log_dir, pattern = "\\.csv$", full.names = TRUE)
      for (lf in existing_logs) {
        file_date <- tryCatch(as.Date(file.info(lf)$mtime), error = function(e) Sys.Date())
        if (!is.na(file_date) && file_date < cutoff_date) {
          tryCatch(file.remove(lf), error = function(e) NULL)
        }
      }

      .log_date <- format(
        suppressWarnings(as.Date(gs$game_date %||% gs$date %||% NA_character_)) %||% Sys.Date(),
        "%Y-%m-%d"
      )
      log_file <- file.path(log_dir, sprintf("live_props_%s.csv", .log_date))
      log_row <- live_prop_probs %>%
        mutate(logged_at_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
               game_date_log = .log_date)
      write.table(log_row, log_file, sep = ",", row.names = FALSE,
                  col.names = !file.exists(log_file), append = file.exists(log_file),
                  quote = TRUE)
    }
  }

  ## Always compute live team score projections from player remainder simulation,
  ## even when no live team betting markets are available.
  home_rem <- rep(0, n_sim)
  away_rem <- rep(0, n_sim)
  for (i in seq_len(nrow(work))) {
    pid <- work$player_id[i]
    draws <- sim_list[[pid]][, "points"] - work$current_points[i]
    if (identical(work$team_norm[i], home_team_norm)) home_rem <- home_rem + draws
    if (identical(work$team_norm[i], away_team_norm)) away_rem <- away_rem + draws
  }

  # Residual guard for incomplete player coverage.
  home_player_rows <- sum(work$team_norm == home_team_norm, na.rm = TRUE)
  away_player_rows <- sum(work$team_norm == away_team_norm, na.rm = TRUE)
  home_boxscore_match_rows <- sum(work$team_norm == home_team_norm & dplyr::coalesce(work$has_live_boxscore, FALSE), na.rm = TRUE)
  away_boxscore_match_rows <- sum(work$team_norm == away_team_norm & dplyr::coalesce(work$has_live_boxscore, FALSE), na.rm = TRUE)
  home_pre_full <- sum(work$mu_pts[work$team_norm == home_team_norm], na.rm = TRUE)
  away_pre_full <- sum(work$mu_pts[work$team_norm == away_team_norm], na.rm = TRUE)
  if (!is.finite(home_pre_full)) home_pre_full <- 0
  if (!is.finite(away_pre_full)) away_pre_full <- 0
  combined_rem_base <- pmax(combined_ppm * (sec_rem / 60), 0)
  observed_total <- pmax(home_score + away_score, 0)
  observed_home_share <- if (observed_total > 0) home_score / observed_total else NA_real_
  prior_total <- home_pre_full + away_pre_full
  prior_home_share <- if (prior_total > 0) home_pre_full / prior_total else 0.5
  share_weight <- pmax(pmin(elapsed_frac, 0.9), 0.25)
  home_share <- dplyr::coalesce(
    share_weight * observed_home_share + (1 - share_weight) * prior_home_share,
    prior_home_share,
    0.5
  )
  home_share <- pmax(pmin(home_share, 0.70), 0.30)
  home_rem_base <- combined_rem_base * home_share
  away_rem_base <- combined_rem_base * (1 - home_share)
  home_resid <- pmax(home_rem_base - mean(home_rem, na.rm = TRUE), 0)
  away_resid <- pmax(away_rem_base - mean(away_rem, na.rm = TRUE), 0)
  if (home_resid > 0) home_rem <- home_rem + rpois(n_sim, lambda = home_resid)
  if (away_resid > 0) away_rem <- away_rem + rpois(n_sim, lambda = away_resid)

  final_home <- home_score + pmax(home_rem, 0)
  final_away <- away_score + pmax(away_rem, 0)
  live_team_projection <- tibble(
    home_team = as.character(home_team),
    away_team = as.character(away_team),
    home_score_current = suppressWarnings(as.numeric(home_score)),
    away_score_current = suppressWarnings(as.numeric(away_score)),
    expected_home_final = suppressWarnings(as.numeric(mean(final_home, na.rm = TRUE))),
    expected_away_final = suppressWarnings(as.numeric(mean(final_away, na.rm = TRUE))),
    p10_home_final = suppressWarnings(as.numeric(stats::quantile(final_home, 0.10, names = FALSE, na.rm = TRUE))),
    p90_home_final = suppressWarnings(as.numeric(stats::quantile(final_home, 0.90, names = FALSE, na.rm = TRUE))),
    p10_away_final = suppressWarnings(as.numeric(stats::quantile(final_away, 0.10, names = FALSE, na.rm = TRUE))),
    p90_away_final = suppressWarnings(as.numeric(stats::quantile(final_away, 0.90, names = FALSE, na.rm = TRUE))),
    expected_total_final = suppressWarnings(as.numeric(mean(final_home + final_away, na.rm = TRUE))),
    expected_margin_home = suppressWarnings(as.numeric(mean(final_home - final_away, na.rm = TRUE))),
    observed_combined_ppm = suppressWarnings(as.numeric(observed_combined_ppm)),
    anchored_combined_ppm = suppressWarnings(as.numeric(anchored_combined_ppm)),
    pace_factor_live = suppressWarnings(as.numeric(pace_factor)),
    blowout_damp = suppressWarnings(as.numeric(blowout_damp)),
    home_player_rows = as.integer(home_player_rows),
    away_player_rows = as.integer(away_player_rows),
    home_boxscore_match_rows = as.integer(home_boxscore_match_rows),
    away_boxscore_match_rows = as.integer(away_boxscore_match_rows),
    home_boxscore_match_rate = ifelse(home_player_rows > 0, home_boxscore_match_rows / home_player_rows, NA_real_),
    away_boxscore_match_rate = ifelse(away_player_rows > 0, away_boxscore_match_rows / away_player_rows, NA_real_),
    period = suppressWarnings(as.integer(period)),
    seconds_remaining = suppressWarnings(as.numeric(sec_rem)),
    score_state = sprintf("%s %d - %d %s", away_team, away_score, home_score, home_team),
    clock_state = .format_live_clock_state(period, sec_rem)
  )

  live_team_market_probs <- tibble()
  if (!is.null(team_markets) && nrow(team_markets) > 0) {
    # Reuse team market scoring logic by creating synthetic sim_list.
    live_game_result <- list(sim_list = list(home = cbind(points = final_home), away = cbind(points = final_away)))
    live_game_players <- tibble(player_id = c("home", "away"), team = c(home_team, away_team))
    live_team_market_probs <- score_team_markets(
      game_result = live_game_result,
      game_players = live_game_players,
      team_markets = team_markets,
      home_team = home_team,
      away_team = away_team
    ) %>%
      mutate(
        home_score_current = home_score,
        away_score_current = away_score,
        score_state = sprintf("%s %d - %d %s", away_team, away_score, home_score, home_team),
        clock_state = .format_live_clock_state(period, sec_rem),
        period = period,
        seconds_remaining = sec_rem,
        live_type = "team_market_live"
      )
  }

  list(
    live_prop_probs = live_prop_probs,
    live_team_market_probs = live_team_market_probs,
    live_team_projection = live_team_projection,
    live_player_summary = live_player_summary,
    sim_list = sim_list,
    seconds_remaining = sec_rem,
    player_state_available = isTRUE(player_state_available),
    player_state_rows = as.integer(player_state_rows),
    player_state_rows_unique = as.integer(player_state_rows_unique),
    live_prop_blocker_reason = as.character(live_prop_blocker_reason %||% NA_character_)
  )
}

## =============================================================================
## CALIBRATION
## =============================================================================

apply_calibration <- function(df, method = CALIBRATION_METHOD) {
  method <- tolower(method %||% "")
  if (!"prob_over" %in% names(df)) return(df)

  p <- clamp_probability(df$prob_over)
  stat_vec <- if ("stat_type" %in% names(df)) {
    df$stat_type
  } else if ("stat" %in% names(df)) {
    df$stat
  } else {
    rep("all", length(p))
  }

  method_map <- c(iso = "isotonic", spline = "spline", platt = "platt", beta = "beta")
  preferred <- unname(method_map[method])
  if (is.na(preferred)) preferred <- NULL

  calibrated <- p
  if (exists("apply_calibration_vector", mode = "function")) {
    calibrated <- tryCatch(
      apply_calibration_vector(
        pred = p,
        stat_type = stat_vec,
        method = preferred
      ),
      error = function(e) {
        log_warn("Calibration apply failed; using raw probabilities: %s", conditionMessage(e))
        p
      }
    )
  }

  ## Backward-compatible fallback to legacy single-model files when no index
  if (all(abs(calibrated - p) < 1e-12, na.rm = TRUE) && method %in% c("iso", "spline", "platt", "beta")) {
    legacy_file <- file.path("calibration", "calibration_models", sprintf("%s_calibration.rds", method))
    if (file.exists(legacy_file)) {
      legacy_model <- tryCatch(readRDS(legacy_file), error = function(e) NULL)
      if (!is.null(legacy_model) && exists("predict_calibrator", mode = "function")) {
        candidate <- tryCatch(
          predict_calibrator(list(method = preferred %||% method, model = legacy_model), p),
          error = function(e) p
        )
        calibrated <- candidate
      }
    }
  }

  df$prob_over_cal <- clamp_probability(calibrated)
  df
}

.schedule_team_key <- function(home, away) {
  h <- toupper(trimws(as.character(home %||% "")))
  a <- toupper(trimws(as.character(away %||% "")))
  h[is.na(h) | h == "NA"] <- ""
  a[is.na(a) | a == "NA"] <- ""
  paste(h, a, sep = "__")
}

## In-memory game status cache for live loop performance.
.game_status_cache <- new.env(parent = emptyenv())
.game_status_cache$data <- NULL
.game_status_cache$timestamp <- NULL
.game_status_cache$date <- NULL

## In-memory per-game boxscore cache for live loop performance.
.live_boxscore_cache <- new.env(parent = emptyenv())
.live_boxscore_cache$entries <- list()

load_official_game_status <- function(date = Sys.Date(), schedule = NULL, force_refresh = FALSE) {
  date <- as.Date(date)

  ## Short-TTL in-memory cache: avoid 2-3 sequential score GETs every live cycle.
  cache_ttl <- if (exists("GAME_STATUS_CACHE_TTL_SECONDS")) {
    suppressWarnings(as.numeric(GAME_STATUS_CACHE_TTL_SECONDS))
  } else {
    30
  }
  if (!isTRUE(force_refresh) && !is.null(.game_status_cache$data) &&
      !is.null(.game_status_cache$timestamp) &&
      identical(as.character(.game_status_cache$date), as.character(date))) {
    age_sec <- as.numeric(difftime(Sys.time(), .game_status_cache$timestamp, units = "secs"))
    if (is.finite(age_sec) && age_sec < cache_ttl) {
      cached <- .game_status_cache$data
      if (!is.null(schedule) && nrow(schedule) > 0 && nrow(cached) > 0) {
        sch <- schedule %>%
          mutate(
            game_id = as.character(game_id),
            home_team = toupper(as.character(home_team)),
            away_team = toupper(as.character(away_team)),
            .team_key = .schedule_team_key(home_team, away_team)
          )
        cached <- cached %>%
          filter(event_id %in% sch$game_id | .team_key %in% sch$.team_key)
      }
      return(cached)
    }
  }

  out <- tibble()

  ## Primary: Official NBA scoreboard endpoint
  if (exists("nba_list_scores_official", mode = "function")) {
    nba_scores <- tryCatch(nba_list_scores_official(date = date), error = function(e) NULL)
    if (!is.null(nba_scores) && nrow(nba_scores) > 0) {
      out <- bind_rows(out, nba_scores)
    }
  }

  ## Secondary: The Odds API scores endpoint
  if (exists("theodds_list_scores", mode = "function")) {
    odds_scores <- tryCatch(theodds_list_scores(date = date), error = function(e) NULL)
    if (!is.null(odds_scores) && nrow(odds_scores) > 0) {
      out <- bind_rows(out, odds_scores)
    }
  }

  ## Fallback: ESPN scoreboard
  if (exists("espn_list_scores", mode = "function")) {
    espn_scores <- tryCatch(espn_list_scores(date = date), error = function(e) NULL)
    if (!is.null(espn_scores) && nrow(espn_scores) > 0) {
      out <- bind_rows(out, espn_scores)
    }
  }

  if (nrow(out) == 0) return(tibble())

  if (!"home_team_abbrev" %in% names(out)) {
    out$home_team_abbrev <- if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev(out$home_team) else out$home_team
  }
  if (!"away_team_abbrev" %in% names(out)) {
    out$away_team_abbrev <- if (exists("nba_team_to_abbrev", mode = "function")) nba_team_to_abbrev(out$away_team) else out$away_team
  }
  if (!"event_id" %in% names(out)) {
    out$event_id <- NA_character_
  }
  if (!"status_raw" %in% names(out)) {
    out$status_raw <- NA_character_
  }
  if (!"home_score" %in% names(out)) out$home_score <- NA_real_
  if (!"away_score" %in% names(out)) out$away_score <- NA_real_
  if (!"period" %in% names(out)) out$period <- NA_integer_
  if (!"clock_display" %in% names(out)) out$clock_display <- NA_character_
  if (!"seconds_remaining" %in% names(out)) out$seconds_remaining <- NA_real_

  out <- out %>%
    mutate(
      event_id = as.character(event_id),
      home_team_abbrev = toupper(as.character(home_team_abbrev)),
      away_team_abbrev = toupper(as.character(away_team_abbrev)),
      game_status = tolower(as.character(game_status)),
      status_updated_utc = as.character(status_updated_utc),
      status_source = as.character(status_source),
      status_detail = as.character(status_raw %||% game_status),
      home_score = suppressWarnings(as.numeric(home_score)),
      away_score = suppressWarnings(as.numeric(away_score)),
      period = suppressWarnings(as.integer(period)),
      clock_display = as.character(clock_display),
      seconds_remaining = suppressWarnings(as.numeric(seconds_remaining)),
      .team_key = .schedule_team_key(home_team_abbrev, away_team_abbrev),
      .source_rank = case_when(
        status_source == "nba_official_scoreboard" ~ 1L,
        status_source == "odds_api_scores" ~ 2L,
        status_source == "espn_scoreboard" ~ 3L,
        TRUE ~ 99L
      )
    ) %>%
    filter(!is.na(.team_key), nzchar(.team_key)) %>%
    arrange(.source_rank, desc(status_updated_utc)) %>%
    distinct(event_id, .team_key, status_source, .keep_all = TRUE)

  ## Store in cache BEFORE schedule filtering so subsequent calls with

  ## different schedules can reuse the full result set.
  .game_status_cache$data <- out
  .game_status_cache$timestamp <- Sys.time()
  .game_status_cache$date <- date

  if (!is.null(schedule) && nrow(schedule) > 0) {
    # keep statuses relevant to schedule by event id or team key
    sch <- schedule %>%
      mutate(
        game_id = as.character(game_id),
        home_team = toupper(as.character(home_team)),
        away_team = toupper(as.character(away_team)),
        .team_key = .schedule_team_key(home_team, away_team)
      )
    out <- out %>%
      filter(event_id %in% sch$game_id | .team_key %in% sch$.team_key)
  }

  out
}

attach_schedule_status <- function(schedule, date = Sys.Date()) {
  if (is.null(schedule) || nrow(schedule) == 0) return(schedule)
  date <- as.Date(date)

  sch <- schedule %>%
    mutate(
      game_id = as.character(game_id),
      home_team = toupper(as.character(home_team)),
      away_team = toupper(as.character(away_team)),
      .team_key = .schedule_team_key(home_team, away_team)
    )

  statuses <- load_official_game_status(date = date, schedule = sch)
  if (nrow(statuses) == 0) {
    return(sch %>%
             mutate(
               game_status = "unknown",
               status_detail = "unknown",
               status_source = NA_character_,
               status_updated_utc = NA_character_,
               is_live = FALSE,
               is_finished = FALSE
             ) %>%
             dplyr::select(-.team_key))
  }

  statuses <- statuses %>%
    mutate(
      .source_rank = case_when(
        status_source == "nba_official_scoreboard" ~ 1L,
        status_source == "odds_api_scores" ~ 2L,
        status_source == "espn_scoreboard" ~ 3L,
        TRUE ~ 99L
      ),
      .status_time = suppressWarnings(as.POSIXct(status_updated_utc, tz = "UTC"))
    )

  by_event <- statuses %>%
    filter(!is.na(event_id), nzchar(event_id)) %>%
    arrange(.source_rank, desc(.status_time)) %>%
    mutate(official_game_id_event = event_id) %>%
    dplyr::select(
      event_id,
      official_game_id_event,
      status_rank_event = .source_rank,
      game_status,
      status_detail,
      status_source,
      status_updated_utc,
      home_score,
      away_score,
      period,
      clock_display,
      seconds_remaining,
      is_live,
      is_finished = is_final
    ) %>%
    distinct(event_id, .keep_all = TRUE)

  by_team <- statuses %>%
    arrange(.source_rank, desc(.status_time)) %>%
    dplyr::select(
      .team_key,
      official_game_id_team = event_id,
      status_rank_team = .source_rank,
      game_status_team = game_status,
      status_detail_team = status_detail,
      status_source_team = status_source,
      status_updated_utc_team = status_updated_utc,
      home_score_team = home_score,
      away_score_team = away_score,
      period_team = period,
      clock_display_team = clock_display,
      seconds_remaining_team = seconds_remaining,
      is_live_team = is_live,
      is_finished_team = is_final
    ) %>%
    distinct(.team_key, .keep_all = TRUE)

  sch %>%
    left_join(by_event, by = c("game_id" = "event_id")) %>%
    left_join(by_team, by = ".team_key") %>%
    mutate(
      .prefer_team = is.na(status_rank_event) | (!is.na(status_rank_team) & status_rank_team < status_rank_event),
      official_game_id = if_else(
        .prefer_team & !is.na(official_game_id_team),
        official_game_id_team,
        coalesce(official_game_id_event, official_game_id_team, game_id)
      ),
      official_game_id_nba = if_else(
        grepl("^\\d{10}$", as.character(official_game_id), perl = TRUE),
        as.character(official_game_id),
        NA_character_
      ),
      official_game_id_espn = if_else(
        !is.na(status_source_team) & status_source_team == "espn_scoreboard" &
          !is.na(official_game_id_team) & nzchar(as.character(official_game_id_team)),
        as.character(official_game_id_team),
        NA_character_
      ),
      game_status = if_else(.prefer_team & !is.na(game_status_team), game_status_team, coalesce(game_status, game_status_team, "unknown")),
      status_detail = if_else(.prefer_team & !is.na(status_detail_team), status_detail_team, coalesce(status_detail, status_detail_team, game_status)),
      status_source = if_else(.prefer_team & !is.na(status_source_team), status_source_team, coalesce(status_source, status_source_team)),
      status_updated_utc = if_else(.prefer_team & !is.na(status_updated_utc_team), status_updated_utc_team, coalesce(status_updated_utc, status_updated_utc_team)),
      home_score = if_else(.prefer_team & !is.na(home_score_team), home_score_team, coalesce(home_score, home_score_team)),
      away_score = if_else(.prefer_team & !is.na(away_score_team), away_score_team, coalesce(away_score, away_score_team)),
      period = if_else(.prefer_team & !is.na(period_team), period_team, coalesce(period, period_team)),
      clock_display = if_else(.prefer_team & !is.na(clock_display_team), clock_display_team, coalesce(clock_display, clock_display_team)),
      seconds_remaining = if_else(.prefer_team & !is.na(seconds_remaining_team), seconds_remaining_team, coalesce(seconds_remaining, seconds_remaining_team)),
      is_live = if_else(.prefer_team & !is.na(is_live_team), is_live_team, coalesce(is_live, is_live_team, game_status == "in_progress")),
      is_finished = if_else(.prefer_team & !is.na(is_finished_team), is_finished_team, coalesce(is_finished, is_finished_team, game_status %in% c("final", "completed", "post", "closed")))
    ) %>%
    dplyr::select(-.team_key, -game_status_team, -status_detail_team, -status_source_team,
                  -status_updated_utc_team, -home_score_team, -away_score_team, -period_team, -clock_display_team, -seconds_remaining_team,
                  -is_live_team, -is_finished_team,
                  -status_rank_event, -status_rank_team, -.prefer_team)
}

filter_active_schedule <- function(schedule, hide_finished = TRUE) {
  if (is.null(schedule) || nrow(schedule) == 0) return(schedule)
  sch <- schedule
  if (!"is_finished" %in% names(sch)) {
    status <- if ("game_status" %in% names(sch)) {
      tolower(as.character(sch$game_status))
    } else {
      rep("", nrow(sch))
    }
    sch$is_finished <- status %in% c("final", "completed", "post", "closed")
  }
  if (isTRUE(hide_finished)) {
    sch <- sch %>% filter(!is_finished)
  }
  sch
}

## =============================================================================
## HIGH-LEVEL SCORING
## =============================================================================

## Load NBA schedule for a date.
## Fallback chain: Odds API events Ã¢â€ â€™ hoopR Ã¢â€ â€™ stale cache Ã¢â€ â€™ empty
safe_load_schedule <- function(date, force_refresh = FALSE) {
  date <- as.Date(date)
  season <- nba_season_from_date(date)
  log_info("Loading schedule for %s (season %d)", date, season)
  is_historical_date <- isTRUE(!is.na(date) && date < Sys.Date())

  empty_sched <- tibble(game_id = character(), game_date = as.Date(character()),
                        home_team = character(), away_team = character(),
                        commence_time_utc = character())

  ## Helper: convert Odds API events (full names) to schedule (abbreviations)
  abbrev_fn <- if (exists("nba_team_to_abbrev", mode = "function")) {
    nba_team_to_abbrev
  } else identity
  pick_col <- function(df, candidates, default = NA_character_) {
    hit <- intersect(candidates, names(df))
    if (length(hit) == 0) return(rep(default, nrow(df)))
    as.character(df[[hit[1]]])
  }
  provider_schedule_for_date <- function() {
    if (!exists("provider_fetch_schedule", mode = "function")) return(NULL)
    prov_sched <- tryCatch(
      provider_fetch_schedule(date, preferred = c("hoopr", "nba_official", "balldontlie", "cache")),
      error = function(e) list(provider = NA_character_, data = tibble())
    )
    if (is.null(prov_sched$data) || nrow(prov_sched$data) == 0) return(NULL)
    log_info("Schedule from provider '%s': %d games",
             prov_sched$provider %||% "unknown", nrow(prov_sched$data))
    prov_sched$data %>%
      transmute(
        game_id = as.character(game_id),
        game_date = as.Date(game_date),
        home_team = abbrev_fn(home_team),
        away_team = abbrev_fn(away_team),
        commence_time_utc = pick_col(prov_sched$data, c("commence_time_utc", "commence_time"), NA_character_)
      ) %>%
      filter(game_date == !!date)
  }

  ## For historical replay/backfill, prefer provider/cache schedules first so
  ## game IDs align to the requested historical date.
  if (is_historical_date) {
    prov_sched <- provider_schedule_for_date()
    if (!is.null(prov_sched) && nrow(prov_sched) > 0) return(prov_sched)
  }

  ## 1. Check Odds API events (stored by theodds_load_all_props)
  ##    Events are already pre-filtered by date via commenceTimeFrom/To,
  ##    so no further date filtering needed. (UTC dates != Eastern dates
  ##    for evening games, so substr-based filtering would drop games.)
  if (!is_historical_date && exists("get_odds_api_events", mode = "function")) {
    api_events <- get_odds_api_events()
    if (!is.null(api_events) && nrow(api_events) > 0) {
      sched <- api_events %>%
        transmute(
          game_id   = event_id,
          game_date = !!date,
          home_team = abbrev_fn(home_team),
          away_team = abbrev_fn(away_team),
          commence_time_utc = pick_col(api_events, c("commence_time_utc", "commence_time"), NA_character_)
        )
      log_info("Schedule from Odds API events: %d games", nrow(sched))
      return(sched)
    }
  }

  ## 2. Try Odds API directly if key available and events not yet loaded
  api_key <- if (exists("ODDS_API_KEY")) ODDS_API_KEY else Sys.getenv("ODDS_API_KEY", unset = "")
  if (!is_historical_date && nzchar(api_key) && exists("theodds_list_events", mode = "function")) {
    api_events <- tryCatch(theodds_list_events(date, api_key), error = function(e) NULL)
    if (!is.null(api_events) && nrow(api_events) > 0) {
      sched <- api_events %>%
        transmute(
          game_id   = event_id,
          game_date = !!date,
          home_team = abbrev_fn(home_team),
          away_team = abbrev_fn(away_team),
          commence_time_utc = pick_col(api_events, c("commence_time_utc", "commence_time"), NA_character_)
        )
      log_info("Schedule from Odds API (direct): %d games", nrow(sched))
      return(sched)
    }
  }

  ## 2b. ESPN scoreboard — most accurate for today's games (real-time status)
  if (!is_historical_date && exists("espn_list_scores", mode = "function")) {
    espn_scores <- tryCatch(espn_list_scores(date = date), error = function(e) NULL)
    if (!is.null(espn_scores) && nrow(espn_scores) > 0) {
      sched <- espn_scores %>%
        transmute(
          game_id   = as.character(event_id),
          game_date = !!date,
          home_team = abbrev_fn(coalesce(home_team_abbrev, home_team)),
          away_team = abbrev_fn(coalesce(away_team_abbrev, away_team)),
          commence_time_utc = as.character(commence_time_utc)
        )
      log_info("Schedule from ESPN scoreboard: %d games", nrow(sched))
      return(sched)
    }
  }

  ## 3. Try hoopR (if installed)
  cache_file <- file.path(nba_cache_dir(), sprintf("schedule_%d.rds", season))
  dir.create(dirname(cache_file), recursive = TRUE, showWarnings = FALSE)
  if (!force_refresh && file.exists(cache_file) && check_data_freshness(cache_file, 24)) {
    sched <- readRDS(cache_file)
  } else {
    sched <- tryCatch({
      if (!requireNamespace("hoopR", quietly = TRUE)) {
        stop("hoopR package not installed")
      }
      hoopR::load_nba_schedule(seasons = season)
    }, error = function(e) {
      log_debug("hoopR schedule unavailable: %s", conditionMessage(e))
      ## 4. Stale cache fallback
      if (file.exists(cache_file)) {
        log_warn("Using stale schedule cache")
        return(readRDS(cache_file))
      }
      return(NULL)
    })
    if (!is.null(sched) && nrow(sched) > 0) {
      tryCatch(saveRDS(sched, cache_file), error = function(e) NULL)
    }
  }

  ## 3b. Provider interface fallback (official/balldontlie/cache)
  if (is.null(sched) || nrow(sched) == 0) {
    prov_sched <- provider_schedule_for_date()
    if (!is.null(prov_sched) && nrow(prov_sched) > 0) return(prov_sched)
  }

  if (is.null(sched) || nrow(sched) == 0) {
    log_warn("No schedule data available from any source")
    return(empty_sched)
  }

  ## Standardize and filter to target date
  sched %>%
    transmute(
      game_id   = pick_col(sched, c("id", "game_id"), NA_character_),
      game_date = as.Date(pick_col(sched, c("date", "game_date"), as.character(date))),
      home_team = pick_col(sched, c("home_abbreviation", "home_team"), NA_character_),
      away_team = pick_col(sched, c("away_abbreviation", "away_team"), NA_character_),
      commence_time_utc = pick_col(sched, c("commence_time_utc", "commence_time"), NA_character_)
    ) %>%
    filter(game_date == !!date)
}

## Determine whether to retry prior-day schedule for overnight carryover.
## Applies when requested date is local "today" and current hour is before cutoff.
.should_use_prior_day_carryover <- function(requested_date,
                                            now_time = Sys.time(),
                                            timezone = if (exists("TIMEZONE")) TIMEZONE else Sys.timezone(),
                                            cutoff_hour = if (exists("DEFAULT_RUN_DATE_CUTOFF_HOUR")) DEFAULT_RUN_DATE_CUTOFF_HOUR else 6L) {
  req <- as.Date(requested_date)
  if (is.na(req)) return(FALSE)

  tz <- as.character(timezone %||% "")
  if (!nzchar(tz)) tz <- Sys.timezone()
  if (!nzchar(tz)) tz <- "UTC"

  cutoff <- suppressWarnings(as.integer(cutoff_hour))
  if (is.na(cutoff) || cutoff < 0L || cutoff > 23L) cutoff <- 6L

  now_local <- as.POSIXlt(now_time, tz = tz)
  if (is.na(now_local$hour)) return(FALSE)

  as.Date(now_local) == req && now_local$hour < cutoff
}

## Find the next upcoming date with at least one scheduled game.
.find_next_schedule_with_games <- function(requested_date,
                                           force_refresh = FALSE,
                                           lookahead_days = if (exists("NEXT_GAME_LOOKAHEAD_DAYS")) NEXT_GAME_LOOKAHEAD_DAYS else 7L) {
  req <- as.Date(requested_date)
  horizon <- suppressWarnings(as.integer(lookahead_days))
  if (is.na(req) || is.na(horizon) || horizon < 1L) {
    return(list(
      date = as.Date(NA),
      schedule = NULL,
      offset_days = NA_integer_,
      lookahead_days = ifelse(is.na(horizon), 0L, as.integer(horizon))
    ))
  }

  for (offset in seq_len(horizon)) {
    candidate <- req + offset
    sched <- safe_load_schedule(candidate, force_refresh = force_refresh)
    if (!is.null(sched) && nrow(sched) > 0) {
      return(list(
        date = candidate,
        schedule = sched,
        offset_days = as.integer(offset),
        lookahead_days = as.integer(horizon)
      ))
    }
  }

  list(
    date = as.Date(NA),
    schedule = NULL,
    offset_days = NA_integer_,
    lookahead_days = as.integer(horizon)
  )
}

.resolve_lookahead_days <- function(lookahead_days = if (exists("NEXT_GAME_LOOKAHEAD_DAYS")) NEXT_GAME_LOOKAHEAD_DAYS else 7L) {
  out <- suppressWarnings(as.integer(lookahead_days))
  if (is.na(out) || out < 1L) out <- 7L
  out
}

.status_counts_from_schedule <- function(schedule_all) {
  if (is.null(schedule_all) || nrow(schedule_all) == 0) {
    return(tibble(game_status = character(), n = integer()))
  }
  schedule_all %>%
    mutate(game_status = coalesce(game_status, "unknown")) %>%
    count(game_status, sort = TRUE)
}

.empty_score_result <- function(schedule = tibble(),
                                schedule_all = tibble(),
                                team_markets_raw = tibble(),
                                team_market_health = if (exists("get_team_markets_health", mode = "function")) {
                                  tryCatch(get_team_markets_health(), error = function(e) list())
                                } else {
                                  list()
                                },
                                status_counts = tibble(game_status = character(), n = integer()),
                                requested_date = Sys.Date(),
                                schedule_date_used = as.Date(NA),
                                availability_reason = NA_character_) {
  list(
    results = list(),
    schedule = schedule,
    schedule_all = schedule_all,
    player_rates = tibble(),
    team_market_table = tibble(),
    live_market_table = tibble(),
    team_markets_raw = team_markets_raw,
    team_market_health = team_market_health,
    live_ingame_meta = list(
      enabled = FALSE,
      live_mode = FALSE,
      live_games_on_schedule = 0L,
      live_games_simulated = 0L,
      live_rows = 0L,
      live_boxscore_missing_games = 0L,
      live_boxscore_rows_total = 0L,
      late_prop_refresh_attempted = FALSE,
      late_prop_refresh_rows = 0L,
      late_prop_refresh_message = "No games available."
    ),
    prop_excluded_rows = if (exists("get_odds_api_prop_exclusions", mode = "function")) get_odds_api_prop_exclusions() else tibble(),
    prop_freshness = if (exists("get_odds_api_prop_freshness", mode = "function")) get_odds_api_prop_freshness() else list(),
    status_counts = status_counts,
    requested_date = as.Date(requested_date),
    schedule_date_used = as.Date(schedule_date_used),
    availability_reason = as.character(availability_reason %||% NA_character_)
  )
}

## Find next slate with active games and available lines.
.find_next_playable_slate <- function(start_date,
                                      force_refresh = FALSE,
                                      hide_finished = if (exists("LIVE_HIDE_FINISHED_GAMES")) LIVE_HIDE_FINISHED_GAMES else TRUE,
                                      live_mode = FALSE,
                                      lookahead_days = if (exists("NEXT_GAME_LOOKAHEAD_DAYS")) NEXT_GAME_LOOKAHEAD_DAYS else 7L) {
  base_date <- as.Date(start_date)
  horizon <- .resolve_lookahead_days(lookahead_days)
  if (is.na(base_date)) {
    return(list(
      date = as.Date(NA),
      schedule_all = NULL,
      schedule = NULL,
      status_counts = tibble(game_status = character(), n = integer()),
      prop_lines = tibble(),
      offset_days = NA_integer_,
      lookahead_days = as.integer(horizon),
      checked_dates = character()
    ))
  }

  checked_dates <- character(0)
  for (offset in seq_len(horizon)) {
    candidate <- base_date + offset
    checked_dates <- c(checked_dates, as.character(candidate))

    sched_all <- safe_load_schedule(candidate, force_refresh = force_refresh)
    if (is.null(sched_all) || nrow(sched_all) == 0) next

    sched_all <- attach_schedule_status(sched_all, date = candidate)
    sched <- filter_active_schedule(sched_all, hide_finished = hide_finished)
    if (is.null(sched) || nrow(sched) == 0) next

    event_ids <- unique(as.character(sched$game_id))
    lines <- safe_load_lines(
      date = candidate,
      force_refresh = isTRUE(force_refresh),
      event_ids = event_ids,
      allow_empty = TRUE,
      live_mode = isTRUE(live_mode),
      schedule = sched
    )
    if (is.null(lines)) lines <- tibble()

    if (isTRUE(live_mode) || nrow(lines) > 0) {
      return(list(
        date = candidate,
        schedule_all = sched_all,
        schedule = sched,
        status_counts = .status_counts_from_schedule(sched_all),
        prop_lines = lines,
        offset_days = as.integer(offset),
        lookahead_days = as.integer(horizon),
        checked_dates = checked_dates
      ))
    }
  }

  list(
    date = as.Date(NA),
    schedule_all = NULL,
    schedule = NULL,
    status_counts = tibble(game_status = character(), n = integer()),
    prop_lines = tibble(),
    offset_days = NA_integer_,
    lookahead_days = as.integer(horizon),
    checked_dates = checked_dates
  )
}

## Run simulations for all games on a given date.
## Pipeline order: props Ã¢â€ â€™ schedule Ã¢â€ â€™ logs (optional) Ã¢â€ â€™ injuries Ã¢â€ â€™ rates Ã¢â€ â€™ simulate
.build_b2b_info_for_schedule_date <- function(schedule,
                                              schedule_date_used,
                                              force_refresh = FALSE,
                                              mode = "adjacent_days",
                                              prior_schedule = NULL) {
  empty <- tibble(team = character(), game_date = as.Date(character()), is_b2b = logical())
  if (is.null(schedule) || !is.data.frame(schedule) || nrow(schedule) == 0) return(empty)
  if (!exists("detect_back_to_backs", mode = "function")) return(empty)

  mode <- tolower(trimws(as.character(mode %||% "adjacent_days")))
  if (!mode %in% c("adjacent_days", "day_only")) mode <- "adjacent_days"
  sched_date <- as.Date(schedule_date_used)
  if (is.na(sched_date)) return(empty)

  .with_game_date <- function(df, fallback_date) {
    x <- as_tibble(df)
    if (!"game_date" %in% names(x)) x$game_date <- as.Date(fallback_date)
    suppressWarnings({
      if (!inherits(x$game_date, "Date")) x$game_date <- as.Date(x$game_date)
    })
    x$game_date <- as.Date(dplyr::coalesce(x$game_date, as.Date(fallback_date)))
    x
  }

  sched_ctx <- .with_game_date(schedule, sched_date)
  if (mode == "day_only") {
    out <- tryCatch(detect_back_to_backs(sched_ctx), error = function(e) empty)
    return(out %>% filter(game_date == sched_date))
  }

  prev_sched <- prior_schedule
  if (is.null(prev_sched) && exists("safe_load_schedule", mode = "function")) {
    prev_date <- as.Date(sched_date - 1)
    prev_sched <- tryCatch(
      safe_load_schedule(prev_date, force_refresh = isTRUE(force_refresh)),
      error = function(e) NULL
    )
  }
  if (!is.null(prev_sched) && is.data.frame(prev_sched) && nrow(prev_sched) > 0) {
    sched_ctx <- bind_rows(.with_game_date(prev_sched, sched_date - 1), sched_ctx)
  }

  out <- tryCatch(detect_back_to_backs(sched_ctx), error = function(e) empty)
  out %>% filter(game_date == sched_date)
}

score_games_today <- function(date = Sys.Date(),
                              n_sim = SIMULATION_COUNT,
                              force_refresh = FALSE,
                              live_mode = FALSE,
                              hide_finished = if (exists("LIVE_HIDE_FINISHED_GAMES")) LIVE_HIDE_FINISHED_GAMES else TRUE,
                              only_live_games = FALSE,
                              allow_rollover = TRUE,
                              prop_minutes_allocator_mode = "bench_first",
                              prop_rate_prior_mode = if (exists("PROP_RATE_PRIOR_MODE")) PROP_RATE_PRIOR_MODE else "global_minutes_weighted",
                              b2b_context_mode = if (exists("PROP_B2B_CONTEXT_MODE")) PROP_B2B_CONTEXT_MODE else "adjacent_days",
                              snapshot_dir = file.path("data", "snapshots"),
                              runtime_context_cache = NULL,
                              runtime_context_cache_ttl_sec = NULL,
                              heavy_context_timeout_sec = NULL) {
  date <- as.Date(date)
  log_info("=== Scoring NBA games for %s ===", date)
  live_ingame_enabled <- .live_in_game_enabled(live_mode = live_mode)
  live_ingame_meta <- list(
    enabled = isTRUE(live_ingame_enabled),
    live_mode = isTRUE(live_mode),
    live_games_on_schedule = 0L,
    live_games_simulated = 0L,
    live_rows = 0L,
    live_boxscore_missing_games = 0L,
    live_boxscore_rows_total = 0L,
    late_prop_refresh_attempted = FALSE,
    late_prop_refresh_rows = 0L,
    late_prop_refresh_message = "Not evaluated."
  )

  ## Set seed for reproducibility
  set.seed(SEED)
  lookahead_days <- .resolve_lookahead_days()
  preloaded_prop_lines <- NULL
  runtime_context_meta <- list(
    enabled = is.environment(runtime_context_cache),
    hit = FALSE,
    key = NA_character_,
    age_sec = NA_real_,
    ttl_sec = NA_real_
  )
  prop_rate_prior_mode <- tolower(trimws(as.character(prop_rate_prior_mode %||% "global_minutes_weighted")))
  if (!prop_rate_prior_mode %in% c("global_minutes_weighted", "role_minute_hier")) {
    prop_rate_prior_mode <- "global_minutes_weighted"
  }
  b2b_context_mode <- tolower(trimws(as.character(b2b_context_mode %||% "adjacent_days")))
  if (!b2b_context_mode %in% c("adjacent_days", "day_only")) {
    b2b_context_mode <- "adjacent_days"
  }

  .log_status_counts <- function(counts) {
    if (is.null(counts) || nrow(counts) == 0) return(invisible(NULL))
    for (i in seq_len(nrow(counts))) {
      log_info("Status %s: %d game(s)", counts$game_status[i], counts$n[i])
    }
    invisible(NULL)
  }

  ## Phase timing telemetry (Workstream A — additive, no logic changes)
  .phase_t0 <- proc.time()
  .phase_times <- list()

  ## 1) Load full schedule first, then attach official status.
  .pt <- proc.time()
  schedule_date_used <- date
  schedule_all <- safe_load_schedule(schedule_date_used, force_refresh = force_refresh)
  if (nrow(schedule_all) == 0 && .should_use_prior_day_carryover(date)) {
    schedule_date_used <- date - 1
    log_warn(
      "No events found for %s before local cutoff; retrying prior league day %s for overnight games",
      date, schedule_date_used
    )
    schedule_all <- safe_load_schedule(schedule_date_used, force_refresh = force_refresh)
  }
  if (isTRUE(allow_rollover) && nrow(schedule_all) == 0) {
    next_sched <- .find_next_schedule_with_games(
      requested_date = date,
      force_refresh = force_refresh,
      lookahead_days = lookahead_days
    )
    if (!is.na(next_sched$date)) {
      schedule_date_used <- as.Date(next_sched$date)
      schedule_all <- next_sched$schedule
      log_warn(
        "No events found for %s; rolling forward %d day(s) to next league day %s",
        date, next_sched$offset_days, schedule_date_used
      )
    }
  }
  if (nrow(schedule_all) == 0) {
    reason <- sprintf(
      "No games available for %s and no scheduled games found in the next %d day(s).",
      date, lookahead_days
    )
    log_warn(reason)
    return(.empty_score_result(
      schedule = tibble(),
      schedule_all = tibble(),
      team_markets_raw = tibble(),
      status_counts = tibble(game_status = character(), n = integer()),
      requested_date = date,
      schedule_date_used = as.Date(NA),
      availability_reason = reason
    ))
  }

  schedule_all <- attach_schedule_status(schedule_all, date = schedule_date_used)
  schedule <- filter_active_schedule(schedule_all, hide_finished = hide_finished)
  status_counts <- .status_counts_from_schedule(schedule_all)
  .log_status_counts(status_counts)

  ## Pregame/live separation:
  ## - Pregame excludes any started/in-progress game.
  ## - Live-only run includes only started or explicitly live games, excluding finals.
  ## - Only applies for current/future dates; historical replays skip this filter.
  .is_current_date <- isTRUE(!is.na(date) && date >= Sys.Date())
  if (!isTRUE(live_mode) && .is_current_date && nrow(schedule) > 0) {
    .status_vals <- if ("game_status" %in% names(schedule)) tolower(as.character(schedule$game_status)) else rep("", nrow(schedule))
    .is_live_flag <- if ("is_live" %in% names(schedule)) {
      !is.na(schedule$is_live) & as.logical(schedule$is_live)
    } else if ("game_status" %in% names(schedule)) {
      .status_vals %in% c("in_progress", "live")
    } else {
      rep(FALSE, nrow(schedule))
    }
    .is_final_flag <- if ("is_finished" %in% names(schedule)) {
      !is.na(schedule$is_finished) & as.logical(schedule$is_finished)
    } else {
      rep(FALSE, nrow(schedule))
    }
    .is_final_flag <- .is_final_flag | .status_vals %in% c("final", "finished", "closed", "completed")
    .commence_ts <- if ("commence_time_utc" %in% names(schedule)) {
      .parse_utc_time_safe(schedule$commence_time_utc)
    } else {
      rep(as.POSIXct(NA), nrow(schedule))
    }
    .now_utc <- as.POSIXct(format(Sys.time(), "%Y-%m-%d %H:%M:%OS", tz = "UTC"), tz = "UTC")
    .started_flag <- !.is_final_flag & !is.na(.commence_ts) & (.commence_ts <= .now_utc)
    .exclude_started_or_live <- .is_live_flag | .started_flag
    n_excluded <- sum(.exclude_started_or_live, na.rm = TRUE)
    if (n_excluded > 0) {
      log_info("Excluding %d started/live game(s) from pregame run (live-only scope).", n_excluded)
      schedule <- schedule[!.exclude_started_or_live, , drop = FALSE]
      if (nrow(schedule) == 0) {
        reason <- sprintf(
          "All %d game(s) on %s are live/in-progress. Pregame run has nothing to simulate.",
          n_excluded, as.character(date)
        )
        log_info(reason)
        return(.empty_score_result(
          schedule = schedule,
          schedule_all = schedule_all,
          team_markets_raw = tibble(),
          status_counts = status_counts,
          requested_date = date,
          schedule_date_used = schedule_date_used,
          availability_reason = reason
        ))
      }
    }
  }

  ## Augment schedule with ESPN live games not found in the Odds API schedule.
  ## The Odds API groups games by UTC date; ESPN uses ET. Late-night ET games

  ## (e.g., 10:30pm ET tip) can appear on a different date in each source,
  ## causing live games to be invisible to the scorer.
  if (isTRUE(live_mode) && exists("espn_list_scores", mode = "function")) {
    .espn_live <- tryCatch(espn_list_scores(date = schedule_date_used), error = function(e) NULL)
    if (!is.null(.espn_live) && is.data.frame(.espn_live) && nrow(.espn_live) > 0) {
      .espn_live_only <- .espn_live[.espn_live$is_live == TRUE, , drop = FALSE]
      if (nrow(.espn_live_only) > 0) {
        .existing_keys <- .schedule_team_key(
          toupper(as.character(schedule$home_team)),
          toupper(as.character(schedule$away_team))
        )
        .espn_keys <- .schedule_team_key(
          toupper(as.character(.espn_live_only$home_team_abbrev)),
          toupper(as.character(.espn_live_only$away_team_abbrev))
        )
        .missing <- !(.espn_keys %in% .existing_keys)
        if (any(.missing)) {
          .new_games <- .espn_live_only[.missing, , drop = FALSE]
          .new_sched <- tibble(
            game_id = as.character(.new_games$event_id),
            game_date = schedule_date_used,
            home_team = toupper(as.character(.new_games$home_team_abbrev)),
            away_team = toupper(as.character(.new_games$away_team_abbrev)),
            commence_time_utc = as.character(.new_games$commence_time_utc),
            game_status = "in_progress",
            is_live = TRUE,
            is_finished = FALSE,
            status_source = "espn_scoreboard",
            status_updated_utc = as.character(.new_games$status_updated_utc),
            home_score = .new_games$home_score,
            away_score = .new_games$away_score,
            period = .new_games$period,
            clock_display = .new_games$clock_display,
            seconds_remaining = .new_games$seconds_remaining
          )
          schedule <- dplyr::bind_rows(schedule, .new_sched)
          schedule_all <- dplyr::bind_rows(schedule_all, .new_sched)
          log_info(
            "Augmented schedule with %d ESPN live game(s) not in Odds API: %s",
            sum(.missing),
            paste(.espn_keys[.missing], collapse = ", ")
          )
        }
      }
    }
  }

  if (isTRUE(live_mode) && isTRUE(only_live_games)) {
    .status_vals <- if ("game_status" %in% names(schedule)) tolower(as.character(schedule$game_status)) else rep("", nrow(schedule))
    .is_live_flag <- if ("is_live" %in% names(schedule)) {
      !is.na(schedule$is_live) & as.logical(schedule$is_live)
    } else if ("game_status" %in% names(schedule)) {
      .status_vals %in% c("in_progress", "live")
    } else {
      rep(FALSE, nrow(schedule))
    }
    .is_final_flag <- if ("is_finished" %in% names(schedule)) {
      !is.na(schedule$is_finished) & as.logical(schedule$is_finished)
    } else {
      rep(FALSE, nrow(schedule))
    }
    .is_final_flag <- .is_final_flag | .status_vals %in% c("final", "finished", "closed", "completed")
    .commence_ts <- if ("commence_time_utc" %in% names(schedule)) {
      .parse_utc_time_safe(schedule$commence_time_utc)
    } else {
      rep(as.POSIXct(NA), nrow(schedule))
    }
    .now_utc <- as.POSIXct(format(Sys.time(), "%Y-%m-%d %H:%M:%OS", tz = "UTC"), tz = "UTC")
    .started_flag <- !.is_final_flag & !is.na(.commence_ts) & (.commence_ts <= .now_utc)
    .include_live <- !.is_final_flag & (.is_live_flag | .started_flag)
    schedule <- schedule[.include_live, , drop = FALSE]
    if (nrow(schedule) == 0) {
      reason <- sprintf(
        "No in-progress games on requested=%s (schedule date=%s) for live-only scoring.",
        as.character(date), as.character(schedule_date_used)
      )
      log_info(reason)
      return(.empty_score_result(
        schedule = schedule,
        schedule_all = schedule_all,
        team_markets_raw = tibble(),
        status_counts = status_counts,
        requested_date = date,
        schedule_date_used = schedule_date_used,
        availability_reason = reason
      ))
    }
  }

  if (nrow(schedule) == 0 && isTRUE(allow_rollover)) {
    scan_start <- if (!is.na(schedule_date_used) && schedule_date_used > date) schedule_date_used else date
    next_playable <- .find_next_playable_slate(
      start_date = scan_start,
      force_refresh = force_refresh,
      hide_finished = hide_finished,
      live_mode = live_mode,
      lookahead_days = lookahead_days
    )

    if (!is.na(next_playable$date)) {
      schedule_date_used <- as.Date(next_playable$date)
      schedule_all <- next_playable$schedule_all
      schedule <- next_playable$schedule
      status_counts <- next_playable$status_counts
      preloaded_prop_lines <- next_playable$prop_lines
      log_warn(
        "No active games remain for requested=%s; rolling forward %d day(s) to playable slate %s",
        date, next_playable$offset_days, schedule_date_used
      )
      .log_status_counts(status_counts)
    } else {
      reason <- sprintf(
        "No games available. All slates from %s through %s are complete or missing lines.",
        as.Date(scan_start + 1), as.Date(scan_start + lookahead_days)
      )
      log_warn(reason)
      return(.empty_score_result(
        schedule = schedule,
        schedule_all = schedule_all,
        team_markets_raw = tibble(),
        status_counts = status_counts,
        requested_date = date,
        schedule_date_used = schedule_date_used,
        availability_reason = reason
      ))
    }
  }

  log_info("Found %d active game(s) for requested=%s (schedule date=%s)", nrow(schedule), date, schedule_date_used)
  active_event_ids <- unique(as.character(schedule$game_id))
  if ("is_live" %in% names(schedule)) {
    live_ingame_meta$live_games_on_schedule <- as.integer(sum(as.logical(schedule$is_live), na.rm = TRUE))
  }
  if (nrow(schedule) == 0 && !isTRUE(allow_rollover)) {
    reason <- sprintf(
      "No active games remain for requested=%s and allow_rollover=FALSE.",
      as.character(date)
    )
    log_info(reason)
    return(.empty_score_result(
      schedule = schedule,
      schedule_all = schedule_all,
      team_markets_raw = tibble(),
      status_counts = status_counts,
      requested_date = date,
      schedule_date_used = schedule_date_used,
      availability_reason = reason
    ))
  }

  .phase_times$schedule_load <- as.numeric((proc.time() - .pt)[["elapsed"]])

  ## 2) Load props only for active events.
  .pt <- proc.time()
  prop_lines <- preloaded_prop_lines %||% safe_load_lines(
    date = schedule_date_used,
    force_refresh = isTRUE(force_refresh),
    event_ids = active_event_ids,
    allow_empty = isTRUE(live_mode),
    live_mode = isTRUE(live_mode),
    schedule = schedule
  )
  if (is.null(prop_lines)) prop_lines <- tibble()
  prop_lines_loaded_utc <- Sys.time()

  if (!isTRUE(live_mode) && nrow(prop_lines) == 0 && isTRUE(allow_rollover)) {
    line_scan_start <- schedule_date_used
    next_playable <- .find_next_playable_slate(
      start_date = line_scan_start,
      force_refresh = force_refresh,
      hide_finished = hide_finished,
      live_mode = live_mode,
      lookahead_days = lookahead_days
    )
    if (!is.na(next_playable$date)) {
      schedule_date_used <- as.Date(next_playable$date)
      schedule_all <- next_playable$schedule_all
      schedule <- next_playable$schedule
      status_counts <- next_playable$status_counts
      prop_lines <- next_playable$prop_lines
      active_event_ids <- unique(as.character(schedule$game_id))
      log_warn(
        "No game lines available for schedule date %s; rolling forward %d day(s) to playable slate %s",
        as.Date(line_scan_start), next_playable$offset_days, schedule_date_used
      )
      .log_status_counts(status_counts)
    } else {
      reason <- sprintf(
        "No games available. No active slate with lines found from %s through %s.",
        as.Date(line_scan_start + 1), as.Date(line_scan_start + lookahead_days)
      )
      log_warn(reason)
      return(.empty_score_result(
        schedule = schedule,
        schedule_all = schedule_all,
        team_markets_raw = tibble(),
        status_counts = status_counts,
        requested_date = date,
        schedule_date_used = schedule_date_used,
        availability_reason = reason
      ))
    }
  }

  ## Team markets load later (after logs/injuries/rates) to reduce feed age at final render.
  ## Props stay earlier because they participate in playable-slate selection and market-anchored fallbacks.
  team_markets <- tibble()
  team_market_health <- list()
  team_markets_loaded_utc <- as.POSIXct(NA, tz = "UTC")

  ## 3-6a) Heavy historical context (logs/injuries/rates/correlation/opp adjustments)
  season <- nba_season_from_date(schedule_date_used)
  season_start <- as.Date(sprintf("%d-10-01", season - 1))
  logs <- tibble()
  injuries <- tibble(player_id = character(), injury_status = character(), availability = numeric())
  player_rates <- tibble()
  corr_matrix <- diag(3)
  opp_adjustments <- NULL
  data_source <- "unknown"
  attempt_summary <- "none"
  require_logs <- if (exists("REQUIRE_HISTORICAL_LOGS")) isTRUE(REQUIRE_HISTORICAL_LOGS) else TRUE

  cache_ttl <- suppressWarnings(as.numeric(
    runtime_context_cache_ttl_sec %||%
      if (exists("LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS")) LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS else 900
  ))
  if (!is.finite(cache_ttl) || cache_ttl < 0) cache_ttl <- 900
  runtime_context_meta$ttl_sec <- cache_ttl

  cache_key <- sprintf(
    "live_heavy_ctx_%s_%s",
    as.character(schedule_date_used),
    gsub("[^A-Za-z0-9_]+", "_", tolower(as.character(prop_rate_prior_mode %||% "global_minutes_weighted")))
  )
  runtime_context_meta$key <- cache_key
  cached_ctx <- NULL
  if (isTRUE(live_mode) && is.environment(runtime_context_cache) && exists(cache_key, envir = runtime_context_cache, inherits = FALSE)) {
    candidate <- get(cache_key, envir = runtime_context_cache, inherits = FALSE)
    if (is.list(candidate) && isTRUE(all(c("created_at", "schedule_date_used", "season", "logs", "injuries", "player_rates", "corr_matrix") %in% names(candidate)))) {
      age_sec <- as.numeric(difftime(Sys.time(), candidate$created_at, units = "secs"))
      runtime_context_meta$age_sec <- age_sec
      if (is.finite(age_sec) && age_sec <= cache_ttl &&
          identical(as.Date(candidate$schedule_date_used), as.Date(schedule_date_used)) &&
          identical(as.integer(candidate$season), as.integer(season))) {
        cached_ctx <- candidate
        runtime_context_meta$hit <- TRUE
      }
    }
  }
  if (!isTRUE(live_mode) && nrow(prop_lines) == 0 && !isTRUE(allow_rollover)) {
    reason <- sprintf(
      "No game lines available for requested=%s (schedule date=%s) and allow_rollover=FALSE.",
      as.character(date),
      as.character(schedule_date_used)
    )
    log_info(reason)
    return(.empty_score_result(
      schedule = schedule,
      schedule_all = schedule_all,
      team_markets_raw = tibble(),
      status_counts = status_counts,
      requested_date = date,
      schedule_date_used = schedule_date_used,
      availability_reason = reason
    ))
  }

  .phase_times$props_load <- as.numeric((proc.time() - .pt)[["elapsed"]])

  .pt <- proc.time()
  if (!is.null(cached_ctx)) {
    logs <- cached_ctx$logs %||% tibble()
    injuries <- cached_ctx$injuries %||% tibble(player_id = character(), injury_status = character(), availability = numeric())
    player_rates <- cached_ctx$player_rates %||% tibble()
    corr_matrix <- cached_ctx$corr_matrix %||% diag(3)
    opp_adjustments <- cached_ctx$opp_adjustments %||% NULL
    data_source <- as.character(cached_ctx$data_source %||% "historical logs (live cache)")
    attempt_summary <- as.character(cached_ctx$attempt_summary %||% "cached")
    log_info(
      "Using cached live heavy context for %s (age=%.1fs, ttl=%.1fs)",
      schedule_date_used,
      suppressWarnings(as.numeric(runtime_context_meta$age_sec %||% NA_real_)),
      suppressWarnings(as.numeric(runtime_context_meta$ttl_sec %||% NA_real_))
    )
  } else {
    ## Scope timeout to heavy context loading only (not simulation)
    .heavy_tl_active <- FALSE
    if (!is.null(heavy_context_timeout_sec) && is.finite(suppressWarnings(as.numeric(heavy_context_timeout_sec))) &&
        as.numeric(heavy_context_timeout_sec) > 0) {
      setTimeLimit(elapsed = as.numeric(heavy_context_timeout_sec))
      .heavy_tl_active <- TRUE
    }
    logs <- safe_load_player_logs(season_start, schedule_date_used - 1, force_refresh)

    ## 4) Load injuries (Sleeper -> cache -> empty)
    injuries <- safe_load_injuries(schedule_date_used, force_refresh)

    ## 5) Compute player rates
    log_attempts <- attr(logs, "provider_attempts")
    if (is.data.frame(log_attempts) && nrow(log_attempts) > 0) {
      attempt_summary <- log_attempts %>%
        mutate(
          provider = as.character(provider),
          status = as.character(status),
          rows = suppressWarnings(as.integer(rows))
        ) %>%
        transmute(
          part = if_else(
            is.na(rows),
            sprintf("%s:%s", provider, status),
            sprintf("%s:%s(%d)", provider, status, rows)
          )
        ) %>%
        pull(part) %>%
        unique() %>%
        paste(collapse = ", ")
      if (!nzchar(attempt_summary)) attempt_summary <- "none"
    }

    if (nrow(logs) > 0) {
      player_rates <- calc_player_rates(logs, injuries, rate_prior_mode = prop_rate_prior_mode)
      data_source <- "historical logs"
    } else if (isTRUE(require_logs)) {
      reason <- sprintf(
        "Historical logs unavailable after provider attempts (%s). No games available.",
        attempt_summary
      )
      log_error(reason)
      return(.empty_score_result(
        schedule = schedule,
        schedule_all = schedule_all,
        team_markets_raw = team_markets,
        status_counts = status_counts,
        requested_date = date,
        schedule_date_used = schedule_date_used,
        availability_reason = reason
      ))
    } else if (nrow(prop_lines) > 0) {
      log_warn("No historical logs - using market-anchored rates from prop lines")
      player_rates <- build_market_anchored_rates(prop_lines)
      ## Enrich team info from Sleeper injuries (which include team abbreviation)
      if (nrow(injuries) > 0 && "team" %in% names(injuries) &&
          "player_name" %in% names(injuries)) {
        inj_teams <- injuries %>%
          dplyr::select(player_name, inj_team = team) %>%
          filter(!is.na(inj_team), nzchar(inj_team)) %>%
          distinct(player_name, .keep_all = TRUE)
        player_rates <- player_rates %>%
          left_join(inj_teams, by = "player_name") %>%
          mutate(team = coalesce(inj_team, team)) %>%
          dplyr::select(-inj_team)
        log_info("Enriched %d/%d players with team from Sleeper",
                 sum(!is.na(player_rates$team)), nrow(player_rates))
      }
      data_source <- "market-anchored (Odds API)"
    } else {
      log_error("No data available: no historical logs AND no prop lines for requested=%s (schedule date=%s)", date, schedule_date_used)
      return(.empty_score_result(
        schedule = schedule,
        schedule_all = schedule_all,
        team_markets_raw = team_markets,
        status_counts = status_counts,
        requested_date = date,
        schedule_date_used = schedule_date_used,
        availability_reason = "No games available. No playable game lines were returned."
      ))
    }

    ## 6) Estimate global correlation matrix
    corr_matrix <- estimate_correlation_matrix(logs)

    ## 6a) Compute opponent defensive adjustments (B4)
    opp_adjustments <- if (nrow(logs) > 0 && exists("compute_opponent_adjustments", mode = "function")) {
      tryCatch(compute_opponent_adjustments(logs), error = function(e) {
        log_warn("Opponent adjustment failed: %s", conditionMessage(e))
        NULL
      })
    }

    ## Release heavy context timeout before simulation phase
    if (isTRUE(.heavy_tl_active)) {
      setTimeLimit(elapsed = Inf)
      .heavy_tl_active <- FALSE
    }

    if (isTRUE(live_mode) && is.environment(runtime_context_cache)) {
      assign(cache_key, list(
        created_at = Sys.time(),
        schedule_date_used = as.Date(schedule_date_used),
        season = as.integer(season),
        logs = logs,
        injuries = injuries,
        player_rates = player_rates,
        corr_matrix = corr_matrix,
        opp_adjustments = opp_adjustments,
        data_source = data_source,
        attempt_summary = attempt_summary
      ), envir = runtime_context_cache)
      runtime_context_meta$age_sec <- 0
      runtime_context_meta$hit <- FALSE
    }
  }

  ## Align same-day roster/team assignments to current injury feed (Sleeper/ESPN).
  ## This prevents stale historical-team labels from missing players after trades/cuts.
  if (!is.null(injuries) && nrow(injuries) > 0) {
    prop_lines <- .override_teams_from_injuries(prop_lines, injuries, df_label = "prop_lines")
    player_rates <- .override_teams_from_injuries(player_rates, injuries, df_label = "player_rates")
  }

  ## 6b) Detect back-to-backs (B4)
  b2b_info <- if (exists(".build_b2b_info_for_schedule_date", mode = "function")) {
    tryCatch(
      .build_b2b_info_for_schedule_date(
        schedule = schedule_all,
        schedule_date_used = schedule_date_used,
        force_refresh = isTRUE(force_refresh),
        mode = b2b_context_mode
      ),
      error = function(e) NULL
    )
  } else if (exists("detect_back_to_backs", mode = "function")) {
    tryCatch(detect_back_to_backs(schedule), error = function(e) NULL)
  }
  if (is.data.frame(b2b_info) && nrow(b2b_info) > 0) {
    log_info(
      "B2B context (%s): %d/%d team-date rows flagged on %s",
      as.character(b2b_context_mode),
      sum(as.logical(b2b_info$is_b2b), na.rm = TRUE),
      nrow(b2b_info),
      as.character(schedule_date_used)
    )
  }

  ## 7) Print data coverage report
  has_live_games_now <- ("is_live" %in% names(schedule)) && any(as.logical(schedule$is_live), na.rm = TRUE)
  if (!isTRUE(has_live_games_now) && nrow(schedule) > 0) {
    late_active_refresh <- .refresh_active_slate_prop_lines_late(
      prop_lines = prop_lines,
      schedule = schedule,
      schedule_date_used = schedule_date_used,
      active_event_ids = active_event_ids,
      force_refresh = force_refresh,
      live_mode = live_mode
    )
    prop_lines <- late_active_refresh$prop_lines %||% prop_lines
    live_ingame_meta$late_active_prop_refresh_attempted <- isTRUE(late_active_refresh$attempted)
    live_ingame_meta$late_active_prop_refresh_rows <- as.integer(late_active_refresh$refreshed_rows %||% 0L)
    live_ingame_meta$late_active_prop_refresh_message <- as.character(late_active_refresh$message %||% "")
    if (isTRUE(late_active_refresh$attempted)) {
      log_info("Prop refresh (late active-slate): %s", as.character(late_active_refresh$message %||% ""))
    }
  } else {
    live_ingame_meta$late_active_prop_refresh_attempted <- FALSE
    live_ingame_meta$late_active_prop_refresh_rows <- 0L
    live_ingame_meta$late_active_prop_refresh_message <- if (isTRUE(has_live_games_now)) {
      "Skipped active-slate pregame refresh because live games are present (live-specific late refresh path handles in-progress events)."
    } else {
      "No active slate rows available for late active-slate refresh."
    }
  }

  print_data_coverage(schedule, prop_lines, player_rates, schedule_date_used, data_source)
  prop_market_coverage <- .build_prop_market_coverage_breakdown(prop_lines, schedule)
  if (!is.null(prop_market_coverage) && is.list(prop_market_coverage)) {
    log_info(
      "Prop market coverage breakdown (required stats): %d/%d games = %.1f%%",
      as.integer(prop_market_coverage$numerator_games_required %||% 0L),
      as.integer(prop_market_coverage$denominator_games %||% 0L),
      suppressWarnings(as.numeric(prop_market_coverage$coverage_pct %||% NA_real_)) * 100
    )
    if (is.data.frame(prop_market_coverage$backfilled_by_source) &&
        nrow(prop_market_coverage$backfilled_by_source) > 0) {
      bf_msg <- paste(
        sprintf(
          "%s=%d",
          as.character(prop_market_coverage$backfilled_by_source$source),
          as.integer(prop_market_coverage$backfilled_by_source$backfilled_rows)
        ),
        collapse = "; "
      )
      log_info("Prop supplement backfill rows by source: %s", bf_msg)
    }
  }

  ## 7a) Refresh prop lines for in-progress games as late as possible (live panel latency reduction)
  if (isTRUE(live_ingame_enabled) && isTRUE(has_live_games_now)) {
    if (isTRUE(live_mode) && isTRUE(only_live_games)) {
      age_sec <- suppressWarnings(as.numeric(difftime(Sys.time(), prop_lines_loaded_utc, units = "secs")))
      live_ingame_meta$late_prop_refresh_attempted <- FALSE
      live_ingame_meta$late_prop_refresh_rows <- 0L
      live_ingame_meta$late_prop_refresh_message <- sprintf(
        "Skipped late live prop refresh in live-only mode (already fetched once this cycle; age_sec=%.1f).",
        ifelse(is.finite(age_sec), age_sec, NA_real_)
      )
      log_info("%s", as.character(live_ingame_meta$late_prop_refresh_message))
    } else {
      late_refresh <- .refresh_live_event_prop_lines_late(
        prop_lines = prop_lines,
        schedule = schedule,
        schedule_date_used = schedule_date_used,
        force_refresh = force_refresh,
        live_mode = live_mode
      )
      prop_lines <- late_refresh$prop_lines %||% prop_lines
      live_ingame_meta$late_prop_refresh_attempted <- isTRUE(late_refresh$attempted)
      live_ingame_meta$late_prop_refresh_rows <- as.integer(late_refresh$refreshed_rows %||% 0L)
      live_ingame_meta$late_prop_refresh_message <- as.character(late_refresh$message %||% "")
      if (isTRUE(late_refresh$attempted)) {
        log_info("Live prop refresh (late): %s", as.character(late_refresh$message %||% ""))
      }
    }
  } else {
    live_ingame_meta$late_prop_refresh_message <- "No in-progress games for late refresh."
  }

  .phase_times$heavy_context <- as.numeric((proc.time() - .pt)[["elapsed"]])

  ## 7b) Load team markets as late as possible before simulation to minimize feed-age at render.
  .pt <- proc.time()
  team_markets <- if (exists("load_team_markets_multi_source", mode = "function")) {
    tryCatch(
      load_team_markets_multi_source(
        date = schedule_date_used,
        event_ids = active_event_ids,
        schedule = schedule,
        force_refresh = isTRUE(force_refresh),
        live_mode = isTRUE(live_mode)
      ),
      error = function(e) {
        log_warn("Team market load failed: %s", conditionMessage(e))
        tibble()
      }
    )
  } else if (exists("theodds_load_team_markets", mode = "function")) {
    tryCatch(
      theodds_load_team_markets(
        date = schedule_date_used,
        event_ids = active_event_ids,
        force_refresh = isTRUE(force_refresh),
        live_mode = isTRUE(live_mode)
      ),
      error = function(e) {
        log_warn("Team market load failed: %s", conditionMessage(e))
        tibble()
      }
    )
  } else {
    tibble()
  }
  if (is.null(team_markets)) team_markets <- tibble()
  team_markets_loaded_utc <- Sys.time()
  team_market_health <- attr(team_markets, "team_market_health")
  if ((is.null(team_market_health) || length(team_market_health) == 0) &&
      exists("get_team_markets_health", mode = "function")) {
    team_market_health <- tryCatch(get_team_markets_health(), error = function(e) list())
  }
  if (is.null(team_market_health)) team_market_health <- list()

  .phase_times$team_markets <- as.numeric((proc.time() - .pt)[["elapsed"]])

  ## 7c) Build rolling resolved-data side-bias profile for props.
  .pt <- proc.time()
  ## Reuse cached profile when heavy context cache was hit (profile is date-stamped, doesn't change intra-day).
  prop_side_bias_profile <- if (!is.null(cached_ctx) && !is.null(cached_ctx$prop_side_bias_profile)) {
    cached_ctx$prop_side_bias_profile
  } else {
    ## Uses only real resolved walk-forward rows; no synthetic backfills.
    tryCatch(
      .build_prop_side_bias_profile(as_of_date = schedule_date_used),
      error = function(e) {
        log_warn("Prop side-bias profile build failed: %s", conditionMessage(e))
        list(enabled = FALSE, reason = conditionMessage(e), file = NA_character_, rows_used = 0L, bucket = tibble(), stat = tibble())
      }
    )
  }
  if (isTRUE(prop_side_bias_profile$enabled)) {
    log_info(
      "Prop side-bias profile loaded: rows=%d train=%d holdout=%d file=%s reference=%s lookback_days=%d allowed_stats=%s",
      as.integer(prop_side_bias_profile$rows_used %||% 0L),
      as.integer(prop_side_bias_profile$train_rows_used %||% NA_integer_),
      as.integer(prop_side_bias_profile$holdout_rows_used %||% NA_integer_),
      as.character(prop_side_bias_profile$file %||% NA_character_),
      as.character(prop_side_bias_profile$reference_col %||% NA_character_),
      as.integer(prop_side_bias_profile$lookback_days %||% NA_integer_),
      paste(as.character(prop_side_bias_profile$allowed_stats %||% character()), collapse = ",")
    )
  } else {
    log_info(
      "Prop side-bias profile unavailable: %s",
      as.character(prop_side_bias_profile$reason %||% "unavailable")
    )
  }

  ## Store side-bias in runtime context cache for reuse on next cycle.
  if (isTRUE(live_mode) && is.environment(runtime_context_cache) &&
      exists(cache_key, envir = runtime_context_cache, inherits = FALSE)) {
    ctx_obj <- get(cache_key, envir = runtime_context_cache, inherits = FALSE)
    if (is.list(ctx_obj) && is.null(ctx_obj$prop_side_bias_profile)) {
      ctx_obj$prop_side_bias_profile <- prop_side_bias_profile
      assign(cache_key, ctx_obj, envir = runtime_context_cache)
    }
  }

  .phase_times$prop_side_bias <- as.numeric((proc.time() - .pt)[["elapsed"]])

  ## 8) Simulate each game
  .pt <- proc.time()
  results <- list()
  for (g in seq_len(nrow(schedule))) {
    gid  <- schedule$game_id[g]
    home <- schedule$home_team[g]
    away <- schedule$away_team[g]
    log_info("Simulating game %s: %s vs %s", gid, away, home)

    ## Filter players for this game
    game_players <- player_rates %>%
      filter(team %in% c(home, away))

    ## Fallback matching by event_id -> player names
    if (nrow(game_players) == 0 && "event_id" %in% names(prop_lines)) {
      event_player_names <- prop_lines %>%
        filter(event_id == gid) %>%
        pull(player_name) %>%
        unique()
      if (length(event_player_names) > 0) {
        norm_event <- .normalize_name(event_player_names)
        game_players <- player_rates %>%
          filter(.normalize_name(player_name) %in% norm_event)
      }
    }

    if (nrow(game_players) == 0) {
      log_warn("No players found for game %s", gid)
      next
    }

    ## Roster integrity check: verify both teams have minimum active players.
    min_active <- if (exists("MIN_ACTIVE_PLAYERS_PER_TEAM")) {
      suppressWarnings(as.integer(MIN_ACTIVE_PLAYERS_PER_TEAM))
    } else {
      5L
    }
    if (is.na(min_active) || min_active < 1L) min_active <- 5L
    for (.roster_team in c(home, away)) {
      .team_players <- game_players[game_players$team == .roster_team, ]
      .n_active <- if ("injury_status" %in% names(.team_players)) {
        sum(!grepl("out|inactive|suspended|\\bir\\b",
                   tolower(trimws(.team_players$injury_status %||% "")),
                   perl = TRUE), na.rm = TRUE)
      } else {
        nrow(.team_players)
      }
      if (.n_active < min_active) {
        log_warn(
          "Roster integrity: %s has only %d active player(s) (min=%d) for game %s",
          .roster_team, .n_active, min_active, gid
        )
      }
    }

    ## Apply situational adjustments (B4: opponent, home court, B2B)
    if (exists("apply_situational_adjustments", mode = "function")) {
      game_players <- tryCatch(
        apply_situational_adjustments(
          game_players,
          opp_adjustments = opp_adjustments,
          schedule_row = schedule[g, ],
          b2b_info = b2b_info
        ), error = function(e) {
          log_warn("Situational adjustment failed: %s", conditionMessage(e))
          game_players
        })
    }

    ## Enforce team-coherent projected minutes for player props/live sim while
    ## preserving injury-adjusted role proportions. This reduces minute-budget
    ## drift without inventing synthetic outcomes or changing market data.
    if (exists(".allocate_team_minutes_budget_for_props", mode = "function")) {
      game_players <- tryCatch(
        .allocate_team_minutes_budget_for_props(
          game_players,
          mode = prop_minutes_allocator_mode
        ),
        error = function(e) {
          log_warn("Player-minute allocator failed for game %s: %s", gid, conditionMessage(e))
          game_players
        }
      )
    }

    ## Filter prop lines for this game's players
    game_props <- NULL
    if (nrow(prop_lines) > 0) {
      game_players_norm <- game_players %>%
        mutate(.norm_name = .normalize_name(player_name))

      if ("event_id" %in% names(prop_lines) || "game_id" %in% names(prop_lines)) {
        keep <- rep(FALSE, nrow(prop_lines))
        if ("event_id" %in% names(prop_lines)) {
          keep <- keep | (as.character(prop_lines$event_id) == as.character(gid))
        }
        if ("game_id" %in% names(prop_lines)) {
          keep <- keep | (as.character(prop_lines$game_id) == as.character(gid))
        }
        game_props <- prop_lines[keep, , drop = FALSE] %>%
          mutate(.norm_name = .normalize_name(player_name)) %>%
          filter(.norm_name %in% game_players_norm$.norm_name)

        if (nrow(game_props) == 0) {
          fallback_props <- prop_lines %>%
            mutate(.norm_name = .normalize_name(player_name)) %>%
            filter(.norm_name %in% game_players_norm$.norm_name)
          ## Game-scope guard: restrict to current game's teams to prevent
          ## cross-game prop bleed when multiple games share a player name.
          if (nrow(fallback_props) > 0 && "team" %in% names(fallback_props) &&
              length(c(home, away)) == 2) {
            game_teams_norm <- .norm_team_vector(c(home, away))
            team_scope <- fallback_props %>%
              filter(is.na(team) | !nzchar(trimws(team)) |
                     toupper(trimws(team)) %in% game_teams_norm)
            if (nrow(team_scope) > 0) fallback_props <- team_scope
          }
          if (nrow(fallback_props) > 0) {
            log_warn("Prop IDs did not match schedule game %s; using name-based fallback", gid)
            game_props <- fallback_props
          }
        }
      } else {
        game_props <- prop_lines %>%
          mutate(.norm_name = .normalize_name(player_name)) %>%
          filter(.norm_name %in% game_players_norm$.norm_name)
      }

      name_map <- game_players_norm %>%
        dplyr::select(player_id, .norm_name) %>%
        distinct(.norm_name, .keep_all = TRUE)

      game_props <- game_props %>%
        dplyr::select(-any_of("player_id")) %>%
        left_join(name_map, by = ".norm_name") %>%
        dplyr::select(-.norm_name) %>%
        filter(!is.na(player_id))

      ## Enrich props with team from player_rates (P0-2 fix)
      if (nrow(game_props) > 0 && "team" %in% names(game_players)) {
        team_map <- game_players %>%
          dplyr::select(player_id, .team_rate = team) %>%
          distinct(player_id, .keep_all = TRUE)
        game_props <- game_props %>%
          left_join(team_map, by = "player_id") %>%
          mutate(team = if ("team" %in% names(.))
            dplyr::coalesce(
              if (exists(".normalize_runtime_team_abbrev", mode = "function")) {
                .normalize_runtime_team_abbrev(.team_rate)
              } else {
                .team_rate
              },
              ifelse(is.na(team) | !nzchar(team), NA_character_, team)
            ) else .team_rate) %>%
          dplyr::select(-any_of(".team_rate"))
      }

      if (nrow(game_props) > 0) {
        game_props <- game_props %>%
          mutate(
            game_id = as.character(gid),
            event_id = as.character(gid),
            home_team = as.character(home),
            away_team = as.character(away)
          )
        log_info("Matched %d props for game %s", nrow(game_props), gid)
      } else {
        log_debug("No props matched for game %s", gid)
        game_props <- NULL
      }
    }

    ## Sprint 13: Playoff short-rotation clamp. Only takes effect when
    ## is_playoffs(date) == TRUE; no-op during regular season.
    if (exists("apply_playoff_rotation_clamp", mode = "function")) {
      game_players <- tryCatch(
        apply_playoff_rotation_clamp(game_players, date = date),
        error = function(e) {
          log_warn("Playoff rotation clamp failed: %s", conditionMessage(e))
          game_players
        }
      )
    }

    game_team_markets <- if (!is.null(team_markets) && nrow(team_markets) > 0) {
      team_markets %>% filter(event_id == gid | game_id == gid)
    } else {
      tibble()
    }
    game_spread <- NA_real_
    if (nrow(game_team_markets) > 0 && all(c("market_type", "line") %in% names(game_team_markets))) {
      .spreads <- game_team_markets %>%
        filter(grepl("spread", tolower(as.character(market_type)))) %>%
        mutate(.line_abs = abs(suppressWarnings(as.numeric(line)))) %>%
        filter(is.finite(.line_abs))
      if (nrow(.spreads) > 0L) game_spread <- max(.spreads$.line_abs, na.rm = TRUE)
    }

    game_result <- simulate_game_nb(
      player_rates = game_players,
      corr_matrix = corr_matrix,
      prop_lines = game_props,
      calibration_method = CALIBRATION_METHOD,
      n_sim = n_sim,
      prop_side_bias_profile = prop_side_bias_profile,
      game_spread = game_spread
    )

    game_team_markets <- if (!is.null(team_markets) && nrow(team_markets) > 0) {
      team_markets %>% filter(event_id == gid | game_id == gid)
    } else {
      tibble()
    }
    if (nrow(game_team_markets) == 0) {
      message(sprintf("[team_markets] No team market lines for %s vs %s (sources tried: %s)",
                      away, home, paste(if (exists("GAME_LINE_SOURCES")) GAME_LINE_SOURCES else "espn_summary", collapse = ", ")))
    }
    game_result$team_market_probs <- score_team_markets(
      game_result = game_result,
      game_players = game_players,
      team_markets = game_team_markets,
      home_team = home,
      away_team = away
    )
    ## Preserve post-allocator game_players for repricing path (avoids double-counting
    ## minute normalization when score_team_markets is re-invoked with stale player_rates).
    game_result$game_players_post_alloc <- game_players

    if (isTRUE(live_ingame_enabled) && "is_live" %in% names(schedule) && isTRUE(schedule$is_live[g])) {
      live_ingame_meta$live_games_simulated <- as.integer(live_ingame_meta$live_games_simulated %||% 0L) + 1L
      live_game_state <- tibble(
        game_id = gid,
        home_team = home,
        away_team = away,
        home_score = suppressWarnings(as.numeric(schedule$home_score[g] %||% NA_real_)),
        away_score = suppressWarnings(as.numeric(schedule$away_score[g] %||% NA_real_)),
        period = suppressWarnings(as.integer(schedule$period[g] %||% NA_integer_)),
        clock_display = as.character(schedule$clock_display[g] %||% NA_character_),
        seconds_remaining = suppressWarnings(as.numeric(schedule$seconds_remaining[g] %||% NA_real_))
      )

      live_player_state <- tibble()

      ## Check in-memory boxscore cache before network fetch.
      .boxscore_cache_ttl <- if (exists("LIVE_BOXSCORE_CACHE_TTL_SECONDS")) {
        suppressWarnings(as.numeric(LIVE_BOXSCORE_CACHE_TTL_SECONDS))
      } else {
        45
      }
      .boxscore_cache_hit <- FALSE
      if (exists(".live_boxscore_cache", mode = "environment") &&
          is.list(.live_boxscore_cache$entries) &&
          !is.null(.live_boxscore_cache$entries[[gid]])) {
        .bc_entry <- .live_boxscore_cache$entries[[gid]]
        .bc_age <- as.numeric(difftime(Sys.time(), .bc_entry$timestamp, units = "secs"))
        if (is.finite(.bc_age) && .bc_age < .boxscore_cache_ttl) {
          live_player_state <- .bc_entry$data
          .boxscore_cache_hit <- TRUE
        }
      }

      if (!.boxscore_cache_hit) {
        live_boxscore_id_candidates <- unique(as.character(c(
          schedule$official_game_id_nba[g] %||% NA_character_,
          schedule$official_game_id[g] %||% NA_character_,
          gid
        )))
        live_boxscore_id_candidates <- live_boxscore_id_candidates[
          !is.na(live_boxscore_id_candidates) & nzchar(live_boxscore_id_candidates)
        ]
        live_boxscore_id_candidates <- live_boxscore_id_candidates[
          grepl("^\\d{10}$", live_boxscore_id_candidates, perl = TRUE)
        ]

        if (exists("nba_fetch_live_player_boxscore", mode = "function") && length(live_boxscore_id_candidates) > 0L) {
          for (candidate_id in live_boxscore_id_candidates) {
            live_player_state <- tryCatch(
              nba_fetch_live_player_boxscore(candidate_id),
              error = function(e) {
                log_warn("Live boxscore fetch failed for %s: %s", candidate_id, conditionMessage(e))
                tibble()
              }
            )
            if (nrow(as_tibble(live_player_state %||% tibble())) > 0L) {
              if (!identical(as.character(candidate_id), as.character(gid))) {
                log_info("Live boxscore ID remap: schedule game_id=%s -> official_game_id=%s", as.character(gid), as.character(candidate_id))
              }
              break
            }
          }
        }

        if ((is.null(live_player_state) || nrow(as_tibble(live_player_state %||% tibble())) == 0L) &&
            exists("espn_fetch_live_player_boxscore", mode = "function")) {
          espn_candidates <- unique(as.character(c(
            schedule$official_game_id_espn[g] %||% NA_character_,
            schedule$official_game_id[g] %||% NA_character_,
            gid
          )))
          espn_candidates <- espn_candidates[!is.na(espn_candidates) & nzchar(espn_candidates)]
          for (espn_id in espn_candidates) {
            live_player_state <- tryCatch(
              espn_fetch_live_player_boxscore(espn_id),
              error = function(e) tibble()
            )
            if (nrow(as_tibble(live_player_state %||% tibble())) > 0L) {
              log_info("Live boxscore fallback: ESPN summary event=%s", as.character(espn_id))
              break
            }
          }
        }

        ## Store in boxscore cache.
        if (exists(".live_boxscore_cache", mode = "environment") &&
            nrow(as_tibble(live_player_state %||% tibble())) > 0L) {
          .live_boxscore_cache$entries[[gid]] <- list(
            data = live_player_state,
            timestamp = Sys.time()
          )
        }
      }

      live_boxscore_rows <- as.integer(nrow(as_tibble(live_player_state %||% tibble())))
      if (live_boxscore_rows > 0L) {
        log_info("Live boxscore rows for %s: %d%s", gid, live_boxscore_rows,
                 if (.boxscore_cache_hit) " (cached)" else "")
      }

      live_result <- tryCatch(
        simulate_live_game_state(
          player_rates = game_players,
          home_team = home,
          away_team = away,
          game_state = live_game_state,
          prop_lines = game_props,
          team_markets = game_team_markets,
          player_state = live_player_state,
          corr_matrix = corr_matrix,
          n_sim = n_sim,
          prop_side_bias_profile = prop_side_bias_profile
        ),
        error = function(e) {
          log_warn("Live simulation failed for %s: %s", gid, conditionMessage(e))
          list(live_prop_probs = tibble(), live_team_market_probs = tibble(), live_player_summary = tibble(), sim_list = list())
        }
      )

      game_result$live_prop_probs <- live_result$live_prop_probs
      game_result$live_team_market_probs <- live_result$live_team_market_probs
      game_result$live_team_projection <- live_result$live_team_projection %||% tibble()
      game_result$live_player_summary <- live_result$live_player_summary
      game_result$live_seconds_remaining <- live_result$seconds_remaining %||% NA_real_
      game_result$live_boxscore_rows <- as.integer(live_result$player_state_rows %||% live_boxscore_rows %||% 0L)
      game_result$live_boxscore_rows_unique <- as.integer(live_result$player_state_rows_unique %||% live_result$player_state_rows %||% live_boxscore_rows %||% 0L)
      game_result$live_boxscore_available <- isTRUE(live_result$player_state_available)
      game_result$live_prop_blocker_reason <- as.character(live_result$live_prop_blocker_reason %||% NA_character_)
      if (!isTRUE(game_result$live_boxscore_available)) {
        live_ingame_meta$live_boxscore_missing_games <- as.integer(live_ingame_meta$live_boxscore_missing_games %||% 0L) + 1L
        live_ingame_meta$live_boxscore_rows_total <- as.integer(live_ingame_meta$live_boxscore_rows_total %||% 0L) + as.integer(game_result$live_boxscore_rows %||% 0L)
        log_warn("Live player boxscore unavailable/empty for %s; live player props disabled for this game", gid)
      } else {
        live_ingame_meta$live_boxscore_rows_total <- as.integer(live_ingame_meta$live_boxscore_rows_total %||% 0L) + as.integer(game_result$live_boxscore_rows %||% 0L)
      }
    }

    game_result$game_id <- gid
    game_result$home_team <- home
    game_result$away_team <- away
    game_result$game_status <- schedule$game_status[g] %||% NA_character_
    game_result$status_source <- schedule$status_source[g] %||% NA_character_
    game_result$status_updated_utc <- schedule$status_updated_utc[g] %||% NA_character_
    results[[gid]] <- game_result
  }

  log_info("=== Scoring complete: %d games simulated ===", length(results))

  ## Save snapshot
  snapshot_dir <- as.character(snapshot_dir %||% file.path("data", "snapshots"))
  if (!nzchar(snapshot_dir)) snapshot_dir <- file.path("data", "snapshots")
  dir.create(snapshot_dir, showWarnings = FALSE, recursive = TRUE)
  snapshot_file <- file.path(snapshot_dir, sprintf("simulation_results_%s.rds", format(schedule_date_used, "%Y-%m-%d")))
  tryCatch(saveRDS(results, snapshot_file), error = function(e) {
    log_warn("Could not save snapshot: %s", conditionMessage(e))
  })

  team_market_table <- bind_rows(lapply(results, function(g) {
    if (!is.null(g$team_market_probs) && nrow(g$team_market_probs) > 0) g$team_market_probs
  }))
  live_market_table <- bind_rows(lapply(results, function(g) {
    rows <- list()
    if (!is.null(g$live_prop_probs) && nrow(g$live_prop_probs) > 0) rows[[length(rows) + 1]] <- g$live_prop_probs
    if (!is.null(g$live_team_market_probs) && nrow(g$live_team_market_probs) > 0) rows[[length(rows) + 1]] <- g$live_team_market_probs
    if (length(rows) > 0) bind_rows(rows)
  }))
  sgp_recommendations <- tibble()
  if (isTRUE(get0("SGP_ENGINE_ENABLE") %||% FALSE) &&
      exists("build_sgp_recommendations_from_results", mode = "function")) {
    sgp_recommendations <- tryCatch(
      build_sgp_recommendations_from_results(results),
      error = function(e) {
        log_warn("SGP recommendation build failed: %s", conditionMessage(e))
        tibble()
      }
    )
  }
  live_ingame_meta$live_rows <- as.integer(nrow(live_market_table))

  .phase_times$simulation_loop <- as.numeric((proc.time() - .pt)[["elapsed"]])
  .phase_times$total <- as.numeric((proc.time() - .phase_t0)[["elapsed"]])
  log_info(
    "Phase timings (sec): schedule=%.2f props=%.2f heavy_ctx=%.2f team_mkts=%.2f side_bias=%.2f sim=%.2f total=%.2f",
    .phase_times$schedule_load %||% 0, .phase_times$props_load %||% 0,
    .phase_times$heavy_context %||% 0, .phase_times$team_markets %||% 0,
    .phase_times$prop_side_bias %||% 0, .phase_times$simulation_loop %||% 0,
    .phase_times$total %||% 0
  )

  list(
    results = results,
    schedule = schedule,
    schedule_all = schedule_all,
    active_event_ids = active_event_ids,
    injuries = injuries,
    late_news_meta = if (exists("build_late_news_meta", mode = "function")) {
      tryCatch(build_late_news_meta(NULL, injuries, schedule = schedule, now_utc = Sys.time()),
               error = function(e) list())
    } else list(),
    player_logs = logs,
    player_rates = player_rates,
    prop_lines = prop_lines,
    prop_lines_loaded_utc = format(prop_lines_loaded_utc, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    team_markets_loaded_utc = format(team_markets_loaded_utc, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    team_market_table = team_market_table,
    live_market_table = live_market_table,
    sgp_recommendations = sgp_recommendations,
    live_ingame_meta = live_ingame_meta,
    team_markets_raw = team_markets,
    team_market_health = team_market_health,
    prop_excluded_rows = if (exists("get_odds_api_prop_exclusions", mode = "function")) get_odds_api_prop_exclusions() else tibble(),
    prop_freshness = if (exists("get_odds_api_prop_freshness", mode = "function")) get_odds_api_prop_freshness() else list(),
    prop_market_coverage = prop_market_coverage,
    status_counts = status_counts,
    requested_date = date,
    schedule_date_used = schedule_date_used,
    availability_reason = NA_character_,
    phase_times_sec = .phase_times,
    runtime_context_cache = runtime_context_meta,
    prop_side_bias_profile_meta = list(
      enabled = isTRUE(prop_side_bias_profile$enabled),
      reason = as.character(prop_side_bias_profile$reason %||% ""),
      file = as.character(prop_side_bias_profile$file %||% NA_character_),
      rows_used = as.integer(prop_side_bias_profile$rows_used %||% 0L),
      train_rows_used = as.integer(prop_side_bias_profile$train_rows_used %||% NA_integer_),
      holdout_rows_used = as.integer(prop_side_bias_profile$holdout_rows_used %||% NA_integer_),
      reference_col = as.character(prop_side_bias_profile$reference_col %||% NA_character_),
      lookback_days = as.integer(prop_side_bias_profile$lookback_days %||% NA_integer_),
      allowed_stats = as.character(prop_side_bias_profile$allowed_stats %||% character()),
      guard = as_tibble(prop_side_bias_profile$guard %||% tibble()),
      generated_utc = as.character(prop_side_bias_profile$generated_utc %||% NA_character_)
    )
  )
}


