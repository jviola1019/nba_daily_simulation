## =============================================================================
## NBAmarket.R
## =============================================================================
## PURPOSE: Market comparison and report rendering for player props and team
##          markets.
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(purrr)
  library(tibble)
  library(gt)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

local({
  base_dir <- dirname(sys.frame(1)$ofile %||% getwd())
  for (src in c(
    file.path(base_dir, "R", "nba_utils.R"),
    file.path(base_dir, "R", "publish_policy.R"),
    file.path(base_dir, "R", "probability_contract.R"),
    file.path(base_dir, "R", "statistics_report.R"),
    file.path(base_dir, "NBAmetrics.R")
  )) {
    if (file.exists(src)) {
      tryCatch(source(src), error = function(e) {
        message(sprintf("Note: Could not source %s: %s", basename(src), conditionMessage(e)))
      })
    }
  }
})

.parse_utc_timestamp <- function(x) {
  vals <- as.character(x %||% NA_character_)
  out <- rep(as.POSIXct(NA_real_, origin = "1970-01-01", tz = "UTC"), length(vals))
  for (i in seq_along(vals)) {
    out[[i]] <- tryCatch(
      suppressWarnings(as.POSIXct(
        vals[[i]],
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

.is_parseable_utc <- function(x) {
  ts <- .parse_utc_timestamp(x)
  !is.na(ts)
}

.cohere_stale_fields <- function(last_update_utc, is_stale = NULL) {
  lu <- as.character(last_update_utc %||% NA_character_)
  lu <- trimws(lu)
  lu[lu %in% c("", "NA", "NULL", "null")] <- NA_character_

  st <- if (is.null(is_stale)) {
    rep(NA, length(lu))
  } else {
    as.logical(is_stale)
  }
  if (length(st) == 0 && length(lu) > 0) st <- rep(NA, length(lu))
  if (length(st) > 0 && length(st) != length(lu)) st <- rep(st, length.out = length(lu))

  ts_ok <- .is_parseable_utc(lu)
  st_final <- ifelse(is.na(st), !ts_ok, st | !ts_ok)

  list(
    last_update_utc = lu,
    is_stale = as.logical(st_final)
  )
}

.refresh_age_minutes_from_ref <- function(df, ref_time = Sys.time(), timestamp_col = "last_update_utc") {
  out <- as_tibble(df %||% tibble())
  if (nrow(out) == 0) return(out)
  if (!timestamp_col %in% names(out)) {
    out$age_minutes <- NA_real_
    return(out)
  }
  ts <- .parse_utc_timestamp(out[[timestamp_col]])
  out$age_minutes <- suppressWarnings(as.numeric(difftime(ref_time, ts, units = "mins")))
  out
}

.prop_missing_timestamp_force_stale <- function() {
  if (exists("PROP_MISSING_TIMESTAMP_FORCE_STALE")) {
    return(isTRUE(PROP_MISSING_TIMESTAMP_FORCE_STALE))
  }
  FALSE
}

.recommendation_freshness_guard_config <- function() {
  enabled <- isTRUE(get0("RECOMMENDATION_REQUIRE_FRESH_LINES", ifnotfound = TRUE))
  max_age <- suppressWarnings(as.numeric(
    get0("RECOMMENDATION_MAX_AGE_MINUTES",
         ifnotfound = get0("ODDS_STALENESS_TTL_MINUTES", ifnotfound = 15))
  ))
  if (!is.finite(max_age) || max_age <= 0) max_age <- 15
  list(enabled = enabled, max_age = max_age)
}

.apply_recommendation_freshness_guard <- function(df, ref_time = Sys.time()) {
  out <- as_tibble(df %||% tibble())
  if (nrow(out) == 0) return(out)

  cfg <- .recommendation_freshness_guard_config()
  if (!isTRUE(cfg$enabled)) return(out)

  if (!"scope" %in% names(out)) out$scope <- NA_character_
  if (!"last_update_utc" %in% names(out)) out$last_update_utc <- NA_character_
  if (!"is_stale" %in% names(out)) out$is_stale <- FALSE

  stale <- .cohere_stale_fields(out$last_update_utc, out$is_stale)
  out$last_update_utc <- stale$last_update_utc
  out$is_stale <- stale$is_stale
  ts <- .parse_utc_timestamp(out$last_update_utc)
  timestamp_missing <- as.logical(is.na(ts))
  out$age_minutes <- suppressWarnings(as.numeric(difftime(ref_time, ts, units = "mins")))
  if (.prop_missing_timestamp_force_stale()) {
    out$is_stale <- as.logical(out$is_stale | timestamp_missing)
  } else {
    out$is_stale <- as.logical(out$is_stale)
  }

  pregame_scope <- grepl("^pregame_", as.character(out$scope %||% ""), perl = TRUE)
  fresh <- !out$is_stale & is.finite(out$age_minutes) & out$age_minutes <= cfg$max_age
  keep <- (!pregame_scope) | fresh

  out <- out[keep, , drop = FALSE]
  out$age_minutes <- NULL
  out
}

.is_american_odds_col <- function(col_name) {
  nm <- tolower(as.character(col_name %||% ""))
  ## Exact matches (primary prop tables)
  if (nm %in% c("odds", "odds_over", "odds_under", "over_odds", "under_odds")) return(TRUE)
  ## Diagnostic tables: old_over_odds, new_under_odds, max_abs_odds_top_k, etc.
  ## Exclude delta_* columns (numeric differences, not American odds values)
  if (grepl("^delta", nm)) return(FALSE)
  grepl("(^|_)odds($|_)", nm, perl = TRUE)
}

.format_american_odds_display <- function(x) {
  v <- suppressWarnings(as.numeric(x))
  out <- rep("", length(v))
  ok <- !is.na(v) & is.finite(v)
  if (any(ok)) {
    rounded <- round(v[ok], 0)
    txt <- as.character(as.integer(rounded))
    txt[rounded > 0] <- paste0("+", txt[rounded > 0])
    out[ok] <- txt
  }
  out
}

.is_p_value_col <- function(col_name) {
  nm <- tolower(as.character(col_name %||% ""))
  grepl("(^p_value$|(^|_)p$|pval|p_value|_p$|^logloss_p$|^brier_p$)", nm, perl = TRUE)
}

.format_p_value_display <- function(x) {
  v <- suppressWarnings(as.numeric(x))
  out <- rep("", length(v))
  ok <- !is.na(v) & is.finite(v)
  if (!any(ok)) return(out)
  vv <- v[ok]
  txt <- ifelse(
    vv > 0 & vv < 1e-16,
    "< 1e-16",
    ifelse(vv >= 1e-4, format(round(vv, 6), nsmall = 0, trim = TRUE, scientific = FALSE),
           formatC(vv, format = "e", digits = 2))
  )
  out[ok] <- txt
  out
}

.sanitize_display_text <- function(x) {
  out <- as.character(x %||% "")
  out[is.na(out)] <- ""
  out <- gsub("\\b[0-9a-f]{24,64}\\b", "[id]", out, perl = TRUE)
  out <- gsub("\\b(?:evt|event|game|gid|ply|player|team)[_-]?[0-9a-f]{8,}\\b", "[id]", out, ignore.case = TRUE, perl = TRUE)
  out <- gsub("\\s+", " ", out)
  out <- trimws(out)
  out[out %in% c("[id]", "[id] @ [id]", "[id]|[id]")] <- ""
  out
}

.ui_header_raw_allowlist <- c(
  "n"
)

.humanize_col_header <- function(col_name) {
  nm <- as.character(col_name %||% "")
  nm <- gsub("^[._]+", "", nm)
  nm <- gsub("[._]+", " ", nm)
  nm <- gsub("\\s+", " ", nm)
  nm <- trimws(nm)
  if (!nzchar(nm)) return("column")
  parts <- strsplit(nm, "\\s+", perl = TRUE)[[1]]
  acronyms <- c("id", "ev", "utc", "roi", "auc", "ece", "mce", "df", "qa", "k")
  parts <- vapply(parts, function(part) {
    if (!nzchar(part)) return("")
    if (tolower(part) %in% acronyms) return(toupper(part))
    if (grepl("^[0-9.]+$", part)) return(part)
    paste0(toupper(substr(part, 1, 1)), substr(part, 2, nchar(part)))
  }, character(1))
  trimws(paste(parts[nzchar(parts)], collapse = " "))
}

.display_name_for_col <- function(col_name) {
  nm <- as.character(col_name %||% "")
  if (!nzchar(trimws(nm)) || toupper(trimws(nm)) %in% c("NA", "NULL")) return("column")
  hit <- .col_display_names[nm]
  if (length(hit) == 0 || is.na(hit[[1]]) || !nzchar(hit[[1]])) {
    if (tolower(nm) %in% .ui_header_raw_allowlist) return(nm)
    return(.humanize_col_header(nm))
  }
  as.character(hit[[1]])
}

normalize_player_display <- function(prop_probs, ref_time = Sys.time()) {
  if (is.null(prop_probs) || nrow(prop_probs) == 0) return(tibble())
  df <- prop_probs

  if (!"stat_type" %in% names(df) && "stat" %in% names(df)) df$stat_type <- df$stat
  if (!"stat_type" %in% names(df)) df$stat_type <- NA_character_
  if (!"odds_over" %in% names(df) && "over_odds" %in% names(df)) df$odds_over <- df$over_odds
  if (!"odds_over" %in% names(df)) df$odds_over <- NA_real_
  if (!"odds_under" %in% names(df) && "under_odds" %in% names(df)) df$odds_under <- df$under_odds
  if (!"odds_under" %in% names(df)) df$odds_under <- NA_real_
  if (!"bookmaker" %in% names(df) && "sportsbook" %in% names(df)) df$bookmaker <- df$sportsbook
  if (!"bookmaker" %in% names(df)) df$bookmaker <- NA_character_
  if (!"last_update_utc" %in% names(df) && "last_update" %in% names(df)) df$last_update_utc <- df$last_update
  if (!"last_update_utc" %in% names(df)) df$last_update_utc <- NA_character_
  if (!"is_stale" %in% names(df)) df$is_stale <- NA
  ts_missing_existing <- if ("timestamp_missing" %in% names(df)) as.logical(df$timestamp_missing) else rep(FALSE, nrow(df))
  stale <- .cohere_stale_fields(df$last_update_utc, df$is_stale)
  df$last_update_utc <- stale$last_update_utc
  df$is_stale <- stale$is_stale
  ts <- .parse_utc_timestamp(df$last_update_utc)
  ts_missing_existing[is.na(ts_missing_existing)] <- FALSE
  df$timestamp_missing <- as.logical(ts_missing_existing | is.na(ts))
  ## ISSUE 4/5: Use a single reference time for all age calculations
  df$age_minutes <- suppressWarnings(as.numeric(difftime(ref_time, ts, units = "mins")))
  if (.prop_missing_timestamp_force_stale()) {
    df$is_stale <- as.logical(df$is_stale | df$timestamp_missing)
  } else {
    df$is_stale <- as.logical(df$is_stale)
  }
  df$last_update_utc[is.na(ts)] <- "missing"

  ## ISSUE 3: Collapse probability chain to final model prob
  if (!"model_prob_over_final" %in% names(df)) {
    df$model_prob_over_final <- suppressWarnings(as.numeric(dplyr::coalesce(
      if ("prob_over_recal" %in% names(df)) as.numeric(df$prob_over_recal) else NA_real_,
      if ("blended_prob_over" %in% names(df)) as.numeric(df$blended_prob_over) else NA_real_,
      if ("prob_over_cal" %in% names(df)) as.numeric(df$prob_over_cal) else NA_real_,
      if ("prob_over" %in% names(df)) as.numeric(df$prob_over) else NA_real_
    )))
  }
  if (!"model_prob_under_final" %in% names(df)) {
    df$model_prob_under_final <- suppressWarnings(as.numeric(dplyr::coalesce(
      if ("prob_under_recal" %in% names(df)) as.numeric(df$prob_under_recal) else NA_real_,
      if ("blended_prob_under" %in% names(df)) as.numeric(df$blended_prob_under) else NA_real_,
      if ("prob_under" %in% names(df)) as.numeric(df$prob_under) else NA_real_
    )))
  }

  ## ISSUE 1: Add row_id hash for unique identification
  df$row_id <- vapply(seq_len(nrow(df)), function(i) {
    key <- paste(
      as.character(df$player_name[i] %||% ""),
      as.character(df$stat_type[i] %||% ""),
      as.character(df$line[i] %||% ""),
      as.character(df$bookmaker[i] %||% ""),
      as.character(df$last_update_utc[i] %||% ""),
      sep = "|"
    )
    if (requireNamespace("digest", quietly = TRUE)) {
      substr(digest::digest(key, algo = "md5"), 1, 12)
    } else {
      sprintf("r%d", i)
    }
  }, character(1))

  keep <- c(
    "game_id", "matchup", "player_id", "player_name", "team", "opponent",
    "stat_type", "line",
    "odds_over", "odds_under",
    "model_prob_over_final", "market_prob_over", "ev_over", "stake_units_over", "stake_usd_over",
    "model_prob_under_final", "market_prob_under", "ev_under", "stake_units_under", "stake_usd_under",
    "prob_over", "prob_over_cal", "blended_prob_over", "prob_over_recal",
    "prob_under", "blended_prob_under", "prob_under_recal",
    "bookmaker", "last_update_utc", "is_stale", "timestamp_missing", "age_minutes",
    "row_id"
  )

  df %>%
    mutate(stat_type = tolower(as.character(stat_type))) %>%
    dplyr::select(dplyr::any_of(keep))
}

build_player_prop_table <- function(prop_probs, ref_time = Sys.time()) {
  normalize_player_display(prop_probs, ref_time = ref_time)
}

build_player_recommendations <- function(player_table) {
  .empty_player_recs <- function() {
    tibble(
      event_id = character(), game_id = character(), player_id = character(),
      market_key = character(), market_type = character(),
      matchup = character(), player_name = character(), team = character(),
      stat_type = character(), recommendation_type = character(), selection = character(),
      side = character(), line = numeric(), odds = numeric(), market_prob = numeric(),
      raw_model_prob = numeric(), model_prob = numeric(), ev = numeric(), edge = numeric(), stake_units = numeric(),
      stake_usd = numeric(), bookmaker = character(), last_update_utc = character(),
      is_stale = logical(), why_pick_exists = character(), why_pick_may_be_wrong = character()
    )
  }
  if (is.null(player_table) || nrow(player_table) == 0) return(.empty_player_recs())
  n <- nrow(player_table)
  num_col <- function(nm) {
    if (nm %in% names(player_table)) suppressWarnings(as.numeric(player_table[[nm]])) else rep(NA_real_, n)
  }
  chr_col <- function(nm) {
    if (nm %in% names(player_table)) as.character(player_table[[nm]]) else rep(NA_character_, n)
  }
  lgl_col <- function(nm) {
    if (nm %in% names(player_table)) as.logical(player_table[[nm]]) else rep(FALSE, n)
  }

  stat <- tolower(chr_col("stat_type"))
  line <- num_col("line")
  player <- chr_col("player_name")

  model_prob_over <- dplyr::coalesce(num_col("prob_over_recal"), num_col("blended_prob_over"), num_col("prob_over_cal"), num_col("prob_over"))
  model_prob_under <- dplyr::coalesce(num_col("prob_under_recal"), num_col("blended_prob_under"), num_col("prob_under"))
  market_prob_over <- num_col("market_prob_over")
  market_prob_under <- num_col("market_prob_under")

  over <- tibble(
    event_id = chr_col("event_id"),
    game_id = chr_col("game_id"),
    player_id = chr_col("player_id"),
    market_key = paste0("player_", stat),
    market_type = "player_prop",
    matchup = chr_col("matchup"),
    player_name = player,
    team = chr_col("team"),
    stat_type = stat,
    recommendation_type = "player_prop",
    selection = sprintf("%s %s Over %.1f", player, toupper(stat), line),
    side = "over",
    line = line,
    odds = num_col("odds_over"),
    market_prob = market_prob_over,
    raw_model_prob = dplyr::coalesce(num_col("prob_over_cal"), num_col("blended_prob_over"), num_col("prob_over")),
    model_prob = model_prob_over,
    ev = num_col("ev_over"),
    edge = model_prob_over - market_prob_over,
    stake_units = num_col("stake_units_over"),
    stake_usd = num_col("stake_usd_over"),
    bookmaker = chr_col("bookmaker"),
    last_update_utc = chr_col("last_update_utc"),
    is_stale = lgl_col("is_stale")
  )

  under <- tibble(
    event_id = chr_col("event_id"),
    game_id = chr_col("game_id"),
    player_id = chr_col("player_id"),
    market_key = paste0("player_", stat),
    market_type = "player_prop",
    matchup = chr_col("matchup"),
    player_name = player,
    team = chr_col("team"),
    stat_type = stat,
    recommendation_type = "player_prop",
    selection = sprintf("%s %s Under %.1f", player, toupper(stat), line),
    side = "under",
    line = line,
    odds = num_col("odds_under"),
    market_prob = market_prob_under,
    raw_model_prob = dplyr::coalesce(num_col("prob_under"), num_col("blended_prob_under")),
    model_prob = model_prob_under,
    ev = num_col("ev_under"),
    edge = model_prob_under - market_prob_under,
    stake_units = num_col("stake_units_under"),
    stake_usd = num_col("stake_usd_under"),
    bookmaker = chr_col("bookmaker"),
    last_update_utc = chr_col("last_update_utc"),
    is_stale = lgl_col("is_stale")
  )

  bind_rows(over, under) %>%
    filter(!is.na(ev), ev > 0) %>%
    arrange(desc(ev))
}

build_team_market_table <- function(team_market_table, ref_time = Sys.time()) {
  if (is.null(team_market_table) || nrow(team_market_table) == 0) return(tibble())

  out <- team_market_table %>%
    mutate(
      market_type = tolower(as.character(market_type)),
      side = tolower(as.character(side)),
      is_stale = if ("is_stale" %in% names(team_market_table)) as.logical(is_stale) else NA,
      last_update_utc = if ("last_update_utc" %in% names(team_market_table)) as.character(last_update_utc) else NA_character_
    ) %>%
    dplyr::select(dplyr::any_of(c(
      "event_id", "game_id", "home_team", "away_team", "market_type", "side", "line", "odds",
      "raw_implied_prob", "no_vig_prob", "final_market_prob", "vig_unknown",
      "market_prob", "raw_model_prob", "model_prob", "blended_prob", "ev", "edge", "stake_units", "stake_usd",
      "bookmaker", "last_update_utc", "is_stale"
    ))) %>%
    arrange(desc(ev))
  stale <- .cohere_stale_fields(out$last_update_utc, out$is_stale)
  out$last_update_utc <- stale$last_update_utc
  out$is_stale <- stale$is_stale
  ts_missing_existing <- if ("timestamp_missing" %in% names(out)) as.logical(out$timestamp_missing) else rep(FALSE, nrow(out))
  ts <- .parse_utc_timestamp(out$last_update_utc)
  ts_missing_existing[is.na(ts_missing_existing)] <- FALSE
  out$timestamp_missing <- as.logical(ts_missing_existing | is.na(ts))
  out$age_minutes <- suppressWarnings(as.numeric(difftime(ref_time, ts, units = "mins")))
  if (.prop_missing_timestamp_force_stale()) {
    out$is_stale <- as.logical(out$is_stale | out$timestamp_missing)
  } else {
    out$is_stale <- as.logical(out$is_stale)
  }
  out$last_update_utc[is.na(ts)] <- "missing"
  out
}

build_team_recommendations <- function(team_table) {
  .empty_team_recs <- function() {
    tibble(
      game_id = character(), market_key = character(), market_type = character(),
      matchup = character(), home_team = character(), away_team = character(),
      recommendation_type = character(), selection = character(), side = character(),
      line = numeric(), odds = numeric(), market_prob = numeric(), model_prob = numeric(),
      raw_model_prob = numeric(), ev = numeric(), edge = numeric(), stake_units = numeric(), stake_usd = numeric(),
      bookmaker = character(), last_update_utc = character(), is_stale = logical(),
      why_pick_exists = character(), why_pick_may_be_wrong = character()
    )
  }
  if (is.null(team_table) || nrow(team_table) == 0) return(.empty_team_recs())

  team_table %>%
    filter(!is.na(ev), ev > 0) %>%
    transmute(
      game_id = as.character(game_id %||% event_id %||% NA_character_),
      market_key = .pp_market_key_from_team(market_type),
      market_type = tolower(as.character(market_type)),
      matchup = paste(away_team, "@", home_team),
      home_team = as.character(home_team),
      away_team = as.character(away_team),
      recommendation_type = "team_market",
      selection = ifelse(
        !is.na(line),
        sprintf("%s @ %s | %s %s %.1f", away_team, home_team, toupper(market_type), side, as.numeric(line)),
        sprintf("%s @ %s | %s %s", away_team, home_team, toupper(market_type), side)
      ),
      side = side,
      line = line,
      odds = odds,
      market_prob = market_prob,
      raw_model_prob = suppressWarnings(as.numeric(dplyr::coalesce(raw_model_prob, model_prob, blended_prob))),
      model_prob = blended_prob,
      ev = ev,
      edge = edge,
      stake_units = stake_units,
      stake_usd = stake_usd,
      bookmaker = bookmaker,
      last_update_utc = last_update_utc,
      is_stale = is_stale
    ) %>%
    arrange(desc(ev))
}

.build_pregame_side_balance_panel <- function(player_table, top_k = 25L) {
  pt <- as_tibble(player_table %||% tibble())
  if (nrow(pt) == 0) {
    return(list(summary = tibble(), by_stat = tibble()))
  }
  n <- nrow(pt)
  num_col <- function(nm) if (nm %in% names(pt)) suppressWarnings(as.numeric(pt[[nm]])) else rep(NA_real_, n)
  chr_col <- function(nm) if (nm %in% names(pt)) as.character(pt[[nm]]) else rep(NA_character_, n)
  stat <- tolower(chr_col("stat_type"))
  over_df <- tibble(
    stat_type = stat,
    side = "over",
    ev = num_col("ev_over"),
    stake_units = num_col("stake_units_over"),
    stake_usd = num_col("stake_usd_over"),
    odds = num_col("odds_over"),
    market_prob = num_col("market_prob_over"),
    model_prob = dplyr::coalesce(num_col("model_prob_over_final"), num_col("prob_over_recal"), num_col("blended_prob_over"), num_col("prob_over_cal"), num_col("prob_over"))
  )
  under_df <- tibble(
    stat_type = stat,
    side = "under",
    ev = num_col("ev_under"),
    stake_units = num_col("stake_units_under"),
    stake_usd = num_col("stake_usd_under"),
    odds = num_col("odds_under"),
    market_prob = num_col("market_prob_under"),
    model_prob = dplyr::coalesce(num_col("model_prob_under_final"), num_col("prob_under_recal"), num_col("blended_prob_under"), num_col("prob_under"))
  )
  long <- bind_rows(over_df, under_df) %>%
    mutate(
      stat_type = ifelse(is.na(stat_type) | !nzchar(stat_type), "unknown", stat_type),
      ev = suppressWarnings(as.numeric(ev)),
      stake_units = suppressWarnings(as.numeric(stake_units)),
      stake_usd = suppressWarnings(as.numeric(stake_usd)),
      odds = suppressWarnings(as.numeric(odds)),
      market_prob = suppressWarnings(as.numeric(market_prob)),
      model_prob = suppressWarnings(as.numeric(model_prob)),
      edge = model_prob - market_prob
    )
  pos <- long %>% filter(is.finite(ev), ev > 0)
  top_k <- suppressWarnings(as.integer(top_k))
  if (is.na(top_k) || top_k < 1L) top_k <- 25L
  top_pos <- pos %>% arrange(desc(stake_units), desc(ev), desc(abs(odds))) %>% slice_head(n = top_k)

  summary_tbl <- tibble(
    scope = "current_pregame_slate_unresolved",
    rows_total = as.integer(nrow(pt)),
    pos_ev_over_n = as.integer(sum(pos$side == "over", na.rm = TRUE)),
    pos_ev_under_n = as.integer(sum(pos$side == "under", na.rm = TRUE)),
    pos_ev_under_share = ifelse(nrow(pos) > 0, mean(pos$side == "under", na.rm = TRUE), NA_real_),
    top_k = as.integer(top_k),
    top_k_over_n = as.integer(sum(top_pos$side == "over", na.rm = TRUE)),
    top_k_under_n = as.integer(sum(top_pos$side == "under", na.rm = TRUE)),
    mean_pos_ev_over = ifelse(any(pos$side == "over"), mean(pos$ev[pos$side == "over"], na.rm = TRUE), NA_real_),
    mean_pos_ev_under = ifelse(any(pos$side == "under"), mean(pos$ev[pos$side == "under"], na.rm = TRUE), NA_real_),
    mean_pos_stake_usd_over = ifelse(any(pos$side == "over"), mean(pos$stake_usd[pos$side == "over"], na.rm = TRUE), NA_real_),
    mean_pos_stake_usd_under = ifelse(any(pos$side == "under"), mean(pos$stake_usd[pos$side == "under"], na.rm = TRUE), NA_real_),
    max_abs_odds_top_k = ifelse(nrow(top_pos) > 0, max(abs(top_pos$odds), na.rm = TRUE), NA_real_)
  )

  by_stat_tbl <- long %>%
    group_by(stat_type) %>%
    summarise(
      rows = n() / 2L,
      pos_ev_over_n = sum(side == "over" & is.finite(ev) & ev > 0, na.rm = TRUE),
      pos_ev_under_n = sum(side == "under" & is.finite(ev) & ev > 0, na.rm = TRUE),
      pos_ev_under_share = {
        den <- pos_ev_over_n + pos_ev_under_n
        ifelse(den > 0, pos_ev_under_n / den, NA_real_)
      },
      mean_ev_over = ifelse(any(side == "over" & is.finite(ev)), mean(ev[side == "over"], na.rm = TRUE), NA_real_),
      mean_ev_under = ifelse(any(side == "under" & is.finite(ev)), mean(ev[side == "under"], na.rm = TRUE), NA_real_),
      mean_edge_over = ifelse(any(side == "over" & is.finite(edge)), mean(edge[side == "over"], na.rm = TRUE), NA_real_),
      mean_edge_under = ifelse(any(side == "under" & is.finite(edge)), mean(edge[side == "under"], na.rm = TRUE), NA_real_),
      mean_pos_stake_usd_over = ifelse(any(side == "over" & is.finite(ev) & ev > 0 & is.finite(stake_usd)), mean(stake_usd[side == "over" & ev > 0], na.rm = TRUE), NA_real_),
      mean_pos_stake_usd_under = ifelse(any(side == "under" & is.finite(ev) & ev > 0 & is.finite(stake_usd)), mean(stake_usd[side == "under" & ev > 0], na.rm = TRUE), NA_real_),
      .groups = "drop"
    ) %>%
    arrange(desc(pos_ev_under_share), stat_type)

  list(summary = summary_tbl, by_stat = by_stat_tbl)
}

.build_team_minutes_norm_panel <- function(team_market_rows) {
  tm <- as_tibble(team_market_rows %||% tibble())
  req <- c("home_team", "away_team", "team_minutes_norm_applied", "home_team_projected_minutes",
           "away_team_projected_minutes", "home_team_points_scale", "away_team_points_scale")
  if (nrow(tm) == 0 || !all(req %in% names(tm))) {
    return(tibble())
  }
  tm %>%
    mutate(
      game_id = as.character(game_id %||% event_id %||% NA_character_),
      matchup = paste(as.character(away_team), "@", as.character(home_team)),
      team_minutes_norm_applied = as.logical(team_minutes_norm_applied),
      home_team_projected_minutes = suppressWarnings(as.numeric(home_team_projected_minutes)),
      away_team_projected_minutes = suppressWarnings(as.numeric(away_team_projected_minutes)),
      home_team_points_scale = suppressWarnings(as.numeric(home_team_points_scale)),
      away_team_points_scale = suppressWarnings(as.numeric(away_team_points_scale)),
      raw_model_prob = suppressWarnings(as.numeric(raw_model_prob)),
      blended_prob = suppressWarnings(as.numeric(blended_prob)),
      market_type = tolower(as.character(market_type %||% "unknown"))
    ) %>%
    group_by(game_id, matchup) %>%
    summarise(
      rows = n(),
      markets_present = paste(sort(unique(market_type)), collapse = ", "),
      team_minutes_norm_applied = any(team_minutes_norm_applied, na.rm = TRUE),
      home_team_projected_minutes = suppressWarnings(max(home_team_projected_minutes, na.rm = TRUE)),
      away_team_projected_minutes = suppressWarnings(max(away_team_projected_minutes, na.rm = TRUE)),
      home_team_points_scale = suppressWarnings(min(home_team_points_scale, na.rm = TRUE)),
      away_team_points_scale = suppressWarnings(min(away_team_points_scale, na.rm = TRUE)),
      raw_model_prob_p90 = ifelse(any(is.finite(raw_model_prob)), as.numeric(stats::quantile(raw_model_prob, 0.9, na.rm = TRUE)), NA_real_),
      blended_prob_p90 = ifelse(any(is.finite(blended_prob)), as.numeric(stats::quantile(blended_prob, 0.9, na.rm = TRUE)), NA_real_),
      .groups = "drop"
    ) %>%
    mutate(
      total_scale_abs_delta = abs(1 - home_team_points_scale) + abs(1 - away_team_points_scale)
    ) %>%
    arrange(desc(team_minutes_norm_applied), desc(total_scale_abs_delta), matchup)
}

.select_best_price_by_market <- function(df) {
  if (is.null(df) || nrow(df) == 0) return(df)
  if (!exists("american_to_decimal", mode = "function")) return(df)
  group_cols <- intersect(c("scope", "game_id", "market_key", "selection", "side", "line"), names(df))
  if (length(group_cols) == 0) return(df)
  df %>%
    mutate(
      .dec = suppressWarnings(as.numeric(american_to_decimal(odds))),
      .dec = ifelse(is.na(.dec) | !is.finite(.dec), -Inf, .dec)
    ) %>%
    group_by(across(all_of(group_cols))) %>%
    arrange(desc(.dec), .by_group = TRUE) %>%
    slice(1L) %>%
    ungroup() %>%
    dplyr::select(-.dec)
}

render_table_gt <- function(df, title = "Table", subtitle = NULL) {
  df <- .strip_id_cols(df)  ## Guard against ID leakage
  if (is.null(df) || nrow(df) == 0) {
    return(gt(tibble(Message = "No rows available")) %>% tab_header(title = title))
  }

  prob_cols <- names(df)[grepl("prob", names(df), ignore.case = TRUE)]
  num_cols <- names(df)[sapply(df, is.numeric)]
  ev_cols <- intersect(c("ev", "ev_over", "ev_under", "edge"), names(df))
  usd_cols <- intersect(c("stake_usd", "stake_usd_over", "stake_usd_under"), names(df))

  tbl <- gt(df) %>% tab_header(title = title)
  if (!is.null(subtitle)) tbl <- tbl %>% tab_source_note(source_note = subtitle)

  if (length(prob_cols) > 0) {
    tbl <- tbl %>% fmt_percent(columns = all_of(prob_cols), decimals = 1)
  }
  if (length(ev_cols) > 0) {
    tbl <- tbl %>% fmt_number(columns = all_of(ev_cols), decimals = 3)
  }
  if (length(usd_cols) > 0) {
    tbl <- tbl %>% fmt_currency(columns = all_of(usd_cols), currency = "USD", decimals = 2)
  }
  if (length(setdiff(num_cols, c(ev_cols, usd_cols))) > 0) {
    tbl <- tbl %>% fmt_number(columns = all_of(setdiff(num_cols, c(ev_cols, usd_cols))), decimals = 2)
  }

  tbl
}

render_player_prop_table <- function(player_table) {
  render_table_gt(player_table, title = "Player Props")
}

build_data_quality_panel <- function(all_props, team_table, excluded_rows, freshness) {
  props <- all_props %||% tibble()
  teams <- team_table %||% tibble()
  excluded <- excluded_rows %||% tibble()
  if (!"bookmaker" %in% names(props)) props$bookmaker <- NA_character_
  if (!"bookmaker" %in% names(teams)) teams$bookmaker <- NA_character_

  book_cov <- bind_rows(
    props %>% transmute(bookmaker = as.character(bookmaker), source_type = "player_props"),
    teams %>% transmute(bookmaker = as.character(bookmaker), source_type = "team_markets")
  ) %>%
    filter(!is.na(bookmaker), nzchar(bookmaker)) %>%
    count(source_type, bookmaker, sort = TRUE)

  stale_props <- if ("is_stale" %in% names(props)) sum(props$is_stale, na.rm = TRUE) else 0
  stale_teams <- if ("is_stale" %in% names(teams)) sum(teams$is_stale, na.rm = TRUE) else 0
  ts_missing_props <- if ("timestamp_missing" %in% names(props)) sum(as.logical(props$timestamp_missing), na.rm = TRUE) else NA_integer_
  ts_missing_teams <- if ("timestamp_missing" %in% names(teams)) sum(as.logical(teams$timestamp_missing), na.rm = TRUE) else NA_integer_

  excl_counts <- if (nrow(excluded) > 0 && "exclusion_reason" %in% names(excluded)) {
    excluded %>% count(exclusion_reason, sort = TRUE)
  } else {
    tibble(exclusion_reason = "none", n = 0)
  }

  freshness_line <- if (!is.null(freshness) && length(freshness) > 0 && !is.na(freshness$min %||% NA_real_)) {
    sprintf("last_update age (minutes): min %.0f | median %.0f | max %.0f",
            freshness$min, freshness$median, freshness$max)
  } else {
    "last_update age: unavailable"
  }

  list(
    coverage_html = if (nrow(book_cov) > 0) as_raw_html(render_table_gt(book_cov, title = "Bookmaker Coverage")) else "<p>No bookmaker coverage data.</p>",
    excluded_html = if (nrow(excl_counts) > 0) as_raw_html(render_table_gt(excl_counts, title = "Excluded Rows by Reason")) else "<p>No exclusions.</p>",
    freshness_line = freshness_line,
    stale_line = sprintf(
      "stale rows flagged: player props %d | team markets %d | timestamp_missing: player props %s | team markets %s",
      stale_props,
      stale_teams,
      ifelse(is.na(ts_missing_props), "n/a", as.character(ts_missing_props)),
      ifelse(is.na(ts_missing_teams), "n/a", as.character(ts_missing_teams))
    )
  )
}

generate_prop_report <- function(results, output_dir = OUTPUT_DIR, date = Sys.Date()) {
  render_nba_latest_html(
    results = results,
    run_date = as.Date(date),
    output_path = file.path("output", "nba_latest.html")
  )
}

.build_tabbed_html <- function(date_str,
                               summary_html,
                               players_html,
                               teams_html,
                               recs_html,
                               diagnostics_html,
                               n_games = 0,
                               n_player_props = 0,
                               n_team_markets = 0,
                               n_recs = 0) {
  gen_time <- format(Sys.time(), "%Y-%m-%d %H:%M %Z")
  paste0(
    "<!DOCTYPE html>\n",
    "<html lang=\"en\">\n",
    "<head>\n",
    "<meta charset=\"UTF-8\">\n",
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\n",
    "<title>NBA Daily Monte Carlo - ", date_str, "</title>\n",
    "<style>\n",
    "  :root {\n",
    "    --bg: #f5f6f8;\n",
    "    --panel: #ffffff;\n",
    "    --text: #111111;\n",
    "    --muted: #5f6570;\n",
    "    --line: #d9dee5;\n",
    "    --accent: #0f172a;\n",
    "    --accent-soft: #eef2ff;\n",
    "  }\n",
    "  * { box-sizing: border-box; }\n",
    "  body { margin: 0; font-family: \"Segoe UI\", Tahoma, Arial, sans-serif; background: var(--bg); color: var(--text); }\n",
    "  .shell { max-width: 1400px; margin: 0 auto; padding: 18px; }\n",
    "  .header { background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 18px; }\n",
    "  .title { margin: 0; font-size: 24px; letter-spacing: 0.2px; }\n",
    "  .meta { margin-top: 6px; color: var(--muted); font-size: 13px; }\n",
    "  .kpis { display: grid; grid-template-columns: repeat(4, minmax(120px, 1fr)); gap: 10px; margin-top: 14px; }\n",
    "  .kpi { background: var(--accent-soft); border: 1px solid var(--line); border-radius: 10px; padding: 10px; }\n",
    "  .kpi .k { color: var(--muted); font-size: 12px; }\n",
    "  .kpi .v { font-size: 20px; font-weight: 700; margin-top: 2px; }\n",
    "  .toolbar { margin-top: 12px; background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 10px; display: flex; flex-wrap: wrap; gap: 10px; align-items: center; }\n",
    "  .toolbar input { width: 340px; max-width: 100%; border: 1px solid var(--line); border-radius: 8px; padding: 8px 10px; }\n",
    "  .tabs { margin-top: 12px; display: flex; flex-wrap: wrap; gap: 8px; }\n",
    "  .tab { border: 1px solid var(--line); background: var(--panel); border-radius: 8px; padding: 8px 12px; cursor: pointer; color: var(--muted); }\n",
    "  .tab.active { background: var(--accent); color: #fff; border-color: var(--accent); }\n",
    "  .panel { margin-top: 12px; background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 14px; display: none; }\n",
    "  .panel.active { display: block; }\n",
    "  .foot { color: var(--muted); font-size: 12px; margin-top: 14px; }\n",
    "  @media (max-width: 960px) { .kpis { grid-template-columns: repeat(2, minmax(120px, 1fr)); } }\n",
    "</style>\n",
    "</head>\n",
    "<body>\n",
    "<div class=\"shell\">\n",
    "  <div class=\"header\">\n",
    "    <h1 class=\"title\">NBA Daily Monte Carlo</h1>\n",
    "    <div class=\"meta\">", date_str, " | Generated ", gen_time, "</div>\n",
    "    <div class=\"kpis\">\n",
    "      <div class=\"kpi\"><div class=\"k\">Games</div><div class=\"v\">", n_games, "</div></div>\n",
    "      <div class=\"kpi\"><div class=\"k\">Player Props</div><div class=\"v\">", n_player_props, "</div></div>\n",
    "      <div class=\"kpi\"><div class=\"k\">Team Markets</div><div class=\"v\">", n_team_markets, "</div></div>\n",
    "      <div class=\"kpi\"><div class=\"k\">+EV Recs</div><div class=\"v\">", n_recs, "</div></div>\n",
    "    </div>\n",
    "  </div>\n",
    "  <div class=\"toolbar\">\n",
    "    <input id=\"searchInput\" type=\"text\" placeholder=\"Search tables...\" oninput=\"filterTables()\">\n",
    "  </div>\n",
    "  <div class=\"tabs\">\n",
    "    <button class=\"tab active\" onclick=\"showTab(event,'summary')\">Summary</button>\n",
    "    <button class=\"tab\" onclick=\"showTab(event,'players')\">Player Props</button>\n",
    "    <button class=\"tab\" onclick=\"showTab(event,'teams')\">Teams</button>\n",
    "    <button class=\"tab\" onclick=\"showTab(event,'recs')\">Recommendations</button>\n",
    "    <button class=\"tab\" onclick=\"showTab(event,'diagnostics')\">Diagnostics</button>\n",
    "  </div>\n\n",
    "  <section id=\"summary\" class=\"panel active\">", summary_html, "</section>\n",
    "  <section id=\"players\" class=\"panel\">", players_html, "</section>\n",
    "  <section id=\"teams\" class=\"panel\">", teams_html, "</section>\n",
    "  <section id=\"recs\" class=\"panel\">", recs_html, "</section>\n",
    "  <section id=\"diagnostics\" class=\"panel\">", diagnostics_html, "</section>\n\n",
    "  <div class=\"foot\">Research output only. Betting carries risk.</div>\n",
    "</div>\n",
    "<script>\n",
    "function showTab(evt, id) {\n",
    "  document.querySelectorAll('.panel').forEach(function(el){ el.classList.remove('active'); });\n",
    "  document.querySelectorAll('.tab').forEach(function(el){ el.classList.remove('active'); });\n",
    "  document.getElementById(id).classList.add('active');\n",
    "  evt.currentTarget.classList.add('active');\n",
    "}\n",
    "function filterTables() {\n",
    "  var q = document.getElementById('searchInput').value.toLowerCase();\n",
    "  var rows = document.querySelectorAll('table tr');\n",
    "  rows.forEach(function(r) {\n",
    "    if (r.querySelector('th')) return;\n",
    "    var txt = r.textContent.toLowerCase();\n",
    "    r.style.display = txt.indexOf(q) >= 0 ? '' : 'none';\n",
    "  });\n",
    "}\n",
    "</script>\n",
    "</body>\n",
    "</html>\n"
  )
}

.escape_html <- function(x) {
  x <- as.character(x %||% "")
  x <- gsub("&", "&amp;", x, fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE)
  x <- gsub("\"", "&quot;", x, fixed = TRUE)
  x
}

.truncate_with_tooltip <- function(x, max_chars = 64L) {
  x <- as.character(x %||% "")
  ifelse(
    nchar(x) > max_chars,
    sprintf("<span class=\"truncate\" title=\"%s\">%s...</span>", .escape_html(x), .escape_html(substr(x, 1, max_chars))),
    .escape_html(x)
  )
}

## Strip internal ID columns from display tables (keep for validation/CSV)
.strip_id_cols <- function(df) {
  if (is.null(df) || nrow(df) == 0) return(df)
  cols <- names(df)
  id_cols <- c("game_id", "player_id", "event_id", "source_event_id", "source_game_id")
  id_like <- cols[grepl("(^|_)id$", cols, ignore.case = TRUE)]
  drop <- intersect(cols, unique(c(id_cols, id_like)))
  if (length(drop) > 0) df <- df %>% dplyr::select(-all_of(drop))
  df
}

.sanitize_unknown_strings <- function(df) {
  if (is.null(df) || nrow(df) == 0) return(df)
  out <- df
  char_cols <- names(out)[vapply(out, is.character, logical(1))]
  if (length(char_cols) > 0) {
    out <- out %>%
      mutate(across(all_of(char_cols), ~ {
        v <- as.character(.x)
        u <- toupper(trimws(v))
        v[u %in% c("UNK", "UNKNOWN")] <- ""
        v
      }))
  }
  out
}

.flatten_list_columns <- function(df) {
  if (is.null(df) || nrow(df) == 0) return(df)
  list_cols <- names(df)[vapply(df, is.list, logical(1))]
  if (length(list_cols) > 0) {
    df[list_cols] <- lapply(df[list_cols], function(col) {
      vapply(col, function(v) {
        if (is.null(v) || length(v) == 0) return(NA_character_)
        paste(unlist(v), collapse = ";")
      }, character(1))
    })
  }
  df
}

.collect_player_table <- function(results, ref_time = Sys.time()) {
  props <- map_dfr(results$results %||% list(), function(game) {
    if (!is.null(game$prop_probs) && nrow(game$prop_probs) > 0) {
      game$prop_probs %>%
        mutate(
          game_id = as.character(game$game_id %||% game_id %||% NA_character_),
          matchup = paste(game$away_team %||% "?", "@", game$home_team %||% "?"),
          game_status = as.character(game$game_status %||% NA_character_),
          status_source = as.character(game$status_source %||% NA_character_),
          status_updated_utc = as.character(game$status_updated_utc %||% NA_character_)
        )
    }
  })
  build_player_prop_table(.flatten_list_columns(props), ref_time = ref_time)
}

.collect_live_table <- function(results) {
  live_props <- map_dfr(results$results %||% list(), function(game) {
    if (is.null(game$live_prop_probs) || nrow(game$live_prop_probs) == 0) return(tibble())
    lp <- .flatten_list_columns(game$live_prop_probs)
    if (!"stat_type" %in% names(lp) && "stat" %in% names(lp)) lp$stat_type <- lp$stat
    if (!"over_odds" %in% names(lp) && "odds_over" %in% names(lp)) lp$over_odds <- lp$odds_over
    if (!"under_odds" %in% names(lp) && "odds_under" %in% names(lp)) lp$under_odds <- lp$odds_under
    if (!"bookmaker" %in% names(lp)) lp$bookmaker <- NA_character_
    if (!"source" %in% names(lp)) lp$source <- NA_character_
    if (!"last_update_utc" %in% names(lp)) lp$last_update_utc <- NA_character_
    if (!"is_stale" %in% names(lp)) lp$is_stale <- FALSE
    if (!"current_value" %in% names(lp)) lp$current_value <- NA_real_
    if (!"period" %in% names(lp)) lp$period <- NA_integer_
    if (!"seconds_remaining" %in% names(lp)) lp$seconds_remaining <- NA_real_
    if (!"score_state" %in% names(lp)) lp$score_state <- NA_character_
    if (!"clock_state" %in% names(lp)) lp$clock_state <- NA_character_
    if (!"home_score_current" %in% names(lp)) lp$home_score_current <- NA_real_
    if (!"away_score_current" %in% names(lp)) lp$away_score_current <- NA_real_

    over_rows <- lp %>%
      transmute(
        game_id = as.character(game$game_id %||% game_id %||% NA_character_),
        matchup = paste(game$away_team %||% "?", "@", game$home_team %||% "?"),
        live_type = "player_prop_live",
        market_type = "player_prop",
        player_id = as.character(player_id),
        player_name = as.character(player_name),
        stat_type = tolower(as.character(stat_type)),
        side = "over",
        line = suppressWarnings(as.numeric(line)),
        odds = suppressWarnings(as.numeric(over_odds)),
        market_prob = suppressWarnings(as.numeric(market_prob_over)),
        model_prob = suppressWarnings(as.numeric(blended_prob_over)),
        ev = suppressWarnings(as.numeric(ev_over)),
        edge = suppressWarnings(as.numeric(edge_over)),
        stake_units = suppressWarnings(as.numeric(stake_units_over)),
        stake_usd = suppressWarnings(as.numeric(stake_usd_over)),
        bookmaker = as.character(bookmaker),
        source = as.character(source),
        last_update_utc = as.character(last_update_utc),
        is_stale = as.logical(is_stale),
        current_value = suppressWarnings(as.numeric(current_value)),
        home_score_current = suppressWarnings(as.numeric(home_score_current)),
        away_score_current = suppressWarnings(as.numeric(away_score_current)),
        score_state = as.character(score_state),
        clock_state = as.character(clock_state),
        live_state_updated_utc = as.character(game$status_updated_utc %||% NA_character_),
        period = suppressWarnings(as.integer(period)),
        seconds_remaining = suppressWarnings(as.numeric(seconds_remaining)),
        selection = sprintf("%s %s Over %.1f", player_name, toupper(stat_type), line)
      )

    under_rows <- lp %>%
      transmute(
        game_id = as.character(game$game_id %||% game_id %||% NA_character_),
        matchup = paste(game$away_team %||% "?", "@", game$home_team %||% "?"),
        live_type = "player_prop_live",
        market_type = "player_prop",
        player_id = as.character(player_id),
        player_name = as.character(player_name),
        stat_type = tolower(as.character(stat_type)),
        side = "under",
        line = suppressWarnings(as.numeric(line)),
        odds = suppressWarnings(as.numeric(under_odds)),
        market_prob = suppressWarnings(as.numeric(market_prob_under)),
        model_prob = suppressWarnings(as.numeric(blended_prob_under)),
        ev = suppressWarnings(as.numeric(ev_under)),
        edge = suppressWarnings(as.numeric(edge_under)),
        stake_units = suppressWarnings(as.numeric(stake_units_under)),
        stake_usd = suppressWarnings(as.numeric(stake_usd_under)),
        bookmaker = as.character(bookmaker),
        source = as.character(source),
        last_update_utc = as.character(last_update_utc),
        is_stale = as.logical(is_stale),
        current_value = suppressWarnings(as.numeric(current_value)),
        home_score_current = suppressWarnings(as.numeric(home_score_current)),
        away_score_current = suppressWarnings(as.numeric(away_score_current)),
        score_state = as.character(score_state),
        clock_state = as.character(clock_state),
        live_state_updated_utc = as.character(game$status_updated_utc %||% NA_character_),
        period = suppressWarnings(as.integer(period)),
        seconds_remaining = suppressWarnings(as.numeric(seconds_remaining)),
        selection = sprintf("%s %s Under %.1f", player_name, toupper(stat_type), line)
      )

    bind_rows(over_rows, under_rows)
  })

  live_teams <- map_dfr(results$results %||% list(), function(game) {
    if (is.null(game$live_team_market_probs) || nrow(game$live_team_market_probs) == 0) return(tibble())
    lt <- .flatten_list_columns(game$live_team_market_probs)
    if (!"market_type" %in% names(lt)) lt$market_type <- NA_character_
    if (!"side" %in% names(lt)) lt$side <- NA_character_
    if (!"line" %in% names(lt)) lt$line <- NA_real_
    if (!"odds" %in% names(lt)) lt$odds <- NA_real_
    if (!"market_prob" %in% names(lt)) lt$market_prob <- NA_real_
    if (!"blended_prob" %in% names(lt) && "model_prob" %in% names(lt)) lt$blended_prob <- lt$model_prob
    if (!"blended_prob" %in% names(lt)) lt$blended_prob <- NA_real_
    if (!"ev" %in% names(lt)) lt$ev <- NA_real_
    if (!"edge" %in% names(lt)) lt$edge <- NA_real_
    if (!"stake_units" %in% names(lt) && "stake" %in% names(lt)) lt$stake_units <- suppressWarnings(as.numeric(lt$stake))
    if (!"stake_units" %in% names(lt)) lt$stake_units <- NA_real_
    if (!"stake_usd" %in% names(lt)) lt$stake_usd <- NA_real_
    if (!"bookmaker" %in% names(lt)) lt$bookmaker <- NA_character_
    if (!"source" %in% names(lt)) lt$source <- NA_character_
    if (!"last_update_utc" %in% names(lt)) lt$last_update_utc <- NA_character_
    if (!"is_stale" %in% names(lt)) lt$is_stale <- FALSE
    if (!"period" %in% names(lt)) lt$period <- NA_integer_
    if (!"seconds_remaining" %in% names(lt)) lt$seconds_remaining <- NA_real_
    if (!"score_state" %in% names(lt)) lt$score_state <- NA_character_
    if (!"clock_state" %in% names(lt)) lt$clock_state <- NA_character_
    if (!"home_score_current" %in% names(lt)) lt$home_score_current <- NA_real_
    if (!"away_score_current" %in% names(lt)) lt$away_score_current <- NA_real_

    lt %>%
      transmute(
        game_id = as.character(game$game_id %||% game_id %||% NA_character_),
        matchup = paste(game$away_team %||% "?", "@", game$home_team %||% "?"),
        live_type = "team_market_live",
        market_type = tolower(as.character(market_type)),
        player_id = NA_character_,
        player_name = NA_character_,
        stat_type = NA_character_,
        side = tolower(as.character(side)),
        line = suppressWarnings(as.numeric(line)),
        odds = suppressWarnings(as.numeric(odds)),
        market_prob = suppressWarnings(as.numeric(market_prob)),
        model_prob = suppressWarnings(as.numeric(blended_prob)),
        ev = suppressWarnings(as.numeric(ev)),
        edge = suppressWarnings(as.numeric(edge)),
        stake_units = suppressWarnings(as.numeric(stake_units)),
        stake_usd = suppressWarnings(as.numeric(stake_usd)),
        bookmaker = as.character(bookmaker),
        source = as.character(source),
        last_update_utc = as.character(last_update_utc),
        is_stale = as.logical(is_stale),
        current_value = NA_real_,
        home_score_current = suppressWarnings(as.numeric(home_score_current)),
        away_score_current = suppressWarnings(as.numeric(away_score_current)),
        score_state = as.character(score_state),
        clock_state = as.character(clock_state),
        live_state_updated_utc = as.character(game$status_updated_utc %||% NA_character_),
        period = suppressWarnings(as.integer(period)),
        seconds_remaining = suppressWarnings(as.numeric(seconds_remaining)),
        selection = sprintf("%s %s %s", matchup, toupper(market_type), side)
      )
  })

  out <- bind_rows(live_props, live_teams)
  if (nrow(out) == 0) {
    return(tibble(
      game_id = character(),
      matchup = character(),
      live_type = character(),
      market_type = character(),
      player_id = character(),
      player_name = character(),
      stat_type = character(),
      side = character(),
      line = numeric(),
      odds = numeric(),
      market_prob = numeric(),
      model_prob = numeric(),
      ev = numeric(),
      edge = numeric(),
      stake_units = numeric(),
      stake_usd = numeric(),
      bookmaker = character(),
      source = character(),
      last_update_utc = character(),
      is_stale = logical(),
      current_value = numeric(),
      home_score_current = numeric(),
      away_score_current = numeric(),
      score_state = character(),
      clock_state = character(),
      live_state_updated_utc = character(),
      period = integer(),
      seconds_remaining = numeric(),
      selection = character()
    ))
  }
  if (!"market_type" %in% names(out)) out$market_type <- NA_character_
  if (!"side" %in% names(out)) out$side <- NA_character_
  if (!"ev" %in% names(out)) out$ev <- NA_real_
  live_dedup_keys <- intersect(c("game_id", "live_type", "player_id", "market_type", "side", "line"), names(out))
  if (nrow(out) > 0 && length(live_dedup_keys) >= 5) {
    out <- out %>%
      mutate(
        .odds_num = suppressWarnings(as.numeric(odds)),
        .odds_dec = if (exists("american_to_decimal", mode = "function")) suppressWarnings(as.numeric(american_to_decimal(.odds_num))) else .odds_num,
        .odds_dec = ifelse(is.na(.odds_dec) | !is.finite(.odds_dec), -Inf, .odds_dec),
        .ts_sort = suppressWarnings(as.numeric(.parse_utc_timestamp(last_update_utc)))
      ) %>%
      group_by(across(all_of(live_dedup_keys))) %>%
      arrange(desc(.odds_dec), desc(.ts_sort), .by_group = TRUE) %>%
      slice(1L) %>%
      ungroup() %>%
      dplyr::select(-.odds_num, -.odds_dec, -.ts_sort)
  }

  out %>%
    mutate(
      market_type = tolower(as.character(market_type)),
      side = tolower(as.character(side))
    ) %>%
    {
      stale <- .cohere_stale_fields(.$last_update_utc, .$is_stale)
      .$last_update_utc <- stale$last_update_utc
      .$is_stale <- stale$is_stale
      ts_missing_existing <- if ("timestamp_missing" %in% names(.)) as.logical(.$timestamp_missing) else rep(FALSE, nrow(.))
      ts <- .parse_utc_timestamp(.$last_update_utc)
      ts_missing_existing[is.na(ts_missing_existing)] <- FALSE
      .$timestamp_missing <- as.logical(ts_missing_existing | is.na(ts))
      .$age_minutes <- suppressWarnings(as.numeric(difftime(Sys.time(), ts, units = "mins")))
      if (.prop_missing_timestamp_force_stale()) {
        .$is_stale <- as.logical(.$is_stale | .$timestamp_missing)
      } else {
        .$is_stale <- as.logical(.$is_stale)
      }
      .$last_update_utc[is.na(ts)] <- "missing"
      .
    } %>%
    arrange(desc(ev))
}

.collect_live_player_projection_table <- function(results, max_rows = 500L) {
  rows <- map_dfr(results$results %||% list(), function(game) {
    ps <- as_tibble(game$live_player_summary %||% tibble())
    if (nrow(ps) == 0) return(tibble())
    if (!"player_name" %in% names(ps)) ps$player_name <- NA_character_
    if (!"team" %in% names(ps)) ps$team <- NA_character_
    if (!"stat_type" %in% names(ps)) ps$stat_type <- NA_character_
    if (!"current_value" %in% names(ps)) ps$current_value <- NA_real_
    if (!"expected_final" %in% names(ps)) ps$expected_final <- NA_real_
    if (!"p10_final" %in% names(ps)) ps$p10_final <- NA_real_
    if (!"p90_final" %in% names(ps)) ps$p90_final <- NA_real_
    if (!"period" %in% names(ps)) ps$period <- NA_integer_
    if (!"seconds_remaining" %in% names(ps)) ps$seconds_remaining <- NA_real_
    ps %>%
      transmute(
        game_id = as.character(game$game_id %||% game_id %||% NA_character_),
        matchup = paste(game$away_team %||% "?", "@", game$home_team %||% "?"),
        player_name = as.character(player_name),
        team = as.character(team),
        stat_type = tolower(as.character(stat_type)),
        current_value = suppressWarnings(as.numeric(current_value)),
        expected_final = suppressWarnings(as.numeric(expected_final)),
        remaining_projection = suppressWarnings(as.numeric(expected_final - current_value)),
        p10_final = suppressWarnings(as.numeric(p10_final)),
        p90_final = suppressWarnings(as.numeric(p90_final)),
        period = suppressWarnings(as.integer(period)),
        seconds_remaining = suppressWarnings(as.numeric(seconds_remaining))
      )
  })
  if (nrow(rows) == 0) return(rows)
  dedup_keys <- c("game_id", "player_name", "team", "stat_type")
  if (all(dedup_keys %in% names(rows))) {
    rows <- rows %>%
      mutate(
        .period_rank = ifelse(is.finite(period), as.numeric(period), -Inf),
        .sec_rank = ifelse(is.finite(seconds_remaining), -as.numeric(seconds_remaining), -Inf),
        .time_rank = (.period_rank * 1e6) + .sec_rank
      ) %>%
      group_by(across(all_of(dedup_keys))) %>%
      arrange(desc(.time_rank), .by_group = TRUE) %>%
      slice(1L) %>%
      ungroup() %>%
      dplyr::select(-.period_rank, -.sec_rank, -.time_rank)
  }
  n_keep <- min(as.integer(max_rows %||% 500L), nrow(rows))
  rows %>%
    arrange(matchup, player_name, stat_type) %>%
    tail(n_keep)
}

.collect_live_team_projection_table <- function(results) {
  rows <- map_dfr(results$results %||% list(), function(game) {
    tp <- as_tibble(game$live_team_projection %||% tibble())
    if (nrow(tp) == 0) return(tibble())
    if (!"home_team" %in% names(tp)) tp$home_team <- as.character(game$home_team %||% NA_character_)
    if (!"away_team" %in% names(tp)) tp$away_team <- as.character(game$away_team %||% NA_character_)
    if (!"home_score_current" %in% names(tp)) tp$home_score_current <- NA_real_
    if (!"away_score_current" %in% names(tp)) tp$away_score_current <- NA_real_
    if (!"expected_home_final" %in% names(tp)) tp$expected_home_final <- NA_real_
    if (!"expected_away_final" %in% names(tp)) tp$expected_away_final <- NA_real_
    if (!"expected_total_final" %in% names(tp)) tp$expected_total_final <- NA_real_
    if (!"expected_margin_home" %in% names(tp)) tp$expected_margin_home <- NA_real_
    if (!"p10_home_final" %in% names(tp)) tp$p10_home_final <- NA_real_
    if (!"p90_home_final" %in% names(tp)) tp$p90_home_final <- NA_real_
    if (!"p10_away_final" %in% names(tp)) tp$p10_away_final <- NA_real_
    if (!"p90_away_final" %in% names(tp)) tp$p90_away_final <- NA_real_
    if (!"observed_combined_ppm" %in% names(tp)) tp$observed_combined_ppm <- NA_real_
    if (!"anchored_combined_ppm" %in% names(tp)) tp$anchored_combined_ppm <- NA_real_
    if (!"pace_factor_live" %in% names(tp)) tp$pace_factor_live <- NA_real_
    if (!"blowout_damp" %in% names(tp)) tp$blowout_damp <- NA_real_
    if (!"home_player_rows" %in% names(tp)) tp$home_player_rows <- NA_integer_
    if (!"away_player_rows" %in% names(tp)) tp$away_player_rows <- NA_integer_
    if (!"home_boxscore_match_rows" %in% names(tp)) tp$home_boxscore_match_rows <- NA_integer_
    if (!"away_boxscore_match_rows" %in% names(tp)) tp$away_boxscore_match_rows <- NA_integer_
    if (!"home_boxscore_match_rate" %in% names(tp)) tp$home_boxscore_match_rate <- NA_real_
    if (!"away_boxscore_match_rate" %in% names(tp)) tp$away_boxscore_match_rate <- NA_real_
    if (!"period" %in% names(tp)) tp$period <- NA_integer_
    if (!"seconds_remaining" %in% names(tp)) tp$seconds_remaining <- NA_real_
    tp %>%
      transmute(
        game_id = as.character(game$game_id %||% game_id %||% NA_character_),
        matchup = paste(away_team %||% "?", "@", home_team %||% "?"),
        home_score_current = suppressWarnings(as.numeric(home_score_current)),
        away_score_current = suppressWarnings(as.numeric(away_score_current)),
        expected_home_final = suppressWarnings(as.numeric(expected_home_final)),
        expected_away_final = suppressWarnings(as.numeric(expected_away_final)),
        expected_total_final = suppressWarnings(as.numeric(expected_total_final)),
        expected_margin_home = suppressWarnings(as.numeric(expected_margin_home)),
        p10_home_final = suppressWarnings(as.numeric(p10_home_final)),
        p90_home_final = suppressWarnings(as.numeric(p90_home_final)),
        p10_away_final = suppressWarnings(as.numeric(p10_away_final)),
        p90_away_final = suppressWarnings(as.numeric(p90_away_final)),
        observed_combined_ppm = suppressWarnings(as.numeric(observed_combined_ppm)),
        anchored_combined_ppm = suppressWarnings(as.numeric(anchored_combined_ppm)),
        pace_factor_live = suppressWarnings(as.numeric(pace_factor_live)),
        blowout_damp = suppressWarnings(as.numeric(blowout_damp)),
        home_player_rows = suppressWarnings(as.integer(home_player_rows)),
        away_player_rows = suppressWarnings(as.integer(away_player_rows)),
        home_boxscore_match_rows = suppressWarnings(as.integer(home_boxscore_match_rows)),
        away_boxscore_match_rows = suppressWarnings(as.integer(away_boxscore_match_rows)),
        home_boxscore_match_rate = suppressWarnings(as.numeric(home_boxscore_match_rate)),
        away_boxscore_match_rate = suppressWarnings(as.numeric(away_boxscore_match_rate)),
        period = suppressWarnings(as.integer(period)),
        seconds_remaining = suppressWarnings(as.numeric(seconds_remaining))
      )
  })
  if (nrow(rows) == 0) return(rows)
  rows %>% arrange(matchup)
}

.live_text_norm <- function(x) {
  tolower(trimws(as.character(x %||% "")))
}

.assess_live_odds_parity <- function(live_table, results, ref_time = Sys.time()) {
  lt <- as_tibble(live_table %||% tibble())
  enforce <- isTRUE(get0("LIVE_ODDS_PARITY_ENFORCE", ifnotfound = TRUE))
  max_age_min <- suppressWarnings(as.numeric(
    get0("LIVE_ODDS_PARITY_MAX_AGE_MIN", ifnotfound = get0("ODDS_STALENESS_TTL_MINUTES", ifnotfound = 15))
  ))
  min_boxscore_match_rate <- suppressWarnings(as.numeric(
    get0("LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE", ifnotfound = 0.75)
  ))
  if (!is.finite(max_age_min) || max_age_min <= 0) max_age_min <- 15
  if (!is.finite(min_boxscore_match_rate) || min_boxscore_match_rate < 0 || min_boxscore_match_rate > 1) {
    min_boxscore_match_rate <- 0.75
  }

  if (nrow(lt) == 0) {
    report <- tibble(
      domain = c("player_prop_live", "team_market_live"),
      rows_total = 0L,
      rows_fresh = 0L,
      rows_trusted = 0L,
      rows_kept = 0L,
      keep_rate = NA_real_,
      parity_pass = TRUE,
      rule = c(
        sprintf("fresh + DraftKings-aligned + live boxscore + boxscore-match>=%.2f", min_boxscore_match_rate),
        "fresh + ESPN/DraftKings-aligned"
      )
    )
    return(list(
      table = lt,
      report = report,
      blockers = character(),
      enforced = enforce,
      any_suppressed = FALSE,
      projected_only = FALSE
    ))
  }

  if (!"live_type" %in% names(lt)) lt$live_type <- "live_market"
  if (!"bookmaker" %in% names(lt)) lt$bookmaker <- NA_character_
  if (!"source" %in% names(lt)) lt$source <- NA_character_
  if (!"age_minutes" %in% names(lt)) lt$age_minutes <- NA_real_
  if (!"is_stale" %in% names(lt)) lt$is_stale <- FALSE
  if (!"game_id" %in% names(lt)) lt$game_id <- NA_character_

  game_meta <- map_dfr(results$results %||% list(), function(g) {
    gid <- as.character(g$game_id %||% NA_character_)
    if (is.na(gid) || !nzchar(gid)) return(tibble())
    tp <- as_tibble(g$live_team_projection %||% tibble())
    home_rate <- suppressWarnings(as.numeric(tp$home_boxscore_match_rate %||% NA_real_))
    away_rate <- suppressWarnings(as.numeric(tp$away_boxscore_match_rate %||% NA_real_))
    min_rate <- suppressWarnings(min(c(home_rate, away_rate), na.rm = TRUE))
    if (!is.finite(min_rate)) min_rate <- NA_real_
    tibble(
      game_id = gid,
      live_boxscore_available = isTRUE(g$live_boxscore_available),
      live_boxscore_match_rate = min_rate
    )
  }) %>% distinct(game_id, .keep_all = TRUE)

  lt <- lt %>%
    mutate(
      game_id = as.character(game_id),
      age_minutes = suppressWarnings(as.numeric(age_minutes)),
      is_stale = as.logical(is_stale),
      is_stale = ifelse(is.na(is_stale), TRUE, is_stale),
      .book_norm = .live_text_norm(bookmaker),
      .src_norm = .live_text_norm(source)
    ) %>%
    left_join(game_meta, by = "game_id") %>%
    mutate(
      live_boxscore_available = ifelse(is.na(live_boxscore_available), FALSE, as.logical(live_boxscore_available)),
      .fresh = !is_stale & is.finite(age_minutes) & age_minutes <= max_age_min,
      .prop_trusted = grepl("draft\\s*kings|draftkings", .book_norm, perl = TRUE) |
        grepl("draft\\s*kings|draftkings", .src_norm, perl = TRUE),
      .team_trusted = .prop_trusted |
        grepl("espn", .book_norm, perl = TRUE) |
        grepl("espn", .src_norm, perl = TRUE),
      .boxscore_match_rate = suppressWarnings(as.numeric(live_boxscore_match_rate)),
      .prop_cov_ok = ifelse(
        is.finite(.boxscore_match_rate),
        .boxscore_match_rate >= min_boxscore_match_rate,
        live_boxscore_available
      ),
      .is_prop = as.character(live_type) == "player_prop_live",
      .is_team = as.character(live_type) == "team_market_live"
    )

  keep_mask <- rep(TRUE, nrow(lt))
  if (isTRUE(enforce)) {
    keep_mask[lt$.is_prop] <- with(lt[lt$.is_prop, , drop = FALSE], .fresh & .prop_trusted & live_boxscore_available & .prop_cov_ok)
    keep_mask[lt$.is_team] <- with(lt[lt$.is_team, , drop = FALSE], .fresh & .team_trusted)
  }
  lt_kept <- lt[keep_mask %in% TRUE | is.na(keep_mask), , drop = FALSE]

  .mk_domain_row <- function(dom) {
    sub <- lt %>% filter(as.character(live_type) == dom)
    kept <- lt_kept %>% filter(as.character(live_type) == dom)
    if (dom == "player_prop_live") {
      trusted_n <- sum(sub$.prop_trusted, na.rm = TRUE)
      cov_ok_n <- sum(sub$.prop_cov_ok, na.rm = TRUE)
      pass <- (nrow(sub) == 0L) || (nrow(kept) > 0L)
      rule <- sprintf("fresh + DraftKings-aligned + live boxscore + boxscore-match>=%.2f", min_boxscore_match_rate)
    } else {
      trusted_n <- sum(sub$.team_trusted, na.rm = TRUE)
      cov_ok_n <- as.integer(NA)
      pass <- (nrow(sub) == 0L) || (nrow(kept) > 0L)
      rule <- "fresh + ESPN/DraftKings-aligned"
    }
    tibble(
      domain = dom,
      rows_total = as.integer(nrow(sub)),
      rows_fresh = as.integer(sum(sub$.fresh, na.rm = TRUE)),
      rows_trusted = as.integer(trusted_n),
      rows_boxscore_cov_ok = as.integer(cov_ok_n),
      rows_kept = as.integer(nrow(kept)),
      keep_rate = ifelse(nrow(sub) > 0, nrow(kept) / nrow(sub), NA_real_),
      parity_pass = isTRUE(pass),
      rule = rule
    )
  }
  report <- bind_rows(.mk_domain_row("player_prop_live"), .mk_domain_row("team_market_live"))

  blockers <- character()
  prop_row <- report %>% filter(domain == "player_prop_live")
  team_row <- report %>% filter(domain == "team_market_live")
  if (nrow(prop_row) > 0 && prop_row$rows_total[[1]] > 0 && !isTRUE(prop_row$parity_pass[[1]]) && isTRUE(enforce)) {
    blockers <- c(
      blockers,
      sprintf(
        "Player props: no fresh DraftKings-aligned live odds with synchronized live boxscore coverage >= %.2f.",
        min_boxscore_match_rate
      )
    )
  }
  if (nrow(team_row) > 0 && team_row$rows_total[[1]] > 0 && !isTRUE(team_row$parity_pass[[1]]) && isTRUE(enforce)) {
    blockers <- c(blockers, "Team markets: no fresh ESPN/DraftKings-aligned live odds.")
  }

  list(
    table = lt_kept %>% dplyr::select(-dplyr::starts_with(".")),
    report = report,
    blockers = blockers,
    enforced = enforce,
    any_suppressed = isTRUE(nrow(lt_kept) < nrow(lt)),
    projected_only = length(blockers) > 0
  )
}

.compute_model_version_hash <- function() {
  git_hash <- tryCatch({
    out <- suppressWarnings(system2("git", c("rev-parse", "--short", "HEAD"), stdout = TRUE, stderr = FALSE))
    if (length(out) > 0 && nzchar(out[[1]])) trimws(out[[1]]) else NA_character_
  }, error = function(e) NA_character_)
  if (!is.na(git_hash) && nzchar(git_hash)) return(git_hash)

  files <- c("NBAsimulation.R", "NBAmarket.R", "NBAmetrics.R", "config.R")
  content <- paste(unlist(lapply(files[file.exists(files)], function(f) paste(readLines(f, warn = FALSE), collapse = "\n"))), collapse = "\n")
  if (!nzchar(content)) return("unknown")
  if (requireNamespace("digest", quietly = TRUE)) {
    substr(digest::digest(content, algo = "sha1"), 1, 10)
  } else {
    sprintf("mtime_%s", format(Sys.time(), "%Y%m%d%H%M%S"))
  }
}

.freshness_summary <- function(df, col = "last_update_utc", ref_time = Sys.time(), pipeline_latency_col = "pipeline_latency_min") {
  if (is.null(df) || nrow(df) == 0 || !col %in% names(df)) {
    return(list(
      min = NA_real_, median = NA_real_, max = NA_real_, n = 0L,
      rows_total = 0L, stale_rows = 0L, timestamp_missing_rows = 0L,
      mean_feed_age_min = NA_real_, median_feed_age_min = NA_real_, p90_feed_age_min = NA_real_,
      mean_pipeline_latency_min = NA_real_, median_pipeline_latency_min = NA_real_, p90_pipeline_latency_min = NA_real_
    ))
  }
  ts <- .parse_utc_timestamp(df[[col]])
  stale <- if ("is_stale" %in% names(df)) as.logical(df$is_stale) else rep(NA, length(ts))
  stale[is.na(stale)] <- FALSE
  ts_missing <- if ("timestamp_missing" %in% names(df)) as.logical(df$timestamp_missing) else rep(FALSE, length(ts))
  ts_missing[is.na(ts_missing)] <- FALSE
  ts_missing <- ts_missing | is.na(ts)
  stale <- stale | is.na(ts)
  age_raw <- suppressWarnings(as.numeric(difftime(ref_time, ts, units = "mins")))
  age_valid <- age_raw[!ts_missing & is.finite(age_raw)]
  pipe_vals <- if (pipeline_latency_col %in% names(df)) suppressWarnings(as.numeric(df[[pipeline_latency_col]])) else rep(NA_real_, nrow(df))
  pipe_vals <- pipe_vals[is.finite(pipe_vals)]
  .q90 <- function(x) if (length(x) == 0) NA_real_ else suppressWarnings(as.numeric(stats::quantile(x, probs = 0.9, names = FALSE, na.rm = TRUE, type = 7)))
  pipe_mean <- if (length(pipe_vals) == 0) NA_real_ else mean(pipe_vals, na.rm = TRUE)
  pipe_median <- if (length(pipe_vals) == 0) NA_real_ else median(pipe_vals, na.rm = TRUE)
  pipe_p90 <- .q90(pipe_vals)
  if (length(age_valid) == 0) {
    return(list(
      min = NA_real_, median = NA_real_, max = NA_real_, n = 0L,
      rows_total = as.integer(nrow(df)),
      stale_rows = as.integer(sum(stale, na.rm = TRUE)),
      timestamp_missing_rows = as.integer(sum(ts_missing, na.rm = TRUE)),
      mean_feed_age_min = NA_real_, median_feed_age_min = NA_real_, p90_feed_age_min = NA_real_,
      mean_pipeline_latency_min = pipe_mean, median_pipeline_latency_min = pipe_median, p90_pipeline_latency_min = pipe_p90
    ))
  }
  list(
    min = min(age_valid), median = median(age_valid), max = max(age_valid), n = length(age_valid),
    rows_total = as.integer(nrow(df)),
    stale_rows = as.integer(sum(stale, na.rm = TRUE)),
    timestamp_missing_rows = as.integer(sum(ts_missing, na.rm = TRUE)),
    mean_feed_age_min = mean(age_valid), median_feed_age_min = median(age_valid), p90_feed_age_min = .q90(age_valid),
    mean_pipeline_latency_min = pipe_mean, median_pipeline_latency_min = pipe_median, p90_pipeline_latency_min = pipe_p90
  )
}

validate_outputs <- function(props_df,
                             teams_df,
                             live_df = tibble(),
                             debug_path = file.path("output", "debug_last.rds"),
                             hard_fail = TRUE) {
  props_df <- props_df %||% tibble()
  teams_df <- teams_df %||% tibble()
  live_df <- live_df %||% tibble()

  issues <- character(0)
  checks <- list()

  add_check <- function(name, ok, detail) {
    checks[[length(checks) + 1]] <<- tibble(check = name, status = if (ok) "PASS" else "FAIL", detail = detail)
    if (!ok) issues <<- c(issues, sprintf("%s: %s", name, detail))
  }

  check_probs <- function(df, label) {
    if (nrow(df) == 0) {
      add_check(paste0(label, "_prob_range"), TRUE, "no rows")
      return(invisible(NULL))
    }
    prob_cols <- names(df)[grepl("prob", names(df), ignore.case = TRUE)]
    if (length(prob_cols) == 0) {
      add_check(paste0(label, "_prob_range"), TRUE, "no probability columns")
      return(invisible(NULL))
    }
    invalid <- 0L
    for (nm in prob_cols) {
      v <- suppressWarnings(as.numeric(df[[nm]]))
      invalid <- invalid + sum(!is.na(v) & (v < 0 | v > 1), na.rm = TRUE)
    }
    add_check(paste0(label, "_prob_range"), invalid == 0, sprintf("invalid_probability_cells=%d", invalid))
  }

  check_odds <- function(df, label) {
    if (nrow(df) == 0) {
      add_check(paste0(label, "_odds_valid"), TRUE, "no rows")
      return(invisible(NULL))
    }
    odds_cols <- names(df)[grepl("(^odds$|odds_|_odds$)", names(df), ignore.case = TRUE)]
    if (length(odds_cols) == 0) {
      add_check(paste0(label, "_odds_valid"), TRUE, "no odds columns")
      return(invisible(NULL))
    }
    bad <- 0L
    for (nm in odds_cols) {
      v <- suppressWarnings(as.numeric(df[[nm]]))
      bad <- bad + sum(!is.na(v) & (!is.finite(v) | v == 0), na.rm = TRUE)
    }
    add_check(paste0(label, "_odds_valid"), bad == 0, sprintf("invalid_odds_cells=%d", bad))
  }

  check_ev <- function(df, label) {
    if (nrow(df) == 0) {
      add_check(paste0(label, "_ev_finite"), TRUE, "no rows")
      return(invisible(NULL))
    }
    ev_cols <- intersect(c("ev", "ev_over", "ev_under", "edge"), names(df))
    bad <- 0L
    for (nm in ev_cols) {
      v <- suppressWarnings(as.numeric(df[[nm]]))
      bad <- bad + sum(!is.na(v) & !is.finite(v), na.rm = TRUE)
    }
    add_check(paste0(label, "_ev_finite"), bad == 0, sprintf("non_finite_ev_cells=%d", bad))
  }

  check_na_ev_given_inputs <- function(df, prob_col, odds_col, ev_col, label) {
    if (nrow(df) == 0 || !all(c(prob_col, odds_col, ev_col) %in% names(df))) {
      add_check(label, TRUE, "columns unavailable")
      return(invisible(NULL))
    }
    p <- suppressWarnings(as.numeric(df[[prob_col]]))
    o <- suppressWarnings(as.numeric(df[[odds_col]]))
    e <- suppressWarnings(as.numeric(df[[ev_col]]))
    bad <- sum(!is.na(p) & !is.na(o) & is.na(e), na.rm = TRUE)
    add_check(label, bad == 0, sprintf("na_ev_with_valid_inputs=%d", bad))
  }

  check_duplicates <- function(df, keys, label) {
    keys <- intersect(keys, names(df))
    if (nrow(df) == 0 || length(keys) == 0) {
      add_check(label, TRUE, "no rows or keys")
      return(invisible(NULL))
    }
    dup_n <- sum(duplicated(df[, keys, drop = FALSE]))
    add_check(label, dup_n == 0, sprintf("duplicated_rows=%d", dup_n))
  }

  check_no_unk <- function(df, label) {
    if (nrow(df) == 0) {
      add_check(label, TRUE, "no rows")
      return(invisible(NULL))
    }
    char_cols <- names(df)[vapply(df, is.character, logical(1))]
    if (length(char_cols) == 0) {
      add_check(label, TRUE, "no character columns")
      return(invisible(NULL))
    }
    vals <- unlist(df[char_cols], use.names = FALSE)
    unk_n <- sum(toupper(trimws(vals)) == "UNK", na.rm = TRUE)
    add_check(label, unk_n == 0, sprintf("unk_tokens=%d", unk_n))
  }

  check_probs(props_df, "player_props")
  check_probs(teams_df, "team_markets")
  check_probs(live_df, "live")

  check_odds(props_df, "player_props")
  check_odds(teams_df, "team_markets")
  check_odds(live_df, "live")

  check_ev(props_df, "player_props")
  check_ev(teams_df, "team_markets")
  check_ev(live_df, "live")

  check_na_ev_given_inputs(props_df, "blended_prob_over", "odds_over", "ev_over", "player_props_ev_over_complete")
  check_na_ev_given_inputs(props_df, "blended_prob_under", "odds_under", "ev_under", "player_props_ev_under_complete")
  check_na_ev_given_inputs(teams_df, "blended_prob", "odds", "ev", "team_markets_ev_complete")

  check_duplicates(props_df, c("game_id", "player_id", "stat_type", "line", "bookmaker"), "player_props_unique_key")
  check_duplicates(teams_df, c("game_id", "market_type", "side", "line", "bookmaker"), "team_markets_unique_key")
  check_duplicates(live_df, c("game_id", "live_type", "player_id", "market_type", "side", "line"), "live_unique_key")

  check_no_unk(props_df, "player_props_no_unk")
  check_no_unk(teams_df, "team_markets_no_unk")
  check_no_unk(live_df, "live_no_unk")

  checks_df <- bind_rows(checks)
  ok <- length(issues) == 0

  if (!ok) {
    dir.create(dirname(debug_path), recursive = TRUE, showWarnings = FALSE)
    saveRDS(
      list(
        timestamp_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
        issues = issues,
        checks = checks_df,
        props_df = props_df,
        teams_df = teams_df,
        live_df = live_df
      ),
      debug_path
    )
    if (isTRUE(hard_fail)) {
      stop(sprintf("validate_outputs failed (%d issue(s)). Debug snapshot: %s", length(issues), debug_path))
    }
  }

  list(ok = ok, issues = issues, checks = checks_df)
}

## Human-readable column display names
.col_display_names <- c(
  player_name = "Player", team = "Team", opponent = "Opponent",
  stat_type = "Stat", line = "Line",
  odds_over = "Over Odds", odds_under = "Under Odds",
  prob_over = "Raw P(Over)", prob_over_cal = "Cal P(Over)",
  market_prob_over = "Market P(Over)",
  blended_prob_over = "Blended P(Over)", prob_over_recal = "Recal P(Over)", ev_over = "EV Over",
  stake_units_over = "Stake (U)", stake_usd_over = "Stake ($)",
  raw_implied_prob_over = "Raw Implied P(Over)",
  no_vig_prob_over = "No-Vig P(Over)",
  final_market_prob_over = "Final Market P(Over)",
  prob_under = "Raw P(Under)",
  market_prob_under = "Market P(Under)",
  blended_prob_under = "Blended P(Under)", prob_under_recal = "Recal P(Under)", ev_under = "EV Under",
  raw_implied_prob_under = "Raw Implied P(Under)",
  no_vig_prob_under = "No-Vig P(Under)",
  final_market_prob_under = "Final Market P(Under)",
  stake_units_under = "Stake U (Under)",
  stake_usd_under = "Stake $ (Under)",
  bookmaker = "Book", is_stale = "Stale?", matchup = "Matchup",
  home_team = "Home", away_team = "Away",
  market_type = "Market", side = "Side", odds = "Odds",
  market_key = "Market Key",
  market_prob = "Mkt Prob", model_prob = "Model Prob",
  blended_prob = "Blended", ev = "EV", edge = "Edge",
  raw_model_prob = "Raw Model Prob",
  raw_edge = "Raw Edge",
  clamped_edge = "Clamped Edge",
  rank_score = "Rank Score",
  rank_reason = "Rank Reason",
  display_edge_pct = "Edge %",
  display_ev_pct = "EV %",
  vig_unknown = "Vig Unknown?",
  raw_implied_prob = "Raw Implied P",
  no_vig_prob = "No-Vig P",
  final_market_prob = "Final Market P",
  stake_units = "Stake (U)", stake_usd = "Stake ($)",
  recommendation_type = "Type", selection = "Selection",
  rationale = "Rationale", scope = "Scope",
  last_update_utc = "Updated (UTC)",
  live_type = "Live Type", current_value = "Current",
  home_score_current = "Home Score (Live)",
  away_score_current = "Away Score (Live)",
  observed_combined_ppm = "Observed Pace (PPM)",
  anchored_combined_ppm = "Anchored Pace (PPM)",
  pace_factor_live = "Live Pace Factor",
  blowout_damp = "Blowout Damp",
  home_player_rows = "Home Players",
  away_player_rows = "Away Players",
  home_boxscore_match_rows = "Home Boxscore Rows",
  away_boxscore_match_rows = "Away Boxscore Rows",
  home_boxscore_match_rate = "Home Boxscore Match Rate",
  away_boxscore_match_rate = "Away Boxscore Match Rate",
  score_state = "Live Score",
  clock_state = "Live Clock",
  live_state_updated_utc = "State Updated (UTC)",
  period = "Period", seconds_remaining = "Sec Left",
  warning_implausible_edge = "Edge Warning",
  warning_stale_price = "Stale Warning",
  warning_low_liquidity = "Liquidity Warning",
  warning_injury_uncertainty = "Injury Warning",
  timestamp_missing = "Timestamp Missing",
  age_minutes = "Feed Age (Min)",
  pipeline_latency_min = "Pipeline Latency (Min)",
  n_games = "Games", projected_minutes = "Proj Min",
  game_status = "Status", status_source = "Status Src",
  status_updated_utc = "Status Updated",
  model_prob_over_final = "Model P(Over)",
  model_prob_under_final = "Model P(Under)",
  row_id = "Row ID",
  injury_status = "Injury",
  ece = "ECE", mce = "MCE",
  directional_accuracy = "Dir Acc",
  cal_slope = "Cal Slope", cal_intercept = "Cal Intercept",
  sharp_reliability = "Sharp Reliability", sharp_resolution = "Sharp Resolution",
  model = "Model", logloss = "LogLoss", brier = "Brier",
  cal_r2 = "Cal R\u00B2",
  model_a = "Model A", model_b = "Model B",
  logloss_diff = "LogLoss Diff", brier_diff = "Brier Diff",
  logloss_p = "LogLoss p-val", brier_p = "Brier p-val",
  a_better_logloss = "A Better (LL)", a_better_brier = "A Better (Brier)",
  precision = "Precision", n_selected = "N Selected",
  profit_rows_covered = "Profit Rows Covered",
  stake_coverage_pct = "Stake Coverage",
  total_units_wagered = "Total Units Wagered",
  profit_units = "Profit (U)",
  roi_units = "ROI (U)",
  "profit_$" = "Profit $",
  "cumulative_profit_$" = "Cumulative Profit $",
  cumulative_roi = "Cumulative ROI",
  cumulative_units_wagered = "Cumulative Units Wagered",
  cumulative_profit_units = "Cumulative Profit (U)",
  dollars_per_unit = "Dollars Per Unit",
  profit_side_assumption = "Profit Side Assumption",
  team_model_prob_preblend = "Team Model Prob (Pre-Blend, Diagnostic)",
  resolved_rows = "Resolved Rows",
  window_days = "Window (Days)",
  window_start = "Window Start",
  window_end = "Window End",
  pos_ev_over_n = "Positive EV Over (N)",
  pos_ev_under_n = "Positive EV Under (N)",
  pos_ev_over_coverage = "EV Over Coverage (N)",
  pos_ev_under_coverage = "EV Under Coverage (N)",
  realized_over_rows = "Realized Over Rows",
  realized_under_rows = "Realized Under Rows",
  over_stake_units = "Over Stake (U)",
  under_stake_units = "Under Stake (U)",
  over_profit_units = "Over Profit (U)",
  under_profit_units = "Under Profit (U)",
  over_roi_units = "Over ROI (U)",
  under_roi_units = "Under ROI (U)",
  chosen_side = "Chosen Side",
  mean_prob = "Mean Prob",
  hit_rate = "Hit Rate",
  status = "Status",
  severity = "Severity",
  share = "Share",
  rows_boxscore_cov_ok = "Rows Boxscore Cov OK",
  distinct_games = "Distinct Games",
  coverage_p10_p90 = "Coverage P10-P90",
  brier_over = "Brier Over",
  logloss_over = "LogLoss Over",
  low_accuracy_flag = "Low Accuracy Flag",
  min_age_min = "Min Age (Min)",
  median_age_min = "Median Age (Min)",
  max_age_min = "Max Age (Min)",
  mean_feed_age_min = "Mean Feed Age (Min)",
  median_feed_age_min = "Median Feed Age (Min)",
  p90_feed_age_min = "P90 Feed Age (Min)",
  mean_pipeline_latency_min = "Mean Pipeline Latency (Min)",
  median_pipeline_latency_min = "Median Pipeline Latency (Min)",
  p90_pipeline_latency_min = "P90 Pipeline Latency (Min)",
  rows_with_timestamp = "Rows With Timestamp",
  rows_total = "Rows Total",
  stale_rows = "Stale Rows",
  timestamp_missing_rows = "Timestamp Missing Rows",
  df_model = "DF Model",
  df_resid = "DF Resid",
  f_stat = "F Stat",
  p_value = "P Value",
  significant_05 = "Significant 0.05",
  group_a = "Group A",
  group_b = "Group B",
  mean_a = "Mean A",
  mean_b = "Mean B",
  diff_a_minus_b = "Diff A-B",
  t_stat = "T Stat",
  edge_mean = "Avg Edge", roi = "ROI", decile = "Decile"
)

.render_df_table_html <- function(df, table_id, title = NULL) {
  if (is.null(df) || nrow(df) == 0) {
    return(sprintf("<div class=\"empty-state\">No rows available for %s.</div>", .escape_html(title %||% "this section")))
  }
  df <- .flatten_list_columns(df)
  cols <- names(df)
  ## Analytical columns: calibration, diagnostics, internals — hidden in Simple view
  .analytical_col_patterns <- c(
    "prob_over$", "prob_over_cal$", "blended_prob", "raw_model_prob",
    "market_prob", "no_vig_prob", "cal_slope", "cal_intercept",
    "calibration", "brier", "logloss", "ece$", "auc$",
    "theta", "mu_raw", "sd_raw", "n_games", "minutes_model",
    "shrinkage", "form_factor", "recency_weight", "opponent_adj",
    "is_stale", "stale", "source$", "bookmaker$",
    "line_timestamp", "last_update", "commence_time",
    "snapshot_file", "projection_domain"
  )
  .is_analytical_col <- function(nm) {
    any(vapply(.analytical_col_patterns, function(pat) grepl(pat, nm, ignore.case = TRUE), logical(1)))
  }
  if (is.null(cols)) cols <- rep("", ncol(df))
  cols <- as.character(cols)
  bad_cols <- is.na(cols) | !nzchar(trimws(cols)) | toupper(trimws(cols)) %in% c("NA", "NULL")
  if (any(bad_cols)) {
    cols[bad_cols] <- paste0("column_", seq_len(sum(bad_cols)))
  }
  cols <- make.unique(cols, sep = "_")
  names(df) <- cols

  types <- ifelse(vapply(df, is.numeric, logical(1)), "num", "str")

  .to_num_vec <- function(nm) {
    if (!nm %in% names(df)) return(rep(NA_real_, nrow(df)))
    suppressWarnings(as.numeric(df[[nm]]))
  }
  .to_chr_vec <- function(nm) {
    if (!nm %in% names(df)) return(rep("", nrow(df)))
    as.character(df[[nm]] %||% "")
  }
  .is_trueish <- function(v) {
    vv <- tolower(trimws(as.character(v %||% "")))
    vv %in% c("true", "t", "1", "yes", "y", "on")
  }

  ev <- .to_num_vec("ev")
  ev_over <- .to_num_vec("ev_over")
  ev_under <- .to_num_vec("ev_under")
  edge <- .to_num_vec("edge")
  stale <- .is_trueish(.to_chr_vec("is_stale")) | .is_trueish(.to_chr_vec("stale"))
  live_row <- nzchar(trimws(.to_chr_vec("live_type"))) | tolower(trimws(.to_chr_vec("scope"))) == "live"
  warning_cols <- names(df)[grepl("^warning_|_warning$|warning_", names(df), ignore.case = TRUE)]
  warn <- rep(FALSE, nrow(df))
  if (length(warning_cols) > 0) {
    for (nm in warning_cols) {
      vv <- tolower(trimws(as.character(df[[nm]] %||% "")))
      warn <- warn | (vv %in% c("yes", "true", "t", "1", "warn", "warning"))
    }
  }
  pos_ev <- (is.finite(ev) & ev > 0) |
    (is.finite(ev_over) & ev_over > 0) |
    (is.finite(ev_under) & ev_under > 0)
  high_signal <- is.finite(edge) & abs(edge) >= 0.08

  row_class <- vapply(seq_len(nrow(df)), function(i) {
    cls <- character(0)
    if (isTRUE(pos_ev[[i]])) cls <- c(cls, "ev-pos")
    if (isTRUE(stale[[i]])) cls <- c(cls, "row-stale")
    if (isTRUE(live_row[[i]])) cls <- c(cls, "row-live")
    if (isTRUE(warn[[i]])) cls <- c(cls, "row-warning")
    if (isTRUE(high_signal[[i]])) cls <- c(cls, "row-signal")
    paste(cls, collapse = " ")
  }, character(1))

  col_analytical <- vapply(cols, .is_analytical_col, logical(1))

  thead <- paste0(
    "<thead><tr>",
    paste0(
      vapply(seq_along(cols), function(i) {
        display <- .display_name_for_col(cols[[i]])
        cls <- if (isTRUE(col_analytical[[i]])) " class=\"col-analytical\"" else ""
        sprintf(
          "<th%s data-type=\"%s\" onclick=\"sortTableByColumn('%s', %d)\">%s</th>",
          cls,
          types[[i]],
          table_id,
          i - 1,
          .escape_html(display)
        )
      }, character(1)),
      collapse = ""
    ),
    "</tr></thead>"
  )

  body_rows <- vapply(seq_len(nrow(df)), function(r) {
    cells <- vapply(seq_along(cols), function(i) {
      v <- df[[i]][r]
      td_cls <- if (isTRUE(col_analytical[[i]])) " class=\"col-analytical\"" else ""
      if (is.numeric(df[[i]])) {
        raw <- ifelse(is.na(v), "NA", as.character(v))
        if (.is_american_odds_col(cols[[i]])) {
          display <- ifelse(is.na(v), "&#8212;", .format_american_odds_display(v))
          display_escaped <- ifelse(is.na(v), display, .escape_html(display))
        } else if (.is_p_value_col(cols[[i]])) {
          display <- ifelse(is.na(v), "&#8212;", .format_p_value_display(v))
          display_escaped <- ifelse(is.na(v), display, .escape_html(display))
        } else {
          display <- ifelse(is.na(v), "&#8212;", format(round(as.numeric(v), 6), nsmall = 0, trim = TRUE, scientific = FALSE))
          display_escaped <- ifelse(is.na(v), display, .escape_html(display))
        }
        sprintf("<td%s data-sort=\"%s\">%s</td>", td_cls, .escape_html(raw), display_escaped)
      } else {
        raw <- as.character(v %||% "")
        if (is.na(raw)) raw <- ""
        raw <- .sanitize_display_text(raw)
        sprintf("<td%s data-sort=\"%s\">%s</td>", td_cls, .escape_html(raw), .truncate_with_tooltip(raw))
      }
    }, character(1))
    cls <- trimws(as.character(row_class[[r]] %||% ""))
    tr_attr <- if (nzchar(cls)) sprintf(" class=\"%s\"", .escape_html(cls)) else ""
    paste0("<tr", tr_attr, ">", paste0(cells, collapse = ""), "</tr>")
  }, character(1))

  paste0(
    if (!is.null(title)) sprintf("<div class=\"table-title\">%s</div>", .escape_html(title)) else "",
    sprintf("<div class=\"table-wrap\"><table id=\"%s\" class=\"data-table\">%s<tbody>%s</tbody></table></div>", table_id, thead, paste0(body_rows, collapse = ""))
  )
}

.recommendation_pct_string <- function(x, digits = 1L) {
  vals <- suppressWarnings(as.numeric(x))
  out <- rep(NA_character_, length(vals))
  ok <- is.finite(vals)
  out[ok] <- sprintf(paste0("%.", as.integer(digits), "f%%"), 100 * vals[ok])
  out
}

.recommendation_warn_count <- function(df) {
  warning_cols <- intersect(
    c(
      "warning_implausible_edge",
      "warning_stale_price",
      "warning_low_liquidity",
      "warning_injury_uncertainty",
      "timestamp_missing"
    ),
    names(df)
  )
  if (length(warning_cols) == 0L) return(rep(0L, nrow(df)))
  cnt <- rep(0L, nrow(df))
  for (nm in warning_cols) {
    vv <- tolower(trimws(as.character(df[[nm]] %||% "")))
    cnt <- cnt + as.integer(vv %in% c("yes", "true", "t", "1", "warning", "warn"))
  }
  cnt
}

.enrich_recommendation_rows <- function(df, ref_time = Sys.time()) {
  out <- as_tibble(df %||% tibble())
  if (nrow(out) == 0L) {
    if (!"raw_edge" %in% names(out)) out$raw_edge <- numeric()
    if (!"clamped_edge" %in% names(out)) out$clamped_edge <- numeric()
    if (!"rank_score" %in% names(out)) out$rank_score <- numeric()
    if (!"rank_reason" %in% names(out)) out$rank_reason <- character()
    if (!"display_edge_pct" %in% names(out)) out$display_edge_pct <- character()
    if (!"display_ev_pct" %in% names(out)) out$display_ev_pct <- character()
    if (!"age_minutes" %in% names(out)) out$age_minutes <- numeric()
    return(out)
  }

  chr_cols <- c(
    "game_id", "market_key", "market_type", "recommendation_type",
    "selection", "side", "bookmaker", "last_update_utc", "scope",
    "stat_type", "matchup", "player_name", "team", "home_team", "away_team"
  )
  num_cols <- c(
    "line", "odds", "market_prob", "raw_model_prob", "model_prob", "ev", "edge",
    "stake_units", "stake_usd"
  )
  for (nm in intersect(chr_cols, names(out))) out[[nm]] <- as.character(out[[nm]])
  for (nm in intersect(num_cols, names(out))) out[[nm]] <- suppressWarnings(as.numeric(out[[nm]]))

  if (!"raw_model_prob" %in% names(out)) out$raw_model_prob <- out$model_prob %||% NA_real_
  if (!"player_name" %in% names(out)) out$player_name <- NA_character_
  if (!"team" %in% names(out)) out$team <- NA_character_
  if (!"matchup" %in% names(out)) out$matchup <- NA_character_
  if (!"timestamp_missing" %in% names(out)) out$timestamp_missing <- FALSE
  if (!"warning_implausible_edge" %in% names(out)) out$warning_implausible_edge <- "no"
  if (!"warning_stale_price" %in% names(out)) out$warning_stale_price <- "no"
  if (!"warning_low_liquidity" %in% names(out)) out$warning_low_liquidity <- "no"
  if (!"warning_injury_uncertainty" %in% names(out)) out$warning_injury_uncertainty <- "no"

  ts <- .parse_utc_timestamp(out$last_update_utc)
  age_minutes <- suppressWarnings(as.numeric(difftime(ref_time, ts, units = "mins")))
  age_minutes[!is.finite(age_minutes)] <- NA_real_
  freshness_bonus <- ifelse(is.finite(age_minutes), pmax(0, 1 - pmin(age_minutes, 60) / 60), 0)
  stale_flag <- as.logical(out$is_stale %||% FALSE)
  stale_flag[is.na(stale_flag)] <- FALSE
  out$timestamp_missing <- as.logical(out$timestamp_missing | is.na(ts))
  warn_count <- .recommendation_warn_count(out)
  stake_signal <- pmin(pmax(suppressWarnings(as.numeric(out$stake_units %||% 0)), 0), 0.03) / 0.03

  out <- out %>%
    mutate(
      raw_model_prob = suppressWarnings(as.numeric(dplyr::coalesce(raw_model_prob, model_prob))),
      model_prob = suppressWarnings(as.numeric(model_prob)),
      market_prob = suppressWarnings(as.numeric(market_prob)),
      raw_edge = ifelse(!is.na(raw_model_prob) & !is.na(market_prob), raw_model_prob - market_prob, suppressWarnings(as.numeric(edge))),
      clamped_edge = ifelse(!is.na(model_prob) & !is.na(market_prob), model_prob - market_prob, suppressWarnings(as.numeric(edge))),
      edge = suppressWarnings(as.numeric(dplyr::coalesce(clamped_edge, edge))),
      age_minutes = age_minutes,
      freshness_bonus = freshness_bonus,
      stale_flag = stale_flag,
      display_edge_pct = .recommendation_pct_string(clamped_edge),
      display_ev_pct = .recommendation_pct_string(ev),
      .warn_count = warn_count,
      .stake_signal = stake_signal,
      rank_score = round(
        100 * suppressWarnings(as.numeric(raw_edge %||% 0)) +
          60 * suppressWarnings(as.numeric(clamped_edge %||% 0)) +
          40 * suppressWarnings(as.numeric(ev %||% 0)) +
          8 * freshness_bonus +
          6 * .stake_signal -
          5 * .warn_count -
          ifelse(stale_flag, 8, 0),
        4
      ),
      rank_reason = sprintf(
        "raw_edge=%s clamped=%s ev=%s fresh=%s stake=%s warnings=%d",
        ifelse(is.finite(raw_edge), sprintf("%.3f", raw_edge), "NA"),
        ifelse(is.finite(clamped_edge), sprintf("%.3f", clamped_edge), "NA"),
        ifelse(is.finite(ev), sprintf("%.3f", ev), "NA"),
        ifelse(is.finite(age_minutes), sprintf("%.0fm", pmax(age_minutes, 0)), "missing"),
        ifelse(is.finite(stake_units), sprintf("%.3f", stake_units), "NA"),
        .warn_count
      )
    ) %>%
    dplyr::select(-freshness_bonus, -stale_flag, -.warn_count, -.stake_signal)

  out
}

.build_recommendation_portfolio <- function(recs, top_n = 12L) {
  tbl <- as_tibble(recs %||% tibble())
  top_n <- suppressWarnings(as.integer(top_n))
  if (is.na(top_n) || top_n < 1L) top_n <- 12L
  if (nrow(tbl) == 0L) {
    return(list(rows = tibble(), note = "", summary = list(candidate_rows = 0L)))
  }
  if (!"rank_score" %in% names(tbl)) tbl$rank_score <- suppressWarnings(as.numeric(tbl$ev %||% NA_real_))
  if (!"raw_edge" %in% names(tbl)) tbl$raw_edge <- suppressWarnings(as.numeric(tbl$edge %||% NA_real_))
  if (!"ev" %in% names(tbl)) tbl$ev <- NA_real_
  if (!"stake_units" %in% names(tbl)) tbl$stake_units <- NA_real_
  if (!"age_minutes" %in% names(tbl)) tbl$age_minutes <- NA_real_
  if (!"selection" %in% names(tbl)) tbl$selection <- NA_character_
  if (!"market_type" %in% names(tbl)) tbl$market_type <- NA_character_
  if (!"game_id" %in% names(tbl)) tbl$game_id <- NA_character_

  work <- tbl %>%
    mutate(
      game_id = as.character(game_id %||% NA_character_),
      market_type = tolower(trimws(as.character(market_type %||% NA_character_))),
      player_name = as.character(player_name %||% NA_character_),
      stat_type = tolower(trimws(as.character(stat_type %||% NA_character_))),
      side = tolower(trimws(as.character(side %||% NA_character_))),
      .player_key = tolower(trimws(as.character(player_name %||% NA_character_))),
      .stat_key = ifelse(is.na(stat_type) | !nzchar(stat_type), NA_character_, stat_type),
      .side_key = ifelse(is.na(side) | !nzchar(side), NA_character_, side)
    ) %>%
    arrange(desc(rank_score), desc(raw_edge), desc(ev), desc(stake_units), age_minutes, selection)

  pool_stat_n <- dplyr::n_distinct(work$.stat_key[!is.na(work$.stat_key) & nzchar(work$.stat_key)])
  pool_side_n <- dplyr::n_distinct(work$.side_key[!is.na(work$.side_key) & nzchar(work$.side_key)])
  max_side_n <- max(1L, floor(top_n * 0.70))

  selected_idx <- integer(0)
  player_counts <- integer(0)
  side_counts <- integer(0)
  sgp_game_counts <- integer(0)
  names(player_counts) <- character(0)
  names(side_counts) <- character(0)
  names(sgp_game_counts) <- character(0)

  for (i in seq_len(nrow(work))) {
    row <- work[i, , drop = FALSE]
    pkey <- row$.player_key[[1]]
    skey <- row$.side_key[[1]]
    gkey <- as.character(row$game_id[[1]] %||% NA_character_)
    is_sgp <- identical(as.character(row$market_type[[1]] %||% ""), "same_game_parlay")

    player_n <- if (!is.na(pkey) && nzchar(pkey) && pkey %in% names(player_counts)) player_counts[[pkey]] else 0L
    side_n <- if (!is.na(skey) && nzchar(skey) && skey %in% names(side_counts)) side_counts[[skey]] else 0L
    sgp_game_n <- if (!is.na(gkey) && nzchar(gkey) && gkey %in% names(sgp_game_counts)) sgp_game_counts[[gkey]] else 0L

    if (!is.na(pkey) && nzchar(pkey) && player_n >= 2L) next
    if (pool_side_n >= 2L && !is.na(skey) && nzchar(skey) && side_n >= max_side_n) next
    if (is_sgp && !is.na(gkey) && nzchar(gkey) && sgp_game_n >= 1L) next

    selected_idx <- c(selected_idx, i)
    if (!is.na(pkey) && nzchar(pkey)) player_counts[[pkey]] <- player_n + 1L
    if (!is.na(skey) && nzchar(skey)) side_counts[[skey]] <- side_n + 1L
    if (is_sgp && !is.na(gkey) && nzchar(gkey)) sgp_game_counts[[gkey]] <- sgp_game_n + 1L
    if (length(selected_idx) >= top_n) break
  }

  selected <- work[selected_idx, , drop = FALSE]

  stat_ok <- TRUE
  if (pool_stat_n >= 2L) {
    stat_ok <- dplyr::n_distinct(selected$.stat_key[!is.na(selected$.stat_key) & nzchar(selected$.stat_key)]) >= 2L
    if (!stat_ok && nrow(selected) > 0L) {
      alt <- work[-selected_idx, , drop = FALSE] %>%
        filter(!is.na(.stat_key), nzchar(.stat_key), !.stat_key %in% selected$.stat_key)
      if (nrow(alt) > 0L) {
        drop_idx <- selected %>%
          mutate(.dup_stat = duplicated(.stat_key) | duplicated(.stat_key, fromLast = TRUE)) %>%
          filter(.dup_stat | is.na(.stat_key)) %>%
          arrange(rank_score, raw_edge, ev) %>%
          slice_head(n = 1L) %>%
          pull(selection)
        add_row <- alt %>% slice_head(n = 1L)
        if (length(drop_idx) == 1L && nrow(add_row) == 1L) {
          selected <- selected %>%
            filter(selection != drop_idx) %>%
            bind_rows(add_row) %>%
            arrange(desc(rank_score), desc(raw_edge), desc(ev), desc(stake_units), age_minutes, selection)
          stat_ok <- dplyr::n_distinct(selected$.stat_key[!is.na(selected$.stat_key) & nzchar(selected$.stat_key)]) >= 2L
        }
      }
    }
  }

  note_bits <- character(0)
  if (pool_stat_n >= 2L && !stat_ok) {
    note_bits <- c(note_bits, "candidate pool lacks diversity across stats")
  }
  if (pool_side_n >= 2L && nrow(selected) < min(top_n, nrow(work))) {
    note_bits <- c(note_bits, "candidate pool lacks enough opposite-side coverage")
  }
  if (nrow(selected) < min(top_n, nrow(work))) {
    note_bits <- unique(c(note_bits, "candidate pool lacks diversity to fill the curated portfolio without relaxing constraints"))
  }

  list(
    rows = selected %>%
      dplyr::select(-dplyr::any_of(c(".player_key", ".stat_key", ".side_key"))),
    note = paste(unique(note_bits), collapse = "; "),
    summary = list(
      candidate_rows = as.integer(nrow(work)),
      selected_rows = as.integer(nrow(selected)),
      pool_stat_n = as.integer(pool_stat_n),
      pool_side_n = as.integer(pool_side_n),
      max_per_player = 2L,
      max_side_share = 0.70
    )
  )
}

.build_recommendation_table <- function(player_table,
                                        team_table,
                                        live_table = tibble(),
                                        execution_enabled = TRUE,
                                        staking_enabled = TRUE,
                                        disabled_markets = tibble(game_id = character(), market_key = character()),
                                        ref_time = Sys.time()) {
  player_recs <- tryCatch(
    build_player_recommendations(player_table) %>% mutate(scope = "pregame_player"),
    error = function(e) tibble(selection = character(), scope = character())
  )
  team_recs <- tryCatch(
    build_team_recommendations(team_table) %>% mutate(scope = "pregame_team"),
    error = function(e) tibble(selection = character(), scope = character())
  )

  live_recs <- tibble()
  if (!is.null(live_table) && nrow(live_table) > 0) {
    lt <- live_table
    if (!"selection" %in% names(lt)) {
      matchup_col <- if ("matchup" %in% names(lt)) as.character(lt$matchup) else rep("", nrow(lt))
      market_col <- if ("market_type" %in% names(lt)) as.character(lt$market_type) else rep("", nrow(lt))
      side_col <- if ("side" %in% names(lt)) as.character(lt$side) else rep("", nrow(lt))
      lt$selection <- trimws(paste(matchup_col, market_col, side_col))
    }
    if (!"model_prob" %in% names(lt) && "blended_prob" %in% names(lt)) lt$model_prob <- lt$blended_prob
    if (!"model_prob" %in% names(lt)) lt$model_prob <- NA_real_
    if (!"stake_units" %in% names(lt)) lt$stake_units <- NA_real_
    if (!"stake_usd" %in% names(lt)) lt$stake_usd <- NA_real_
    if (!"live_type" %in% names(lt)) lt$live_type <- "live_market"
    if (!"game_id" %in% names(lt)) lt$game_id <- NA_character_
    if (!"market_type" %in% names(lt)) lt$market_type <- NA_character_
    if (!"market_key" %in% names(lt)) lt$market_key <- tolower(as.character(lt$market_type))
    if (!"raw_model_prob" %in% names(lt)) lt$raw_model_prob <- lt$model_prob
    if (!"matchup" %in% names(lt)) lt$matchup <- NA_character_
    if (!"player_name" %in% names(lt)) lt$player_name <- NA_character_
    if (!"team" %in% names(lt)) lt$team <- NA_character_
    if (all(c("ev", "market_prob", "model_prob", "odds") %in% names(lt))) {
      live_recs <- lt %>%
        mutate(
          game_id = as.character(game_id),
          market_type = tolower(as.character(market_type)),
          market_key = tolower(as.character(market_key)),
          ev = suppressWarnings(as.numeric(ev)),
          market_prob = suppressWarnings(as.numeric(market_prob)),
          raw_model_prob = suppressWarnings(as.numeric(raw_model_prob)),
          model_prob = suppressWarnings(as.numeric(model_prob)),
          odds = suppressWarnings(as.numeric(odds)),
          stake_units = suppressWarnings(as.numeric(stake_units)),
          stake_usd = suppressWarnings(as.numeric(stake_usd)),
          edge = suppressWarnings(as.numeric(edge))
        ) %>%
        filter(!is.na(ev), ev > 0) %>%
        mutate(
          recommendation_type = as.character(live_type),
          scope = "live"
        ) %>%
        dplyr::select(any_of(c(
          "game_id", "market_key", "market_type",
          "matchup", "player_name", "team",
          "recommendation_type", "selection", "side", "line", "odds",
          "market_prob", "raw_model_prob", "model_prob", "ev", "edge",
          "stake_units", "stake_usd", "bookmaker", "last_update_utc", "is_stale", "scope",
          "why_pick_exists", "why_pick_may_be_wrong"
        )))
    }
  }

  ## Coerce common columns to compatible types before bind to prevent
## dplyr "Can't combine" errors when one frame is 0-row with NA columns.
  .coerce_rec_types <- function(df) {
    if (is.null(df)) return(tibble())
    chr_cols <- c("game_id", "market_key", "market_type", "recommendation_type",
                  "selection", "side", "bookmaker", "last_update_utc", "scope", "stat_type",
                  "matchup", "player_name", "team", "home_team", "away_team",
                  "why_pick_exists", "why_pick_may_be_wrong")
    num_cols <- c("line", "odds", "market_prob", "raw_model_prob", "model_prob", "ev", "edge",
                  "stake_units", "stake_usd")
    for (nm in intersect(chr_cols, names(df))) df[[nm]] <- as.character(df[[nm]])
    for (nm in intersect(num_cols, names(df))) df[[nm]] <- suppressWarnings(as.numeric(df[[nm]]))
    df
  }
  out <- bind_rows(.coerce_rec_types(player_recs), .coerce_rec_types(team_recs), .coerce_rec_types(live_recs))

  required_cols <- c(
    "game_id", "market_key", "market_type",
    "matchup", "player_name", "team", "home_team", "away_team",
    "recommendation_type", "selection", "side", "line", "odds",
    "market_prob", "raw_model_prob", "model_prob", "ev", "edge",
    "stake_units", "stake_usd", "bookmaker", "last_update_utc", "is_stale", "scope",
    "why_pick_exists", "why_pick_may_be_wrong"
  )
  numeric_cols <- c("line", "odds", "market_prob", "raw_model_prob", "model_prob", "ev", "edge", "stake_units", "stake_usd")
  logical_cols <- c("is_stale")
  for (nm in required_cols) {
    if (!nm %in% names(out)) {
      if (nm %in% numeric_cols) {
        out[[nm]] <- NA_real_
      } else if (nm %in% logical_cols) {
        out[[nm]] <- FALSE
      } else {
        out[[nm]] <- NA_character_
      }
    }
  }
  out$game_id <- as.character(out$game_id)
  out$market_key <- tolower(as.character(out$market_key))
  out$market_type <- tolower(as.character(out$market_type))

  if (!is.null(disabled_markets) && nrow(disabled_markets) > 0 &&
      all(c("game_id", "market_key") %in% names(disabled_markets))) {
    dm <- disabled_markets %>%
      mutate(
        game_id = as.character(game_id),
        market_key = tolower(as.character(market_key))
      ) %>%
      distinct(game_id, market_key)
    out <- out %>% anti_join(dm, by = c("game_id", "market_key"))
  }
  out <- .select_best_price_by_market(out)
  out <- .apply_recommendation_freshness_guard(out, ref_time = ref_time)

  out <- out %>%
    mutate(
      selection = as.character(selection)
    ) %>%
    mutate(
      warning_implausible_edge = ifelse(!is.na(edge) & edge > (if (exists("MAX_EDGE")) MAX_EDGE else 0.10), "yes", "no"),
      warning_stale_price = ifelse(!is.na(is_stale) & is_stale, "yes", "no"),
      warning_low_liquidity = ifelse(!is.na(odds) & abs(as.numeric(odds)) > 600, "yes", "no"),
      warning_injury_uncertainty = ifelse(!is.na(selection) & grepl("questionable|doubtful", tolower(selection)), "yes", "no"),
      rationale = ifelse(
        !is.na(model_prob) & !is.na(market_prob) & !is.na(ev),
        sprintf(
          "Model %.1f%% vs market %.1f%%; EV %.1f%%",
          100 * as.numeric(model_prob),
          100 * as.numeric(market_prob),
          100 * as.numeric(ev)
        ),
        ""
      ),
      why_pick_exists = ifelse(
        !is.na(model_prob) & !is.na(market_prob) & !is.na(ev),
        sprintf("Model side probability %.1f%% exceeds no-vig market %.1f%% with estimated EV %.1f%%.",
                100 * as.numeric(model_prob), 100 * as.numeric(market_prob), 100 * as.numeric(ev)),
        as.character(why_pick_exists %||% "")
      ),
      why_pick_may_be_wrong = dplyr::case_when(
        warning_stale_price == "yes" ~ "Line freshness warning; market may already have moved.",
        warning_implausible_edge == "yes" ~ "Edge exceeds configured plausibility band and should be treated as model-risk.",
        warning_low_liquidity == "yes" ~ "Extreme odds may be thin or stale.",
        TRUE ~ "Market baseline is the governance anchor; this is research-only unless all staking gates pass."
      )
    ) %>%
    filter(!is.na(ev), ev > 0) %>%
    .enrich_recommendation_rows(ref_time = ref_time) %>%
    arrange(desc(ev), desc(raw_edge), desc(rank_score), desc(stake_units), age_minutes)

  if (!isTRUE(staking_enabled)) {
    for (nm in intersect(c("stake_units", "stake_usd"), names(out))) out[[nm]] <- NA_real_
  }
  if (!isTRUE(execution_enabled)) {
    return(tibble())
  }

  out
}

.live_empty_state_message <- function(results, max_games = 3L) {
  sched <- as_tibble(results$schedule %||% tibble())
  if (nrow(sched) == 0) {
    sched <- as_tibble(results$schedule_all %||% tibble())
  }
  if (nrow(sched) == 0) return("No live games detected. No scheduled games are currently available.")
  if (!"commence_time_utc" %in% names(sched)) sched$commence_time_utc <- NA_character_
  if (!"game_status" %in% names(sched)) sched$game_status <- NA_character_
  if (!"is_live" %in% names(sched)) sched$is_live <- FALSE
  if (!"is_finished" %in% names(sched)) sched$is_finished <- FALSE
  if (!"home_team" %in% names(sched)) sched$home_team <- "TBD"
  if (!"away_team" %in% names(sched)) sched$away_team <- "TBD"
  tz <- if (exists("TIMEZONE", inherits = TRUE) && nzchar(TIMEZONE %||% "")) TIMEZONE else "America/New_York"

  prep <- sched %>%
    mutate(
      game_status = tolower(as.character(game_status)),
      .live = as.logical(is_live) | game_status %in% c("in progress", "live"),
      .final = as.logical(is_finished) | game_status %in% c("final", "closed", "finished"),
      .commence = .parse_utc_timestamp(commence_time_utc)
    )
  live_rows_generated <- tryCatch({
    as.integer(nrow(as_tibble(results$live_market_table %||% tibble())))
  }, error = function(e) 0L)
  if (any(prep$.live, na.rm = TRUE) && live_rows_generated <= 0L) {
    live_n <- as.integer(sum(prep$.live, na.rm = TRUE))
    live_meta <- results$live_ingame_meta %||% list()
    late_msg <- as.character(live_meta$late_prop_refresh_message %||% "")
    live_boxscore_missing_games <- suppressWarnings(as.integer(live_meta$live_boxscore_missing_games %||% 0L))
    live_boxscore_rows_total <- suppressWarnings(as.integer(live_meta$live_boxscore_rows_total %||% 0L))
    team_health <- results$team_market_health %||% list()
    team_status <- as.character(team_health$status %||% "")
    team_detail <- as.character(team_health$detail %||% "")
    tail_bits <- character(0)
    if (nzchar(late_msg)) tail_bits <- c(tail_bits, sprintf("Late prop refresh: %s", late_msg))
    if (is.finite(live_boxscore_missing_games) && live_boxscore_missing_games > 0L) {
      tail_bits <- c(
        tail_bits,
        sprintf(
          "Live boxscore unavailable for %d game(s); player live props disabled (rows=%d)",
          live_boxscore_missing_games,
          ifelse(is.finite(live_boxscore_rows_total), live_boxscore_rows_total, 0L)
        )
      )
    }
    if (nzchar(team_status)) {
      if (nzchar(team_detail)) {
        tail_bits <- c(tail_bits, sprintf("Team feed: %s (%s)", team_status, team_detail))
      } else {
        tail_bits <- c(tail_bits, sprintf("Team feed: %s", team_status))
      }
    }
    suffix <- if (length(tail_bits) > 0L) paste0(" ", paste(tail_bits, collapse = " | "), ".") else ""
    return(sprintf(
      "Live games detected (%d in progress), but no Live In-Game rows were generated for this render.%s",
      live_n, suffix
    ))
  }
  now_utc <- Sys.time()
  near_tip <- prep %>%
    mutate(.mins_to_tip = suppressWarnings(as.numeric(difftime(.commence, now_utc, units = "mins")))) %>%
    filter(!.live, !.final, is.finite(.mins_to_tip), .mins_to_tip <= 10, .mins_to_tip >= -20) %>%
    arrange(abs(.mins_to_tip), .commence)
  if (nrow(near_tip) > 0) {
    top <- head(near_tip, max_games)
    starts <- vapply(seq_len(nrow(top)), function(i) {
      away <- as.character(top$away_team[[i]])
      home <- as.character(top$home_team[[i]])
      if (is.na(away) || !nzchar(away)) away <- "TBD"
      if (is.na(home) || !nzchar(home)) home <- "TBD"
      tip <- if (!is.na(top$.commence[[i]])) format(top$.commence[[i]], "%I:%M %p ET", tz = tz) else "ET TBD"
      sprintf("%s @ %s %s", away, home, tip)
    }, character(1))
    return(sprintf(
      "No in-progress games detected yet. Status feeds can lag around tip-off. Watch list: %s.",
      paste(starts, collapse = " | ")
    ))
  }
  upcoming <- prep %>% filter(!.live, !.final) %>% arrange(.commence)
  if (nrow(upcoming) == 0) {
    return("No live games detected. All games on the active slate are pregame or final.")
  }
  top <- head(upcoming, max_games)
  starts <- vapply(seq_len(nrow(top)), function(i) {
    away <- as.character(top$away_team[[i]])
    home <- as.character(top$home_team[[i]])
    if (is.na(away) || !nzchar(away)) away <- "TBD"
    if (is.na(home) || !nzchar(home)) home <- "TBD"
    tip <- if (!is.na(top$.commence[[i]])) {
      format(top$.commence[[i]], "%I:%M %p ET", tz = tz)
    } else {
      "ET TBD"
    }
    sprintf("%s @ %s %s", away, home, tip)
  }, character(1))
  sprintf("No live games detected. Next starts: %s.", paste(starts, collapse = " | "))
}

.pregame_team_abbrev <- function(x) {
  out <- as.character(x %||% NA_character_)
  if (exists("nba_team_to_abbrev", mode = "function")) {
    out <- tryCatch(nba_team_to_abbrev(out), error = function(e) out)
  }
  out <- toupper(trimws(as.character(out)))
  out[!nzchar(out)] <- NA_character_
  out
}

.pregame_team_pair_key <- function(home, away) {
  h <- .pregame_team_abbrev(home)
  a <- .pregame_team_abbrev(away)
  vapply(seq_along(h), function(i) {
    hi <- h[[i]]
    ai <- a[[i]]
    if (is.na(hi) || is.na(ai) || !nzchar(hi) || !nzchar(ai)) return(NA_character_)
    paste(sort(c(hi, ai)), collapse = "|")
  }, character(1))
}

.live_schedule_exclusions <- function(results,
                                      ref_time = Sys.time(),
                                      started_grace_min = 0) {
  sched <- as_tibble((results$schedule %||% results$schedule_all) %||% tibble())
  if (nrow(sched) == 0) {
    return(list(ids = character(), matchup_keys = character()))
  }
  if (!"game_id" %in% names(sched)) sched$game_id <- NA_character_
  if (!"event_id" %in% names(sched)) sched$event_id <- sched$game_id
  if (!"is_live" %in% names(sched)) sched$is_live <- FALSE
  if (!"is_finished" %in% names(sched)) sched$is_finished <- FALSE
  if (!"game_status" %in% names(sched)) sched$game_status <- NA_character_
  if (!"commence_time_utc" %in% names(sched)) sched$commence_time_utc <- NA_character_
  if (!"home_team" %in% names(sched)) sched$home_team <- NA_character_
  if (!"away_team" %in% names(sched)) sched$away_team <- NA_character_

  live_mask <- suppressWarnings(as.logical(sched$is_live))
  live_mask[is.na(live_mask)] <- FALSE
  finished_mask <- suppressWarnings(as.logical(sched$is_finished))
  finished_mask[is.na(finished_mask)] <- FALSE
  status_vals <- tolower(trimws(as.character(sched$game_status)))
  status_live_mask <- status_vals %in% c("in progress", "in_progress", "live")
  commence <- .parse_utc_timestamp(sched$commence_time_utc)
  grace_min <- suppressWarnings(as.numeric(started_grace_min))
  if (!is.finite(grace_min) || grace_min < 0) grace_min <- 0
  started_cutoff <- ref_time - (grace_min * 60)
  started_mask <- !finished_mask & !is.na(commence) & commence <= started_cutoff
  exclude_mask <- live_mask | status_live_mask | started_mask

  ids <- unique(c(
    as.character(sched$game_id[exclude_mask]),
    as.character(sched$event_id[exclude_mask])
  ))
  ids <- ids[!is.na(ids) & nzchar(ids)]
  matchup_keys <- unique(.pregame_team_pair_key(sched$home_team[exclude_mask], sched$away_team[exclude_mask]))
  matchup_keys <- matchup_keys[!is.na(matchup_keys) & nzchar(matchup_keys)]
  list(ids = ids, matchup_keys = matchup_keys)
}

.live_game_ids_from_schedule <- function(results,
                                         ref_time = Sys.time(),
                                         started_grace_min = 0) {
  .live_schedule_exclusions(
    results = results,
    ref_time = ref_time,
    started_grace_min = started_grace_min
  )$ids
}

.live_matchup_keys_from_schedule <- function(results,
                                             ref_time = Sys.time(),
                                             started_grace_min = 0) {
  .live_schedule_exclusions(
    results = results,
    ref_time = ref_time,
    started_grace_min = started_grace_min
  )$matchup_keys
}

.exclude_live_games_from_table <- function(df,
                                           live_game_ids = character(),
                                           live_matchup_keys = character()) {
  out <- as_tibble(df %||% tibble())
  ids <- unique(as.character(live_game_ids %||% character()))
  ids <- ids[!is.na(ids) & nzchar(ids)]
  matchup_keys <- unique(as.character(live_matchup_keys %||% character()))
  matchup_keys <- matchup_keys[!is.na(matchup_keys) & nzchar(matchup_keys)]
  if (nrow(out) == 0 || (length(ids) == 0 && length(matchup_keys) == 0)) return(out)
  id_cols <- intersect(c("game_id", "event_id"), names(out))
  keep <- rep(TRUE, nrow(out))
  if (length(ids) > 0 && length(id_cols) > 0) {
    for (nm in id_cols) {
      keep <- keep & !(as.character(out[[nm]]) %in% ids)
    }
  }
  if (length(matchup_keys) > 0) {
    row_keys <- rep(NA_character_, nrow(out))
    if (all(c("home_team", "away_team") %in% names(out))) {
      row_keys <- .pregame_team_pair_key(out$home_team, out$away_team)
    } else if ("matchup" %in% names(out) || "Matchup" %in% names(out)) {
      mm_col <- if ("matchup" %in% names(out)) "matchup" else "Matchup"
      mm <- as.character(out[[mm_col]])
      mm <- gsub("\\s+", " ", trimws(mm))
      parts <- strsplit(mm, "\\s+@\\s+|\\s+vs\\s+", perl = TRUE)
      home <- vapply(parts, function(v) if (length(v) >= 2) v[[2]] else NA_character_, character(1))
      away <- vapply(parts, function(v) if (length(v) >= 1) v[[1]] else NA_character_, character(1))
      row_keys <- .pregame_team_pair_key(home, away)
    }
    keep <- keep & !(row_keys %in% matchup_keys)
  }
  out[keep, , drop = FALSE]
}

## Sprint 25: Three.js ColorBends animated gradient background (ported from NFL)
## Provides a subtle WebGL Perlin-noise animated backdrop with NBA color palette.
## Respects prefers-reduced-motion for accessibility.
.render_colorbends_html <- function(mode = c("pregame", "live"),
                                    publish_state = "A") {
  mode <- match.arg(mode)
  ## State-adaptive Silk shader color (ReactBits Silk convention: single uColor)
  silk_color <- switch(
    toupper(as.character(publish_state)),
    "A" = if (identical(mode, "live")) "#8A6B9F" else "#5B6B8A",
    "B" = "#9B7B2A",
    "C" = "#9B2A2A",
    "#5B6B8A"
  )
  ## CSS fallback gradient colors (mode-based for reduced-motion)
  if (identical(mode, "live")) {
    c1 <- "#ff5f57"; c2 <- "#d93025"; c3 <- "#4a1a2e"
  } else {
    c1 <- "#00c8ff"; c2 <- "#8d7bff"; c3 <- "#1e3456"
  }
  paste0(
    "<div id=\"colorbends-canvas\" style=\"position:fixed;top:0;left:0;width:100vw;height:100vh;z-index:-1;pointer-events:none;\"></div>",
    "<style>@media(prefers-reduced-motion:reduce){#colorbends-canvas{background:linear-gradient(135deg,", c3, " 0%,", c2, " 50%,", c1, " 100%);opacity:0.3;}}</style>",
    "<script src=\"https://cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js\" integrity=\"sha384-CI3ELBVUz9XQO+97x6nwMDPosPR5XvsxW2ua7N1Xeygeh1IxtgqtCkGfQY9WWdHu\" crossorigin=\"anonymous\"></script>",
    "<script>",
    ## --- ReactBits Silk shader (exact port from reactbits.dev/backgrounds/Silk) ---
    "(function(){",
    "  if(window.matchMedia&&window.matchMedia('(prefers-reduced-motion: reduce)').matches)return;",
    "  if(!window.THREE)return;",
    "  var container=document.getElementById('colorbends-canvas');",
    "  if(!container)return;",
    "  var scene=new THREE.Scene();",
    "  var camera=new THREE.OrthographicCamera(-1,1,1,-1,0,1);",
    "  var renderer=new THREE.WebGLRenderer({alpha:true,antialias:true});",
    "  renderer.setSize(window.innerWidth,window.innerHeight);",
    "  renderer.setPixelRatio(Math.min(window.devicePixelRatio,2));",
    "  container.appendChild(renderer.domElement);",
    ## Silk uniforms: uTime, uColor, uSpeed, uScale, uRotation, uNoiseIntensity
    "  var silkColor=new THREE.Color('", silk_color, "');",
    "  var uniforms={",
    "    uTime:{value:0.0},",
    "    uColor:{value:silkColor},",
    "    uSpeed:{value:1.5},",
    "    uScale:{value:1.0},",
    "    uRotation:{value:0.0},",
    "    uNoiseIntensity:{value:1.2}",
    "  };",
    ## Vertex shader
    "  var vertexShader='varying vec2 vUv;void main(){vUv=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.0);}';",
    ## Fragment shader — exact ReactBits Silk implementation
    "  var fragmentShader=[",
    "    'uniform float uTime;',",
    "    'uniform vec3 uColor;',",
    "    'uniform float uSpeed;',",
    "    'uniform float uScale;',",
    "    'uniform float uRotation;',",
    "    'uniform float uNoiseIntensity;',",
    "    'varying vec2 vUv;',",
    "    'const float e=2.71828182845904523536;',",
    "    'float noise(vec2 texCoord){',",
    "    '  float G=e;',",
    "    '  vec2 r=(G*sin(G*texCoord));',",
    "    '  return fract(r.x*r.y*(1.0+texCoord.x));',",
    "    '}',",
    "    'vec2 rotateUvs(vec2 uv,float angle){',",
    "    '  float c=cos(angle);',",
    "    '  float s=sin(angle);',",
    "    '  mat2 rot=mat2(c,-s,s,c);',",
    "    '  return rot*uv;',",
    "    '}',",
    "    'void main(){',",
    "    '  float rnd=noise(gl_FragCoord.xy);',",
    "    '  vec2 uv=rotateUvs(vUv*uScale,uRotation);',",
    "    '  vec2 tex=uv*uScale;',",
    "    '  float tOffset=uSpeed*uTime;',",
    "    '  tex.y+=0.03*sin(8.0*tex.x-tOffset);',",
    "    '  float pattern=0.6+0.4*sin(5.0*(tex.x+tex.y+',",
    "    '    cos(3.0*tex.x+5.0*tex.y)+0.02*tOffset)+',",
    "    '    sin(20.0*(tex.x+tex.y-0.1*tOffset)));',",
    "    '  vec4 col=vec4(uColor,1.0)*vec4(pattern)-rnd/15.0*uNoiseIntensity;',",
    "    '  col.a=0.6;',",
    "    '  gl_FragColor=col;',",
    "    '}'",
    "  ].join('\\n');",
    "  var geometry=new THREE.PlaneGeometry(2,2);",
    "  var material=new THREE.ShaderMaterial({uniforms:uniforms,vertexShader:vertexShader,fragmentShader:fragmentShader,transparent:true});",
    "  var mesh=new THREE.Mesh(geometry,material);",
    "  scene.add(mesh);",
    "  window.addEventListener('resize',function(){renderer.setSize(window.innerWidth,window.innerHeight);});",
    "  function animate(){",
    "    requestAnimationFrame(animate);",
    "    uniforms.uTime.value+=0.008;",
    "    renderer.render(scene,camera);",
    "  }",
    "  animate();",
    "})();",
    "</script>"
  )
}

.render_site_css <- function(mode = c("pregame", "live")) {
  mode <- match.arg(mode)

  ## Sprint 14: splice the shared design-system files from reporting/theme/
  ## into the one-shot HTML output. These are the same files served by the
  ## always-on site at /assets/theme/, so all three surfaces render from a
  ## single source of truth. If any file is missing, fall back to the
  ## legacy inline rules below so a bad deploy still produces a usable page.
  .read_theme_file <- function(fname) {
    p <- file.path("reporting", "theme", fname)
    if (!file.exists(p)) return("")
    paste(readLines(p, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  }
  .theme_tokens    <- .read_theme_file("tokens.css")
  .theme_base      <- .read_theme_file("base.css")
  .theme_mode_live <- .read_theme_file("mode-live.css")
  .theme_shared <- paste(.theme_tokens, .theme_base, .theme_mode_live, sep = "\n\n")

  if (identical(mode, "live")) {
    bg_a <- "#09070c"
    bg_b <- "#170d13"
    panel <- "#17101a"
    panel_soft <- "#211628"
    border <- "#3c2743"
    text <- "#f7eef3"
    muted <- "#c6afbc"
    accent <- "#00d5ff"
    accent_alt <- "#ff5f57"
    ok <- "#33d17a"
    warn <- "#ffc266"
    bad <- "#ff6f86"
    row_even <- "rgba(255, 255, 255, 0.015)"
    row_hover <- "rgba(0, 213, 255, 0.12)"
    shadow <- "0 12px 32px rgba(0,0,0,.35)"
  } else {
    bg_a <- "#060e1a"
    bg_b <- "#0b2240"
    panel <- "#111d32"
    panel_soft <- "#162744"
    border <- "#1e3456"
    text <- "#e4eaf0"
    muted <- "#7e91a7"
    accent <- "#00c8ff"
    accent_alt <- "#8d7bff"
    ok <- "#00e676"
    warn <- "#ffab00"
    bad <- "#ff5252"
    row_even <- "rgba(255, 255, 255, 0.012)"
    row_hover <- "rgba(0, 200, 255, 0.08)"
    shadow <- "0 8px 32px rgba(0, 0, 0, 0.35)"
  }

  paste0(
    .theme_shared,
    "\n\n/* Legacy inline overrides - kept so existing rules still apply. */\n",
    "@import url('https://fonts.googleapis.com/css2?family=Barlow:wght@400;500;600;700;800&family=Rajdhani:wght@500;600;700&display=swap');",
    ":root{",
    "--bg-a:", bg_a, ";--bg-b:", bg_b, ";--panel:", panel, ";--panel-soft:", panel_soft, ";",
    "--text:", text, ";--muted:", muted, ";--line:", border, ";--accent:", accent, ";--accent-alt:", accent_alt, ";",
    "--ok:", ok, ";--warn:", warn, ";--bad:", bad, ";--row-even:", row_even, ";--row-hover:", row_hover, ";",
    "--shadow:", shadow, ";}",
    "*{box-sizing:border-box;}",
    "html,body{height:100%;}",
    "body{margin:0;color:var(--text);font-family:'Barlow','Trebuchet MS',sans-serif;",
    "background:radial-gradient(1200px 600px at 8% -10%, rgba(85,196,255,.20), transparent 60%),",
    "radial-gradient(900px 520px at 100% 0, rgba(141,123,255,.16), transparent 58%),",
    "linear-gradient(155deg, var(--bg-a), var(--bg-b));}",
    "body.mode-live{background:radial-gradient(1200px 600px at 8% -10%, rgba(255,95,87,.22), transparent 60%),",
    "radial-gradient(900px 520px at 100% 0, rgba(0,213,255,.18), transparent 58%),",
    "linear-gradient(155deg, var(--bg-a), var(--bg-b));}",
    "body::before{content:'';position:fixed;inset:0;pointer-events:none;",
    "background-image:linear-gradient(rgba(0,200,255,.03) 1px, transparent 1px),",
    "linear-gradient(90deg, rgba(0,200,255,.03) 1px, transparent 1px);",
    "background-size:60px 60px;opacity:.18;}",
    ".shell,.wrap{position:relative;max-width:1520px;margin:0 auto;padding:18px 16px 32px;z-index:1;}",
    ".header,.hero,.card,.panel{background:linear-gradient(180deg, rgba(255,255,255,.035), rgba(255,255,255,.015));",
    "border:1px solid var(--line);border-radius:14px;box-shadow:var(--shadow);backdrop-filter:blur(8px);}",
    ".header{padding:18px;}",
    ".hero{padding:16px;display:flex;justify-content:space-between;gap:14px;align-items:flex-start;margin-bottom:12px;}",
    ".hero h1,.title{margin:0;font-weight:800;letter-spacing:.03em;color:var(--text);text-shadow:0 0 18px rgba(85,196,255,.22);",
    "font-family:'Rajdhani','Barlow','Trebuchet MS',sans-serif;}",
    ".hero h1{font-size:24px;} .title{font-size:26px;}",
    ".meta,.hero p,.muted,.empty-state,.foot{color:var(--muted);} .meta{font-size:12px;letter-spacing:.03em;}",
    ".kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px;margin-top:14px;}",
    ".kpi{background:linear-gradient(180deg, rgba(255,255,255,.045), rgba(255,255,255,.02));",
    "border:1px solid var(--line);border-radius:12px;padding:12px 14px;position:relative;overflow:hidden;}",
    ".kpi::before{content:'';position:absolute;inset:auto -30% -60% auto;width:120px;height:120px;border-radius:50%;",
    "background:radial-gradient(circle, rgba(85,196,255,.26), transparent 65%);opacity:.55;}",
    "body.mode-live .kpi::before{background:radial-gradient(circle, rgba(255,95,87,.30), transparent 65%);}",
    ".k{font-size:11px;color:var(--muted);text-transform:uppercase;letter-spacing:.08em;}",
    ".v{margin-top:4px;font-size:23px;font-weight:800;line-height:1.05;color:var(--text);font-variant-numeric:tabular-nums;",
    "font-family:'Rajdhani','Barlow','Trebuchet MS',sans-serif;}",
    ".tabs{display:flex;flex-wrap:wrap;gap:8px;margin-top:12px;position:sticky;top:8px;z-index:30;",
    "padding:6px;border-radius:999px;background:rgba(4,10,20,.45);backdrop-filter:blur(8px);}",
    ".tab{position:relative;border:1px solid var(--line);background:rgba(255,255,255,.03);color:var(--muted);",
    "border-radius:999px;padding:9px 14px;cursor:pointer;transition:all .2s ease;}",
    ".tab:hover{color:var(--text);border-color:color-mix(in srgb, var(--accent) 45%, var(--line));}",
    ".tab.active{color:#fff;border-color:transparent;background:linear-gradient(135deg, var(--accent), var(--accent-alt));}",
    ".tab.active::after{content:'';position:absolute;left:18px;right:18px;bottom:3px;height:2px;background:rgba(255,255,255,.8);border-radius:2px;}",
    ".panel{display:none;padding:14px;margin-top:12px;animation:panelIn .26s ease both;} .panel.active{display:block;}",
    ".grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:12px;}",
    ".card{padding:12px;backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px);background:rgba(17,29,50,.85);}",
    ".panel-head{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:10px;margin:0 0 8px 0;}",
    ".panel-title{font-size:16px;font-weight:750;color:var(--text);}",
    ".panel-search{max-width:430px;width:100%;padding:9px 11px;border-radius:10px;border:1px solid var(--line);",
    "background:rgba(0,0,0,.18);color:var(--text);outline:none;transition:border-color .2s ease, box-shadow .2s ease;}",
    ".panel-search:focus{border-color:var(--accent);box-shadow:0 0 0 2px color-mix(in srgb, var(--accent) 28%, transparent);}",
    ".table-title{font-weight:650;font-size:13px;color:var(--muted);margin:0 0 7px 0;}",
    ".table-wrap{max-height:68vh;overflow:auto;border:1px solid var(--line);border-radius:12px;background:rgba(0,0,0,.15);}",
    ".data-table{width:100%;border-collapse:separate;border-spacing:0;font-size:12.5px;color:var(--text);}",
    ".data-table th,.data-table td{padding:9px 10px;border-bottom:1px solid rgba(255,255,255,.08);white-space:nowrap;text-align:left;vertical-align:top;}",
    ".data-table th{position:sticky;top:0;z-index:2;background:linear-gradient(180deg, rgba(255,255,255,.10), rgba(255,255,255,.03));",
    "color:var(--text);font-size:11px;letter-spacing:.08em;text-transform:uppercase;cursor:pointer;}",
    ".data-table th[data-sort-dir='asc']::after{content:' [^]';color:var(--accent);}",
    ".data-table th[data-sort-dir='desc']::after{content:' [v]';color:var(--accent);}",
    ".data-table th[data-type='num'],.data-table td[data-sort],.data-table td.num{text-align:right;font-variant-numeric:tabular-nums;}",
    ".data-table tbody tr:nth-child(even) td{background:var(--row-even);}",
    ".data-table tbody tr:hover td{background:var(--row-hover);}",
    "tr.ev-pos td:first-child{border-left:3px solid var(--ok);}",
    "tr.row-stale td:first-child{border-left:3px solid var(--warn);}",
    "tr.row-warning td:first-child{border-left:3px solid var(--bad);}",
    "tr.row-live td:first-child{box-shadow:inset 3px 0 0 rgba(0,213,255,.65);}",
    "tr.row-signal td{background:linear-gradient(90deg, rgba(47,210,121,.08), transparent 55%);}",
    ".state-badge{display:inline-block;padding:4px 10px;border-radius:999px;font-size:11px;font-weight:800;letter-spacing:.06em;text-transform:uppercase;}",
    ".state-badge.state-A{background:color-mix(in srgb, var(--ok) 20%, transparent);color:var(--ok);border:1px solid color-mix(in srgb, var(--ok) 46%, transparent);}",
    ".state-badge.state-B{background:color-mix(in srgb, var(--warn) 20%, transparent);color:var(--warn);border:1px solid color-mix(in srgb, var(--warn) 50%, transparent);}",
    ".state-badge.state-C{background:color-mix(in srgb, var(--bad) 20%, transparent);color:var(--bad);border:1px solid color-mix(in srgb, var(--bad) 50%, transparent);}",
    "body.view-simple .col-analytical{display:none;}",
    ".view-toggle{padding:5px 12px;border-radius:8px;border:1px solid var(--line);background:rgba(0,0,0,.18);color:var(--muted);font-size:11px;font-weight:700;letter-spacing:.04em;text-transform:uppercase;cursor:pointer;transition:border-color .2s, color .2s;}",
    ".view-toggle:hover{border-color:var(--accent);color:var(--text);}",
    ".view-toggle.active{border-color:var(--accent);color:var(--accent);background:color-mix(in srgb, var(--accent) 10%, transparent);}",
    ".chip{display:inline-flex;align-items:center;gap:6px;padding:3px 9px;border-radius:999px;border:1px solid var(--line);font-size:11px;font-weight:700;letter-spacing:.04em;text-transform:uppercase;}",
    ".chip.ok{color:var(--ok);border-color:color-mix(in srgb, var(--ok) 45%, var(--line));}",
    ".chip.warn{color:var(--warn);border-color:color-mix(in srgb, var(--warn) 45%, var(--line));}",
    ".chip.bad{color:var(--bad);border-color:color-mix(in srgb, var(--bad) 45%, var(--line));}",
    ".note-block,.blocker-panel{border:1px solid var(--line);border-radius:12px;padding:10px 12px;margin-top:10px;background:rgba(0,0,0,.18);font-size:12px;line-height:1.45;}",
    ".blocker-panel{border-color:color-mix(in srgb, var(--bad) 36%, var(--line));}",
    ".truncate{display:inline-block;max-width:320px;overflow:hidden;text-overflow:ellipsis;vertical-align:bottom;}",
    ".empty-state{font-size:12px;padding:8px 2px;}",
    ".method-block h3,.method-block h4{margin:8px 0;color:var(--text);}",
    ".foot{font-size:12px;margin-top:12px;opacity:.85;}",
    ".live-dot{display:inline-block;width:9px;height:9px;border-radius:50%;background:var(--accent-alt);",
    "box-shadow:0 0 0 0 color-mix(in srgb, var(--accent-alt) 55%, transparent);margin-right:8px;vertical-align:middle;}",
    "body.mode-live .live-dot{animation:livePulse 1.8s ease-in-out infinite;}",
    "@keyframes livePulse{0%{box-shadow:0 0 0 0 color-mix(in srgb, var(--accent-alt) 55%, transparent);}70%{box-shadow:0 0 0 12px transparent;}100%{box-shadow:0 0 0 0 transparent;}}",
    "@keyframes panelIn{from{opacity:0;transform:translateY(6px);}to{opacity:1;transform:translateY(0);}}",
    "@media (max-width:1100px){.kpis{grid-template-columns:repeat(2,minmax(130px,1fr));}.truncate{max-width:200px;}}",
    "@media (max-width:700px){.hero{flex-direction:column;}.panel-search{min-width:130px;}.tab{padding:8px 12px;}}",
    "@media (prefers-reduced-motion:reduce){*{animation:none !important;transition:none !important;}}"
  )
}

render_live_latest_html <- function(results,
                                    run_date = Sys.Date(),
                                    output_path = file.path("output", "live_latest.html"),
                                    refresh_seconds = if (exists("LIVE_REFRESH_SECONDS")) LIVE_REFRESH_SECONDS else 60L) {
  run_date <- as.Date(run_date)
  dir.create(dirname(output_path), recursive = TRUE, showWarnings = FALSE)

  if (is.null(results) || !is.list(results)) {
    writeLines(
      "<!doctype html><html><body><h1>Live In-Game Render Error</h1><p>Invalid results payload.</p></body></html>",
      output_path,
      useBytes = TRUE
    )
    return(invisible(list(full = output_path)))
  }

  render_ref_time <- Sys.time()
  meta_payload <- results$meta %||% list()
  score_completed_ts <- .parse_utc_timestamp(meta_payload$score_completed_utc %||% NA_character_)
  score_completed_ts <- if (length(score_completed_ts) > 0) score_completed_ts[[1]] else as.POSIXct(NA_real_, origin = "1970-01-01", tz = "UTC")
  pipeline_latency_min_scalar <- if (!is.na(score_completed_ts)) {
    suppressWarnings(as.numeric(difftime(render_ref_time, score_completed_ts, units = "mins")))
  } else {
    NA_real_
  }

  live_table_raw <- .sanitize_unknown_strings(.refresh_age_minutes_from_ref(.collect_live_table(results), ref_time = render_ref_time))
  parity_eval <- .assess_live_odds_parity(live_table_raw, results = results, ref_time = render_ref_time)
  live_table <- .sanitize_unknown_strings(as_tibble(parity_eval$table %||% tibble()))
  live_parity_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(parity_eval$report %||% tibble())))
  live_parity_blockers <- as.character(parity_eval$blockers %||% character())
  live_rows_suppressed <- as.integer(pmax(nrow(live_table_raw) - nrow(live_table), 0L))
  live_player_projection_tbl <- .sanitize_unknown_strings(.strip_id_cols(.collect_live_player_projection_table(results)))
  live_team_projection_tbl <- .sanitize_unknown_strings(.strip_id_cols(.collect_live_team_projection_table(results)))
  if (!"age_minutes" %in% names(live_table)) live_table$age_minutes <- NA_real_
  live_table$pipeline_latency_min <- rep(pipeline_latency_min_scalar, nrow(live_table))
  live_table_display <- .sanitize_unknown_strings(.strip_id_cols(live_table))

  live_rows_total <- as.integer(nrow(live_table))
  live_games_n <- if ("schedule" %in% names(results) && is.data.frame(results$schedule) && "is_live" %in% names(results$schedule)) {
    as.integer(sum(as.logical(results$schedule$is_live), na.rm = TRUE))
  } else {
    as.integer(results$live_ingame_meta$live_games_on_schedule %||% 0L)
  }

  live_meta <- results$live_ingame_meta %||% list()
  live_loop_meta <- results$live_loop_meta %||% list()
  publish_policy <- results$publish_policy %||% list()
  if (!is.null(publish_policy$state) && exists("assert_publish_policy_immutable", mode = "function")) {
    tryCatch(
      assert_publish_policy_immutable(results = results, context = "render_live_latest_html"),
      error = function(e) stop(sprintf("Live render publish-policy immutability assertion failed: %s", conditionMessage(e)))
    )
  }
  publish_state <- as.character(
    publish_policy$state %||%
      results$publish_state %||%
      meta_payload$publish_state %||%
      "C"
  )
  execution_enabled <- isTRUE(
    publish_policy$execution_enabled %||%
      results$execution_enabled %||%
      meta_payload$execution_enabled %||%
      FALSE
  )
  staking_enabled <- isTRUE(
    publish_policy$staking_enabled %||%
      results$staking_enabled %||%
      meta_payload$staking_enabled %||%
      FALSE
  )
  recommendations_enabled <- isTRUE(
    publish_policy$recommendations_enabled %||% execution_enabled
  )
  team_market_domain_disabled <- isTRUE(
    publish_policy$team_market_domain_disabled %||%
      meta_payload$team_market_domain_disabled %||%
      FALSE
  )
  .compact_reason <- function(x) {
    vals <- unique(trimws(as.character(x %||% character())))
    vals <- vals[nzchar(vals)]
    if (length(vals) == 0L) return("")
    paste(vals, collapse = " | ")
  }
  live_execution_gate_reasons <- .compact_reason(publish_policy$execution_gate_reasons)
  live_structural_failures <- .compact_reason(publish_policy$structural_failures)
  live_advisory_reasons <- .compact_reason(publish_policy$advisory_reasons)
  live_governance_tbl <- as_tibble(publish_policy$governance_rows %||% tibble())
  if (!all(c("metric", "value") %in% names(live_governance_tbl))) {
    live_governance_tbl <- tibble(metric = character(), value = character())
  } else {
    live_governance_tbl <- live_governance_tbl %>%
      transmute(
        metric = as.character(metric),
        value = as.character(value)
      ) %>%
      filter(nzchar(trimws(metric)))
  }
  live_dq_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(publish_policy$dq_rows %||% tibble())))
  live_cov_game_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(publish_policy$coverage_by_game %||% tibble())))
  live_domain_states <- publish_policy$domain_states %||% list()
  live_domain_state_tbl <- tibble(
    domain = c("player_props", "team_markets", "overall"),
    state = c(
      as.character(live_domain_states$player_props %||% publish_state),
      as.character(live_domain_states$team_markets %||% publish_state),
      as.character(live_domain_states$overall %||% publish_state)
    ),
    execution_enabled = c(
      ifelse(isTRUE(publish_policy$execution_enabled_player_props %||% FALSE), "yes", "no"),
      ifelse(isTRUE(publish_policy$execution_enabled_team_markets %||% FALSE), "yes", "no"),
      ifelse(isTRUE(execution_enabled), "yes", "no")
    ),
    gate_reasons = c(
      .compact_reason(publish_policy$domain_execution_gate_reasons_player_props),
      .compact_reason(publish_policy$domain_execution_gate_reasons_team_markets),
      .compact_reason(publish_policy$execution_gate_reasons)
    )
  ) %>% .sanitize_unknown_strings()
  live_compat <- publish_policy$compatibility_report %||% list(
    game_metrics = tibble(),
    side_mix_metrics = tibble(),
    baseline_stats = tibble()
  )
  live_compat_summary <- publish_policy$compatibility_summary %||% list()
  live_compat_game_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(live_compat$game_metrics %||% tibble())))
  live_compat_side_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(live_compat$side_mix_metrics %||% tibble())))
  live_compat_base_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(live_compat$baseline_stats %||% tibble())))
  timing_tbl <- as_tibble(results$live_loop_timing %||% tibble())
  if (nrow(timing_tbl) == 0) {
    timing_tbl <- tibble(step = "render_only", elapsed_sec = NA_real_)
  }

  live_fresh_overall <- .freshness_summary(live_table_display, "last_update_utc", ref_time = render_ref_time)
  live_fresh_by_domain <- bind_rows(lapply(c("player_prop_live", "team_market_live"), function(dom) {
    sub <- live_table_display %>% filter(as.character(live_type) == dom)
    fs <- .freshness_summary(sub, "last_update_utc", ref_time = render_ref_time)
    tibble(
      live_domain = dom,
      rows_total = fs$rows_total,
      rows_with_timestamp = fs$n,
      stale_rows = fs$stale_rows,
      timestamp_missing_rows = fs$timestamp_missing_rows,
      min_age_min = fs$min,
      median_age_min = fs$median,
      max_age_min = fs$max,
      mean_feed_age_min = fs$mean_feed_age_min,
      p90_feed_age_min = fs$p90_feed_age_min,
      mean_pipeline_latency_min = fs$mean_pipeline_latency_min,
      p90_pipeline_latency_min = fs$p90_pipeline_latency_min
    )
  }))

  live_skew_by_side <- tibble()
  live_skew_age <- tibble()
  live_prob_dist <- tibble()
  live_game_state_tbl <- tibble()
  live_book_cov_tbl <- tibble()
  live_gap_tbl <- tibble()
  if (nrow(live_table) > 0) {
    lt <- live_table %>%
      mutate(
        live_type = as.character(live_type %||% "unknown"),
        stat_type = ifelse(is.na(stat_type) | !nzchar(as.character(stat_type)), "team_market", as.character(stat_type)),
        side = tolower(as.character(side %||% "")),
        ev = suppressWarnings(as.numeric(ev)),
        edge = suppressWarnings(as.numeric(edge)),
        market_prob = suppressWarnings(as.numeric(market_prob)),
        model_prob = suppressWarnings(as.numeric(model_prob)),
        age_minutes = suppressWarnings(as.numeric(age_minutes)),
        pipeline_latency_min = suppressWarnings(as.numeric(pipeline_latency_min)),
        period = suppressWarnings(as.integer(period)),
        seconds_remaining = suppressWarnings(as.numeric(seconds_remaining)),
        home_score_current = suppressWarnings(as.numeric(home_score_current)),
        away_score_current = suppressWarnings(as.numeric(away_score_current)),
        bookmaker = ifelse(is.na(bookmaker) | !nzchar(as.character(bookmaker)), "unknown", as.character(bookmaker)),
        matchup = as.character(matchup %||% "unknown")
      )

    live_skew_by_side <- lt %>%
      filter(side %in% c("over", "under")) %>%
      group_by(live_type, stat_type, side) %>%
      summarise(
        rows = n(),
        pos_ev_rows = sum(is.finite(ev) & ev > 0, na.rm = TRUE),
        pos_ev_share = ifelse(rows > 0, pos_ev_rows / rows, NA_real_),
        mean_ev = ifelse(any(is.finite(ev)), mean(ev, na.rm = TRUE), NA_real_),
        median_feed_age_min = ifelse(any(is.finite(age_minutes)), stats::median(age_minutes, na.rm = TRUE), NA_real_),
        p90_feed_age_min = ifelse(any(is.finite(age_minutes)), as.numeric(stats::quantile(age_minutes, probs = 0.9, names = FALSE, na.rm = TRUE)), NA_real_),
        .groups = "drop"
      ) %>%
      arrange(desc(pos_ev_rows), live_type, stat_type, side)

    lt_age <- lt %>%
      mutate(
        age_bucket = dplyr::case_when(
          !is.finite(age_minutes) ~ "missing",
          age_minutes < 5 ~ "<5m",
          age_minutes < 15 ~ "5-15m",
          age_minutes < 30 ~ "15-30m",
          TRUE ~ "30m+"
        )
      )
    live_skew_age <- lt_age %>%
      filter(side %in% c("over", "under")) %>%
      group_by(age_bucket) %>%
      summarise(
        rows = n(),
        pos_ev_over_n = sum(side == "over" & is.finite(ev) & ev > 0, na.rm = TRUE),
        pos_ev_under_n = sum(side == "under" & is.finite(ev) & ev > 0, na.rm = TRUE),
        pos_ev_total_n = pos_ev_over_n + pos_ev_under_n,
        pos_ev_under_share = ifelse(pos_ev_total_n > 0, pos_ev_under_n / pos_ev_total_n, NA_real_),
        mean_abs_edge = ifelse(any(is.finite(edge)), mean(abs(edge), na.rm = TRUE), NA_real_),
        corr_abs_edge_vs_age = {
          ok <- is.finite(abs(edge)) & is.finite(age_minutes)
          if (sum(ok) >= 5) suppressWarnings(stats::cor(abs(edge[ok]), age_minutes[ok])) else NA_real_
        },
        .groups = "drop"
      ) %>%
      arrange(factor(age_bucket, levels = c("<5m", "5-15m", "15-30m", "30m+", "missing")))

    .q <- function(x, p) if (any(is.finite(x))) as.numeric(stats::quantile(x[is.finite(x)], probs = p, names = FALSE, na.rm = TRUE)) else NA_real_
    live_prob_dist <- lt %>%
      group_by(live_type) %>%
      summarise(
        rows = n(),
        market_p01 = .q(market_prob, 0.01),
        market_p50 = .q(market_prob, 0.50),
        market_p99 = .q(market_prob, 0.99),
        model_p01 = .q(model_prob, 0.01),
        model_p50 = .q(model_prob, 0.50),
        model_p99 = .q(model_prob, 0.99),
        p_pos_ev = ifelse(rows > 0, mean(is.finite(ev) & ev > 0, na.rm = TRUE), NA_real_),
        .groups = "drop"
      )

    lt <- lt %>%
      mutate(
        abs_prob_gap = suppressWarnings(abs(model_prob - market_prob)),
        abs_edge = suppressWarnings(abs(edge)),
        score_margin = suppressWarnings(abs(home_score_current - away_score_current)),
        period_bucket = dplyr::case_when(
          !is.finite(period) ~ "unknown",
          period <= 1L ~ "Q1",
          period == 2L ~ "Q2",
          period == 3L ~ "Q3",
          period == 4L ~ "Q4",
          period > 4L ~ "OT",
          TRUE ~ "unknown"
        ),
        clock_bucket = dplyr::case_when(
          !is.finite(seconds_remaining) ~ "missing",
          seconds_remaining < 120 ~ "<2m",
          seconds_remaining < 360 ~ "2-6m",
          seconds_remaining < 720 ~ "6-12m",
          TRUE ~ "12m+"
        ),
        score_margin_bucket = dplyr::case_when(
          !is.finite(score_margin) ~ "missing",
          score_margin <= 3 ~ "0-3",
          score_margin <= 8 ~ "4-8",
          score_margin <= 15 ~ "9-15",
          TRUE ~ "16+"
        )
      )

    live_game_state_tbl <- lt %>%
      group_by(matchup) %>%
      summarise(
        rows = n(),
        player_live_rows = sum(live_type == "player_prop_live", na.rm = TRUE),
        team_live_rows = sum(live_type == "team_market_live", na.rm = TRUE),
        pos_ev_rows = sum(is.finite(ev) & ev > 0, na.rm = TRUE),
        pos_ev_over_rows = sum(side == "over" & is.finite(ev) & ev > 0, na.rm = TRUE),
        pos_ev_under_rows = sum(side == "under" & is.finite(ev) & ev > 0, na.rm = TRUE),
        stale_rows = sum(as.logical(is_stale), na.rm = TRUE),
        stale_share = ifelse(rows > 0, stale_rows / rows, NA_real_),
        latest_period_bucket = {
          if (any(!is.na(period_bucket))) tail(period_bucket[!is.na(period_bucket)], 1) else NA_character_
        },
        median_clock_sec_remaining = ifelse(any(is.finite(seconds_remaining)), stats::median(seconds_remaining, na.rm = TRUE), NA_real_),
        median_score_margin = ifelse(any(is.finite(score_margin)), stats::median(score_margin, na.rm = TRUE), NA_real_),
        median_feed_age_min = ifelse(any(is.finite(age_minutes)), stats::median(age_minutes, na.rm = TRUE), NA_real_),
        p90_feed_age_min = .q(age_minutes, 0.9),
        mean_pipeline_latency_min = ifelse(any(is.finite(pipeline_latency_min)), mean(pipeline_latency_min, na.rm = TRUE), NA_real_),
        median_abs_edge = ifelse(any(is.finite(abs_edge)), stats::median(abs_edge, na.rm = TRUE), NA_real_),
        p90_abs_prob_gap = .q(abs_prob_gap, 0.9),
        .groups = "drop"
      ) %>%
      arrange(desc(pos_ev_rows), matchup)

    live_book_cov_tbl <- lt %>%
      group_by(live_type, bookmaker, market_type) %>%
      summarise(
        rows = n(),
        pos_ev_rows = sum(is.finite(ev) & ev > 0, na.rm = TRUE),
        pos_ev_share = ifelse(rows > 0, pos_ev_rows / rows, NA_real_),
        stale_rows = sum(as.logical(is_stale), na.rm = TRUE),
        stale_share = ifelse(rows > 0, stale_rows / rows, NA_real_),
        median_feed_age_min = ifelse(any(is.finite(age_minutes)), stats::median(age_minutes, na.rm = TRUE), NA_real_),
        mean_abs_edge = ifelse(any(is.finite(abs_edge)), mean(abs_edge, na.rm = TRUE), NA_real_),
        p90_abs_prob_gap = .q(abs_prob_gap, 0.9),
        .groups = "drop"
      ) %>%
      arrange(desc(rows), live_type, bookmaker, market_type)

    live_gap_tbl <- lt %>%
      group_by(live_type, period_bucket, clock_bucket, score_margin_bucket) %>%
      summarise(
        rows = n(),
        p50_abs_prob_gap = .q(abs_prob_gap, 0.5),
        p90_abs_prob_gap = .q(abs_prob_gap, 0.9),
        mean_abs_edge = ifelse(any(is.finite(abs_edge)), mean(abs_edge, na.rm = TRUE), NA_real_),
        pos_ev_share = ifelse(rows > 0, mean(is.finite(ev) & ev > 0, na.rm = TRUE), NA_real_),
        stale_share = ifelse(rows > 0, mean(as.logical(is_stale), na.rm = TRUE), NA_real_),
        median_feed_age_min = ifelse(any(is.finite(age_minutes)), stats::median(age_minutes, na.rm = TRUE), NA_real_),
        .groups = "drop"
      ) %>%
      arrange(live_type, factor(period_bucket, levels = c("Q1","Q2","Q3","Q4","OT","unknown")), factor(clock_bucket, levels = c("<2m","2-6m","6-12m","12m+","missing")), score_margin_bucket)
  }

  summary_tbl <- tibble(
    metric = c(
      "Run timestamp UTC", "Run date", "Live rows", "Live games on schedule", "Live games simulated",
      "Score completed UTC", "Render reference UTC", "Pipeline latency (min)",
      "Late live prop refresh", "Late refresh rows",
      "Live odds parity enforced", "Live odds rows suppressed", "Live parity blockers",
      "Publish state", "Execution enabled", "Staking enabled", "Recommendations enabled",
      "Player props execution enabled", "Team markets execution enabled",
      "Team market domain disabled", "Execution gate reasons", "Structural failures", "Advisory reasons",
      "Live backtest meta source", "Live backtest meta message"
    ),
    value = c(
      as.character(meta_payload$run_timestamp_utc %||% format(render_ref_time, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
      as.character(run_date),
      as.character(live_rows_total),
      as.character(live_games_n),
      as.character(as.integer(live_meta$live_games_simulated %||% 0L)),
      as.character(meta_payload$score_completed_utc %||% NA_character_),
      format(render_ref_time, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      as.character(round(pipeline_latency_min_scalar, 6)),
      as.character(live_meta$late_prop_refresh_message %||% ""),
      as.character(as.integer(live_meta$late_prop_refresh_rows %||% 0L)),
      ifelse(isTRUE(parity_eval$enforced), "yes", "no"),
      as.character(live_rows_suppressed),
      ifelse(length(live_parity_blockers) > 0, paste(live_parity_blockers, collapse = " | "), ""),
      publish_state,
      ifelse(execution_enabled, "yes", "no"),
      ifelse(staking_enabled, "yes", "no"),
      ifelse(recommendations_enabled, "yes", "no"),
      ifelse(isTRUE(publish_policy$execution_enabled_player_props %||% FALSE), "yes", "no"),
      ifelse(isTRUE(publish_policy$execution_enabled_team_markets %||% FALSE), "yes", "no"),
      ifelse(team_market_domain_disabled, "yes", "no"),
      live_execution_gate_reasons,
      live_structural_failures,
      live_advisory_reasons,
      as.character(meta_payload$live_backtest_meta_source %||% "none"),
      as.character(meta_payload$live_backtest_meta_message %||% "")
    )
  )

  refresh_seconds <- suppressWarnings(as.integer(refresh_seconds))
  if (is.na(refresh_seconds) || refresh_seconds < 15L) refresh_seconds <- 60L

  timing_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Live Loop Timing</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search timings\" oninput=\"filterScopedRows('live-loop-timing-table', this.value)\"></div>",
    .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(timing_tbl)), "live-loop-timing-table", "Step Timings (seconds)"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live Odds Parity</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search parity\" oninput=\"filterScopedRows('live-parity-table', this.value)\"></div>",
    if (nrow(live_parity_tbl) > 0) {
      .render_df_table_html(live_parity_tbl, "live-parity-table", "Parity gate: actionable odds require fresh trusted lines synchronized to live state")
    } else {
      "<div class=\"empty-state\">No live rows available for parity checks.</div>"
    },
    if (length(live_parity_blockers) > 0) {
      paste0("<div class=\"empty-state\">Parity blockers: ", .escape_html(paste(live_parity_blockers, collapse = " | ")), " Projection-only live tables remain available.</div>")
    } else "",
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live Freshness Split</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search freshness\" oninput=\"filterScopedRows('live-freshness-domain-table', this.value)\"></div>",
    .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_fresh_by_domain)), "live-freshness-domain-table", "Feed Age vs Pipeline Latency by Live Domain")
  )

  governance_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Live Governance</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search governance\" oninput=\"filterScopedRows('live-governance-table', this.value)\"></div>",
    if (nrow(live_governance_tbl) > 0) {
      .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_governance_tbl)), "live-governance-table", "Publish policy gates and governance metrics for this live cycle")
    } else {
      "<div class=\"empty-state\">No governance rows were emitted for this live cycle.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live Domain States</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search domains\" oninput=\"filterScopedRows('live-domain-state-table', this.value)\"></div>",
    .render_df_table_html(live_domain_state_tbl, "live-domain-state-table", "Domain-decoupled execution states and gate reasons"),
    if (nzchar(as.character(live_compat_summary$message %||% ""))) {
      paste0("<div class=\"empty-state\">Compatibility summary: ", .escape_html(as.character(live_compat_summary$message)), "</div>")
    } else {
      ""
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Team/Player Compatibility</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search compatibility\" oninput=\"filterScopedRows('live-compat-game-table', this.value)\"></div>",
    if (nrow(live_compat_game_tbl) > 0) {
      .render_df_table_html(live_compat_game_tbl, "live-compat-game-table", "Per-game compatibility metrics (player aggregation vs team market lines)")
    } else {
      "<div class=\"empty-state\">No compatibility game metrics available for this live cycle.</div>"
    },
    if (nrow(live_compat_side_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Side-Mix Compatibility</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search side mix\" oninput=\"filterScopedRows('live-compat-side-table', this.value)\"></div>",
        .render_df_table_html(live_compat_side_tbl, "live-compat-side-table", "Current side mix vs resolved baseline (advisory only)")
      )
    } else "",
    if (nrow(live_compat_base_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Compatibility Baseline</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search baseline\" oninput=\"filterScopedRows('live-compat-baseline-table', this.value)\"></div>",
        .render_df_table_html(live_compat_base_tbl, "live-compat-baseline-table", "Resolved lookback baseline used for compatibility z-score bands")
      )
    } else "",
    if (nrow(live_cov_game_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Coverage by Game</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search coverage\" oninput=\"filterScopedRows('live-coverage-by-game-table', this.value)\"></div>",
        .render_df_table_html(live_cov_game_tbl, "live-coverage-by-game-table", "Coverage numerator/denominator by game for publish policy")
      )
    } else "",
    if (nrow(live_dq_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Data Quality Diagnostics</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search diagnostics\" oninput=\"filterScopedRows('live-dq-table', this.value)\"></div>",
        .render_df_table_html(live_dq_tbl, "live-dq-table", "Live data quality diagnostics from publish policy")
      )
    } else ""
  )

  projection_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Live Projection Snapshot</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search projections\" oninput=\"filterScopedRows('live-team-proj-table', this.value)\"></div>",
    if (nrow(live_team_projection_tbl) > 0) {
      .render_df_table_html(live_team_projection_tbl, "live-team-proj-table", "Projected team finals from current game state simulation")
    } else {
      "<div class=\"empty-state\">No team projection rows available.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live Player Projection</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search player projections\" oninput=\"filterScopedRows('live-player-proj-table', this.value)\"></div>",
    if (nrow(live_player_projection_tbl) > 0) {
      .render_df_table_html(live_player_projection_tbl, "live-player-proj-table", "Projected player stat finals (unresolved, simulation-only)")
    } else {
      "<div class=\"empty-state\">No player projection rows available.</div>"
    }
  )

  skew_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Live Skew Diagnostic</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search live skew\" oninput=\"filterScopedRows('live-skew-side-table', this.value)\"></div>",
    if (nrow(live_skew_by_side) > 0) {
      .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_skew_by_side)), "live-skew-side-table", "Current Render +EV Counts by Side/Stat (unresolved live rows)")
    } else {
      "<div class=\"empty-state\">No live rows available for skew diagnostic.</div>"
    },
    if (nrow(live_skew_age) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Feed Age vs Live Skew</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search age buckets\" oninput=\"filterScopedRows('live-skew-age-table', this.value)\"></div>",
        .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_skew_age)), "live-skew-age-table", "Relationship between feed age and side skew")
      )
    } else "",
    if (nrow(live_prob_dist) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Probability Distribution Snapshot</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search distributions\" oninput=\"filterScopedRows('live-prob-dist-table', this.value)\"></div>",
        .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_prob_dist)), "live-prob-dist-table", "Market vs Model Probability Quantiles (current live render)")
      )
    } else "",
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live Model vs Market Gap Buckets</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search gap buckets\" oninput=\"filterScopedRows('live-gap-table', this.value)\"></div>",
    if (nrow(live_gap_tbl) > 0) {
      paste0(
        .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_gap_tbl)), "live-gap-table", "Abs(model-market) probability gap and edge by game-state buckets")
      )
    } else {
      "<div class=\"empty-state\">No live rows available for model-vs-market gap buckets.</div>"
    }
  )

  live_coverage_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Live Game State Summary</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search games\" oninput=\"filterScopedRows('live-game-state-table', this.value)\"></div>",
    if (nrow(live_game_state_tbl) > 0) {
      .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_game_state_tbl)), "live-game-state-table", "Per-game live rows, stale share, timing, and +EV side balance")
    } else {
      "<div class=\"empty-state\">No live rows available for per-game summary.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live Source / Book Coverage</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search books\" oninput=\"filterScopedRows('live-book-cov-table', this.value)\"></div>",
    if (nrow(live_book_cov_tbl) > 0) {
      .render_df_table_html(.sanitize_unknown_strings(.strip_id_cols(live_book_cov_tbl)), "live-book-cov-table", "Live rows by domain/book/market with stale share and divergence diagnostics")
    } else {
      "<div class=\"empty-state\">No live rows available for source/book coverage diagnostics.</div>"
    }
  )

  live_rows_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Live In-Game Rows</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search live rows\" oninput=\"filterScopedRows('live-table', this.value)\"></div>",
    if (nrow(live_table_display) > 0) {
      .render_df_table_html(live_table_display, "live-table", "Live-only rows (unresolved; excluded from pregame tabs and Overall Accuracy)")
    } else {
      {
        empty_msg <- if (length(live_parity_blockers) > 0) {
          paste0(
            "Live odds rows suppressed by parity gate. ",
            paste(live_parity_blockers, collapse = " | "),
            " Use projection panels above for live game-state forecasts."
          )
        } else {
          .live_empty_state_message(results)
        }
        sprintf("<div class=\"empty-state\">%s</div>", .escape_html(empty_msg))
      }
    }
  )

  .live_num <- function(x, digits = 3L) {
    xv <- suppressWarnings(as.numeric(x))
    if (!is.finite(xv)) return("NA")
    format(round(xv, as.integer(digits)), nsmall = 0, trim = TRUE, scientific = FALSE)
  }
  live_feed_p90 <- .live_num(live_fresh_overall$p90_feed_age_min %||% NA_real_, digits = 3L)
  live_latency_p90 <- .live_num(live_fresh_overall$p90_pipeline_latency_min %||% NA_real_, digits = 3L)
  live_stale_share <- if (is.finite(live_fresh_overall$rows_total %||% NA_real_) && as.numeric(live_fresh_overall$rows_total) > 0) {
    sprintf("%.1f%%", 100 * ((as.numeric(live_fresh_overall$stale_rows %||% 0) / as.numeric(live_fresh_overall$rows_total))))
  } else {
    "NA"
  }
  publish_class <- paste0("state-", .escape_html(as.character(publish_state %||% "A")))

  html <- paste0(
    "<!DOCTYPE html><html lang='en'><head><meta charset='UTF-8'/>",
    "<meta name='viewport' content='width=device-width, initial-scale=1.0'/>",
    sprintf("<meta http-equiv='refresh' content='%d'/>", as.integer(refresh_seconds)),
    "<title>NBA Live In-Game</title>",
    "<style>", .render_site_css("live"), "</style></head><body class='mode-live'>",
    .render_colorbends_html("live", publish_state = publish_state),
    "<div class='wrap'>",
    "<div class='hero'><div>",
    "<h1><span class='live-dot'></span>NBA Live In-Game</h1>",
    "<p>Premium live monitoring surface for unresolved in-game markets. Pregame and Overall Accuracy remain resolved-only in the main site.</p>",
    "</div><div class='meta'>",
    "<div>Auto-refresh: ", as.integer(refresh_seconds), "s</div>",
    "<div>Run Date: ", .escape_html(as.character(run_date)), "</div>",
    "<div>Publish: <span class='state-badge ", publish_class, "'>State ", .escape_html(as.character(publish_state)), "</span></div>",
    "<div>Execution ", ifelse(isTRUE(execution_enabled), "ON", "OFF"), " | Staking ", ifelse(isTRUE(staking_enabled), "ON", "OFF"), "</div>",
    "</div></div>",
    "<div class='kpis'>",
    "<div class='kpi'><div class='k'>Live Rows</div><div class='v'>", .escape_html(as.character(live_rows_total)), "</div></div>",
    "<div class='kpi'><div class='k'>Live Games</div><div class='v'>", .escape_html(as.character(live_games_n)), "</div></div>",
    "<div class='kpi'><div class='k'>Feed P90 (Min)</div><div class='v'>", .escape_html(live_feed_p90), "</div></div>",
    "<div class='kpi'><div class='k'>Latency P90 (Min)</div><div class='v'>", .escape_html(live_latency_p90), "</div></div>",
    "<div class='kpi'><div class='k'>Stale Share</div><div class='v'>", .escape_html(live_stale_share), "</div></div>",
    "<div class='kpi'><div class='k'>Parity Gate</div><div class='v'>", ifelse(isTRUE(parity_eval$enforced), "ON", "OFF"), "</div></div>",
    "</div>",
    "<div class='grid'>",
    "<div class='card'>",
    "<div class='panel-head'><div class='panel-title'>Live Summary</div><input class='panel-search' type='text' placeholder='Search summary' oninput=\"filterScopedRows('live-summary-table', this.value)\"></div>",
    .render_df_table_html(summary_tbl, "live-summary-table", "Run Metadata"),
    if (live_fresh_overall$rows_total > 0) {
      paste0(
        "<div class='empty-state'>Feed age (min): median=", .escape_html(as.character(round(live_fresh_overall$median_feed_age_min %||% NA_real_, 3))),
        ", p90=", .escape_html(as.character(round(live_fresh_overall$p90_feed_age_min %||% NA_real_, 3))),
        " | Pipeline latency (min): median=", .escape_html(as.character(round(live_fresh_overall$median_pipeline_latency_min %||% NA_real_, 3))),
        ", p90=", .escape_html(as.character(round(live_fresh_overall$p90_pipeline_latency_min %||% NA_real_, 3))), ".</div>"
      )
    } else "",
    "</div>",
    "<div class='card'>", timing_html, "</div>",
    "<div class='card'>", governance_html, "</div>",
    "</div>",
    "<div class='card' style='margin-top:12px;'>", projection_html, "</div>",
    "<div class='card' style='margin-top:12px;'>", live_coverage_html, "</div>",
    "<div class='card' style='margin-top:12px;'>", skew_html, "</div>",
    "<div class='card' style='margin-top:12px;'>", live_rows_html, "</div>",
    "</div>",
    "<script>",
    "function filterScopedRows(tableId,q){var t=document.getElementById(tableId);if(!t)return;var rows=t.querySelectorAll('tbody tr');q=(q||'').toLowerCase();rows.forEach(function(r){var txt=(r.innerText||'').toLowerCase();r.style.display=(txt.indexOf(q)>=0)?'':'none';});}",
    "function sortTableByColumn(tableId,col){var t=document.getElementById(tableId);if(!t)return;var tb=t.tBodies&&t.tBodies[0];if(!tb)return;var rows=Array.prototype.slice.call(tb.rows||[]);var ths=t.querySelectorAll('thead th');var th=ths[col];var type=(th&&th.getAttribute('data-type'))||'str';var next=(th&&th.getAttribute('data-sort-dir')==='asc')?'desc':'asc';if(th){ths.forEach(function(x){x.removeAttribute('data-sort-dir');x.style.fontStyle='normal';});th.style.fontStyle=(next==='asc')?'italic':'normal';th.setAttribute('data-sort-dir',next);}rows.sort(function(a,b){var ca=a.cells[col],cb=b.cells[col];var va=(ca&&ca.getAttribute('data-sort'))||'';var vb=(cb&&cb.getAttribute('data-sort'))||'';if(type==='num'){var na=parseFloat(va),nb=parseFloat(vb);var aB=isNaN(na),bB=isNaN(nb);if(aB&&bB) return 0;if(aB) return 1;if(bB) return -1;return next==='asc'?(na-nb):(nb-na);}va=(va||'').toLowerCase();vb=(vb||'').toLowerCase();if(va<vb)return next==='asc'?-1:1;if(va>vb)return next==='asc'?1:-1;return 0;});rows.forEach(function(r){tb.appendChild(r);});}",
    "(function(){var KEY='nba_view_mode';var saved=null;try{saved=localStorage.getItem(KEY);}catch(e){}if(saved==='analytical'){document.body.classList.remove('view-simple');}else{document.body.classList.add('view-simple');}window.toggleViewMode=function(){var s=document.body.classList.toggle('view-simple');document.querySelectorAll('.view-toggle').forEach(function(b){b.textContent=s?'Analytical':'Simple';if(s){b.classList.remove('active');}else{b.classList.add('active');}});try{localStorage.setItem(KEY,s?'simple':'analytical');}catch(e){}};document.addEventListener('DOMContentLoaded',function(){var s=document.body.classList.contains('view-simple');document.querySelectorAll('.view-toggle').forEach(function(b){b.textContent=s?'Analytical':'Simple';if(!s){b.classList.add('active');}});});})();",
    "</script></body></html>"
  )

  writeLines(html, output_path, useBytes = TRUE)
  invisible(list(full = output_path))
}

