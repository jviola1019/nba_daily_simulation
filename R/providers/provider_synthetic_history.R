## =============================================================================
## Synthetic Historical Prop Line Provider
## =============================================================================
## Generates realistic prop lines for past dates using actual player game logs.
## This bootstraps the 30-day retraining span until real daily-captured lines
## accumulate. Lines are tagged source="synthetic_historical" and
## bookmaker="synthetic" so they are always distinguishable from real data.
##
## No external API calls — uses only local player logs from the provider
## interface's cache provider.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!exists("log_info", mode = "function")) {
  log_info <- function(msg, ...) message(sprintf(paste0("[INFO] ", msg), ...))
  log_warn <- function(msg, ...) warning(sprintf(paste0("[WARN] ", msg), ...), call. = FALSE)
}

## Generate synthetic prop lines for a target date from player game logs.
##
## @param target_date  Date — the simulated "today" for which to generate lines.
## @param player_logs  Data frame of standardized player logs (from provider).
## @param stat_types   Character vector of stat types to generate.
## @param rolling_n    Integer — number of recent games for rolling averages.
## @param min_games    Integer — minimum game count to include a player.
## @return tibble matching canonical prop_lines schema, or empty tibble.
generate_synthetic_prop_lines <- function(target_date,
                                          player_logs,
                                          stat_types = c("points", "rebounds", "assists"),
                                          rolling_n = NULL,
                                          min_games = NULL) {
  target_date <- as.Date(target_date)
  if (is.na(target_date)) return(tibble())
  if (is.null(player_logs) || nrow(player_logs) == 0) return(tibble())

  rolling_n <- as.integer(rolling_n %||%
    (if (exists("SYNTHETIC_HISTORICAL_ROLLING_GAMES", inherits = TRUE))
      get("SYNTHETIC_HISTORICAL_ROLLING_GAMES", inherits = TRUE) else 10L))
  min_games <- as.integer(min_games %||%
    (if (exists("SYNTHETIC_HISTORICAL_MIN_GAMES", inherits = TRUE))
      get("SYNTHETIC_HISTORICAL_MIN_GAMES", inherits = TRUE) else 5L))
  if (is.na(rolling_n) || rolling_n < 3L) rolling_n <- 10L
  if (is.na(min_games) || min_games < 3L) min_games <- 5L

  ## 1. Filter to games STRICTLY BEFORE target_date (no look-ahead)
  logs <- player_logs %>%
    mutate(game_date = as.Date(game_date)) %>%
    filter(!is.na(game_date), game_date < target_date)
  if (nrow(logs) == 0) return(tibble())

  ## Ensure stat columns are numeric
  for (col in intersect(stat_types, names(logs))) {
    logs[[col]] <- suppressWarnings(as.numeric(logs[[col]]))
  }
  ## Add PRA if requested but not present
  if ("pra" %in% stat_types && !"pra" %in% names(logs)) {
    logs <- logs %>% mutate(pra = suppressWarnings(as.numeric(points)) +
                                  suppressWarnings(as.numeric(rebounds)) +
                                  suppressWarnings(as.numeric(assists)))
  }

  ## 2. Identify players who played ON target_date (from the full log set)
  ## This determines which players get synthetic lines
  target_day_players <- player_logs %>%
    mutate(game_date = as.Date(game_date)) %>%
    filter(game_date == target_date) %>%
    distinct(player_id, player_name, team)

  if (nrow(target_day_players) == 0) return(tibble())

  ## 3. For each player on target_date, compute rolling stats from prior games
  out_rows <- list()
  for (i in seq_len(nrow(target_day_players))) {
    pid <- as.character(target_day_players$player_id[i])
    pname <- as.character(target_day_players$player_name[i])
    pteam <- as.character(target_day_players$team[i])

    player_prior <- logs %>%
      filter(player_id == pid) %>%
      arrange(desc(game_date)) %>%
      head(rolling_n)

    if (nrow(player_prior) < min_games) next

    for (st in stat_types) {
      col <- st
      if (!col %in% names(player_prior)) next
      vals <- player_prior[[col]]
      vals <- vals[!is.na(vals)]
      if (length(vals) < min_games) next

      rolling_avg <- mean(vals)
      rolling_sd <- if (length(vals) >= 3) sd(vals) else rolling_avg * 0.25

      ## Line = floor(average - 0.5) mimics real sportsbook line-setting
      line <- floor(rolling_avg - 0.5)
      if (line < 0.5) line <- 0.5  # minimum line

      ## Hit rate from recent games
      hit_rate <- mean(vals > line)
      ## Clamp to avoid degenerate odds
      hit_rate <- max(min(hit_rate, 0.95), 0.05)

      ## Convert to vigged American odds (~4.76% vig per side)
      vig_factor <- 1.0476
      over_prob_vigged <- min(hit_rate * vig_factor, 0.99)
      under_prob_vigged <- min((1 - hit_rate) * vig_factor, 0.99)

      over_odds <- if (over_prob_vigged >= 0.5) {
        round(-100 * over_prob_vigged / (1 - over_prob_vigged))
      } else {
        round(100 * (1 - over_prob_vigged) / over_prob_vigged)
      }
      under_odds <- if (under_prob_vigged >= 0.5) {
        round(-100 * under_prob_vigged / (1 - under_prob_vigged))
      } else {
        round(100 * (1 - under_prob_vigged) / under_prob_vigged)
      }

      out_rows[[length(out_rows) + 1L]] <- tibble(
        player_name = pname,
        player_id = pid,
        team = pteam,
        stat_type = st,
        line = line,
        over_odds = as.numeric(over_odds),
        under_odds = as.numeric(under_odds),
        bookmaker = "synthetic",
        source = "synthetic_historical",
        last_update_utc = format(as.POSIXct(paste0(as.character(target_date), " 12:00:00"), tz = "UTC"), "%Y-%m-%dT%H:%M:%SZ")
      )
    }
  }

  if (length(out_rows) == 0) return(tibble())
  bind_rows(out_rows)
}

