## =============================================================================
## Backtest CSV Builder from Snapshot Archive
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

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

.bt_norm_name <- function(x) {
  x <- tolower(trimws(as.character(x %||% NA_character_)))
  x <- gsub("[^a-z ]", "", x)
  x <- gsub("\\s+", " ", x)
  x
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

  group_cols <- intersect(c("event_id", "game_id", "player_id", "player_name", "stat", "line"), names(out))
  if (length(group_cols) == 0) return(out)

  out <- out %>%
    mutate(
      .book_lower = tolower(as.character(bookmaker)),
      .is_benchmark = .book_lower == benchmark_book
    ) %>%
    group_by(across(all_of(group_cols)))

  if (isTRUE(require_benchmark)) {
    out <- out %>%
      filter(any(.is_benchmark, na.rm = TRUE)) %>%
      arrange(desc(.is_benchmark), .by_group = TRUE) %>%
      slice(1L)
  } else {
    out <- out %>%
      arrange(desc(.is_benchmark), .by_group = TRUE) %>%
      slice(1L)
  }

  out %>%
    ungroup() %>%
    dplyr::select(-.book_lower, -.is_benchmark)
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
      if ("commence_time" %in% names(combined)) {
        combined <- combined %>%
          mutate(.ct = suppressWarnings(as.POSIXct(commence_time, tz = "UTC"))) %>%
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

.bt_resolve_actuals <- function(bt_df, logs) {
  if (is.null(bt_df) || nrow(bt_df) == 0) return(bt_df)
  if (is.null(logs) || nrow(logs) == 0) {
    bt_df$actual_value <- NA_real_
    bt_df$actual_over <- NA_integer_
    bt_df$resolution_method <- NA_character_
    return(bt_df)
  }

  ## Normalize team abbreviation for team-constrained matching
  .bt_team_norm <- function(t) {
    t <- as.character(t)
    if (exists("nba_team_to_abbrev", mode = "function")) {
      t <- nba_team_to_abbrev(t)
    }
    ifelse(is.na(t) | !nzchar(t), NA_character_, toupper(t))
  }

  work <- bt_df %>%
    mutate(
      game_date = as.Date(game_date),
      stat = tolower(as.character(stat)),
      player_id = as.character(player_id),
      game_id = as.character(game_id),
      .name_norm = .bt_norm_name(player_name),
      .team_norm = .bt_team_norm(if ("team" %in% names(bt_df)) team else NA_character_)
    )

  actual_long <- logs %>%
    mutate(
      game_date = as.Date(game_date),
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      player_name = as.character(player_name),
      .name_norm = .bt_norm_name(player_name),
      .team_norm = .bt_team_norm(if ("team" %in% names(logs)) team else NA_character_),
      points = suppressWarnings(as.numeric(points)),
      rebounds = suppressWarnings(as.numeric(rebounds)),
      assists = suppressWarnings(as.numeric(assists)),
      pra = points + rebounds + assists
    ) %>%
    dplyr::select(game_date, game_id, player_id, .name_norm, .team_norm, points, rebounds, assists, pra) %>%
    pivot_longer(
      cols = c(points, rebounds, assists, pra),
      names_to = "stat",
      values_to = "actual_value"
    ) %>%
    mutate(stat = tolower(as.character(stat)))

  by_id <- actual_long %>%
    dplyr::select(game_id, player_id, stat, actual_value) %>%
    distinct(game_id, player_id, stat, .keep_all = TRUE) %>%
    rename(actual_value_id = actual_value)

  ## Team-constrained name joins (handles same-name players on different teams)
  actual_with_team <- actual_long %>% filter(!is.na(.team_norm))
  by_name_team <- actual_with_team %>%
    dplyr::select(game_date, .name_norm, .team_norm, stat, actual_value) %>%
    group_by(game_date, .name_norm, .team_norm, stat) %>%
    summarise(actual_value_nt = first(actual_value), .groups = "drop")
  by_name_team_plus1 <- actual_with_team %>%
    dplyr::select(game_date, .name_norm, .team_norm, stat, actual_value) %>%
    mutate(game_date = as.Date(game_date - 1L)) %>%
    group_by(game_date, .name_norm, .team_norm, stat) %>%
    summarise(actual_value_ntp1 = first(actual_value), .groups = "drop")
  by_name_team_minus1 <- actual_with_team %>%
    dplyr::select(game_date, .name_norm, .team_norm, stat, actual_value) %>%
    mutate(game_date = as.Date(game_date + 1L)) %>%
    group_by(game_date, .name_norm, .team_norm, stat) %>%
    summarise(actual_value_ntm1 = first(actual_value), .groups = "drop")

  ## Name-only joins (fallback when team is missing on either side)
  by_name <- actual_long %>%
    dplyr::select(game_date, .name_norm, stat, actual_value) %>%
    group_by(game_date, .name_norm, stat) %>%
    summarise(actual_value_name = first(actual_value), .groups = "drop")
  by_name_plus1 <- actual_long %>%
    dplyr::select(game_date, .name_norm, stat, actual_value) %>%
    mutate(game_date = as.Date(game_date - 1L)) %>%
    group_by(game_date, .name_norm, stat) %>%
    summarise(actual_value_name_plus1 = first(actual_value), .groups = "drop")
  by_name_minus1 <- actual_long %>%
    dplyr::select(game_date, .name_norm, stat, actual_value) %>%
    mutate(game_date = as.Date(game_date + 1L)) %>%
    group_by(game_date, .name_norm, stat) %>%
    summarise(actual_value_name_minus1 = first(actual_value), .groups = "drop")

  ## Hierarchical join: id → name+team+date → name+team+date±1 → name+date → name+date±1
  out <- work %>%
    left_join(by_id, by = c("game_id", "player_id", "stat")) %>%
    left_join(by_name_team, by = c("game_date", ".name_norm", ".team_norm", "stat")) %>%
    left_join(by_name_team_plus1, by = c("game_date", ".name_norm", ".team_norm", "stat")) %>%
    left_join(by_name_team_minus1, by = c("game_date", ".name_norm", ".team_norm", "stat")) %>%
    left_join(by_name, by = c("game_date", ".name_norm", "stat")) %>%
    left_join(by_name_plus1, by = c("game_date", ".name_norm", "stat")) %>%
    left_join(by_name_minus1, by = c("game_date", ".name_norm", "stat")) %>%
    mutate(actual_value = coalesce(
      actual_value_id,
      actual_value_nt, actual_value_ntp1, actual_value_ntm1,
      actual_value_name, actual_value_name_plus1, actual_value_name_minus1
    ))

  outcome <- .bt_resolve_prop_outcome(
    actual_value = out$actual_value,
    line = out$line,
    push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude"
  )

  out <- out %>%
    mutate(
      resolution_method = case_when(
        !is.na(actual_value_id) ~ "id+game",
        !is.na(actual_value_nt) ~ "name+team+date",
        !is.na(actual_value_ntp1) ~ "name+team+date+1",
        !is.na(actual_value_ntm1) ~ "name+team+date-1",
        !is.na(actual_value_name) ~ "name+date",
        !is.na(actual_value_name_plus1) ~ "name+date+1",
        !is.na(actual_value_name_minus1) ~ "name+date-1",
        TRUE ~ NA_character_
      ),
      actual_push = suppressWarnings(as.integer(outcome$actual_push)),
      actual_over = suppressWarnings(as.numeric(outcome$actual_over))
    ) %>%
    dplyr::select(
      game_date, game_id, event_id, home_team, away_team,
      player_id, player_name, team, stat, line, over_odds, under_odds,
      prob_over, prob_over_cal, blended_prob_over, prob_over_recal, market_prob_over,
      bookmaker, line_timestamp_utc, market_key, source, snapshot_file,
      actual_value, actual_push, actual_over, resolution_method,
      -dplyr::any_of(c(".name_norm", ".team_norm",
        "actual_value_id", "actual_value_nt", "actual_value_ntp1", "actual_value_ntm1",
        "actual_value_name", "actual_value_name_plus1", "actual_value_name_minus1"))
    )

  out
}

build_backtest_csv_from_snapshots <- function(snapshot_dir = file.path("data", "snapshots"),
                                              out_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
                                              start_date = NULL,
                                              end_date = Sys.Date() - 1,
                                              min_rows = 50L) {
  if (!dir.exists(snapshot_dir)) {
    return(list(file = NA_character_, rows = 0L, resolved_rows = 0L, accuracy = NA_real_))
  }

  files <- list.files(snapshot_dir, pattern = "^simulation_results_\\d{4}-\\d{2}-\\d{2}\\.rds$", full.names = TRUE)
  if (length(files) == 0) {
    return(list(file = NA_character_, rows = 0L, resolved_rows = 0L, accuracy = NA_real_))
  }

  file_dates <- as.Date(sub("^simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(files)))
  keep <- !is.na(file_dates)
  if (!is.null(start_date)) keep <- keep & (file_dates >= as.Date(start_date))
  if (!is.null(end_date)) keep <- keep & (file_dates <= as.Date(end_date))
  files <- files[keep]
  if (length(files) == 0) {
    return(list(file = NA_character_, rows = 0L, resolved_rows = 0L, accuracy = NA_real_))
  }

  bt_rows <- bind_rows(lapply(files, .bt_extract_snapshot_rows))
  if (nrow(bt_rows) == 0) {
    return(list(file = NA_character_, rows = 0L, resolved_rows = 0L, accuracy = NA_real_))
  }
  bt_rows <- bt_rows %>% arrange(game_date, game_id, player_name, stat, line)

  if (nrow(bt_rows) < suppressWarnings(as.integer(min_rows %||% 1L))) {
    return(list(file = NA_character_, rows = nrow(bt_rows), resolved_rows = 0L, accuracy = NA_real_))
  }

  logs <- tibble()
  if (exists("safe_load_player_logs", mode = "function")) {
    logs <- tryCatch(
      safe_load_player_logs(min(bt_rows$game_date, na.rm = TRUE), max(bt_rows$game_date, na.rm = TRUE), force_refresh = FALSE),
      error = function(e) tibble()
    )
  }
  bt_resolved <- .bt_resolve_actuals(bt_rows, logs)

  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
  out_file <- file.path(
    out_dir,
    sprintf("walk_forward_%s_%s.csv", format(min(bt_resolved$game_date, na.rm = TRUE), "%Y-%m-%d"), format(max(bt_resolved$game_date, na.rm = TRUE), "%Y-%m-%d"))
  )
  utils::write.csv(bt_resolved, out_file, row.names = FALSE)

  resolved_rows <- sum(!is.na(bt_resolved$actual_over))
  prob_col <- if ("blended_prob_over" %in% names(bt_resolved)) "blended_prob_over" else if ("prob_over" %in% names(bt_resolved)) "prob_over" else NA_character_
  acc <- NA_real_
  if (!is.na(prob_col) && resolved_rows > 0) {
    p <- suppressWarnings(as.numeric(bt_resolved[[prob_col]]))
    y <- suppressWarnings(as.numeric(bt_resolved$actual_over))
    keep_acc <- !is.na(p) & !is.na(y)
    if (any(keep_acc)) acc <- mean((p[keep_acc] >= 0.5) == (y[keep_acc] == 1))
  }

  list(file = out_file, rows = nrow(bt_resolved), resolved_rows = resolved_rows, accuracy = acc)
}
