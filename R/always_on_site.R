## =============================================================================
## Always-On NBA Site Runtime
## =============================================================================
## Purpose:
## - Build continuously refreshed snapshot payloads for the website.
## - Apply QA gating before publishing latest snapshot artifacts.
## - Serve JSON endpoints + HTML shell via a lightweight HTTP server.
## =============================================================================

suppressPackageStartupMessages({
  library(tibble)
  library(dplyr)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

## Cache hygiene: prune old injury and ESPN log cache files to prevent disk bloat
nba_prune_cache_files <- function(cache_dir = file.path("data", "cache"),
                                   injury_max_days = 30L,
                                   espn_log_max_days = 90L) {
  now <- Sys.time()
  pruned <- 0L

  ## Injury files
  inj_files <- list.files(cache_dir, pattern = "^injuries_.*\\.rds$", full.names = TRUE)
  for (f in inj_files) {
    age_days <- as.numeric(difftime(now, file.mtime(f), units = "days"))
    if (!is.na(age_days) && age_days > injury_max_days) {
      tryCatch({ file.remove(f); pruned <- pruned + 1L }, error = function(e) NULL)
    }
  }

  ## ESPN log cache
  espn_dir <- file.path(cache_dir, "espn_logs")
  if (dir.exists(espn_dir)) {
    espn_files <- list.files(espn_dir, pattern = "\\.rds$", full.names = TRUE)
    for (f in espn_files) {
      age_days <- as.numeric(difftime(now, file.mtime(f), units = "days"))
      if (!is.na(age_days) && age_days > espn_log_max_days) {
        tryCatch({ file.remove(f); pruned <- pruned + 1L }, error = function(e) NULL)
      }
    }
  }

  ## Clean up .tmp files from atomic writes that were interrupted
  tmp_files <- list.files("output", pattern = "\\.tmp$", full.names = TRUE)
  for (f in tmp_files) {
    age_hours <- as.numeric(difftime(now, file.mtime(f), units = "hours"))
    if (!is.na(age_hours) && age_hours > 1) {
      tryCatch({ file.remove(f); pruned <- pruned + 1L }, error = function(e) NULL)
    }
  }

  invisible(pruned)
}

nba_bool_env <- function(name, default = FALSE) {
  raw <- tolower(trimws(Sys.getenv(name, unset = "")))
  if (!nzchar(raw)) return(isTRUE(default))
  raw %in% c("1", "true", "yes", "y", "on")
}

nba_int_env <- function(name, default = 0L, min_value = NULL) {
  v <- suppressWarnings(as.integer(Sys.getenv(name, unset = "")))
  if (is.na(v)) v <- as.integer(default)
  if (!is.null(min_value) && !is.na(v) && v < min_value) v <- as.integer(min_value)
  v
}

nba_num_env <- function(name, default = NA_real_, min_value = NULL, max_value = NULL) {
  v <- suppressWarnings(as.numeric(Sys.getenv(name, unset = "")))
  if (is.na(v)) v <- suppressWarnings(as.numeric(default))
  if (!is.null(min_value) && !is.na(v) && v < min_value) v <- min_value
  if (!is.null(max_value) && !is.na(v) && v > max_value) v <- max_value
  v
}

nba_now_utc <- function() {
  format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}

nba_parse_utc <- function(x) {
  vals <- as.character(x)
  out <- as.POSIXct(rep(NA_real_, length(vals)), origin = "1970-01-01", tz = "UTC")
  for (i in seq_along(vals)) {
    v <- trimws(vals[[i]] %||% "")
    if (!nzchar(v) || toupper(v) %in% c("NA", "NULL")) next
    out[[i]] <- tryCatch(
      suppressWarnings(as.POSIXct(
        v,
        tz = "UTC",
        tryFormats = c(
          "%Y-%m-%dT%H:%M:%OSZ",
          "%Y-%m-%dT%H:%M:%S%z",
          "%Y-%m-%d %H:%M:%OS",
          "%Y-%m-%d %H:%M:%S"
        )
      )),
      error = function(e) as.POSIXct(NA_real_, origin = "1970-01-01", tz = "UTC")
    )
  }
  out
}

nba_is_parseable_utc <- function(x) {
  !is.na(nba_parse_utc(x))
}

nba_extract_results_payload <- function(obj) {
  if (!is.list(obj)) stop("Results payload must be a list.")
  if (all(c("results", "schedule") %in% names(obj))) return(obj)
  if ("results" %in% names(obj) && is.list(obj$results) &&
      all(c("results", "schedule") %in% names(obj$results))) {
    return(obj$results)
  }
  stop("Could not extract results payload with expected fields.")
}

nba_safe_load_latest_results <- function(results_rds_path = file.path("output", "full_results_latest.rds")) {
  if (!file.exists(results_rds_path)) {
    return(list(ok = FALSE, message = sprintf("Missing results RDS: %s", results_rds_path), data = NULL))
  }
  data <- tryCatch(readRDS(results_rds_path), error = function(e) NULL)
  if (is.null(data)) {
    return(list(ok = FALSE, message = sprintf("Failed reading results RDS: %s", results_rds_path), data = NULL))
  }
  list(ok = TRUE, message = "ok", data = data)
}

nba_site_cache_dir <- function() {
  if (exists("nba_cache_dir", mode = "function")) {
    root <- tryCatch(nba_cache_dir(), error = function(e) NULL)
    if (is.character(root) && length(root) == 1L && nzchar(root)) return(root)
  }
  if (exists(".nba_cache_root", mode = "function")) {
    root <- tryCatch(.nba_cache_root(), error = function(e) NULL)
    if (is.character(root) && length(root) == 1L && nzchar(root)) return(root)
  }
  root <- get0("NBA_CACHE_DIR", envir = .GlobalEnv, inherits = TRUE, ifnotfound = NULL)
  if (is.character(root) && length(root) == 1L && nzchar(root)) return(root)
  env_root <- Sys.getenv("NBA_CACHE_DIR", unset = "")
  if (nzchar(env_root)) return(env_root)
  file.path("data", "cache")
}

nba_maybe_force_injury_refresh <- function(run_date,
                                           output_dir = "output",
                                           interval_minutes = NULL) {
  d <- as.Date(run_date)
  if (is.na(d)) {
    return(list(due = FALSE, forced = FALSE, reason = "invalid_run_date"))
  }
  interval <- suppressWarnings(as.integer(
    interval_minutes %||%
      get0("ALWAYS_ON_INJURY_REFRESH_MINUTES", envir = .GlobalEnv, inherits = TRUE, ifnotfound = 30L)
  ))
  if (is.na(interval) || interval < 1L) interval <- 30L

  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)
  state_file <- file.path(output_dir, "injury_refresh_latest.rds")
  now_utc <- as.POSIXct(Sys.time(), tz = "UTC")

  st <- if (file.exists(state_file)) tryCatch(readRDS(state_file), error = function(e) list()) else list()
  last_refresh <- tryCatch(
    {
      parsed <- nba_parse_utc(st$last_refresh_utc %||% NA_character_)
      if (length(parsed) == 0) as.POSIXct(NA_real_, origin = "1970-01-01", tz = "UTC") else parsed[[1]]
    },
    error = function(e) as.POSIXct(NA_real_, origin = "1970-01-01", tz = "UTC")
  )
  last_date <- suppressWarnings(as.Date(st$run_date %||% NA_character_))

  due_by_time <- is.na(last_refresh) || as.numeric(difftime(now_utc, last_refresh, units = "mins")) >= interval
  due_by_date <- is.na(last_date) || last_date != d
  due <- isTRUE(due_by_time) || isTRUE(due_by_date)

  cache_file <- file.path(nba_site_cache_dir(), sprintf("injuries_%s.rds", format(d, "%Y-%m-%d")))
  forced <- FALSE
  if (isTRUE(due) && file.exists(cache_file)) {
    forced <- isTRUE(tryCatch(unlink(cache_file, force = TRUE) == 0L, error = function(e) FALSE))
  }
  if (isTRUE(due)) {
    tryCatch(
      .atomic_save_rds(
        list(
          run_date = as.character(d),
          last_refresh_utc = format(now_utc, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
          forced = isTRUE(forced),
          cache_file = cache_file,
          interval_minutes = as.integer(interval)
        ),
        state_file
      ),
      error = function(e) NULL
    )
  }

  list(
    due = isTRUE(due),
    forced = isTRUE(forced),
    run_date = as.character(d),
    cache_file = cache_file,
    state_file = state_file,
    interval_minutes = as.integer(interval)
  )
}

nba_american_to_decimal_safe <- function(odds) {
  v <- suppressWarnings(as.numeric(odds))
  if (exists("american_to_decimal", mode = "function")) {
    return(suppressWarnings(as.numeric(american_to_decimal(v))))
  }
  out <- rep(NA_real_, length(v))
  ok <- !is.na(v) & is.finite(v) & v != 0
  neg <- ok & v < 0
  pos <- ok & v > 0
  out[neg] <- 1 + 100 / abs(v[neg])
  out[pos] <- 1 + v[pos] / 100
  out
}

nba_implied_prob_safe <- function(odds) {
  v <- suppressWarnings(as.numeric(odds))
  if (exists("odds_to_implied_probability", mode = "function")) {
    return(suppressWarnings(as.numeric(odds_to_implied_probability(v))))
  }
  if (exists("american_to_probability", mode = "function")) {
    return(suppressWarnings(as.numeric(american_to_probability(v))))
  }
  out <- rep(NA_real_, length(v))
  ok <- !is.na(v) & is.finite(v) & v != 0
  neg <- ok & v < 0
  pos <- ok & v > 0
  out[neg] <- abs(v[neg]) / (abs(v[neg]) + 100)
  out[pos] <- 100 / (v[pos] + 100)
  out
}

nba_expected_value_units <- function(prob, odds) {
  p <- suppressWarnings(as.numeric(prob))
  dec <- nba_american_to_decimal_safe(odds)
  out <- rep(NA_real_, length(p))
  ok <- !is.na(p) & !is.na(dec) & is.finite(dec)
  out[ok] <- p[ok] * (dec[ok] - 1) - (1 - p[ok])
  out
}

nba_format_american_odds <- function(odds) {
  if (exists(".format_american_odds_display", mode = "function")) {
    return(.format_american_odds_display(odds))
  }
  v <- suppressWarnings(as.numeric(odds))
  out <- rep("", length(v))
  ok <- !is.na(v) & is.finite(v)
  rounded <- round(v[ok], 0)
  txt <- as.character(as.integer(rounded))
  txt[rounded > 0] <- paste0("+", txt[rounded > 0])
  out[ok] <- txt
  out
}

nba_display_timestamp <- function(x) {
  out <- as.character(x %||% "")
  out[is.na(out) | !nzchar(trimws(out))] <- "missing"
  out
}

nba_sanitize_text <- function(x) {
  if (exists(".sanitize_display_text", mode = "function")) {
    return(.sanitize_display_text(x))
  }
  out <- as.character(x %||% "")
  out[is.na(out)] <- ""
  out <- gsub("\\b[0-9a-f]{24,64}\\b", "[id]", out, perl = TRUE)
  out <- gsub("\\b(?:evt|event|game|gid|ply|player|team)[_-]?[0-9a-f]{8,}\\b", "[id]", out, ignore.case = TRUE, perl = TRUE)
  out <- trimws(gsub("\\s+", " ", out))
  out[out == "[id]"] <- ""
  out
}

nba_drop_id_columns <- function(df) {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(as_tibble(df))
  out <- as_tibble(df)
  cols <- names(out)
  drop <- cols[grepl("(^|_)id$", cols, ignore.case = TRUE)]
  if (length(drop) > 0) out <- out %>% dplyr::select(-all_of(drop))
  out
}

nba_apply_staleness_coherence <- function(df, last_col = "last_update_utc", stale_col = "is_stale") {
  if (is.null(df) || !is.data.frame(df)) return(as_tibble(df))
  out <- as_tibble(df)
  if (!last_col %in% names(out)) out[[last_col]] <- NA_character_
  if (!stale_col %in% names(out)) out[[stale_col]] <- NA
  if (!"timestamp_missing" %in% names(out)) out$timestamp_missing <- NA
  if (!"age_minutes" %in% names(out)) out$age_minutes <- NA_real_
  if (exists(".cohere_stale_fields", mode = "function")) {
    coh <- .cohere_stale_fields(out[[last_col]], out[[stale_col]])
    out[[last_col]] <- coh$last_update_utc
    out[[stale_col]] <- coh$is_stale
  } else {
    lu <- trimws(as.character(out[[last_col]] %||% NA_character_))
    lu[lu %in% c("", "NA", "NULL", "null")] <- NA_character_
    st <- as.logical(out[[stale_col]])
    st_final <- ifelse(is.na(st), !nba_is_parseable_utc(lu), st | !nba_is_parseable_utc(lu))
    out[[last_col]] <- lu
    out[[stale_col]] <- as.logical(st_final)
  }

  lu <- trimws(as.character(out[[last_col]] %||% NA_character_))
  lu[lu %in% c("", "NA", "NULL", "null")] <- NA_character_
  ts <- nba_parse_utc(lu)
  age <- suppressWarnings(as.numeric(difftime(Sys.time(), ts, units = "mins")))
  ts_missing <- !nba_is_parseable_utc(lu)
  ts_missing_existing <- as.logical(out$timestamp_missing)
  ts_missing_final <- ifelse(is.na(ts_missing_existing), ts_missing, ts_missing_existing | ts_missing)
  st <- as.logical(out[[stale_col]])
  force_missing_stale <- if (exists("PROP_MISSING_TIMESTAMP_FORCE_STALE")) {
    isTRUE(PROP_MISSING_TIMESTAMP_FORCE_STALE)
  } else {
    FALSE
  }
  st_final <- if (isTRUE(force_missing_stale)) {
    ifelse(is.na(st), ts_missing_final, st | ts_missing_final)
  } else {
    ifelse(is.na(st), ts_missing, st)
  }

  out[[last_col]] <- lu
  out[[stale_col]] <- as.logical(st_final)
  out$timestamp_missing <- as.logical(ts_missing_final)
  out$age_minutes <- suppressWarnings(as.numeric(age))
  out
}

nba_sanitize_display_df <- function(df) {
  if (is.null(df) || !is.data.frame(df)) return(as_tibble(df))
  out <- nba_drop_id_columns(df)
  if (nrow(out) == 0) return(out)
  char_cols <- names(out)[vapply(out, is.character, logical(1))]
  if (length(char_cols) > 0) {
    out <- out %>% mutate(across(all_of(char_cols), nba_sanitize_text))
  }
  out
}

nba_collect_tables <- function(results_payload) {
  if (!exists(".collect_player_table", mode = "function")) stop("Missing renderer helper .collect_player_table")
  if (!exists("build_team_market_table", mode = "function")) stop("Missing renderer helper build_team_market_table")
  if (!exists(".collect_live_table", mode = "function")) stop("Missing renderer helper .collect_live_table")

  player_tbl <- .collect_player_table(results_payload)
  team_tbl <- build_team_market_table(results_payload$team_market_table %||% tibble())
  live_tbl <- .collect_live_table(results_payload)

  list(
    player = nba_apply_staleness_coherence(player_tbl, "last_update_utc", "is_stale"),
    team = nba_apply_staleness_coherence(team_tbl, "last_update_utc", "is_stale"),
    live = nba_apply_staleness_coherence(live_tbl, "last_update_utc", "is_stale")
  )
}

nba_player_rows_long <- function(player_tbl) {
  if (is.null(player_tbl) || nrow(player_tbl) == 0) return(tibble())
  pt <- as_tibble(player_tbl)
  if (!"matchup" %in% names(pt)) pt$matchup <- NA_character_
  if (!"player_name" %in% names(pt)) pt$player_name <- NA_character_
  if (!"team" %in% names(pt)) pt$team <- NA_character_
  if (!"game_status" %in% names(pt)) pt$game_status <- NA_character_
  if (!"bookmaker" %in% names(pt)) pt$bookmaker <- NA_character_
  if (!"last_update_utc" %in% names(pt)) pt$last_update_utc <- NA_character_
  if (!"is_stale" %in% names(pt)) pt$is_stale <- NA
  if (!"timestamp_missing" %in% names(pt)) pt$timestamp_missing <- NA
  if (!"age_minutes" %in% names(pt)) pt$age_minutes <- NA_real_
  if (!"stat_type" %in% names(pt)) pt$stat_type <- NA_character_
  if (!"line" %in% names(pt)) pt$line <- NA_real_
  if (!"odds_over" %in% names(pt)) pt$odds_over <- NA_real_
  if (!"odds_under" %in% names(pt)) pt$odds_under <- NA_real_
  if (!"market_prob_over" %in% names(pt)) pt$market_prob_over <- NA_real_
  if (!"market_prob_under" %in% names(pt)) pt$market_prob_under <- NA_real_
  if (!"ev_over" %in% names(pt)) pt$ev_over <- NA_real_
  if (!"ev_under" %in% names(pt)) pt$ev_under <- NA_real_
  if (!"prob_over" %in% names(pt)) pt$prob_over <- NA_real_
  if (!"prob_under" %in% names(pt)) pt$prob_under <- NA_real_
  if (!"prob_over_cal" %in% names(pt)) pt$prob_over_cal <- NA_real_
  if (!"blended_prob_over" %in% names(pt)) pt$blended_prob_over <- NA_real_
  if (!"blended_prob_under" %in% names(pt)) pt$blended_prob_under <- NA_real_
  if (!"prob_over_recal" %in% names(pt)) pt$prob_over_recal <- NA_real_
  if (!"prob_under_recal" %in% names(pt)) pt$prob_under_recal <- NA_real_
  if (!"injury_status" %in% names(pt)) pt$injury_status <- "Active"
  if (!"stake_units_over" %in% names(pt)) pt$stake_units_over <- NA_real_
  if (!"stake_usd_over" %in% names(pt)) pt$stake_usd_over <- NA_real_
  if (!"stake_units_under" %in% names(pt)) pt$stake_units_under <- NA_real_
  if (!"stake_usd_under" %in% names(pt)) pt$stake_usd_under <- NA_real_

  over <- pt %>%
    transmute(
      matchup = as.character(matchup),
      player_name = as.character(player_name),
      team = as.character(team),
      stat_type = tolower(as.character(stat_type)),
      side = "over",
      line = suppressWarnings(as.numeric(line)),
      odds = suppressWarnings(as.numeric(odds_over %||% NA_real_)),
      market_prob = suppressWarnings(as.numeric(market_prob_over %||% NA_real_)),
      model_prob = suppressWarnings(as.numeric(dplyr::coalesce(prob_over_recal, blended_prob_over, prob_over_cal, prob_over))),
      ev = suppressWarnings(as.numeric(ev_over %||% NA_real_)),
      edge = suppressWarnings(as.numeric(dplyr::coalesce(prob_over_recal, blended_prob_over, prob_over_cal, prob_over) - (market_prob_over %||% NA_real_))),
      stake_units = suppressWarnings(as.numeric(stake_units_over)),
      stake_usd = suppressWarnings(as.numeric(stake_usd_over)),
      bookmaker = as.character(bookmaker),
      last_update_utc = as.character(last_update_utc),
      is_stale = as.logical(is_stale),
      timestamp_missing = as.logical(timestamp_missing),
      age_minutes = suppressWarnings(as.numeric(age_minutes)),
      game_status = as.character(game_status),
      injury_status = as.character(injury_status)
    )
  under <- pt %>%
    transmute(
      matchup = as.character(matchup),
      player_name = as.character(player_name),
      team = as.character(team),
      stat_type = tolower(as.character(stat_type)),
      side = "under",
      line = suppressWarnings(as.numeric(line)),
      odds = suppressWarnings(as.numeric(odds_under %||% NA_real_)),
      market_prob = suppressWarnings(as.numeric(market_prob_under %||% NA_real_)),
      model_prob = suppressWarnings(as.numeric(dplyr::coalesce(prob_under_recal, blended_prob_under, prob_under))),
      ev = suppressWarnings(as.numeric(ev_under %||% NA_real_)),
      edge = suppressWarnings(as.numeric(dplyr::coalesce(prob_under_recal, blended_prob_under, prob_under) - (market_prob_under %||% NA_real_))),
      stake_units = suppressWarnings(as.numeric(stake_units_under)),
      stake_usd = suppressWarnings(as.numeric(stake_usd_under)),
      bookmaker = as.character(bookmaker),
      last_update_utc = as.character(last_update_utc),
      is_stale = as.logical(is_stale),
      timestamp_missing = as.logical(timestamp_missing),
      age_minutes = suppressWarnings(as.numeric(age_minutes)),
      game_status = as.character(game_status),
      injury_status = as.character(injury_status)
    )

  bind_rows(over, under) %>%
    filter(!is.na(line), !is.na(odds)) %>%
    mutate(
      odds_display = nba_format_american_odds(odds),
      last_update_utc = nba_display_timestamp(last_update_utc),
      is_stale = as.logical(is_stale)
    ) %>%
    nba_sanitize_display_df() %>%
    arrange(desc(ev))
}

nba_team_rows <- function(team_tbl) {
  if (is.null(team_tbl) || nrow(team_tbl) == 0) return(tibble())
  tt <- as_tibble(team_tbl)
  if (!"home_team" %in% names(tt)) tt$home_team <- NA_character_
  if (!"away_team" %in% names(tt)) tt$away_team <- NA_character_
  if (!"market_type" %in% names(tt)) tt$market_type <- NA_character_
  if (!"side" %in% names(tt)) tt$side <- NA_character_
  if (!"line" %in% names(tt)) tt$line <- NA_real_
  if (!"odds" %in% names(tt)) tt$odds <- NA_real_
  if (!"market_prob" %in% names(tt)) tt$market_prob <- NA_real_
  if (!"blended_prob" %in% names(tt) && "model_prob" %in% names(tt)) tt$blended_prob <- tt$model_prob
  if (!"blended_prob" %in% names(tt)) tt$blended_prob <- NA_real_
  if (!"model_prob" %in% names(tt) && "blended_prob" %in% names(tt)) tt$model_prob <- tt$blended_prob
  if (!"model_prob" %in% names(tt)) tt$model_prob <- NA_real_
  if (!"raw_model_prob" %in% names(tt)) tt$raw_model_prob <- NA_real_
  if (!"ev" %in% names(tt)) tt$ev <- NA_real_
  if (!"edge" %in% names(tt)) tt$edge <- NA_real_
  if (!"bookmaker" %in% names(tt)) tt$bookmaker <- NA_character_
  if (!"last_update_utc" %in% names(tt)) tt$last_update_utc <- NA_character_
  if (!"is_stale" %in% names(tt)) tt$is_stale <- NA
  if (!"timestamp_missing" %in% names(tt)) tt$timestamp_missing <- NA
  if (!"age_minutes" %in% names(tt)) tt$age_minutes <- NA_real_
  if (!"raw_implied_prob" %in% names(tt)) tt$raw_implied_prob <- NA_real_
  if (!"no_vig_prob" %in% names(tt)) tt$no_vig_prob <- NA_real_
  if (!"final_market_prob" %in% names(tt)) tt$final_market_prob <- NA_real_
  if (!"vig_unknown" %in% names(tt)) tt$vig_unknown <- NA
  if (!"stake_units" %in% names(tt)) tt$stake_units <- NA_real_
  if (!"stake_usd" %in% names(tt)) tt$stake_usd <- NA_real_

  tt %>%
    transmute(
      matchup = sprintf("%s @ %s", as.character(away_team), as.character(home_team)),
      market_type = tolower(as.character(market_type)),
      side = tolower(as.character(side)),
      line = suppressWarnings(as.numeric(line)),
      odds = suppressWarnings(as.numeric(odds)),
      raw_implied_prob = suppressWarnings(as.numeric(raw_implied_prob)),
      no_vig_prob = suppressWarnings(as.numeric(no_vig_prob)),
      final_market_prob = suppressWarnings(as.numeric(final_market_prob)),
      market_prob = suppressWarnings(as.numeric(market_prob)),
      raw_model_prob = suppressWarnings(as.numeric(raw_model_prob)),
      model_prob = suppressWarnings(as.numeric(blended_prob)),
      blended_prob = suppressWarnings(as.numeric(blended_prob)),
      ev = suppressWarnings(as.numeric(ev)),
      edge = suppressWarnings(as.numeric(edge)),
      stake_units = suppressWarnings(as.numeric(stake_units)),
      stake_usd = suppressWarnings(as.numeric(stake_usd)),
      vig_unknown = as.logical(vig_unknown),
      bookmaker = as.character(bookmaker),
      last_update_utc = as.character(last_update_utc),
      is_stale = as.logical(is_stale),
      timestamp_missing = as.logical(timestamp_missing),
      age_minutes = suppressWarnings(as.numeric(age_minutes))
    ) %>%
    mutate(
      odds_display = nba_format_american_odds(odds),
      last_update_utc = nba_display_timestamp(last_update_utc)
    ) %>%
    nba_sanitize_display_df() %>%
    arrange(desc(ev))
}

nba_live_rows <- function(live_tbl) {
  if (is.null(live_tbl) || nrow(live_tbl) == 0) return(tibble())
  lt <- as_tibble(live_tbl)
  if (!"bookmaker" %in% names(lt)) lt$bookmaker <- NA_character_
  if (!"last_update_utc" %in% names(lt)) lt$last_update_utc <- NA_character_
  if (!"is_stale" %in% names(lt)) lt$is_stale <- NA
  if (!"timestamp_missing" %in% names(lt)) lt$timestamp_missing <- NA
  if (!"age_minutes" %in% names(lt)) lt$age_minutes <- NA_real_
  if (!"player_name" %in% names(lt)) lt$player_name <- NA_character_
  if (!"stat_type" %in% names(lt)) lt$stat_type <- NA_character_
  if (!"model_prob" %in% names(lt) && "blended_prob" %in% names(lt)) lt$model_prob <- lt$blended_prob

  lt %>%
    transmute(
      matchup = as.character(matchup),
      live_type = as.character(live_type %||% NA_character_),
      market_type = tolower(as.character(market_type %||% NA_character_)),
      player_name = as.character(player_name %||% NA_character_),
      stat_type = tolower(as.character(stat_type %||% NA_character_)),
      side = tolower(as.character(side %||% NA_character_)),
      line = suppressWarnings(as.numeric(line %||% NA_real_)),
      odds = suppressWarnings(as.numeric(odds %||% NA_real_)),
      market_prob = suppressWarnings(as.numeric(market_prob %||% NA_real_)),
      model_prob = suppressWarnings(as.numeric(model_prob %||% NA_real_)),
      ev = suppressWarnings(as.numeric(ev %||% NA_real_)),
      edge = suppressWarnings(as.numeric(edge %||% NA_real_)),
      current_value = suppressWarnings(as.numeric(current_value %||% NA_real_)),
      period = suppressWarnings(as.integer(period %||% NA_integer_)),
      seconds_remaining = suppressWarnings(as.numeric(seconds_remaining %||% NA_real_)),
      bookmaker = as.character(bookmaker),
      last_update_utc = as.character(last_update_utc),
      is_stale = as.logical(is_stale),
      timestamp_missing = as.logical(timestamp_missing),
      age_minutes = suppressWarnings(as.numeric(age_minutes))
    ) %>%
    mutate(
      odds_display = nba_format_american_odds(odds),
      last_update_utc = nba_display_timestamp(last_update_utc)
    ) %>%
    nba_sanitize_display_df() %>%
    arrange(desc(ev))
}

nba_best_recommendations <- function(player_tbl, team_tbl, live_tbl, publish_policy, sgp_rows = tibble()) {
  if (!exists(".build_recommendation_table", mode = "function")) {
    return(list(
      rows = tibble(),
      raw_rows = tibble(),
      best_rows = tibble(),
      portfolio_note = "",
      summary = list(candidate_rows = 0L, selected_rows = 0L)
    ))
  }
  raw_recs <- .build_recommendation_table(
    player_table = player_tbl,
    team_table = team_tbl,
    live_table = live_tbl,
    execution_enabled = isTRUE(publish_policy$recommendations_enabled %||% publish_policy$execution_enabled %||% FALSE),
    staking_enabled = isTRUE(publish_policy$staking_enabled %||% FALSE),
    disabled_markets = publish_policy$disabled_markets %||% tibble(game_id = character(), market_key = character())
  )
  sgp_tbl <- as_tibble(sgp_rows %||% tibble())
  if (nrow(sgp_tbl) > 0L) {
    raw_recs <- bind_rows(as_tibble(raw_recs %||% tibble()), sgp_tbl)
  }
  if (is.null(raw_recs) || nrow(raw_recs) == 0) {
    return(list(
      rows = tibble(),
      raw_rows = tibble(),
      best_rows = tibble(),
      portfolio_note = "",
      summary = list(candidate_rows = 0L, selected_rows = 0L)
    ))
  }
  portfolio <- if (exists(".build_recommendation_portfolio", mode = "function")) {
    .build_recommendation_portfolio(raw_recs, top_n = 12L)
  } else {
    list(
      rows = raw_recs %>% slice_head(n = 12L),
      note = "",
      summary = list(candidate_rows = as.integer(nrow(raw_recs)), selected_rows = as.integer(min(12L, nrow(raw_recs))))
    )
  }
  format_rec_rows <- function(df) {
    as_tibble(df %||% tibble()) %>%
      mutate(
        odds_display = nba_format_american_odds(odds),
        last_update_utc = nba_display_timestamp(last_update_utc)
      ) %>%
      nba_sanitize_display_df()
  }
  format_machine_rows <- function(df) {
    as_tibble(df %||% tibble()) %>%
      mutate(
        odds_display = nba_format_american_odds(odds),
        last_update_utc = nba_display_timestamp(last_update_utc)
      )
  }
  list(
    rows = format_rec_rows(raw_recs),
    raw_rows = format_rec_rows(raw_recs),
    raw_rows_machine = format_machine_rows(raw_recs),
    best_rows = format_rec_rows(portfolio$rows %||% tibble()),
    best_rows_machine = format_machine_rows(portfolio$rows %||% tibble()),
    portfolio_note = as.character(portfolio$note %||% ""),
    summary = portfolio$summary %||% list(candidate_rows = as.integer(nrow(raw_recs)), selected_rows = as.integer(nrow(portfolio$rows %||% tibble())))
  )
}

nba_snapshot_source_cycle_utc <- function(results_payload, fallback = nba_now_utc()) {
  meta <- results_payload$meta %||% list()
  candidates <- c(
    as.character(meta$run_timestamp_utc %||% NA_character_),
    as.character(meta$score_completed_utc %||% NA_character_),
    as.character(meta$report_render_ts_utc %||% NA_character_),
    as.character(meta$lines_refetch_ts_utc %||% NA_character_),
    as.character(meta$lines_fetch_ts_utc %||% NA_character_),
    as.character(fallback %||% NA_character_)
  )
  candidates <- candidates[!is.na(candidates) & nzchar(candidates)]
  if (length(candidates) == 0L) return(as.character(fallback %||% nba_now_utc()))
  candidates[[1]]
}

nba_snapshot_age_seconds <- function(generated_utc, reference_utc) {
  gen <- nba_parse_utc(generated_utc %||% NA_character_)
  ref <- nba_parse_utc(reference_utc %||% NA_character_)
  if (length(gen) == 0L || length(ref) == 0L || is.na(gen[[1]]) || is.na(ref[[1]])) return(NA_real_)
  as.numeric(difftime(gen[[1]], ref[[1]], units = "secs"))
}

nba_snapshot_is_stale <- function(snapshot,
                                  max_age_seconds = nba_int_env("MAX_LKG_AGE_SECONDS", 7200L, min_value = 60L),
                                  now = Sys.time()) {
  meta_age <- suppressWarnings(as.numeric(snapshot$meta$snapshot_age_seconds %||% NA_real_))
  if (is.finite(meta_age)) return(meta_age > as.numeric(max_age_seconds))
  gen <- nba_parse_utc(snapshot$meta$generated_utc %||% NA_character_)
  if (length(gen) == 0L || is.na(gen[[1]])) return(NA)
  age_sec <- as.numeric(difftime(now, gen[[1]], units = "secs"))
  is.finite(age_sec) && age_sec > as.numeric(max_age_seconds)
}

nba_snapshot_cycle_id <- function(active_slate_date, source_cycle_utc, generated_utc = nba_now_utc()) {
  slate <- gsub("[^0-9]", "", as.character(active_slate_date %||% "unknown"))
  source_ts <- gsub("[^0-9TZ]", "", as.character(source_cycle_utc %||% generated_utc %||% nba_now_utc()))
  paste0(ifelse(nzchar(slate), slate, "unknown"), "_", ifelse(nzchar(source_ts), source_ts, format(Sys.time(), "%Y%m%dT%H%M%SZ", tz = "UTC")))
}

nba_latest_backtest_metrics <- function(backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results")) {
  out <- list(
    file = NA_character_,
    rows = 0L,
    resolved_rows = 0L,
    resolved_non_push = 0L,
    resolved_span_days = 0L,
    push_rate = NA_real_,
    ece = NA_real_,
    cal_slope = NA_real_,
    cal_intercept = NA_real_,
    clv_delta = NA_real_
  )
  if (is.null(backtest_dir) || !dir.exists(backtest_dir)) return(out)
  files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0) return(out)
  finfo <- file.info(files)
  latest <- rownames(finfo)[order(finfo$mtime, decreasing = TRUE)][1]
  bt <- tryCatch(utils::read.csv(latest, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(bt) || !is.data.frame(bt) || nrow(bt) == 0) return(out)
  out$file <- latest
  out$rows <- as.integer(nrow(bt))

  date_col <- if ("game_date" %in% names(bt)) "game_date" else if ("date" %in% names(bt)) "date" else NA_character_
  pred_col <- NA_character_
  for (nm in c("blended_prob_over", "prob_over_recal", "prob_over_cal", "prob_over")) {
    if (nm %in% names(bt)) {
      pred_col <- nm
      break
    }
  }
  if (!"actual_over" %in% names(bt)) return(out)

  work <- bt %>%
    mutate(
      .date = if (!is.na(date_col)) as.Date(.data[[date_col]]) else as.Date(NA),
      .actual = suppressWarnings(as.numeric(actual_over)),
      .push = if ("actual_push" %in% names(bt)) suppressWarnings(as.integer(actual_push)) else 0L,
      .pred = if (!is.na(pred_col)) suppressWarnings(as.numeric(.data[[pred_col]])) else NA_real_,
      .mkt = if ("market_prob_over" %in% names(bt)) suppressWarnings(as.numeric(market_prob_over)) else NA_real_
    ) %>%
    filter(!is.na(.actual), .actual %in% c(0, 1))

  out$resolved_rows <- as.integer(nrow(work))
  non_push <- work %>% filter(is.na(.push) | .push != 1L)
  out$resolved_non_push <- as.integer(nrow(non_push))
  out$push_rate <- if (nrow(work) > 0) suppressWarnings(as.numeric((nrow(work) - nrow(non_push)) / nrow(work))) else NA_real_
  if (nrow(non_push) > 0 && any(!is.na(non_push$.date))) {
    dmin <- suppressWarnings(min(non_push$.date, na.rm = TRUE))
    dmax <- suppressWarnings(max(non_push$.date, na.rm = TRUE))
    if (is.finite(as.numeric(dmin)) && is.finite(as.numeric(dmax))) {
      out$resolved_span_days <- as.integer(as.numeric(dmax - dmin) + 1L)
    }
  }

  valid <- non_push %>% filter(!is.na(.pred), !is.na(.actual))
  if (nrow(valid) > 0) {
    p <- pmin(pmax(valid$.pred, 1e-6), 1 - 1e-6)
    y <- valid$.actual
    bins <- cut(p, breaks = seq(0, 1, by = 0.1), include.lowest = TRUE)
    tab <- tibble(p = p, y = y, bin = bins) %>%
      group_by(bin) %>%
      summarise(n = n(), p_mean = mean(p), y_mean = mean(y), .groups = "drop")
    out$ece <- suppressWarnings(as.numeric(sum((tab$n / sum(tab$n)) * abs(tab$p_mean - tab$y_mean), na.rm = TRUE)))
    if (length(unique(y)) > 1 && nrow(valid) >= 50) {
      fit <- tryCatch(stats::glm(y ~ qlogis(p), family = stats::binomial()), error = function(e) NULL)
      if (!is.null(fit)) {
        cf <- suppressWarnings(as.numeric(stats::coef(fit)))
        if (length(cf) >= 2) {
          out$cal_intercept <- cf[1]
          out$cal_slope <- cf[2]
        }
      }
    }
    if (".mkt" %in% names(valid)) {
      out$clv_delta <- suppressWarnings(as.numeric(mean(valid$.pred - valid$.mkt, na.rm = TRUE)))
    }
  }
  out
}

nba_provider_health <- function(results_payload, props_rows, team_rows) {
  prop_updates <- tibble()
  if (!is.null(props_rows) && nrow(props_rows) > 0 && all(c("bookmaker", "last_update_utc", "is_stale") %in% names(props_rows))) {
    prop_updates <- props_rows %>%
      mutate(
        bookmaker = tolower(as.character(bookmaker %||% "")),
        .ts = nba_parse_utc(last_update_utc)
      ) %>%
      filter(nzchar(bookmaker)) %>%
      group_by(bookmaker) %>%
      summarise(
        rows = as.integer(n()),
        last_update_utc = if (all(is.na(.ts))) NA_character_ else format(max(.ts, na.rm = TRUE), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
        stale_rate = suppressWarnings(as.numeric(mean(as.logical(is_stale), na.rm = TRUE))),
        .groups = "drop"
      ) %>%
      arrange(desc(rows))
  }

  tm_health <- results_payload$team_market_health %||% list()
  team_domain_disabled <- isTRUE(tm_health$domain_disabled) ||
    (!is.na(suppressWarnings(as.integer(tm_health$primary_status %||% NA_integer_))) &&
       suppressWarnings(as.integer(tm_health$primary_status %||% NA_integer_)) == 401L)
  list(
    player_props = prop_updates,
    team_markets = list(
      domain_disabled = isTRUE(team_domain_disabled),
      requested_date = as.character(tm_health$requested_date %||% NA_character_),
      primary_source = as.character(tm_health$primary_source %||% NA_character_),
      selected_source = as.character(tm_health$selected_source %||% NA_character_),
      attempted_sources = as.character(tm_health$attempted_sources %||% character()),
      source_rows = tm_health$source_rows %||% list(),
      recovery_reason = as.character(tm_health$recovery_reason %||% NA_character_),
      available = isTRUE(tm_health$available),
      status = as.character(tm_health$status %||% NA_character_),
      severity = as.character(tm_health$severity %||% NA_character_),
      primary_status = suppressWarnings(as.integer(tm_health$primary_status %||% NA_integer_)),
      detail = as.character(tm_health$detail %||% tm_health$reason %||% NA_character_),
      rows = as.integer(if (is.null(team_rows)) 0L else nrow(team_rows))
    )
  )
}

nba_live_message <- function(results_payload, live_rows) {
  if (!is.null(live_rows) && nrow(live_rows) > 0) return("")
  if (exists(".live_empty_state_message", mode = "function")) {
    return(.live_empty_state_message(results_payload))
  }
  "No live games detected."
}

nba_recommended_poll_seconds <- function(is_live) {
  pregame <- nba_int_env("UPDATE_INTERVAL_PREGAME", default = 300L, min_value = 60L)
  live <- nba_int_env("UPDATE_INTERVAL_LIVE", default = 20L, min_value = 10L)
  if (isTRUE(is_live)) live else pregame
}

nba_build_snapshot <- function(results_payload, run_date = Sys.Date(), output_dir = "output") {
  rp <- nba_extract_results_payload(results_payload)
  run_date <- as.Date(run_date)
  tables <- nba_collect_tables(rp)

  props_rows <- nba_player_rows_long(tables$player)
  team_rows <- nba_team_rows(tables$team)
  live_rows <- nba_live_rows(tables$live)

  policy <- rp$publish_policy %||% list(
    state = rp$publish_state %||% "C",
    execution_enabled = rp$execution_enabled %||% FALSE,
    staking_enabled = rp$staking_enabled %||% FALSE,
    recommendations_enabled = rp$recommendations_enabled %||% FALSE,
    execution_gate_reasons = character(),
    structural_reasons = character(),
    dq_rows = tibble(),
    governance_rows = tibble(),
    team_market_domain_disabled = FALSE,
    retraining_pending_due_span = FALSE
  )
  if (is.null(policy$state)) policy$state <- rp$publish_state %||% "C"
  execution_enabled <- isTRUE(policy$execution_enabled %||% rp$execution_enabled %||% FALSE)
  staking_enabled <- isTRUE(policy$staking_enabled %||% rp$staking_enabled %||% FALSE)
  recommendations_enabled <- isTRUE(policy$recommendations_enabled %||% rp$recommendations_enabled %||% execution_enabled)

  sgp_rows <- as_tibble(rp$sgp_recommendations %||% tibble())
  recs <- nba_best_recommendations(tables$player, tables$team, tables$live, policy,
                                   sgp_rows = sgp_rows)
  rec_rows <- as_tibble(recs$rows %||% tibble())
  rec_best_rows <- as_tibble(recs$best_rows %||% tibble())
  source_cycle_utc <- nba_snapshot_source_cycle_utc(rp, fallback = nba_now_utc())
  generated_utc <- nba_now_utc()
  cycle_id <- nba_snapshot_cycle_id(rp$schedule_date_used %||% run_date, source_cycle_utc, generated_utc = generated_utc)
  snapshot_age_seconds <- nba_snapshot_age_seconds(generated_utc, source_cycle_utc)
  if (isTRUE(get0("CLV_TRACKING_ENABLED") %||% FALSE) &&
      exists("clv_append_closing_lines", mode = "function")) {
    tryCatch(clv_append_closing_lines(tables$player, now_utc = generated_utc), error = function(e) NULL)
  }
  rec_best_rows_clv <- as_tibble(recs$best_rows_machine %||% rec_best_rows %||% tibble())
  if (isTRUE(get0("CLV_TRACKING_ENABLED") %||% FALSE) &&
      exists("clv_write_log", mode = "function") && nrow(rec_best_rows_clv) > 0L) {
    tryCatch(clv_write_log(rec_best_rows_clv, cycle_id = cycle_id, now_utc = generated_utc), error = function(e) NULL)
  }
  schedule_tbl <- as_tibble(rp$schedule %||% tibble())
  is_live <- nrow(live_rows) > 0 ||
    (nrow(schedule_tbl) > 0 && "game_status" %in% names(schedule_tbl) &&
       any(tolower(as.character(schedule_tbl$game_status)) %in% c("in progress", "live"), na.rm = TRUE))

  next_games <- if (exists("get_next_games_et", mode = "function")) {
    tryCatch(as_tibble(get_next_games_et(days_ahead = 1L)), error = function(e) tibble())
  } else {
    tibble()
  }

  backtest <- nba_latest_backtest_metrics()
  providers <- nba_provider_health(rp, props_rows, team_rows)
  publish_reasons <- unique(c(as.character(policy$structural_reasons %||% character()), as.character(policy$execution_gate_reasons %||% character())))
  late_news_meta <- rp$late_news_meta %||% list(
    late_news_refresh_reason = NULL,
    late_news_flip_events = tibble(),
    usage_reallocation_applied = tibble(),
    minutes_to_tipoff_utc = NA_real_
  )

  postgame_payload <- rp$postgame_accuracy %||% list()
  if ((is.null(postgame_payload$status) || !nzchar(as.character(postgame_payload$status %||% ""))) &&
      exists("postgame_load_latest_accuracy_bundle", mode = "function")) {
    postgame_payload <- tryCatch(
      postgame_load_latest_accuracy_bundle(output_dir = output_dir),
      error = function(e) list(status = "unavailable", message = conditionMessage(e))
    )
  }
  postgame_summary <- as_tibble(postgame_payload$summary %||% tibble())
  postgame_team <- as_tibble(postgame_payload$team_summary %||% tibble())
  postgame_player <- as_tibble(postgame_payload$player_summary %||% tibble())
  postgame_worst <- as_tibble(postgame_payload$worst_misses %||% tibble())
  postgame_diag <- as_tibble(postgame_payload$diagnostics %||% tibble())
  postgame_model_comp <- as_tibble(postgame_payload$model_comparison %||% tibble())
  postgame_model_paired <- as_tibble(postgame_payload$model_paired %||% tibble())
  postgame_roi <- as_tibble(postgame_payload$roi_by_decile %||% tibble())
  postgame_pk <- as_tibble(postgame_payload$precision_at_k %||% tibble())
  postgame_status <- as.character(postgame_payload$status %||% "unavailable")
  postgame_message <- as.character(postgame_payload$message %||% "")
  postgame_run_date <- as.character(postgame_payload$run_date %||% NA_character_)
  postgame_low_accuracy <- isTRUE(postgame_payload$low_accuracy)

  ## Sprint 13: team scoring distribution vs market (KS-based diagnostic).
  team_distribution_per_team <- tibble()
  team_distribution_summary <- list()
  if (exists("validate_all_team_distributions", mode = "function")) {
    team_distribution_per_team <- tryCatch(
      validate_all_team_distributions(rp$results %||% list(), slate_date = run_date),
      error = function(e) tibble()
    )
    if (nrow(team_distribution_per_team) > 0L) {
      team_distribution_summary <- tryCatch(
        summarize_team_distribution_validation(team_distribution_per_team),
        error = function(e) list()
      )
    }
  }

  snapshot <- list(
    meta = list(
      generated_utc = generated_utc,
      cycle_id = cycle_id,
      source_cycle_utc = as.character(source_cycle_utc %||% NA_character_),
      snapshot_age_seconds = suppressWarnings(as.numeric(snapshot_age_seconds)),
      audit_cycle_id = cycle_id,
      run_date = as.character(run_date),
      active_slate_date = as.character(rp$schedule_date_used %||% run_date),
      requested_date = as.character(rp$requested_date %||% run_date),
      publish_state = as.character(policy$state %||% "C"),
      publish_reasons = publish_reasons,
      execution_enabled = isTRUE(execution_enabled),
      staking_enabled = isTRUE(staking_enabled),
      recommendations_enabled = isTRUE(recommendations_enabled),
      model_verdict = as.character(policy$model_verdict %||% ifelse(identical(as.character(policy$state %||% "C"), "A"), "TRADE", ifelse(identical(as.character(policy$state %||% "C"), "C"), "BLOCK", "WATCH"))),
      staking_block_reasons = as.character(paste(unique(policy$staking_block_reasons %||% policy$execution_gate_reasons %||% character()), collapse = " | ")),
      raw_probability_defect_count = as.integer(policy$raw_probability_defect_count %||% 0L),
      blocked_segment_count = as.integer(policy$blocked_segment_count %||% 0L),
      team_market_domain_disabled = isTRUE(policy$team_market_domain_disabled %||% FALSE),
      retraining_pending_due_span = isTRUE(policy$retraining_pending_due_span %||% FALSE),
      n_games = as.integer(length(rp$results %||% list())),
      n_props = as.integer(nrow(props_rows)),
      n_team_markets = as.integer(nrow(team_rows)),
      n_recommendations_raw = as.integer(nrow(rec_rows)),
      n_recommendations_best = as.integer(nrow(rec_best_rows)),
      n_live = as.integer(nrow(live_rows)),
      is_live = isTRUE(is_live),
      recommended_poll_seconds = as.integer(nba_recommended_poll_seconds(is_live)),
      availability_reason = as.character(rp$availability_reason %||% NA_character_),
      next_games = next_games,
      providers = providers,
      backtest = backtest,
      postgame_status = postgame_status,
      postgame_message = postgame_message,
      postgame_run_date = postgame_run_date,
      postgame_low_accuracy = isTRUE(postgame_low_accuracy),
      late_news_refresh_reason = late_news_meta$late_news_refresh_reason %||% NULL,
      late_news_flip_events = late_news_meta$late_news_flip_events %||% tibble(),
      usage_reallocation_applied = late_news_meta$usage_reallocation_applied %||% tibble(),
      minutes_to_tipoff_utc = suppressWarnings(as.numeric(late_news_meta$minutes_to_tipoff_utc %||% NA_real_)),
      referee_crews = rp$referee_crews %||% list(),
      blowout_discount_applied = isTRUE(any(suppressWarnings(as.numeric(props_rows$blowout_damp %||% 0)) > 0, na.rm = TRUE)),
      sgp_engine_enabled = isTRUE(get0("SGP_ENGINE_ENABLE") %||% FALSE),
      clv_logging_enabled = isTRUE(get0("CLV_TRACKING_ENABLED") %||% FALSE),
      coverage_pct = as.numeric(policy$coverage_pct %||% NA_real_),
      benchmark_pct = as.numeric(policy$benchmark_pct %||% NA_real_),
      coverage_tbl = as_tibble(policy$coverage_tbl %||% policy$coverage_by_game %||% tibble())
    ),
    coverage = list(
      by_game = as_tibble(policy$coverage_tbl %||% policy$coverage_by_game %||% tibble()),
      pct = as.numeric(policy$coverage_pct %||% NA_real_),
      benchmark_pct = as.numeric(policy$benchmark_pct %||% NA_real_),
      partial_game_ids = as.character(policy$partial_game_ids %||% character())
    ),
    providers = providers,
    recommendations = list(
      rows = rec_rows,
      raw_rows = rec_rows,
      best_rows = rec_best_rows,
      rows_sgp = sgp_rows,
      portfolio_note = as.character(recs$portfolio_note %||% ""),
      summary = recs$summary %||% list()
    ),
    props = list(rows = props_rows),
    teams = list(
      rows = team_rows,
      domain_disabled = isTRUE(policy$team_market_domain_disabled %||% FALSE),
      message = as.character((providers$team_markets$detail %||% "") %||% ""),
      source_health = providers$team_markets %||% list()
    ),
    live = list(
      rows = live_rows,
      message = nba_live_message(rp, live_rows)
    ),
    accuracy = list(
      status = postgame_status,
      message = postgame_message,
      run_date = postgame_run_date,
      low_accuracy = isTRUE(postgame_low_accuracy),
      summary = postgame_summary,
      team_summary = postgame_team,
      player_summary = postgame_player,
      worst_misses = postgame_worst,
      diagnostics = postgame_diag,
      model_comparison = postgame_model_comp,
      model_paired = postgame_model_paired,
      roi_by_decile = postgame_roi,
      precision_at_k = postgame_pk,
      team_distribution = list(
        per_team = team_distribution_per_team,
        summary = team_distribution_summary
      )
    ),
    qa = list(ok = TRUE, checks = tibble(), failures = character())
  )
  snapshot
}

nba_add_check <- function(checks, name, pass, detail, severity = "critical") {
  bind_rows(
    checks,
    tibble(
      check = as.character(name),
      status = if (isTRUE(pass)) "PASS" else "FAIL",
      detail = as.character(detail %||% ""),
      severity = as.character(severity %||% "critical")
    )
  )
}

## Sprint 18: EV skew governance check
## Detects imbalanced over/under +EV recommendations and mean blended P(over) deviation.
.check_ev_skew <- function(df, label, checks) {
  if (is.null(df) || nrow(df) == 0) {
    return(nba_add_check(checks, paste0(label, "_ev_skew"), TRUE, "no rows", "warning"))
  }

  min_props <- as.integer(get0("SKEW_MIN_PROPS_FOR_GATE") %||% 30L)
  max_ratio <- as.numeric(get0("SKEW_MAX_OVER_UNDER_RATIO") %||% 2.5)
  warn_ratio <- as.numeric(get0("SKEW_WARN_OVER_UNDER_RATIO") %||% 1.8)
  max_dev <- as.numeric(get0("SKEW_MAX_MEAN_PROB_DEVIATION") %||% 0.06)

  ev_col <- if ("ev" %in% names(df)) "ev" else NULL
  side_col <- if ("side" %in% names(df)) "side" else NULL
  prob_col <- intersect(c("blended_prob", "model_prob"), names(df))
  prob_col <- if (length(prob_col) > 0) prob_col[1] else NULL

  ## Count +EV overs vs unders
  n_over_ev <- 0L
  n_under_ev <- 0L
  if (!is.null(ev_col) && !is.null(side_col)) {
    ev_vals <- suppressWarnings(as.numeric(df[[ev_col]]))
    sides <- tolower(as.character(df[[side_col]]))
    n_over_ev <- sum(ev_vals > 0 & sides == "over", na.rm = TRUE)
    n_under_ev <- sum(ev_vals > 0 & sides == "under", na.rm = TRUE)
  }

  n_total_ev <- n_over_ev + n_under_ev
  ratio <- if (min(n_over_ev, n_under_ev) > 0) {
    max(n_over_ev, n_under_ev) / min(n_over_ev, n_under_ev)
  } else {
    ## One-sided or zero EV — ratio is undefined, don't gate
    1.0
  }

  ## Mean blended P(over) deviation
  mean_prob <- NA_real_
  prob_dev <- 0

  if (!is.null(prob_col)) {
    over_rows <- if (!is.null(side_col)) tolower(as.character(df[[side_col]])) == "over" else rep(TRUE, nrow(df))
    pvals <- suppressWarnings(as.numeric(df[[prob_col]][over_rows]))
    mean_prob <- mean(pvals, na.rm = TRUE)
    if (is.finite(mean_prob)) prob_dev <- abs(mean_prob - 0.50)
  }

  ## Evaluate
  detail_str <- sprintf("n_over_ev=%d n_under_ev=%d ratio=%.2f mean_prob=%.3f",
                         n_over_ev, n_under_ev, ratio, mean_prob %||% NA_real_)

  if (n_total_ev >= min_props && (ratio > max_ratio || prob_dev > max_dev)) {
    checks <- nba_add_check(checks, paste0(label, "_ev_skew"), FALSE, detail_str, "critical")
  } else if (n_total_ev >= min_props && ratio > warn_ratio) {
    checks <- nba_add_check(checks, paste0(label, "_ev_skew"), TRUE, paste0("WARN: ", detail_str), "warning")
  } else {
    checks <- nba_add_check(checks, paste0(label, "_ev_skew"), TRUE, detail_str, "warning")
  }
  checks
}

nba_snapshot_qa <- function(snapshot, ev_tol = 1e-3) {
  checks <- tibble(check = character(), status = character(), detail = character(), severity = character())

  props <- as_tibble(snapshot$props$rows %||% tibble())
  teams <- as_tibble(snapshot$teams$rows %||% tibble())
  live <- as_tibble(snapshot$live$rows %||% tibble())
  meta <- snapshot$meta %||% list()
  tm_provider <- meta$providers$team_markets %||% list()

  check_prob_bounds <- function(df, label) {
    if (is.null(df) || nrow(df) == 0) return(nba_add_check(checks, paste0(label, "_prob_bounds"), TRUE, "no rows", "critical"))
    cols <- intersect(c("market_prob", "model_prob"), names(df))
    if (length(cols) == 0) return(nba_add_check(checks, paste0(label, "_prob_bounds"), TRUE, "no prob columns", "critical"))
    bad <- 0L
    for (nm in cols) {
      v <- suppressWarnings(as.numeric(df[[nm]]))
      bad <- bad + sum(!is.na(v) & (v < 0 | v > 1), na.rm = TRUE)
    }
    nba_add_check(checks, paste0(label, "_prob_bounds"), bad == 0L, sprintf("bad_cells=%d", bad), "critical")
  }

  check_prob_open_interval <- function(df, label) {
    if (is.null(df) || nrow(df) == 0) return(nba_add_check(checks, paste0(label, "_prob_open_interval"), TRUE, "no rows", "warning"))
    cols <- intersect(c("market_prob", "model_prob"), names(df))
    if (length(cols) == 0) return(nba_add_check(checks, paste0(label, "_prob_open_interval"), TRUE, "no prob columns", "warning"))
    hard <- 0L
    for (nm in cols) {
      v <- suppressWarnings(as.numeric(df[[nm]]))
      hard <- hard + sum(!is.na(v) & (v <= 0 | v >= 1), na.rm = TRUE)
    }
    nba_add_check(checks, paste0(label, "_prob_open_interval"), hard == 0L, sprintf("boundary_cells=%d", hard), "warning")
  }

  check_market_prob_vs_odds <- function(df, label, group_cols = character()) {
    if (is.null(df) || nrow(df) == 0) {
      return(nba_add_check(checks, paste0(label, "_market_prob_vs_odds"), TRUE, "no rows", "critical"))
    }
    if (!all(c("odds", "market_prob") %in% names(df))) {
      return(nba_add_check(checks, paste0(label, "_market_prob_vs_odds"), TRUE, "missing odds/market_prob", "critical"))
    }

    work <- as_tibble(df) %>%
      mutate(
        odds = suppressWarnings(as.numeric(odds)),
        market_prob = suppressWarnings(as.numeric(market_prob)),
        .imp = nba_implied_prob_safe(odds)
      )

    # Basic sanity: positive American odds should not map to >50% market probability.
    bad_sign <- sum(!is.na(work$odds) & work$odds >= 100 & !is.na(work$market_prob) & work$market_prob > 0.5, na.rm = TRUE)

    # Pairwise no-vig consistency for two-way markets.
    pair_bad <- 0L
    common_group <- intersect(group_cols, names(work))
    if ("side" %in% names(work) && length(common_group) > 0) {
      pair <- work %>%
        mutate(side = tolower(as.character(side))) %>%
        group_by(across(all_of(common_group))) %>%
        mutate(
          .n_side = dplyr::n_distinct(side[!is.na(side)]),
          .sum_imp = sum(.imp, na.rm = TRUE),
          .exp_mkt = ifelse(.sum_imp > 0, .imp / .sum_imp, NA_real_)
        ) %>%
        ungroup()
      pair_bad <- sum(
        pair$.n_side >= 2 &
          !is.na(pair$.exp_mkt) &
          !is.na(pair$market_prob) &
          abs(pair$market_prob - pair$.exp_mkt) > 0.03,
        na.rm = TRUE
      )
    }

    total_bad <- as.integer(bad_sign + pair_bad)
    nba_add_check(
      checks,
      paste0(label, "_market_prob_vs_odds"),
      total_bad == 0L,
      sprintf("bad_sign=%d pair_bad=%d", as.integer(bad_sign), as.integer(pair_bad)),
      "critical"
    )
  }

  checks <- check_prob_bounds(props, "props")
  checks <- check_prob_bounds(teams, "teams")
  checks <- check_prob_bounds(live, "live")
  checks <- check_prob_open_interval(props, "props")
  checks <- check_prob_open_interval(teams, "teams")
  checks <- check_prob_open_interval(live, "live")
  checks <- check_market_prob_vs_odds(
    props,
    "props",
    group_cols = c("matchup", "player_name", "stat_type", "line", "bookmaker")
  )
  checks <- check_market_prob_vs_odds(
    teams,
    "teams",
    group_cols = c("matchup", "market_type", "line", "bookmaker")
  )
  checks <- check_market_prob_vs_odds(
    live,
    "live",
    group_cols = c("matchup", "market_type", "player_name", "stat_type", "line", "bookmaker")
  )

  cycle_id <- as.character(meta$cycle_id %||% "")
  audit_cycle_id <- as.character(meta$audit_cycle_id %||% "")
  source_cycle_utc <- as.character(meta$source_cycle_utc %||% "")
  meta_present <- nzchar(cycle_id) || nzchar(audit_cycle_id) || nzchar(source_cycle_utc) || nzchar(as.character(meta$generated_utc %||% ""))
  meta_ok <- if (!meta_present) {
    TRUE
  } else {
    nzchar(cycle_id) && nzchar(audit_cycle_id) &&
      identical(cycle_id, audit_cycle_id) &&
      nba_is_parseable_utc(meta$generated_utc %||% NA_character_) &&
      nba_is_parseable_utc(source_cycle_utc)
  }
  checks <- nba_add_check(
    checks,
    "snapshot_cycle_metadata",
    meta_ok,
    sprintf(
      "cycle_id=%s audit_cycle_id=%s generated_utc=%s source_cycle_utc=%s",
      cycle_id %||% "",
      audit_cycle_id %||% "",
      as.character(meta$generated_utc %||% ""),
      source_cycle_utc
    ),
    "critical"
  )

  snap_stale <- nba_snapshot_is_stale(snapshot)
  checks <- nba_add_check(
    checks,
    "snapshot_staleness",
    if (!nzchar(as.character(meta$generated_utc %||% ""))) TRUE else !isTRUE(snap_stale),
    sprintf(
      "generated_utc=%s stale=%s max_age_seconds=%d",
      as.character(meta$generated_utc %||% ""),
      as.character(isTRUE(snap_stale)),
      nba_int_env("MAX_LKG_AGE_SECONDS", 7200L, min_value = 60L)
    ),
    "critical"
  )

  odds_bad <- 0L
  for (df in list(props, teams, live)) {
    if (!all(c("odds", "odds_display") %in% names(df)) || nrow(df) == 0) next
    odds_num <- suppressWarnings(as.numeric(df$odds))
    disp <- as.character(df$odds_display %||% "")
    odds_bad <- odds_bad + sum(!is.na(odds_num) & odds_num > 0 & !grepl("^\\+", disp), na.rm = TRUE)
  }
  checks <- nba_add_check(checks, "odds_sign_display", odds_bad == 0L, sprintf("bad_rows=%d", odds_bad), "critical")

  ev_bad <- 0L
  for (df in list(props, teams, live)) {
    if (!all(c("odds", "ev") %in% names(df)) || nrow(df) == 0) next
    prob_vec <- if ("blended_prob" %in% names(df)) {
      suppressWarnings(as.numeric(df$blended_prob))
    } else if ("model_prob" %in% names(df)) {
      suppressWarnings(as.numeric(df$model_prob))
    } else {
      rep(NA_real_, nrow(df))
    }
    ## [Sprint 33] Edge-clamp prob and EV-clamp output to match pipeline
    .max_pe <- if (exists("MAX_PROP_EDGE")) MAX_PROP_EDGE else 0.08
    .max_ev <- if (exists("MAX_DISPLAY_EV")) MAX_DISPLAY_EV else 0.12
    mkt_prob <- if ("market_prob" %in% names(df)) suppressWarnings(as.numeric(df$market_prob)) else rep(NA_real_, length(prob_vec))
    prob_clamped <- ifelse(!is.na(mkt_prob),
      pmin(pmax(prob_vec, mkt_prob - .max_pe), mkt_prob + .max_pe), prob_vec)
    calc <- nba_expected_value_units(prob_clamped, df$odds)
    calc <- pmin(pmax(calc, -.max_ev), .max_ev)
    ev <- suppressWarnings(as.numeric(df$ev))
    ev <- pmin(pmax(ev, -.max_ev), .max_ev)
    ev_bad <- ev_bad + sum(!is.na(calc) & !is.na(ev) & abs(calc - ev) > ev_tol, na.rm = TRUE)
  }
  checks <- nba_add_check(checks, "ev_consistency", ev_bad == 0L, sprintf("bad_rows=%d tol=%.5f", ev_bad, ev_tol), "critical")

  fresh_bad <- 0L
  for (df in list(props, teams, live)) {
    if (!all(c("last_update_utc", "is_stale") %in% names(df)) || nrow(df) == 0) next
    st <- as.logical(df$is_stale)
    lu <- as.character(df$last_update_utc %||% "")
    fresh_bad <- fresh_bad + sum((!is.na(st) & !st) & !nba_is_parseable_utc(lu), na.rm = TRUE)
  }
  checks <- nba_add_check(checks, "freshness_coherence", fresh_bad == 0L, sprintf("bad_rows=%d", fresh_bad), "critical")

  team_degraded <- isTRUE(snapshot$meta$team_market_domain_disabled %||% FALSE)
  state <- as.character(snapshot$meta$publish_state %||% "C")
  props_healthy <- nrow(props) > 0
  isolation_pass <- !(team_degraded && props_healthy && identical(state, "C"))
  checks <- nba_add_check(
    checks,
    "domain_isolation",
    isolation_pass,
    sprintf("team_degraded=%s props_rows=%d publish_state=%s", team_degraded, nrow(props), state),
    "critical"
  )

  team_recovered_with_zero_rows <- isTRUE(tm_provider$available) &&
    nzchar(as.character(tm_provider$selected_source %||% "")) &&
    nrow(teams) == 0L
  checks <- nba_add_check(
    checks,
    "team_market_recovery_sync",
    !team_recovered_with_zero_rows,
    sprintf(
      "available=%s selected_source=%s team_rows=%d attempted=%s",
      as.character(isTRUE(tm_provider$available)),
      as.character(tm_provider$selected_source %||% ""),
      nrow(teams),
      paste(as.character(tm_provider$attempted_sources %||% character()), collapse = ",")
    ),
    "critical"
  )

  ## Sprint 18: EV skew governance gate
  if (isTRUE(get0("SKEW_GOVERNANCE_ENABLE"))) {
    checks <- .check_ev_skew(props, "props", checks)
  }

  ## Sprint 35: Market symmetry diagnostics — per-stat mean market P(over).
  ## symmetry_gap < -0.02 validates model under-bias as structural (market under-prices overs).
  ## symmetry_gap ≈ 0 means market is symmetric; model under-bias is a calibration concern.
  ## Resolve stat/market column names OUTSIDE the filter — dplyr data-masking
  ## tries to resolve `stat_type` as a symbol before `%||%` runs and fails when
  ## the column is missing (always_on snapshot props use `stat`, not `stat_type`).
  .stat_col <- if ("stat_type" %in% names(props)) "stat_type" else if ("stat" %in% names(props)) "stat" else NA_character_
  .mkt_col  <- if ("market_prob" %in% names(props)) "market_prob" else if ("market_prob_over" %in% names(props)) "market_prob_over" else NA_character_
  .mkt_sym_stats <- c("points", "rebounds", "assists")
  market_symmetry_by_stat <- lapply(stats::setNames(.mkt_sym_stats, .mkt_sym_stats), function(s) {
    if (is.na(.stat_col)) return(list(n = 0L, mean_market_prob_over = NA_real_, symmetry_gap = NA_real_, interpretation = "insufficient_data"))
    sub <- props[tolower(as.character(props[[.stat_col]])) == s, , drop = FALSE]
    mkt <- if (!is.na(.mkt_col)) suppressWarnings(as.numeric(sub[[.mkt_col]])) else numeric(0)
    mean_mkt <- if (length(mkt) > 0) round(mean(mkt, na.rm = TRUE), 4) else NA_real_
    gap <- if (!is.na(mean_mkt)) round(mean_mkt - 0.50, 4) else NA_real_
    interp <- if (is.na(gap)) "insufficient_data" else if (gap < -0.02) "structural_under_bias" else if (gap > 0.02) "structural_over_bias" else "market_symmetric"
    list(n = nrow(sub), mean_market_prob_over = mean_mkt, symmetry_gap = gap, interpretation = interp)
  })

  ## Sprint 13: team scoring distribution divergence — warn-only diagnostic.
  ## Never hard-fails publish; surfaces KS divergence between model team-score
  ## CDF and market implied normal CDF for triage. snapshot$accuracy$team_distribution
  ## is populated by nba_build_snapshot when the validator is loaded.
  ##
  ## Sprint 13b: warn threshold moved to slate-level fail-rate (driven by
  ## TEAM_DIST_WARN_FAIL_RATE, default 0.80). See config.R for rationale.
  td <- snapshot$accuracy$team_distribution %||% list()
  td_smry <- td$summary %||% list()
  td_n_total <- as.integer(td_smry$n_total %||% 0L)
  td_n_fail <- as.integer(td_smry$n_fail %||% 0L)
  if (td_n_total > 0L) {
    fail_rate <- td_n_fail / td_n_total
    warn_threshold <- suppressWarnings(as.numeric(get0("TEAM_DIST_WARN_FAIL_RATE", ifnotfound = 0.80)))
    if (!is.finite(warn_threshold)) warn_threshold <- 0.80
    td_pass <- fail_rate <= warn_threshold
    checks <- nba_add_check(
      checks,
      "team_distribution_divergence",
      td_pass,
      sprintf(
        "n=%d fail=%d fail_rate=%.2f threshold=%.2f max_ks=%.3f median_ks=%.3f",
        td_n_total, td_n_fail, fail_rate, warn_threshold,
        as.numeric(td_smry$max_ks %||% NA_real_),
        as.numeric(td_smry$median_ks %||% NA_real_)
      ),
      "warning"
    )
  } else {
    checks <- nba_add_check(
      checks,
      "team_distribution_divergence",
      TRUE,
      "no_team_distribution_data",
      "warning"
    )
  }

  failures <- checks %>% filter(status != "PASS", severity == "critical")
  list(
    ok = nrow(failures) == 0,
    checks = checks,
    failures = as.character(failures$check %||% character()),
    market_symmetry_by_stat = market_symmetry_by_stat
  )
}

nba_write_json <- function(obj, path) {
  if (!requireNamespace("jsonlite", quietly = TRUE)) stop("Package 'jsonlite' is required.")
  txt <- jsonlite::toJSON(
    obj,
    auto_unbox = TRUE,
    pretty = TRUE,
    null = "null",
    na = "null",
    dataframe = "rows",
    POSIXt = "ISO8601"
  )
  writeLines(txt, path, useBytes = TRUE)
  invisible(path)
}

## Atomic file write helpers — write to .tmp then rename to prevent corruption
.atomic_save_rds <- function(object, path) {
  tmp <- paste0(path, ".tmp")
  tryCatch({
    saveRDS(object, tmp)
    if (file.exists(tmp)) {
      file.rename(tmp, path)
    } else {
      saveRDS(object, path)
    }
  }, error = function(e) {
    suppressWarnings(file.remove(tmp))
    saveRDS(object, path)
  })
  invisible(path)
}

.atomic_write_json <- function(obj, path) {
  tmp <- paste0(path, ".tmp")
  tryCatch({
    nba_write_json(obj, tmp)
    if (file.exists(tmp)) {
      file.rename(tmp, path)
    } else {
      nba_write_json(obj, path)
    }
  }, error = function(e) {
    suppressWarnings(file.remove(tmp))
    nba_write_json(obj, path)
  })
  invisible(path)
}

.atomic_copy <- function(src, dst) {
  tmp <- paste0(dst, ".tmp")
  tryCatch({
    file.copy(src, tmp, overwrite = TRUE)
    if (file.exists(tmp)) {
      file.rename(tmp, dst)
    } else {
      file.copy(src, dst, overwrite = TRUE)
    }
  }, error = function(e) {
    suppressWarnings(file.remove(tmp))
    file.copy(src, dst, overwrite = TRUE)
  })
  invisible(dst)
}

nba_write_snapshot_files <- function(snapshot,
                                     output_dir = "output",
                                     keep_history = NULL,
                                     history_retention = NULL) {
  if (is.null(keep_history)) keep_history <- nba_bool_env("KEEP_HISTORY", FALSE)
  if (is.null(history_retention)) history_retention <- nba_int_env("HISTORY_RETENTION", 200L, min_value = 1L)
  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

  latest_json <- file.path(output_dir, "latest_snapshot.json")
  latest_rds <- file.path(output_dir, "latest_snapshot.rds")
  lkg_json <- file.path(output_dir, "latest_snapshot_lkg.json")
  lkg_rds <- file.path(output_dir, "latest_snapshot_lkg.rds")
  qa_json <- file.path(output_dir, "latest_qa.json")
  qa_rds <- file.path(output_dir, "latest_qa.rds")
  attempted_qa_json <- file.path(output_dir, "latest_qa_attempted.json")
  attempted_qa_rds <- file.path(output_dir, "latest_qa_attempted.rds")

  cycle_id <- as.character(snapshot$meta$cycle_id %||% snapshot$meta$audit_cycle_id %||% nba_now_utc())
  snapshot$meta$cycle_id <- cycle_id
  snapshot$meta$audit_cycle_id <- cycle_id
  qa_payload <- snapshot$qa %||% list(ok = FALSE, checks = tibble(), failures = "missing_qa")
  qa_payload$audit_cycle_id <- cycle_id
  qa_payload$cycle_id <- cycle_id
  qa_payload$generated_utc <- as.character(snapshot$meta$generated_utc %||% nba_now_utc())
  snapshot$qa <- qa_payload

  .atomic_write_json(qa_payload, attempted_qa_json)
  .atomic_save_rds(qa_payload, attempted_qa_rds)

  wrote_latest <- FALSE
  status <- "qa_failed_lkg_kept"
  if (isTRUE(snapshot$qa$ok %||% FALSE)) {
    snapshot$meta$snapshot_publish_status <- "published"
    snapshot$meta$snapshot_written <- TRUE
    .atomic_write_json(snapshot, latest_json)
    .atomic_save_rds(snapshot, latest_rds)
    .atomic_copy(latest_json, lkg_json)
    .atomic_copy(latest_rds, lkg_rds)
    .atomic_write_json(qa_payload, qa_json)
    .atomic_save_rds(qa_payload, qa_rds)
    wrote_latest <- TRUE
    status <- "published"
  } else {
    snapshot$meta$snapshot_publish_status <- "qa_failed_lkg_kept"
    snapshot$meta$snapshot_written <- FALSE
    if (!file.exists(latest_json) && file.exists(lkg_json)) .atomic_copy(lkg_json, latest_json)
    if (!file.exists(latest_rds) && file.exists(lkg_rds)) .atomic_copy(lkg_rds, latest_rds)
    if (!file.exists(qa_json) || !file.exists(qa_rds)) {
      published_snap <- if (file.exists(latest_rds)) tryCatch(readRDS(latest_rds), error = function(e) NULL) else NULL
      published_qa <- published_snap$qa %||% list(ok = FALSE, checks = tibble(), failures = "qa_missing")
      published_cycle <- as.character(published_snap$meta$cycle_id %||% published_snap$meta$audit_cycle_id %||% cycle_id)
      published_qa$audit_cycle_id <- published_cycle
      published_qa$cycle_id <- published_cycle
      published_qa$generated_utc <- as.character(published_snap$meta$generated_utc %||% nba_now_utc())
      .atomic_write_json(published_qa, qa_json)
      .atomic_save_rds(published_qa, qa_rds)
    }
  }

  if (isTRUE(keep_history)) {
    ts <- format(Sys.time(), "%Y%m%d_%H%M%S")
    hist_json <- file.path(output_dir, sprintf("snapshot_history_%s.json", ts))
    hist_rds <- file.path(output_dir, sprintf("snapshot_history_%s.rds", ts))
    .atomic_write_json(snapshot, hist_json)
    .atomic_save_rds(snapshot, hist_rds)

    prune <- function(pattern) {
      files <- list.files(output_dir, pattern = pattern, full.names = TRUE)
      if (length(files) <= history_retention) return(invisible(NULL))
      files <- sort(files, decreasing = TRUE)
      old <- files[(history_retention + 1):length(files)]
      suppressWarnings(file.remove(old))
      invisible(NULL)
    }
    prune("^snapshot_history_\\d{8}_\\d{6}\\.json$")
    prune("^snapshot_history_\\d{8}_\\d{6}\\.rds$")
  }

  list(
    snapshot = snapshot,
    wrote_latest = isTRUE(wrote_latest),
    status = status,
    latest_json = latest_json,
    latest_rds = latest_rds,
    qa_json = qa_json,
    attempted_qa_json = attempted_qa_json
  )
}

nba_publish_snapshot_from_results <- function(results_payload,
                                              run_date = Sys.Date(),
                                              output_dir = "output",
                                              keep_history = NULL,
                                              history_retention = NULL) {
  snap <- nba_build_snapshot(results_payload, run_date = run_date, output_dir = output_dir)
  qa <- nba_snapshot_qa(snap)
  snap$qa <- qa
  write_meta <- nba_write_snapshot_files(
    snapshot = snap,
    output_dir = output_dir,
    keep_history = keep_history,
    history_retention = history_retention
  )
  write_meta$snapshot
}

nba_load_snapshot_bundle <- function(output_dir = "output") {
  latest_rds <- file.path(output_dir, "latest_snapshot.rds")
  lkg_rds <- file.path(output_dir, "latest_snapshot_lkg.rds")
  qa_rds <- file.path(output_dir, "latest_qa.rds")

  snap <- NULL
  source <- "none"
  if (file.exists(latest_rds)) {
    snap <- tryCatch(readRDS(latest_rds), error = function(e) NULL)
    source <- "latest"
  }
  if (is.null(snap) && file.exists(lkg_rds)) {
    snap <- tryCatch(readRDS(lkg_rds), error = function(e) NULL)
    source <- "lkg"
    if (!is.null(snap)) {
      lkg_gen_utc <- nba_parse_utc(snap$meta$generated_utc %||% NA_character_)
      lkg_age_sec <- if (!is.na(lkg_gen_utc)) as.numeric(difftime(Sys.time(), lkg_gen_utc, units = "secs")) else NA_real_
      if (exists("log_warn", mode = "function")) {
        log_warn("[ALWAYS_ON] Serving stale LKG snapshot (age: %.0f seconds)", lkg_age_sec %||% NA_real_)
      }
    }
  }
  if (is.null(snap)) {
    snap <- list(
      meta = list(generated_utc = nba_now_utc(), publish_state = "C", message = "No snapshot available."),
      recommendations = list(rows = tibble()),
      props = list(rows = tibble()),
      teams = list(rows = tibble(), domain_disabled = TRUE, message = "No team snapshot available."),
      live = list(rows = tibble(), message = "No live snapshot available."),
      accuracy = list(
        status = "unavailable",
        message = "No postgame accuracy snapshot available.",
        run_date = NA_character_,
        low_accuracy = FALSE,
        summary = tibble(),
        team_summary = tibble(),
        player_summary = tibble(),
        worst_misses = tibble(),
        diagnostics = tibble()
      ),
      qa = list(ok = FALSE, checks = tibble(), failures = c("snapshot_missing"))
    )
  }
  qa <- if (file.exists(qa_rds)) tryCatch(readRDS(qa_rds), error = function(e) NULL) else NULL
  if (!is.null(qa)) {
    snap_cycle <- as.character(snap$meta$cycle_id %||% snap$meta$audit_cycle_id %||% "")
    qa_cycle <- as.character(qa$audit_cycle_id %||% qa$cycle_id %||% "")
    if (!nzchar(snap_cycle) || !nzchar(qa_cycle) || identical(snap_cycle, qa_cycle)) {
      snap$qa <- qa
    } else if (exists("log_warn", mode = "function")) {
      log_warn("[ALWAYS_ON] Ignoring latest_qa cycle mismatch: snapshot=%s qa=%s", snap_cycle, qa_cycle)
    }
  }
  list(snapshot = snap, source = source)
}

## Global state for non-blocking subprocess tracking (lock-file based)
.run_day_subprocess <- new.env(parent = emptyenv())
.run_day_subprocess$started_at <- NULL
.run_day_subprocess$log_file <- NULL
.run_day_subprocess$pid <- NULL
.run_day_subprocess$lock_file <- file.path("output", ".run_day.lock")

.subprocess_timeout_sec <- function() {
  if (exists("SUBPROCESS_TIMEOUT_SEC", envir = globalenv(), inherits = FALSE)) {
    v <- suppressWarnings(as.integer(get("SUBPROCESS_TIMEOUT_SEC", envir = globalenv())))
    if (length(v) == 1L && !is.na(v) && v > 0L) return(v)
  }
  env_v <- suppressWarnings(as.integer(Sys.getenv("SUBPROCESS_TIMEOUT_SEC", unset = "")))
  if (length(env_v) == 1L && !is.na(env_v) && env_v > 0L) return(env_v)
  600L
}

.kill_pid <- function(pid) {
  if (is.null(pid) || !is.finite(suppressWarnings(as.integer(pid)))) return(invisible(FALSE))
  pid <- as.integer(pid)
  ok <- FALSE
  if (.Platform$OS.type == "windows") {
    ok <- tryCatch(
      system2("taskkill", c("/F", "/PID", as.character(pid)),
              stdout = FALSE, stderr = FALSE) == 0,
      error = function(e) FALSE
    )
  } else {
    if (requireNamespace("tools", quietly = TRUE) &&
        exists("pskill", where = asNamespace("tools"), inherits = FALSE)) {
      ok <- tryCatch({ tools::pskill(pid); TRUE }, error = function(e) FALSE)
    }
    if (!isTRUE(ok)) {
      ok <- tryCatch(
        system2("kill", c("-9", as.character(pid)),
                stdout = FALSE, stderr = FALSE) == 0,
        error = function(e) FALSE
      )
    }
  }
  invisible(isTRUE(ok))
}

.is_subprocess_running <- function() {
  lock <- .run_day_subprocess$lock_file
  if (!file.exists(lock)) return(FALSE)
  timeout <- .subprocess_timeout_sec()

  ## Hard timeout on started_at: kill the subprocess and clear lock.
  if (!is.null(.run_day_subprocess$started_at)) {
    elapsed <- as.numeric(difftime(Sys.time(), .run_day_subprocess$started_at, units = "secs"))
    if (elapsed > timeout) {
      pid <- .run_day_subprocess$pid
      killed <- .kill_pid(pid)
      message(sprintf(
        "[always_on] subprocess exceeded SUBPROCESS_TIMEOUT_SEC (%.0fs > %ds) — %s pid=%s, clearing lock",
        elapsed, timeout,
        if (isTRUE(killed)) "killed" else "kill-failed-or-no-pid",
        if (is.null(pid)) "<unknown>" else as.character(pid)
      ))
      unlink(lock)
      .run_day_subprocess$started_at <- NULL
      .run_day_subprocess$pid <- NULL
      return(FALSE)
    }
  }

  lock_age <- as.numeric(difftime(Sys.time(), file.info(lock)$mtime, units = "secs"))
  ## Fallback: no started_at recorded (crash recovery) — use lock-file mtime.
  if (lock_age > max(timeout, 900)) {
    message(sprintf("[always_on] stale lock file (%.0fs old) — removing", lock_age))
    unlink(lock)
    return(FALSE)
  }
  TRUE
}

nba_run_day_once <- function(run_date, run_day_script = "run_day.R", tz = "America/Chicago") {
  lock <- .run_day_subprocess$lock_file

  ## If a prior subprocess is still running (lock file exists), skip this tick.
  if (.is_subprocess_running()) {
    elapsed <- if (!is.null(.run_day_subprocess$started_at)) {
      as.numeric(difftime(Sys.time(), .run_day_subprocess$started_at, units = "secs"))
    } else 0
    message(sprintf("[always_on] run_day.R subprocess still running (%.0fs elapsed) — skipping tick", elapsed))
    return(list(ok = NA, status = NA_integer_, timed_out = FALSE, log_tail = "in_progress"))
  }

  ## Lock just disappeared — subprocess finished. Check if snapshot was updated.
  if (!is.null(.run_day_subprocess$started_at)) {
    elapsed <- as.numeric(difftime(Sys.time(), .run_day_subprocess$started_at, units = "secs"))
    .run_day_subprocess$started_at <- NULL
    snap_file <- file.path("output", "latest_snapshot.rds")
    if (file.exists(snap_file)) {
      snap_age <- as.numeric(difftime(Sys.time(), file.info(snap_file)$mtime, units = "secs"))
      if (snap_age < elapsed + 30) {
        message(sprintf("[always_on] subprocess completed in %.0fs — snapshot updated %.0fs ago", elapsed, snap_age))
        return(list(ok = TRUE, status = 0L, timed_out = FALSE, log_tail = "completed"))
      }
    }
    log_tail <- ""
    lf <- .run_day_subprocess$log_file
    if (!is.null(lf) && file.exists(lf)) {
      log_tail <- paste(tail(readLines(lf, warn = FALSE), 5), collapse = "\n")
    }
    message(sprintf("[always_on] subprocess finished in %.0fs but no fresh snapshot found", elapsed))
    return(list(ok = FALSE, status = 1L, timed_out = FALSE, log_tail = log_tail))
  }

  ## Launch new subprocess
  rscript_bin <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  if (!file.exists(rscript_bin)) rscript_bin <- "Rscript"

  log_file <- tempfile(pattern = "run_day_", fileext = ".log")
  .run_day_subprocess$log_file <- log_file

  ## Write lock file BEFORE launching so no race with scheduler
  writeLines(as.character(Sys.getpid()), lock)

  ## Build a wrapper that removes the lock on exit
  abs_lock <- normalizePath(lock, winslash = "/", mustWork = FALSE)
  abs_script <- normalizePath(run_day_script, winslash = "/", mustWork = FALSE)
  wrapper <- tempfile(pattern = "run_day_wrap_", fileext = ".R")
  writeLines(c(
    sprintf("on.exit(unlink(%s))", deparse(abs_lock)),
    sprintf("source(%s)", deparse(abs_script))
  ), wrapper)

  old_tz <- Sys.getenv("TZ", unset = "")
  if (nzchar(tz)) Sys.setenv(TZ = tz)

  args <- c(wrapper, as.character(as.Date(run_date)))
  pid <- tryCatch({
    system2(rscript_bin, args = args, stdout = log_file, stderr = log_file, wait = FALSE)
  }, error = function(e) {
    message("[always_on] system2 error: ", conditionMessage(e))
    unlink(lock)
    NULL
  })

  if (nzchar(old_tz)) Sys.setenv(TZ = old_tz) else Sys.unsetenv("TZ")

  if (is.null(pid) || !is.numeric(pid)) {
    unlink(lock)
    return(list(ok = FALSE, status = 1L, timed_out = FALSE, log_tail = "launch_failed"))
  }

  .run_day_subprocess$started_at <- Sys.time()
  .run_day_subprocess$pid <- suppressWarnings(as.integer(pid))
  message(sprintf(
    "[always_on] launched run_day.R subprocess for %s — non-blocking (pid=%s)",
    as.Date(run_date),
    if (is.null(.run_day_subprocess$pid) || is.na(.run_day_subprocess$pid)) "?" else as.character(.run_day_subprocess$pid)
  ))

  list(ok = NA, status = NA_integer_, timed_out = FALSE, log_tail = "launched")
}

nba_update_once <- function(output_dir = "output",
                            run_day_script = "run_day.R",
                            run_date = NULL,
                            tz = Sys.getenv("TZ", unset = "America/Chicago"),
                            keep_history = NULL,
                            history_retention = NULL) {
  ## Guard: as.Date(NULL) returns Date(0) which crashes is.na() in if()
  target_date <- if (is.null(run_date) || length(run_date) == 0L) {
    if (exists("get_active_slate_date_et", mode = "function")) {
      tryCatch(get_active_slate_date_et(), error = function(e) as.Date(Sys.time(), tz = tz))
    } else {
      as.Date(Sys.time(), tz = tz)
    }
  } else {
    d <- tryCatch(as.Date(run_date), error = function(e) NA)
    if (length(d) == 0L || isTRUE(is.na(d))) as.Date(Sys.time(), tz = tz) else d
  }

  injury_refresh <- nba_maybe_force_injury_refresh(
    run_date = target_date,
    output_dir = output_dir
  )

  run <- nba_run_day_once(target_date, run_day_script = run_day_script, tz = tz)

  ## Non-blocking: ok=NA means subprocess launched but not finished yet.
  ## Return a "pending" result so the caller knows to check back later.
  if (is.na(run$ok)) {
    return(list(
      ok = NA,
      qa_ok = FALSE,
      published = FALSE,
      run_date = as.character(target_date),
      message = "subprocess_in_progress",
      detail = run$log_tail,
      next_interval_sec = 30L
    ))
  }

  if (!isTRUE(run$ok)) {
    return(list(
      ok = FALSE,
      qa_ok = FALSE,
      published = FALSE,
      run_date = as.character(target_date),
      message = sprintf("run_day failed (status=%s)", run$status),
      detail = paste(c(
        sprintf("injury_refresh_due=%s", as.character(isTRUE(injury_refresh$due))),
        sprintf("injury_refresh_forced=%s", as.character(isTRUE(injury_refresh$forced))),
        run$log_tail
      ), collapse = "\n"),
      next_interval_sec = nba_int_env("UPDATE_INTERVAL_PREGAME", 300L, min_value = 60L)
    ))
  }

  loaded <- nba_safe_load_latest_results(file.path(output_dir, "full_results_latest.rds"))
  if (!isTRUE(loaded$ok)) {
    return(list(
      ok = FALSE,
      qa_ok = FALSE,
      published = FALSE,
      run_date = as.character(target_date),
      message = loaded$message,
      detail = "",
      next_interval_sec = nba_int_env("UPDATE_INTERVAL_PREGAME", 300L, min_value = 60L)
    ))
  }

  payload <- nba_extract_results_payload(loaded$data)

  ## Detect live games and attempt in-process live scoring
  n_live_games <- 0L
  if (exists("espn_list_scores", mode = "function")) {
    live_scores <- tryCatch(espn_list_scores(date = target_date), error = function(e) NULL)
    if (!is.null(live_scores) && is.data.frame(live_scores)) {
      n_live_games <- sum(
        (live_scores$is_live == TRUE) |
          grepl("in_progress|in$", as.character(live_scores$game_status %||% ""), ignore.case = TRUE),
        na.rm = TRUE
      )
    }
  }
  if (n_live_games > 0L && exists("score_games_today", mode = "function")) {
    live_result <- tryCatch({
      score_games_today(
        date = target_date,
        n_sim = if (exists("LIVE_SIMULATION_COUNT")) LIVE_SIMULATION_COUNT else 2000L,
        force_refresh = TRUE,
        live_mode = TRUE,
        hide_finished = TRUE,
        only_live_games = TRUE,
        allow_rollover = FALSE,
        heavy_context_timeout_sec = if (exists("LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC")) LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC else 90L
      )
    }, error = function(e) {
      log_warn("Always-on live scoring failed: %s", conditionMessage(e))
      NULL
    })
    if (!is.null(live_result) && is.list(live_result$results)) {
      ## Merge live game results INTO payload$results so .collect_live_table()
      ## finds them (it iterates payload$results looking for live_prop_probs).
      for (gid in names(live_result$results)) {
        payload$results[[gid]] <- live_result$results[[gid]]
      }
      ## Also update schedule with live game entries
      if (is.data.frame(live_result$schedule) && nrow(live_result$schedule) > 0) {
        existing_ids <- as.character(payload$schedule$game_id %||% character())
        new_sched <- live_result$schedule[
          !as.character(live_result$schedule$game_id) %in% existing_ids, , drop = FALSE
        ]
        if (nrow(new_sched) > 0) {
          payload$schedule <- dplyr::bind_rows(payload$schedule, new_sched)
        }
      }
      payload$n_live <- n_live_games
    }
  }

  snapshot <- nba_publish_snapshot_from_results(
    results_payload = payload,
    run_date = target_date,
    output_dir = output_dir,
    keep_history = keep_history,
    history_retention = history_retention
  )
  is_live <- isTRUE(snapshot$meta$is_live %||% FALSE) || n_live_games > 0L
  interval <- nba_recommended_poll_seconds(is_live)
  list(
    ok = TRUE,
    qa_ok = isTRUE(snapshot$qa$ok %||% FALSE),
    published = isTRUE(snapshot$meta$snapshot_written %||% FALSE),
    run_date = as.character(target_date),
    message = sprintf(
      "%s; injury_refresh_due=%s; injury_refresh_forced=%s",
      as.character(snapshot$meta$snapshot_publish_status %||% "published"),
      as.character(isTRUE(injury_refresh$due)),
      as.character(isTRUE(injury_refresh$forced))
    ),
    detail = "",
    next_interval_sec = as.integer(interval),
    snapshot = snapshot
  )
}

nba_compute_delay_sec <- function(base_interval,
                                  success = TRUE,
                                  failure_count = 0L,
                                  jitter_pct = nba_num_env("UPDATE_JITTER_PCT", 0.10, min_value = 0, max_value = 0.5),
                                  backoff_max = nba_int_env("UPDATE_BACKOFF_MAX", 900L, min_value = 30L)) {
  b <- as.numeric(base_interval %||% 300)
  if (!isTRUE(success)) {
    b <- min(as.numeric(backoff_max), b * (2 ^ min(as.integer(failure_count %||% 1L), 6L)))
  }
  lo <- max(5, as.integer(round(b * (1 - jitter_pct))))
  hi <- max(lo, as.integer(round(b * (1 + jitter_pct))))
  if (hi > lo) sample(seq(lo, hi), size = 1) else lo
}

nba_schedule_updates <- function(output_dir = "output",
                                 run_day_script = "run_day.R",
                                 tz = Sys.getenv("TZ", unset = "America/Chicago"),
                                 keep_history = NULL,
                                 history_retention = NULL) {
  if (!requireNamespace("later", quietly = TRUE)) stop("Package 'later' is required for scheduling.")
  state <- new.env(parent = emptyenv())
  state$failure_count <- 0L
  state$last_result <- NULL
  state$next_delay_sec <- nba_int_env("UPDATE_INTERVAL_PREGAME", 300L, min_value = 60L)
  state$cycle_count <- 0L
  state$success_count <- 0L
  state$start_utc <- Sys.time()
  state$last_success_utc <- NULL

  tick <- function() {
    ## Graceful shutdown check (Sprint 17)
    .shutdown_file <- file.path(output_dir, ".shutdown_requested")
    if (file.exists(.shutdown_file)) {
      tryCatch(unlink(.shutdown_file), error = function(e) NULL)
      if (exists("log_info", mode = "function")) log_info("Graceful shutdown requested — stopping scheduler")
      return(invisible(NULL))  # Do NOT schedule next tick
    }

    ## Failure count TTL decay (Sprint 23): halve failure count if last failure
    ## was long ago, preventing permanent backoff from transient errors
    .decay_sec <- if (exists("FAILURE_COUNT_DECAY_SECONDS")) as.numeric(FAILURE_COUNT_DECAY_SECONDS) else 1800
    if (as.integer(state$failure_count %||% 0L) > 0L && !is.null(state$last_failure_utc)) {
      elapsed <- as.numeric(difftime(Sys.time(), state$last_failure_utc, units = "secs"))
      if (!is.na(elapsed) && elapsed > .decay_sec) {
        state$failure_count <- max(0L, as.integer(state$failure_count %/% 2L))
        if (exists("log_info", mode = "function")) {
          log_info("Failure count decayed to %d (%.0fs since last failure)", state$failure_count, elapsed)
        }
      }
    }

    ## Auto-recovery after consecutive failures (Sprint 17)
    .max_consec_fail <- 10L
    if (as.integer(state$failure_count %||% 0L) >= .max_consec_fail) {
      if (exists("log_warn", mode = "function")) {
        log_warn("Auto-recovery: %d consecutive failures — clearing caches", state$failure_count)
      }
      ## Clear heavy context cache file to force fresh data on next cycle
      cache_file <- if (exists("LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE")) {
        LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE
      } else {
        file.path(output_dir, "live_heavy_context_cache.rds")
      }
      tryCatch(if (file.exists(cache_file)) unlink(cache_file), error = function(e) NULL)
      state$failure_count <- 0L
    }

    ## QA sticky-state breaker (Sprint 23): if QA has failed for N consecutive
    ## cycles, force cache-clear to break out of stale inherited state
    .max_qa_fail <- if (exists("MAX_CONSECUTIVE_QA_FAILURES")) as.integer(MAX_CONSECUTIVE_QA_FAILURES) else 5L
    if (as.integer(state$qa_failure_streak %||% 0L) >= .max_qa_fail) {
      if (exists("log_warn", mode = "function")) {
        log_warn("QA sticky-state breaker: %d consecutive QA failures — forcing cache clear", state$qa_failure_streak)
      }
      cache_file <- if (exists("LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE")) {
        LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE
      } else {
        file.path(output_dir, "live_heavy_context_cache.rds")
      }
      tryCatch(if (file.exists(cache_file)) unlink(cache_file), error = function(e) NULL)
      state$qa_failure_streak <- 0L
    }

    res <- nba_update_once(
      output_dir = output_dir,
      run_day_script = run_day_script,
      tz = tz,
      keep_history = keep_history,
      history_retention = history_retention
    )
    state$last_result <- res
    state$cycle_count <- as.integer(state$cycle_count %||% 0L) + 1L
    if (isTRUE(res$ok) && isTRUE(res$qa_ok)) {
      state$failure_count <- 0L
      state$qa_failure_streak <- 0L
      state$success_count <- as.integer(state$success_count %||% 0L) + 1L
      state$last_success_utc <- Sys.time()
    } else {
      state$failure_count <- as.integer(state$failure_count %||% 0L) + 1L
      state$last_failure_utc <- Sys.time()
      if (isTRUE(res$ok) && !isTRUE(res$qa_ok)) {
        state$qa_failure_streak <- as.integer(state$qa_failure_streak %||% 0L) + 1L
      }
    }

    ## Per-cycle memory cleanup (Sprint 23)
    gc(verbose = FALSE)

    ## LKG max-age enforcement: if LKG is stale, bypass backoff to force
    ## a fresh update attempt on the next cycle
    .lkg_file <- file.path(output_dir, "latest_snapshot_lkg.json")
    .max_lkg <- if (exists("MAX_LKG_AGE_SECONDS")) as.numeric(MAX_LKG_AGE_SECONDS) else 7200
    .lkg_is_stale <- tryCatch({
      if (file.exists(.lkg_file)) {
        as.numeric(difftime(Sys.time(), file.mtime(.lkg_file), units = "secs")) > .max_lkg
      } else {
        TRUE  # No LKG file at all counts as stale
      }
    }, error = function(e) FALSE)
    .effective_failure_count <- state$failure_count
    if (isTRUE(.lkg_is_stale) && .effective_failure_count > 0L) {
      if (exists("log_warn", mode = "function")) {
        log_warn("LKG stale (age > %ds) — bypassing backoff for next cycle", as.integer(.max_lkg))
      }
      .effective_failure_count <- 0L
    }

    base <- as.integer(res$next_interval_sec %||% nba_int_env("UPDATE_INTERVAL_PREGAME", 300L, min_value = 60L))
    delay <- nba_compute_delay_sec(
      base_interval = base,
      success = isTRUE(res$ok) && isTRUE(res$qa_ok),
      failure_count = .effective_failure_count
    )
    state$next_delay_sec <- as.integer(delay)
    later::later(tick, delay)
  }

  later::later(tick, delay = 0.1)
  state
}

nba_http_response <- function(status = 200L, body = "", content_type = "text/plain; charset=utf-8", headers = list()) {
  hdr <- c(list("Content-Type" = content_type), headers)
  list(status = as.integer(status), headers = hdr, body = charToRaw(as.character(body %||% "")))
}

nba_json_response <- function(obj, status = 200L) {
  if (!requireNamespace("jsonlite", quietly = TRUE)) stop("Package 'jsonlite' is required.")
  txt <- jsonlite::toJSON(
    obj,
    auto_unbox = TRUE,
    pretty = TRUE,
    null = "null",
    na = "null",
    dataframe = "rows",
    POSIXt = "ISO8601"
  )
  nba_http_response(status = status, body = txt, content_type = "application/json; charset=utf-8")
}

nba_build_http_app <- function(output_dir = "output",
                               html_path = file.path("reporting", "always_on_site.html"),
                               update_state = NULL,
                               refresh_fn = NULL) {
  list(
    call = function(req) {
      path <- as.character(req$PATH_INFO %||% "/")
      if (path %in% c("/", "/index.html")) {
        if (!file.exists(html_path)) {
          return(nba_http_response(500L, sprintf("Missing HTML shell: %s", html_path)))
        }
        html <- paste(readLines(html_path, warn = FALSE), collapse = "\n")
        return(nba_http_response(200L, html, "text/html; charset=utf-8"))
      }

      ## Sprint 14: serve shared design-system CSS from reporting/theme/.
      ## Whitelisted filenames only; no path traversal. See reporting/theme/README.md.
      if (startsWith(path, "/assets/theme/")) {
        fname <- sub("^/assets/theme/", "", path)
        allowed <- c("tokens.css", "base.css", "mode-live.css")
        if (!(fname %in% allowed)) {
          return(nba_http_response(404L, "Not Found"))
        }
        fpath <- file.path("reporting", "theme", fname)
        if (!file.exists(fpath)) {
          return(nba_http_response(404L, sprintf("Missing theme asset: %s", fname)))
        }
        body <- paste(readLines(fpath, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
        return(nba_http_response(200L, body, "text/css; charset=utf-8"))
      }

      if (path == "/live-health") {
        lh <- list(
          uptime_sec = if (!is.null(update_state) && is.environment(update_state) && !is.null(update_state$start_utc)) {
            as.numeric(difftime(Sys.time(), update_state$start_utc, units = "secs"))
          } else {
            NA_real_
          },
          cycle_count = if (!is.null(update_state) && is.environment(update_state)) as.integer(update_state$cycle_count %||% 0L) else 0L,
          last_success_utc = if (!is.null(update_state) && is.environment(update_state) && !is.null(update_state$last_success_utc)) {
            format(update_state$last_success_utc, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
          } else {
            NA_character_
          },
          error_rate = if (!is.null(update_state) && is.environment(update_state) && as.integer(update_state$cycle_count %||% 0L) > 0L) {
            as.numeric(as.integer(update_state$failure_count %||% 0L)) / as.numeric(update_state$cycle_count)
          } else {
            0
          },
          consecutive_failures = if (!is.null(update_state) && is.environment(update_state)) as.integer(update_state$failure_count %||% 0L) else 0L,
          odds_api_budget = if (exists("get_odds_api_budget", mode = "function")) get_odds_api_budget() else list()
        )
        return(nba_json_response(lh))
      }

      if (path %in% c("/meta", "/recs", "/recs-raw", "/props", "/teams", "/live", "/accuracy", "/qa", "/health", "/refresh", "/coverage")) {
        bundle <- nba_load_snapshot_bundle(output_dir = output_dir)
        snap <- bundle$snapshot
        if (path == "/meta") {
          meta <- snap$meta %||% list()
          if (!is.null(update_state) && is.environment(update_state)) {
            meta$update_loop <- list(
              failure_count = as.integer(update_state$failure_count %||% 0L),
              next_delay_sec = as.integer(update_state$next_delay_sec %||% NA_integer_),
              last_result = update_state$last_result %||% list()
            )
          }
          meta_gen_utc <- nba_parse_utc(snap$meta$generated_utc %||% NA_character_)
          meta$lkg_age_sec <- if (identical(bundle$source, "lkg") && !is.na(meta_gen_utc)) {
            as.numeric(difftime(Sys.time(), meta_gen_utc, units = "secs"))
          } else {
            NA_real_
          }
          return(nba_json_response(meta))
        }
        if (path == "/recs") return(nba_json_response(snap$recommendations %||% list(rows = tibble())))
        if (path == "/recs-raw") {
          recs <- snap$recommendations %||% list(rows = tibble())
          raw_payload <- list(
            rows = recs$raw_rows %||% recs$rows %||% tibble(),
            summary = recs$summary %||% list(),
            portfolio_note = recs$portfolio_note %||% NA_character_,
            cycle_id = as.character(snap$meta$cycle_id %||% NA_character_),
            source_cycle_utc = as.character(snap$meta$source_cycle_utc %||% NA_character_)
          )
          return(nba_json_response(raw_payload))
        }
        if (path == "/props") return(nba_json_response(snap$props %||% list(rows = tibble())))
        if (path == "/teams") return(nba_json_response(snap$teams %||% list(rows = tibble())))
        if (path == "/live") return(nba_json_response(snap$live %||% list(rows = tibble(), message = "No live games detected.")))
        if (path == "/accuracy") {
          return(nba_json_response(snap$accuracy %||% list(
            status = "unavailable",
            message = "No postgame accuracy available.",
            run_date = NA_character_,
            low_accuracy = FALSE,
            summary = tibble(),
            team_summary = tibble(),
            player_summary = tibble(),
            worst_misses = tibble(),
            diagnostics = tibble()
          )))
        }
        if (path == "/qa") return(nba_json_response(snap$qa %||% list(ok = FALSE, checks = tibble(), failures = "qa_missing")))
        if (path == "/health") {
          ## Enhanced health endpoint (Sprint 17): uptime, memory, cycle/failure counts
          .mem_mb <- tryCatch(round(sum(gc(verbose = FALSE)[, 2]), 1), error = function(e) NA_real_)
          .uptime_sec <- if (!is.null(update_state) && is.environment(update_state) &&
                             !is.null(update_state$start_utc)) {
            as.numeric(difftime(Sys.time(), update_state$start_utc, units = "secs"))
          } else NA_real_
          ## LKG max-age enforcement (Sprint 23)
          .gen_utc <- nba_parse_utc(snap$meta$generated_utc %||% NA_character_)
          .snap_age_sec <- if (!is.na(.gen_utc)) as.numeric(difftime(Sys.time(), .gen_utc, units = "secs")) else NA_real_
          .max_lkg_age <- if (exists("MAX_LKG_AGE_SECONDS")) as.numeric(MAX_LKG_AGE_SECONDS) else 7200
          ## LKG file modification time age
          .lkg_file <- file.path(output_dir, "latest_snapshot_lkg.json")
          .lkg_age_sec <- tryCatch({
            if (file.exists(.lkg_file)) {
              as.numeric(difftime(Sys.time(), file.mtime(.lkg_file), units = "secs"))
            } else NA_real_
          }, error = function(e) NA_real_)
          .lkg_stale <- !is.na(.lkg_age_sec) && .lkg_age_sec > .max_lkg_age
          .lkg_degraded <- !is.na(.snap_age_sec) && .snap_age_sec > .max_lkg_age
          ## Sprint 13: startup grace period so a stale LKG from a prior crash
          ## does not make Railway kill the container before the scheduler has
          ## had a chance to produce a fresh snapshot. Grace ends when either
          ## (a) the first fresh snapshot lands, or (b) HEALTH_STARTUP_GRACE_SEC
          ## has elapsed since process start.
          .grace_sec <- if (exists("HEALTH_STARTUP_GRACE_SEC")) as.numeric(HEALTH_STARTUP_GRACE_SEC) else 600
          .in_grace <- !is.na(.uptime_sec) && .uptime_sec < .grace_sec
          ## Only a truly *fresh* snapshot (age within .max_lkg_age) ends grace early.
          .has_fresh_snap <- !is.na(.snap_age_sec) && .snap_age_sec <= .max_lkg_age
          .health_ok <- if (.in_grace && !.has_fresh_snap) TRUE else (!.lkg_degraded && !.lkg_stale)
          ## Sprint 15: surface cycle identity + team-market last-healthy UTC
          .tm_provider <- snap$providers$team_markets %||% list()
          .tm_last_healthy <- as.character(.tm_provider$last_healthy_utc %||% NA_character_)
          return(nba_json_response(list(
            ok = .health_ok,
            snapshot_source = bundle$source,
            generated_utc = snap$meta$generated_utc %||% NA_character_,
            cycle_id = as.character(snap$meta$cycle_id %||% NA_character_),
            source_cycle_utc = as.character(snap$meta$source_cycle_utc %||% NA_character_),
            active_slate_date = as.character(snap$meta$active_slate_date %||% snap$meta$run_date %||% NA_character_),
            requested_date = as.character(snap$meta$requested_date %||% snap$meta$run_date %||% NA_character_),
            snapshot_age_seconds = suppressWarnings(as.numeric(snap$meta$snapshot_age_seconds %||% NA_real_)),
            n_live = as.integer(snap$meta$n_live %||% 0L),
            model_verdict = as.character(snap$meta$model_verdict %||% ifelse(identical(as.character(snap$meta$publish_state %||% "C"), "A"), "TRADE", ifelse(identical(as.character(snap$meta$publish_state %||% "C"), "C"), "BLOCK", "WATCH"))),
            staking_block_reasons = as.character(snap$meta$staking_block_reasons %||% ""),
            raw_probability_defect_count = as.integer(snap$meta$raw_probability_defect_count %||% 0L),
            blocked_segment_count = as.integer(snap$meta$blocked_segment_count %||% 0L),
            team_market_last_healthy_utc = .tm_last_healthy,
            team_market_recovery_reason = as.character(.tm_provider$recovery_reason %||% NA_character_),
            lkg_serving = identical(bundle$source, "lkg"),
            lkg_degraded = .lkg_degraded,
            lkg_stale = .lkg_stale,
            lkg_age_seconds = round(.lkg_age_sec, 0),
            max_lkg_age_seconds = .max_lkg_age,
            snapshot_age_sec = round(.snap_age_sec, 0),
            uptime_sec = .uptime_sec,
            startup_grace_sec = .grace_sec,
            startup_grace_active = .in_grace && !.has_fresh_snap,
            memory_mb = .mem_mb,
            cycle_count = as.integer(update_state$cycle_count %||% 0L),
            consecutive_failures = as.integer(update_state$failure_count %||% 0L),
            qa_failure_streak = as.integer(update_state$qa_failure_streak %||% 0L),
            clv_logging_enabled = isTRUE(snap$meta$clv_logging_enabled %||% get0("CLV_TRACKING_ENABLED") %||% FALSE),
            sgp_engine_enabled = isTRUE(snap$meta$sgp_engine_enabled %||% get0("SGP_ENGINE_ENABLE") %||% FALSE),
            late_news_detector_enabled = isTRUE(get0("LATE_NEWS_DETECTOR_ENABLE") %||% FALSE),
            referee_prior_enabled = isTRUE(get0("REF_CREW_PRIOR_ENABLE") %||% FALSE),
            blowout_discount_enabled = isTRUE(get0("BLOWOUT_MINUTES_DISCOUNT_ENABLE") %||% FALSE)
          )))
        }
        if (path == "/shutdown") {
          ## Graceful shutdown endpoint (Sprint 17)
          .shutdown_file <- file.path(
            if (exists("OUTPUT_DIR")) OUTPUT_DIR else "output",
            ".shutdown_requested"
          )
          tryCatch(writeLines("shutdown", .shutdown_file), error = function(e) NULL)
          return(nba_json_response(list(ok = TRUE, message = "Shutdown requested")))
        }
        if (path == "/refresh") {
          ## Sprint 13: env-gated test injection for Playwright LKG-path coverage.
          ## ?test=hardfail synthesizes a failed snapshot so the LKG fallback
          ## can be exercised. Disabled by default; enable with ALLOW_QA_TEST_INJECTION=TRUE.
          qstr <- as.character(req$QUERY_STRING %||% "")
          if (isTRUE(get0("ALLOW_QA_TEST_INJECTION") %||% FALSE) &&
              grepl("(^|&)test=hardfail(&|$)", qstr)) {
            inj <- list(
              ok = FALSE, qa_ok = FALSE, published = FALSE,
              injected = TRUE,
              message = "Synthetic hardfail injected via ?test=hardfail (ALLOW_QA_TEST_INJECTION=TRUE)"
            )
            return(nba_json_response(inj))
          }
          if (!is.null(refresh_fn) && is.function(refresh_fn)) {
            fres <- tryCatch(refresh_fn(), error = function(e) list(ok = FALSE, message = conditionMessage(e)))
            return(nba_json_response(fres))
          }
          return(nba_json_response(list(ok = FALSE, message = "Refresh function unavailable"), status = 503L))
        }
        if (path == "/coverage") {
          cov_data <- snap$coverage %||% list(
            by_game = snap$meta$coverage_tbl %||% snap$meta$coverage_by_game %||% tibble(),
            pct = snap$meta$coverage_pct %||% NA_real_,
            benchmark_pct = snap$meta$benchmark_pct %||% NA_real_,
            partial_game_ids = character()
          )
          return(nba_json_response(cov_data))
        }
      }

      nba_http_response(404L, "Not Found")
    }
  )
}