## Generate synthetic prop lines and cache as RDS (matching real prop cache schema).
##
## @param target_date  Date — date to generate lines for.
## @param cache_dir    Directory for prop_lines_*.rds cache files.
## @param player_logs  Optional pre-loaded player logs. If NULL, fetched via provider.
## @return List with elements: date, file, rows, skipped (logical).
generate_and_cache_synthetic_lines <- function(target_date,
                                               cache_dir = file.path("data", "cache"),
                                               player_logs = NULL) {
  target_date <- as.Date(target_date)
  if (is.na(target_date)) return(list(date = target_date, file = NA_character_, rows = 0L, skipped = TRUE))

  ## Do not generate for current/future dates
 if (target_date >= Sys.Date()) {
    return(list(date = target_date, file = NA_character_, rows = 0L, skipped = TRUE))
  }

  ## Skip if real cache already exists
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(target_date, "%Y-%m-%d")))
  if (file.exists(cache_file)) {
    return(list(date = target_date, file = cache_file, rows = 0L, skipped = TRUE))
  }

  ## Fetch player logs if not provided
  if (is.null(player_logs)) {
    if (!exists("provider_fetch_player_logs", mode = "function")) {
      log_warn("provider_fetch_player_logs not available for synthetic line generation")
      return(list(date = target_date, file = NA_character_, rows = 0L, skipped = TRUE))
    }
    lookback <- as.integer(
      if (exists("SYNTHETIC_HISTORICAL_ROLLING_GAMES", inherits = TRUE))
        get("SYNTHETIC_HISTORICAL_ROLLING_GAMES", inherits = TRUE) else 10L
    ) * 3L  # 3x rolling window for safety
    log_start <- target_date - lookback
    res <- tryCatch(
      provider_fetch_player_logs(log_start, target_date),
      error = function(e) {
        log_warn("Failed to fetch player logs for synthetic gen: %s", conditionMessage(e))
        list(data = tibble())
      }
    )
    player_logs <- if (is.data.frame(res)) res else (res$data %||% tibble())
  }

  if (is.null(player_logs) || nrow(player_logs) == 0) {
    return(list(date = target_date, file = NA_character_, rows = 0L, skipped = TRUE))
  }

  synth <- generate_synthetic_prop_lines(target_date, player_logs)
  if (is.null(synth) || nrow(synth) == 0) {
    return(list(date = target_date, file = NA_character_, rows = 0L, skipped = FALSE))
  }

  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  saveRDS(synth, cache_file)
  log_info("Synthetic prop lines generated for %s: %d rows → %s", target_date, nrow(synth), cache_file)
  list(date = target_date, file = cache_file, rows = nrow(synth), skipped = FALSE)
}

## Bulk generate synthetic prop lines for a date range.
##
## @param start_date  Start of range.
## @param end_date    End of range.
## @param cache_dir   Cache directory for prop_lines_*.rds files.
## @return tibble summarizing results per date.
backfill_synthetic_prop_lines <- function(start_date,
                                          end_date,
                                          cache_dir = file.path("data", "cache")) {
  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  if (is.na(start_date) || is.na(end_date) || start_date > end_date) {
    return(tibble(date = as.Date(character()), file = character(), rows = integer(), skipped = logical()))
  }

  ## Fetch all logs once (bulk)
  if (!exists("provider_fetch_player_logs", mode = "function")) {
    log_warn("provider_fetch_player_logs not available; cannot bulk-generate synthetic lines")
    return(tibble(date = as.Date(character()), file = character(), rows = integer(), skipped = logical()))
  }

  lookback <- as.integer(
    if (exists("SYNTHETIC_HISTORICAL_ROLLING_GAMES", inherits = TRUE))
      get("SYNTHETIC_HISTORICAL_ROLLING_GAMES", inherits = TRUE) else 10L
  ) * 3L
  log_start <- start_date - lookback

  res <- tryCatch(
    provider_fetch_player_logs(log_start, end_date),
    error = function(e) {
      log_warn("Bulk log fetch failed for synthetic backfill: %s", conditionMessage(e))
      list(data = tibble())
    }
  )
  all_logs <- if (is.data.frame(res)) res else (res$data %||% tibble())
  if (nrow(all_logs) == 0) {
    log_warn("No player logs available for synthetic backfill")
    return(tibble(date = as.Date(character()), file = character(), rows = integer(), skipped = logical()))
  }

  dates <- seq.Date(start_date, end_date, by = "day")
  results <- list()
  for (d in dates) {
    d <- as.Date(d, origin = "1970-01-01")
    r <- tryCatch(
      generate_and_cache_synthetic_lines(d, cache_dir = cache_dir, player_logs = all_logs),
      error = function(e) {
        log_warn("Synthetic gen failed for %s: %s", d, conditionMessage(e))
        list(date = d, file = NA_character_, rows = 0L, skipped = FALSE)
      }
    )
    results[[length(results) + 1L]] <- tibble(
      date = as.Date(r$date, origin = "1970-01-01"),
      file = as.character(r$file %||% NA_character_),
      rows = as.integer(r$rows %||% 0L),
      skipped = as.logical(r$skipped %||% FALSE)
    )
  }

  summary <- bind_rows(results)
  generated <- sum(!summary$skipped & summary$rows > 0)
  skipped_real <- sum(summary$skipped)
  log_info("Synthetic backfill complete: %d dates, %d generated, %d skipped (real data exists)",
           nrow(summary), generated, skipped_real)
  summary
}