## ---------------------------------------------------------------------------
## Phase 3: Always-On Site UI/UX Panels
## ---------------------------------------------------------------------------

## 3.1 Coverage Diagnostic Panel ------------------------------------------
.render_coverage_diagnostic_panel <- function(coverage_data = NULL) {
  if (is.null(coverage_data) || !is.list(coverage_data)) {
    return("<div id=\"coverage-diagnostic-panel\" class=\"card coverage-diagnostic\"><div class=\"panel-title\">Coverage Diagnostic</div><div class=\"empty-state\">No coverage diagnostic data available.</div></div>")
  }
  games <- coverage_data$games %||% list()
  if (length(games) == 0) {
    return("<div id=\"coverage-diagnostic-panel\" class=\"card coverage-diagnostic\"><div class=\"panel-title\">Coverage Diagnostic</div><div class=\"empty-state\">No per-game coverage data available.</div></div>")
  }

  stat_cols <- c("PTS", "REB", "AST")
  market_cols <- c("h2h", "spreads", "totals")
  all_cols <- c(stat_cols, market_cols)

  header_cells <- paste0(
    "<th>Game</th>",
    paste0(vapply(all_cols, function(c) sprintf("<th>%s</th>", .escape_html(c)), character(1)), collapse = "")
  )

  row_htmls <- vapply(games, function(g) {
    matchup <- as.character(g$matchup %||% g$game %||% "Unknown")
    cells <- vapply(all_cols, function(col) {
      available <- isTRUE(g[[tolower(col)]] %||% g[[toupper(col)]] %||% FALSE)
      cls <- if (available) "cov-ok" else "cov-miss"
      label <- if (available) "Y" else "N"
      sprintf("<td class=\"%s\">%s</td>", cls, label)
    }, character(1))
    sprintf("<tr><td>%s</td>%s</tr>", .escape_html(matchup), paste0(cells, collapse = ""))
  }, character(1))

  paste0(
    "<div id=\"coverage-diagnostic-panel\" class=\"card coverage-diagnostic\">",
    "<div class=\"panel-title\">Coverage Diagnostic</div>",
    "<div class=\"table-wrap\"><table class=\"data-table\" id=\"coverage-diagnostic-table\">",
    "<thead><tr>", header_cells, "</tr></thead>",
    "<tbody>", paste0(row_htmls, collapse = ""), "</tbody>",
    "</table></div></div>"
  )
}

