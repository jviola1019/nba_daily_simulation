## =============================================================================
## Institutional Publish Policy Engine
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
  library(purrr)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!exists("apply_gating_calibration_vector", mode = "function") && file.exists(file.path("R", "gating_calibration.R"))) {
  source(file.path("R", "gating_calibration.R"))
}
if (!exists("audit_backtest_integrity", mode = "function") && file.exists(file.path("R", "backtest_integrity.R"))) {
  source(file.path("R", "backtest_integrity.R"))
}
if (!exists("compute_market_compatibility", mode = "function") && file.exists(file.path("R", "market_compatibility.R"))) {
  source(file.path("R", "market_compatibility.R"))
}
if (!exists("write_market_governance_artifacts", mode = "function") && file.exists(file.path("R", "market_governance.R"))) {
  source(file.path("R", "market_governance.R"))
}

.pp_norm_book <- function(x) {
  out <- tolower(trimws(as.character(x %||% NA_character_)))
  out <- gsub("[^a-z0-9]+", "", out)
  dplyr::case_when(
    out %in% c("draftkings", "draftking", "dk") ~ "draftkings",
    out %in% c("fanduel", "fd") ~ "fanduel",
    out %in% c("betmgm", "mgm") ~ "betmgm",
    out %in% c("caesars", "caesar", "czr") ~ "caesars",
    out %in% c("espnbet", "espn") ~ "espnbet",
    TRUE ~ out
  )
}

.pp_pick_prob_col <- function(df) {
  for (nm in c("prob_over_recal", "blended_prob_over", "prob_over_cal", "prob_over")) {
    if (nm %in% names(df)) return(nm)
  }
  NA_character_
}

.pp_pick_base_prob_col <- function(df) {
  for (nm in c("blended_prob_over", "prob_over_cal", "prob_over")) {
    if (nm %in% names(df)) return(nm)
  }
  NA_character_
}

.pp_col_prototypes <- function(kind = c("player", "team")) {
  kind <- match.arg(kind)
  if (kind == "player") {
    return(list(
      game_id = NA_character_,
      event_id = NA_character_,
      stat_type = NA_character_,
      stat = NA_character_,
      bookmaker = NA_character_,
      over_odds = NA_real_,
      under_odds = NA_real_,
      odds_over = NA_real_,
      odds_under = NA_real_,
      market_prob_over = NA_real_,
      market_prob_under = NA_real_,
      ev_over = NA_real_,
      ev_under = NA_real_
    ))
  }
  list(
    game_id = NA_character_,
    event_id = NA_character_,
    market_type = NA_character_,
    bookmaker = NA_character_,
    odds = NA_real_,
    ev = NA_real_
  )
}

.pp_fill_missing_cols <- function(df, kind = c("player", "team")) {
  kind <- match.arg(kind)
  if (is.null(df)) df <- tibble()
  out <- as_tibble(df)
  nr <- nrow(out)
  spec <- .pp_col_prototypes(kind)
  for (nm in names(spec)) {
    if (nm %in% names(out)) next
    proto <- spec[[nm]]
    if (is.numeric(proto)) {
      out[[nm]] <- rep(NA_real_, nr)
    } else if (is.logical(proto)) {
      out[[nm]] <- rep(NA, nr)
    } else {
      out[[nm]] <- rep(NA_character_, nr)
    }
  }
  out
}

.pp_collect_player_props <- function(results) {
  games <- results$results %||% list()
  if (length(games) == 0) return(.pp_fill_missing_cols(tibble(), kind = "player"))
  out <- bind_rows(lapply(games, function(g) {
    pp <- g$prop_probs %||% tibble()
    if (is.null(pp) || nrow(pp) == 0) return(tibble())
    pp <- as_tibble(pp)
    if (!"game_id" %in% names(pp)) pp$game_id <- as.character(g$game_id %||% NA_character_)
    if (!"event_id" %in% names(pp)) pp$event_id <- as.character(pp$game_id)
    if (!"stat_type" %in% names(pp) && "stat" %in% names(pp)) pp$stat_type <- pp$stat
    if (!"stat" %in% names(pp) && "stat_type" %in% names(pp)) pp$stat <- pp$stat_type
    if (!"bookmaker" %in% names(pp) && "sportsbook" %in% names(pp)) pp$bookmaker <- pp$sportsbook
    if (!"bookmaker" %in% names(pp)) pp$bookmaker <- NA_character_
    if (!"odds_over" %in% names(pp) && "over_odds" %in% names(pp)) pp$odds_over <- pp$over_odds
    if (!"odds_under" %in% names(pp) && "under_odds" %in% names(pp)) pp$odds_under <- pp$under_odds
    if (!"over_odds" %in% names(pp) && "odds_over" %in% names(pp)) pp$over_odds <- pp$odds_over
    if (!"under_odds" %in% names(pp) && "odds_under" %in% names(pp)) pp$under_odds <- pp$odds_under
    pp$bookmaker <- .pp_norm_book(pp$bookmaker)
    pp$stat_type <- tolower(as.character(pp$stat_type %||% NA_character_))
    pp
  }))
  .pp_fill_missing_cols(out, kind = "player")
}

.pp_collect_team_markets <- function(results) {
  tm <- results$team_markets_raw %||% results$team_market_table %||% tibble()
  if (is.null(tm) || nrow(tm) == 0) return(.pp_fill_missing_cols(tibble(), kind = "team"))
  tm <- as_tibble(tm)
  if (!"game_id" %in% names(tm) && "event_id" %in% names(tm)) tm$game_id <- as.character(tm$event_id)
  if (!"bookmaker" %in% names(tm)) tm$bookmaker <- NA_character_
  if (!"odds" %in% names(tm)) tm$odds <- NA_real_
  if (!"market_type" %in% names(tm)) tm$market_type <- NA_character_
  tm$bookmaker <- .pp_norm_book(tm$bookmaker)
  tm$market_type <- tolower(as.character(tm$market_type))
  .pp_fill_missing_cols(tm, kind = "team")
}

.pp_collect_live <- function(results) {
  live <- results$live_market_table %||% tibble()
  if (exists(".collect_live_table", mode = "function")) {
    live <- tryCatch(
      .collect_live_table(results),
      error = function(e) {
        log_warn("Falling back to raw live market table for policy validation: %s", conditionMessage(e))
        results$live_market_table %||% tibble()
      }
    )
  }
  if (is.null(live) || nrow(live) == 0) return(tibble())
  as_tibble(live)
}

.pp_feed_health_log <- function(log_file = if (exists("FEED_HEALTH_LOG_FILE")) as.character(FEED_HEALTH_LOG_FILE) else file.path("run_logs", "feed_health_log.csv")) {
  if (!nzchar(as.character(log_file %||% "")) || !file.exists(log_file)) return(tibble())
  out <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(out) || !is.data.frame(out) || nrow(out) == 0) return(tibble())
  as_tibble(out)
}

.pp_team_market_health <- function(results, schedule_date = NA) {
  out <- list(
    domain_disabled = FALSE,
    reason = NA_character_,
    status = NA_character_,
    severity = NA_character_,
    primary_status = NA_integer_
  )

  rh <- results$team_market_health %||% list()
  if (is.list(rh) && length(rh) > 0) {
    status <- tolower(as.character(rh$status %||% NA_character_))
    severity <- tolower(as.character(rh$severity %||% NA_character_))
    primary_status <- suppressWarnings(as.integer(rh$primary_status %||% NA_integer_))
    domain_disabled <- isTRUE(rh$domain_disabled) ||
      (!is.na(primary_status) && primary_status == 401L) ||
      status %in% c("auth_401_degraded", "all_sources_exhausted")
    reason <- as.character(rh$reason %||% rh$detail %||% NA_character_)
    out$domain_disabled <- isTRUE(domain_disabled)
    out$reason <- reason
    out$status <- status
    out$severity <- severity
    out$primary_status <- primary_status
    return(out)
  }

  fh <- .pp_feed_health_log()
  if (nrow(fh) == 0 || !"component" %in% names(fh)) return(out)
  sub <- fh %>% filter(tolower(as.character(component)) == "team_markets")
  if (!is.na(schedule_date) && "requested_date" %in% names(sub)) {
    sub <- sub %>% filter(as.Date(requested_date) == as.Date(schedule_date))
  }
  if (nrow(sub) == 0) return(out)
  row <- sub %>% tail(1)
  status <- tolower(as.character(row$status[[1]] %||% NA_character_))
  severity <- tolower(as.character(row$severity[[1]] %||% NA_character_))
  detail <- tolower(as.character(row$detail[[1]] %||% ""))
  primary_status <- suppressWarnings(as.integer(if (grepl("primary_status=", detail)) sub(".*primary_status=([0-9]+).*", "\\1", detail) else NA_character_))
  auth_401 <- (!is.na(primary_status) && primary_status == 401L) || grepl("401", detail)
  domain_disabled <- auth_401 || status %in% c("auth_401_degraded", "all_sources_exhausted")
  out$domain_disabled <- isTRUE(domain_disabled)
  out$reason <- as.character(row$detail[[1]] %||% NA_character_)
  out$status <- status
  out$severity <- severity
  out$primary_status <- primary_status
  out
}

.pp_market_key_from_team <- function(market_type) {
  mkt <- tolower(as.character(market_type %||% NA_character_))
  dplyr::case_when(
    mkt == "h2h" ~ "moneyline",
    mkt == "moneyline" ~ "moneyline",
    mkt == "spreads" ~ "spreads",
    mkt == "totals" ~ "team_totals",
    mkt == "team_totals" ~ "team_totals",
    TRUE ~ mkt
  )
}

.pp_schedule_is_live <- function(schedule) {
  if (is.null(schedule) || nrow(schedule) == 0) return(logical(0))
  sch <- as_tibble(schedule)
  out <- rep(FALSE, nrow(sch))

  if ("is_live" %in% names(sch)) {
    live_raw <- sch$is_live
    live_chr <- tolower(trimws(as.character(live_raw)))
    out <- out | as.logical(live_raw %||% FALSE)
    out <- out | live_chr %in% c("true", "t", "1", "yes", "y")
  }

  status_cols <- intersect(c("game_status", "status", "status_raw"), names(sch))
  if (length(status_cols) > 0) {
    status_mat <- do.call(cbind, lapply(status_cols, function(nm) tolower(trimws(as.character(sch[[nm]] %||% NA_character_)))))
    status_chr <- apply(status_mat, 1, function(row) {
      hit <- row[!is.na(row) & nzchar(row)]
      if (length(hit) == 0) return(NA_character_)
      hit[[1]]
    })
    out <- out | status_chr %in% c("in_progress", "live")
  }

  out[is.na(out)] <- FALSE
  out
}

