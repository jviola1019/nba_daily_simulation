## =============================================================================
## Backtest CSV Builder from Snapshot Archive
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

.bt_clamp <- function(x, lo = 0, hi = 1) {
  x <- suppressWarnings(as.numeric(x))
  x[is.na(x)] <- NA_real_
  pmin(pmax(x, lo), hi)
}

.bt_try_source_integrity <- function() {
  if (exists("resolve_prop_outcome", mode = "function")) return(invisible(TRUE))
  root <- if (exists("project_root", inherits = TRUE)) {
    suppressWarnings(as.character(get("project_root", inherits = TRUE)))
  } else {
    NA_character_
  }
  candidates <- unique(c(
    if (!is.na(root) && nzchar(root)) file.path(root, "R", "backtest_integrity.R") else NA_character_,
    file.path("R", "backtest_integrity.R"),
    file.path(getwd(), "R", "backtest_integrity.R"),
    file.path(dirname(getwd()), "R", "backtest_integrity.R")
  ))
  candidates <- candidates[!is.na(candidates) & nzchar(candidates)]
  for (src in candidates) {
    if (!file.exists(src)) next
    tryCatch(source(src), error = function(e) NULL)
    if (exists("resolve_prop_outcome", mode = "function")) break
  }
  invisible(exists("resolve_prop_outcome", mode = "function"))
}
.bt_try_source_integrity()

.bt_resolve_prop_outcome <- function(actual_value,
                                     line,
                                     push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude") {
  if (exists("resolve_prop_outcome", mode = "function")) {
    return(resolve_prop_outcome(actual_value = actual_value, line = line, push_policy = push_policy))
  }
  v <- suppressWarnings(as.numeric(actual_value))
  l <- suppressWarnings(as.numeric(line))
  push <- as.integer(!is.na(v) & !is.na(l) & abs(v - l) <= 1e-9)
  over <- ifelse(!is.na(v) & !is.na(l) & v > l, 1, ifelse(!is.na(v) & !is.na(l) & v < l, 0, NA_real_))
  policy <- tolower(as.character(push_policy %||% "exclude"))
  if (policy == "half") {
    over <- ifelse(push == 1L, 0.5, over)
  } else if (policy == "under") {
    over <- ifelse(push == 1L, 0, over)
  } else {
    over <- ifelse(push == 1L, NA_real_, over)
  }
  list(actual_over = over, actual_push = push)
}

.bt_name_aliases <- function() {
  c(
    "nicolas claxton" = "nic claxton"
  )
}

.bt_norm_name <- function(x) {
  x <- as.character(x %||% NA_character_)
  x <- iconv(x, from = "", to = "ASCII//TRANSLIT")
  x <- tolower(trimws(x))
  x <- gsub("[-]", " ", x)
  x <- gsub("[\\.'`’]", "", x)
  x <- gsub("\\b(jr|sr|ii|iii|iv|v)\\b", " ", x)
  x <- gsub("[^a-z ]", " ", x)
  x <- gsub("\\s+", " ", x)
  x <- trimws(x)
  alias_map <- .bt_name_aliases()
  hit <- which(!is.na(x) & nzchar(x) & x %in% names(alias_map))
  if (length(hit) > 0) x[hit] <- unname(alias_map[x[hit]])
  x
}

.bt_team_norm <- function(t) {
  t <- as.character(t)
  if (exists("nba_team_to_abbrev", mode = "function")) {
    t <- nba_team_to_abbrev(t)
  }
  t <- toupper(trimws(as.character(t)))
  t[!nzchar(t)] <- NA_character_
  t
}