## 3.2 Live Pipeline Health Indicator -------------------------------------
.render_live_health_indicator <- function(health_data = NULL) {
  if (is.null(health_data) || !is.list(health_data)) {
    return("<span id=\"live-health-indicator\" class=\"health-dot health-unknown\" title=\"Health data unavailable\"></span>")
  }
  last_cycle_sec <- suppressWarnings(as.numeric(health_data$last_cycle_age_sec %||% NA_real_))
  error_rate <- suppressWarnings(as.numeric(health_data$error_rate %||% 0))
  consecutive_failures <- suppressWarnings(as.integer(health_data$consecutive_failures %||% 0L))
  serving_lkg <- isTRUE(health_data$serving_lkg)

  if (serving_lkg || (!is.na(consecutive_failures) && consecutive_failures >= 3L)) {
    cls <- "health-red"
    title_text <- if (serving_lkg) "Serving last-known-good snapshot" else sprintf("%d consecutive failures", consecutive_failures)
  } else if (is.na(last_cycle_sec) || last_cycle_sec > 120 || (!is.na(error_rate) && error_rate > 0.10)) {
    cls <- "health-yellow"
    title_text <- if (is.na(last_cycle_sec)) "Cycle age unknown" else sprintf("Last cycle %.0fs ago", last_cycle_sec)
  } else {
    cls <- "health-green"
    title_text <- sprintf("Healthy (%.0fs ago)", last_cycle_sec)
  }

  sprintf("<span id=\"live-health-indicator\" class=\"health-dot %s\" title=\"%s\"></span>", cls, .escape_html(title_text))
}

