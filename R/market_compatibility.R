## =============================================================================
## Team/Player Market Compatibility (Pregame + Live)
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

.mc_get0 <- function(name, default = NULL) {
  if (exists(name, envir = .GlobalEnv, inherits = TRUE)) get(name, envir = .GlobalEnv, inherits = TRUE) else default
}

.mc_norm_team <- function(x) {
  raw <- toupper(trimws(as.character(x %||% NA_character_)))
  if (exists(".normalize_runtime_team_abbrev", mode = "function")) {
    out <- tryCatch(.normalize_runtime_team_abbrev(raw), error = function(e) raw)
    out <- toupper(trimws(as.character(out)))
    return(ifelse(out == "", NA_character_, out))
  }
  out <- gsub("[^A-Z0-9]", "", raw)
  out <- dplyr::case_when(
    out %in% c("LAKERS", "LOSANGELESLAKERS", "LAL") ~ "LAL",
    out %in% c("CLIPPERS", "LOSANGELESCLIPPERS", "LAC") ~ "LAC",
    out %in% c("NETHS", "BROOKLYNNETS", "BKN") ~ "BKN",
    out %in% c("KNICKS", "NEWYORKKNICKS", "NYK") ~ "NYK",
    nchar(out) >= 3 ~ substr(out, 1, 3),
    TRUE ~ NA_character_
  )
  ifelse(out == "", NA_character_, out)
}

.mc_extract_games <- function(results) {
  rr <- results$results %||% list()
  out <- list()
  if (!is.list(rr) || length(rr) == 0) return(out)
  .is_game <- function(x) {
    is.list(x) && any(c("prop_probs", "sim_list", "team_market_probs", "live_team_market_probs", "home_team", "away_team") %in% names(x))
  }
  for (nm in names(rr)) {
    e <- rr[[nm]]
    if (.is_game(e)) {
      out[[length(out) + 1L]] <- e
      next
    }
    if (!is.list(e) || length(e) == 0) next
    for (nm2 in names(e)) {
      g <- e[[nm2]]
      if (.is_game(g)) out[[length(out) + 1L]] <- g
    }
  }
  if (length(out) == 0) return(out)
  gids <- vapply(out, function(g) as.character(g[["game_id"]] %||% NA_character_), character(1))
  keep <- !duplicated(gids)
  out[keep]
}

.mc_safe_num <- function(x) suppressWarnings(as.numeric(x))