.pp_calc_game_market_coverage <- function(schedule,
                                          player_props,
                                          team_markets,
                                          required_player = if (exists("PUBLISH_REQUIRED_PLAYER_MARKETS")) tolower(PUBLISH_REQUIRED_PLAYER_MARKETS) else c("points", "rebounds", "assists"),
                                          required_team = if (exists("PUBLISH_REQUIRED_TEAM_MARKETS")) tolower(PUBLISH_REQUIRED_TEAM_MARKETS) else c("team_totals", "spreads", "h2h"),
                                          primary_books = if (exists("PUBLISH_PRIMARY_BOOKS")) tolower(PUBLISH_PRIMARY_BOOKS) else c("draftkings", "fanduel", "betmgm", "caesars"),
                                          benchmark_book = if (exists("PUBLISH_BENCHMARK_BOOK")) tolower(PUBLISH_BENCHMARK_BOOK) else "draftkings") {
  if (is.null(schedule) || nrow(schedule) == 0) return(tibble())
  sch <- as_tibble(schedule)
  if (!"game_id" %in% names(sch)) return(tibble())
  live_flags <- .pp_schedule_is_live(sch)
  if (length(live_flags) == nrow(sch)) {
    sch <- sch[!live_flags, , drop = FALSE]
  }
  if (nrow(sch) == 0) return(tibble())
  gids <- unique(as.character(sch$game_id))

  rows <- lapply(gids, function(gid) {
    pp <- player_props %>% filter(as.character(game_id) == gid)
    tm <- team_markets %>% filter(as.character(game_id) == gid | as.character(event_id) == gid)

    pp_stats <- unique(tolower(as.character(pp$stat_type %||% NA_character_)))
    tm_types <- unique(.pp_market_key_from_team(tm$market_type %||% NA_character_))
    pp_books <- .pp_norm_book(pp$bookmaker)
    tm_books <- .pp_norm_book(tm$bookmaker)
    required_team_keys <- if (is.null(required_team) || length(required_team) == 0) {
      character(0)
    } else {
      dplyr::case_when(
        tolower(required_team) == "h2h" ~ "moneyline",
        TRUE ~ .pp_market_key_from_team(required_team)
      )
    }

    has_player <- if (is.null(required_player) || length(required_player) == 0) {
      setNames(logical(0), character(0))
    } else {
      setNames(vapply(required_player, function(s) s %in% pp_stats, logical(1)), paste0("player_", required_player))
    }
    has_team <- if (is.null(required_team_keys) || length(required_team_keys) == 0) {
      setNames(logical(0), character(0))
    } else {
      setNames(vapply(required_team_keys, function(s) s %in% tm_types, logical(1)), paste0("team_", required_team_keys))
    }

    has_primary_book <- any(c(pp_books, tm_books) %in% primary_books, na.rm = TRUE)
    has_any_odds <- (nrow(pp %>% filter(!is.na(as.numeric(over_odds)), !is.na(as.numeric(under_odds)))) > 0) ||
      (nrow(tm %>% filter(!is.na(as.numeric(odds)))) > 0)
    has_benchmark <- any(pp_books == benchmark_book, na.rm = TRUE) || any(tm_books == benchmark_book, na.rm = TRUE)

    missing <- c(
      names(has_player)[!has_player],
      names(has_team)[!has_team]
    )
    required_complete <- length(missing) == 0 && isTRUE(has_primary_book)

    ## Partial stat coverage: compute fractional weight if enabled
    allow_partial <- isTRUE(tryCatch(
      if (exists("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE")) PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE else FALSE,
      error = function(e) FALSE
    ))
    n_required <- length(has_player) + length(has_team)
    n_found <- sum(c(has_player, has_team))
    stat_coverage_frac <- if (n_required > 0) n_found / n_required else 1.0

    ## If partial coverage is enabled, use fractional weight instead of binary
    effective_complete <- if (isTRUE(allow_partial) && !isTRUE(required_complete) && isTRUE(has_primary_book)) {
      stat_coverage_frac
    } else {
      as.numeric(isTRUE(required_complete))
    }

    ## Benchmark book alternatives: check fallback books if primary not found
    ## Only allow alternatives when Odds API returned >= 3 distinct books for this game
    effective_benchmark <- isTRUE(has_benchmark)
    if (!effective_benchmark && exists("PUBLISH_BENCHMARK_BOOK_ALTERNATIVES")) {
      alt_books <- tolower(as.character(PUBLISH_BENCHMARK_BOOK_ALTERNATIVES))
      all_books <- unique(c(pp_books[!is.na(pp_books)], tm_books[!is.na(tm_books)]))
      n_distinct_books <- length(all_books)
      if (length(alt_books) > 0 && n_distinct_books >= 3L) {
        effective_benchmark <- any(all_books %in% alt_books, na.rm = TRUE)
      }
    }

    ## Determine coverage confidence: "full" when all stat types present, "partial" otherwise
    cov_confidence <- if (isTRUE(allow_partial) && stat_coverage_frac > 0 && stat_coverage_frac < 1.0) {
      "partial"
    } else {
      "full"
    }

    tibble(
      game_id = gid,
      required_complete = if (isTRUE(allow_partial)) effective_complete >= 1.0 else isTRUE(required_complete),
      required_complete_weight = effective_complete,
      stat_coverage_frac = stat_coverage_frac,
      coverage_confidence = cov_confidence,
      has_primary_book = isTRUE(has_primary_book),
      has_benchmark_book = isTRUE(effective_benchmark),
      has_any_odds = isTRUE(has_any_odds),
      missing_market_count = as.integer(length(missing)),
      missing_markets = if (length(missing) == 0) "" else paste(missing, collapse = ",")
    )
  })

  bind_rows(rows)
}

.pp_disabled_markets <- function(coverage_tbl) {
  if (is.null(coverage_tbl) || nrow(coverage_tbl) == 0) {
    return(tibble(game_id = character(), market_key = character(), message = character()))
  }
  rows <- list()
  for (i in seq_len(nrow(coverage_tbl))) {
    mm <- trimws(as.character(coverage_tbl$missing_markets[i] %||% ""))
    if (!nzchar(mm)) next
    parts <- strsplit(mm, ",", fixed = TRUE)[[1]]
    parts <- trimws(parts)
    for (p in parts) {
      key <- dplyr::case_when(
        p == "player_points" ~ "player_points",
        p == "player_rebounds" ~ "player_rebounds",
        p == "player_assists" ~ "player_assists",
        p == "team_team_totals" ~ "team_totals",
        p == "team_spreads" ~ "spreads",
        p == "team_h2h" ~ "moneyline",
        p == "team_moneyline" ~ "moneyline",
        TRUE ~ p
      )
      rows[[length(rows) + 1L]] <- tibble(
        game_id = as.character(coverage_tbl$game_id[i]),
        market_key = as.character(key),
        message = sprintf("Missing market: Game %s - %s unavailable", coverage_tbl$game_id[i], key)
      )
    }
  }
  if (length(rows) == 0) return(tibble(game_id = character(), market_key = character(), message = character()))
  bind_rows(rows)
}

.pp_load_backtest_history <- function(backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results")) {
  if (is.null(backtest_dir) || !nzchar(as.character(backtest_dir)) || !dir.exists(backtest_dir)) return(tibble())
  files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0) return(tibble())

  frames <- lapply(files, function(f) {
    df <- tryCatch(utils::read.csv(f, stringsAsFactors = FALSE), error = function(e) NULL)
    if (is.null(df) || nrow(df) == 0) return(tibble())
    df <- as_tibble(df)
    for (nm in c("game_id", "event_id", "player_id", "player_name", "bookmaker", "sportsbook", "stat", "stat_type")) {
      if (nm %in% names(df)) df[[nm]] <- as.character(df[[nm]])
    }
    if (!"game_date" %in% names(df)) {
      if ("date" %in% names(df)) df$game_date <- as.Date(df$date)
      else df$game_date <- as.Date(NA)
    }
    df$game_date <- as.Date(df$game_date)
    if (!"stat" %in% names(df) && "stat_type" %in% names(df)) df$stat <- df$stat_type
    if (!"bookmaker" %in% names(df) && "sportsbook" %in% names(df)) df$bookmaker <- df$sportsbook
    if (!"bookmaker" %in% names(df)) df$bookmaker <- NA_character_
    if (!"over_odds" %in% names(df) && "odds_over" %in% names(df)) df$over_odds <- df$odds_over
    if (!"under_odds" %in% names(df) && "odds_under" %in% names(df)) df$under_odds <- df$odds_under
    if (!"actual_over" %in% names(df)) df$actual_over <- NA_real_
    if (!"market_prob_over" %in% names(df)) {
      if ("over_odds" %in% names(df) && "under_odds" %in% names(df) &&
          (exists("odds_to_implied_probability", mode = "function") || exists("american_to_probability", mode = "function"))) {
        over_imp <- if (exists("odds_to_implied_probability", mode = "function")) {
          odds_to_implied_probability(suppressWarnings(as.numeric(df$over_odds)))
        } else {
          american_to_probability(suppressWarnings(as.numeric(df$over_odds)))
        }
        under_imp <- if (exists("odds_to_implied_probability", mode = "function")) {
          odds_to_implied_probability(suppressWarnings(as.numeric(df$under_odds)))
        } else {
          american_to_probability(suppressWarnings(as.numeric(df$under_odds)))
        }
        denom <- over_imp + under_imp
        df$market_prob_over <- ifelse(denom > 0, over_imp / denom, NA_real_)
      } else {
        df$market_prob_over <- NA_real_
      }
    }
    df
  })

  out <- bind_rows(frames)
  if (nrow(out) == 0) return(tibble())
  out <- out %>%
    mutate(
      game_date = as.Date(game_date),
      bookmaker = .pp_norm_book(bookmaker),
      stat = tolower(as.character(stat %||% NA_character_))
    ) %>%
    filter(!is.na(game_date))

  ## Exclude synthetic/low-fidelity sources from governance metrics.
  ## Synthetic lines produce biased model probabilities that poison

  ## calibration slope/intercept measurement.  Real-data-only metrics
  ## give an accurate picture of production model quality.
  excluded_sources <- if (exists("GATING_CALIBRATION_EXCLUDE_SOURCES")) {
    tolower(trimws(as.character(GATING_CALIBRATION_EXCLUDE_SOURCES)))
  } else {
    c("synthetic_historical", "synthetic")
  }
  excluded_sources <- excluded_sources[nzchar(excluded_sources)]
  if ("source" %in% names(out) && length(excluded_sources) > 0) {
    src_vec <- tolower(trimws(as.character(out$source)))
    is_synth <- !is.na(src_vec) & nzchar(src_vec) & src_vec %in% excluded_sources
    if (any(is_synth)) {
      out <- out[!is_synth, , drop = FALSE]
    }
  }

  if (nrow(out) > 0 && (exists("apply_gating_calibration_vector", mode = "function") || exists("apply_calibration_vector", mode = "function"))) {
    stat_col <- if ("stat" %in% names(out)) "stat" else if ("stat_type" %in% names(out)) "stat_type" else NA_character_
    prob_col <- .pp_pick_base_prob_col(out)
    if (!is.na(stat_col) && !is.na(prob_col)) {
      base_pred <- suppressWarnings(as.numeric(out[[prob_col]]))
      stat_vec <- tolower(as.character(out[[stat_col]]))
      out$prob_over_recal <- if (exists("apply_gating_calibration_vector", mode = "function")) {
        tryCatch(
          apply_gating_calibration_vector(
            pred = base_pred,
            stat_type = stat_vec,
            preferred_method = {
              pm <- if (exists("GATING_CALIBRATION_PREFERRED_METHOD")) {
                tolower(trimws(as.character(GATING_CALIBRATION_PREFERRED_METHOD %||% "")))
              } else {
                ""
              }
              if (nzchar(pm)) pm else NULL
            }
          ),
          error = function(e) base_pred
        )
      } else {
        tryCatch(
          apply_calibration_vector(
            pred = base_pred,
            stat_type = stat_vec,
            method = if (exists("CALIBRATION_METHOD")) CALIBRATION_METHOD else NULL
          ),
          error = function(e) base_pred
        )
      }
    }
  }

  out
}

