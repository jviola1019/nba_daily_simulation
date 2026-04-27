## =============================================================================
## Sprint 16 CLV Tracking and Audit Helpers
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

if (!exists("%||%")) {
  `%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y
}

.clv_now <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

.clv_prob_from_american <- function(odds) {
  if (exists("odds_to_implied_probability", mode = "function")) {
    return(odds_to_implied_probability(odds))
  }
  o <- suppressWarnings(as.numeric(odds))
  ifelse(is.na(o), NA_real_, ifelse(o < 0, abs(o) / (abs(o) + 100), 100 / (o + 100)))
}

.clv_col <- function(df, candidates, default = NA) {
  n <- nrow(df)
  out <- rep(NA, n)
  missing_val <- function(x) {
    if (is.character(x)) {
      is.na(x) | !nzchar(trimws(x)) | trimws(x) %in% c("NA", "NaN", "NULL", "null")
    } else {
      is.na(x)
    }
  }
  for (nm in intersect(candidates, names(df))) {
    vals <- df[[nm]]
    if (length(vals) == 1L && n != 1L) vals <- rep(vals, n)
    vals <- vals[seq_len(min(length(vals), n))]
    if (length(vals) < n) vals <- c(vals, rep(default, n - length(vals)))
    fill <- missing_val(out) & !missing_val(vals)
    out[fill] <- vals[fill]
  }
  miss <- missing_val(out)
  if (any(miss)) out[miss] <- default
  out
}

.clv_norm_stat <- function(x) tolower(trimws(as.character(x %||% NA_character_)))

.clv_key_cols <- c("event_id", "player_id", "player_name", "stat", "side", "line", "bookmaker")

.clv_side_rows <- function(props, mode = c("opening", "closing"), now_utc = .clv_now()) {
  mode <- match.arg(mode)
  df <- as_tibble(props %||% tibble())
  if (nrow(df) == 0L) return(tibble())
  base <- tibble(
    event_id = as.character(.clv_col(df, c("event_id", "game_id"), NA_character_)),
    game_id = as.character(.clv_col(df, c("game_id", "event_id"), NA_character_)),
    player_id = as.character(.clv_col(df, c("player_id"), NA_character_)),
    player_name = as.character(.clv_col(df, c("player_name"), NA_character_)),
    stat = .clv_norm_stat(.clv_col(df, c("stat", "stat_type"), NA_character_)),
    line = suppressWarnings(as.numeric(.clv_col(df, c("line"), NA_real_))),
    bookmaker = as.character(.clv_col(df, c("bookmaker", "sportsbook"), NA_character_)),
    line_opened_utc = as.character(.clv_col(df, c("line_opened_utc", "opening_utc"), NA_character_)),
    last_update_utc = as.character(.clv_col(df, c("last_update_utc", "last_update"), NA_character_)),
    odds_over = suppressWarnings(as.numeric(.clv_col(df, c("odds_over", "over_odds"), NA_real_))),
    odds_under = suppressWarnings(as.numeric(.clv_col(df, c("odds_under", "under_odds"), NA_real_))),
    market_prob_over = suppressWarnings(as.numeric(.clv_col(df, c("market_prob_over", "final_market_prob_over"), NA_real_))),
    market_prob_under = suppressWarnings(as.numeric(.clv_col(df, c("market_prob_under", "final_market_prob_under"), NA_real_))),
    source = as.character(.clv_col(df, c("source"), NA_character_))
  )
  over <- base %>%
    transmute(event_id, game_id, player_id, player_name, stat, side = "over", line, bookmaker,
              odds = odds_over,
              fair_prob = dplyr::coalesce(market_prob_over, .clv_prob_from_american(odds_over)),
              source,
              observed_utc = dplyr::coalesce(na_if(last_update_utc, ""), now_utc),
              line_opened_utc = dplyr::coalesce(na_if(line_opened_utc, ""), na_if(last_update_utc, ""), now_utc))
  under <- base %>%
    transmute(event_id, game_id, player_id, player_name, stat, side = "under", line, bookmaker,
              odds = odds_under,
              fair_prob = dplyr::coalesce(market_prob_under, .clv_prob_from_american(odds_under)),
              source,
              observed_utc = dplyr::coalesce(na_if(last_update_utc, ""), now_utc),
              line_opened_utc = dplyr::coalesce(na_if(line_opened_utc, ""), na_if(last_update_utc, ""), now_utc))
  bind_rows(over, under) %>%
    filter(!is.na(event_id), nzchar(event_id), !is.na(stat), nzchar(stat),
           !is.na(side), is.finite(line), !is.na(bookmaker), nzchar(bookmaker))
}

.clv_read_csv <- function(path) {
  if (is.null(path) || !file.exists(path)) return(tibble())
  suppressWarnings(as_tibble(utils::read.csv(path, stringsAsFactors = FALSE)))
}

.clv_append_csv <- function(rows, path) {
  rows <- as_tibble(rows %||% tibble())
  if (nrow(rows) == 0L || is.null(path) || !nzchar(path)) return(invisible(rows))
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  utils::write.table(rows, file = path, sep = ",", row.names = FALSE,
                     col.names = !file.exists(path), append = file.exists(path), qmethod = "double")
  invisible(rows)
}

clv_append_opening_lines <- function(props,
                                     ledger_file = if (exists("CLV_OPENING_LEDGER_FILE")) CLV_OPENING_LEDGER_FILE else file.path("output", "opening_lines_ledger.csv"),
                                     now_utc = .clv_now()) {
  rows <- .clv_side_rows(props, mode = "opening", now_utc = now_utc) %>%
    transmute(
      event_id, game_id, player_id, player_name, stat, side, line, bookmaker,
      opening_line = line,
      opening_odds = odds,
      opening_fair_prob = fair_prob,
      opening_utc = line_opened_utc,
      first_seen_utc = now_utc,
      source
    )
  if (nrow(rows) == 0L) return(rows)
  old <- .clv_read_csv(ledger_file)
  if (nrow(old) > 0L) {
    old_key <- do.call(paste, c(lapply(.clv_key_cols, function(nm) as.character(old[[nm]] %||% NA_character_)), sep = "|"))
    new_key <- do.call(paste, c(lapply(.clv_key_cols, function(nm) as.character(rows[[nm]] %||% NA_character_)), sep = "|"))
    rows <- rows[!new_key %in% old_key, , drop = FALSE]
  }
  .clv_append_csv(rows, ledger_file)
}

clv_append_closing_lines <- function(props,
                                     ledger_file = if (exists("CLV_CLOSING_LEDGER_FILE")) CLV_CLOSING_LEDGER_FILE else file.path("output", "closing_lines_ledger.csv"),
                                     now_utc = .clv_now()) {
  rows <- .clv_side_rows(props, mode = "closing", now_utc = now_utc) %>%
    transmute(
      event_id, game_id, player_id, player_name, stat, side, line, bookmaker,
      closing_line = line,
      closing_odds = odds,
      closing_fair_prob = fair_prob,
      closing_utc = now_utc,
      observed_utc,
      source
    )
  .clv_append_csv(rows, ledger_file)
}

clv_compute_rows <- function(recommendations,
                             closing_lines = NULL,
                             opening_lines = NULL,
                             cycle_id = NA_character_,
                             now_utc = .clv_now()) {
  rec <- as_tibble(recommendations %||% tibble())
  if (nrow(rec) == 0L) return(tibble())
  rec <- tibble(
    event_id = as.character(.clv_col(rec, c("event_id", "game_id"), NA_character_)),
    game_id = as.character(.clv_col(rec, c("game_id", "event_id"), NA_character_)),
    player_id = as.character(.clv_col(rec, c("player_id"), NA_character_)),
    player_name = as.character(.clv_col(rec, c("player_name"), NA_character_)),
    stat = .clv_norm_stat(.clv_col(rec, c("stat", "stat_type", "market_key"), NA_character_)),
    side = tolower(trimws(as.character(.clv_col(rec, c("side"), NA_character_)))),
    line = suppressWarnings(as.numeric(.clv_col(rec, c("line"), NA_real_))),
    bookmaker = as.character(.clv_col(rec, c("bookmaker", "sportsbook"), NA_character_)),
    recommendation_side_prob = suppressWarnings(as.numeric(.clv_col(rec, c("model_prob", "blended_prob", "market_prob"), NA_real_))),
    recommendation_odds = suppressWarnings(as.numeric(.clv_col(rec, c("odds"), NA_real_))),
    track = as.character(.clv_col(rec, c("track", "scope", "recommendation_type"), "single_leg")),
    realized_outcome = suppressWarnings(as.numeric(.clv_col(rec, c("realized_outcome"), NA_real_))),
    rec_id = as.character(.clv_col(rec, c("rec_id"), NA_character_))
  )
  missing_rec_id <- is.na(rec$rec_id) | !nzchar(rec$rec_id)
  rec$rec_id[missing_rec_id] <- sprintf(
    "rec_%s_%04d",
    gsub("[^A-Za-z0-9]", "", as.character(cycle_id %||% now_utc)),
    which(missing_rec_id)
  )
  close <- as_tibble(closing_lines %||% .clv_read_csv(if (exists("CLV_CLOSING_LEDGER_FILE")) CLV_CLOSING_LEDGER_FILE else file.path("output", "closing_lines_ledger.csv")))
  open <- as_tibble(opening_lines %||% .clv_read_csv(if (exists("CLV_OPENING_LEDGER_FILE")) CLV_OPENING_LEDGER_FILE else file.path("output", "opening_lines_ledger.csv")))
  if (nrow(close) > 0L) {
    close <- close %>%
      mutate(across(any_of(.clv_key_cols), as.character),
             line = suppressWarnings(as.numeric(line)),
             closing_fair_prob = suppressWarnings(as.numeric(closing_fair_prob))) %>%
      arrange(desc(as.character(closing_utc %||% observed_utc %||% ""))) %>%
      distinct(across(any_of(.clv_key_cols)), .keep_all = TRUE)
  }
  if (nrow(open) > 0L) {
    open <- open %>%
      mutate(across(any_of(.clv_key_cols), as.character),
             line = suppressWarnings(as.numeric(line))) %>%
      distinct(across(any_of(.clv_key_cols)), .keep_all = TRUE)
  }

  out <- rec
  join_cols <- intersect(.clv_key_cols, names(out))
  if (nrow(close) > 0L && length(join_cols) > 0L) {
    out <- left_join(out, close, by = join_cols, suffix = c("", "_close"))
  }
  if (nrow(open) > 0L && length(join_cols) > 0L) {
    out <- left_join(out, open, by = join_cols, suffix = c("", "_open"))
  }
  if (!"closing_fair_prob" %in% names(out)) out$closing_fair_prob <- NA_real_
  for (.nm in c("opening_odds", "closing_odds", "opening_fair_prob")) {
    if (!.nm %in% names(out)) out[[.nm]] <- NA_real_
  }
  out %>%
    mutate(
      cycle_id = as.character(cycle_id %||% NA_character_),
      logged_utc = now_utc,
      closing_side_prob = suppressWarnings(as.numeric(closing_fair_prob)),
      recommendation_side_prob = suppressWarnings(as.numeric(recommendation_side_prob)),
      clv_bps = 10000 * (closing_side_prob - recommendation_side_prob)
    ) %>%
    transmute(
      cycle_id, rec_id, event_id, game_id, player_id, player_name, stat, side, line,
      track, model_prob = recommendation_side_prob, recommendation_odds,
      opening_odds = suppressWarnings(as.numeric(opening_odds %||% NA_real_)),
      closing_odds = suppressWarnings(as.numeric(closing_odds %||% NA_real_)),
      opening_fair_prob = suppressWarnings(as.numeric(opening_fair_prob %||% NA_real_)),
      closing_fair_prob = closing_side_prob,
      clv_bps,
      realized_outcome = if ("realized_outcome" %in% names(out)) out$realized_outcome else NA_real_,
      logged_utc
    )
}

clv_write_log <- function(recommendations,
                          closing_lines = NULL,
                          opening_lines = NULL,
                          log_file = if (exists("CLV_LOG_FILE")) CLV_LOG_FILE else file.path("run_logs", "clv_log.csv"),
                          cycle_id = NA_character_,
                          now_utc = .clv_now()) {
  rows <- clv_compute_rows(recommendations, closing_lines = closing_lines,
                           opening_lines = opening_lines, cycle_id = cycle_id,
                           now_utc = now_utc)
  .clv_append_csv(rows, log_file)
}

clv_block_bootstrap_ci <- function(x, block_length = if (exists("CLV_BLOCK_BOOTSTRAP_BLOCK_LENGTH")) CLV_BLOCK_BOOTSTRAP_BLOCK_LENGTH else 14L,
                                   R = 1000L, conf = 0.95, seed = 42L) {
  vals <- suppressWarnings(as.numeric(x))
  vals <- vals[is.finite(vals)]
  n <- length(vals)
  if (n < 2L) return(c(lower = mean(vals, na.rm = TRUE), upper = mean(vals, na.rm = TRUE)))
  block_length <- max(1L, min(as.integer(block_length %||% 14L), n))
  if (requireNamespace("boot", quietly = TRUE)) {
    set.seed(seed)
    b <- boot::tsboot(vals, statistic = function(z, ...) mean(z, na.rm = TRUE),
                      R = as.integer(R), l = block_length, sim = "fixed")
    qs <- stats::quantile(as.numeric(b$t), probs = c((1 - conf) / 2, 1 - (1 - conf) / 2),
                          na.rm = TRUE, names = FALSE)
  } else {
    set.seed(seed)
    qs <- stats::quantile(replicate(R, mean(sample(vals, n, replace = TRUE), na.rm = TRUE)),
                          probs = c((1 - conf) / 2, 1 - (1 - conf) / 2), na.rm = TRUE, names = FALSE)
  }
  c(lower = qs[[1]], upper = qs[[2]])
}

clv_audit <- function(log_file = if (exists("CLV_LOG_FILE")) CLV_LOG_FILE else file.path("run_logs", "clv_log.csv"),
                      min_picks = if (exists("CLV_MIN_PICKS_FOR_PROMOTION")) CLV_MIN_PICKS_FOR_PROMOTION else 500L,
                      min_mean_bps = if (exists("CLV_PROMOTION_MIN_MEAN_BPS")) CLV_PROMOTION_MIN_MEAN_BPS else 100) {
  log <- .clv_read_csv(log_file)
  if (nrow(log) == 0L) {
    return(list(rows = tibble(), overall = tibble(n = 0L, mean_clv_bps = NA_real_,
                                                  lower_95 = NA_real_, promotion_ok = FALSE)))
  }
  if (!"track" %in% names(log)) log$track <- "unknown"
  if (!"side" %in% names(log)) log$side <- "unknown"
  if (!"stat" %in% names(log)) log$stat <- "unknown"
  summarize_one <- function(df) {
    ci <- clv_block_bootstrap_ci(df$clv_bps, R = 500L)
    rolling <- if (nrow(df) >= 250L) {
      vals <- suppressWarnings(as.numeric(df$clv_bps))
      mean(tail(vals[is.finite(vals)], 250L), na.rm = TRUE)
    } else NA_real_
    tibble(
      n = as.integer(nrow(df)),
      mean_clv_bps = mean(suppressWarnings(as.numeric(df$clv_bps)), na.rm = TRUE),
      median_clv_bps = median(suppressWarnings(as.numeric(df$clv_bps)), na.rm = TRUE),
      rolling_250_mean_bps = rolling,
      lower_95 = as.numeric(ci[["lower"]]),
      upper_95 = as.numeric(ci[["upper"]]),
      promotion_ok = nrow(df) >= as.integer(min_picks) &&
        mean(suppressWarnings(as.numeric(df$clv_bps)), na.rm = TRUE) >= as.numeric(min_mean_bps) &&
        as.numeric(ci[["lower"]]) > 0
    )
  }
  rows <- log %>%
    group_by(track, stat, side) %>%
    group_modify(~ summarize_one(.x)) %>%
    ungroup()
  overall <- summarize_one(log)
  list(rows = rows, overall = overall)
}