.mc_game_metrics <- function(g, scope = c("pregame", "live")) {
  scope <- match.arg(scope)
  home <- .mc_norm_team(g[["home_team"]] %||% NA_character_)
  away <- .mc_norm_team(g[["away_team"]] %||% NA_character_)
  game_id <- as.character(g[["game_id"]] %||% NA_character_)
  pp <- as_tibble(g[["prop_probs"]] %||% tibble())
  if (!"player_id" %in% names(pp)) pp$player_id <- NA_character_
  if (!"team" %in% names(pp)) pp$team <- NA_character_
  if (!"stat_type" %in% names(pp) && "stat" %in% names(pp)) pp$stat_type <- pp$stat
  if (!"stat_type" %in% names(pp)) pp$stat_type <- NA_character_
  pp <- pp %>% mutate(player_id = as.character(player_id), team_abbrev = .mc_norm_team(team), stat_type = tolower(as.character(stat_type)))

  sim_list <- g[["sim_list"]] %||% list()
  n_sim <- 0L
  home_draw <- numeric(0)
  away_draw <- numeric(0)
  first_sim <- if (length(sim_list) > 0) sim_list[[1]] else NULL
  if (!is.null(first_sim) && !is.null(dim(first_sim))) {
    n_sim <- as.integer(nrow(first_sim))
  }
  if (n_sim > 0) {
    home_draw <- rep(0, n_sim)
    away_draw <- rep(0, n_sim)
    player_team <- pp %>%
      filter(!is.na(player_id), nzchar(player_id), !is.na(team_abbrev), nzchar(team_abbrev)) %>%
      distinct(player_id, .keep_all = TRUE) %>%
      dplyr::select(player_id, team_abbrev)
    for (pid in intersect(names(sim_list), player_team$player_id)) {
      mat <- sim_list[[pid]]
      if (is.null(dim(mat)) || nrow(mat) != n_sim) next
      col_nm <- if ("points" %in% colnames(mat)) "points" else colnames(mat)[1]
      pts <- .mc_safe_num(mat[, col_nm])
      if (length(pts) != n_sim) next
      tm <- as.character(player_team$team_abbrev[match(pid, player_team$player_id)])
      if (!is.na(tm) && tm == home) home_draw <- home_draw + pts
      if (!is.na(tm) && tm == away) away_draw <- away_draw + pts
    }
  }
  home_exp <- if (length(home_draw) > 0) mean(home_draw, na.rm = TRUE) else NA_real_
  away_exp <- if (length(away_draw) > 0) mean(away_draw, na.rm = TRUE) else NA_real_

  if (!is.finite(home_exp) || !is.finite(away_exp)) {
    sums <- as_tibble(g[["summaries"]] %||% tibble())
    if (!"player_id" %in% names(sums)) sums$player_id <- NA_character_
    if (!"stat" %in% names(sums) && "stat_type" %in% names(sums)) sums$stat <- sums$stat_type
    if (!"stat" %in% names(sums)) sums$stat <- NA_character_
    if (!"mean" %in% names(sums)) sums$mean <- NA_real_
    player_team <- pp %>%
      filter(!is.na(player_id), nzchar(player_id), !is.na(team_abbrev), nzchar(team_abbrev)) %>%
      distinct(player_id, .keep_all = TRUE) %>%
      dplyr::select(player_id, team_abbrev)
    sums <- sums %>%
      mutate(player_id = as.character(player_id), stat = tolower(as.character(stat))) %>%
      filter(stat == "points") %>%
      left_join(player_team, by = "player_id")
    if (!is.finite(home_exp)) home_exp <- sums %>% filter(team_abbrev == home) %>% summarise(v = sum(.mc_safe_num(mean), na.rm = TRUE)) %>% pull(v)
    if (!is.finite(away_exp)) away_exp <- sums %>% filter(team_abbrev == away) %>% summarise(v = sum(.mc_safe_num(mean), na.rm = TRUE)) %>% pull(v)
  }

  tm <- as_tibble(g[["team_market_probs"]] %||% tibble())
  if (scope == "live" && nrow(as_tibble(g[["live_team_market_probs"]] %||% tibble())) > 0) {
    tm <- as_tibble(g[["live_team_market_probs"]] %||% tibble())
  }
  if (!"market_type" %in% names(tm)) tm$market_type <- NA_character_
  if (!"side" %in% names(tm)) tm$side <- NA_character_
  if (!"line" %in% names(tm)) tm$line <- NA_real_
  tm <- tm %>% mutate(market_type = tolower(as.character(market_type)), side = tolower(as.character(side)), line = .mc_safe_num(line))
  market_total_line <- tm %>%
    filter(market_type %in% c("totals", "team_totals"), side %in% c("over", "under"), is.finite(line)) %>%
    slice_head(n = 1) %>% pull(line)
  market_total_line <- if (length(market_total_line) == 0) NA_real_ else as.numeric(market_total_line[[1]])
  market_spread_home <- tm %>%
    filter(market_type == "spreads", side %in% c("home", "away"), is.finite(line)) %>%
    mutate(spread_home = ifelse(side == "home", line, -line)) %>%
    slice_head(n = 1) %>% pull(spread_home)
  market_spread_home <- if (length(market_spread_home) == 0) NA_real_ else as.numeric(market_spread_home[[1]])

  proj_home <- NA_real_
  proj_away <- NA_real_
  if (is.finite(market_total_line) && is.finite(market_spread_home)) {
    proj_home <- (market_total_line + market_spread_home) / 2
    proj_away <- market_total_line - proj_home
  } else if (scope == "live") {
    ltp <- as_tibble(g[["live_team_projection"]] %||% tibble())
    if (nrow(ltp) > 0) {
      proj_home <- .mc_safe_num(ltp$expected_home_final[[1]])
      proj_away <- .mc_safe_num(ltp$expected_away_final[[1]])
    }
  }
  if (!is.finite(proj_home)) proj_home <- home_exp
  if (!is.finite(proj_away)) proj_away <- away_exp

  denom_home <- pp %>% filter(team_abbrev == home, !is.na(player_id), nzchar(player_id)) %>% summarise(n = n_distinct(player_id)) %>% pull(n)
  denom_away <- pp %>% filter(team_abbrev == away, !is.na(player_id), nzchar(player_id)) %>% summarise(n = n_distinct(player_id)) %>% pull(n)
  num_home <- pp %>% filter(team_abbrev == home, stat_type == "points", !is.na(player_id), nzchar(player_id)) %>% summarise(n = n_distinct(player_id)) %>% pull(n)
  num_away <- pp %>% filter(team_abbrev == away, stat_type == "points", !is.na(player_id), nzchar(player_id)) %>% summarise(n = n_distinct(player_id)) %>% pull(n)
  cov_home <- ifelse(is.finite(denom_home) && denom_home > 0, num_home / denom_home, NA_real_)
  cov_away <- ifelse(is.finite(denom_away) && denom_away > 0, num_away / denom_away, NA_real_)

  tibble(
    scope = scope,
    game_id = game_id,
    home_team = home,
    away_team = away,
    team_points_from_player_sims_home = .mc_safe_num(home_exp),
    team_points_from_player_sims_away = .mc_safe_num(away_exp),
    team_points_projection_home = .mc_safe_num(proj_home),
    team_points_projection_away = .mc_safe_num(proj_away),
    delta_team_points_home = .mc_safe_num(home_exp - proj_home),
    delta_team_points_away = .mc_safe_num(away_exp - proj_away),
    expected_total_points = .mc_safe_num(home_exp + away_exp),
    market_total_line = .mc_safe_num(market_total_line),
    delta_total_points = .mc_safe_num((home_exp + away_exp) - market_total_line),
    expected_margin_home = .mc_safe_num(home_exp - away_exp),
    market_spread_home = .mc_safe_num(market_spread_home),
    delta_spread_points = .mc_safe_num((home_exp - away_exp) - market_spread_home),
    player_points_coverage_ratio_home = .mc_safe_num(cov_home),
    player_points_coverage_ratio_away = .mc_safe_num(cov_away),
    sim_samples = as.integer(n_sim)
  )
}