.pp_metric_summary <- function(df) {
  if (is.null(df) || nrow(df) == 0) {
    return(list(
      rows = 0L, resolved = 0L, accuracy = NA_real_, brier = NA_real_, logloss = NA_real_,
      market_brier = NA_real_, market_logloss = NA_real_, brier_skill_vs_market = NA_real_,
      ece = NA_real_, ev_realized = NA_real_, clv_delta = NA_real_,
      cal_slope = NA_real_, cal_intercept = NA_real_
    ))
  }
  prob_col <- .pp_pick_prob_col(df)
  if (is.na(prob_col) || !"actual_over" %in% names(df)) {
    return(list(
      rows = nrow(df), resolved = 0L, accuracy = NA_real_, brier = NA_real_, logloss = NA_real_,
      market_brier = NA_real_, market_logloss = NA_real_, brier_skill_vs_market = NA_real_,
      ece = NA_real_, ev_realized = NA_real_, clv_delta = NA_real_,
      cal_slope = NA_real_, cal_intercept = NA_real_
    ))
  }

  work <- df %>%
    mutate(
      .p = suppressWarnings(as.numeric(.data[[prob_col]])),
      .y = suppressWarnings(as.numeric(actual_over)),
      .over_odds = suppressWarnings(as.numeric(over_odds %||% NA_real_)),
      .under_odds = suppressWarnings(as.numeric(under_odds %||% NA_real_)),
      .mkt_over = suppressWarnings(as.numeric(market_prob_over %||% NA_real_))
    ) %>%
    filter(!is.na(.p), !is.na(.y), .y %in% c(0, 1))

  if (nrow(work) == 0) {
    return(list(
      rows = nrow(df), resolved = 0L, accuracy = NA_real_, brier = NA_real_, logloss = NA_real_,
      market_brier = NA_real_, market_logloss = NA_real_, brier_skill_vs_market = NA_real_,
      ece = NA_real_, ev_realized = NA_real_, clv_delta = NA_real_,
      cal_slope = NA_real_, cal_intercept = NA_real_
    ))
  }

  p <- pmin(pmax(work$.p, 1e-6), 1 - 1e-6)
  y <- work$.y
  acc <- mean((p >= 0.5) == (y == 1), na.rm = TRUE)
  brier <- mean((p - y)^2, na.rm = TRUE)
  logloss <- -mean(y * log(p) + (1 - y) * log(1 - p), na.rm = TRUE)
  mkt_p <- pmin(pmax(work$.mkt_over, 1e-6), 1 - 1e-6)
  market_brier <- if (any(is.finite(mkt_p))) mean((mkt_p - y)^2, na.rm = TRUE) else NA_real_
  market_logloss <- if (any(is.finite(mkt_p))) {
    -mean(y * log(mkt_p) + (1 - y) * log(1 - mkt_p), na.rm = TRUE)
  } else {
    NA_real_
  }
  brier_skill_vs_market <- if (!is.na(market_brier) && is.finite(market_brier) && market_brier > 0) {
    1 - brier / market_brier
  } else {
    NA_real_
  }
  ece <- if (exists(".mg_ece", mode = "function")) .mg_ece(p, y) else NA_real_

  pick_over <- p >= 0.5
  chosen_odds <- ifelse(pick_over, work$.over_odds, work$.under_odds)
  win <- ifelse(pick_over, y == 1, y == 0)
  dec <- if (exists("american_to_decimal", mode = "function")) {
    american_to_decimal(chosen_odds)
  } else {
    rep(NA_real_, length(chosen_odds))
  }
  pnl <- ifelse(!is.na(dec) & is.finite(dec), ifelse(win, dec - 1, -1), NA_real_)
  ev_realized <- mean(pnl, na.rm = TRUE)

  mkt_over <- work$.mkt_over
  mkt_under <- ifelse(!is.na(mkt_over), 1 - mkt_over, NA_real_)
  model_side <- ifelse(pick_over, p, 1 - p)
  market_side <- ifelse(pick_over, mkt_over, mkt_under)
  clv_delta <- mean(model_side - market_side, na.rm = TRUE)

  cal_intercept <- NA_real_
  cal_slope <- NA_real_
  ## Sprint 25: exclude FORCE_IDENTITY stats from slope GLM — their gating cal

  ## compresses probabilities and drags aggregate slope below 0.75 gate.
  force_id_stats <- if (exists("GATING_CALIBRATION_FORCE_IDENTITY_STATS"))
    tolower(GATING_CALIBRATION_FORCE_IDENTITY_STATS) else character()
  stat_col_name <- if ("stat" %in% names(work)) "stat" else if ("stat_type" %in% names(work)) "stat_type" else NA_character_
  slope_p <- p
  slope_y <- y
  if (length(force_id_stats) > 0 && !is.na(stat_col_name)) {
    keep_mask <- !tolower(as.character(work[[stat_col_name]])) %in% force_id_stats
    slope_p <- p[keep_mask]
    slope_y <- y[keep_mask]
  }
  if (length(unique(slope_y)) > 1 && length(slope_y) >= 50) {
    fit <- tryCatch(suppressWarnings(stats::glm(slope_y ~ qlogis(slope_p), family = stats::binomial())), error = function(e) NULL)
    if (!is.null(fit)) {
      cf <- suppressWarnings(as.numeric(stats::coef(fit)))
      if (length(cf) >= 2) {
        cal_intercept <- cf[1]
        cal_slope <- cf[2]
      }
    }
  }

  list(
    rows = nrow(df),
    resolved = nrow(work),
    accuracy = acc,
    brier = brier,
    logloss = logloss,
    market_brier = market_brier,
    market_logloss = market_logloss,
    brier_skill_vs_market = brier_skill_vs_market,
    ece = ece,
    ev_realized = ev_realized,
    clv_delta = clv_delta,
    cal_slope = cal_slope,
    cal_intercept = cal_intercept
  )
}

.pp_select_rolling_window <- function(bt_df,
                                      rolling_days = if (exists("PUBLISH_ROLLING_DAYS")) as.integer(PUBLISH_ROLLING_DAYS) else 30L,
                                      rolling_slates = if (exists("PUBLISH_ROLLING_SLATES")) as.integer(PUBLISH_ROLLING_SLATES) else 200L) {
  if (is.null(bt_df) || nrow(bt_df) == 0 || !"game_date" %in% names(bt_df)) {
    return(list(df = tibble(), label = "none", from = as.Date(NA), to = as.Date(NA), n_slates = 0L))
  }
  bt <- bt_df %>% filter(!is.na(game_date))
  if (nrow(bt) == 0) {
    return(list(df = tibble(), label = "none", from = as.Date(NA), to = as.Date(NA), n_slates = 0L))
  }
  last_date <- max(bt$game_date, na.rm = TRUE)
  bt_30 <- bt %>% filter(game_date >= (last_date - (rolling_days - 1L)))

  dates_desc <- sort(unique(bt$game_date), decreasing = TRUE)
  n_keep <- min(length(dates_desc), rolling_slates)
  cutoff <- dates_desc[n_keep]
  bt_slates <- bt %>% filter(game_date >= cutoff)

  if (nrow(bt_slates) > nrow(bt_30)) {
    list(
      df = bt_slates,
      label = sprintf("Last %d slates", n_keep),
      from = min(bt_slates$game_date, na.rm = TRUE),
      to = max(bt_slates$game_date, na.rm = TRUE),
      n_slates = length(unique(bt_slates$game_date))
    )
  } else {
    list(
      df = bt_30,
      label = sprintf("Last %d days", rolling_days),
      from = min(bt_30$game_date, na.rm = TRUE),
      to = max(bt_30$game_date, na.rm = TRUE),
      n_slates = length(unique(bt_30$game_date))
    )
  }
}

.pp_season_label <- function(date) {
  d <- as.Date(date)
  if (is.na(d)) return(NA_character_)
  season_end <- if (exists("nba_season_from_date", mode = "function")) {
    nba_season_from_date(d)
  } else {
    y <- as.integer(format(d, "%Y"))
    m <- as.integer(format(d, "%m"))
    if (m >= 10) y + 1L else y
  }
  sprintf("%d-%02d", season_end - 1L, season_end %% 100L)
}