## 3.3 EV Balance + Model Comparison KPI Cards ----------------------------
.render_ev_model_kpi_cards <- function(accuracy_data = NULL) {
  if (is.null(accuracy_data) || !is.list(accuracy_data)) {
    return("<div id=\"ev-model-kpi-cards\" class=\"kpis ev-model-kpis\"><div class=\"kpi\"><div class=\"k\">EV Balance</div><div class=\"v\">N/A</div></div><div class=\"kpi\"><div class=\"k\">Brier Delta</div><div class=\"v\">N/A</div></div></div>")
  }

  ## EV Balance card
  ev_ratio <- suppressWarnings(as.numeric(accuracy_data$ev_balance_ratio %||% NA_real_))
  if (is.finite(ev_ratio)) {
    ev_text <- sprintf("Over/Under: %.2f", ev_ratio)
    ev_color <- if (ev_ratio >= 0.8 && ev_ratio <= 1.2) {
      "var(--ok)"
    } else if (ev_ratio >= 0.5 && ev_ratio <= 2.0) {
      "var(--warn)"
    } else {
      "var(--bad)"
    }
  } else {
    ev_text <- "N/A"
    ev_color <- "var(--muted)"
  }

  ## Model vs Market Brier delta card
  brier_delta <- suppressWarnings(as.numeric(accuracy_data$brier_delta %||% NA_real_))
  if (is.finite(brier_delta)) {
    brier_text <- sprintf("%.4f", brier_delta)
    brier_indicator <- if (brier_delta < 0) "WIN" else "LOSS"
    brier_color <- if (brier_delta < 0) "var(--ok)" else "var(--bad)"
  } else {
    brier_text <- "N/A"
    brier_indicator <- ""
    brier_color <- "var(--muted)"
  }

  paste0(
    "<div id=\"ev-model-kpi-cards\" class=\"kpis ev-model-kpis\">",
    "<div class=\"kpi ev-balance-card\"><div class=\"k\">EV Balance</div><div class=\"v\" style=\"color:", ev_color, ";\">", .escape_html(ev_text), "</div></div>",
    "<div class=\"kpi brier-delta-card\"><div class=\"k\">Brier Delta (Model - Market)</div><div class=\"v\" style=\"color:", brier_color, ";\">", .escape_html(brier_text),
    if (nzchar(brier_indicator)) paste0(" <span class=\"chip ", if (brier_delta < 0) "ok" else "bad", "\">", brier_indicator, "</span>") else "",
    "</div></div>",
    "</div>"
  )
}