.mc_wilson_ci <- function(k, n, z = 1.959963984540054) {
  k <- suppressWarnings(as.numeric(k)); n <- suppressWarnings(as.numeric(n))
  if (!is.finite(k) || !is.finite(n) || n <= 0) return(c(low = NA_real_, high = NA_real_))
  p <- k / n
  den <- 1 + (z ^ 2) / n
  ctr <- (p + (z ^ 2) / (2 * n)) / den
  rad <- (z * sqrt((p * (1 - p) / n) + ((z ^ 2) / (4 * n ^ 2)))) / den
  c(low = ctr - rad, high = ctr + rad)
}

.mc_baseline_from_backtest <- function(backtest_df, lookback_days = 60L, as_of_date = Sys.Date()) {
  bt <- as_tibble(backtest_df %||% tibble())
  if (nrow(bt) == 0) return(tibble(stat_bucket = character(), baseline_n = integer(), baseline_under_share = numeric(), baseline_center = numeric(), baseline_sigma = numeric()))
  if (!"game_date" %in% names(bt) && "resolved_game_date" %in% names(bt)) bt$game_date <- bt$resolved_game_date
  if (!"game_date" %in% names(bt)) bt$game_date <- NA_character_
  bt <- bt %>% mutate(game_date = suppressWarnings(as.Date(game_date)))
  if (is.finite(lookback_days) && !is.na(as_of_date)) {
    bt <- bt %>% filter(!is.na(game_date), game_date >= (as.Date(as_of_date) - as.integer(lookback_days)))
  }
  if (!"projection_domain" %in% names(bt)) bt$projection_domain <- ifelse("market_type" %in% names(bt), "team_markets", "player_props")
  if (!"stat" %in% names(bt) && "stat_type" %in% names(bt)) bt$stat <- bt$stat_type
  if (!"market_type" %in% names(bt)) bt$market_type <- NA_character_
  if (!"side" %in% names(bt)) bt$side <- NA_character_
  if (!"ev_over" %in% names(bt)) bt$ev_over <- NA_real_
  if (!"ev_under" %in% names(bt)) bt$ev_under <- NA_real_
  if (!"ev" %in% names(bt)) bt$ev <- NA_real_
  if ("actual_push" %in% names(bt)) bt <- bt %>% filter(!as.logical(actual_push))

  player_daily <- bt %>%
    mutate(stat = tolower(as.character(stat)), projection_domain = tolower(as.character(projection_domain))) %>%
    filter(stat %in% c("points", "rebounds", "assists"), projection_domain %in% c("player_props", "player_prop", "player", "")) %>%
    group_by(game_date, stat_bucket = stat) %>%
    summarise(pos_ev_over_n = sum(.mc_safe_num(ev_over) > 0, na.rm = TRUE), pos_ev_under_n = sum(.mc_safe_num(ev_under) > 0, na.rm = TRUE), .groups = "drop")
  team_daily <- bt %>%
    mutate(market_type = tolower(as.character(market_type)), side = tolower(as.character(side)), projection_domain = tolower(as.character(projection_domain))) %>%
    filter(market_type %in% c("totals", "team_totals"), side %in% c("over", "under"), projection_domain %in% c("team_markets", "team_market", "team", "")) %>%
    group_by(game_date, stat_bucket = "team_totals") %>%
    summarise(pos_ev_over_n = sum(side == "over" & .mc_safe_num(ev) > 0, na.rm = TRUE), pos_ev_under_n = sum(side == "under" & .mc_safe_num(ev) > 0, na.rm = TRUE), .groups = "drop")
  daily <- bind_rows(player_daily, team_daily) %>%
    mutate(pos_ev_total_n = pos_ev_over_n + pos_ev_under_n, under_share = ifelse(pos_ev_total_n > 0, pos_ev_under_n / pos_ev_total_n, NA_real_)) %>%
    filter(is.finite(under_share), pos_ev_total_n > 0)
  if (nrow(daily) == 0) return(tibble(stat_bucket = character(), baseline_n = integer(), baseline_under_share = numeric(), baseline_center = numeric(), baseline_sigma = numeric()))

  daily %>%
    group_by(stat_bucket) %>%
    summarise(
      baseline_n = as.integer(sum(pos_ev_total_n, na.rm = TRUE)),
      baseline_under_share = ifelse(baseline_n > 0, sum(pos_ev_under_n, na.rm = TRUE) / baseline_n, NA_real_),
      baseline_center = suppressWarnings(stats::median(under_share, na.rm = TRUE)),
      baseline_sigma = {
        mad_sigma <- suppressWarnings(1.4826 * stats::mad(under_share, center = stats::median(under_share, na.rm = TRUE), na.rm = TRUE))
        iqr_sigma <- suppressWarnings(stats::IQR(under_share, na.rm = TRUE) / 1.349)
        sig <- ifelse(is.finite(mad_sigma) && mad_sigma > 0, mad_sigma, ifelse(is.finite(iqr_sigma) && iqr_sigma > 0, iqr_sigma, sqrt(pmax(baseline_under_share * (1 - baseline_under_share), 1e-9))))
        .mc_safe_num(sig)
      },
      .groups = "drop"
    ) %>%
    arrange(stat_bucket)
}