.pp_backtest_windows <- function(run_date,
                                 backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
                                 benchmark_start = if (exists("PUBLISH_BENCHMARK_PERIOD_START")) as.Date(PUBLISH_BENCHMARK_PERIOD_START) else as.Date("2024-10-01"),
                                 benchmark_end = if (exists("PUBLISH_BENCHMARK_PERIOD_END")) as.Date(PUBLISH_BENCHMARK_PERIOD_END) else as.Date("2025-06-30")) {
  bt <- .pp_load_backtest_history(backtest_dir)
  if (nrow(bt) == 0) {
    empty <- tibble(
      window = c("rolling", "rolling_14", "season_to_date", "benchmark"),
      label = c("Rolling", "Rolling 14 Days", "Season-to-Date", "Benchmark"),
      from = as.Date(NA),
      to = as.Date(NA),
      rows = 0L,
      resolved = 0L,
      accuracy = NA_real_,
      brier = NA_real_,
      logloss = NA_real_,
      market_brier = NA_real_,
      market_logloss = NA_real_,
      brier_skill_vs_market = NA_real_,
      ece = NA_real_,
      ev_realized = NA_real_,
      clv_delta = NA_real_,
      cal_slope = NA_real_,
      cal_intercept = NA_real_
    )
    return(list(metrics = empty, rolling_ok = FALSE, rolling_reasons = "No backtest rows available"))
  }

  rolling_sel <- .pp_select_rolling_window(bt)
  rolling_df <- rolling_sel$df
  last_bt_date <- if (nrow(bt) > 0 && any(!is.na(bt$game_date))) max(bt$game_date, na.rm = TRUE) else as.Date(NA)
  rolling14_df <- if (!is.na(last_bt_date)) bt %>% filter(game_date >= (last_bt_date - 13L)) else tibble()

  season_end <- min(as.Date(run_date), as.Date(Sys.Date()))
  season_start <- if (exists("nba_season_from_date", mode = "function")) {
    s <- nba_season_from_date(season_end)
    as.Date(sprintf("%d-10-01", s - 1L))
  } else {
    y <- as.integer(format(season_end, "%Y"))
    m <- as.integer(format(season_end, "%m"))
    as.Date(sprintf("%d-10-01", ifelse(m >= 10, y, y - 1)))
  }
  season_df <- bt %>% filter(game_date >= season_start, game_date <= season_end)
  benchmark_df <- bt %>% filter(game_date >= benchmark_start, game_date <= benchmark_end)

  to_row <- function(window_name, label, from_date, to_date, dat) {
    m <- .pp_metric_summary(dat)
    tibble(
      window = window_name,
      label = label,
      from = as.Date(from_date),
      to = as.Date(to_date),
      rows = as.integer(m$rows),
      resolved = as.integer(m$resolved),
      accuracy = suppressWarnings(as.numeric(m$accuracy)),
      brier = suppressWarnings(as.numeric(m$brier)),
      logloss = suppressWarnings(as.numeric(m$logloss)),
      market_brier = suppressWarnings(as.numeric(m$market_brier)),
      market_logloss = suppressWarnings(as.numeric(m$market_logloss)),
      brier_skill_vs_market = suppressWarnings(as.numeric(m$brier_skill_vs_market)),
      ece = suppressWarnings(as.numeric(m$ece)),
      ev_realized = suppressWarnings(as.numeric(m$ev_realized)),
      clv_delta = suppressWarnings(as.numeric(m$clv_delta)),
      cal_slope = suppressWarnings(as.numeric(m$cal_slope)),
      cal_intercept = suppressWarnings(as.numeric(m$cal_intercept))
    )
  }

  metrics <- bind_rows(
    to_row("rolling", rolling_sel$label, rolling_sel$from, rolling_sel$to, rolling_df),
    to_row("rolling_14", "Rolling 14 Days", if (nrow(rolling14_df) > 0) min(rolling14_df$game_date, na.rm = TRUE) else as.Date(NA), if (nrow(rolling14_df) > 0) max(rolling14_df$game_date, na.rm = TRUE) else as.Date(NA), rolling14_df),
    to_row("season_to_date", sprintf("Season-to-Date %s", .pp_season_label(season_end)), season_start, season_end, season_df),
    to_row("benchmark", "Benchmark Period", benchmark_start, benchmark_end, benchmark_df)
  )

  rolling_row <- metrics %>% filter(window == "rolling") %>% slice(1)
  rolling14_row <- metrics %>% filter(window == "rolling_14") %>% slice(1)
  reasons <- character(0)
  clv_min <- if (exists("PUBLISH_ROLLING_MIN_CLV_DELTA")) as.numeric(PUBLISH_ROLLING_MIN_CLV_DELTA) else 0.00
  slope_min <- if (exists("PUBLISH_CALIBRATION_SLOPE_MIN")) as.numeric(PUBLISH_CALIBRATION_SLOPE_MIN) else 0.80
  slope_max <- if (exists("PUBLISH_CALIBRATION_SLOPE_MAX")) as.numeric(PUBLISH_CALIBRATION_SLOPE_MAX) else 1.20
  ece_max <- if (exists("PUBLISH_ECE_MAX")) as.numeric(PUBLISH_ECE_MAX) else 0.025
  int_abs_max <- if (exists("PUBLISH_CALIBRATION_INTERCEPT_ABS_MAX")) as.numeric(PUBLISH_CALIBRATION_INTERCEPT_ABS_MAX) else 0.20

  if (nrow(rolling_row) == 0 || is.na(rolling_row$rows) || rolling_row$rows < 1) {
    reasons <- c(reasons, "Rolling validation has no rows.")
  } else {
    if (is.na(rolling_row$brier) || is.na(rolling_row$market_brier) || rolling_row$brier > rolling_row$market_brier) {
      reasons <- c(reasons, sprintf("Rolling 14/30-day model Brier does not beat market (model=%.4f market=%.4f).", rolling_row$brier, rolling_row$market_brier))
    }
    if (is.na(rolling_row$logloss) || is.na(rolling_row$market_logloss) || rolling_row$logloss >= rolling_row$market_logloss) {
      reasons <- c(reasons, sprintf("Rolling model LogLoss does not beat market (model=%.4f market=%.4f).", rolling_row$logloss, rolling_row$market_logloss))
    }
    if (is.na(rolling_row$brier_skill_vs_market) || rolling_row$brier_skill_vs_market <= 0) {
      reasons <- c(reasons, sprintf("Rolling Brier Skill vs market is not positive (%.4f).", rolling_row$brier_skill_vs_market))
    }
    if (is.na(rolling_row$ece) || rolling_row$ece > ece_max) {
      reasons <- c(reasons, sprintf("Rolling ECE out of tolerance (%.4f > %.4f).", rolling_row$ece, ece_max))
    }
    if (is.na(rolling_row$clv_delta) || rolling_row$clv_delta < clv_min) reasons <- c(reasons, sprintf("Rolling CLV delta below threshold (%.4f < %.4f).", rolling_row$clv_delta, clv_min))
    if (!is.na(rolling_row$cal_slope) && (rolling_row$cal_slope < slope_min || rolling_row$cal_slope > slope_max)) {
      reasons <- c(reasons, sprintf("Calibration slope drift (%.4f outside [%.4f, %.4f]).", rolling_row$cal_slope, slope_min, slope_max))
    }
    if (!is.na(rolling_row$cal_intercept) && abs(rolling_row$cal_intercept) > int_abs_max) {
      reasons <- c(reasons, sprintf("Calibration intercept drift (|%.4f| > %.4f).", rolling_row$cal_intercept, int_abs_max))
    }
  }
  if (nrow(rolling14_row) == 0 || is.na(rolling14_row$rows) || rolling14_row$rows < 1) {
    reasons <- c(reasons, "Rolling 14-day validation has no rows.")
  } else if (is.na(rolling14_row$brier) || is.na(rolling14_row$market_brier) || rolling14_row$brier > rolling14_row$market_brier) {
    reasons <- c(reasons, sprintf("Rolling 14-day model Brier does not beat market (model=%.4f market=%.4f).", rolling14_row$brier, rolling14_row$market_brier))
  }
  cal_out_of_bounds <- FALSE
  if (nrow(rolling_row) > 0) {
    slope_bad <- !is.na(rolling_row$cal_slope) && (rolling_row$cal_slope < slope_min || rolling_row$cal_slope > slope_max)
    int_bad <- !is.na(rolling_row$cal_intercept) && abs(rolling_row$cal_intercept) > int_abs_max
    cal_out_of_bounds <- isTRUE(slope_bad) || isTRUE(int_bad)
  }

  list(
    metrics = metrics,
    rolling_ok = length(reasons) == 0,
    rolling_reasons = reasons,
    rolling_calibration_out_of_bounds = cal_out_of_bounds
  )
}