## 3.4 Recommendation Staleness Enrichment --------------------------------
.enrich_recommendations_staleness <- function(recs_df, ref_time = Sys.time()) {
  if (is.null(recs_df) || !is.data.frame(recs_df) || nrow(recs_df) == 0) return(recs_df)
  out <- as_tibble(recs_df)

  ## Confidence level by EV magnitude
  ev_vals <- suppressWarnings(as.numeric(out$ev %||% NA_real_))
  out$confidence_level <- dplyr::case_when(
    is.na(ev_vals) ~ "low",
    ev_vals >= 0.08 ~ "high",
    ev_vals >= 0.04 ~ "med",
    TRUE ~ "low"
  )

  ## Staleness age
  if ("last_update_utc" %in% names(out)) {
    ts <- .parse_utc_timestamp(out$last_update_utc)
    age_min <- suppressWarnings(as.numeric(difftime(ref_time, ts, units = "mins")))
    out$price_age_minutes <- round(age_min, 1)
    out$staleness_class <- dplyr::case_when(
      is.na(age_min) ~ "stale-unknown",
      age_min > 15 ~ "stale-red",
      age_min > 5 ~ "stale-orange",
      TRUE ~ "stale-fresh"
    )
  } else {
    out$price_age_minutes <- NA_real_
    out$staleness_class <- "stale-unknown"
  }

  ## Last refresh timestamp (human-readable)
  out$last_refresh_display <- if ("last_update_utc" %in% names(out)) {
    ifelse(is.na(out$last_update_utc) | !nzchar(as.character(out$last_update_utc)),
           "N/A",
           as.character(out$last_update_utc))
  } else {
    rep("N/A", nrow(out))
  }

  out
}