.bt_team_pair_key <- function(home, away, directional = FALSE) {
  h <- .bt_team_norm(home)
  a <- .bt_team_norm(away)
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

.bt_parse_utc <- function(x) {
  suppressWarnings(as.POSIXct(as.character(x), tz = "UTC"))
}

.bt_active_participation <- function(minutes, points, rebounds, assists) {
  mins <- suppressWarnings(as.numeric(minutes))
  pts <- suppressWarnings(as.numeric(points))
  reb <- suppressWarnings(as.numeric(rebounds))
  ast <- suppressWarnings(as.numeric(assists))
  has_minutes <- !is.na(mins)
  participated_no_minutes <- (!has_minutes) & (
    (!is.na(pts)) | (!is.na(reb)) | (!is.na(ast))
  )
  (has_minutes & mins > 0) | participated_no_minutes
}

.bt_select_benchmark_rows <- function(df) {
  if (is.null(df) || nrow(df) == 0) return(df)
  benchmark_book <- if (exists("BACKTEST_BENCHMARK_BOOK")) {
    tolower(as.character(BACKTEST_BENCHMARK_BOOK))
  } else {
    "draftkings"
  }
  require_benchmark <- if (exists("BACKTEST_REQUIRE_BENCHMARK_BOOK")) {
    isTRUE(BACKTEST_REQUIRE_BENCHMARK_BOOK)
  } else {
    TRUE
  }

  out <- as_tibble(df)
  if (!"bookmaker" %in% names(out) && "sportsbook" %in% names(out)) out$bookmaker <- out$sportsbook
  if (!"bookmaker" %in% names(out)) out$bookmaker <- NA_character_
  book_pref <- if (exists("PUBLISH_PRIMARY_BOOKS")) {
    tolower(as.character(PUBLISH_PRIMARY_BOOKS))
  } else {
    c("draftkings", "fanduel", "betmgm", "caesars", "espnbet", "synthetic")
  }

  group_cols <- intersect(c("event_id", "game_id", "player_id", "player_name", "stat", "line"), names(out))
  if (length(group_cols) == 0) return(out)

  out <- out %>%
    mutate(
      .book_lower = tolower(as.character(bookmaker)),
      .is_benchmark = .book_lower == benchmark_book,
      .book_rank = match(.book_lower, book_pref),
      .book_rank = ifelse(is.na(.book_rank), 999L, .book_rank)
    ) %>%
    group_by(across(all_of(group_cols)))

  if (isTRUE(require_benchmark)) {
    out <- out %>%
      mutate(.has_benchmark = any(.is_benchmark, na.rm = TRUE)) %>%
      arrange(desc(.is_benchmark), .book_rank, .by_group = TRUE) %>%
      filter(.has_benchmark | row_number() == 1L) %>%
      slice(1L)
  } else {
    out <- out %>%
      arrange(desc(.is_benchmark), .book_rank, .by_group = TRUE) %>%
      slice(1L)
  }

  out %>%
    ungroup() %>%
    dplyr::select(-dplyr::any_of(c(".book_lower", ".is_benchmark", ".book_rank", ".has_benchmark")))
}

.bt_extract_snapshot_rows <- function(file_path) {
  if (!file.exists(file_path)) return(tibble())
  dt_chr <- sub("^simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(file_path))
  dt <- as.Date(dt_chr)
  if (is.na(dt)) return(tibble())

  snap <- tryCatch(readRDS(file_path), error = function(e) NULL)
  if (is.null(snap) || length(snap) == 0) return(tibble())

  rows <- list()
  for (g in snap) {
    if (!is.list(g) || length(g) == 0) next
    props <- g[["prop_probs"]] %||% if (length(g) >= 2L && is.data.frame(g[[2]])) g[[2]] else NULL
    if (is.null(props) || !is.data.frame(props) || nrow(props) == 0) next

    stat_col <- if ("stat" %in% names(props)) "stat" else if ("stat_type" %in% names(props)) "stat_type" else NA_character_
    if (is.na(stat_col) || !"line" %in% names(props)) next
    over_col <- if ("over_odds" %in% names(props)) "over_odds" else if ("odds_over" %in% names(props)) "odds_over" else NA_character_
    under_col <- if ("under_odds" %in% names(props)) "under_odds" else if ("odds_under" %in% names(props)) "odds_under" else NA_character_
    if (is.na(over_col) || is.na(under_col)) next

    n <- nrow(props)
    gid <- as.character(g[["game_id"]] %||% NA_character_)
    home <- as.character(g[["home_team"]] %||% NA_character_)
    away <- as.character(g[["away_team"]] %||% NA_character_)
    event_vals <- if ("event_id" %in% names(props)) as.character(props$event_id) else rep(gid, n)
    game_vals <- if ("game_id" %in% names(props)) as.character(props$game_id) else event_vals

    rows[[length(rows) + 1L]] <- tibble(
      game_date = as.Date(dt),
      game_id = as.character(game_vals),
      event_id = as.character(event_vals),
      home_team = if ("home_team" %in% names(props)) as.character(props$home_team) else rep(home, n),
      away_team = if ("away_team" %in% names(props)) as.character(props$away_team) else rep(away, n),
      player_id = if ("player_id" %in% names(props)) as.character(props$player_id) else rep(NA_character_, n),
      player_name = if ("player_name" %in% names(props)) as.character(props$player_name) else rep(NA_character_, n),
      team = if ("team" %in% names(props)) as.character(props$team) else rep(NA_character_, n),
      stat = tolower(as.character(props[[stat_col]])),
      line = suppressWarnings(as.numeric(props$line)),
      over_odds = suppressWarnings(as.numeric(props[[over_col]])),
      under_odds = suppressWarnings(as.numeric(props[[under_col]])),
      prob_over = if ("prob_over" %in% names(props)) suppressWarnings(as.numeric(props$prob_over)) else NA_real_,
      prob_over_cal = if ("prob_over_cal" %in% names(props)) suppressWarnings(as.numeric(props$prob_over_cal)) else NA_real_,
      blended_prob_over = if ("blended_prob_over" %in% names(props)) suppressWarnings(as.numeric(props$blended_prob_over)) else NA_real_,
      prob_over_recal = if ("prob_over_recal" %in% names(props)) suppressWarnings(as.numeric(props$prob_over_recal)) else NA_real_,
      market_prob_over = if ("market_prob_over" %in% names(props)) suppressWarnings(as.numeric(props$market_prob_over)) else NA_real_,
      bookmaker = if ("bookmaker" %in% names(props)) as.character(props$bookmaker) else if ("sportsbook" %in% names(props)) as.character(props$sportsbook) else "snapshot",
      commence_time_utc = if ("commence_time_utc" %in% names(props)) as.character(props$commence_time_utc) else if ("commence_time_utc" %in% names(g)) rep(as.character(g[["commence_time_utc"]]), n) else NA_character_,
      line_timestamp_utc = if ("last_update_utc" %in% names(props)) as.character(props$last_update_utc) else if ("last_update" %in% names(props)) as.character(props$last_update) else NA_character_,
      source = if ("source" %in% names(props)) as.character(props$source) else "snapshot_archive",
      snapshot_file = basename(file_path)
    )
  }

  if (length(rows) == 0) return(tibble())
  combined <- bind_rows(rows)

  ## Closing-line filter: keep only the last line captured before game tip-off.
  ## If timestamps are missing, all rows pass through (no data lost).
  if ("line_timestamp_utc" %in% names(combined) && "game_date" %in% names(combined)) {
    has_ts <- !is.na(combined$line_timestamp_utc) & nzchar(combined$line_timestamp_utc)
    if (any(has_ts)) {
      combined <- combined %>%
        mutate(
          .ts = suppressWarnings(as.POSIXct(line_timestamp_utc, tz = "UTC"))
        )
      ## If commence_time is available, filter to pre-tip lines
      ct_col <- if ("commence_time_utc" %in% names(combined)) "commence_time_utc" else if ("commence_time" %in% names(combined)) "commence_time" else NA_character_
      if (!is.na(ct_col)) {
        combined <- combined %>%
          mutate(.ct = suppressWarnings(as.POSIXct(.data[[ct_col]], tz = "UTC"))) %>%
          group_by(game_id, player_name, stat, bookmaker) %>%
          filter(is.na(.ts) | is.na(.ct) | .ts <= .ct) %>%
          ungroup() %>%
          dplyr::select(-dplyr::any_of(".ct"))
      }
      ## Keep only the latest line per player/stat/book combination
      combined <- combined %>%
        group_by(game_id, player_name, stat, bookmaker) %>%
        {if (".ts" %in% names(.)) {
          arrange(., desc(.ts)) %>% slice(1L)
        } else {
          slice(., 1L)
        }} %>%
        ungroup() %>%
        dplyr::select(-dplyr::any_of(".ts"))
    }
  }

  combined %>%
    mutate(
      market_key = paste(
        as.character(game_id),
        ifelse(is.na(player_id) | !nzchar(player_id), .bt_norm_name(player_name), as.character(player_id)),
        as.character(stat),
        format(suppressWarnings(as.numeric(line)), nsmall = 2, trim = TRUE),
        tolower(as.character(bookmaker)),
        as.character(line_timestamp_utc %||% ""),
        sep = "|"
      )
    ) %>%
    filter(!is.na(line), !is.na(over_odds), !is.na(under_odds), !is.na(stat), nzchar(stat), !is.na(player_name), nzchar(player_name)) %>%
    distinct(market_key, .keep_all = TRUE) %>%
    .bt_select_benchmark_rows()
}

.bt_build_team_context <- function(logs,
                                   blowout_margin = if (exists("BACKTEST_BLOWOUT_MARGIN_POINTS")) BACKTEST_BLOWOUT_MARGIN_POINTS else 20L) {
  if (is.null(logs) || !is.data.frame(logs) || nrow(logs) == 0) return(tibble())
  blowout_margin <- suppressWarnings(as.numeric(blowout_margin))
  if (is.na(blowout_margin) || blowout_margin <= 0) blowout_margin <- 20

  base <- as_tibble(logs) %>%
    mutate(
      game_id = as.character(game_id),
      game_date = as.Date(game_date),
      team = .bt_team_norm(team),
      opponent = .bt_team_norm(opponent),
      points = suppressWarnings(as.numeric(points))
    ) %>%
    filter(!is.na(game_id), nzchar(game_id), !is.na(game_date), !is.na(team), nzchar(team))

  if (nrow(base) == 0) return(tibble())

  team_points <- base %>%
    group_by(game_id, game_date, team) %>%
    summarise(team_points = sum(points, na.rm = TRUE), .groups = "drop")

  matchup <- base %>%
    filter(!is.na(opponent), nzchar(opponent)) %>%
    group_by(game_id, game_date, team) %>%
    summarise(opponent = first(opponent), .groups = "drop")

  out <- matchup %>%
    left_join(team_points, by = c("game_id", "game_date", "team")) %>%
    left_join(
      team_points %>% rename(opponent = team, opp_points = team_points),
      by = c("game_id", "game_date", "opponent")
    ) %>%
    mutate(
      context_point_diff = suppressWarnings(as.numeric(team_points - opp_points)),
      context_total_points = suppressWarnings(as.numeric(team_points + opp_points)),
      context_blowout_flag = as.integer(!is.na(context_point_diff) & abs(context_point_diff) >= blowout_margin)
    ) %>%
    arrange(team, game_date) %>%
    group_by(team) %>%
    mutate(
      .row_id = row_number(),
      .cum_blowout = cumsum(replace_na(context_blowout_flag, 0L)),
      context_prior_blowout_rate = ifelse(
        .row_id <= 1L,
        NA_real_,
        suppressWarnings((.cum_blowout - replace_na(context_blowout_flag, 0L)) / (.row_id - 1L))
      ),
      context_rest_days = as.numeric(game_date - lag(game_date)) - 1
    ) %>%
    ungroup() %>%
    transmute(
      game_id = as.character(game_id),
      game_date = as.Date(game_date),
      team = as.character(team),
      opponent = as.character(opponent),
      context_team_points = suppressWarnings(as.numeric(team_points)),
      context_opp_points = suppressWarnings(as.numeric(opp_points)),
      context_point_diff = suppressWarnings(as.numeric(context_point_diff)),
      context_total_points = suppressWarnings(as.numeric(context_total_points)),
      context_blowout_flag = suppressWarnings(as.integer(context_blowout_flag)),
      context_prior_blowout_rate = suppressWarnings(as.numeric(context_prior_blowout_rate)),
      context_rest_days = suppressWarnings(as.numeric(context_rest_days))
    )

  out
}

.bt_build_stats_context_rows <- function(logs,
                                         start_date,
                                         end_date,
                                         window_games = if (exists("BACKTEST_STATS_ANCHOR_WINDOW_GAMES")) BACKTEST_STATS_ANCHOR_WINDOW_GAMES else 12L,
                                         min_games = if (exists("BACKTEST_STATS_ANCHOR_MIN_GAMES")) BACKTEST_STATS_ANCHOR_MIN_GAMES else 6L,
                                         minute_threshold = if (exists("BACKTEST_MINUTE_RESTRICTION_THRESHOLD")) BACKTEST_MINUTE_RESTRICTION_THRESHOLD else if (exists("MIN_PROJECTED_MINUTES")) MIN_PROJECTED_MINUTES else 24L) {
  if (is.null(logs) || !is.data.frame(logs) || nrow(logs) == 0) return(tibble())
  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)
  if (is.na(start_date) || is.na(end_date) || end_date < start_date) return(tibble())

  window_games <- suppressWarnings(as.integer(window_games))
  min_games <- suppressWarnings(as.integer(min_games))
  minute_threshold <- suppressWarnings(as.numeric(minute_threshold))
  if (is.na(window_games) || window_games < 3L) window_games <- 12L
  if (is.na(min_games) || min_games < 2L) min_games <- 6L
  if (is.na(minute_threshold) || minute_threshold <= 0) minute_threshold <- 24

  core <- as_tibble(logs) %>%
    mutate(
      game_date = as.Date(game_date),
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      player_name = as.character(player_name),
      team = .bt_team_norm(team),
      opponent = .bt_team_norm(opponent),
      minutes = suppressWarnings(as.numeric(minutes)),
      points = suppressWarnings(as.numeric(points)),
      rebounds = suppressWarnings(as.numeric(rebounds)),
      assists = suppressWarnings(as.numeric(assists))
    ) %>%
    filter(
      !is.na(game_date),
      game_date >= as.Date(start_date),
      game_date <= as.Date(end_date),
      !is.na(game_id), nzchar(game_id),
      !is.na(player_name), nzchar(player_name),
      !is.na(team), nzchar(team)
    ) %>%
    arrange(player_name, game_date, game_id)

  if (nrow(core) == 0) return(tibble())

  context_tbl <- .bt_build_team_context(logs)
  if (nrow(context_tbl) > 0) {
    core <- core %>%
      left_join(context_tbl, by = c("game_id", "game_date", "team", "opponent"))
  }
  if (!"context_team_points" %in% names(core)) core$context_team_points <- NA_real_
  if (!"context_opp_points" %in% names(core)) core$context_opp_points <- NA_real_
  if (!"context_point_diff" %in% names(core)) core$context_point_diff <- NA_real_
  if (!"context_total_points" %in% names(core)) core$context_total_points <- NA_real_
  if (!"context_blowout_flag" %in% names(core)) core$context_blowout_flag <- NA_integer_
  if (!"context_prior_blowout_rate" %in% names(core)) core$context_prior_blowout_rate <- NA_real_
  if (!"context_rest_days" %in% names(core)) core$context_rest_days <- NA_real_

  long <- core %>%
    dplyr::select(
      game_date, game_id, player_id, player_name, team, opponent, minutes,
      points, rebounds, assists,
      context_team_points, context_opp_points, context_point_diff, context_total_points,
      context_blowout_flag, context_prior_blowout_rate, context_rest_days
    ) %>%
    pivot_longer(
      cols = c(points, rebounds, assists),
      names_to = "stat",
      values_to = "actual_value"
    ) %>%
    mutate(
      stat = tolower(as.character(stat)),
      .player_key = ifelse(!is.na(player_id) & nzchar(player_id), player_id, .bt_norm_name(player_name))
    ) %>%
    arrange(.player_key, stat, game_date, game_id)

  out_rows <- list()
  split_groups <- split(seq_len(nrow(long)), paste(long$.player_key, long$stat, sep = "|"))
  for (idxs in split_groups) {
    g <- long[idxs, , drop = FALSE]
    if (nrow(g) <= min_games) next
    vals <- suppressWarnings(as.numeric(g$actual_value))
    mins <- suppressWarnings(as.numeric(g$minutes))
    for (i in seq_len(nrow(g))) {
      hist_end <- i - 1L
      if (hist_end < 1L) next
      hist_start <- max(1L, hist_end - window_games + 1L)
      hidx <- hist_start:hist_end
      hist_vals <- vals[hidx]
      hist_vals <- hist_vals[!is.na(hist_vals)]
      if (length(hist_vals) < min_games) next
      hist_mins <- mins[hidx]
      minutes_recent_mean <- if (all(is.na(hist_mins))) NA_real_ else suppressWarnings(mean(hist_mins, na.rm = TRUE))
      minute_restriction_flag <- as.integer(!is.na(minutes_recent_mean) && minutes_recent_mean < minute_threshold)
      expected_value <- suppressWarnings(mean(hist_vals))
      expected_sd <- suppressWarnings(stats::sd(hist_vals))
      if (is.na(expected_sd)) expected_sd <- NA_real_

      out_rows[[length(out_rows) + 1L]] <- tibble(
        game_date = as.Date(g$game_date[[i]]),
        game_id = as.character(g$game_id[[i]]),
        player_id = as.character(g$player_id[[i]] %||% NA_character_),
        player_name = as.character(g$player_name[[i]]),
        team = as.character(g$team[[i]]),
        opponent = as.character(g$opponent[[i]] %||% NA_character_),
        stat = as.character(g$stat[[i]]),
        actual_value = suppressWarnings(as.numeric(g$actual_value[[i]])),
        expected_value = suppressWarnings(as.numeric(expected_value)),
        expected_sd = suppressWarnings(as.numeric(expected_sd)),
        context_team_points = suppressWarnings(as.numeric(g$context_team_points[[i]])),
        context_opp_points = suppressWarnings(as.numeric(g$context_opp_points[[i]])),
        context_point_diff = suppressWarnings(as.numeric(g$context_point_diff[[i]])),
        context_total_points = suppressWarnings(as.numeric(g$context_total_points[[i]])),
        context_blowout_flag = suppressWarnings(as.integer(g$context_blowout_flag[[i]])),
        context_prior_blowout_rate = suppressWarnings(as.numeric(g$context_prior_blowout_rate[[i]])),
        context_rest_days = suppressWarnings(as.numeric(g$context_rest_days[[i]])),
        context_minutes_recent_mean = suppressWarnings(as.numeric(minutes_recent_mean)),
        context_minutes_restriction_flag = suppressWarnings(as.integer(minute_restriction_flag)),
        source = "stats_context"
      )
    }
  }

  if (length(out_rows) == 0) return(tibble())
  bind_rows(out_rows) %>%
    filter(!is.na(game_date), !is.na(actual_value), !is.na(stat), nzchar(stat))
}

.bt_resolve_actuals <- function(bt_df, logs) {
  if (is.null(bt_df) || nrow(bt_df) == 0) return(bt_df)

  make_unresolved <- function(df) {
    df$actual_value <- NA_real_
    df$actual_push <- NA_integer_
    df$actual_over <- NA_real_
    df$resolution_method <- NA_character_
    df$match_reason <- NA_character_
    df$match_confidence <- NA_real_
    df$match_mismatch_flags <- NA_character_
    df$resolved_game_date <- as.Date(NA)
    df
  }

  if (is.null(logs) || nrow(logs) == 0) return(make_unresolved(bt_df))

  work <- bt_df %>%
    mutate(
      game_date = as.Date(game_date),
      stat = tolower(as.character(stat)),
      player_id = as.character(player_id),
      game_id = as.character(game_id),
      .name_norm = .bt_norm_name(player_name),
      .team_norm = .bt_team_norm(if ("team" %in% names(bt_df)) team else NA_character_),
      .home_norm = .bt_team_norm(if ("home_team" %in% names(bt_df)) home_team else NA_character_),
      .away_norm = .bt_team_norm(if ("away_team" %in% names(bt_df)) away_team else NA_character_),
      .matchup_any = .bt_team_pair_key(.home_norm, .away_norm, directional = FALSE),
      .commence_utc = .bt_parse_utc(if ("commence_time_utc" %in% names(bt_df)) commence_time_utc else NA_character_),
      .commence_et_date = as.Date(format(.commence_utc, tz = "America/New_York", format = "%Y-%m-%d")),
      .rollover_allowed = !is.na(.commence_et_date) & !is.na(game_date) &
        abs(suppressWarnings(as.integer(.commence_et_date - game_date))) == 1L
    )

  actual_base <- logs %>%
    mutate(
      game_date = as.Date(game_date),
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      player_name = as.character(player_name),
      .name_norm = .bt_norm_name(player_name),
      .team_norm = .bt_team_norm(if ("team" %in% names(logs)) team else NA_character_),
      .opp_norm = .bt_team_norm(if ("opponent" %in% names(logs)) opponent else NA_character_),
      minutes = suppressWarnings(as.numeric(if ("minutes" %in% names(logs)) minutes else NA_real_)),
      points = suppressWarnings(as.numeric(points)),
      rebounds = suppressWarnings(as.numeric(rebounds)),
      assists = suppressWarnings(as.numeric(assists)),
      pra = points + rebounds + assists,
      .is_active = .bt_active_participation(
        minutes = if ("minutes" %in% names(logs)) minutes else NA_real_,
        points = points,
        rebounds = rebounds,
        assists = assists
      )
    ) %>%
    filter(.is_active)

  if (nrow(actual_base) == 0) return(make_unresolved(bt_df))

  game_matchup_map <- actual_base %>%
    mutate(.matchup_seed = .bt_team_pair_key(.team_norm, .opp_norm, directional = FALSE)) %>%
    group_by(game_date, game_id) %>%
    summarise(
      .matchup_any = {
        seeds <- unique(.matchup_seed[!is.na(.matchup_seed) & nzchar(.matchup_seed)])
        if (length(seeds) > 0) {
          seeds[[1]]
        } else {
          teams <- sort(unique(.team_norm[!is.na(.team_norm) & nzchar(.team_norm)]))
          if (length(teams) >= 2) paste(teams[1:2], collapse = "|") else NA_character_
        }
      },
      .groups = "drop"
    )

  actual_long <- actual_base %>%
    dplyr::select(game_date, game_id, player_id, .name_norm, .team_norm, minutes, points, rebounds, assists, pra) %>%
    pivot_longer(
      cols = c(points, rebounds, assists, pra),
      names_to = "stat",
      values_to = "actual_value"
    ) %>%
    mutate(stat = tolower(as.character(stat))) %>%
    left_join(game_matchup_map, by = c("game_date", "game_id")) %>%
    filter(!is.na(actual_value))

  if (nrow(actual_long) == 0) return(make_unresolved(bt_df))

  by_id <- actual_long %>%
    filter(!is.na(game_id), nzchar(game_id), !is.na(player_id), nzchar(player_id)) %>%
    dplyr::select(game_id, player_id, stat, actual_value, game_date, .team_norm, .matchup_any) %>%
    group_by(game_id, player_id, stat) %>%
    summarise(
      actual_value_id = first(actual_value),
      id_game_date = first(game_date),
      id_team_norm = first(.team_norm),
      id_matchup_any = first(.matchup_any),
      .groups = "drop"
    )

  by_date_team_player <- actual_long %>%
    filter(
      !is.na(game_date),
      !is.na(.matchup_any), nzchar(.matchup_any),
      !is.na(.name_norm), nzchar(.name_norm),
      !is.na(.team_norm), nzchar(.team_norm)
    ) %>%
    dplyr::select(game_date, .matchup_any, .name_norm, .team_norm, stat, actual_value, game_id) %>%
    group_by(game_date, .matchup_any, .name_norm, .team_norm, stat) %>%
    summarise(
      actual_value_dtp = first(actual_value),
      dtp_game_date = first(game_date),
      dtp_game_id = first(game_id),
      dtp_team_norm = first(.team_norm),
      .groups = "drop"
    )

  by_date_match_name <- actual_long %>%
    filter(
      !is.na(game_date),
      !is.na(.matchup_any), nzchar(.matchup_any),
      !is.na(.name_norm), nzchar(.name_norm)
    ) %>%
    dplyr::select(game_date, .matchup_any, .name_norm, stat, actual_value, game_id, .team_norm) %>%
    group_by(game_date, .matchup_any, .name_norm, stat) %>%
    summarise(
      actual_value_dname = {
        vals <- unique(actual_value[!is.na(actual_value)])
        if (length(vals) == 1L) vals[[1]] else NA_real_
      },
      dname_game_date = first(game_date),
      dname_game_id = first(game_id),
      dname_team_norm = {
        tms <- unique(.team_norm[!is.na(.team_norm) & nzchar(.team_norm)])
        if (length(tms) == 1L) tms[[1]] else NA_character_
      },
      dname_ambiguous = dplyr::n_distinct(game_id) > 1L || dplyr::n_distinct(.team_norm[!is.na(.team_norm) & nzchar(.team_norm)]) > 1L,
      .groups = "drop"
    )

  by_roll_plus <- actual_long %>%
    filter(
      !is.na(game_date),
      !is.na(.matchup_any), nzchar(.matchup_any),
      !is.na(.name_norm), nzchar(.name_norm),
      !is.na(.team_norm), nzchar(.team_norm)
    ) %>%
    transmute(
      roll_bt_date = as.Date(game_date - 1L),
      .matchup_any,
      .name_norm,
      .team_norm,
      stat,
      actual_value_roll_plus = actual_value,
      roll_plus_game_date = as.Date(game_date),
      roll_plus_game_id = as.character(game_id)
    ) %>%
    group_by(roll_bt_date, .matchup_any, .name_norm, .team_norm, stat) %>%
    summarise(
      actual_value_roll_plus = first(actual_value_roll_plus),
      roll_plus_game_date = first(roll_plus_game_date),
      roll_plus_game_id = first(roll_plus_game_id),
      .groups = "drop"
    )

  by_roll_minus <- actual_long %>%
    filter(
      !is.na(game_date),
      !is.na(.matchup_any), nzchar(.matchup_any),
      !is.na(.name_norm), nzchar(.name_norm),
      !is.na(.team_norm), nzchar(.team_norm)
    ) %>%
    transmute(
      roll_bt_date = as.Date(game_date + 1L),
      .matchup_any,
      .name_norm,
      .team_norm,
      stat,
      actual_value_roll_minus = actual_value,
      roll_minus_game_date = as.Date(game_date),
      roll_minus_game_id = as.character(game_id)
    ) %>%
    group_by(roll_bt_date, .matchup_any, .name_norm, .team_norm, stat) %>%
    summarise(
      actual_value_roll_minus = first(actual_value_roll_minus),
      roll_minus_game_date = first(roll_minus_game_date),
      roll_minus_game_id = first(roll_minus_game_id),
      .groups = "drop"
    )

  out <- work %>%
    left_join(by_id, by = c("game_id", "player_id", "stat")) %>%
    left_join(by_date_team_player, by = c("game_date", ".matchup_any", ".name_norm", ".team_norm", "stat")) %>%
    left_join(by_date_match_name, by = c("game_date", ".matchup_any", ".name_norm", "stat")) %>%
    left_join(by_roll_plus, by = c("game_date" = "roll_bt_date", ".matchup_any", ".name_norm", ".team_norm", "stat")) %>%
    left_join(by_roll_minus, by = c("game_date" = "roll_bt_date", ".matchup_any", ".name_norm", ".team_norm", "stat"))

  team_outside_matchup <- !is.na(out$.team_norm) & !is.na(out$.home_norm) & !is.na(out$.away_norm) &
    !(out$.team_norm == out$.home_norm | out$.team_norm == out$.away_norm)
  id_team_mismatch <- !is.na(out$actual_value_id) & !is.na(out$.team_norm) & !is.na(out$id_team_norm) &
    out$.team_norm != out$id_team_norm
  id_matchup_mismatch <- !is.na(out$actual_value_id) & !is.na(out$.matchup_any) & !is.na(out$id_matchup_any) &
    out$.matchup_any != out$id_matchup_any
  id_valid <- !is.na(out$actual_value_id) & !id_team_mismatch & !id_matchup_mismatch
  dtp_valid <- !is.na(out$actual_value_dtp) &
    (!is.na(out$.matchup_any) & nzchar(out$.matchup_any))
  dname_team_mismatch <- !is.na(out$actual_value_dname) & !is.na(out$.team_norm) & !is.na(out$dname_team_norm) &
    out$.team_norm != out$dname_team_norm
  dname_valid <- !is.na(out$actual_value_dname) &
    (!is.na(out$.matchup_any) & nzchar(out$.matchup_any)) &
    !(out$dname_ambiguous %in% TRUE) &
    !dname_team_mismatch
  roll_plus_valid <- !is.na(out$actual_value_roll_plus) &
    (out$.rollover_allowed %in% TRUE) &
    !is.na(out$.commence_et_date) &
    !is.na(out$roll_plus_game_date) &
    (as.Date(out$roll_plus_game_date) == as.Date(out$.commence_et_date))
  roll_minus_valid <- !is.na(out$actual_value_roll_minus) &
    (out$.rollover_allowed %in% TRUE) &
    !is.na(out$.commence_et_date) &
    !is.na(out$roll_minus_game_date) &
    (as.Date(out$roll_minus_game_date) == as.Date(out$.commence_et_date))

  actual_value <- rep(NA_real_, nrow(out))
  resolved_game_date <- as.Date(rep(NA_character_, nrow(out)))
  match_reason <- rep(NA_character_, nrow(out))

  idx_id <- which(id_valid)
  if (length(idx_id) > 0) {
    actual_value[idx_id] <- suppressWarnings(as.numeric(out$actual_value_id[idx_id]))
    resolved_game_date[idx_id] <- as.Date(out$id_game_date[idx_id])
    match_reason[idx_id] <- "game_id"
  }

  idx_dtp <- which(is.na(match_reason) & dtp_valid)
  if (length(idx_dtp) > 0) {
    actual_value[idx_dtp] <- suppressWarnings(as.numeric(out$actual_value_dtp[idx_dtp]))
    resolved_game_date[idx_dtp] <- as.Date(out$dtp_game_date[idx_dtp])
    match_reason[idx_dtp] <- "date_team_player"
  }

  idx_dname <- which(is.na(match_reason) & dname_valid)
  if (length(idx_dname) > 0) {
    actual_value[idx_dname] <- suppressWarnings(as.numeric(out$actual_value_dname[idx_dname]))
    resolved_game_date[idx_dname] <- as.Date(out$dname_game_date[idx_dname])
    match_reason[idx_dname] <- "date_team_player"
  }

  idx_roll_plus <- which(is.na(match_reason) & roll_plus_valid)
  if (length(idx_roll_plus) > 0) {
    actual_value[idx_roll_plus] <- suppressWarnings(as.numeric(out$actual_value_roll_plus[idx_roll_plus]))
    resolved_game_date[idx_roll_plus] <- as.Date(out$roll_plus_game_date[idx_roll_plus])
    match_reason[idx_roll_plus] <- "rollover_date_team_player"
  }

  idx_roll_minus <- which(is.na(match_reason) & roll_minus_valid)
  if (length(idx_roll_minus) > 0) {
    actual_value[idx_roll_minus] <- suppressWarnings(as.numeric(out$actual_value_roll_minus[idx_roll_minus]))
    resolved_game_date[idx_roll_minus] <- as.Date(out$roll_minus_game_date[idx_roll_minus])
    match_reason[idx_roll_minus] <- "rollover_date_team_player"
  }

  match_confidence <- ifelse(
    match_reason == "game_id", 1.00,
    ifelse(match_reason == "date_team_player", 0.92,
      ifelse(match_reason == "rollover_date_team_player", 0.75, NA_real_)
    )
  )

  rollover_candidate_present <- !is.na(out$actual_value_roll_plus) | !is.na(out$actual_value_roll_minus)
  rollover_not_confirmed <- rollover_candidate_present & !(roll_plus_valid | roll_minus_valid)
  missing_matchup <- is.na(out$.matchup_any) | !nzchar(as.character(out$.matchup_any))

  mismatch_flags <- vapply(seq_len(nrow(out)), function(i) {
    flags <- character(0)
    if (isTRUE(team_outside_matchup[[i]])) flags <- c(flags, "team_outside_matchup")
    if (isTRUE(id_team_mismatch[[i]])) flags <- c(flags, "id_team_mismatch")
    if (isTRUE(id_matchup_mismatch[[i]])) flags <- c(flags, "id_matchup_mismatch")
    if (isTRUE(dname_team_mismatch[[i]])) flags <- c(flags, "name_team_mismatch")
    if (isTRUE(out$dname_ambiguous[[i]])) flags <- c(flags, "name_match_ambiguous")
    if (isTRUE(rollover_not_confirmed[[i]])) flags <- c(flags, "rollover_not_confirmed")
    if (isTRUE(missing_matchup[[i]])) flags <- c(flags, "missing_matchup")
    if (length(flags) == 0) NA_character_ else paste(unique(flags), collapse = ";")
  }, character(1))

  outcome <- .bt_resolve_prop_outcome(
    actual_value = actual_value,
    line = out$line,
    push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude"
  )

  out$actual_value <- actual_value
  out$resolved_game_date <- resolved_game_date
  out$match_reason <- match_reason
  out$resolution_method <- match_reason
  out$match_confidence <- suppressWarnings(as.numeric(match_confidence))
  out$match_mismatch_flags <- mismatch_flags
  out$actual_push <- suppressWarnings(as.integer(outcome$actual_push))
  out$actual_over <- suppressWarnings(as.numeric(outcome$actual_over))

  ## Keep resolver backward-compatible with lean historical fixtures.
  required_date <- c("game_date", "resolved_game_date")
  required_num <- c(
    "line", "over_odds", "under_odds",
    "prob_over", "prob_over_cal", "blended_prob_over", "prob_over_recal", "market_prob_over",
    "actual_value", "actual_over", "match_confidence",
    "context_team_points", "context_opp_points", "context_point_diff",
    "context_total_points", "context_prior_blowout_rate", "context_rest_days",
    "context_minutes_recent_mean"
  )
  required_int <- c("actual_push", "context_blowout_flag", "context_minutes_restriction_flag")
  required_chr <- c(
    "game_id", "event_id", "home_team", "away_team",
    "player_id", "player_name", "team", "stat", "bookmaker",
    "commence_time_utc", "line_timestamp_utc", "market_key", "source", "snapshot_file",
    "resolution_method", "match_reason", "match_mismatch_flags"
  )
  for (nm in required_date) if (!nm %in% names(out)) out[[nm]] <- as.Date(NA)
  for (nm in required_num) if (!nm %in% names(out)) out[[nm]] <- NA_real_
  for (nm in required_int) if (!nm %in% names(out)) out[[nm]] <- NA_integer_
  for (nm in required_chr) if (!nm %in% names(out)) out[[nm]] <- NA_character_

  out %>%
    dplyr::select(
      game_date, game_id, event_id, home_team, away_team,
      player_id, player_name, team, stat, line, over_odds, under_odds,
      prob_over, prob_over_cal, blended_prob_over, prob_over_recal, market_prob_over,
      bookmaker, commence_time_utc, line_timestamp_utc, market_key, source, snapshot_file,
      context_team_points, context_opp_points, context_point_diff, context_total_points,
      context_blowout_flag, context_prior_blowout_rate, context_rest_days,
      context_minutes_recent_mean, context_minutes_restriction_flag,
      actual_value, actual_push, actual_over,
      resolution_method, match_reason, match_confidence, match_mismatch_flags, resolved_game_date,
      -dplyr::any_of(c(
        ".name_norm", ".team_norm", ".home_norm", ".away_norm", ".matchup_any",
        ".commence_utc", ".commence_et_date", ".rollover_allowed",
        "actual_value_id", "id_game_date", "id_team_norm", "id_matchup_any",
        "actual_value_dtp", "dtp_game_date", "dtp_game_id", "dtp_team_norm",
        "actual_value_dname", "dname_game_date", "dname_game_id", "dname_team_norm", "dname_ambiguous",
        "actual_value_roll_plus", "roll_plus_game_date", "roll_plus_game_id",
        "actual_value_roll_minus", "roll_minus_game_date", "roll_minus_game_id"
      ))
    )
}

build_backtest_csv_from_snapshots <- function(snapshot_dir = file.path("data", "snapshots"),
                                              out_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
                                              start_date = NULL,
                                              end_date = Sys.Date() - 1,
                                              min_rows = 50L,
                                              allow_stats_fallback = if (exists("BACKTEST_ALLOW_STATS_ANCHOR_FALLBACK")) isTRUE(BACKTEST_ALLOW_STATS_ANCHOR_FALLBACK) else TRUE) {
  .bt_meta <- function(file = NA_character_, rows = 0L, resolved_rows = 0L, accuracy = NA_real_,
                       resolved_non_push = 0L, push_rows = 0L, push_rate = NA_real_, resolved_span_days = 0L,
                       stats_anchor_rows = 0L, stats_context_file = NA_character_) {
    list(
      file = file,
      rows = as.integer(rows),
      resolved_rows = as.integer(resolved_rows),
      resolved_non_push = as.integer(resolved_non_push),
      push_rows = as.integer(push_rows),
      push_rate = suppressWarnings(as.numeric(push_rate)),
      resolved_span_days = as.integer(resolved_span_days),
      accuracy = suppressWarnings(as.numeric(accuracy)),
      stats_anchor_rows = as.integer(stats_anchor_rows),
      stats_context_file = as.character(stats_context_file %||% NA_character_)
    )
  }

  min_rows <- suppressWarnings(as.integer(min_rows %||% 1L))
  if (is.na(min_rows) || min_rows < 1L) min_rows <- 1L
  end_date <- as.Date(end_date)
  if (is.na(end_date)) end_date <- as.Date(Sys.Date() - 1L)
  start_date <- if (is.null(start_date)) NA else as.Date(start_date)

  bt_rows <- tibble()
  files <- character(0)
  if (dir.exists(snapshot_dir)) {
    files <- list.files(snapshot_dir, pattern = "^simulation_results_\\d{4}-\\d{2}-\\d{2}\\.rds$", full.names = TRUE)
    if (length(files) > 0) {
      file_dates <- as.Date(sub("^simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(files)))
      keep <- !is.na(file_dates)
      if (!is.na(start_date)) keep <- keep & (file_dates >= as.Date(start_date))
      if (!is.na(end_date)) keep <- keep & (file_dates <= as.Date(end_date))
      files <- files[keep]
      if (length(files) > 0) {
        bt_rows <- bind_rows(lapply(files, .bt_extract_snapshot_rows))
      }
    }
  }

  range_start <- if (!is.na(start_date)) {
    as.Date(start_date)
  } else if (nrow(bt_rows) > 0) {
    suppressWarnings(min(as.Date(bt_rows$game_date), na.rm = TRUE))
  } else {
    suppressWarnings(as.Date(end_date) - 45L)
  }
  range_end <- if (!is.na(end_date)) {
    as.Date(end_date)
  } else if (nrow(bt_rows) > 0) {
    suppressWarnings(max(as.Date(bt_rows$game_date), na.rm = TRUE))
  } else {
    suppressWarnings(as.Date(Sys.Date() - 1L))
  }
  if (is.na(range_start) || is.na(range_end) || range_end < range_start) {
    return(.bt_meta())
  }

  logs <- tibble()
  if (exists("safe_load_player_logs", mode = "function")) {
    logs <- tryCatch(
      safe_load_player_logs(range_start, range_end, force_refresh = FALSE),
      error = function(e) tibble()
    )
  }

  stats_anchor_rows <- tibble()
  stats_context_file <- NA_character_
  if (isTRUE(allow_stats_fallback) && exists(".bt_build_stats_context_rows", mode = "function") && nrow(logs) > 0) {
    stats_anchor_rows <- tryCatch(
      .bt_build_stats_context_rows(
        logs = logs,
        start_date = range_start,
        end_date = range_end
      ),
      error = function(e) tibble()
    )
    if (nrow(stats_anchor_rows) > 0) {
      dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
      stats_context_file <- file.path(
        out_dir,
        sprintf("context_backtest_%s_%s.csv", format(range_start, "%Y-%m-%d"), format(range_end, "%Y-%m-%d"))
      )
      utils::write.csv(stats_anchor_rows, stats_context_file, row.names = FALSE)
    }
  }

  if (nrow(bt_rows) == 0) {
    return(.bt_meta(rows = 0L, stats_anchor_rows = nrow(stats_anchor_rows), stats_context_file = stats_context_file))
  }

  bt_rows <- bt_rows %>% arrange(game_date, game_id, player_name, stat, line)
  if (nrow(bt_rows) < min_rows) {
    return(.bt_meta(rows = nrow(bt_rows), stats_anchor_rows = nrow(stats_anchor_rows), stats_context_file = stats_context_file))
  }

  bt_resolved <- .bt_resolve_actuals(bt_rows, logs)

  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
  out_file <- file.path(
    out_dir,
    sprintf("walk_forward_%s_%s.csv", format(min(bt_resolved$game_date, na.rm = TRUE), "%Y-%m-%d"), format(max(bt_resolved$game_date, na.rm = TRUE), "%Y-%m-%d"))
  )
  utils::write.csv(bt_resolved, out_file, row.names = FALSE)

  resolved_rows <- sum(!is.na(bt_resolved$actual_over))
  push_rows <- if ("actual_push" %in% names(bt_resolved)) {
    sum(!is.na(bt_resolved$actual_push) & suppressWarnings(as.integer(bt_resolved$actual_push)) == 1L, na.rm = TRUE)
  } else {
    0L
  }
  resolved_non_push <- if ("actual_push" %in% names(bt_resolved)) {
    sum(!is.na(bt_resolved$actual_over) & (is.na(bt_resolved$actual_push) | suppressWarnings(as.integer(bt_resolved$actual_push)) != 1L), na.rm = TRUE)
  } else {
    resolved_rows
  }
  resolved_dates <- bt_resolved$game_date[!is.na(bt_resolved$actual_over)]
  if ("actual_push" %in% names(bt_resolved)) {
    resolved_dates <- bt_resolved$game_date[!is.na(bt_resolved$actual_over) & (is.na(bt_resolved$actual_push) | suppressWarnings(as.integer(bt_resolved$actual_push)) != 1L)]
  }
  resolved_span_days <- if (length(resolved_dates) == 0) {
    0L
  } else {
    suppressWarnings(as.integer(max(as.Date(resolved_dates), na.rm = TRUE) - min(as.Date(resolved_dates), na.rm = TRUE) + 1L))
  }
  push_rate <- if (nrow(bt_resolved) > 0) push_rows / nrow(bt_resolved) else NA_real_

  prob_col <- if ("blended_prob_over" %in% names(bt_resolved)) "blended_prob_over" else if ("prob_over" %in% names(bt_resolved)) "prob_over" else NA_character_
  acc <- NA_real_
  if (!is.na(prob_col) && resolved_non_push > 0) {
    p <- suppressWarnings(as.numeric(bt_resolved[[prob_col]]))
    y <- suppressWarnings(as.numeric(bt_resolved$actual_over))
    keep_acc <- !is.na(p) & !is.na(y)
    if ("actual_push" %in% names(bt_resolved)) {
      keep_acc <- keep_acc & (is.na(bt_resolved$actual_push) | suppressWarnings(as.integer(bt_resolved$actual_push)) != 1L)
    }
    if (any(keep_acc)) acc <- mean((p[keep_acc] >= 0.5) == (y[keep_acc] == 1))
  }

  .bt_meta(
    file = out_file,
    rows = nrow(bt_resolved),
    resolved_rows = resolved_rows,
    resolved_non_push = resolved_non_push,
    push_rows = push_rows,
    push_rate = push_rate,
    resolved_span_days = resolved_span_days,
    accuracy = acc,
    stats_anchor_rows = nrow(stats_anchor_rows),
    stats_context_file = stats_context_file
  )
}