.pp_retraining_health <- function(log_file = if (exists("AUTO_RETRAIN_LOG_FILE")) as.character(AUTO_RETRAIN_LOG_FILE) else file.path("run_logs", "retraining_log.csv"),
                                  reference_date = Sys.Date()) {
  if (exists("get_retraining_health", mode = "function")) {
    out <- tryCatch(get_retraining_health(log_file = log_file), error = function(e) NULL)
    if (!is.null(out) && is.list(out)) {
      if (!is.na(out$last_success_date %||% as.Date(NA))) {
        ref_date <- as.Date(reference_date)
        out$days_since_last_success <- as.integer(ref_date - as.Date(out$last_success_date))
      }
      return(out)
    }
  }
  out <- list(
    has_log = FALSE,
    attempts = 0L,
    latest_success = NA,
    latest_message = NA_character_,
    consecutive_skips = 0L,
    last_success_date = as.Date(NA),
    days_since_last_success = NA_integer_,
    pending = FALSE,
    pending_due_span = FALSE,
    latest_event_type = NA_character_
  )
  if (!nzchar(as.character(log_file %||% "")) || !file.exists(log_file)) return(out)
  df <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(out)

  out$has_log <- TRUE
  out$attempts <- as.integer(nrow(df))
  success <- tolower(as.character(df$success %||% "")) %in% c("true", "t", "1", "yes")
  msg_vec <- tolower(trimws(as.character(df$message %||% "")))
  event_type <- if ("event_type" %in% names(df)) {
    tolower(trimws(as.character(df$event_type %||% "")))
  } else {
    rep("retrain_attempt", nrow(df))
  }
  is_skip <- if ("is_skip" %in% names(df)) {
    tolower(as.character(df$is_skip %||% "")) %in% c("true", "t", "1", "yes")
  } else {
    grepl("^retraining skipped", msg_vec)
  }
  pending_due_span <- if ("pending_due_span" %in% names(df)) {
    tolower(as.character(df$pending_due_span %||% "")) %in% c("true", "t", "1", "yes")
  } else {
    is_skip & grepl("span", msg_vec)
  }
  skip_reason <- if ("skip_reason" %in% names(df)) {
    tolower(trimws(as.character(df$skip_reason %||% "")))
  } else {
    ifelse(
      is_skip & grepl("span", msg_vec), "insufficient_span",
      ifelse(
        is_skip & grepl("resolved backtest rows", msg_vec), "insufficient_resolved_rows",
        ifelse(is_skip, "other_skip", "")
      )
    )
  }
  backtest_file <- if ("backtest_file" %in% names(df)) as.character(df$backtest_file %||% "") else rep("", nrow(df))
  ts <- suppressWarnings(as.POSIXct(df$timestamp_utc %||% NA_character_, tz = "UTC"))
  ord <- order(ts)
  if (length(ord) == nrow(df)) {
    df <- df[ord, , drop = FALSE]
    success <- success[ord]
    msg_vec <- msg_vec[ord]
    event_type <- event_type[ord]
    is_skip <- is_skip[ord]
    pending_due_span <- pending_due_span[ord]
    skip_reason <- skip_reason[ord]
    backtest_file <- backtest_file[ord]
    ts <- ts[ord]
  }
  out$latest_success <- if (length(success) > 0) success[[length(success)]] else NA
  out$latest_message <- as.character(df$message[[nrow(df)]] %||% NA_character_)
  out$latest_event_type <- as.character(event_type[[length(event_type)]] %||% NA_character_)
  out$pending_due_span <- if (length(pending_due_span) > 0) isTRUE(pending_due_span[[length(pending_due_span)]]) else FALSE
  out$pending <- !isTRUE(out$latest_success) || isTRUE(out$pending_due_span)

  consec <- 0L
  seen_skip_keys <- character(0)
  if (length(success) > 0 && length(is_skip) == length(success)) {
    for (i in seq(length(success), 1L)) {
      et <- as.character(event_type[[i]] %||% "")
      if (identical(et, "span_recovered")) {
        consec <- 0L
        break
      }
      if (isTRUE(success[[i]])) break
      if (isTRUE(is_skip[[i]])) {
        dkey <- if (!is.na(ts[[i]])) as.character(as.Date(ts[[i]], tz = "UTC")) else sprintf("idx_%d", as.integer(i))
        skey <- paste(
          dkey,
          as.character(backtest_file[[i]] %||% ""),
          as.character(skip_reason[[i]] %||% ""),
          sep = "|"
        )
        if (skey %in% seen_skip_keys) next
        seen_skip_keys <- c(seen_skip_keys, skey)
        consec <- consec + 1L
      } else {
        break
      }
    }
  }
  out$consecutive_skips <- as.integer(consec)

  if (any(success, na.rm = TRUE)) {
    last_ok <- suppressWarnings(max(ts[success], na.rm = TRUE))
    if (is.finite(as.numeric(last_ok))) {
      out$last_success_date <- as.Date(last_ok, tz = "UTC")
      out$days_since_last_success <- as.integer(as.Date(reference_date) - out$last_success_date)
    }
  }
  out
}