compute_market_compatibility <- function(results, scope = c("pregame", "live"), as_of_date = Sys.Date(), backtest_df = NULL) {
  scope <- match.arg(scope)
  enabled <- isTRUE(.mc_get0("COMPATIBILITY_CHECKS_ENABLE", TRUE))
  hard_tol <- suppressWarnings(as.numeric(.mc_get0("COMPATIBILITY_HARD_TOL", 1e-6)))
  if (!is.finite(hard_tol) || hard_tol <= 0) hard_tol <- 1e-6
  warn_z <- suppressWarnings(as.numeric(.mc_get0("COMPATIBILITY_WARN_Z", 2.5)))
  severe_z <- suppressWarnings(as.numeric(.mc_get0("COMPATIBILITY_SEVERE_Z", 3.5)))
  min_n <- suppressWarnings(as.integer(.mc_get0("COMPATIBILITY_MIN_BASELINE_N", 200L)))
  lookback <- suppressWarnings(as.integer(.mc_get0("COMPATIBILITY_LOOKBACK_DAYS", 60L)))
  if (!enabled) {
    return(list(game_metrics = tibble(), side_mix_metrics = tibble(), baseline_stats = tibble(), compatibility_rows = tibble(), compatibility_summary = list(enabled = FALSE, scope = scope, message = "compatibility_checks_disabled")))
  }
  games <- .mc_extract_games(results)
  game_metrics <- if (length(games) > 0) bind_rows(lapply(games, .mc_game_metrics, scope = scope)) else tibble()
  if (nrow(game_metrics) == 0) {
    game_metrics <- tibble(scope = scope, game_id = character(), home_team = character(), away_team = character(), team_points_from_player_sims_home = numeric(), team_points_from_player_sims_away = numeric(), team_points_projection_home = numeric(), team_points_projection_away = numeric(), delta_team_points_home = numeric(), delta_team_points_away = numeric(), expected_total_points = numeric(), market_total_line = numeric(), delta_total_points = numeric(), expected_margin_home = numeric(), market_spread_home = numeric(), delta_spread_points = numeric(), player_points_coverage_ratio_home = numeric(), player_points_coverage_ratio_away = numeric(), sim_samples = integer())
  }
  compat_rows <- game_metrics %>%
    transmute(
      scope = as.character(scope),
      game_id = as.character(game_id),
      check = "total_identity",
      severity = "critical",
      status = ifelse(is.finite(expected_total_points) & is.finite(team_points_from_player_sims_home) & is.finite(team_points_from_player_sims_away) & abs(expected_total_points - (team_points_from_player_sims_home + team_points_from_player_sims_away)) <= hard_tol, "pass", "fail"),
      message = ifelse(status == "pass", "expected_total_points identity pass", sprintf("expected_total_points mismatch beyond tol=%.6g", hard_tol))
    )

  current_side <- if (scope == "live" && is.data.frame(results$live_market_table) && nrow(as_tibble(results$live_market_table)) > 0) {
    live_tbl <- as_tibble(results$live_market_table)
    if (!"stat_type" %in% names(live_tbl)) live_tbl$stat_type <- NA_character_
    if (!"market_type" %in% names(live_tbl)) live_tbl$market_type <- NA_character_
    if (!"side" %in% names(live_tbl)) live_tbl$side <- NA_character_
    if (!"ev" %in% names(live_tbl)) live_tbl$ev <- NA_real_
    if (!"live_type" %in% names(live_tbl)) live_tbl$live_type <- NA_character_
    live_tbl %>%
      mutate(
        stat_bucket = tolower(as.character(dplyr::coalesce(stat_type, market_type, "unknown"))),
        side = tolower(as.character(side)),
        ev = .mc_safe_num(ev),
        live_type = tolower(as.character(live_type))
      ) %>%
      mutate(stat_bucket = ifelse(stat_bucket %in% c("totals", "team_totals"), "team_totals", stat_bucket)) %>%
      filter(stat_bucket %in% c("points", "rebounds", "assists", "team_totals"), side %in% c("over", "under")) %>%
      group_by(stat_bucket) %>%
      summarise(pos_ev_over_n = sum(side == "over" & ev > 0, na.rm = TRUE), pos_ev_under_n = sum(side == "under" & ev > 0, na.rm = TRUE), .groups = "drop")
  } else {
    pp <- bind_rows(lapply(games, function(g) as_tibble(g[["prop_probs"]] %||% tibble())))
    tm <- bind_rows(lapply(games, function(g) as_tibble(g[["team_market_probs"]] %||% tibble())))
    if (!"stat_type" %in% names(pp) && "stat" %in% names(pp)) pp$stat_type <- pp$stat
    if (!"stat_type" %in% names(pp)) pp$stat_type <- NA_character_
    if (!"ev_over" %in% names(pp)) pp$ev_over <- NA_real_
    if (!"ev_under" %in% names(pp)) pp$ev_under <- NA_real_
    if (!"market_type" %in% names(tm)) tm$market_type <- NA_character_
    if (!"side" %in% names(tm)) tm$side <- NA_character_
    if (!"ev" %in% names(tm)) tm$ev <- NA_real_
    player_side <- pp %>%
      mutate(stat_bucket = tolower(as.character(stat_type)), ev_over = .mc_safe_num(ev_over), ev_under = .mc_safe_num(ev_under)) %>%
      filter(stat_bucket %in% c("points", "rebounds", "assists")) %>%
      group_by(stat_bucket) %>%
      summarise(pos_ev_over_n = sum(ev_over > 0, na.rm = TRUE), pos_ev_under_n = sum(ev_under > 0, na.rm = TRUE), .groups = "drop")
    team_side <- tm %>%
      mutate(market_type = tolower(as.character(market_type)), side = tolower(as.character(side)), ev = .mc_safe_num(ev)) %>%
      filter(market_type %in% c("totals", "team_totals"), side %in% c("over", "under")) %>%
      group_by(stat_bucket = "team_totals") %>%
      summarise(pos_ev_over_n = sum(side == "over" & ev > 0, na.rm = TRUE), pos_ev_under_n = sum(side == "under" & ev > 0, na.rm = TRUE), .groups = "drop")
    bind_rows(player_side, team_side)
  }
  current_side <- current_side %>%
    mutate(pos_ev_total_n = pos_ev_over_n + pos_ev_under_n, under_share = ifelse(pos_ev_total_n > 0, pos_ev_under_n / pos_ev_total_n, NA_real_))

  baseline <- .mc_baseline_from_backtest(backtest_df = backtest_df, lookback_days = lookback, as_of_date = as_of_date)
  side_mix <- current_side %>%
    left_join(baseline, by = "stat_bucket") %>%
    mutate(
      current_n = as.integer(pos_ev_total_n),
      baseline_n = as.integer(baseline_n %||% 0L),
      z_score = ifelse(is.finite(under_share) & is.finite(baseline_center) & is.finite(baseline_sigma) & baseline_sigma > 0, (under_share - baseline_center) / baseline_sigma, NA_real_),
      ci_low = vapply(seq_len(n()), function(i) .mc_wilson_ci(pos_ev_under_n[[i]], pos_ev_total_n[[i]])[[1]], numeric(1)),
      ci_high = vapply(seq_len(n()), function(i) .mc_wilson_ci(pos_ev_under_n[[i]], pos_ev_total_n[[i]])[[2]], numeric(1)),
      insufficient_history = !(current_n >= 40L & baseline_n >= max(min_n, 300L)),
      warn_flag = !insufficient_history & is.finite(z_score) & abs(z_score) > warn_z,
      severe_flag = !insufficient_history & is.finite(z_score) & abs(z_score) > severe_z
    ) %>%
    arrange(stat_bucket)

  if (nrow(side_mix) > 0) {
    side_rows <- side_mix %>%
      filter((!is.na(warn_flag) & warn_flag) | (!is.na(severe_flag) & severe_flag)) %>%
      transmute(
        scope = scope,
        game_id = NA_character_,
        check = paste0("side_mix_", stat_bucket),
        severity = as.character(ifelse(as.logical(severe_flag), "severe", "warning")),
        status = "advisory",
        message = sprintf("Under-share drift for %s: current=%.3f baseline=%.3f z=%.3f", stat_bucket, under_share, baseline_center, z_score)
      )
    compat_rows <- bind_rows(compat_rows, side_rows)
  }

  hard_fail_n <- compat_rows %>% filter(severity == "critical", status == "fail") %>% nrow()
  warn_n <- compat_rows %>% filter(severity == "warning", status == "advisory") %>% nrow()
  severe_n <- compat_rows %>% filter(severity == "severe", status == "advisory") %>% nrow()
  summary <- list(
    enabled = TRUE,
    scope = scope,
    games = as.integer(nrow(game_metrics)),
    hard_fail_count = as.integer(hard_fail_n),
    advisory_warning_count = as.integer(warn_n),
    advisory_severe_count = as.integer(severe_n),
    message = sprintf("compatibility scope=%s games=%d hard_fail=%d advisory_warn=%d advisory_severe=%d", scope, as.integer(nrow(game_metrics)), as.integer(hard_fail_n), as.integer(warn_n), as.integer(severe_n))
  )

  list(
    game_metrics = game_metrics,
    side_mix_metrics = side_mix,
    baseline_stats = baseline,
    compatibility_rows = compat_rows %>% arrange(desc(severity), game_id, check),
    compatibility_summary = summary
  )
}