## 3.5 Dark Mode CSS + Toggle ---------------------------------------------
.render_dark_mode_css <- function() {
  paste0(
    "@media (prefers-color-scheme: dark) {",
    "  body.auto-theme { --bg-a:#060e1a; --bg-b:#0b2240; --panel:#111d32; --panel-soft:#162744;",
    "    --text:#e4eaf0; --muted:#7e91a7; --line:#1e3456; --ok:#00e676; --warn:#ffab00; --bad:#ff5252; }",
    "}",
    "body.dark-mode {",
    "  --bg-a:#060e1a !important; --bg-b:#0b2240 !important; --panel:#111d32 !important; --panel-soft:#162744 !important;",
    "  --text:#e4eaf0 !important; --muted:#7e91a7 !important; --line:#1e3456 !important;",
    "  --ok:#00e676 !important; --warn:#ffab00 !important; --bad:#ff5252 !important;",
    "  --row-even:rgba(255,255,255,0.012) !important; --row-hover:rgba(0,200,255,0.08) !important;",
    "}",
    "body.light-mode {",
    "  --bg-a:#f5f6f8 !important; --bg-b:#ffffff !important; --panel:#ffffff !important; --panel-soft:#f0f2f5 !important;",
    "  --text:#111111 !important; --muted:#5f6570 !important; --line:#d9dee5 !important;",
    "  --ok:#1a8a4a !important; --warn:#b8860b !important; --bad:#c0392b !important;",
    "  --row-even:rgba(0,0,0,0.02) !important; --row-hover:rgba(0,0,0,0.04) !important;",
    "}",
    "body.light-mode { background:var(--bg-a) !important; }",
    "body.light-mode .header, body.light-mode .hero, body.light-mode .card, body.light-mode .panel {",
    "  background:var(--panel) !important; border-color:var(--line) !important; box-shadow:0 2px 8px rgba(0,0,0,.06) !important; }",
    "body.light-mode::before { display:none !important; }",
    ".theme-toggle { cursor:pointer; border:1px solid var(--line); background:rgba(255,255,255,.05);",
    "  color:var(--muted); border-radius:999px; padding:6px 12px; font-size:11px; font-weight:700;",
    "  letter-spacing:.04em; text-transform:uppercase; transition:all .2s ease; }",
    ".theme-toggle:hover { color:var(--text); border-color:var(--accent); }"
  )
}

.render_dark_mode_toggle_js <- function() {
  paste0(
    "(function(){",
    "var key='nba-mc-theme';",
    "var btn=document.getElementById('theme-toggle-btn');",
    "function applyTheme(t){",
    "  document.body.classList.remove('dark-mode','light-mode','auto-theme');",
    "  if(t==='dark') document.body.classList.add('dark-mode');",
    "  else if(t==='light') document.body.classList.add('light-mode');",
    "  else document.body.classList.add('auto-theme');",
    "  if(btn) btn.textContent=(t==='dark'?'Light Mode':t==='light'?'Auto':'Dark Mode');",
    "}",
    "var saved=null;try{saved=localStorage.getItem(key);}catch(e){}",
    "applyTheme(saved||'auto');",
    "if(btn) btn.addEventListener('click',function(){",
    "  var cur=null;try{cur=localStorage.getItem(key);}catch(e){}",
    "  var next=(cur==='dark'?'light':cur==='light'?'auto':'dark');",
    "  try{localStorage.setItem(key,next);}catch(e){}",
    "  applyTheme(next);",
    "});",
    "})();"
  )
}

## 3.6 Mobile Responsive CSS ----------------------------------------------
.render_mobile_responsive_css <- function() {
  paste0(
    "@media (max-width: 768px) {",
    "  .kpis, .ev-model-kpis { grid-template-columns: repeat(2, 1fr) !important; }",
    "  .hero { flex-direction: column !important; }",
    "  .table-wrap { overflow-x: auto !important; -webkit-overflow-scrolling: touch; }",
    "  .data-table th, .data-table td { padding: 10px 12px !important; min-height: 44px; }",
    "  .tab { padding: 10px 14px !important; min-height: 44px; font-size: 13px; }",
    "  .panel-search { width: 100% !important; max-width: 100% !important; min-height: 44px; font-size: 14px; }",
    "  .shell, .wrap { padding: 10px 8px 24px !important; }",
    "  .theme-toggle { min-height: 44px; padding: 10px 14px !important; }",
    "  .health-dot { width: 12px !important; height: 12px !important; }",
    "  .coverage-diagnostic .data-table { min-width: 500px; }",
    "}"
  )
}

## CSS for new Phase 3 elements -------------------------------------------
.render_phase3_css <- function() {
  paste0(
    ## Coverage diagnostic cells
    ".cov-ok { background: color-mix(in srgb, var(--ok) 22%, transparent) !important; color: var(--ok); font-weight: 700; text-align: center; }",
    ".cov-miss { background: color-mix(in srgb, var(--bad) 22%, transparent) !important; color: var(--bad); font-weight: 700; text-align: center; }",
    ".coverage-diagnostic { margin-top: 10px; }",
    ## Health indicator
    ".health-dot { display:inline-block; width:10px; height:10px; border-radius:50%; margin-right:8px; vertical-align:middle; }",
    ".health-green { background:var(--ok); box-shadow:0 0 6px color-mix(in srgb, var(--ok) 55%, transparent); }",
    ".health-yellow { background:var(--warn); box-shadow:0 0 6px color-mix(in srgb, var(--warn) 55%, transparent); }",
    ".health-red { background:var(--bad); box-shadow:0 0 6px color-mix(in srgb, var(--bad) 55%, transparent); animation:healthPulse 1.5s ease-in-out infinite; }",
    ".health-unknown { background:var(--muted); opacity:0.5; }",
    "@keyframes healthPulse{0%{box-shadow:0 0 0 0 color-mix(in srgb, var(--bad) 55%, transparent);}70%{box-shadow:0 0 0 8px transparent;}100%{box-shadow:0 0 0 0 transparent;}}",
    ## Staleness indicators on recommendation rows
    ".stale-fresh { }",
    ".stale-orange { border-left:3px solid var(--warn) !important; }",
    ".stale-red { border-left:3px solid var(--bad) !important; }",
    ".stale-unknown { border-left:3px dashed var(--muted) !important; }",
    "tr.staleness-orange td:first-child { border-left:3px solid var(--warn) !important; }",
    "tr.staleness-red td:first-child { border-left:3px solid var(--bad) !important; }",
    ## EV model KPI cards spacing
    ".ev-model-kpis { margin-top:10px; margin-bottom:10px; }",
    ## Dark mode / theme toggle
    .render_dark_mode_css(),
    ## Mobile responsive
    .render_mobile_responsive_css()
  )
}