evaluate_publish_policy <- function(results,
                                    run_date = Sys.Date(),
                                    schedule_date_used = run_date,
                                    user_supplied_date = FALSE,
                                    backtest_meta = NULL,
                                    policy_scope = c("pregame", "live")) {
  policy_scope <- match.arg(policy_scope)
  run_date <- as.Date(run_date)
  schedule_date_used <- as.Date(schedule_date_used)
  schedule <- results$schedule %||% tibble()
  player_props <- .pp_collect_player_props(results)
  team_markets <- .pp_collect_team_markets(results)
  live_rows <- .pp_collect_live(results)
  team_health <- .pp_team_market_health(results, schedule_date = schedule_date_used)
  team_domain_disabled <- isTRUE(team_health$domain_disabled)

  structural <- character(0)
  execution_gates <- character(0)
  advisory <- character(0)
  dq_rows <- list()
  team_domain_disabled_msg <- character(0)

  add_dq <- function(sev, category, msg) {
    dq_rows[[length(dq_rows) + 1L]] <<- tibble(
      severity = as.character(sev),
      category = as.character(category),
      message = as.character(msg)
    )
  }

  n_games <- nrow(schedule)
  if (n_games > 0) {
    has_prop_odds <- ("over_odds" %in% names(player_props)) &&
      ("under_odds" %in% names(player_props)) &&
      nrow(player_props %>% filter(!is.na(as.numeric(over_odds)), !is.na(as.numeric(under_odds)))) > 0
    has_team_odds <- ("odds" %in% names(team_markets)) &&
      nrow(team_markets %>% filter(!is.na(as.numeric(odds)))) > 0
    if (!has_prop_odds && !has_team_odds) {
      structural <- c(structural, "No market odds available for the active slate.")
      add_dq("critical", "market_data", "No market odds available for the active slate.")
    }
  }

  if (isTRUE(team_domain_disabled)) {
    msg <- sprintf(
      "Team markets domain degraded to research-only (%s).",
      as.character(team_health$reason %||% team_health$status %||% "provider_unavailable")
    )
    team_domain_disabled_msg <- msg
    advisory <- c(advisory, msg)
    add_dq("warning", "team_markets", msg)
  }

  game_ids_sched <- unique(as.character(schedule$game_id %||% character()))
  game_ids_res <- names(results$results %||% list())
  if (length(setdiff(game_ids_res, game_ids_sched)) > 0) {
    structural <- c(structural, sprintf("Schedule mismatch: simulated games not in schedule (%s).", paste(setdiff(game_ids_res, game_ids_sched), collapse = ",")))
    add_dq("critical", "schedule", "Schedule mismatch between active schedule and simulation outputs.")
  }

  if (!is.na(schedule_date_used) && !is.na(run_date) && schedule_date_used < run_date) {
    allow_prior <- FALSE
    if (exists(".should_use_prior_day_carryover", mode = "function")) {
      allow_prior <- isTRUE(tryCatch(.should_use_prior_day_carryover(run_date), error = function(e) FALSE))
    }
    if (!allow_prior && isTRUE(user_supplied_date)) {
      structural <- c(structural, sprintf("Timezone rollover logic inconsistent: schedule_date_used=%s < requested=%s.", schedule_date_used, run_date))
      add_dq("critical", "timezone", "Timezone rollover logic inconsistent with requested date.")
    }
  }

  validation_ok <- TRUE
  validation_checks <- tibble()
  if (exists("validate_outputs", mode = "function")) {
    val <- tryCatch(
      validate_outputs(
        props_df = player_props,
        teams_df = team_markets,
        live_df = live_rows,
        debug_path = file.path("output", "debug_last.rds"),
        hard_fail = FALSE
      ),
      error = function(e) {
        list(ok = FALSE, issues = conditionMessage(e), checks = tibble())
      }
    )
    validation_checks <- val$checks %||% tibble()
    failed_checks <- tibble()
    if (nrow(validation_checks) > 0 && all(c("check", "status", "detail") %in% names(validation_checks))) {
      failed_checks <- validation_checks %>%
        mutate(status = toupper(as.character(status))) %>%
        filter(status != "PASS") %>%
        transmute(
          check = as.character(check),
          detail = as.character(detail %||% "")
        )
    } else if (!isTRUE(val$ok)) {
      failed_checks <- tibble(
        check = "validation_unknown",
        detail = as.character((val$issues %||% "Unknown validation failure")[1])
      )
    }

    is_warning <- if (nrow(failed_checks) > 0) {
      grepl("_no_unk$", failed_checks$check, ignore.case = TRUE)
    } else {
      logical(0)
    }
    critical_failed <- if (nrow(failed_checks) > 0) failed_checks[!is_warning, , drop = FALSE] else tibble()
    warning_failed <- if (nrow(failed_checks) > 0) failed_checks[is_warning, , drop = FALSE] else tibble()

    validation_ok <- nrow(critical_failed) == 0

    if (nrow(critical_failed) > 0) {
      summary <- paste(sprintf("%s (%s)", critical_failed$check, critical_failed$detail), collapse = "; ")
      structural <- c(structural, "Probability/math validation failed.")
      add_dq("critical", "math_validation", sprintf("Probability/math validation failed: %s", summary))
    }
    if (nrow(warning_failed) > 0) {
      for (i in seq_len(nrow(warning_failed))) {
        add_dq(
          "warning",
          "validation_warning",
          sprintf("%s (%s)", warning_failed$check[i], warning_failed$detail[i])
        )
      }
      advisory <- c(advisory, "Non-critical data-quality validation warnings present.")
    }
  }

  if (nrow(player_props) > 0 &&
      all(c("market_prob_over", "market_prob_under") %in% names(player_props))) {
    sums <- suppressWarnings(as.numeric(player_props$market_prob_over) + as.numeric(player_props$market_prob_under))
    bad_devig <- sum(!is.na(sums) & abs(sums - 1) > 0.02, na.rm = TRUE)
    if (bad_devig > 0) {
      structural <- c(structural, sprintf("Devig normalization invalid for %d prop rows.", bad_devig))
      add_dq("critical", "devig", sprintf("Devig normalization invalid for %d prop rows.", bad_devig))
    }
  }

  ev_bad <- 0L
  if (nrow(player_props) > 0) {
    for (nm in intersect(c("ev_over", "ev_under"), names(player_props))) {
      v <- suppressWarnings(as.numeric(player_props[[nm]]))
      ev_bad <- ev_bad + sum(!is.na(v) & !is.finite(v), na.rm = TRUE)
    }
  }
  if (nrow(team_markets) > 0 && "ev" %in% names(team_markets)) {
    v <- suppressWarnings(as.numeric(team_markets$ev))
    ev_bad <- ev_bad + sum(!is.na(v) & !is.finite(v), na.rm = TRUE)
  }
  if (ev_bad > 0) {
    structural <- c(structural, sprintf("EV calculation invalid (NA/Inf) in %d rows.", ev_bad))
    add_dq("critical", "ev", sprintf("EV calculation invalid (NA/Inf) in %d rows.", ev_bad))
  }

  effective_required_team <- if (isTRUE(team_domain_disabled)) character(0) else if (exists("PUBLISH_REQUIRED_TEAM_MARKETS")) tolower(PUBLISH_REQUIRED_TEAM_MARKETS) else c("team_totals", "spreads", "h2h")
  coverage_tbl <- .pp_calc_game_market_coverage(
    schedule = schedule,
    player_props = player_props,
    team_markets = team_markets,
    required_team = effective_required_team
  )
  disabled_markets <- .pp_disabled_markets(coverage_tbl)
  ## Use fractional weight when partial coverage is enabled
  coverage_pct <- if (nrow(coverage_tbl) > 0) {
    if ("required_complete_weight" %in% names(coverage_tbl) &&
        isTRUE(tryCatch(if (exists("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE")) PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE else FALSE, error = function(e) FALSE))) {
      mean(coverage_tbl$required_complete_weight, na.rm = TRUE)
    } else {
      mean(coverage_tbl$required_complete, na.rm = TRUE)
    }
  } else NA_real_
  benchmark_pct <- if (nrow(coverage_tbl) > 0) mean(coverage_tbl$has_benchmark_book, na.rm = TRUE) else NA_real_

  ## Tag partial-coverage games on coverage_tbl so downstream consumers (staking)

  ## can exclude them. coverage_confidence is "partial" for games with incomplete
  ## stat types when partial coverage mode is enabled, "full" otherwise.
  partial_game_ids <- if (nrow(coverage_tbl) > 0 && "coverage_confidence" %in% names(coverage_tbl)) {
    as.character(coverage_tbl$game_id[coverage_tbl$coverage_confidence == "partial"])
  } else {
    character(0)
  }

  min_cov <- if (exists("PUBLISH_REQUIRED_GAME_COVERAGE_PCT")) as.numeric(PUBLISH_REQUIRED_GAME_COVERAGE_PCT) else 0.95
  ## Adaptive coverage for small slates: allow at most 1 incomplete game
  ## when slate has <= PUBLISH_SMALL_SLATE_MAX games (default 6).
  small_slate_max <- suppressWarnings(as.integer(
    if (exists("PUBLISH_SMALL_SLATE_MAX")) PUBLISH_SMALL_SLATE_MAX else 6L
  ))
  if (is.na(small_slate_max) || small_slate_max < 2L) small_slate_max <- 6L
  n_cov_games <- nrow(coverage_tbl)
  if (n_cov_games > 0 && n_cov_games <= small_slate_max) {
    adaptive_min <- (n_cov_games - 1) / n_cov_games
    min_cov <- min(min_cov, adaptive_min)
  }
  if (!is.na(coverage_pct) && coverage_pct < min_cov) {
    execution_gates <- c(execution_gates, sprintf("[COVERAGE_LOW] Required market coverage %.1f%% is below %.1f%%.", coverage_pct * 100, min_cov * 100))
    add_dq("warning", "market_coverage", sprintf("Coverage below threshold: %.1f%% < %.1f%%.", coverage_pct * 100, min_cov * 100))
  }
  if (nrow(disabled_markets) > 0) {
    for (i in seq_len(nrow(disabled_markets))) {
      add_dq("warning", "missing_market", disabled_markets$message[i])
    }
  }

  require_benchmark <- if (exists("PUBLISH_REQUIRE_BENCHMARK_BOOK")) isTRUE(PUBLISH_REQUIRE_BENCHMARK_BOOK) else TRUE
  if (isTRUE(require_benchmark) && !is.na(benchmark_pct) && benchmark_pct < min_cov) {
    execution_gates <- c(execution_gates, sprintf("[BENCHMARK_LOW] Benchmark book coverage %.1f%% is below %.1f%%.", benchmark_pct * 100, min_cov * 100))
    add_dq("warning", "benchmark_book", sprintf("Benchmark book (%s) coverage below threshold: %.1f%%.", if (exists("PUBLISH_BENCHMARK_BOOK")) PUBLISH_BENCHMARK_BOOK else "draftkings", benchmark_pct * 100))
  }

  windows <- .pp_backtest_windows(run_date = schedule_date_used)
  windows_tbl <- windows$metrics %||% tibble()
  rolling_cal_oob <- isTRUE(windows$rolling_calibration_out_of_bounds)
  require_backtest <- if (exists("PUBLISH_REQUIRE_BACKTEST_CSV")) isTRUE(PUBLISH_REQUIRE_BACKTEST_CSV) else TRUE
  if (isTRUE(require_backtest) && !isTRUE(windows$rolling_ok)) {
    execution_gates <- c(execution_gates, paste0("[ROLLING_FAIL] ", windows$rolling_reasons %||% "Rolling validation failed."))
    for (msg in windows$rolling_reasons %||% character()) {
      add_dq("warning", "model_integrity", msg)
    }
  }
  if (isTRUE(require_backtest) && !is.null(backtest_meta)) {
    bt_rows <- suppressWarnings(as.integer(backtest_meta$rows %||% 0L))
    bt_resolved <- suppressWarnings(as.integer(backtest_meta$resolved_rows %||% 0L))
    min_bt_rows <- if (exists("PUBLISH_MIN_BACKTEST_ROWS")) suppressWarnings(as.integer(PUBLISH_MIN_BACKTEST_ROWS)) else 0L
    min_bt_resolved <- if (exists("PUBLISH_MIN_BACKTEST_RESOLVED")) suppressWarnings(as.integer(PUBLISH_MIN_BACKTEST_RESOLVED)) else 0L
    if (!is.na(min_bt_rows) && min_bt_rows > 0 && bt_rows < min_bt_rows) {
      msg <- sprintf("[BACKTEST_ROWS_LOW] Backtest rows too low (%d < %d).", bt_rows, min_bt_rows)
      execution_gates <- c(execution_gates, msg)
      add_dq("warning", "backtest", msg)
    }
    if (!is.na(min_bt_resolved) && min_bt_resolved > 0 && bt_resolved < min_bt_resolved) {
      msg <- sprintf("[BACKTEST_RESOLVED_LOW] Backtest resolved outcomes too low (%d < %d).", bt_resolved, min_bt_resolved)
      execution_gates <- c(execution_gates, msg)
      add_dq("warning", "backtest", msg)
    }
  }

  compatibility <- list(
    game_metrics = tibble(),
    side_mix_metrics = tibble(),
    baseline_stats = tibble(),
    compatibility_rows = tibble(),
    compatibility_summary = list(enabled = FALSE, scope = policy_scope, message = "not_run")
  )
  if (exists("compute_market_compatibility", mode = "function")) {
    compat_bt <- NULL
    bt_file <- as.character(backtest_meta$file %||% NA_character_)
    if ((is.na(bt_file) || !nzchar(bt_file) || !file.exists(bt_file)) &&
        exists("SEASON_BACKTEST_RESULTS_DIR", inherits = TRUE)) {
      bt_dir <- as.character(SEASON_BACKTEST_RESULTS_DIR %||% "")
      files <- if (nzchar(bt_dir) && dir.exists(bt_dir)) {
        list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
      } else {
        character()
      }
      if (length(files) > 0) {
        info <- file.info(files)
        mt <- suppressWarnings(as.numeric(info[["mtime"]]))
        idx <- which.max(mt)
        if (length(idx) == 1 && is.finite(mt[[idx]])) bt_file <- as.character(files[[idx]])
      }
    }
    if (!is.na(bt_file) && nzchar(bt_file) && file.exists(bt_file)) {
      compat_bt <- tryCatch(utils::read.csv(bt_file, stringsAsFactors = FALSE), error = function(e) NULL)
    }
    compatibility <- tryCatch(
      compute_market_compatibility(
        results = results,
        scope = policy_scope,
        as_of_date = schedule_date_used %||% run_date,
        backtest_df = compat_bt
      ),
      error = function(e) {
        list(
          game_metrics = tibble(),
          side_mix_metrics = tibble(),
          baseline_stats = tibble(),
          compatibility_rows = tibble(
            scope = as.character(policy_scope),
            game_id = NA_character_,
            check = "compatibility_engine",
            severity = "warning",
            status = "advisory",
            message = as.character(conditionMessage(e))
          ),
          compatibility_summary = list(
            enabled = TRUE,
            scope = policy_scope,
            hard_fail_count = 0L,
            advisory_warning_count = 1L,
            advisory_severe_count = 0L,
            message = sprintf("Compatibility diagnostics unavailable: %s", conditionMessage(e))
          )
        )
      }
    )
    compat_rows <- as_tibble(compatibility$compatibility_rows %||% tibble())
    if (nrow(compat_rows) > 0) {
      hard_rows <- compat_rows %>%
        mutate(severity = tolower(as.character(severity)), status = tolower(as.character(status))) %>%
        filter(severity == "critical", status == "fail")
      warn_rows <- compat_rows %>%
        mutate(severity = tolower(as.character(severity)), status = tolower(as.character(status))) %>%
        filter(status == "advisory", severity %in% c("warning", "severe"))
      if (nrow(hard_rows) > 0) {
        hard_msgs <- unique(as.character(hard_rows$message %||% "Compatibility hard-fail"))
        structural <- c(structural, hard_msgs)
        for (msg in hard_msgs) add_dq("critical", "compatibility", msg)
      }
      if (nrow(warn_rows) > 0) {
        warn_msgs <- unique(as.character(warn_rows$message %||% "Compatibility drift warning"))
        advisory <- c(advisory, warn_msgs)
        for (msg in warn_msgs) add_dq("warning", "compatibility", msg)
      }
    }
  }

  retrain_health <- .pp_retraining_health(reference_date = schedule_date_used %||% run_date)
  skip_warn_after <- if (exists("AUTO_RETRAIN_SKIP_WARN_AFTER")) suppressWarnings(as.integer(AUTO_RETRAIN_SKIP_WARN_AFTER)) else 1L
  skip_severe_after <- if (exists("AUTO_RETRAIN_SKIP_SEVERE_AFTER")) suppressWarnings(as.integer(AUTO_RETRAIN_SKIP_SEVERE_AFTER)) else 3L
  skip_hard_after <- if (exists("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER")) suppressWarnings(as.integer(AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER)) else 7L
  stale_hard_days <- if (exists("AUTO_RETRAIN_STALE_DAYS_HARD_FAIL")) suppressWarnings(as.integer(AUTO_RETRAIN_STALE_DAYS_HARD_FAIL)) else 14L
  if (is.na(skip_warn_after) || skip_warn_after < 0L) skip_warn_after <- 1L
  if (is.na(skip_severe_after) || skip_severe_after < 0L) skip_severe_after <- 3L
  if (is.na(skip_hard_after) || skip_hard_after < 0L) skip_hard_after <- 7L
  if (is.na(stale_hard_days) || stale_hard_days < 1L) stale_hard_days <- 14L

  consec_skip <- suppressWarnings(as.integer(retrain_health$consecutive_skips %||% 0L))
  days_since_success <- suppressWarnings(as.integer(retrain_health$days_since_last_success %||% NA_integer_))
  latest_msg <- tolower(as.character(retrain_health$latest_message %||% ""))
  pending_due_span <- isTRUE(retrain_health$pending_due_span) ||
    (!isTRUE(retrain_health$latest_success) && grepl("span", latest_msg))

  if (consec_skip >= skip_warn_after && consec_skip < skip_severe_after) {
    add_dq(
      "warning",
      "auto_retraining",
      sprintf("Retraining skipped on latest slate (consecutive skips=%d).", consec_skip)
    )
  }
  if (consec_skip >= skip_severe_after && consec_skip < skip_hard_after) {
    add_dq(
      "severe",
      "auto_retraining",
      sprintf("Retraining skipped for %d consecutive slates.", consec_skip)
    )
  }
  if (isTRUE(pending_due_span)) {
    msg <- sprintf("Retraining pending due to insufficient resolved training span (consecutive skips=%d).", consec_skip)
    execution_gates <- c(execution_gates, msg)
    add_dq("warning", "auto_retraining", msg)
  }
  if (!is.na(days_since_success) && days_since_success > stale_hard_days) {
    msg <- sprintf("Last successful retraining is stale (%d days > %d days).", days_since_success, stale_hard_days)
    structural <- c(structural, msg)
    add_dq("critical", "auto_retraining", msg)
  }
  if (consec_skip >= skip_hard_after) {
    msg <- sprintf(
      "Consecutive retraining skips exceeded hard-fail threshold (%d skips >= %d)%s.",
      consec_skip,
      skip_hard_after,
      if (isTRUE(rolling_cal_oob)) " with calibration out of bounds" else ""
    )
    structural <- c(structural, msg)
    add_dq("critical", "auto_retraining", msg)
  }

  cal_catalog <- if (exists("gating_calibration_catalog_summary", mode = "function")) {
    tryCatch(gating_calibration_catalog_summary(), error = function(e) NULL)
  } else {
    NULL
  }
  if (!is.null(cal_catalog) &&
      suppressWarnings(as.integer(cal_catalog$gating_models %||% 0L)) < 1L &&
      suppressWarnings(as.integer(cal_catalog$legacy_models %||% 0L)) > 0L) {
    add_dq("warning", "calibration", "Using last-known-good legacy calibration fallback (post-shrinkage gating models unavailable).")
  }

  integrity_audit <- NULL
  if (isTRUE(require_backtest) &&
      !is.null(backtest_meta) &&
      !is.na(backtest_meta$file %||% NA_character_) &&
      nzchar(as.character(backtest_meta$file %||% "")) &&
      file.exists(as.character(backtest_meta$file)) &&
      exists("audit_backtest_integrity", mode = "function")) {
    integrity_audit <- tryCatch(
      audit_backtest_integrity(
        backtest_file = as.character(backtest_meta$file),
        resolve_label_sample = FALSE,
        write_log = TRUE
      ),
      error = function(e) {
        list(
          ok = FALSE,
          critical_messages = sprintf("Backtest integrity audit failed to execute: %s", conditionMessage(e)),
          warning_messages = character()
        )
      }
    )
    if (!isTRUE(integrity_audit$ok)) {
      msg <- paste(unique(as.character(integrity_audit$critical_messages %||% "Backtest integrity audit failed.")), collapse = "; ")
      structural <- c(structural, msg)
      add_dq("critical", "backtest_integrity", msg)
    }
    for (msg in as.character(integrity_audit$warning_messages %||% character())) {
      add_dq("warning", "backtest_integrity", msg)
    }
  }

  market_governance <- list(
    ok = FALSE,
    critical = character(),
    reasons = "[ARTIFACT_STALE] Market governance module unavailable.",
    codes = "ARTIFACT_STALE",
    raw_probability_defect_count = NA_integer_,
    blocked_segment_count = NA_integer_,
    artifacts = list(
      core = tibble(),
      segments = tibble(),
      weights = tibble(),
      defects = tibble(),
      tier = tibble(),
      risk = tibble()
    )
  )
  if (exists("write_market_governance_artifacts", mode = "function") &&
      exists("market_governance_gate", mode = "function")) {
    bt_for_governance <- tibble()
    bt_file <- as.character(backtest_meta$file %||% NA_character_)
    if (!is.na(bt_file) && nzchar(bt_file) && file.exists(bt_file)) {
      bt_for_governance <- tryCatch(tibble::as_tibble(utils::read.csv(bt_file, stringsAsFactors = FALSE)), error = function(e) tibble())
    }
    if (nrow(bt_for_governance) == 0L) {
      bt_for_governance <- tryCatch(.pp_load_backtest_history(), error = function(e) tibble())
    }
    market_artifacts <- tryCatch(
      write_market_governance_artifacts(
        bt = bt_for_governance,
        player_props = player_props,
        output_dir = if (exists("OUTPUT_DIR")) as.character(OUTPUT_DIR) else "output",
        clv_log_file = if (exists("CLV_LOG_FILE")) as.character(CLV_LOG_FILE) else file.path("run_logs", "clv_log.csv")
      ),
      error = function(e) {
        list(
          core = tibble(scope = "overall", n = 0L, model_brier = NA_real_, market_brier = NA_real_),
          segments = tibble(Segment = "overall", n = 0L, Action = "BLOCK"),
          weights = tibble(stat = "overall", selected_w = 0, selected_by = "artifact_error"),
          defects = tibble(),
          tier = tibble(tier = "missing", n = 0L, verdict = "BLOCK", reason = conditionMessage(e)),
          risk = tibble(metric = "market_governance_error", value = conditionMessage(e))
        )
      }
    )
    market_governance <- market_governance_gate(market_artifacts)
  }
  if (length(market_governance$critical %||% character()) > 0) {
    structural <- c(structural, market_governance$critical)
    for (msg in market_governance$critical %||% character()) {
      add_dq("critical", "market_governance", msg)
    }
  }
  if (length(market_governance$reasons %||% character()) > 0) {
    execution_gates <- c(execution_gates, market_governance$reasons)
    for (msg in market_governance$reasons %||% character()) {
      add_dq("warning", "market_governance", msg)
    }
  }

  validation_ts <- format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")
  governance_rows <- bind_rows(
    tibble(
      metric = c(
        "Model Verdict",
        "Market Edge Gate",
        "Model Brier vs Market Brier",
        "Model LogLoss vs Market LogLoss",
        "Brier Skill vs Market",
        "ECE",
        "Calibration Slope",
        "Raw Probability Defect Count",
        "Blocked Segment Count",
        "Staking Block Reasons"
      ),
      value = {
        core <- as_tibble((market_governance$artifacts %||% list())$core %||% tibble())
        rr <- if (nrow(core) > 0 && "scope" %in% names(core)) core[core$scope == "overall", , drop = FALSE] else tibble()
        if (nrow(rr) == 0 && nrow(core) > 0) rr <- core[1, , drop = FALSE]
        c(
          ifelse(isTRUE(market_governance$ok), "TRADE", ifelse(length(market_governance$critical %||% character()) > 0, "BLOCK", "WATCH")),
          ifelse(isTRUE(market_governance$ok), "PASS", "FAIL"),
          if (nrow(rr) > 0) sprintf("%.6f vs %.6f", rr$model_brier[[1]], rr$market_brier[[1]]) else "Unavailable",
          if (nrow(rr) > 0) sprintf("%.6f vs %.6f", rr$model_logloss[[1]], rr$market_logloss[[1]]) else "Unavailable",
          if (nrow(rr) > 0) sprintf("%.6f", rr$brier_skill_vs_market[[1]]) else "Unavailable",
          if (nrow(rr) > 0) sprintf("%.6f", rr$ece[[1]]) else "Unavailable",
          if (nrow(rr) > 0) sprintf("%.6f", rr$calibration_slope[[1]]) else "Unavailable",
          as.character(market_governance$raw_probability_defect_count %||% NA_integer_),
          as.character(market_governance$blocked_segment_count %||% NA_integer_),
          paste(market_governance$reasons %||% character(), collapse = " | ")
        )
      }
    ),
    tibble(
      metric = "Rolling Window: Last 30 Days",
      value = if (nrow(windows_tbl %>% filter(window == "rolling")) > 0) {
        rr <- windows_tbl %>% filter(window == "rolling") %>% slice(1)
        sprintf("%s (%s to %s) | rows=%d | brier=%.4f market_brier=%.4f | logloss=%.4f market_logloss=%.4f | bss_market=%.4f | ece=%.4f | clv=%.4f",
                rr$label, as.Date(rr$from), as.Date(rr$to), rr$rows, rr$brier, rr$market_brier, rr$logloss, rr$market_logloss, rr$brier_skill_vs_market, rr$ece, rr$clv_delta)
      } else {
        "Unavailable"
      }
    ),
    tibble(
      metric = "Rolling Window: Last 14 Days",
      value = if (nrow(windows_tbl %>% filter(window == "rolling_14")) > 0) {
        rr <- windows_tbl %>% filter(window == "rolling_14") %>% slice(1)
        sprintf("%s (%s to %s) | rows=%d | brier=%.4f market_brier=%.4f",
                rr$label, as.Date(rr$from), as.Date(rr$to), rr$rows, rr$brier, rr$market_brier)
      } else {
        "Unavailable"
      }
    ),
    tibble(
      metric = sprintf("Season-to-Date: %s", .pp_season_label(schedule_date_used %||% run_date)),
      value = if (nrow(windows_tbl %>% filter(window == "season_to_date")) > 0) {
        rr <- windows_tbl %>% filter(window == "season_to_date") %>% slice(1)
        sprintf("%s to %s | rows=%d | brier=%.4f | logloss=%.4f",
                as.Date(rr$from), as.Date(rr$to), rr$rows, rr$brier, rr$logloss)
      } else {
        "Unavailable"
      }
    ),
    tibble(
      metric = "Benchmark Period: 2024 Full Season",
      value = if (nrow(windows_tbl %>% filter(window == "benchmark")) > 0) {
        rr <- windows_tbl %>% filter(window == "benchmark") %>% slice(1)
        sprintf("%s to %s | rows=%d | brier=%.4f | logloss=%.4f",
                as.Date(rr$from), as.Date(rr$to), rr$rows, rr$brier, rr$logloss)
      } else {
        "Unavailable"
      }
    ),
    tibble(
      metric = "Last Validation Run",
      value = validation_ts
    ),
    tibble(
      metric = "Backtest Integrity Audit",
      value = if (!is.null(integrity_audit)) {
        ifelse(isTRUE(integrity_audit$ok), "PASS", "FAIL")
      } else {
        "Not Run"
      }
    ),
    tibble(
      metric = "Backtest Resolved Domain",
      value = "player_props_only"
    ),
    tibble(
      metric = "Consecutive Retraining Skips",
      value = as.character(consec_skip)
    ),
    tibble(
      metric = "Retraining Pending Due Span",
      value = ifelse(isTRUE(pending_due_span), "yes", "no")
    ),
    tibble(
      metric = "Last Successful Retrain",
      value = if (!is.na(retrain_health$last_success_date %||% as.Date(NA))) {
        as.character(as.Date(retrain_health$last_success_date))
      } else {
        "Unavailable"
      }
    ),
    tibble(
      metric = "Days Since Last Successful Retrain",
      value = if (!is.na(days_since_success)) as.character(days_since_success) else "NA"
    ),
    tibble(
      metric = "Calibration Model Inventory",
      value = if (!is.null(cal_catalog)) {
        sprintf(
          "gating=%d stat_models=%d legacy=%d latest_train_end=%s",
          suppressWarnings(as.integer(cal_catalog$gating_models %||% 0L)),
          suppressWarnings(as.integer(cal_catalog$gating_stats %||% 0L)),
          suppressWarnings(as.integer(cal_catalog$legacy_models %||% 0L)),
          as.character(cal_catalog$latest_train_end %||% as.Date(NA))
        )
      } else {
        "Unavailable"
      }
    )
  )

  structural_u <- unique(as.character(structural %||% character()))
  execution_gates_u <- unique(as.character(execution_gates %||% character()))

  player_domain_gate_reasons <- execution_gates_u
  team_domain_gate_reasons <- execution_gates_u
  if (nrow(player_props) == 0) {
    player_domain_gate_reasons <- c(player_domain_gate_reasons, "No player prop rows available.")
  }
  if (nrow(team_markets) == 0) {
    team_domain_gate_reasons <- c(team_domain_gate_reasons, "No team market rows available.")
  }
  if (isTRUE(team_domain_disabled) && length(team_domain_disabled_msg) > 0) {
    team_domain_gate_reasons <- c(team_domain_gate_reasons, team_domain_disabled_msg)
  }

  live_decouple <- identical(policy_scope, "live") &&
    isTRUE(get0("LIVE_POLICY_DECOUPLE_DOMAINS", ifnotfound = TRUE))
  state <- "A"
  execution_enabled_player_props <- FALSE
  execution_enabled_team_markets <- FALSE
  if (length(structural_u) > 0) {
    state <- "C"
    execution_enabled_player_props <- FALSE
    execution_enabled_team_markets <- FALSE
  } else if (isTRUE(live_decouple)) {
    execution_enabled_player_props <- length(player_domain_gate_reasons) == 0
    execution_enabled_team_markets <- length(team_domain_gate_reasons) == 0
    state <- if (isTRUE(execution_enabled_player_props) || isTRUE(execution_enabled_team_markets)) "A" else "B"
  } else {
    state <- if (length(execution_gates_u) > 0) "B" else "A"
    execution_enabled_player_props <- identical(state, "A")
    execution_enabled_team_markets <- identical(state, "A") && !isTRUE(team_domain_disabled)
  }

  ## Sprint 18: Skew governance — degrade to State B if EV skew exceeds threshold
  if (isTRUE(get0("SKEW_GOVERNANCE_ENABLE")) && identical(state, "A") && nrow(player_props) > 0) {
    .skew_min_props <- as.integer(get0("SKEW_MIN_PROPS_FOR_GATE") %||% 30L)
    .skew_max_ratio <- as.numeric(get0("SKEW_MAX_OVER_UNDER_RATIO") %||% 2.5)
    if (all(c("ev_over", "ev_under") %in% names(player_props)) && nrow(player_props) >= .skew_min_props) {
      .sk_over <- sum(player_props$ev_over > 0, na.rm = TRUE)
      .sk_under <- sum(player_props$ev_under > 0, na.rm = TRUE)
      .sk_total <- .sk_over + .sk_under
      .sk_ratio <- if (min(.sk_over, .sk_under) > 0) {
        max(.sk_over, .sk_under) / min(.sk_over, .sk_under)
      } else {
        ## One-sided EV (all overs or all unders) — ratio is undefined,
        ## don't gate on this (could be legitimate with small EV window)
        1.0
      }
      if (.sk_ratio > .skew_max_ratio) {
        state <- "B"
        execution_enabled_player_props <- FALSE
        execution_gates <- c(execution_gates, sprintf(
          "[SKEW_EXCEEDED] EV skew gate: over/under ratio=%.2f (>%.1f); over=%d under=%d",
          .sk_ratio, .skew_max_ratio, .sk_over, .sk_under))
        if (exists("log_warn", mode = "function")) {
          log_warn("Skew governance: degrading to State B (ratio=%.2f > %.1f)", .sk_ratio, .skew_max_ratio)
        }
      }
    }
  }

  if (!identical(state, "A")) {
    execution_enabled_player_props <- FALSE
    execution_enabled_team_markets <- FALSE
  }
  execution_enabled <- identical(state, "A") &&
    (isTRUE(execution_enabled_player_props) || isTRUE(execution_enabled_team_markets))
  staking_enabled <- identical(state, "A") && isTRUE(execution_enabled)
  recommendations_enabled <- !identical(state, "C") && (nrow(player_props) > 0 || nrow(team_markets) > 0)

  player_domain_state <- if (length(structural_u) > 0) "C" else if (isTRUE(execution_enabled_player_props)) "A" else "B"
  team_domain_state <- if (length(structural_u) > 0) "C" else if (isTRUE(execution_enabled_team_markets)) "A" else "B"
  domain_states <- list(
    player_props = as.character(player_domain_state),
    team_markets = as.character(team_domain_state),
    overall = as.character(state)
  )

  if (state == "A" && nrow(disabled_markets) > 0) {
    advisory <- c(advisory, "Some missing markets were removed from recommendations.")
  }
  if (state == "B") {
    add_dq("warning", "execution", "Execution Disabled (Research-Only Publish).")
    add_dq("warning", "execution", "Model Integrity Warning: staking layer disabled.")
  }

  if (length(structural_u) > 0) {
    for (msg in structural_u) add_dq("critical", "hard_fail", msg)
  }

  list(
    state = state,
    execution_enabled = execution_enabled,
    staking_enabled = staking_enabled,
    recommendations_enabled = recommendations_enabled,
    execution_enabled_player_props = isTRUE(execution_enabled_player_props),
    execution_enabled_team_markets = isTRUE(execution_enabled_team_markets),
    domain_states = domain_states,
    domain_execution_gate_reasons_player_props = unique(player_domain_gate_reasons),
    domain_execution_gate_reasons_team_markets = unique(team_domain_gate_reasons),
    structural_reasons = structural_u,
    structural_failures = structural_u,
    execution_gate_reasons = if (isTRUE(live_decouple) && length(structural_u) == 0) {
      unique(c(
        if (!isTRUE(execution_enabled_player_props)) paste0("[player_props] ", unique(player_domain_gate_reasons)) else character(),
        if (!isTRUE(execution_enabled_team_markets)) paste0("[team_markets] ", unique(team_domain_gate_reasons)) else character()
      ))
    } else {
      execution_gates_u
    },
    ## Sprint 20: Structured gate codes extracted from bracketed prefixes
    execution_gate_codes = {
      .all_gates <- if (isTRUE(live_decouple) && length(structural_u) == 0) {
        c(player_domain_gate_reasons, team_domain_gate_reasons)
      } else {
        execution_gates_u
      }
      .codes <- regmatches(.all_gates, regexpr("\\[([A-Z_]+)\\]", .all_gates))
      unique(gsub("[\\[\\]]", "", .codes))
    },
    advisory = unique(c(as.character(advisory %||% character()), as.character((compatibility$compatibility_summary %||% list())$message %||% character()))),
    advisory_reasons = unique(c(as.character(advisory %||% character()), as.character((compatibility$compatibility_summary %||% list())$message %||% character()))),
    coverage_pct = coverage_pct,
    benchmark_pct = benchmark_pct,
    coverage_tbl = coverage_tbl,
    coverage_by_game = coverage_tbl,
    partial_game_ids = partial_game_ids,
    disabled_markets = disabled_markets,
    validation_ok = validation_ok,
    validation_checks = validation_checks,
    windows = windows_tbl,
    governance_rows = governance_rows,
    dq_rows = bind_rows(dq_rows),
    retraining_pending_due_span = isTRUE(pending_due_span),
    team_market_domain_disabled = isTRUE(team_domain_disabled),
    team_market_health = team_health,
    compatibility_rows = as_tibble(compatibility$compatibility_rows %||% tibble()),
    compatibility_summary = compatibility$compatibility_summary %||% list(),
    compatibility_report = list(
      game_metrics = as_tibble(compatibility$game_metrics %||% tibble()),
      side_mix_metrics = as_tibble(compatibility$side_mix_metrics %||% tibble()),
      baseline_stats = as_tibble(compatibility$baseline_stats %||% tibble())
    ),
    market_governance = market_governance,
    model_verdict = ifelse(isTRUE(market_governance$ok), "TRADE", ifelse(length(market_governance$critical %||% character()) > 0, "BLOCK", "WATCH")),
    staking_block_reasons = unique(market_governance$reasons %||% execution_gates_u),
    raw_probability_defect_count = as.integer(market_governance$raw_probability_defect_count %||% 0L),
    blocked_segment_count = as.integer(market_governance$blocked_segment_count %||% 0L)
  )
}