render_nba_latest_html <- function(results,
                                   run_date = Sys.Date(),
                                   output_path = file.path("output", "nba_latest.html")) {
  run_date <- as.Date(run_date)
  dir.create(dirname(output_path), recursive = TRUE, showWarnings = FALSE)

  ## ISSUE 10: Pre-render data validation guard
  if (is.null(results) || !is.list(results)) {
    writeLines(paste0(
      "<!DOCTYPE html><html><head><title>NBA Error</title></head><body>",
      "<h1>Render Error</h1><p>results payload is NULL or not a list. Cannot render.</p>",
      "</body></html>"
    ), output_path, useBytes = TRUE)
    message("render_nba_latest_html: results payload is NULL or not a list.")
    return(invisible(list(full = output_path)))
  }

  publish_policy <- results$publish_policy %||% list(
    state = "C",
    execution_enabled = FALSE,
    staking_enabled = FALSE,
    recommendations_enabled = FALSE,
    disabled_markets = tibble(),
    dq_rows = tibble(),
    governance_rows = tibble(),
    model_verdict = "BLOCK",
    staking_block_reasons = "Missing publish_policy; UI fail-closed."
  )
  if (!is.null(publish_policy$state) && exists("assert_publish_policy_immutable", mode = "function")) {
    tryCatch(
      assert_publish_policy_immutable(results = results, context = "render_nba_latest_html"),
      error = function(e) stop(sprintf("Render publish-policy immutability assertion failed: %s", conditionMessage(e)))
    )
  }
  meta_payload <- results$meta
  meta_missing <- is.null(meta_payload) || !is.list(meta_payload)
  if (meta_missing) {
    meta_payload <- list(
      missing_meta = TRUE,
      meta_status = "missing",
      meta_note = "Missing results$meta; UI fail-closed."
    )
  }

  publish_state <- if (isTRUE(meta_missing)) {
    "C"
  } else {
    as.character(publish_policy$state %||% "A")
  }
  execution_enabled <- if (isTRUE(meta_missing)) FALSE else isTRUE(publish_policy$execution_enabled %||% FALSE)
  staking_enabled <- if (isTRUE(meta_missing)) FALSE else isTRUE(publish_policy$staking_enabled %||% FALSE)
  recommendations_enabled <- if (isTRUE(meta_missing)) FALSE else isTRUE(publish_policy$recommendations_enabled %||% execution_enabled)
  disabled_markets <- publish_policy$disabled_markets %||% tibble(game_id = character(), market_key = character())
  state_label <- dplyr::case_when(
    publish_state == "A" ~ "State A - Full Publish (Market Edge Proven)",
    publish_state == "B" ~ "State B - Research-Only Publish",
    publish_state == "C" ~ "State C - Hard Fail",
    TRUE ~ paste("State", publish_state)
  )
  mg <- publish_policy$market_governance %||% list()
  mg_src <- file.path(get0("project_root", ifnotfound = getwd(), inherits = TRUE), "R", "market_governance.R")
  if (!file.exists(mg_src)) mg_src <- file.path("R", "market_governance.R")
  if ((is.null(mg$artifacts) || length(mg$artifacts) == 0L) &&
      (exists("market_governance_gate", mode = "function") || file.exists(mg_src))) {
    mg <- tryCatch({
      if (!exists("market_governance_gate", mode = "function")) {
        source(mg_src)
      }
      if (exists("market_governance_gate", mode = "function")) {
        .read_mg_artifact <- function(nm) {
          path <- file.path(dirname(output_path), nm)
          if (!file.exists(path)) return(tibble::tibble())
          tryCatch(tibble::as_tibble(utils::read.csv(path, stringsAsFactors = FALSE)), error = function(e) tibble::tibble())
        }
        mg_artifacts <- list(
          core = .read_mg_artifact("market_edge_validation_latest.csv"),
          segments = .read_mg_artifact("segment_brier_audit_latest.csv"),
          weights = .read_mg_artifact("residual_blend_weights_latest.csv"),
          defects = .read_mg_artifact("raw_probability_defects_latest.csv"),
          tier = .read_mg_artifact("tier_roi_clv_latest.csv"),
          risk = .read_mg_artifact("risk_staking_latest.csv")
        )
        if (any(vapply(mg_artifacts, function(x) is.data.frame(x) && nrow(x) > 0L, logical(1)))) {
          mg <- market_governance_gate(mg_artifacts)
        }
      }
      mg
    }, error = function(e) {
      list(
        ok = FALSE,
        critical = character(),
        reasons = sprintf("[ARTIFACT_STALE] Market governance artifact fallback failed: %s", conditionMessage(e)),
        codes = "ARTIFACT_STALE",
        artifacts = list(core = tibble::tibble(), segments = tibble::tibble(), tier = tibble::tibble())
      )
    })
  }
  all_gate_codes <- unique(as.character(c(
    publish_policy$execution_gate_codes %||% character(),
    mg$codes %||% character()
  )))
  model_verdict <- as.character(publish_policy$model_verdict %||%
    ifelse(isTRUE(mg$ok), "TRADE", ifelse(length(mg$critical %||% character()) > 0, "BLOCK",
      ifelse(identical(publish_state, "C"), "BLOCK", ifelse(identical(publish_state, "A"), "TRADE", "WATCH")))))
  staking_block_reasons <- unique(as.character(c(
    publish_policy$staking_block_reasons %||% character(),
    mg$reasons %||% character(),
    publish_policy$execution_gate_reasons %||% character(),
    publish_policy$structural_reasons %||% character()
  )))
  staking_block_reasons <- staking_block_reasons[!is.na(staking_block_reasons) & nzchar(staking_block_reasons)]
  mg_core <- tibble::as_tibble((mg$artifacts %||% list())$core %||% tibble())
  mg_core_overall <- if (nrow(mg_core) > 0 && "scope" %in% names(mg_core)) mg_core[mg_core$scope == "overall", , drop = FALSE] else tibble()
  if (nrow(mg_core_overall) == 0 && nrow(mg_core) > 0) mg_core_overall <- mg_core[1, , drop = FALSE]
  .mg_val <- function(nm, fmt = "%.4f") {
    if (nrow(mg_core_overall) == 0 || !nm %in% names(mg_core_overall)) return("NA")
    v <- suppressWarnings(as.numeric(mg_core_overall[[nm]][[1]]))
    if (!is.finite(v)) "NA" else sprintf(fmt, v)
  }
  gate_status <- function(code, pass_when_absent = TRUE) {
    codes <- as.character(all_gate_codes %||% character())
    if (length(codes) == 0 && isTRUE(pass_when_absent)) "PASS" else if (code %in% codes) "FAIL" else "PASS"
  }
  model_verdict_tbl <- tibble::tibble(
    gate = c("Data Integrity", "Probability Validity", "Market Edge", "Calibration", "CLV", "ROI", "Staking"),
    status = c(
      ifelse(identical(publish_state, "C") || "ARTIFACT_STALE" %in% all_gate_codes, "FAIL", "PASS"),
      ifelse(as.integer((publish_policy$raw_probability_defect_count %||% mg$raw_probability_defect_count) %||% 0L) > 0 || "RAW_PROB_DEFECT" %in% all_gate_codes, "FAIL", "PASS"),
      ifelse(any(c("MARKET_BRIER_FAIL", "MARKET_LOGLOSS_FAIL", "BSS_MARKET_FAIL", "ROLLING_14D_FAIL") %in% all_gate_codes), "FAIL", "PASS"),
      ifelse(any(c("CALIBRATION_FAIL", "ECE_FAIL") %in% all_gate_codes), "FAIL", "PASS"),
      gate_status("CLV_FAIL"),
      gate_status("ROI_FAIL"),
      ifelse(isTRUE(staking_enabled), "PASS", "BLOCKED")
    ),
    detail = c(
      paste(c(publish_policy$structural_reasons %||% character()), collapse = " | "),
      sprintf("raw probability defects=%s", as.character((publish_policy$raw_probability_defect_count %||% mg$raw_probability_defect_count) %||% 0L)),
      sprintf("Brier %s vs %s; LogLoss %s vs %s; BSS %s",
              .mg_val("model_brier", "%.6f"), .mg_val("market_brier", "%.6f"),
              .mg_val("model_logloss", "%.6f"), .mg_val("market_logloss", "%.6f"),
              .mg_val("brier_skill_vs_market", "%.6f")),
      sprintf("slope=%s; ece=%s", .mg_val("calibration_slope", "%.4f"), .mg_val("ece", "%.4f")),
      paste(grep("CLV", staking_block_reasons, value = TRUE), collapse = " | "),
      paste(grep("ROI", staking_block_reasons, value = TRUE), collapse = " | "),
      if (length(staking_block_reasons) > 0) paste(staking_block_reasons, collapse = " | ") else "All staking gates passed."
    )
  )

  ## ISSUE 4/5: Capture a single reference time for all age calculations
  render_ref_time <- Sys.time()
  score_completed_ts <- .parse_utc_timestamp(meta_payload$score_completed_utc %||% NA_character_)
  score_completed_ts <- if (length(score_completed_ts) > 0) score_completed_ts[[1]] else as.POSIXct(NA_real_, origin = "1970-01-01", tz = "UTC")
  pipeline_latency_min_scalar <- if (!is.na(score_completed_ts)) {
    suppressWarnings(as.numeric(difftime(render_ref_time, score_completed_ts, units = "mins")))
  } else {
    NA_real_
  }

  .attach_latency_cols <- function(df) {
    if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(df)
    if (!"age_minutes" %in% names(df)) df$age_minutes <- NA_real_
    df$pipeline_latency_min <- rep(pipeline_latency_min_scalar, nrow(df))
    df
  }

  player_table <- .sanitize_unknown_strings(.attach_latency_cols(.collect_player_table(results, ref_time = render_ref_time)))
  team_table <- .sanitize_unknown_strings(.attach_latency_cols(build_team_market_table(results$team_market_table %||% tibble(), ref_time = render_ref_time)))
  live_table_raw <- .sanitize_unknown_strings(.refresh_age_minutes_from_ref(.attach_latency_cols(.collect_live_table(results)), ref_time = render_ref_time))
  live_parity_eval <- .assess_live_odds_parity(live_table_raw, results = results, ref_time = render_ref_time)
  live_table <- .sanitize_unknown_strings(as_tibble(live_parity_eval$table %||% tibble()))
  live_parity_blockers <- as.character(live_parity_eval$blockers %||% character())
  live_player_projection_tbl <- .sanitize_unknown_strings(.strip_id_cols(.collect_live_player_projection_table(results)))
  live_team_projection_tbl <- .sanitize_unknown_strings(.strip_id_cols(.collect_live_team_projection_table(results)))
  live_exclusion <- .live_schedule_exclusions(results, ref_time = render_ref_time, started_grace_min = 0)
  live_game_ids <- as.character(live_exclusion$ids %||% character())
  live_matchup_keys <- as.character(live_exclusion$matchup_keys %||% character())
  player_table_non_live <- .exclude_live_games_from_table(
    player_table,
    live_game_ids = live_game_ids,
    live_matchup_keys = live_matchup_keys
  )
  team_table_non_live <- .exclude_live_games_from_table(
    team_table,
    live_game_ids = live_game_ids,
    live_matchup_keys = live_matchup_keys
  )

  ## ISSUE 2: When staking disabled, populate with sentinel instead of blank
  if (!isTRUE(staking_enabled)) {
    for (nm in intersect(c("stake_units_over", "stake_usd_over", "stake_units_under", "stake_usd_under"), names(player_table))) {
      player_table[[nm]] <- NA_real_
    }
    for (nm in intersect(c("stake_units", "stake_usd"), names(team_table))) {
      team_table[[nm]] <- NA_real_
    }
    for (nm in intersect(c("stake_units", "stake_usd"), names(live_table))) {
      live_table[[nm]] <- NA_real_
    }
    for (nm in intersect(c("stake_units_over", "stake_usd_over", "stake_units_under", "stake_usd_under"), names(player_table_non_live))) {
      player_table_non_live[[nm]] <- NA_real_
    }
    for (nm in intersect(c("stake_units", "stake_usd"), names(team_table_non_live))) {
      team_table_non_live[[nm]] <- NA_real_
    }
  }

  ## ISSUE 6: Build research/block explanation data
  state_b_reasons <- character()
  if (publish_state %in% c("B", "C")) {
    if (!is.null(publish_policy$dq_rows) && is.data.frame(publish_policy$dq_rows) && nrow(publish_policy$dq_rows) > 0) {
      state_b_reasons <- sprintf("[%s] %s: %s",
        as.character(publish_policy$dq_rows$severity %||% ""),
        as.character(publish_policy$dq_rows$category %||% ""),
        as.character(publish_policy$dq_rows$message %||% ""))
    }
    state_b_reasons <- unique(c(state_b_reasons, staking_block_reasons))
    if (length(state_b_reasons) == 0) {
      state_b_reasons <- "Governance check triggered research-only mode. See Data Quality tab for details."
    }
  }

  ## Dedup player_table — keep one row per (player, stat).
  ## Different bookmakers may offer different lines for the same player/stat
  ## (e.g., Amen Thompson assists 5.5 vs 6.5). Keep the row with the best
  ## over-side decimal odds so users see the most favorable available price.
  player_table_deduped <- player_table_non_live
  if (nrow(player_table_deduped) > 0) {
    dedup_keys <- intersect(c("player_name", "stat_type"), names(player_table_deduped))
    if (length(dedup_keys) >= 2 && exists("american_to_decimal", mode = "function")) {
      player_table_deduped <- player_table_deduped %>%
        mutate(
          .best_over_dec = suppressWarnings(as.numeric(american_to_decimal(odds_over))),
          .best_over_dec = ifelse(is.na(.best_over_dec) | !is.finite(.best_over_dec), -Inf, .best_over_dec)
        ) %>%
        group_by(across(all_of(dedup_keys))) %>%
        arrange(desc(.best_over_dec), .by_group = TRUE) %>%
        slice(1L) %>%
        ungroup() %>%
        dplyr::select(-.best_over_dec)
    }
  }
  player_table_display <- .strip_id_cols(player_table_deduped)
  team_table_display <- .strip_id_cols(team_table_non_live)
  live_table_display <- .strip_id_cols(live_table)
  live_excluded_note <- if (length(live_game_ids) > 0L || length(live_matchup_keys) > 0L) {
    sprintf(
      "<div class=\"empty-state\">Live/started games are excluded from Player Props and Team Markets and shown only in the Live In-Game tab (excluded IDs=%d, matchup keys=%d).</div>",
      length(live_game_ids),
      length(live_matchup_keys)
    )
  } else {
    ""
  }

  recommendations_raw <- .build_recommendation_table(
    player_table_non_live,
    team_table_non_live,
    tibble(),
    execution_enabled = isTRUE(recommendations_enabled),
    staking_enabled = isTRUE(staking_enabled),
    disabled_markets = disabled_markets,
    ref_time = render_ref_time
  )
  recommendation_portfolio <- if (isTRUE(recommendations_enabled) && exists(".build_recommendation_portfolio", mode = "function")) {
    .build_recommendation_portfolio(recommendations_raw, top_n = 12L)
  } else {
    list(rows = tibble(), note = "", summary = list())
  }
  recommendations <- .sanitize_unknown_strings(recommendations_raw)
  if (!isTRUE(recommendations_enabled)) {
    best_recs <- tibble()
    best_recs_note <- ""
  } else {
    best_recs <- .sanitize_unknown_strings(as_tibble(recommendation_portfolio$rows %||% tibble()))
    best_recs_note <- as.character(recommendation_portfolio$note %||% "")
  }
  pregame_side_panel <- .build_pregame_side_balance_panel(player_table_non_live, top_k = 25L)
  pregame_side_summary_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(pregame_side_panel$summary %||% tibble())))
  pregame_side_by_stat_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(pregame_side_panel$by_stat %||% tibble())))
  team_minutes_norm_tbl <- .sanitize_unknown_strings(.strip_id_cols(.build_team_minutes_norm_panel(results$team_market_table %||% tibble())))

  validation_hard_fail <- if (!is.null(publish_policy$state)) {
    identical(as.character(publish_policy$state), "C")
  } else {
    TRUE
  }

  validation <- validate_outputs(
    props_df = player_table_non_live,
    teams_df = team_table_non_live,
    live_df = live_table,
    debug_path = file.path(dirname(output_path), "debug_last.rds"),
    hard_fail = validation_hard_fail
  )

  props_fresh <- .freshness_summary(player_table_non_live, "last_update_utc", ref_time = render_ref_time)
  teams_fresh <- .freshness_summary(team_table_non_live, "last_update_utc", ref_time = render_ref_time)

  run_ts <- as.character(meta_payload$run_timestamp_local %||% format(render_ref_time, "%Y-%m-%d %H:%M:%S %Z"))
  run_ts_utc <- as.character(meta_payload$run_timestamp_utc %||% format(render_ref_time, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
  model_hash <- as.character(meta_payload$model_version_hash %||% .compute_model_version_hash())
  if (!nzchar(model_hash) || is.na(model_hash)) model_hash <- "unknown"
  n_games <- length(results$results %||% list())
  render_meta <- meta_payload
  render_meta$publish_state <- as.character(render_meta$publish_state %||% publish_state)
  render_meta$execution_enabled <- if (!is.null(render_meta$execution_enabled)) isTRUE(render_meta$execution_enabled) else isTRUE(execution_enabled)
  render_meta$staking_enabled <- if (!is.null(render_meta$staking_enabled)) isTRUE(render_meta$staking_enabled) else isTRUE(staking_enabled)
  render_meta$run_timestamp_local <- run_ts
  render_meta$run_timestamp_utc <- run_ts_utc
  render_meta$league_date <- as.character(render_meta$league_date %||% run_date)
  render_meta$model_version_hash <- model_hash
  render_meta$games <- as.integer(render_meta$games %||% n_games)
  ## UI metadata row counts should match the displayed tables (pregame excludes live).
  render_meta$player_props_rows <- as.integer(nrow(player_table_non_live))
  render_meta$team_markets_rows <- as.integer(nrow(team_table_non_live))
  render_meta$live_rows <- as.integer(nrow(live_table))
  live_ingame_meta <- results$live_ingame_meta %||% list()

  metadata_tbl <- tibble(
    metric = c(
      "Run timestamp", "Run timestamp UTC", "League date", "Model version hash",
      "Calibration method", "Shrinkage", "Kelly fraction", "Max stake",
      "Publish state", "Execution enabled", "Staking enabled",
      "Model verdict", "Staking block reasons",
      "Player props execution enabled", "Team markets execution enabled",
      "Domain states (player/team/overall)",
      "Games", "Player props rows", "Team markets rows", "Live rows",
      "Evaluation refreshed UTC", "Evaluation window", "Evaluation latest resolved archive date", "Evaluation lag vs latest resolved (days)",
      "Live In-Game Enabled", "Live Games On Schedule", "Live Games Simulated", "Late Live Prop Refresh",
      "Late Active-Slate Prop Refresh",
      "Best recommendations",
      "Scoring completed UTC", "Lines fetched UTC", "Lines refetched UTC",
      "Line timing mode", "Line repricer rows (updated/attempted)", "Line repricer unmatched",
      "Render reference UTC",
      "Meta status", "Meta note"
    ),
    value = c(
      as.character(render_meta$run_timestamp_local %||% ""),
      as.character(render_meta$run_timestamp_utc %||% ""),
      as.character(render_meta$league_date %||% ""),
      as.character(render_meta$model_version_hash %||% ""),
      CALIBRATION_METHOD %||% "unknown",
      sprintf("%.2f", SHRINKAGE %||% NA_real_),
      sprintf("%.3f", KELLY_FRACTION %||% NA_real_),
      sprintf("%.3f", MAX_STAKE %||% NA_real_),
      dplyr::case_when(
        as.character(render_meta$publish_state %||% publish_state) == "A" ~ "State A - Full Publish (Market Edge Proven)",
        as.character(render_meta$publish_state %||% publish_state) == "B" ~ "State B - Research-Only Publish",
        as.character(render_meta$publish_state %||% publish_state) == "C" ~ "State C - Hard Fail",
        TRUE ~ paste("State", as.character(render_meta$publish_state %||% publish_state))
      ),
      ifelse(isTRUE(render_meta$execution_enabled), "yes", "no"),
      ifelse(isTRUE(render_meta$staking_enabled), "yes", "no"),
      as.character(model_verdict),
      if (length(staking_block_reasons) > 0) paste(staking_block_reasons, collapse = " | ") else "",
      ifelse(isTRUE(render_meta$execution_enabled_player_props %||% publish_policy$execution_enabled_player_props %||% render_meta$execution_enabled), "yes", "no"),
      ifelse(isTRUE(render_meta$execution_enabled_team_markets %||% publish_policy$execution_enabled_team_markets %||% render_meta$execution_enabled), "yes", "no"),
      {
        ds <- publish_policy$domain_states %||% render_meta$domain_states %||% list()
        sprintf(
          "%s / %s / %s",
          as.character(ds$player_props %||% NA_character_),
          as.character(ds$team_markets %||% NA_character_),
          as.character(ds$overall %||% render_meta$publish_state %||% publish_state)
        )
      },
      as.character(render_meta$games %||% n_games),
      as.character(render_meta$player_props_rows %||% nrow(player_table_non_live)),
      as.character(render_meta$team_markets_rows %||% nrow(team_table_non_live)),
      as.character(render_meta$live_rows %||% nrow(live_table)),
      as.character(render_meta$evaluation_generated_utc %||% (results$eval_latest_meta %||% list())$generated_utc %||% NA_character_),
      sprintf(
        "%s to %s",
        as.character(render_meta$evaluation_window_start %||% (results$eval_latest_meta %||% list())$eval_window_start %||% NA_character_),
        as.character(render_meta$evaluation_window_end %||% (results$eval_latest_meta %||% list())$eval_window_end %||% NA_character_)
      ),
      as.character(render_meta$evaluation_latest_resolved_archive_date %||% (results$eval_latest_meta %||% list())$latest_resolved_archive_date %||% NA_character_),
      as.character(render_meta$evaluation_lag_vs_latest_resolved_days %||% (results$eval_latest_meta %||% list())$lag_vs_latest_resolved_days %||% NA_character_),
      ifelse(isTRUE(live_ingame_meta$enabled), "yes", "no"),
      as.character(as.integer(live_ingame_meta$live_games_on_schedule %||% 0L)),
      as.character(as.integer(live_ingame_meta$live_games_simulated %||% 0L)),
      as.character(live_ingame_meta$late_prop_refresh_message %||% ""),
      as.character(live_ingame_meta$late_active_prop_refresh_message %||% ""),
      as.character(nrow(best_recs)),
      as.character(render_meta$score_completed_utc %||% NA_character_),
      as.character(render_meta$lines_fetch_ts_utc %||% NA_character_),
      as.character(render_meta$lines_refetch_ts_utc %||% NA_character_),
      as.character(render_meta$line_timing_mode %||% "single_stage_snapshot"),
      sprintf(
        "%d/%d",
        as.integer(render_meta$line_reprice_rows_updated %||% 0L),
        as.integer(render_meta$line_reprice_rows_attempted %||% 0L)
      ),
      as.character(as.integer(render_meta$line_reprice_rows_unmatched %||% 0L)),
      format(render_ref_time, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      ifelse(isTRUE(meta_missing), "missing (fail-closed)", "ok"),
      as.character(render_meta$meta_note %||% "")
    )
  )

  props_fresh_ui <- .freshness_summary(player_table_display, "last_update_utc", ref_time = render_ref_time)
  teams_fresh_ui <- .freshness_summary(team_table_display, "last_update_utc", ref_time = render_ref_time)

  freshness_tbl <- tibble(
    source = c("Player props", "Team markets"),
    min_age_min = c(props_fresh_ui$min, teams_fresh_ui$min),
    median_age_min = c(props_fresh_ui$median, teams_fresh_ui$median),
    max_age_min = c(props_fresh_ui$max, teams_fresh_ui$max),
    mean_feed_age_min = c(props_fresh_ui$mean_feed_age_min, teams_fresh_ui$mean_feed_age_min),
    median_feed_age_min = c(props_fresh_ui$median_feed_age_min, teams_fresh_ui$median_feed_age_min),
    p90_feed_age_min = c(props_fresh_ui$p90_feed_age_min, teams_fresh_ui$p90_feed_age_min),
    mean_pipeline_latency_min = c(props_fresh_ui$mean_pipeline_latency_min, teams_fresh_ui$mean_pipeline_latency_min),
    median_pipeline_latency_min = c(props_fresh_ui$median_pipeline_latency_min, teams_fresh_ui$median_pipeline_latency_min),
    p90_pipeline_latency_min = c(props_fresh_ui$p90_pipeline_latency_min, teams_fresh_ui$p90_pipeline_latency_min),
    rows_with_timestamp = c(props_fresh_ui$n, teams_fresh_ui$n),
    rows_total = c(props_fresh_ui$rows_total, teams_fresh_ui$rows_total),
    stale_rows = c(props_fresh_ui$stale_rows, teams_fresh_ui$stale_rows),
    timestamp_missing_rows = c(props_fresh_ui$timestamp_missing_rows, teams_fresh_ui$timestamp_missing_rows)
  )

  prop_fresh_input <- results$prop_freshness %||% list()
  if (is.null(prop_fresh_input$min) || is.na(suppressWarnings(as.numeric(prop_fresh_input$min)))) {
    prop_fresh_input <- props_fresh
  }

  dq <- build_data_quality_panel(
    all_props = player_table,
    team_table = team_table,
    excluded_rows = results$prop_excluded_rows %||% tibble(),
    freshness = prop_fresh_input
  )

  policy_dq_tbl <- publish_policy$dq_rows %||% tibble()
  if (!is.data.frame(policy_dq_tbl)) policy_dq_tbl <- tibble()
  if (!all(c("severity", "category", "message") %in% names(policy_dq_tbl))) {
    policy_dq_tbl <- tibble()
  }
  if (nrow(policy_dq_tbl) > 0) {
    policy_dq_tbl <- policy_dq_tbl %>%
      mutate(
        section = "Publish Policy",
        .sev_norm = tolower(as.character(severity %||% "")),
        .sev_label = dplyr::case_when(
          .sev_norm %in% c("warning", "warn", "high", "error", "critical") ~ "BLOCKER",
          .sev_norm %in% c("info", "note", "pass") ~ "NOTE",
          TRUE ~ toupper(as.character(severity %||% "NOTE"))
        ),
        metric = sprintf("[%s] %s", as.character(.sev_label), as.character(category %||% "policy")),
        value = as.character(message %||% "")
      ) %>%
      dplyr::select(section, metric, value)
  } else {
    policy_dq_tbl <- tibble(section = character(), metric = character(), value = character())
  }
  governance_tbl <- publish_policy$governance_rows %||% tibble()
  if (!is.data.frame(governance_tbl)) governance_tbl <- tibble()
  if (!all(c("metric", "value") %in% names(governance_tbl))) {
    governance_tbl <- tibble(metric = character(), value = character())
  }
  governance_tbl <- governance_tbl %>%
    mutate(
      section = "Governance",
      metric = as.character(metric),
      value = as.character(value)
    ) %>%
    dplyr::select(section, metric, value)

  data_quality_tbl <- bind_rows(
    metadata_tbl %>% mutate(section = "Run Metadata"),
    tibble(
      section = "Data Freshness",
      metric = c("Props freshness summary", "Stale rows summary"),
      value = c(dq$freshness_line, dq$stale_line)
    ),
    governance_tbl,
    policy_dq_tbl
  )

  coverage_by_game_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(publish_policy$coverage_by_game %||% tibble())))
  prop_cov <- results$prop_market_coverage %||% list()
  coverage_source_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(prop_cov$source_breakdown %||% tibble())))
  coverage_book_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(prop_cov$book_breakdown %||% tibble())))
  coverage_backfill_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(prop_cov$backfilled_by_source %||% tibble())))
  compat_report <- results$compatibility_report %||% publish_policy$compatibility_report %||% list(
    game_metrics = tibble(),
    side_mix_metrics = tibble(),
    baseline_stats = tibble()
  )
  compat_summary <- publish_policy$compatibility_summary %||% render_meta$compatibility_summary %||% list()
  compat_game_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(compat_report$game_metrics %||% tibble())))
  compat_side_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(compat_report$side_mix_metrics %||% tibble())))
  compat_base_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(compat_report$baseline_stats %||% tibble())))
  cov_num <- if (nrow(as_tibble(publish_policy$coverage_by_game %||% tibble())) > 0 &&
                 "required_complete" %in% names(as_tibble(publish_policy$coverage_by_game %||% tibble()))) {
    suppressWarnings(as.integer(sum(as.logical(as_tibble(publish_policy$coverage_by_game %||% tibble())$required_complete), na.rm = TRUE)))
  } else {
    NA_integer_
  }
  cov_den <- if (nrow(as_tibble(publish_policy$coverage_by_game %||% tibble())) > 0) {
    suppressWarnings(as.integer(nrow(as_tibble(publish_policy$coverage_by_game %||% tibble())))
    )
  } else {
    NA_integer_
  }
  cov_pct <- if (!is.na(cov_num) && !is.na(cov_den) && cov_den > 0) cov_num / cov_den else NA_real_
  coverage_summary_tbl <- tibble(
    metric = c(
      "Denominator definition",
      "Numerator definition",
      "Gate fraction",
      "Gate coverage",
      "Required player stats",
      "Backfilled rows total"
    ),
    value = c(
      "Non-live scheduled games in publish coverage_by_game.",
      "Games with required_complete=TRUE (required markets + primary book).",
      ifelse(!is.na(cov_num) && !is.na(cov_den), sprintf("%d/%d", cov_num, cov_den), "NA"),
      ifelse(!is.na(cov_pct), sprintf("%.1f%%", cov_pct * 100), "NA"),
      {
        req <- as.character(prop_cov$required_stats %||% c("points", "rebounds", "assists"))
        req <- req[!is.na(req) & nzchar(req)]
        ifelse(length(req) > 0, paste(req, collapse = ","), "points,rebounds,assists")
      },
      as.character(as.integer(prop_cov$backfilled_rows_total %||% 0L))
    )
  )
  runtime_stage_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(results$runtime_timing_table %||% tibble())))
  if (nrow(runtime_stage_tbl) > 0 && all(c("stage", "elapsed_sec") %in% names(runtime_stage_tbl))) {
    runtime_stage_tbl <- runtime_stage_tbl %>%
      mutate(
        elapsed_sec = suppressWarnings(as.numeric(elapsed_sec)),
        elapsed_sec = ifelse(is.finite(elapsed_sec), round(elapsed_sec, 3), NA_real_)
      ) %>%
      arrange(desc(elapsed_sec))
  }
  line_diag_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(results$line_reprice_diagnostics %||% tibble())))
  line_move <- render_meta$line_movement_summary %||% list()
  line_move_tbl <- tibble(
    metric = c(
      "Rows compared",
      "Mean delta line",
      "Mean absolute delta line",
      "Mean delta over odds",
      "Mean delta under odds",
      "Mean delta implied prob over",
      "EV sign flips",
      "Team rows updated/attempted",
      "Team rows unmatched"
    ),
    value = c(
      as.character(as.integer(line_move$rows_compared %||% 0L)),
      sprintf("%.4f", suppressWarnings(as.numeric(line_move$delta_line_mean %||% NA_real_))),
      sprintf("%.4f", suppressWarnings(as.numeric(line_move$delta_line_abs_mean %||% NA_real_))),
      sprintf("%.4f", suppressWarnings(as.numeric(line_move$delta_over_odds_mean %||% NA_real_))),
      sprintf("%.4f", suppressWarnings(as.numeric(line_move$delta_under_odds_mean %||% NA_real_))),
      sprintf("%.6f", suppressWarnings(as.numeric(line_move$delta_implied_prob_over_mean %||% NA_real_))),
      as.character(as.integer(line_move$ev_sign_flips %||% 0L)),
      sprintf(
        "%d/%d",
        as.integer(line_move$team_rows_updated %||% 0L),
        as.integer(line_move$team_rows_attempted %||% 0L)
      ),
      as.character(as.integer(line_move$team_rows_unmatched %||% 0L))
    )
  ) %>% .sanitize_unknown_strings()

  stats_bundle <- if (exists("build_statistics_panel_data", mode = "function")) {
    tryCatch(
      build_statistics_panel_data(
        results = results,
        run_date = run_date,
        preloaded_logs = results$shared_player_logs %||% results$player_logs %||% NULL
      ),
      error = function(e) {
        tibble_msg <- tibble(metric = "Statistics error", value = conditionMessage(e))
        list(details = tibble_msg, summary = tibble(), by_stat = tibble(), kfold = tibble(), anova = tibble(), ttest = tibble())
      }
    )
  } else {
    list(
      details = tibble(metric = "Statistics", value = "statistics_report.R not loaded"),
      summary = tibble(),
      by_stat = tibble(),
      kfold = tibble(),
      anova = tibble(),
      ttest = tibble()
    )
  }
  stats_details_tbl <- stats_bundle$details %||% tibble()
  stats_summary_tbl <- stats_bundle$summary %||% tibble()
  stats_by_stat_tbl <- stats_bundle$by_stat %||% tibble()
  stats_kfold_tbl <- stats_bundle$kfold %||% tibble()
  stats_anova_tbl <- stats_bundle$anova %||% tibble()
  stats_ttest_tbl <- stats_bundle$ttest %||% tibble()

  postgame_payload <- results$postgame_accuracy %||% list()
  if ((is.null(postgame_payload$status) || !nzchar(as.character(postgame_payload$status %||% ""))) &&
      exists("postgame_load_latest_accuracy_bundle", mode = "function")) {
    postgame_payload <- tryCatch(
      postgame_load_latest_accuracy_bundle(output_dir = dirname(output_path)),
      error = function(e) list(status = "unavailable", message = conditionMessage(e))
    )
  }
  postgame_status <- as.character(postgame_payload$status %||% "unavailable")
  postgame_message <- as.character(postgame_payload$message %||% "")
  postgame_run_date <- as.character(postgame_payload$run_date %||% NA_character_)
  postgame_low_accuracy <- isTRUE(postgame_payload$low_accuracy)
  postgame_summary_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(postgame_payload$summary %||% tibble())))
  postgame_diag_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(postgame_payload$diagnostics %||% tibble())))
  postgame_worst_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(postgame_payload$worst_misses %||% tibble())))

  ## Cumulative accuracy from backtest CSV (all resolved rows across all dates)
  cumulative_payload <- results$cumulative_accuracy %||% list()
  has_cumulative <- identical(as.character(cumulative_payload$status %||% ""), "cumulative") &&
    (as.integer(cumulative_payload$resolved_rows %||% 0L) > 0L)
  eval_stamp <- results$eval_latest_meta %||% list()
  eval_stamp_line <- {
    gen <- as.character((eval_stamp$generated_utc %||% render_meta$evaluation_generated_utc) %||% "")
    ew_start <- as.character((eval_stamp$eval_window_start %||% render_meta$evaluation_window_start) %||% "")
    ew_end <- as.character((eval_stamp$eval_window_end %||% render_meta$evaluation_window_end) %||% "")
    lag_days <- as.character((eval_stamp$lag_vs_latest_resolved_days %||% render_meta$evaluation_lag_vs_latest_resolved_days) %||% "")
    latest_res <- as.character((eval_stamp$latest_resolved_archive_date %||% render_meta$evaluation_latest_resolved_archive_date) %||% "")
    no_new_reason <- as.character((eval_stamp$no_new_resolved_rows_reason %||% render_meta$evaluation_no_new_resolved_rows_reason) %||% "")
    if (nzchar(gen) || nzchar(ew_start) || nzchar(ew_end) || nzchar(latest_res)) {
      paste0(
        "<div class=\"empty-state\">Evaluation refresh: ",
        .escape_html(ifelse(nzchar(gen), gen, "unavailable")),
        " | Window: ", .escape_html(ifelse(nzchar(ew_start) || nzchar(ew_end), sprintf("%s to %s", ew_start, ew_end), "unavailable")),
        " | Latest resolved archive date: ", .escape_html(ifelse(nzchar(latest_res), latest_res, "NA")),
        ifelse(nzchar(lag_days), paste0(" | Lag vs latest resolved (days): ", .escape_html(lag_days)), ""),
        ifelse(nzchar(no_new_reason), paste0(" | ", .escape_html(no_new_reason)), ""),
        "</div>"
      )
    } else {
      ""
    }
  }

  ## Use cumulative tables when available (preferred), fall back to single-day postgame
  if (has_cumulative) {
    postgame_model_comp_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$model_comparison %||% tibble())))
    postgame_model_paired_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$model_paired %||% tibble())))
    postgame_roi_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$roi_by_decile %||% tibble())))
    postgame_pk_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$precision_at_k %||% tibble())))
    cum_summary_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$cumulative_summary %||% tibble())))
    cum_trend_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$per_date_summary %||% tibble())))
    cum_detail_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$per_game_detail %||% tibble())))
    side_balance_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$side_balance_monitor %||% tibble())))
    side_cal_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$side_calibration_slices %||% tibble())))
    team_q_market_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$team_market_quality_by_market %||% tibble())))
    team_q_source_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$team_market_quality_by_source %||% tibble())))
    team_q_book_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$team_market_quality_by_book %||% tibble())))
    team_q_blockers_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(cumulative_payload$team_market_quality_blockers %||% tibble())))
  } else {
    postgame_model_comp_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(postgame_payload$model_comparison %||% tibble())))
    postgame_model_paired_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(postgame_payload$model_paired %||% tibble())))
    postgame_roi_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(postgame_payload$roi_by_decile %||% tibble())))
    postgame_pk_tbl <- .sanitize_unknown_strings(.strip_id_cols(as_tibble(postgame_payload$precision_at_k %||% tibble())))
    cum_summary_tbl <- tibble()
    cum_trend_tbl <- tibble()
    cum_detail_tbl <- tibble()
    side_balance_tbl <- tibble()
    side_cal_tbl <- tibble()
    team_q_market_tbl <- tibble()
    team_q_source_tbl <- tibble()
    team_q_book_tbl <- tibble()
    team_q_blockers_tbl <- tibble()
  }

  .pull_stats_summary_metric <- function(tbl, metric_name) {
    tt <- as_tibble(tbl %||% tibble())
    if (!all(c("metric", "value") %in% names(tt))) return(NA_real_)
    idx <- which(tolower(trimws(as.character(tt$metric))) == tolower(trimws(as.character(metric_name))))
    if (length(idx) < 1) return(NA_real_)
    suppressWarnings(as.numeric(tt$value[[idx[[1]]]]))
  }

  .fmt_delta <- function(x) {
    x <- suppressWarnings(as.numeric(x))
    if (!is.finite(x)) return(NA_character_)
    sprintf("%.6f", x)
  }

  cross_tab_accuracy_tbl <- tibble()
  cross_tab_note <- paste0(
    "<div class=\"empty-state\">Backtesting accuracy note: Statistics and Overall Accuracy now use the same resolved non-push walk-forward outcomes and published probability semantics (player rows prefer prob_over_recal; team rows prefer blended_prob_over). ",
    "Similarities should be close on Directional Accuracy, Brier, and LogLoss; differences usually come from display scope (Statistics = latest-file aggregate/by-stat diagnostics, Overall = cumulative trend, side monitor, and game-level detail).</div>"
  )
  stats_resolved_n <- .pull_stats_summary_metric(stats_summary_tbl, "Resolved outcomes")
  overall_resolved_n <- suppressWarnings(as.numeric(cumulative_payload$resolved_rows %||% NA_real_))
  if (isTRUE(has_cumulative) && nrow(cum_summary_tbl) > 0) {
    if ("stat_type" %in% names(cum_summary_tbl)) {
      overall_row <- cum_summary_tbl %>%
        mutate(.stat_type = tolower(as.character(stat_type))) %>%
        filter(.stat_type == "overall") %>%
        slice_head(n = 1)
    } else {
      overall_row <- tibble()
    }
    if (nrow(overall_row) > 0) {
      stat_acc <- .pull_stats_summary_metric(stats_summary_tbl, "Accuracy")
      stat_brier <- .pull_stats_summary_metric(stats_summary_tbl, "Brier score")
      stat_logloss <- .pull_stats_summary_metric(stats_summary_tbl, "Log loss")
      overall_acc <- suppressWarnings(as.numeric(overall_row$directional_accuracy[[1]]))
      overall_brier <- suppressWarnings(as.numeric(overall_row$brier[[1]]))
      overall_logloss <- suppressWarnings(as.numeric(overall_row$logloss[[1]]))
      cross_tab_accuracy_tbl <- tibble(
        metric = c("Directional Accuracy", "Brier", "LogLoss", "Resolved rows"),
        statistics_tab = c(stat_acc, stat_brier, stat_logloss, stats_resolved_n),
        overall_accuracy_tab = c(overall_acc, overall_brier, overall_logloss, overall_resolved_n),
        delta_stats_minus_overall = c(
          .fmt_delta(stat_acc - overall_acc),
          .fmt_delta(stat_brier - overall_brier),
          .fmt_delta(stat_logloss - overall_logloss),
          .fmt_delta(stats_resolved_n - overall_resolved_n)
        )
      )
    }
  }

  ## Build status line
  cum_status_line <- if (has_cumulative) {
    cum_as_of <- as.character(cumulative_payload$as_of_date %||% postgame_run_date %||% "")
    cum_resolved_through <- as.character(cumulative_payload$resolved_through_date %||% cumulative_payload$date_range[[2]] %||% "")
    cum_pending_suffix <- if (isTRUE(cumulative_payload$as_of_pending_row_appended)) {
      " | Trend includes pending row for current run date (unsettled/live games excluded from metrics)."
    } else {
      ""
    }
    sprintf(
      "<div class=\"empty-state\">Status: cumulative | %s resolved / %s total | Resolved window: %s to %s | As-of run date: %s | $/unit: %s | Today status: %s (%s)%s%s</div>",
      .escape_html(as.character(cumulative_payload$resolved_rows %||% 0L)),
      .escape_html(as.character(cumulative_payload$total_rows %||% 0L)),
      .escape_html(as.character(cumulative_payload$date_range[[1]] %||% "")),
      .escape_html(cum_resolved_through),
      .escape_html(cum_as_of),
      .escape_html(as.character(cumulative_payload$dollars_per_unit %||% NA_real_)),
      .escape_html(postgame_status),
      .escape_html(postgame_run_date %||% ""),
      ifelse(nzchar(postgame_message), paste0(" | ", .escape_html(postgame_message)), ""),
      .escape_html(cum_pending_suffix)
    )
  } else {
    sprintf(
      "<div class=\"empty-state\">Status: %s | Run date: %s | Low accuracy: %s%s</div>",
      .escape_html(postgame_status),
      .escape_html(postgame_run_date %||% ""),
      ifelse(postgame_low_accuracy, "true", "false"),
      ifelse(nzchar(postgame_message), paste0(" | ", .escape_html(postgame_message)), "")
    )
  }

  postgame_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Overall Accuracy Status</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search postgame summary\" oninput=\"filterScopedRows('postgame-summary-table', this.value)\"></div>",
    cum_status_line,
    eval_stamp_line,
    cross_tab_note,
    if (nrow(cross_tab_accuracy_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Cross-Tab Accuracy Consistency</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search consistency\" oninput=\"filterScopedRows('cross-tab-accuracy-overall-table', this.value)\"></div>",
        .render_df_table_html(cross_tab_accuracy_tbl, "cross-tab-accuracy-overall-table", "Statistics vs Overall Accuracy (same resolved non-push backtest base)")
      )
    } else {
      ""
    },
    "<div class=\"empty-state\">Overall Accuracy is resolved-only (walk-forward backtest + archived outcomes). Live/in-progress games are excluded until final results are recorded; the current date may appear as a pending carry-forward row with zero resolved props.</div>",
    ## Cumulative summary by stat (Brier, logloss, directional accuracy)
    if (has_cumulative && nrow(cum_summary_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Cumulative Summary</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search stats\" oninput=\"filterScopedRows('cum-summary-table', this.value)\"></div>",
        .render_df_table_html(cum_summary_tbl, "cum-summary-table", "Brier, LogLoss, Directional Accuracy, ECE, Calibration (All Resolved Dates)")
      )
    } else {
      ""
    },
    ## Single-day postgame summary (if available)
    if (nrow(postgame_summary_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Today's Accuracy Summary</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search today\" oninput=\"filterScopedRows('postgame-summary-table', this.value)\"></div>",
        .render_df_table_html(postgame_summary_tbl, "postgame-summary-table", "Today's Accuracy (ECE, MCE, Calibration, Sharpness)")
      )
    } else {
      ""
    },
    ## Accuracy trend by date
    if (has_cumulative && nrow(cum_trend_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Accuracy Trend by Date</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search dates\" oninput=\"filterScopedRows('cum-trend-table', this.value)\"></div>",
        .render_df_table_html(cum_trend_tbl, "cum-trend-table", "Daily Hit Rate, Profit/Loss, and Running Cumulative Accuracy")
      )
    } else {
      ""
    },
    if (has_cumulative && nrow(side_balance_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Side Balance Monitor (Player Props)</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search side monitor\" oninput=\"filterScopedRows('side-balance-table', this.value)\"></div>",
        .render_df_table_html(side_balance_tbl, "side-balance-table", "Resolved-only 7D/30D positive-EV counts and realized ROI by side (pushes excluded)")
      )
    } else {
      ""
    },
    if (has_cumulative && nrow(side_cal_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Side Calibration Slice (Player Props)</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search side calibration\" oninput=\"filterScopedRows('side-cal-table', this.value)\"></div>",
        .render_df_table_html(side_cal_tbl, "side-cal-table", "Calibration by side/stat/source/book (insufficient-n slices labeled deterministically)")
      )
    } else {
      ""
    },
    if (has_cumulative && (nrow(team_q_blockers_tbl) > 0 || nrow(team_q_market_tbl) > 0 || nrow(team_q_source_tbl) > 0 || nrow(team_q_book_tbl) > 0)) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Team Market Data Quality</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search team quality\" oninput=\"filterScopedRows('team-q-blockers-table', this.value)\"></div>",
        if (nrow(team_q_blockers_tbl) > 0) .render_df_table_html(team_q_blockers_tbl, "team-q-blockers-table", "Deterministic Team-Market Blockers") else "<div class=\"empty-state\">No team-market blockers.</div>",
        if (nrow(team_q_market_tbl) > 0) paste0(
          "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Resolved Rows by Team Market Type</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search market types\" oninput=\"filterScopedRows('team-q-market-table', this.value)\"></div>",
          .render_df_table_html(team_q_market_tbl, "team-q-market-table", "Resolved non-push team-market rows by market type")
        ) else "",
        if (nrow(team_q_source_tbl) > 0) paste0(
          "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Team Market Source Distribution</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search sources\" oninput=\"filterScopedRows('team-q-source-table', this.value)\"></div>",
          .render_df_table_html(team_q_source_tbl, "team-q-source-table", "Resolved team-market rows by source")
        ) else "",
        if (nrow(team_q_book_tbl) > 0) paste0(
          "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Team Market Book Distribution</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search books\" oninput=\"filterScopedRows('team-q-book-table', this.value)\"></div>",
          .render_df_table_html(team_q_book_tbl, "team-q-book-table", "Resolved team-market rows by normalized bookmaker")
        ) else ""
      )
    } else {
      ""
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Multi-Model Comparison</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search models\" oninput=\"filterScopedRows('postgame-model-comp-table', this.value)\"></div>",
    "<div class=\"empty-state\">Team-market headline evaluation uses published blended probabilities. Pre-blend team model probabilities are diagnostic-only and excluded from headline team metrics.</div>",
    if (nrow(postgame_model_comp_tbl) > 0) {
      .render_df_table_html(postgame_model_comp_tbl, "postgame-model-comp-table", "Raw vs Calibrated vs Blended vs Market")
    } else {
      "<div class=\"empty-state\">Model comparison available after resolved postgame accuracy with multi-model data.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Paired Statistical Tests</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search tests\" oninput=\"filterScopedRows('postgame-paired-table', this.value)\"></div>",
    if (nrow(postgame_model_paired_tbl) > 0) {
      .render_df_table_html(postgame_model_paired_tbl, "postgame-paired-table", "Bootstrap Paired LogLoss/Brier Comparisons")
    } else {
      "<div class=\"empty-state\">Paired tests available after resolved postgame accuracy with >= 20 rows.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">ROI by Edge Decile</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search deciles\" oninput=\"filterScopedRows('postgame-roi-table', this.value)\"></div>",
    if (nrow(postgame_roi_tbl) > 0) {
      .render_df_table_html(postgame_roi_tbl, "postgame-roi-table", "ROI by Model Edge Decile")
    } else {
      "<div class=\"empty-state\">ROI deciles available after resolved accuracy with odds data.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Precision@K</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search precision\" oninput=\"filterScopedRows('postgame-pk-table', this.value)\"></div>",
    if (nrow(postgame_pk_tbl) > 0) {
      .render_df_table_html(postgame_pk_tbl, "postgame-pk-table", "Precision at Top-K Most Confident Predictions")
    } else {
      "<div class=\"empty-state\">Precision@K available after resolved accuracy.</div>"
    },
    ## Game-by-game box score vs model (closed-loop verification)
    if (has_cumulative && nrow(cum_detail_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Game-by-Game Box Score vs Model</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search games\" oninput=\"filterScopedRows('cum-detail-table', this.value)\"></div>",
        .render_df_table_html(cum_detail_tbl, "cum-detail-table", "Model Prediction vs Actual Outcome (All Resolved Games, Most Recent 500)")
      )
    } else {
      ""
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">What Went Wrong?</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search diagnostics\" oninput=\"filterScopedRows('postgame-diagnostics-table', this.value)\"></div>",
    if (postgame_low_accuracy || nrow(postgame_diag_tbl) > 0) {
      .render_df_table_html(postgame_diag_tbl, "postgame-diagnostics-table", "Root-Cause Diagnostics")
    } else {
      "<div class=\"empty-state\">Diagnostics are available after resolved postgame accuracy.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Largest Misses</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search misses\" oninput=\"filterScopedRows('postgame-worst-table', this.value)\"></div>",
    .render_df_table_html(postgame_worst_tbl, "postgame-worst-table", "Top Absolute Errors")
  )

  statistics_html <- paste0(
    "<div class=\"panel-head\"><div class=\"panel-title\">Statistics Metadata</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search stats metadata\" oninput=\"filterScopedRows('stats-meta-table', this.value)\"></div>",
    .render_df_table_html(stats_details_tbl, "stats-meta-table", "Statistics Context"),
    cross_tab_note,
    if (nrow(cross_tab_accuracy_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Cross-Tab Accuracy Consistency</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search consistency\" oninput=\"filterScopedRows('cross-tab-accuracy-stats-table', this.value)\"></div>",
        .render_df_table_html(cross_tab_accuracy_tbl, "cross-tab-accuracy-stats-table", "Statistics vs Overall Accuracy (same resolved non-push backtest base)")
      )
    } else {
      ""
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Season Backtest Summary</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search summary\" oninput=\"filterScopedRows('stats-summary-table', this.value)\"></div>",
    .render_df_table_html(stats_summary_tbl, "stats-summary-table", "Backtest Accuracy and Calibration"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Backtest by Stat Type</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search stat metrics\" oninput=\"filterScopedRows('stats-by-stat-table', this.value)\"></div>",
    .render_df_table_html(stats_by_stat_tbl, "stats-by-stat-table", "Per-Stat Accuracy / Brier / LogLoss"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">K-Fold Diagnostics</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search folds\" oninput=\"filterScopedRows('stats-kfold-table', this.value)\"></div>",
    .render_df_table_html(stats_kfold_tbl, "stats-kfold-table", "Blocked K-Fold Metrics (Fold 0 = mean)"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">ANOVA Significance Tests</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search ANOVA\" oninput=\"filterScopedRows('stats-anova-table', this.value)\"></div>",
    .render_df_table_html(stats_anova_tbl, "stats-anova-table", "Variance and Significance on Player/Team Data"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">T-Test Significance Tests</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search t-tests\" oninput=\"filterScopedRows('stats-ttest-table', this.value)\"></div>",
    .render_df_table_html(stats_ttest_tbl, "stats-ttest-table", "Pairwise Significance Tests on Backtest/Log Splits")
  )

  methodology_html <- paste0(
    "<div class=\"method-block\">",
    "<h3>Methodology</h3>",
    "<p>Pregame: negative-binomial Monte Carlo over player stat distributions with shared pace latent factor and market-anchored shrinkage.</p>",
    "<p>Live in-game: remaining-time simulation from current score/time with pregame priors blended against observed production-to-date, then re-priced against current markets.</p>",
    "<p>Governance: devigged market probabilities, conservative Kelly staking, edge skepticism, stale-odds and data-quality flags.</p>",
    "<h4>Validation Summary</h4>",
    .render_df_table_html(validation$checks, "validation-table", "Runtime Validation Checks"),
    "</div>"
  )

  html <- paste0(
    "<!DOCTYPE html><html lang=\"en\"><head><meta charset=\"UTF-8\"/>",
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\"/>",
    "<title>NBA Latest Monte Carlo</title>",
    "<style>", .render_site_css("pregame"), .render_phase3_css(), "</style></head><body class=\"mode-pregame auto-theme\">",
    .render_colorbends_html("pregame", publish_state = publish_state),
    "<div class=\"shell\">",
    "<section class=\"header\">",
    "<div class=\"hero\"><div>",
    "<h1 class=\"title\">",
    .render_live_health_indicator(results$live_health),
    "NBA Latest Monte Carlo</h1>",
    "<div class=\"meta\">Single latest artifact (overwrite) | ", .escape_html(run_ts), " | Model ", .escape_html(model_hash), "</div>",
    "</div><div class=\"meta\">",
    "<div>Run Date: ", .escape_html(as.character(run_date)), "</div>",
    "<div>Publish: <span class=\"state-badge state-", .escape_html(publish_state), "\">State ", .escape_html(publish_state), "</span></div>",
    "<div>Execution ", ifelse(execution_enabled, "ON", "OFF"), " | Staking ", ifelse(staking_enabled, "ON", "OFF"), "</div>",
    "<button type=\"button\" id=\"theme-toggle-btn\" class=\"theme-toggle\">Dark Mode</button>",
    "</div></div>",
    if (isTRUE(meta_missing)) {
      "<div class=\"empty-state\" style=\"color:var(--bad);font-weight:600;\">Run metadata missing in results payload. UI rendered fail-closed (State C, execution OFF).</div>"
    } else "",
    "<div class=\"kpis\">",
    "<div class=\"kpi\"><div class=\"k\">Model Verdict</div><div class=\"v\">", .escape_html(model_verdict), "</div></div>",
    "<div class=\"kpi\"><div class=\"k\">Games</div><div class=\"v\">", n_games, "</div></div>",
    "<div class=\"kpi\"><div class=\"k\">Player Props</div><div class=\"v\">", nrow(player_table_non_live), "</div></div>",
    "<div class=\"kpi\"><div class=\"k\">Team Markets</div><div class=\"v\">", nrow(team_table_non_live), "</div></div>",
    "<div class=\"kpi\"><div class=\"k\">Live Rows</div><div class=\"v\">", nrow(live_table), "</div></div>",
    "<div class=\"kpi\"><div class=\"k\">Validation</div><div class=\"v\">", if (validation$ok) "PASS" else "FAIL", "</div></div>",
    "<div class=\"kpi\"><div class=\"k\">Publish</div><div class=\"v\"><span class=\"state-badge state-", .escape_html(publish_state), "\">State ", .escape_html(publish_state), "</span></div></div>",
    "<div class=\"kpi\"><div class=\"k\">Execution</div><div class=\"v\">", ifelse(execution_enabled, "ON", "OFF"), "</div></div>",
    "<div class=\"kpi\"><div class=\"k\">Staking</div><div class=\"v\">", ifelse(staking_enabled, "ON", "OFF"), "</div></div>",
    paste0(vapply(seq_len(nrow(model_verdict_tbl)), function(i) {
      paste0(
        "<div class=\"kpi\"><div class=\"k\">",
        .escape_html(model_verdict_tbl$gate[[i]]),
        "</div><div class=\"v\">",
        .escape_html(model_verdict_tbl$status[[i]]),
        "</div></div>"
      )
    }, character(1)), collapse = ""),
    "</div></section>",
    "<nav class=\"tabs\">",
    "<button type=\"button\" class=\"tab active\" data-panel=\"player-props\" onclick=\"switchTab(this,event)\">Player Props</button>",
    "<button type=\"button\" class=\"tab\" data-panel=\"team-markets\" onclick=\"switchTab(this,event)\">Team Markets</button>",
    "<button type=\"button\" class=\"tab\" data-panel=\"live-ingame\" onclick=\"switchTab(this,event)\">Live In-Game</button>",
    "<button type=\"button\" class=\"tab\" data-panel=\"postgame-accuracy\" onclick=\"switchTab(this,event)\">Overall Accuracy</button>",
    "<button type=\"button\" class=\"tab\" data-panel=\"data-quality\" onclick=\"switchTab(this,event)\">Data Quality</button>",
    "<button type=\"button\" class=\"tab\" data-panel=\"statistics\" onclick=\"switchTab(this,event)\">Statistics</button>",
    "<button type=\"button\" class=\"tab\" data-panel=\"methodology\" onclick=\"switchTab(this,event)\">Methodology</button>",
    "</nav>",

    ## Sprint 20: Prominent execution status banner ABOVE all panels
    if (!isTRUE(recommendations_enabled) || publish_state %in% c("B", "C")) {
      paste0(
        "<section class=\"execution-status-banner\" style=\"background:var(--surface,#1e1e1e);border:2px solid ",
        if (identical(publish_state, "C")) "var(--danger,#ff4444)" else "var(--warn,#ffa500)",
        ";border-radius:8px;padding:16px;margin:12px 0;\">",
        "<h3 style=\"margin:0 0 8px 0;color:",
        if (identical(publish_state, "C")) "var(--danger,#ff4444)" else "var(--warn,#ffa500)",
        ";font-size:1.1em;\">",
        sprintf("Publish State %s: %s", .escape_html(publish_state),
                if (identical(publish_state, "C")) "Structural Integrity Failure" else "Execution Disabled"),
        "</h3>",
        if (length(state_b_reasons) > 0) {
          paste0(
            "<ul style=\"margin:0;padding-left:20px;color:var(--fg,#e0e0e0);line-height:1.6;\">",
            paste0(vapply(state_b_reasons, function(r) {
              paste0("<li>", .escape_html(r), "</li>")
            }, character(1)), collapse = ""),
            "</ul>"
          )
        } else "",
        "<p style=\"margin:8px 0 0 0;opacity:0.7;font-size:0.85em;\">",
        "Stake columns show N/A. See Data Quality tab for full governance details.</p>",
        "</section>"
      )
    } else "",

    "<section id=\"player-props\" class=\"panel active\">",
    live_excluded_note,
    if (nrow(pregame_side_summary_tbl) > 0 || nrow(pregame_side_by_stat_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Pregame Side Balance Monitor</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search side monitor\" oninput=\"filterScopedRows('pregame-side-stat-table', this.value)\"></div>",
        "<div class=\"empty-state\">Current pregame slate diagnostic (unresolved). This monitors +EV over/under mix and stake distribution; it does not force side balancing.</div>",
        if (nrow(pregame_side_summary_tbl) > 0) .render_df_table_html(pregame_side_summary_tbl, "pregame-side-summary-table", "Current Slate Side Balance Summary (Top 25 recommendations + all positive-EV rows)") else "",
        if (nrow(pregame_side_by_stat_tbl) > 0) .render_df_table_html(pregame_side_by_stat_tbl, "pregame-side-stat-table", "Current Slate Side Balance by Stat Type") else ""
      )
    } else {
      ""
    },
    "<div class=\"panel-head\"><div class=\"panel-title\">Best Recommendations</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search recommendations\" oninput=\"filterScopedRows('best-recs-table', this.value)\"></div>",
    if (nzchar(best_recs_note)) sprintf("<div class=\"empty-state\">%s.</div>", .escape_html(best_recs_note)) else "",
    .render_df_table_html(.strip_id_cols(best_recs), "best-recs-table", "Curated Best Recommendations"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Player Props Table</div><button class=\"view-toggle\" onclick=\"toggleViewMode(this)\">Analytical</button><input class=\"panel-search\" type=\"text\" placeholder=\"Search player props\" oninput=\"filterScopedRows('player-props-table', this.value)\"></div>",
    .render_df_table_html(player_table_display, "player-props-table", "Player Prop Markets"),
    "</section>",

    "<section id=\"team-markets\" class=\"panel\">",
    if (nzchar(live_excluded_note)) live_excluded_note else "",
    "<div class=\"panel-head\"><div class=\"panel-title\">Team Markets</div><button class=\"view-toggle\" onclick=\"toggleViewMode(this)\">Analytical</button><input class=\"panel-search\" type=\"text\" placeholder=\"Search team markets\" oninput=\"filterScopedRows('team-markets-table', this.value)\"></div>",
    .render_df_table_html(team_table_display, "team-markets-table", "Spread / Total / Moneyline / Team Totals"),
    if (nrow(team_minutes_norm_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Team Minutes Normalization Diagnostic</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search normalization\" oninput=\"filterScopedRows('team-minutes-norm-table', this.value)\"></div>",
        "<div class=\"empty-state\">Team-market model remains player-simulation based. When summed projected player minutes exceed a plausible 240-minute team budget, aggregated team points are normalized before team-market pricing (player prop outputs are unchanged).</div>",
        .render_df_table_html(team_minutes_norm_tbl, "team-minutes-norm-table", "Per-game team-minute budget scaling used in team-market pricing")
      )
    } else {
      ""
    },
    "</section>",

    "<section id=\"live-ingame\" class=\"panel\">",
    if (length(live_parity_blockers) > 0) {
      paste0("<div class=\"empty-state\">Live odds parity gate active: ", .escape_html(paste(live_parity_blockers, collapse = " | ")), " Projection-only live tables shown below.</div>")
    } else "",
    "<div class=\"panel-head\"><div class=\"panel-title\">Live Team Projection</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search live team projections\" oninput=\"filterScopedRows('live-team-proj-main-table', this.value)\"></div>",
    if (nrow(live_team_projection_tbl) > 0) {
      .render_df_table_html(live_team_projection_tbl, "live-team-proj-main-table", "Projected team finals from current game state simulation")
    } else {
      "<div class=\"empty-state\">No live team projection rows available.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live Player Projection</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search live player projections\" oninput=\"filterScopedRows('live-player-proj-main-table', this.value)\"></div>",
    if (nrow(live_player_projection_tbl) > 0) {
      .render_df_table_html(live_player_projection_tbl, "live-player-proj-main-table", "Projected player stat finals (unresolved, simulation-only)")
    } else {
      "<div class=\"empty-state\">No live player projection rows available.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Live In-Game Odds Rows</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search live rows\" oninput=\"filterScopedRows('live-table', this.value)\"></div>",
    if (nrow(live_table_display) > 0) {
      .render_df_table_html(live_table_display, "live-table", "Live Simulation Outputs (current state -> final)")
    } else {
      {
        live_empty_msg <- if (length(live_parity_blockers) > 0) {
          paste0(
            "Live odds rows suppressed by parity gate. ",
            paste(live_parity_blockers, collapse = " | "),
            " See projection tables above."
          )
        } else {
          .live_empty_state_message(results)
        }
        sprintf("<div class=\"empty-state\">%s</div>", .escape_html(live_empty_msg))
      }
    },
    "</section>",

    "<section id=\"postgame-accuracy\" class=\"panel\">",
    postgame_html,
    "</section>",

    "<section id=\"data-quality\" class=\"panel\">",
    if (isTRUE(meta_missing)) "<div class=\"empty-state\" style=\"color:var(--bad);font-weight:600;\">Missing results$meta detected. Metadata panel is fail-closed.</div>" else "",
    "<div class=\"panel-head\"><div class=\"panel-title\">Run Metadata</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search metadata\" oninput=\"filterScopedRows('metadata-table', this.value)\"></div>",
    .render_df_table_html(metadata_tbl, "metadata-table", "Run Metadata"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Model Verdict Gates</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search verdict gates\" oninput=\"filterScopedRows('model-verdict-table', this.value)\"></div>",
    .render_df_table_html(model_verdict_tbl, "model-verdict-table", "Model Verdict: TRADE requires market-relative edge, calibration, CLV, ROI, probability validity, and fresh artifacts"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Freshness</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search freshness\" oninput=\"filterScopedRows('freshness-table', this.value)\"></div>",
    .render_df_table_html(freshness_tbl, "freshness-table", "Data Freshness"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Coverage Breakdown</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search coverage summary\" oninput=\"filterScopedRows('coverage-summary-table', this.value)\"></div>",
    .render_df_table_html(coverage_summary_tbl, "coverage-summary-table", "Publish Gate Coverage Definitions and Totals"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Coverage By Game</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search games\" oninput=\"filterScopedRows('coverage-game-table', this.value)\"></div>",
    if (nrow(coverage_by_game_tbl) > 0) {
      .render_df_table_html(coverage_by_game_tbl, "coverage-game-table", "Per-game required market completeness (publish-policy denominator scope)")
    } else {
      "<div class=\"empty-state\">No coverage-by-game rows available.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Prop Coverage by Source</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search sources\" oninput=\"filterScopedRows('coverage-source-table', this.value)\"></div>",
    if (nrow(coverage_source_tbl) > 0) {
      .render_df_table_html(coverage_source_tbl, "coverage-source-table", "Prop rows by source used in this run")
    } else {
      "<div class=\"empty-state\">No source coverage rows available.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Prop Coverage by Book</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search books\" oninput=\"filterScopedRows('coverage-book-table', this.value)\"></div>",
    if (nrow(coverage_book_tbl) > 0) {
      .render_df_table_html(coverage_book_tbl, "coverage-book-table", "Prop rows by normalized bookmaker")
    } else {
      "<div class=\"empty-state\">No bookmaker coverage rows available.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Supplement Backfill</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search backfill\" oninput=\"filterScopedRows('coverage-backfill-table', this.value)\"></div>",
    if (nrow(coverage_backfill_tbl) > 0) {
      .render_df_table_html(coverage_backfill_tbl, "coverage-backfill-table", "Rows added via deterministic prop supplement merge")
    } else {
      "<div class=\"empty-state\">No supplement backfill rows recorded for this run.</div>"
    },
    if (nzchar(as.character(compat_summary$message %||% ""))) {
      paste0("<div class=\"empty-state\">Compatibility summary: ", .escape_html(as.character(compat_summary$message)), "</div>")
    } else {
      ""
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Team/Player Compatibility</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search compatibility\" oninput=\"filterScopedRows('compatibility-game-table', this.value)\"></div>",
    if (nrow(compat_game_tbl) > 0) {
      .render_df_table_html(compat_game_tbl, "compatibility-game-table", "Per-game compatibility metrics (player aggregation vs team market line context)")
    } else {
      "<div class=\"empty-state\">No compatibility game metrics available for this run.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Compatibility Side-Mix Monitor</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search side mix\" oninput=\"filterScopedRows('compatibility-side-table', this.value)\"></div>",
    if (nrow(compat_side_tbl) > 0) {
      .render_df_table_html(compat_side_tbl, "compatibility-side-table", "Current side mix vs resolved lookback baseline (advisory, no forced balancing)")
    } else {
      "<div class=\"empty-state\">No compatibility side-mix diagnostics available.</div>"
    },
    if (nrow(compat_base_tbl) > 0) {
      paste0(
        "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Compatibility Baseline Stats</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search baseline stats\" oninput=\"filterScopedRows('compatibility-baseline-table', this.value)\"></div>",
        .render_df_table_html(compat_base_tbl, "compatibility-baseline-table", "Resolved walk-forward baseline used for adaptive compatibility diagnostics")
      )
    } else {
      ""
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Line Movement Summary</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search line movement\" oninput=\"filterScopedRows('line-move-summary-table', this.value)\"></div>",
    .render_df_table_html(line_move_tbl, "line-move-summary-table", "Two-stage repricing deltas and EV sign-flip diagnostics"),
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Line Reprice Diagnostics</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search repricing rows\" oninput=\"filterScopedRows('line-reprice-diagnostics-table', this.value)\"></div>",
    if (nrow(line_diag_tbl) > 0) {
      .render_df_table_html(line_diag_tbl, "line-reprice-diagnostics-table", "Row-level old vs refreshed line/odds/probability deltas")
    } else {
      "<div class=\"empty-state\">No line repricing diagnostics available for this run.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Runtime Stage Timings</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search runtime timings\" oninput=\"filterScopedRows('runtime-stage-table', this.value)\"></div>",
    if (nrow(runtime_stage_tbl) > 0) {
      .render_df_table_html(runtime_stage_tbl, "runtime-stage-table", "Stage elapsed seconds (run-day orchestration + score-phase telemetry)")
    } else {
      "<div class=\"empty-state\">No runtime stage timing rows available.</div>"
    },
    "<div class=\"panel-head\" style=\"margin-top:12px;\"><div class=\"panel-title\">Quality Notes</div><input class=\"panel-search\" type=\"text\" placeholder=\"Search quality notes\" oninput=\"filterScopedRows('dq-table', this.value)\"></div>",
    .render_df_table_html(data_quality_tbl, "dq-table", "Quality Notes"),
    "</section>",

    "<section id=\"statistics\" class=\"panel\">",
    statistics_html,
    "</section>",

    "<section id=\"methodology\" class=\"panel\">",
    methodology_html,
    "</section>",

    "<div class=\"foot\">Research output only. Betting carries risk and model uncertainty.</div>",
    "</div>",
    "<script>",
    "function activatePanelById(id){if(!id) return false;var panel=document.getElementById(id);if(!panel) return false;var btn=document.querySelector('.tab[data-panel=\"'+id+'\"]');document.querySelectorAll('.tab[data-panel]').forEach(function(t){t.classList.remove('active');});document.querySelectorAll('.panel').forEach(function(p){p.classList.remove('active');});if(btn){btn.classList.add('active');}panel.classList.add('active');return true;}",
    "function switchTab(btnOrEvt,evt){var btn=(btnOrEvt&&btnOrEvt.getAttribute)?btnOrEvt:((btnOrEvt&&btnOrEvt.currentTarget)?btnOrEvt.currentTarget:((evt&&evt.currentTarget)?evt.currentTarget:null));if(evt&&evt.preventDefault) evt.preventDefault();if(!btn) return false;var id=btn.getAttribute('data-panel');if(!activatePanelById(id)) return false;try{if(id&&window.location&&window.location.hash!==('#'+id)){history.replaceState(null,'','#'+id);}}catch(e){}return false;}",
    "function filterScopedRows(tableId, query){var q=(query||'').toLowerCase();var table=document.getElementById(tableId);if(!table) return;var rows=table.querySelectorAll('tbody tr');rows.forEach(function(r){var txt=r.textContent.toLowerCase();r.style.display=(txt.indexOf(q)>=0)?'':'none';});}",
    ## ISSUE 9: Persist sort direction per column (data-sort-dir stays on that th)
    "var sortState={};",
    "function sortTableByColumn(tableId, colIdx){",
    "var key=tableId+'_'+colIdx;",
    "var table=document.getElementById(tableId);if(!table) return;",
    "var tbody=table.querySelector('tbody');if(!tbody) return;",
    "var rows=Array.prototype.slice.call(tbody.querySelectorAll('tr'));",
    "var th=table.querySelectorAll('thead th')[colIdx];",
    "var type=(th && th.getAttribute('data-type'))||'str';",
    "var current=sortState[key]||'none';",
    "var next=(current==='asc')?'desc':'asc';",
    "sortState[key]=next;",
    "table.querySelectorAll('thead th').forEach(function(h){h.style.fontStyle='normal';});",
    "if(th){th.style.fontStyle=(next==='asc')?'italic':'normal';th.setAttribute('data-sort-dir', next);}",
    "rows.sort(function(a,b){",
    "var ca=a.children[colIdx];var cb=b.children[colIdx];",
    "var va=(ca && ca.getAttribute('data-sort'))||'';",
    "var vb=(cb && cb.getAttribute('data-sort'))||'';",
    "if(type==='num'){var na=parseFloat(va);var nb=parseFloat(vb);var aB=isNaN(na),bB=isNaN(nb);if(aB&&bB) return 0;if(aB) return 1;if(bB) return -1;return next==='asc'?(na-nb):(nb-na);}",
    "var sa=va.toString().toLowerCase();var sb=vb.toString().toLowerCase();",
    "if(sa<sb) return next==='asc'?-1:1;if(sa>sb) return next==='asc'?1:-1;return 0;",
    "});rows.forEach(function(r){tbody.appendChild(r);});}",
    ## Simple/Analytical view toggle with localStorage persistence
    "(function(){",
    "  var KEY='nba_view_mode';",
    "  var saved=null;try{saved=localStorage.getItem(KEY);}catch(e){}",
    "  if(saved==='analytical'){document.body.classList.remove('view-simple');}",
    "  else{document.body.classList.add('view-simple');}",
    "  window.toggleViewMode=function(btn){",
    "    var isSimple=document.body.classList.toggle('view-simple');",
    "    var btns=document.querySelectorAll('.view-toggle');",
    "    btns.forEach(function(b){",
    "      b.textContent=isSimple?'Analytical':'Simple';",
    "      if(isSimple){b.classList.remove('active');}else{b.classList.add('active');}",
    "    });",
    "    try{localStorage.setItem(KEY,isSimple?'simple':'analytical');}catch(e){}",
    "  };",
    "  document.addEventListener('DOMContentLoaded',function(){",
    "    var isSimple=document.body.classList.contains('view-simple');",
    "    var btns=document.querySelectorAll('.view-toggle');",
    "    btns.forEach(function(b){",
    "      b.textContent=isSimple?'Analytical':'Simple';",
    "      if(!isSimple){b.classList.add('active');}",
    "    });",
    "  });",
    "})();",
    "document.addEventListener('DOMContentLoaded',function(){var h=(window.location&&window.location.hash)?window.location.hash.replace(/^#/,''):'';if(h){activatePanelById(h);}});",
    "</script></body></html>"
  )

  writeLines(html, output_path, useBytes = TRUE)
  message(sprintf("Latest report saved to: %s", output_path))
  invisible(list(full = output_path, recommendations = output_path, teams = output_path))
}
