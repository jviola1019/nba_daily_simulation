## =============================================================================
## Postgame Accuracy Pipeline
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
  library(purrr)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y
if (!exists("resolve_published_probability_contract", mode = "function") && file.exists(file.path("R", "probability_contract.R"))) {
  source(file.path("R", "probability_contract.R"))
}
if (!exists("clv_write_log", mode = "function") && file.exists(file.path("R", "clv_tracking.R"))) {
  tryCatch(source(file.path("R", "clv_tracking.R")), error = function(e) NULL)
}

postgame_bool_env <- function(name, default = FALSE) {
  raw <- Sys.getenv(name, unset = ifelse(isTRUE(default), "true", "false"))
  tolower(trimws(raw)) %in% c("1", "true", "yes", "y")
}

postgame_int_env <- function(name, default = 200L, min_value = 1L) {
  raw <- suppressWarnings(as.integer(Sys.getenv(name, unset = as.character(default))))
  if (is.na(raw) || raw < min_value) raw <- as.integer(default)
  as.integer(raw)
}

postgame_num_env <- function(name, default = NA_real_) {
  raw <- suppressWarnings(as.numeric(Sys.getenv(name, unset = as.character(default))))
  if (!is.finite(raw)) return(default)
  raw
}

postgame_now_utc <- function() {
  format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}

postgame_norm_name <- function(x) {
  if (exists(".bt_norm_name", mode = "function")) {
    return(.bt_norm_name(x))
  }
  x <- as.character(x %||% NA_character_)
  x <- iconv(x, from = "", to = "ASCII//TRANSLIT")
  x <- tolower(trimws(x))
  x <- gsub("[-]", " ", x)
  x <- gsub("[\\.'`’]", "", x)
  x <- gsub("\\b(jr|sr|ii|iii|iv|v)\\b", " ", x)
  x <- gsub("[^a-z ]", " ", x)
  x <- gsub("\\s+", " ", x)
  trimws(x)
}

postgame_norm_team <- function(x) {
  t <- as.character(x %||% NA_character_)
  if (exists("nba_team_to_abbrev", mode = "function")) {
    t <- nba_team_to_abbrev(t)
  }
  t <- toupper(trimws(t))
  t[!nzchar(t)] <- NA_character_
  t
}

postgame_prune_history <- function(dir_path, pattern, retention) {
  if (!dir.exists(dir_path)) return(invisible(NULL))
  files <- list.files(dir_path, pattern = pattern, full.names = TRUE)
  if (length(files) <= retention) return(invisible(NULL))
  info <- file.info(files)
  ord <- order(info$mtime, decreasing = TRUE)
  drop <- files[ord][seq(retention + 1L, length(files))]
  suppressWarnings(file.remove(drop))
  invisible(NULL)
}

postgame_thresholds <- function() {
  list(
    team_mae_max = postgame_num_env("POSTGAME_TEAM_MAE_MAX", 11.0),
    player_mae_points_max = postgame_num_env("POSTGAME_PLAYER_MAE_POINTS_MAX", 6.5),
    player_mae_rebounds_max = postgame_num_env("POSTGAME_PLAYER_MAE_REBOUNDS_MAX", 3.0),
    player_mae_assists_max = postgame_num_env("POSTGAME_PLAYER_MAE_ASSISTS_MAX", 2.5),
    coverage_min = postgame_num_env("POSTGAME_INTERVAL_COVERAGE_MIN", 0.70),
    brier_max = postgame_num_env("POSTGAME_BRIER_MAX", 0.27),
    logloss_max = postgame_num_env("POSTGAME_LOGLOSS_MAX", 0.70)
  )
}

postgame_empty_player_projection <- function() {
  tibble(
    slate_date = as.Date(character()),
    game_id = character(),
    game_key = character(),
    matchup = character(),
    home_team = character(),
    away_team = character(),
    player_id = character(),
    player_name = character(),
    player_name_canonical = character(),
    team_abbrev = character(),
    opponent_abbrev = character(),
    stat_type = character(),
    line = numeric(),
    model_mean = numeric(),
    model_median = numeric(),
    model_sd = numeric(),
    model_p10 = numeric(),
    model_p90 = numeric(),
    model_prob_over_raw = numeric(),
    model_prob_over_cal = numeric(),
    model_prob_over_final = numeric(),
    market_prob_over = numeric(),
    market_prob_over_final = numeric(),
    market_odds_over = numeric(),
    market_odds_under = numeric(),
    bookmaker = character(),
    line_opened_utc = character(),
    opening_line = numeric(),
    opening_odds_over = numeric(),
    opening_odds_under = numeric(),
    closing_line = numeric(),
    closing_odds_over = numeric(),
    closing_odds_under = numeric(),
    blend_weight_market = numeric(),
    blend_weight_model = numeric(),
    projected_minutes = numeric(),
    injury_status = character(),
    last_update_utc = character(),
    is_stale = logical(),
    timestamp_missing = logical(),
    age_minutes = numeric()
  )
}

postgame_empty_team_projection <- function() {
  tibble(
    slate_date = as.Date(character()),
    game_id = character(),
    game_key = character(),
    matchup = character(),
    home_team = character(),
    away_team = character(),
    team_abbrev = character(),
    opponent_abbrev = character(),
    side = character(),
    predicted_points_mean = numeric(),
    predicted_points_sd = numeric(),
    predicted_points_p10 = numeric(),
    predicted_points_p50 = numeric(),
    predicted_points_p90 = numeric(),
    predicted_total_mean = numeric()
  )
}

postgame_extract_games <- function(results_payload) {
  rp <- results_payload %||% list()
  if (!is.list(rp)) return(list())

  games <- rp$results %||% NULL
  if (is.list(games) && length(games) > 0) return(games)

  if (length(rp) == 0) return(list())
  keep <- vapply(rp, function(x) {
    is.list(x) && !inherits(x, "data.frame") && (
      ("prop_probs" %in% names(x)) ||
      ("summaries" %in% names(x)) ||
      ("sim_list" %in% names(x)) ||
      (("home_team" %in% names(x)) && ("away_team" %in% names(x)))
    )
  }, logical(1))
  out <- rp[keep]
  if (length(out) == 0) list() else out
}

postgame_snapshot_path <- function(run_date, snapshot_dir = file.path("data", "snapshots")) {
  file.path(snapshot_dir, sprintf("simulation_results_%s.rds", format(as.Date(run_date), "%Y-%m-%d")))
}

postgame_load_snapshot_payload <- function(run_date, snapshot_dir = file.path("data", "snapshots")) {
  d <- as.Date(run_date)
  snap_file <- postgame_snapshot_path(d, snapshot_dir = snapshot_dir)
  if (!file.exists(snap_file)) return(NULL)
  snap_obj <- tryCatch(readRDS(snap_file), error = function(e) NULL)
  if (!is.list(snap_obj) || length(snap_obj) == 0) return(NULL)

  payload <- if (!is.null(snap_obj$results) && is.list(snap_obj$results)) {
    snap_obj
  } else {
    list(results = snap_obj)
  }
  if (is.null(payload$requested_date)) payload$requested_date <- d
  if (is.null(payload$schedule_date_used)) payload$schedule_date_used <- d
  payload$.postgame_snapshot_source <- snap_file
  payload
}

postgame_build_team_map <- function(results_payload, games = list()) {
  rp <- results_payload %||% list()
  rates_src <- as_tibble(rp$player_rates %||% tibble())
  if (!"player_id" %in% names(rates_src)) rates_src$player_id <- character()
  if (!"team" %in% names(rates_src)) rates_src$team <- NA_character_

  map <- rates_src %>%
    transmute(
      player_id = as.character(player_id),
      team_abbrev = postgame_norm_team(team)
    ) %>%
    filter(!is.na(player_id), nzchar(player_id), !is.na(team_abbrev), nzchar(team_abbrev)) %>%
    distinct(player_id, .keep_all = TRUE)

  if (nrow(map) > 0) return(map)
  if (length(games) == 0) {
    return(tibble(player_id = character(), team_abbrev = character()))
  }

  map <- map_dfr(games, function(g) {
    pp <- as_tibble(g$prop_probs %||% tibble())
    if (!all(c("player_id", "team") %in% names(pp))) {
      return(tibble(player_id = character(), team_abbrev = character()))
    }
    pp %>%
      transmute(
        player_id = as.character(player_id),
        team_abbrev = postgame_norm_team(team)
      ) %>%
      filter(!is.na(player_id), nzchar(player_id), !is.na(team_abbrev), nzchar(team_abbrev))
  }) %>%
    distinct(player_id, .keep_all = TRUE)

  sim_player_ids <- unique(unlist(lapply(games, function(g) names(g$sim_list %||% list())), use.names = FALSE))
  sim_player_ids <- as.character(sim_player_ids %||% character())
  sim_player_ids <- sim_player_ids[!is.na(sim_player_ids) & nzchar(sim_player_ids)]
  missing_ids <- setdiff(sim_player_ids, map$player_id)
  if (length(missing_ids) > 0 && exists("load_player_registry", mode = "function")) {
    reg <- tryCatch(as_tibble(load_player_registry()), error = function(e) tibble())
    if (nrow(reg) > 0) {
      if (!"player_id" %in% names(reg)) reg$player_id <- character()
      if (!"team" %in% names(reg)) reg$team <- NA_character_
      reg_map <- reg %>%
        transmute(
          player_id = as.character(player_id),
          team_abbrev = postgame_norm_team(team)
        ) %>%
        filter(player_id %in% missing_ids, !is.na(team_abbrev), nzchar(team_abbrev)) %>%
        distinct(player_id, .keep_all = TRUE)
      if (nrow(reg_map) > 0) {
        map <- bind_rows(map, reg_map) %>% distinct(player_id, .keep_all = TRUE)
      }
    }
  }

  map
}

postgame_extract_player_projection_snapshot <- function(results_payload, run_date = Sys.Date()) {
  run_date <- as.Date(run_date)
  rp <- results_payload %||% list()
  games <- postgame_extract_games(rp)
  if (length(games) == 0) return(postgame_empty_player_projection())

  rates_src <- as_tibble(rp$player_rates %||% tibble())
  if (!"player_id" %in% names(rates_src)) rates_src$player_id <- character()
  if (!"team" %in% names(rates_src)) rates_src$team <- NA_character_
  if (!"projected_minutes" %in% names(rates_src)) rates_src$projected_minutes <- NA_real_
  if (!"injury_status" %in% names(rates_src)) rates_src$injury_status <- NA_character_

  rates <- rates_src %>%
    transmute(
      player_id = as.character(player_id),
      team_abbrev_rate = postgame_norm_team(team),
      projected_minutes_rate = suppressWarnings(as.numeric(projected_minutes)),
      injury_status_rate = as.character(injury_status %||% NA_character_)
    ) %>%
    distinct(player_id, .keep_all = TRUE)

  default_shrink <- if (exists("SHRINKAGE")) suppressWarnings(as.numeric(SHRINKAGE)) else 0.60
  if (!is.finite(default_shrink)) default_shrink <- 0.60

  rows <- map_dfr(games, function(g) {
    pp <- as_tibble(g$prop_probs %||% tibble())
    if (nrow(pp) == 0) return(tibble())

    if (!"stat_type" %in% names(pp) && "stat" %in% names(pp)) pp$stat_type <- pp$stat
    if (!"over_odds" %in% names(pp) && "odds_over" %in% names(pp)) pp$over_odds <- pp$odds_over
    if (!"under_odds" %in% names(pp) && "odds_under" %in% names(pp)) pp$under_odds <- pp$odds_under
    if (!"over_odds" %in% names(pp)) pp$over_odds <- NA_real_
    if (!"under_odds" %in% names(pp)) pp$under_odds <- NA_real_
    if (!"bookmaker" %in% names(pp) && "sportsbook" %in% names(pp)) pp$bookmaker <- pp$sportsbook
    if (!"bookmaker" %in% names(pp)) pp$bookmaker <- NA_character_
    if (!"last_update_utc" %in% names(pp) && "last_update" %in% names(pp)) pp$last_update_utc <- pp$last_update
    if (!"last_update_utc" %in% names(pp)) pp$last_update_utc <- NA_character_
    if (!"line_opened_utc" %in% names(pp)) pp$line_opened_utc <- NA_character_
    if (!"is_stale" %in% names(pp)) pp$is_stale <- NA
    if (!"timestamp_missing" %in% names(pp)) pp$timestamp_missing <- FALSE
    if (!"age_minutes" %in% names(pp)) pp$age_minutes <- NA_real_
    if (!"player_id" %in% names(pp)) pp$player_id <- NA_character_
    if (!"player_name" %in% names(pp)) pp$player_name <- NA_character_
    if (!"team" %in% names(pp)) pp$team <- NA_character_
    if (!"projected_minutes" %in% names(pp)) pp$projected_minutes <- NA_real_
    if (!"injury_status" %in% names(pp)) pp$injury_status <- NA_character_
    if (!"line" %in% names(pp)) pp$line <- NA_real_
    if (!"prob_over" %in% names(pp)) pp$prob_over <- NA_real_
    if (!"prob_over_cal" %in% names(pp)) pp$prob_over_cal <- NA_real_
    if (!"prob_over_recal" %in% names(pp)) pp$prob_over_recal <- NA_real_
    if (!"blended_prob_over" %in% names(pp)) pp$blended_prob_over <- NA_real_
    if (!"market_prob_over" %in% names(pp)) pp$market_prob_over <- NA_real_
    if (!"final_market_prob_over" %in% names(pp)) pp$final_market_prob_over <- NA_real_
    if (!"research_pending_shrinkage_target" %in% names(pp)) pp$research_pending_shrinkage_target <- NA_real_
    if (exists("apply_published_probability_contract", mode = "function")) {
      pp <- tryCatch(
        apply_published_probability_contract(pp, domain = "player_props", context = "postgame_extract_player_projection_snapshot"),
        error = function(e) pp
      )
    }
    if (!"published_prob_over" %in% names(pp)) pp$published_prob_over <- NA_real_

    sums <- as_tibble(g$summaries %||% tibble())
    if (nrow(sums) > 0) {
      if (!"player_id" %in% names(sums)) sums$player_id <- NA_character_
      if (!"stat_type" %in% names(sums) && "stat" %in% names(sums)) sums$stat_type <- sums$stat
      if (!"stat_type" %in% names(sums)) sums$stat_type <- NA_character_
      if (!"mean" %in% names(sums)) sums$mean <- NA_real_
      if (!"median" %in% names(sums)) sums$median <- NA_real_
      if (!"sd" %in% names(sums)) sums$sd <- NA_real_
      if (!"q10" %in% names(sums)) sums$q10 <- NA_real_
      if (!"q90" %in% names(sums)) sums$q90 <- NA_real_
      sums <- sums %>%
        mutate(
          player_id = as.character(player_id),
          stat_type = tolower(as.character(stat_type))
        ) %>%
        transmute(
          player_id,
          stat_type,
          model_mean = suppressWarnings(as.numeric(mean)),
          model_median = suppressWarnings(as.numeric(median)),
          model_sd = suppressWarnings(as.numeric(sd)),
          model_p10 = suppressWarnings(as.numeric(q10)),
          model_p90 = suppressWarnings(as.numeric(q90))
        ) %>%
        distinct(player_id, stat_type, .keep_all = TRUE)
    } else {
      sums <- tibble(
        player_id = character(),
        stat_type = character(),
        model_mean = numeric(),
        model_median = numeric(),
        model_sd = numeric(),
        model_p10 = numeric(),
        model_p90 = numeric()
      )
    }

    home_team <- postgame_norm_team(g$home_team %||% pp$home_team %||% NA_character_)
    away_team <- postgame_norm_team(g$away_team %||% pp$away_team %||% NA_character_)
    matchup <- sprintf("%s@%s", away_team %||% "UNK", home_team %||% "UNK")

    pp %>%
      mutate(
        slate_date = run_date,
        game_id = as.character(g$game_id %||% game_id %||% event_id %||% NA_character_),
        game_key = matchup,
        matchup = matchup,
        home_team = home_team,
        away_team = away_team,
        player_id = as.character(player_id),
        player_name = as.character(player_name),
        player_name_canonical = postgame_norm_name(player_name),
        team_abbrev = postgame_norm_team(team),
        stat_type = tolower(as.character(stat_type)),
        line = suppressWarnings(as.numeric(line)),
        model_prob_over_raw = suppressWarnings(as.numeric(prob_over)),
        model_prob_over_cal = suppressWarnings(as.numeric(prob_over_cal)),
        model_prob_over_final = suppressWarnings(as.numeric(dplyr::coalesce(published_prob_over, prob_over_recal, blended_prob_over, prob_over_cal, prob_over))),
        market_prob_over = suppressWarnings(as.numeric(market_prob_over)),
        market_prob_over_final = suppressWarnings(as.numeric(dplyr::coalesce(final_market_prob_over, market_prob_over))),
        market_odds_over = suppressWarnings(as.numeric(over_odds)),
        market_odds_under = suppressWarnings(as.numeric(under_odds)),
        bookmaker = as.character(bookmaker),
        line_opened_utc = as.character(line_opened_utc),
        opening_line = line,
        opening_odds_over = suppressWarnings(as.numeric(over_odds)),
        opening_odds_under = suppressWarnings(as.numeric(under_odds)),
        closing_line = line,
        closing_odds_over = suppressWarnings(as.numeric(over_odds)),
        closing_odds_under = suppressWarnings(as.numeric(under_odds)),
        blend_weight_market = suppressWarnings(as.numeric(dplyr::coalesce(research_pending_shrinkage_target, default_shrink))),
        blend_weight_model = 1 - blend_weight_market,
        last_update_utc = as.character(last_update_utc),
        is_stale = as.logical(is_stale),
        timestamp_missing = as.logical(timestamp_missing),
        age_minutes = suppressWarnings(as.numeric(age_minutes))
      ) %>%
      left_join(sums, by = c("player_id", "stat_type")) %>%
      left_join(rates, by = "player_id") %>%
      mutate(
        team_abbrev = dplyr::coalesce(team_abbrev, team_abbrev_rate),
        projected_minutes = dplyr::coalesce(
          suppressWarnings(as.numeric(projected_minutes)),
          suppressWarnings(as.numeric(projected_minutes_rate))
        ),
        injury_status = dplyr::coalesce(
          as.character(injury_status %||% NA_character_),
          as.character(injury_status_rate %||% NA_character_)
        ),
        opponent_abbrev = ifelse(team_abbrev == home_team, away_team,
                                 ifelse(team_abbrev == away_team, home_team, NA_character_)),
        blend_weight_market = pmax(pmin(suppressWarnings(as.numeric(blend_weight_market)), 1), 0),
        blend_weight_model = pmax(pmin(suppressWarnings(as.numeric(blend_weight_model)), 1), 0)
      ) %>%
      dplyr::select(
        slate_date, game_id, game_key, matchup, home_team, away_team,
        player_id, player_name, player_name_canonical, team_abbrev, opponent_abbrev,
        stat_type, line,
        model_mean, model_median, model_sd, model_p10, model_p90,
        model_prob_over_raw, model_prob_over_cal, model_prob_over_final,
        market_prob_over, market_prob_over_final,
        market_odds_over, market_odds_under, bookmaker,
        line_opened_utc, opening_line, opening_odds_over, opening_odds_under,
        closing_line, closing_odds_over, closing_odds_under,
        blend_weight_market, blend_weight_model,
        projected_minutes, injury_status,
        last_update_utc, is_stale, timestamp_missing, age_minutes
      )
  })

  if (nrow(rows) == 0) return(postgame_empty_player_projection())
  rows %>% arrange(slate_date, game_key, player_name_canonical, stat_type, line, bookmaker)
}

postgame_extract_team_projection_snapshot <- function(results_payload, run_date = Sys.Date()) {
  run_date <- as.Date(run_date)
  rp <- results_payload %||% list()
  games <- postgame_extract_games(rp)
  if (length(games) == 0) return(postgame_empty_team_projection())

  team_map <- postgame_build_team_map(rp, games = games)

  rows <- map_dfr(games, function(g) {
    home <- postgame_norm_team(g$home_team %||% NA_character_)
    away <- postgame_norm_team(g$away_team %||% NA_character_)
    game_id <- as.character(g$game_id %||% NA_character_)
    game_key <- sprintf("%s@%s", away %||% "UNK", home %||% "UNK")
    matchup <- game_key

    sim_list <- g$sim_list %||% list()
    first_sim <- if (length(sim_list) > 0) sim_list[[1]] else NULL
    n_sim <- if (!is.null(first_sim) && !is.null(dim(first_sim))) as.integer(nrow(first_sim)) else 0L
    home_draw <- numeric(0)
    away_draw <- numeric(0)
    home_match_count <- 0L
    away_match_count <- 0L

    if (n_sim > 0) {
      home_draw <- rep(0, n_sim)
      away_draw <- rep(0, n_sim)
      for (pid in intersect(names(sim_list), team_map$player_id)) {
        tm <- team_map$team_abbrev[match(pid, team_map$player_id)]
        mat <- sim_list[[pid]]
        if (is.null(dim(mat)) || nrow(mat) != n_sim) next
        pts_col <- if ("points" %in% colnames(mat)) "points" else colnames(mat)[1]
        pts <- suppressWarnings(as.numeric(mat[, pts_col]))
        if (length(pts) != n_sim) next
        if (!is.na(tm) && tm == home) {
          home_draw <- home_draw + pts
          home_match_count <- home_match_count + 1L
        }
        if (!is.na(tm) && tm == away) {
          away_draw <- away_draw + pts
          away_match_count <- away_match_count + 1L
        }
      }
    }

    if (length(home_draw) == 0 || length(away_draw) == 0 || home_match_count == 0L || away_match_count == 0L) {
      pp_map <- as_tibble(g$prop_probs %||% tibble())
      if (all(c("player_id", "team") %in% names(pp_map))) {
        pp_map <- pp_map %>%
          transmute(
            player_id = as.character(player_id),
            team_abbrev = postgame_norm_team(team)
          ) %>%
          filter(!is.na(player_id), nzchar(player_id), !is.na(team_abbrev), nzchar(team_abbrev)) %>%
          distinct(player_id, .keep_all = TRUE)
      } else {
        pp_map <- tibble(player_id = character(), team_abbrev = character())
      }
      game_team_map <- bind_rows(team_map, pp_map) %>% distinct(player_id, .keep_all = TRUE)

      sums <- as_tibble(g$summaries %||% tibble()) %>%
        {
          if (!"player_id" %in% names(.)) .$player_id <- NA_character_
          if (!"stat" %in% names(.) && "stat_type" %in% names(.)) .$stat <- .$stat_type
          if (!"stat" %in% names(.)) .$stat <- NA_character_
          if (!"mean" %in% names(.)) .$mean <- NA_real_
          .
        } %>%
        mutate(player_id = as.character(player_id), stat = tolower(as.character(stat))) %>%
        filter(stat == "points") %>%
        left_join(game_team_map, by = "player_id")
      home_mean <- sums %>% filter(team_abbrev == home) %>% summarise(v = sum(suppressWarnings(as.numeric(mean)), na.rm = TRUE)) %>% pull(v)
      away_mean <- sums %>% filter(team_abbrev == away) %>% summarise(v = sum(suppressWarnings(as.numeric(mean)), na.rm = TRUE)) %>% pull(v)
      if (!is.finite(home_mean)) home_mean <- NA_real_
      if (!is.finite(away_mean)) away_mean <- NA_real_
      home_draw <- rep(ifelse(is.finite(home_mean), home_mean, NA_real_), 10L)
      away_draw <- rep(ifelse(is.finite(away_mean), away_mean, NA_real_), 10L)
    }

    mk <- function(team, opp, side, draws, opp_draws) {
      tibble(
        slate_date = run_date,
        game_id = game_id,
        game_key = game_key,
        matchup = matchup,
        home_team = home,
        away_team = away,
        team_abbrev = team,
        opponent_abbrev = opp,
        side = side,
        predicted_points_mean = mean(draws, na.rm = TRUE),
        predicted_points_sd = sd(draws, na.rm = TRUE),
        predicted_points_p10 = suppressWarnings(as.numeric(stats::quantile(draws, 0.10, na.rm = TRUE))),
        predicted_points_p50 = suppressWarnings(as.numeric(stats::quantile(draws, 0.50, na.rm = TRUE))),
        predicted_points_p90 = suppressWarnings(as.numeric(stats::quantile(draws, 0.90, na.rm = TRUE))),
        predicted_total_mean = mean(draws + opp_draws, na.rm = TRUE)
      )
    }

    bind_rows(
      mk(home, away, "home", home_draw, away_draw),
      mk(away, home, "away", away_draw, home_draw)
    )
  })

  if (nrow(rows) == 0) return(postgame_empty_team_projection())
  rows %>% arrange(slate_date, game_key, side)
}

postgame_write_projection_snapshots <- function(player_projection,
                                                team_projection,
                                                run_date,
                                                output_dir = "output",
                                                keep_history = NULL,
                                                history_retention = NULL) {
  run_date <- as.Date(run_date)
  if (is.null(keep_history)) keep_history <- postgame_bool_env("KEEP_HISTORY", FALSE)
  if (is.null(history_retention)) history_retention <- postgame_int_env("HISTORY_RETENTION", 200L, min_value = 1L)

  proj_dir <- file.path(output_dir, "projections")
  dir.create(proj_dir, recursive = TRUE, showWarnings = FALSE)

  latest_player <- file.path(proj_dir, "projections_latest.csv")
  latest_team <- file.path(proj_dir, "team_projections_latest.csv")
  latest_context <- file.path(proj_dir, "projections_context_latest.txt")

  utils::write.csv(player_projection %||% postgame_empty_player_projection(), latest_player, row.names = FALSE)
  utils::write.csv(team_projection %||% postgame_empty_team_projection(), latest_team, row.names = FALSE)
  writeLines(
    c(
      sprintf("generated_utc=%s", postgame_now_utc()),
      sprintf("slate_date=%s", as.character(run_date)),
      sprintf("player_rows=%d", as.integer(nrow(player_projection %||% tibble()))),
      sprintf("team_rows=%d", as.integer(nrow(team_projection %||% tibble())))
    ),
    latest_context
  )

  if (isTRUE(keep_history)) {
    dated_player <- file.path(proj_dir, sprintf("projections_%s.csv", format(run_date, "%Y-%m-%d")))
    dated_team <- file.path(proj_dir, sprintf("team_projections_%s.csv", format(run_date, "%Y-%m-%d")))
    utils::write.csv(player_projection %||% postgame_empty_player_projection(), dated_player, row.names = FALSE)
    utils::write.csv(team_projection %||% postgame_empty_team_projection(), dated_team, row.names = FALSE)
    postgame_prune_history(proj_dir, "^projections_\\d{4}-\\d{2}-\\d{2}\\.csv$", history_retention)
    postgame_prune_history(proj_dir, "^team_projections_\\d{4}-\\d{2}-\\d{2}\\.csv$", history_retention)
  }

  list(latest_player = latest_player, latest_team = latest_team, latest_context = latest_context)
}

postgame_load_projection_snapshots <- function(run_date, output_dir = "output") {
  run_date <- as.Date(run_date)
  proj_dir <- file.path(output_dir, "projections")
  latest_player <- file.path(proj_dir, "projections_latest.csv")
  latest_team <- file.path(proj_dir, "team_projections_latest.csv")
  dated_player <- file.path(proj_dir, sprintf("projections_%s.csv", format(run_date, "%Y-%m-%d")))
  dated_team <- file.path(proj_dir, sprintf("team_projections_%s.csv", format(run_date, "%Y-%m-%d")))

  read_csv_safe <- function(path) {
    if (!file.exists(path)) return(tibble())
    tryCatch(as_tibble(utils::read.csv(path, stringsAsFactors = FALSE)), error = function(e) tibble())
  }

  player <- if (file.exists(dated_player)) read_csv_safe(dated_player) else read_csv_safe(latest_player)
  team <- if (file.exists(dated_team)) read_csv_safe(dated_team) else read_csv_safe(latest_team)
  if ("slate_date" %in% names(player)) player$slate_date <- as.Date(player$slate_date)
  if ("slate_date" %in% names(team)) team$slate_date <- as.Date(team$slate_date)
  list(player = player, team = team)
}

postgame_projection_from_snapshot <- function(run_date, snapshot_dir = file.path("data", "snapshots")) {
  payload <- postgame_load_snapshot_payload(run_date, snapshot_dir = snapshot_dir)
  if (is.null(payload)) {
    return(list(
      player = postgame_empty_player_projection(),
      team = postgame_empty_team_projection(),
      source = NA_character_
    ))
  }
  list(
    player = postgame_extract_player_projection_snapshot(payload, run_date = run_date),
    team = postgame_extract_team_projection_snapshot(payload, run_date = run_date),
    source = as.character(payload$.postgame_snapshot_source %||% NA_character_)
  )
}

postgame_load_schedule_status <- function(run_date, schedule_tbl = NULL) {
  d <- as.Date(run_date)
  sch <- as_tibble(schedule_tbl %||% tibble())
  if (nrow(sch) == 0 && exists("safe_load_schedule", mode = "function")) {
    sch <- tryCatch(as_tibble(safe_load_schedule(d, force_refresh = FALSE)), error = function(e) tibble())
  }
  if (nrow(sch) == 0) return(tibble())
  has_status_cols <- ("game_status" %in% names(sch)) || ("is_finished" %in% names(sch))
  status_missing <- if ("game_status" %in% names(sch)) {
    all(is.na(sch$game_status) | !nzchar(trimws(as.character(sch$game_status))))
  } else {
    TRUE
  }
  finished_missing <- if ("is_finished" %in% names(sch)) {
    all(is.na(as.logical(sch$is_finished)))
  } else {
    TRUE
  }
  needs_attach <- !has_status_cols || (isTRUE(status_missing) && isTRUE(finished_missing))
  if (isTRUE(needs_attach) && exists("attach_schedule_status", mode = "function")) {
    sch <- tryCatch(as_tibble(attach_schedule_status(sch, date = d)), error = function(e) sch)
  }
  if (!"game_status" %in% names(sch)) sch$game_status <- NA_character_
  if (!"is_finished" %in% names(sch)) {
    status <- tolower(as.character(sch$game_status))
    sch$is_finished <- status %in% c("final", "completed", "post", "closed")
  }
  if (!"home_score" %in% names(sch)) sch$home_score <- NA_real_
  if (!"away_score" %in% names(sch)) sch$away_score <- NA_real_
  if (!"game_id" %in% names(sch)) sch$game_id <- NA_character_
  sch %>%
    mutate(
      game_id = as.character(game_id),
      home_team = postgame_norm_team(home_team),
      away_team = postgame_norm_team(away_team),
      game_status = tolower(as.character(game_status)),
      is_finished = as.logical(is_finished),
      home_score = suppressWarnings(as.numeric(home_score)),
      away_score = suppressWarnings(as.numeric(away_score))
    )
}

postgame_check_finals <- function(run_date, schedule_tbl = NULL, timezone = if (exists("TIMEZONE")) TIMEZONE else "America/Chicago") {
  d <- as.Date(run_date)
  sch <- postgame_load_schedule_status(d, schedule_tbl = schedule_tbl)
  if (nrow(sch) == 0) {
    return(list(all_final = FALSE, pending = TRUE, n_games = 0L, n_final = 0L, message = sprintf("No scheduled games found for %s.", as.character(d)), schedule = sch))
  }

  final_flag <- as.logical(sch$is_finished) | sch$game_status %in% c("final", "completed", "post", "closed")
  n_games <- nrow(sch)
  n_final <- sum(final_flag, na.rm = TRUE)
  all_final <- n_games > 0L && n_final == n_games

  tz <- as.character(timezone %||% "America/Chicago")
  if (!nzchar(tz) || !(tz %in% OlsonNames())) tz <- "America/Chicago"
  cutoff <- as.POSIXct(sprintf("%s 01:15:00", format(d + 1L, "%Y-%m-%d")), tz = tz)
  now_local <- as.POSIXct(format(Sys.time(), tz = tz, usetz = TRUE), tz = tz)
  after_cutoff <- is.finite(as.numeric(now_local)) && is.finite(as.numeric(cutoff)) && now_local >= cutoff

  msg <- if (isTRUE(all_final)) {
    sprintf("All games final for %s (%d/%d).", as.character(d), n_final, n_games)
  } else if (isTRUE(after_cutoff)) {
    sprintf("Pending finals for %s (%d/%d final) after 01:15 local.", as.character(d), n_final, n_games)
  } else {
    sprintf("Pending finals for %s (%d/%d final).", as.character(d), n_final, n_games)
  }
  list(all_final = isTRUE(all_final), pending = !isTRUE(all_final), n_games = as.integer(n_games), n_final = as.integer(n_final), after_cutoff = isTRUE(after_cutoff), message = msg, schedule = sch)
}

postgame_load_player_actuals <- function(run_date, preloaded_logs = NULL) {
  d <- as.Date(run_date)
  start_d <- as.Date(d - 1L)
  end_d <- as.Date(d + 1L)
  logs <- tibble()
  if (!is.null(preloaded_logs) && is.data.frame(preloaded_logs) && nrow(preloaded_logs) > 0) {
    logs <- as_tibble(preloaded_logs)
  } else if (exists("safe_load_player_logs", mode = "function")) {
    logs <- tryCatch(as_tibble(safe_load_player_logs(start_date = start_d, end_date = end_d, force_refresh = FALSE)), error = function(e) tibble())
  } else if (exists("provider_fetch_player_logs", mode = "function")) {
    logs <- tryCatch(as_tibble(provider_fetch_player_logs(start_d, end_d, preferred = c("nba_official", "cache", "balldontlie"))$data %||% tibble()), error = function(e) tibble())
  }
  if (nrow(logs) == 0) return(tibble())

  if (!"minutes" %in% names(logs)) logs$minutes <- NA_real_
  logs %>%
    mutate(
      game_date = as.Date(game_date),
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      player_name = as.character(player_name),
      player_name_canonical = postgame_norm_name(player_name),
      team_abbrev = postgame_norm_team(team),
      opponent_abbrev = postgame_norm_team(opponent),
      minutes = suppressWarnings(as.numeric(minutes)),
      points = suppressWarnings(as.numeric(points)),
      rebounds = suppressWarnings(as.numeric(rebounds)),
      assists = suppressWarnings(as.numeric(assists))
    ) %>%
    filter(game_date >= d - 1L, game_date <= d + 1L, !is.na(minutes), minutes > 0) %>%
    dplyr::select(game_date, game_id, player_id, player_name, player_name_canonical, team_abbrev, opponent_abbrev, minutes, points, rebounds, assists) %>%
    pivot_longer(cols = c(points, rebounds, assists), names_to = "stat_type", values_to = "actual_value") %>%
    mutate(stat_type = tolower(as.character(stat_type)))
}

postgame_team_actuals_from_schedule <- function(schedule_tbl, run_date, preloaded_logs = NULL) {
  d <- as.Date(run_date)
  sch <- as_tibble(schedule_tbl %||% tibble())
  if (nrow(sch) == 0) return(tibble())
  sch <- sch %>%
    mutate(
      game_id = as.character(game_id),
      home_team = postgame_norm_team(home_team),
      away_team = postgame_norm_team(away_team),
      home_score = suppressWarnings(as.numeric(home_score)),
      away_score = suppressWarnings(as.numeric(away_score)),
      game_key = sprintf("%s@%s", away_team, home_team),
      matchup = game_key
    )
  out <- bind_rows(
    sch %>% transmute(slate_date = d, game_id, game_key, matchup, team_abbrev = home_team, opponent_abbrev = away_team, side = "home", actual_points = home_score, opponent_points = away_score),
    sch %>% transmute(slate_date = d, game_id, game_key, matchup, team_abbrev = away_team, opponent_abbrev = home_team, side = "away", actual_points = away_score, opponent_points = home_score)
  )

  if (any(is.na(out$actual_points))) {
    logs <- if (!is.null(preloaded_logs) && is.data.frame(preloaded_logs) && nrow(preloaded_logs) > 0) {
      as_tibble(preloaded_logs)
    } else if (exists("safe_load_player_logs", mode = "function")) {
      tryCatch(
        as_tibble(safe_load_player_logs(start_date = d - 1L, end_date = d + 1L, force_refresh = FALSE)),
        error = function(e) tibble()
      )
    } else {
      tibble()
    }
    if (nrow(logs) > 0) {
      if (!"minutes" %in% names(logs)) logs$minutes <- NA_real_
      team_scores <- logs %>%
        mutate(
          game_date = as.Date(game_date),
          game_id = as.character(game_id),
          team_abbrev = postgame_norm_team(team),
          minutes = suppressWarnings(as.numeric(minutes)),
          points = suppressWarnings(as.numeric(points))
        ) %>%
        filter(game_date >= d - 1L, game_date <= d + 1L, !is.na(minutes), minutes > 0, !is.na(points), !is.na(team_abbrev)) %>%
        group_by(game_id, team_abbrev) %>%
        summarise(actual_points_logs = sum(points, na.rm = TRUE), .groups = "drop")

      if (nrow(team_scores) > 0) {
        out <- out %>%
          left_join(team_scores, by = c("game_id", "team_abbrev")) %>%
          left_join(team_scores %>% rename(opponent_abbrev = team_abbrev, opponent_points_logs = actual_points_logs), by = c("game_id", "opponent_abbrev")) %>%
          mutate(
            actual_points = dplyr::coalesce(actual_points, actual_points_logs),
            opponent_points = dplyr::coalesce(opponent_points, opponent_points_logs)
          ) %>%
          dplyr::select(-actual_points_logs, -opponent_points_logs)
      }
    }
  }

  out %>%
    mutate(actual_total_points = suppressWarnings(as.numeric(actual_points + opponent_points))) %>%
    filter(!is.na(actual_points))
}

postgame_resolve_player_accuracy <- function(player_projection, actual_long, run_date) {
  proj <- as_tibble(player_projection %||% tibble())
  act <- as_tibble(actual_long %||% tibble())
  if (nrow(proj) == 0) return(tibble())

  proj <- proj %>%
    mutate(
      slate_date = as.Date(slate_date),
      player_name_canonical = postgame_norm_name(player_name_canonical %||% player_name),
      team_abbrev = postgame_norm_team(team_abbrev),
      stat_type = tolower(as.character(stat_type)),
      line = suppressWarnings(as.numeric(line)),
      model_prob_over_final = suppressWarnings(as.numeric(model_prob_over_final))
    )
  if (nrow(act) == 0) {
    return(
      proj %>%
        mutate(
          actual_value_resolved = NA_real_,
          actual_minutes_resolved = NA_real_,
          actual_game_id_resolved = NA_character_,
          match_reason = "unresolved",
          prediction_error = NA_real_,
          abs_error = NA_real_,
          sq_error = NA_real_,
          interval_hit_p10_p90 = NA,
          actual_over = NA_real_,
          brier_over = NA_real_,
          logloss_over = NA_real_
        ) %>%
        arrange(game_key, player_name_canonical, stat_type, line, bookmaker)
    )
  }

  act <- act %>%
    mutate(
      game_date = as.Date(game_date),
      player_name_canonical = postgame_norm_name(player_name_canonical %||% player_name),
      team_abbrev = postgame_norm_team(team_abbrev),
      stat_type = tolower(as.character(stat_type)),
      actual_value = suppressWarnings(as.numeric(actual_value)),
      minutes = suppressWarnings(as.numeric(minutes))
    ) %>%
    filter(!is.na(actual_value))

  by_date_team <- act %>%
    group_by(game_date, player_name_canonical, team_abbrev, stat_type) %>%
    summarise(actual_value = first(actual_value), actual_minutes = first(minutes), actual_game_id = first(game_id), .groups = "drop")
  by_date_team_p1 <- by_date_team %>%
    mutate(game_date = as.Date(game_date - 1L)) %>%
    rename(actual_value_p1 = actual_value, actual_minutes_p1 = actual_minutes, actual_game_id_p1 = actual_game_id)
  by_date_team_m1 <- by_date_team %>%
    mutate(game_date = as.Date(game_date + 1L)) %>%
    rename(actual_value_m1 = actual_value, actual_minutes_m1 = actual_minutes, actual_game_id_m1 = actual_game_id)

  proj %>%
    left_join(by_date_team, by = c("slate_date" = "game_date", "player_name_canonical", "team_abbrev", "stat_type")) %>%
    left_join(by_date_team_p1, by = c("slate_date" = "game_date", "player_name_canonical", "team_abbrev", "stat_type")) %>%
    left_join(by_date_team_m1, by = c("slate_date" = "game_date", "player_name_canonical", "team_abbrev", "stat_type")) %>%
    mutate(
      actual_value_resolved = dplyr::coalesce(actual_value, actual_value_p1, actual_value_m1),
      actual_minutes_resolved = dplyr::coalesce(actual_minutes, actual_minutes_p1, actual_minutes_m1),
      actual_game_id_resolved = dplyr::coalesce(actual_game_id, actual_game_id_p1, actual_game_id_m1),
      match_reason = case_when(
        !is.na(actual_value) ~ "date_team_player",
        !is.na(actual_value_p1) ~ "rollover_plus1_team_player",
        !is.na(actual_value_m1) ~ "rollover_minus1_team_player",
        TRUE ~ "unresolved"
      ),
      prediction_error = actual_value_resolved - suppressWarnings(as.numeric(model_mean)),
      abs_error = abs(prediction_error),
      sq_error = prediction_error ^ 2,
      interval_hit_p10_p90 = !is.na(actual_value_resolved) & !is.na(model_p10) & !is.na(model_p90) &
        actual_value_resolved >= model_p10 & actual_value_resolved <= model_p90,
      actual_over = ifelse(!is.na(actual_value_resolved) & !is.na(line), as.numeric(actual_value_resolved > line), NA_real_),
      brier_over = ifelse(!is.na(actual_over) & !is.na(model_prob_over_final), (model_prob_over_final - actual_over) ^ 2, NA_real_),
      logloss_over = ifelse(
        !is.na(actual_over) & !is.na(model_prob_over_final),
        -(actual_over * log(pmax(pmin(model_prob_over_final, 1 - 1e-6), 1e-6)) + (1 - actual_over) * log(1 - pmax(pmin(model_prob_over_final, 1 - 1e-6), 1e-6))),
        NA_real_
      )
    ) %>%
    arrange(game_key, player_name_canonical, stat_type, line, bookmaker)
}

postgame_resolve_team_accuracy <- function(team_projection, team_actual) {
  proj <- as_tibble(team_projection %||% tibble())
  act <- as_tibble(team_actual %||% tibble())
  if (nrow(proj) == 0) return(tibble())

  proj <- proj %>%
    mutate(
      slate_date = as.Date(slate_date),
      game_id = as.character(game_id),
      team_abbrev = postgame_norm_team(team_abbrev),
      opponent_abbrev = postgame_norm_team(opponent_abbrev)
    )
  if (nrow(act) == 0) {
    return(
      proj %>%
        mutate(
          actual_points_resolved = NA_real_,
          opponent_points_resolved = NA_real_,
          actual_total_points_resolved = NA_real_,
          prediction_error = NA_real_,
          abs_error = NA_real_,
          sq_error = NA_real_,
          match_reason = "unresolved"
        ) %>%
        arrange(game_key, side)
    )
  }

  act <- act %>%
    mutate(
      slate_date = as.Date(slate_date),
      game_id = as.character(game_id),
      team_abbrev = postgame_norm_team(team_abbrev),
      opponent_abbrev = postgame_norm_team(opponent_abbrev)
    )

  by_id <- act %>%
    dplyr::select(slate_date, game_id, team_abbrev, actual_points, opponent_points, actual_total_points) %>%
    distinct(slate_date, game_id, team_abbrev, .keep_all = TRUE)
  by_pair <- act %>%
    dplyr::select(slate_date, team_abbrev, opponent_abbrev, actual_points, opponent_points, actual_total_points) %>%
    distinct(slate_date, team_abbrev, opponent_abbrev, .keep_all = TRUE)

  proj %>%
    left_join(by_id, by = c("slate_date", "game_id", "team_abbrev")) %>%
    left_join(by_pair, by = c("slate_date", "team_abbrev", "opponent_abbrev"), suffix = c("", "_pair")) %>%
    mutate(
      actual_points_resolved = dplyr::coalesce(actual_points, actual_points_pair),
      opponent_points_resolved = dplyr::coalesce(opponent_points, opponent_points_pair),
      actual_total_points_resolved = dplyr::coalesce(actual_total_points, actual_total_points_pair),
      prediction_error = actual_points_resolved - suppressWarnings(as.numeric(predicted_points_mean)),
      abs_error = abs(prediction_error),
      sq_error = prediction_error ^ 2,
      match_reason = case_when(!is.na(actual_points) ~ "game_id_team", !is.na(actual_points_pair) ~ "date_team_pair", TRUE ~ "unresolved")
    ) %>%
    arrange(game_key, side)
}

postgame_build_diagnostics <- function(player_projection, player_resolved, team_resolved, thresholds) {
  pp <- as_tibble(player_projection %||% tibble())
  pr <- as_tibble(player_resolved %||% tibble())
  tr <- as_tibble(team_resolved %||% tibble())
  th <- thresholds %||% postgame_thresholds()

  total_proj <- nrow(pp)
  resolved_proj <- sum(!is.na(pr$actual_value_resolved), na.rm = TRUE)
  join_rate <- if (total_proj > 0) resolved_proj / total_proj else NA_real_
  stale_rate <- if (nrow(pp) > 0 && "is_stale" %in% names(pp)) mean(as.logical(pp$is_stale), na.rm = TRUE) else NA_real_
  ts_missing_rate <- if (nrow(pp) > 0 && "timestamp_missing" %in% names(pp)) mean(as.logical(pp$timestamp_missing), na.rm = TRUE) else NA_real_
  minutes_mae <- if (nrow(pr) > 0) mean(abs(suppressWarnings(as.numeric(pr$projected_minutes)) - suppressWarnings(as.numeric(pr$actual_minutes_resolved))), na.rm = TRUE) else NA_real_
  coverage <- pr %>% summarise(v = mean(as.logical(interval_hit_p10_p90), na.rm = TRUE)) %>% pull(v)
  brier <- pr %>% summarise(v = mean(brier_over, na.rm = TRUE)) %>% pull(v)
  logloss <- pr %>% summarise(v = mean(logloss_over, na.rm = TRUE)) %>% pull(v)
  team_mae <- tr %>% summarise(v = mean(abs_error, na.rm = TRUE)) %>% pull(v)

  tibble(
    category = c("data_integrity", "data_freshness", "data_freshness", "minutes_model", "variance_calibration", "calibration", "calibration", "team_accuracy"),
    metric = c("projection_join_rate", "stale_rate", "timestamp_missing_rate", "minutes_mae", "interval_coverage_p10_p90", "brier_over", "logloss_over", "team_score_mae"),
    value = c(join_rate, stale_rate, ts_missing_rate, minutes_mae, coverage, brier, logloss, team_mae),
    threshold = c(0.90, 0.25, 0.10, 6.0, th$coverage_min, th$brier_max, th$logloss_max, th$team_mae_max),
    severity = c(
      ifelse(is.na(join_rate) || join_rate >= 0.90, "info", "high"),
      ifelse(is.na(stale_rate) || stale_rate <= 0.25, "info", "medium"),
      ifelse(is.na(ts_missing_rate) || ts_missing_rate <= 0.10, "info", "medium"),
      ifelse(is.na(minutes_mae) || minutes_mae <= 6.0, "info", "high"),
      ifelse(is.na(coverage) || coverage >= th$coverage_min, "info", "high"),
      ifelse(is.na(brier) || brier <= th$brier_max, "info", "high"),
      ifelse(is.na(logloss) || logloss <= th$logloss_max, "info", "high"),
      ifelse(is.na(team_mae) || team_mae <= th$team_mae_max, "info", "high")
    ),
    finding = c(
      "Projection to actual join coverage.",
      "Share of stale projected rows.",
      "Share of rows missing update timestamp.",
      "Projected minutes vs actual minutes MAE.",
      "Coverage of realized values within projected [p10, p90].",
      "Brier for over labels when line is available.",
      "Logloss for over labels when line is available.",
      "Team score MAE."
    ),
    remediation = c(
      "Audit canonical name and team/date join keys.",
      "Force pregame line refresh and review source fallback.",
      "Preserve timestamp propagation and stale labeling.",
      "Increase injury and rotation re-check cadence.",
      "Review variance/correlation assumptions.",
      "Re-run walk-forward calibration when retraining gates allow.",
      "Re-run walk-forward calibration when retraining gates allow.",
      "Review pace and blowout/minutes assumptions."
    )
  )
}

postgame_compute_extended_metrics <- function(pred, actual) {
  pred <- suppressWarnings(as.numeric(pred))
  actual <- as.numeric(actual)
  ok <- !is.na(pred) & !is.na(actual)
  if (sum(ok) < 10) {
    return(list(
      ece = NA_real_, mce = NA_real_,
      directional_accuracy = NA_real_,
      cal_slope = NA_real_, cal_intercept = NA_real_, cal_r2 = NA_real_,
      sharp_reliability = NA_real_, sharp_resolution = NA_real_, sharp_uncertainty = NA_real_
    ))
  }
  p <- pred[ok]
  y <- actual[ok]
  ece_val <- if (exists("metric_ece", mode = "function")) metric_ece(p, y) else NA_real_
  mce_val <- if (exists("metric_mce", mode = "function")) metric_mce(p, y) else NA_real_
  dir_acc <- if (exists("metric_directional_accuracy", mode = "function")) metric_directional_accuracy(p, y) else NA_real_
  cal <- if (exists("metric_calibration_slope_intercept", mode = "function")) {
    metric_calibration_slope_intercept(p, y)
  } else {
    list(slope = NA_real_, intercept = NA_real_, r_squared = NA_real_)
  }
  sharp <- if (exists("metric_sharpness_decomposition", mode = "function")) {
    metric_sharpness_decomposition(p, y)
  } else {
    list(reliability = NA_real_, resolution = NA_real_, uncertainty = NA_real_)
  }
  list(
    ece = ece_val, mce = mce_val,
    directional_accuracy = dir_acc,
    cal_slope = cal$slope, cal_intercept = cal$intercept, cal_r2 = cal$r_squared,
    sharp_reliability = sharp$reliability, sharp_resolution = sharp$resolution, sharp_uncertainty = sharp$uncertainty
  )
}

.compute_ev_balance <- function(df) {
  if (nrow(df) == 0 || !all(c("model_prob_over_final", "market_prob_over_final") %in% names(df))) {
    return(list(n_ev_over = 0L, n_ev_under = 0L, ev_balance_ratio = NA_real_))
  }
  mp <- df$model_prob_over_final
  mk <- df$market_prob_over_final
  valid <- !is.na(mp) & !is.na(mk)
  n_over  <- sum(mp[valid] > mk[valid], na.rm = TRUE)
  n_under <- sum(mp[valid] < mk[valid], na.rm = TRUE)
  ratio   <- if (n_under > 0L) n_over / n_under else NA_real_
  list(n_ev_over = as.integer(n_over), n_ev_under = as.integer(n_under), ev_balance_ratio = ratio)
}

postgame_build_summary <- function(player_resolved, team_resolved, final_state, thresholds) {
  pr <- as_tibble(player_resolved %||% tibble())
  tr <- as_tibble(team_resolved %||% tibble())
  th <- thresholds %||% postgame_thresholds()

  .summarise_scope <- function(df, scope_name) {
    base <- df %>%
      summarise(
        rows = n(),
        resolved_rows = sum(!is.na(actual_value_resolved), na.rm = TRUE),
        mae = mean(abs_error, na.rm = TRUE),
        rmse = sqrt(mean(sq_error, na.rm = TRUE)),
        coverage_p10_p90 = mean(as.logical(interval_hit_p10_p90), na.rm = TRUE),
        brier_over = mean(brier_over, na.rm = TRUE),
        logloss_over = mean(logloss_over, na.rm = TRUE),
        .groups = "drop"
      )
    ext <- postgame_compute_extended_metrics(
      df$model_prob_over_final,
      df$actual_over
    )

    ## Per-stat EV balance: count of +EV over vs +EV under recommendations.
    ## +EV over: model_prob_over_final > market_prob_over_final
    ## +EV under: (1 - model_prob_over_final) > (1 - market_prob_over_final)
    ##          i.e. model_prob_over_final < market_prob_over_final
    ev_bal <- .compute_ev_balance(df)

    base %>% mutate(
      scope = scope_name,
      ece = ext$ece,
      mce = ext$mce,
      directional_accuracy = ext$directional_accuracy,
      cal_slope = ext$cal_slope,
      cal_intercept = ext$cal_intercept,
      sharp_reliability = ext$sharp_reliability,
      sharp_resolution = ext$sharp_resolution,
      n_ev_over = ev_bal$n_ev_over,
      n_ev_under = ev_bal$n_ev_under,
      ev_balance_ratio = ev_bal$ev_balance_ratio
    )
  }

  player_overall <- .summarise_scope(pr, "player_overall")
  player_by_stat <- if (nrow(pr) > 0 && "stat_type" %in% names(pr)) {
    pr %>%
      group_split(stat_type) %>%
      map_dfr(function(chunk) {
        st <- unique(chunk$stat_type)
        .summarise_scope(chunk, paste0("player_", st))
      })
  } else {
    tibble()
  }

  team_summary <- tr %>%
    summarise(
      rows = n(),
      resolved_rows = sum(!is.na(actual_points_resolved), na.rm = TRUE),
      mae = mean(abs_error, na.rm = TRUE),
      rmse = sqrt(mean(sq_error, na.rm = TRUE))
    ) %>%
    mutate(
      scope = "team_overall",
      coverage_p10_p90 = NA_real_, brier_over = NA_real_, logloss_over = NA_real_,
      ece = NA_real_, mce = NA_real_, directional_accuracy = NA_real_,
      cal_slope = NA_real_, cal_intercept = NA_real_,
      sharp_reliability = NA_real_, sharp_resolution = NA_real_
    )

  summary_cols <- c("scope", "rows", "resolved_rows", "mae", "rmse", "coverage_p10_p90",
                     "brier_over", "logloss_over", "ece", "mce", "directional_accuracy",
                     "cal_slope", "cal_intercept", "sharp_reliability", "sharp_resolution")

  out <- bind_rows(
    player_overall %>% dplyr::select(dplyr::any_of(summary_cols)),
    player_by_stat %>% dplyr::select(dplyr::any_of(summary_cols)),
    team_summary %>% dplyr::select(dplyr::any_of(summary_cols))
  ) %>%
    mutate(
      low_accuracy_flag = case_when(
        scope == "team_overall" ~ !is.na(mae) & mae > th$team_mae_max,
        scope == "player_points" ~ !is.na(mae) & mae > th$player_mae_points_max,
        scope == "player_rebounds" ~ !is.na(mae) & mae > th$player_mae_rebounds_max,
        scope == "player_assists" ~ !is.na(mae) & mae > th$player_mae_assists_max,
        scope == "player_overall" ~ (!is.na(coverage_p10_p90) & coverage_p10_p90 < th$coverage_min) |
          (!is.na(brier_over) & brier_over > th$brier_max) |
          (!is.na(logloss_over) & logloss_over > th$logloss_max),
        TRUE ~ FALSE
      )
    )

  meta_row <- tibble(
    scope = "meta",
    rows = final_state$n_games %||% 0L,
    resolved_rows = final_state$n_final %||% 0L,
    mae = NA_real_, rmse = NA_real_, coverage_p10_p90 = NA_real_,
    brier_over = NA_real_, logloss_over = NA_real_,
    ece = NA_real_, mce = NA_real_, directional_accuracy = NA_real_,
    cal_slope = NA_real_, cal_intercept = NA_real_,
    sharp_reliability = NA_real_, sharp_resolution = NA_real_,
    low_accuracy_flag = any(out$low_accuracy_flag %in% TRUE, na.rm = TRUE)
  )

  bind_rows(meta_row, out)
}

postgame_write_accuracy_outputs <- function(accuracy_rows,
                                            summary_rows,
                                            context_lines,
                                            run_date,
                                            output_dir = "output",
                                            keep_history = NULL,
                                            history_retention = NULL) {
  run_date <- as.Date(run_date)
  if (is.null(keep_history)) keep_history <- postgame_bool_env("KEEP_HISTORY", FALSE)
  if (is.null(history_retention)) history_retention <- postgame_int_env("HISTORY_RETENTION", 200L, min_value = 1L)

  acc_dir <- file.path(output_dir, "accuracy")
  dir.create(acc_dir, recursive = TRUE, showWarnings = FALSE)

  latest_acc <- file.path(acc_dir, "accuracy_latest.csv")
  latest_summary <- file.path(acc_dir, "accuracy_summary_latest.csv")
  latest_context <- file.path(acc_dir, "accuracy_context_latest.txt")

  utils::write.csv(accuracy_rows %||% tibble(), latest_acc, row.names = FALSE)
  utils::write.csv(summary_rows %||% tibble(), latest_summary, row.names = FALSE)
  writeLines(context_lines %||% character(), latest_context)

  if (isTRUE(keep_history)) {
    dated_acc <- file.path(acc_dir, sprintf("accuracy_%s.csv", format(run_date, "%Y-%m-%d")))
    dated_summary <- file.path(acc_dir, sprintf("accuracy_summary_%s.csv", format(run_date, "%Y-%m-%d")))
    utils::write.csv(accuracy_rows %||% tibble(), dated_acc, row.names = FALSE)
    utils::write.csv(summary_rows %||% tibble(), dated_summary, row.names = FALSE)
    postgame_prune_history(acc_dir, "^accuracy_\\d{4}-\\d{2}-\\d{2}\\.csv$", history_retention)
    postgame_prune_history(acc_dir, "^accuracy_summary_\\d{4}-\\d{2}-\\d{2}\\.csv$", history_retention)
  }
  list(accuracy_latest = latest_acc, summary_latest = latest_summary, context_latest = latest_context)
}

postgame_load_latest_accuracy_bundle <- function(output_dir = "output") {
  acc_dir <- file.path(output_dir, "accuracy")
  summary_file <- file.path(acc_dir, "accuracy_summary_latest.csv")
  detail_file <- file.path(acc_dir, "accuracy_latest.csv")
  context_file <- file.path(acc_dir, "accuracy_context_latest.txt")

  summary <- if (file.exists(summary_file)) tryCatch(as_tibble(utils::read.csv(summary_file, stringsAsFactors = FALSE)), error = function(e) tibble()) else tibble()
  detail <- if (file.exists(detail_file)) tryCatch(as_tibble(utils::read.csv(detail_file, stringsAsFactors = FALSE)), error = function(e) tibble()) else tibble()
  context <- if (file.exists(context_file)) readLines(context_file, warn = FALSE) else character()

  key_vals <- list()
  for (ln in context) {
    parts <- strsplit(ln, "=", fixed = TRUE)[[1]]
    if (length(parts) >= 2L) key_vals[[parts[[1]]]] <- paste(parts[-1], collapse = "=")
  }
  low_accuracy <- if (nrow(summary) > 0 && "low_accuracy_flag" %in% names(summary)) any(as.logical(summary$low_accuracy_flag), na.rm = TRUE) else FALSE

  list(
    status = as.character(key_vals$status %||% "unavailable"),
    message = as.character(key_vals$message %||% ""),
    run_date = as.character(key_vals$run_date %||% NA_character_),
    summary = summary,
    detail = detail,
    context = context,
    low_accuracy = isTRUE(low_accuracy)
  )
}

## =============================================================================
## Cumulative Accuracy from Backtest CSV
## =============================================================================
## Reads the walk_forward CSV (built by build_backtest_csv_from_snapshots()) and
## computes cumulative accuracy metrics from ALL resolved rows across all dates.

postgame_cumulative_from_backtest <- function(backtest_file = NULL,
                                              backtest_dir = NULL,
                                              as_of_date = NULL,
                                              min_resolved = 20L,
                                              max_detail_rows = 500L,
                                              side_slice_min_n = 20L) {
  as_of_date <- suppressWarnings(as.Date(as_of_date))
  if (length(as_of_date) != 1L) as_of_date <- as.Date(NA)
  empty_result <- list(
    status = "no_data",
    total_rows = 0L,
    resolved_rows = 0L,
    date_range = c(NA_character_, NA_character_),
    resolved_through_date = NA_character_,
    as_of_date = as.character(as_of_date %||% as.Date(NA)),
    as_of_pending_row_appended = FALSE,
    profit_side_assumption = "published_side_or_prob_threshold",
    dollars_per_unit = suppressWarnings(as.numeric(if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 1)),
    cumulative_summary = tibble(),
    per_date_summary = tibble(),
    per_game_detail = tibble(),
    model_comparison = tibble(),
    model_paired = tibble(),
    roi_by_decile = tibble(),
    precision_at_k = tibble(),
    side_balance_monitor = tibble(),
    side_calibration_slices = tibble(),
    team_market_quality_by_market = tibble(),
    team_market_quality_by_source = tibble(),
    team_market_quality_by_book = tibble(),
    team_market_quality_blockers = tibble()
  )

  ## Locate the walk_forward CSV
  bt_file <- as.character(backtest_file %||% NA_character_)
  if (is.na(bt_file) || !nzchar(bt_file) || !file.exists(bt_file)) {
    if (is.null(backtest_dir)) {
      backtest_dir <- if (exists("SEASON_BACKTEST_RESULTS_DIR")) {
        as.character(SEASON_BACKTEST_RESULTS_DIR)
      } else {
        file.path("backtest", "results")
      }
    }
    if (dir.exists(backtest_dir)) {
      files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
      if (length(files) > 0) {
        finfo <- file.info(files)
        bt_file <- files[order(finfo$mtime, decreasing = TRUE)][1]
      }
    }
  }
  if (is.na(bt_file) || !file.exists(bt_file)) return(empty_result)

  bt <- tryCatch(as_tibble(utils::read.csv(bt_file, stringsAsFactors = FALSE)), error = function(e) tibble())
  if (nrow(bt) == 0) return(empty_result)

  ## Filter to resolved rows only (real outcomes, no fabrication)
  bt$actual_over <- suppressWarnings(as.numeric(bt$actual_over))
  if ("actual_push" %in% names(bt)) {
    bt$actual_push <- suppressWarnings(as.integer(bt$actual_push))
  }
  resolved <- bt %>% filter(!is.na(actual_over), actual_over %in% c(0, 1))
  if ("actual_push" %in% names(resolved)) {
    resolved <- resolved %>% filter(is.na(actual_push) | actual_push != 1L)
  }
  if (nrow(resolved) < min_resolved) return(empty_result)

  ## Identify column names
  date_col <- if ("game_date" %in% names(resolved)) "game_date" else if ("date" %in% names(resolved)) "date" else NA_character_
  if (is.na(date_col)) return(empty_result)
  resolved$game_date <- as.Date(resolved[[date_col]])
  resolved <- resolved %>% filter(!is.na(game_date))

  stat_col <- if ("stat" %in% names(resolved)) "stat" else if ("stat_type" %in% names(resolved)) "stat_type" else NA_character_
  projection_domain <- if ("projection_domain" %in% names(resolved)) {
    tolower(as.character(resolved$projection_domain))
  } else {
    rep(ifelse("market_type" %in% names(resolved) & !("player_id" %in% names(resolved)), "team_markets", "player_props"), nrow(resolved))
  }
  is_team_domain <- grepl("^team", projection_domain)
  resolved_contract <- if (exists("resolve_published_probability_contract", mode = "function")) {
    tryCatch(
      resolve_published_probability_contract(
        df = resolved,
        domain = projection_domain,
        context = "postgame_cumulative_from_backtest"
      ),
      error = function(e) NULL
    )
  } else {
    NULL
  }
  pred_props <- dplyr::coalesce(
    if (!is.null(resolved_contract)) suppressWarnings(as.numeric(resolved_contract$prob)) else NA_real_,
    if ("prob_over_recal" %in% names(resolved)) suppressWarnings(as.numeric(resolved$prob_over_recal)) else NA_real_,
    if ("blended_prob_over" %in% names(resolved)) suppressWarnings(as.numeric(resolved$blended_prob_over)) else NA_real_,
    if ("prob_over_cal" %in% names(resolved)) suppressWarnings(as.numeric(resolved$prob_over_cal)) else NA_real_,
    if ("prob_over" %in% names(resolved)) suppressWarnings(as.numeric(resolved$prob_over)) else NA_real_
  )
  pred_team_published <- dplyr::coalesce(
    if (!is.null(resolved_contract)) suppressWarnings(as.numeric(resolved_contract$prob)) else NA_real_,
    if ("blended_prob_over" %in% names(resolved)) suppressWarnings(as.numeric(resolved$blended_prob_over)) else NA_real_,
    if ("prob_over_cal" %in% names(resolved)) suppressWarnings(as.numeric(resolved$prob_over_cal)) else NA_real_,
    if ("prob_over" %in% names(resolved)) suppressWarnings(as.numeric(resolved$prob_over)) else NA_real_,
    if ("prob_over_recal" %in% names(resolved)) suppressWarnings(as.numeric(resolved$prob_over_recal)) else NA_real_
  )
  resolved$projection_domain <- projection_domain
  resolved$pred <- ifelse(is_team_domain, pred_team_published, pred_props)
  resolved <- resolved %>% filter(!is.na(pred))
  if (nrow(resolved) < min_resolved) return(empty_result)

  dollars_per_unit <- suppressWarnings(as.numeric(if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 1))
  if (is.na(dollars_per_unit) || !is.finite(dollars_per_unit) || dollars_per_unit <= 0) dollars_per_unit <- 1

  date_range <- c(
    as.character(min(resolved$game_date, na.rm = TRUE)),
    as.character(max(resolved$game_date, na.rm = TRUE))
  )

  ## --- Cumulative summary by stat ---
  stat_vals <- if (!is.na(stat_col)) tolower(as.character(resolved[[stat_col]])) else rep("all", nrow(resolved))
  resolved$.stat <- stat_vals

  cumulative_summary <- bind_rows(lapply(unique(resolved$.stat), function(s) {
    sub <- resolved[resolved$.stat == s, , drop = FALSE]
    if (nrow(sub) < 10) return(tibble())
    p <- sub$pred
    a <- sub$actual_over
    cal <- if (exists("metric_calibration_slope_intercept", mode = "function")) {
      tryCatch(metric_calibration_slope_intercept(p, a), error = function(e) list(slope = NA_real_, intercept = NA_real_))
    } else list(slope = NA_real_, intercept = NA_real_)
    tibble(
      stat_type = s,
      n = nrow(sub),
      coverage = mean(!is.na(p)),
      brier = if (exists("metric_brier", mode = "function")) tryCatch(metric_brier(p, a), error = function(e) NA_real_) else NA_real_,
      logloss = if (exists("metric_logloss", mode = "function")) tryCatch(metric_logloss(p, a), error = function(e) NA_real_) else NA_real_,
      bss_climatology = if (exists("metric_bss", mode = "function")) tryCatch(metric_bss(p, a), error = function(e) NA_real_) else NA_real_,
      bss_market = if (exists("metric_bss", mode = "function") && "market_prob" %in% names(sub) && any(!is.na(sub$market_prob))) {
        tryCatch(metric_bss(p, a, ref_pred = suppressWarnings(as.numeric(sub$market_prob))), error = function(e) NA_real_)
      } else NA_real_,
      directional_accuracy = if (exists("metric_directional_accuracy", mode = "function")) tryCatch(metric_directional_accuracy(p, a), error = function(e) NA_real_) else NA_real_,
      ece = if (exists("metric_ece", mode = "function")) tryCatch(metric_ece(p, a), error = function(e) NA_real_) else NA_real_,
      cal_slope = cal$slope,
      cal_intercept = cal$intercept
    )
  }))

  ## Add an "overall" row
  if (nrow(resolved) >= 10) {
    p_all <- resolved$pred
    a_all <- resolved$actual_over
    cal_all <- if (exists("metric_calibration_slope_intercept", mode = "function")) {
      tryCatch(metric_calibration_slope_intercept(p_all, a_all), error = function(e) list(slope = NA_real_, intercept = NA_real_))
    } else list(slope = NA_real_, intercept = NA_real_)
    .mkt_all <- if ("market_prob" %in% names(resolved)) suppressWarnings(as.numeric(resolved$market_prob)) else NULL
    overall_row <- tibble(
      stat_type = "overall",
      n = nrow(resolved),
      coverage = mean(!is.na(p_all)),
      brier = if (exists("metric_brier", mode = "function")) tryCatch(metric_brier(p_all, a_all), error = function(e) NA_real_) else NA_real_,
      logloss = if (exists("metric_logloss", mode = "function")) tryCatch(metric_logloss(p_all, a_all), error = function(e) NA_real_) else NA_real_,
      bss_climatology = if (exists("metric_bss", mode = "function")) tryCatch(metric_bss(p_all, a_all), error = function(e) NA_real_) else NA_real_,
      bss_market = if (exists("metric_bss", mode = "function") && !is.null(.mkt_all) && any(!is.na(.mkt_all))) {
        tryCatch(metric_bss(p_all, a_all, ref_pred = .mkt_all), error = function(e) NA_real_)
      } else NA_real_,
      directional_accuracy = if (exists("metric_directional_accuracy", mode = "function")) tryCatch(metric_directional_accuracy(p_all, a_all), error = function(e) NA_real_) else NA_real_,
      ece = if (exists("metric_ece", mode = "function")) tryCatch(metric_ece(p_all, a_all), error = function(e) NA_real_) else NA_real_,
      cal_slope = cal_all$slope,
      cal_intercept = cal_all$intercept
    )
    cumulative_summary <- bind_rows(overall_row, cumulative_summary)
  }

  ## --- Per-date summary with running cumulative accuracy ---
  chosen_side <- if ("side" %in% names(resolved)) tolower(trimws(as.character(resolved$side))) else rep(NA_character_, nrow(resolved))
  chosen_side[!(chosen_side %in% c("over", "under"))] <- NA_character_
  chosen_side <- dplyr::coalesce(chosen_side, ifelse(resolved$pred >= 0.5, "over", "under"))

  stake_generic <- if ("stake_units" %in% names(resolved)) suppressWarnings(as.numeric(resolved$stake_units)) else rep(NA_real_, nrow(resolved))
  stake_over <- if ("stake_units_over" %in% names(resolved)) suppressWarnings(as.numeric(resolved$stake_units_over)) else rep(NA_real_, nrow(resolved))
  stake_under <- if ("stake_units_under" %in% names(resolved)) suppressWarnings(as.numeric(resolved$stake_units_under)) else rep(NA_real_, nrow(resolved))
  odds_generic <- if ("odds" %in% names(resolved)) suppressWarnings(as.numeric(resolved$odds)) else rep(NA_real_, nrow(resolved))
  odds_over <- if ("over_odds" %in% names(resolved)) suppressWarnings(as.numeric(resolved$over_odds)) else rep(NA_real_, nrow(resolved))
  odds_under <- if ("under_odds" %in% names(resolved)) suppressWarnings(as.numeric(resolved$under_odds)) else rep(NA_real_, nrow(resolved))

  chosen_stake_units <- ifelse(
    chosen_side == "over",
    dplyr::coalesce(stake_over, stake_generic),
    ifelse(chosen_side == "under", dplyr::coalesce(stake_under, stake_generic), stake_generic)
  )
  chosen_odds <- ifelse(
    chosen_side == "over",
    dplyr::coalesce(odds_over, odds_generic),
    ifelse(chosen_side == "under", dplyr::coalesce(odds_under, odds_generic), odds_generic)
  )
  chosen_win <- ifelse(chosen_side == "over", resolved$actual_over == 1, ifelse(chosen_side == "under", resolved$actual_over == 0, NA))
  payout_mult <- ifelse(chosen_odds > 0, chosen_odds / 100, ifelse(chosen_odds < 0, 100 / abs(chosen_odds), NA_real_))
  profit_rows_ok <- is.finite(chosen_stake_units) & chosen_stake_units > 0 & is.finite(chosen_odds) & !is.na(chosen_win)
  profit_units_row <- rep(NA_real_, nrow(resolved))
  profit_units_row[profit_rows_ok] <- ifelse(
    chosen_win[profit_rows_ok],
    chosen_stake_units[profit_rows_ok] * payout_mult[profit_rows_ok],
    -chosen_stake_units[profit_rows_ok]
  )
  resolved$.chosen_side_eval <- chosen_side
  resolved$.profit_rows_ok_eval <- profit_rows_ok
  resolved$.profit_units_row_eval <- profit_units_row
  resolved$.stake_units_pl_eval <- chosen_stake_units

  per_date_summary <- resolved %>%
    mutate(
      .correct = as.integer((pred >= 0.5) == (actual_over == 1)),
      .chosen_side = chosen_side,
      .profit_rows_ok = profit_rows_ok,
      .stake_units_pl = chosen_stake_units,
      .profit_units_row = profit_units_row
    ) %>%
    group_by(game_date) %>%
    summarise(
      n_props = n(),
      n_correct = sum(.correct, na.rm = TRUE),
      hit_rate = round(n_correct / n_props, 4),
      profit_rows_covered = sum(.profit_rows_ok, na.rm = TRUE),
      stake_coverage_pct = round(profit_rows_covered / n_props, 4),
      total_units_wagered = ifelse(profit_rows_covered > 0, sum(.stake_units_pl[.profit_rows_ok], na.rm = TRUE), NA_real_),
      profit_units = ifelse(profit_rows_covered > 0, sum(.profit_units_row[.profit_rows_ok], na.rm = TRUE), NA_real_),
      roi_units = ifelse(is.finite(total_units_wagered) & total_units_wagered > 0, profit_units / total_units_wagered, NA_real_),
      .groups = "drop"
    ) %>%
    arrange(game_date) %>%
    mutate(
      cum_props = cumsum(n_props),
      cum_correct = cumsum(n_correct),
      cum_accuracy = round(cum_correct / cum_props, 4),
      date_status = "resolved",
      `profit_$` = ifelse(is.finite(profit_units), profit_units * dollars_per_unit, NA_real_),
      `cumulative_profit_$` = cumsum(dplyr::coalesce(`profit_$`, 0)),
      cumulative_units_wagered = cumsum(dplyr::coalesce(total_units_wagered, 0)),
      cumulative_profit_units = cumsum(dplyr::coalesce(profit_units, 0)),
      cumulative_roi = ifelse(cumulative_units_wagered > 0, cumulative_profit_units / cumulative_units_wagered, NA_real_)
    ) %>%
    dplyr::select(
      game_date, date_status, n_props, n_correct, hit_rate, cum_props, cum_correct, cum_accuracy,
      profit_rows_covered, stake_coverage_pct,
      total_units_wagered, profit_units, roi_units,
      `profit_$`, `cumulative_profit_$`, cumulative_roi
    )

  pending_row_appended <- FALSE
  if (!is.na(as_of_date) && nrow(per_date_summary) > 0L) {
    max_resolved_date <- suppressWarnings(max(as.Date(per_date_summary$game_date), na.rm = TRUE))
    if (!is.na(max_resolved_date) && as_of_date > max_resolved_date) {
      last_row <- per_date_summary[nrow(per_date_summary), , drop = FALSE]
      pending_row <- tibble(
        game_date = as.Date(as_of_date),
        date_status = "pending_unsettled",
        n_props = 0L,
        n_correct = 0L,
        hit_rate = NA_real_,
        cum_props = suppressWarnings(as.integer(last_row$cum_props[[1]] %||% 0L)),
        cum_correct = suppressWarnings(as.integer(last_row$cum_correct[[1]] %||% 0L)),
        cum_accuracy = suppressWarnings(as.numeric(last_row$cum_accuracy[[1]] %||% NA_real_)),
        profit_rows_covered = 0L,
        stake_coverage_pct = NA_real_,
        total_units_wagered = NA_real_,
        profit_units = NA_real_,
        roi_units = NA_real_,
        `profit_$` = NA_real_,
        `cumulative_profit_$` = suppressWarnings(as.numeric(last_row$`cumulative_profit_$`[[1]] %||% NA_real_)),
        cumulative_roi = suppressWarnings(as.numeric(last_row$cumulative_roi[[1]] %||% NA_real_))
      )
      per_date_summary <- bind_rows(per_date_summary, pending_row) %>% arrange(game_date)
      pending_row_appended <- TRUE
    }
  }

  ## --- Side balance monitor (player props only; resolved rows only) ---
  side_balance_monitor <- tibble()
  side_calibration_slices <- tibble()
  props_resolved <- resolved %>% filter(!grepl("^team", .data$projection_domain))
  if (nrow(props_resolved) > 0) {
    props_resolved <- props_resolved %>%
      mutate(
        .stat_side = if (!is.na(stat_col)) tolower(as.character(.data[[stat_col]])) else "unknown",
        .source = if ("source" %in% names(.)) as.character(source) else NA_character_,
        .book = if ("bookmaker" %in% names(.)) tolower(as.character(bookmaker)) else NA_character_,
        .chosen_side = .data$.chosen_side_eval,
        .profit_rows_ok = .data$.profit_rows_ok_eval,
        .profit_units_row = .data$.profit_units_row_eval,
        .stake_units_pl = .data$.stake_units_pl_eval,
        .ev_over = if ("ev_over" %in% names(.)) suppressWarnings(as.numeric(ev_over)) else if ("ev" %in% names(.)) {
          ev_generic <- suppressWarnings(as.numeric(ev))
          ifelse(.chosen_side == "over", ev_generic, NA_real_)
        } else NA_real_,
        .ev_under = if ("ev_under" %in% names(.)) suppressWarnings(as.numeric(ev_under)) else if ("ev" %in% names(.)) {
          ev_generic <- suppressWarnings(as.numeric(ev))
          ifelse(.chosen_side == "under", ev_generic, NA_real_)
        } else NA_real_
      )

    max_date <- suppressWarnings(max(as.Date(props_resolved$game_date), na.rm = TRUE))
    if (!is.na(max_date)) {
      for (w in c(7L, 30L)) {
        w_start <- as.Date(max_date) - (as.integer(w) - 1L)
        subw <- props_resolved %>% filter(as.Date(game_date) >= w_start, as.Date(game_date) <= as.Date(max_date))
        if (nrow(subw) == 0L) next
        side_balance_monitor <- bind_rows(side_balance_monitor,
          subw %>%
            group_by(stat_type = .stat_side) %>%
            summarise(
              window_days = as.integer(w),
              window_start = as.Date(w_start),
              window_end = as.Date(max_date),
              resolved_rows = n(),
              pos_ev_over_n = sum(is.finite(.ev_over) & .ev_over > 0, na.rm = TRUE),
              pos_ev_under_n = sum(is.finite(.ev_under) & .ev_under > 0, na.rm = TRUE),
              pos_ev_over_coverage = sum(is.finite(.ev_over), na.rm = TRUE),
              pos_ev_under_coverage = sum(is.finite(.ev_under), na.rm = TRUE),
              realized_over_rows = sum(.profit_rows_ok & .chosen_side == "over", na.rm = TRUE),
              realized_under_rows = sum(.profit_rows_ok & .chosen_side == "under", na.rm = TRUE),
              over_stake_units = sum(ifelse(.profit_rows_ok & .chosen_side == "over", .stake_units_pl, 0), na.rm = TRUE),
              under_stake_units = sum(ifelse(.profit_rows_ok & .chosen_side == "under", .stake_units_pl, 0), na.rm = TRUE),
              over_profit_units = sum(ifelse(.profit_rows_ok & .chosen_side == "over", .profit_units_row, 0), na.rm = TRUE),
              under_profit_units = sum(ifelse(.profit_rows_ok & .chosen_side == "under", .profit_units_row, 0), na.rm = TRUE),
              over_roi_units = ifelse(over_stake_units > 0, over_profit_units / over_stake_units, NA_real_),
              under_roi_units = ifelse(under_stake_units > 0, under_profit_units / under_stake_units, NA_real_),
              .groups = "drop"
            ) %>%
            arrange(stat_type)
        )
      }
    }

    ## --- Side calibration slices (published side probability) ---
    side_prob <- ifelse(props_resolved$.chosen_side == "over", props_resolved$pred, 1 - props_resolved$pred)
    side_actual <- ifelse(props_resolved$.chosen_side == "over", props_resolved$actual_over, 1 - props_resolved$actual_over)
    side_cal_df <- props_resolved %>%
      mutate(
        chosen_side = .data$.chosen_side,
        side_prob = suppressWarnings(as.numeric(side_prob[seq_len(n())])),
        side_actual = suppressWarnings(as.numeric(side_actual[seq_len(n())])),
        stat_type = .stat_side,
        source = .source,
        bookmaker = .book
      ) %>%
      filter(chosen_side %in% c("over", "under"), is.finite(side_prob), side_actual %in% c(0, 1))

    if (nrow(side_cal_df) > 0) {
      slice_tbl <- side_cal_df %>%
        group_by(chosen_side, stat_type, source, bookmaker) %>%
        summarise(
          n = n(),
          mean_prob = mean(side_prob, na.rm = TRUE),
          hit_rate = mean(side_actual, na.rm = TRUE),
          brier = if (exists("metric_brier", mode = "function")) tryCatch(metric_brier(side_prob, side_actual), error = function(e) NA_real_) else NA_real_,
          logloss = if (exists("metric_logloss", mode = "function")) tryCatch(metric_logloss(side_prob, side_actual), error = function(e) NA_real_) else NA_real_,
          ece = if (exists("metric_ece", mode = "function")) tryCatch(metric_ece(side_prob, side_actual), error = function(e) NA_real_) else NA_real_,
          .groups = "drop"
        ) %>%
        arrange(desc(n), chosen_side, stat_type, source, bookmaker)

      side_calibration_slices <- bind_rows(lapply(seq_len(nrow(slice_tbl)), function(i) {
        r <- slice_tbl[i, , drop = FALSE]
        idx <- which(
          side_cal_df$chosen_side == r$chosen_side[[1]] &
            side_cal_df$stat_type == r$stat_type[[1]] &
            dplyr::coalesce(side_cal_df$source, "") == dplyr::coalesce(r$source[[1]], "") &
            dplyr::coalesce(side_cal_df$bookmaker, "") == dplyr::coalesce(r$bookmaker[[1]], "")
        )
        if (length(idx) >= as.integer(side_slice_min_n) && exists("metric_calibration_slope_intercept", mode = "function")) {
          cal <- tryCatch(metric_calibration_slope_intercept(side_cal_df$side_prob[idx], side_cal_df$side_actual[idx]), error = function(e) list(slope = NA_real_, intercept = NA_real_))
          r$cal_slope <- cal$slope
          r$cal_intercept <- cal$intercept
          r$status <- "ok"
        } else {
          r$cal_slope <- NA_real_
          r$cal_intercept <- NA_real_
          r$status <- sprintf("insufficient n (<%d)", as.integer(side_slice_min_n))
        }
        r
      }))
    }
  }

  ## --- Per-game box-score-vs-model detail ---
  actual_val_col <- if ("actual_value" %in% names(resolved)) "actual_value" else NA_character_
  detail_src <- if ("projection_domain" %in% names(resolved)) {
    resolved %>% filter(.data$projection_domain == "player_props")
  } else {
    resolved
  }
  if (nrow(detail_src) == 0L) detail_src <- resolved
  per_game_detail <- detail_src %>%
    transmute(
      game_date = game_date,
      player_name = if ("player_name" %in% names(.)) as.character(player_name) else NA_character_,
      stat = if (!is.na(stat_col)) as.character(.data[[stat_col]]) else NA_character_,
      line = suppressWarnings(as.numeric(line)),
      model_prob_over = round(pred, 4),
      actual_value = if (!is.na(actual_val_col)) suppressWarnings(as.numeric(.data[[actual_val_col]])) else NA_real_,
      actual_over = as.integer(actual_over),
      correct = as.integer((pred >= 0.5) == (actual_over == 1))
    ) %>%
    arrange(desc(game_date), player_name, stat)
  if (nrow(per_game_detail) > max_detail_rows) {
    per_game_detail <- per_game_detail %>% slice_head(n = max_detail_rows)
  }

  ## --- Team market data quality transparency (resolved rows only) ---
  team_market_quality_by_market <- tibble()
  team_market_quality_by_source <- tibble()
  team_market_quality_by_book <- tibble()
  team_market_quality_blockers <- tibble()
  team_resolved <- resolved %>% filter(grepl("^team", .data$projection_domain))
  if (nrow(team_resolved) > 0) {
    team_resolved <- team_resolved %>%
      mutate(
        market_type = if ("market_type" %in% names(.)) tolower(as.character(market_type)) else "unknown",
        source = if ("source" %in% names(.)) as.character(source) else NA_character_,
        bookmaker = if ("bookmaker" %in% names(.)) tolower(as.character(bookmaker)) else NA_character_
      )
    team_resolved <- team_resolved %>%
      mutate(
        .tm_pred = if ("blended_prob_over" %in% names(.)) suppressWarnings(as.numeric(blended_prob_over)) else NA_real_,
        .tm_mkt = if ("market_prob_over" %in% names(.)) suppressWarnings(as.numeric(market_prob_over)) else NA_real_,
        .tm_actual = as.numeric(actual_over)
      )
    team_market_quality_by_market <- team_resolved %>%
      group_by(market_type) %>%
      summarise(
        resolved_rows = n(),
        distinct_games = dplyr::n_distinct(as.character(game_id %||% event_id %||% "")),
        model_brier = ifelse(sum(!is.na(.tm_pred) & !is.na(.tm_actual)) >= 10,
          mean((.tm_pred[!is.na(.tm_pred) & !is.na(.tm_actual)] - .tm_actual[!is.na(.tm_pred) & !is.na(.tm_actual)])^2),
          NA_real_),
        market_brier = ifelse(sum(!is.na(.tm_mkt) & !is.na(.tm_actual)) >= 10,
          mean((.tm_mkt[!is.na(.tm_mkt) & !is.na(.tm_actual)] - .tm_actual[!is.na(.tm_mkt) & !is.na(.tm_actual)])^2),
          NA_real_),
        model_accuracy = ifelse(sum(!is.na(.tm_pred) & !is.na(.tm_actual)) >= 10,
          mean((.tm_pred[!is.na(.tm_pred) & !is.na(.tm_actual)] >= 0.5) == (.tm_actual[!is.na(.tm_pred) & !is.na(.tm_actual)] == 1)),
          NA_real_),
        delta_brier = ifelse(!is.na(model_brier) & !is.na(market_brier),
          model_brier - market_brier, NA_real_),
        .groups = "drop"
      ) %>%
      dplyr::select(-any_of(c(".tm_pred", ".tm_mkt", ".tm_actual"))) %>%
      arrange(desc(resolved_rows), market_type)
    team_market_quality_by_source <- team_resolved %>%
      count(source, name = "resolved_rows") %>%
      mutate(share = ifelse(sum(resolved_rows) > 0, resolved_rows / sum(resolved_rows), NA_real_)) %>%
      arrange(desc(resolved_rows), source)
    team_market_quality_by_book <- team_resolved %>%
      count(bookmaker, name = "resolved_rows") %>%
      mutate(share = ifelse(sum(resolved_rows) > 0, resolved_rows / sum(resolved_rows), NA_real_)) %>%
      arrange(desc(resolved_rows), bookmaker)

    fallback_rows <- sum(grepl("espn", tolower(as.character(team_resolved$source %||% ""))), na.rm = TRUE)
    blockers <- list()
    if (nrow(team_resolved) < 100L) {
      blockers[[length(blockers) + 1L]] <- tibble(
        severity = "BLOCKER",
        metric = "Team market sample size",
        value = sprintf("Resolved non-push rows=%d (<100); metrics are high-variance.", nrow(team_resolved))
      )
    }
    if (fallback_rows == nrow(team_resolved) && nrow(team_resolved) > 0) {
      blockers[[length(blockers) + 1L]] <- tibble(
        severity = "BLOCKER",
        metric = "Team market source fallback",
        value = sprintf("All %d resolved team rows in current cumulative window are from ESPN fallback.", nrow(team_resolved))
      )
    }
    team_market_quality_blockers <- if (length(blockers) > 0) bind_rows(blockers) else tibble(
      severity = "NOTE", metric = "Team market data quality", value = "No deterministic blockers triggered."
    )
  }

  ## --- Multi-model comparison using evaluate_multi_model() ---
  model_comparison <- tibble()
  model_paired <- tibble()
  roi_by_decile <- tibble()
  precision_at_k <- tibble()
  if (exists("evaluate_multi_model", mode = "function")) {
    comp_df <- resolved %>%
      transmute(
        actual = actual_over,
        model_raw = if ("prob_over" %in% names(.)) suppressWarnings(as.numeric(prob_over)) else NA_real_,
        model_cal = if ("prob_over_cal" %in% names(.)) suppressWarnings(as.numeric(prob_over_cal)) else NA_real_,
        model_blended = if ("blended_prob_over" %in% names(.)) suppressWarnings(as.numeric(blended_prob_over)) else NA_real_,
        model_recal = if ("prob_over_recal" %in% names(.)) suppressWarnings(as.numeric(prob_over_recal)) else NA_real_,
        market = if ("market_prob_over" %in% names(.)) suppressWarnings(as.numeric(market_prob_over)) else NA_real_,
        odds = if ("over_odds" %in% names(.)) suppressWarnings(as.numeric(over_odds)) else NA_real_
      )
    mc <- tryCatch(
      evaluate_multi_model(
        comp_df,
        actual_col = "actual",
        model_cols = c("model_raw", "model_cal", "model_blended", "model_recal", "market"),
        odds_col = "odds",
        n_boot = 500L
      ),
      error = function(e) list(per_model = tibble(), comparisons = tibble(), roi = tibble(), precision_at_k = tibble())
    )
    model_comparison <- mc$per_model %||% tibble()
    model_paired <- mc$comparisons %||% tibble()
    roi_by_decile <- mc$roi %||% tibble()
    precision_at_k <- mc$precision_at_k %||% tibble()
  }

  list(
    status = "cumulative",
    total_rows = as.integer(nrow(bt)),
    resolved_rows = as.integer(nrow(resolved)),
    date_range = date_range,
    resolved_through_date = as.character(date_range[[2]] %||% NA_character_),
    as_of_date = as.character(as_of_date %||% as.Date(NA)),
    as_of_pending_row_appended = isTRUE(pending_row_appended),
    profit_side_assumption = "Use explicit side column when available; otherwise side := (published model_prob_over >= 0.5 ? over : under).",
    dollars_per_unit = dollars_per_unit,
    cumulative_summary = cumulative_summary,
    per_date_summary = per_date_summary,
    per_game_detail = per_game_detail,
    model_comparison = model_comparison,
    model_paired = model_paired,
    roi_by_decile = roi_by_decile,
    precision_at_k = precision_at_k,
    side_balance_monitor = side_balance_monitor,
    side_calibration_slices = side_calibration_slices,
    team_market_quality_by_market = team_market_quality_by_market,
    team_market_quality_by_source = team_market_quality_by_source,
    team_market_quality_by_book = team_market_quality_by_book,
    team_market_quality_blockers = team_market_quality_blockers
  )
}

postgame_build_outputs_from_resolved <- function(run_date,
                                                 final_state,
                                                 player_proj,
                                                 team_proj,
                                                 player_resolved,
                                                 team_resolved,
                                                 thresholds) {
  diagnostics <- postgame_build_diagnostics(player_proj, player_resolved, team_resolved, thresholds)
  summary <- postgame_build_summary(player_resolved, team_resolved, final_state, thresholds)
  low_accuracy <- any(as.logical(summary$low_accuracy_flag), na.rm = TRUE)

  team_summary <- team_resolved %>%
    group_by(team_abbrev) %>%
    summarise(
      games = n(),
      mae = mean(abs_error, na.rm = TRUE),
      rmse = sqrt(mean(sq_error, na.rm = TRUE)),
      mean_error = mean(prediction_error, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    arrange(desc(mae))
  player_summary <- player_resolved %>%
    group_by(stat_type) %>%
    summarise(
      rows = n(),
      mae = mean(abs_error, na.rm = TRUE),
      rmse = sqrt(mean(sq_error, na.rm = TRUE)),
      coverage_p10_p90 = mean(as.logical(interval_hit_p10_p90), na.rm = TRUE),
      brier_over = mean(brier_over, na.rm = TRUE),
      logloss_over = mean(logloss_over, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    arrange(desc(mae))
  worst_misses <- player_resolved %>%
    filter(!is.na(abs_error)) %>%
    arrange(desc(abs_error)) %>%
    dplyr::select(game_key, player_name, team_abbrev, stat_type, line, model_mean, actual_value_resolved, prediction_error, abs_error, match_reason) %>%
    slice_head(n = 15)

  ## Multi-model comparison (raw vs calibrated vs blended vs market)
  model_comparison <- tibble()
  model_paired <- tibble()
  roi_by_decile <- tibble()
  precision_at_k <- tibble()
  pr <- as_tibble(player_resolved %||% tibble())
  if (nrow(pr) > 0 && exists("evaluate_multi_model", mode = "function")) {
    comp_df <- pr %>%
      transmute(
        actual = suppressWarnings(as.numeric(actual_over)),
        model_raw = suppressWarnings(as.numeric(model_prob_over_raw)),
        model_cal = suppressWarnings(as.numeric(model_prob_over_cal)),
        model_blended = suppressWarnings(as.numeric(model_prob_over_final)),
        market = suppressWarnings(as.numeric(market_prob_over_final)),
        odds = suppressWarnings(as.numeric(market_odds_over))
      )
    mc <- tryCatch(
      evaluate_multi_model(
        comp_df,
        actual_col = "actual",
        model_cols = c("model_raw", "model_cal", "model_blended", "market"),
        odds_col = "odds",
        n_boot = 500L
      ),
      error = function(e) list(per_model = tibble(), comparisons = tibble(), roi = tibble(), precision_at_k = tibble())
    )
    model_comparison <- mc$per_model %||% tibble()
    model_paired <- mc$comparisons %||% tibble()
    roi_by_decile <- mc$roi %||% tibble()
    precision_at_k <- mc$precision_at_k %||% tibble()
  }

  accuracy_rows <- bind_rows(
    player_resolved %>%
      transmute(
        projection_domain = "player_prop",
        slate_date, game_id, game_key, matchup,
        team_abbrev, opponent_abbrev,
        player_name, stat_type,
        line = suppressWarnings(as.numeric(line)),
        model_mean = suppressWarnings(as.numeric(model_mean)),
        model_sd = suppressWarnings(as.numeric(model_sd)),
        model_p10 = suppressWarnings(as.numeric(model_p10)),
        model_p90 = suppressWarnings(as.numeric(model_p90)),
        model_prob_over = suppressWarnings(as.numeric(model_prob_over_final)),
        market_prob_over = suppressWarnings(as.numeric(market_prob_over_final)),
        market_odds_over = suppressWarnings(as.numeric(market_odds_over)),
        market_odds_under = suppressWarnings(as.numeric(market_odds_under)),
        actual_value = suppressWarnings(as.numeric(actual_value_resolved)),
        actual_over = suppressWarnings(as.numeric(actual_over)),
        prediction_error = suppressWarnings(as.numeric(prediction_error)),
        abs_error = suppressWarnings(as.numeric(abs_error)),
        sq_error = suppressWarnings(as.numeric(sq_error)),
        coverage_hit = as.logical(interval_hit_p10_p90),
        brier = suppressWarnings(as.numeric(brier_over)),
        logloss = suppressWarnings(as.numeric(logloss_over)),
        match_reason = as.character(match_reason)
      ),
    team_resolved %>%
      transmute(
        projection_domain = "team_score",
        slate_date, game_id, game_key, matchup,
        team_abbrev, opponent_abbrev,
        player_name = NA_character_,
        stat_type = "team_points",
        line = NA_real_,
        model_mean = suppressWarnings(as.numeric(predicted_points_mean)),
        model_sd = suppressWarnings(as.numeric(predicted_points_sd)),
        model_p10 = suppressWarnings(as.numeric(predicted_points_p10)),
        model_p90 = suppressWarnings(as.numeric(predicted_points_p90)),
        model_prob_over = NA_real_,
        market_prob_over = NA_real_,
        market_odds_over = NA_real_,
        market_odds_under = NA_real_,
        actual_value = suppressWarnings(as.numeric(actual_points_resolved)),
        actual_over = NA_real_,
        prediction_error = suppressWarnings(as.numeric(prediction_error)),
        abs_error = suppressWarnings(as.numeric(abs_error)),
        sq_error = suppressWarnings(as.numeric(sq_error)),
        coverage_hit = ifelse(!is.na(actual_points_resolved) & !is.na(predicted_points_p10) & !is.na(predicted_points_p90),
                              actual_points_resolved >= predicted_points_p10 & actual_points_resolved <= predicted_points_p90,
                              NA),
        brier = NA_real_,
        logloss = NA_real_,
        match_reason = as.character(match_reason)
      )
  ) %>%
    arrange(projection_domain, game_key, team_abbrev, player_name, stat_type)

  if (isTRUE(get0("CLV_TRACKING_ENABLED") %||% FALSE) &&
      exists("clv_write_log", mode = "function") &&
      nrow(as_tibble(player_resolved %||% tibble())) > 0L) {
    pr_clv <- as_tibble(player_resolved %||% tibble())
    if (!"player_id" %in% names(pr_clv)) pr_clv$player_id <- NA_character_
    over_recs <- pr_clv %>%
      transmute(
        event_id = as.character(game_id),
        game_id = as.character(game_id),
        player_id = as.character(player_id %||% NA_character_),
        player_name = as.character(player_name),
        stat_type = as.character(stat_type),
        side = "over",
        line = suppressWarnings(as.numeric(line)),
        bookmaker = as.character(bookmaker),
        model_prob = suppressWarnings(as.numeric(model_prob_over_final)),
        odds = suppressWarnings(as.numeric(market_odds_over)),
        realized_outcome = suppressWarnings(as.numeric(actual_over)),
        track = "postgame_accuracy"
      )
    under_recs <- pr_clv %>%
      transmute(
        event_id = as.character(game_id),
        game_id = as.character(game_id),
        player_id = as.character(player_id %||% NA_character_),
        player_name = as.character(player_name),
        stat_type = as.character(stat_type),
        side = "under",
        line = suppressWarnings(as.numeric(line)),
        bookmaker = as.character(bookmaker),
        model_prob = 1 - suppressWarnings(as.numeric(model_prob_over_final)),
        odds = suppressWarnings(as.numeric(market_odds_under)),
        realized_outcome = 1 - suppressWarnings(as.numeric(actual_over)),
        track = "postgame_accuracy"
      )
    tryCatch(
      clv_write_log(bind_rows(over_recs, under_recs),
                    cycle_id = sprintf("postgame_%s", as.character(as.Date(run_date))),
                    now_utc = postgame_now_utc()),
      error = function(e) NULL
    )
  }

  context <- c(
    sprintf("generated_utc=%s", postgame_now_utc()),
    sprintf("run_date=%s", as.character(as.Date(run_date))),
    "status=resolved",
    sprintf("message=%s", final_state$message),
    sprintf("games=%d", final_state$n_games),
    sprintf("games_final=%d", final_state$n_final),
    sprintf("player_projection_rows=%d", nrow(player_proj)),
    sprintf("player_resolved_rows=%d", sum(!is.na(player_resolved$actual_value_resolved), na.rm = TRUE)),
    sprintf("team_projection_rows=%d", nrow(team_proj)),
    sprintf("team_resolved_rows=%d", sum(!is.na(team_resolved$actual_points_resolved), na.rm = TRUE)),
    sprintf("low_accuracy=%s", as.character(isTRUE(low_accuracy)))
  )

  list(
    status = "resolved",
    message = final_state$message,
    run_date = as.character(as.Date(run_date)),
    final_state = final_state,
    summary = summary,
    team_summary = team_summary,
    player_summary = player_summary,
    worst_misses = worst_misses,
    diagnostics = diagnostics,
    model_comparison = model_comparison,
    model_paired = model_paired,
    roi_by_decile = roi_by_decile,
    precision_at_k = precision_at_k,
    low_accuracy = isTRUE(low_accuracy),
    accuracy_rows = accuracy_rows,
    context_lines = context
  )
}

postgame_pending_payload <- function(run_date, final_state) {
  summary <- tibble(
    scope = "meta",
    rows = final_state$n_games,
    resolved_rows = final_state$n_final,
    mae = NA_real_, rmse = NA_real_, coverage_p10_p90 = NA_real_,
    brier_over = NA_real_, logloss_over = NA_real_,
    ece = NA_real_, mce = NA_real_, directional_accuracy = NA_real_,
    cal_slope = NA_real_, cal_intercept = NA_real_,
    sharp_reliability = NA_real_, sharp_resolution = NA_real_,
    low_accuracy_flag = FALSE
  )
  context <- c(
    sprintf("generated_utc=%s", postgame_now_utc()),
    sprintf("run_date=%s", as.character(as.Date(run_date))),
    "status=pending",
    sprintf("message=%s", final_state$message),
    sprintf("games=%d", final_state$n_games),
    sprintf("games_final=%d", final_state$n_final)
  )
  list(
    status = "pending",
    message = final_state$message,
    run_date = as.character(as.Date(run_date)),
    final_state = final_state,
    summary = summary,
    team_summary = tibble(),
    player_summary = tibble(),
    worst_misses = tibble(),
    diagnostics = tibble(),
    model_comparison = tibble(),
    model_paired = tibble(),
    roi_by_decile = tibble(),
    precision_at_k = tibble(),
    low_accuracy = FALSE,
    accuracy_rows = tibble(),
    context_lines = context
  )
}

postgame_process_run <- function(results_payload,
                                 run_date = Sys.Date(),
                                 output_dir = "output",
                                 keep_history = NULL,
                                 history_retention = NULL,
                                 force_resolve = FALSE,
                                 preloaded_logs = NULL) {
  run_date <- as.Date(run_date)
  if (is.null(keep_history)) keep_history <- postgame_bool_env("KEEP_HISTORY", FALSE)
  if (is.null(history_retention)) history_retention <- postgame_int_env("HISTORY_RETENTION", 200L, min_value = 1L)

  projection_date <- as.Date(results_payload$schedule_date_used %||% results_payload$requested_date %||% run_date)
  if (is.na(projection_date)) projection_date <- run_date
  player_proj_current <- postgame_extract_player_projection_snapshot(results_payload, run_date = projection_date)
  team_proj_current <- postgame_extract_team_projection_snapshot(results_payload, run_date = projection_date)
  postgame_write_projection_snapshots(
    player_projection = player_proj_current,
    team_projection = team_proj_current,
    run_date = projection_date,
    output_dir = output_dir,
    keep_history = keep_history,
    history_retention = history_retention
  )

  player_proj <- player_proj_current
  team_proj <- team_proj_current
  using_cross_date_fallback <- !identical(as.Date(projection_date), as.Date(run_date))
  if (isTRUE(using_cross_date_fallback)) {
    snap <- postgame_load_projection_snapshots(run_date, output_dir = output_dir)
    snap_player <- as_tibble(snap$player %||% tibble())
    snap_team <- as_tibble(snap$team %||% tibble())
    if ("slate_date" %in% names(snap_player)) snap_player$slate_date <- as.Date(snap_player$slate_date)
    if ("slate_date" %in% names(snap_team)) snap_team$slate_date <- as.Date(snap_team$slate_date)

    has_same_day_snap <- nrow(snap_player) > 0 && nrow(snap_team) > 0 &&
      (!"slate_date" %in% names(snap_player) || any(as.Date(snap_player$slate_date) == run_date, na.rm = TRUE)) &&
      (!"slate_date" %in% names(snap_team) || any(as.Date(snap_team$slate_date) == run_date, na.rm = TRUE))

    if (isTRUE(has_same_day_snap)) {
      player_proj <- snap_player
      team_proj <- snap_team
    } else {
      snap_proj <- postgame_projection_from_snapshot(run_date)
      if (nrow(snap_proj$player) > 0 || nrow(snap_proj$team) > 0) {
        player_proj <- snap_proj$player
        team_proj <- snap_proj$team
      } else {
        player_proj <- postgame_empty_player_projection()
        team_proj <- postgame_empty_team_projection()
      }
    }
  }

  schedule_tbl <- if (isTRUE(using_cross_date_fallback)) tibble() else as_tibble(results_payload$schedule_all %||% results_payload$schedule %||% tibble())
  if (nrow(schedule_tbl) > 0) {
    same_day <- rep(FALSE, nrow(schedule_tbl))
    if ("game_date" %in% names(schedule_tbl)) {
      gd <- suppressWarnings(as.Date(schedule_tbl$game_date))
      same_day <- same_day | (!is.na(gd) & gd == run_date)
    }
    if ("commence_time_utc" %in% names(schedule_tbl)) {
      tz <- if (exists("TIMEZONE")) as.character(TIMEZONE %||% "America/Chicago") else "America/Chicago"
      ct <- suppressWarnings(as.POSIXct(schedule_tbl$commence_time_utc, tz = "UTC"))
      cd <- suppressWarnings(as.Date(format(ct, tz = tz), tz = tz))
      same_day <- same_day | (!is.na(cd) & cd == run_date)
    }
    if (any(same_day, na.rm = TRUE)) {
      schedule_tbl <- schedule_tbl[same_day %in% TRUE, , drop = FALSE]
    } else {
      schedule_tbl <- tibble()
    }
  }
  final_state <- postgame_check_finals(run_date, schedule_tbl = schedule_tbl)
  payload <- if (!isTRUE(final_state$all_final) && !isTRUE(force_resolve)) {
    postgame_pending_payload(run_date, final_state)
  } else if (nrow(player_proj) == 0 && nrow(team_proj) == 0) {
    out <- postgame_pending_payload(run_date, final_state)
    out$status <- "unavailable"
    out$message <- sprintf(
      "No projection snapshot available for %s; latest simulation snapshot and saved projections did not contain this slate.",
      as.character(run_date)
    )
    out$context_lines <- c(
      sprintf("generated_utc=%s", postgame_now_utc()),
      sprintf("run_date=%s", as.character(as.Date(run_date))),
      "status=unavailable",
      sprintf("message=%s", out$message),
      sprintf("games=%d", final_state$n_games),
      sprintf("games_final=%d", final_state$n_final)
    )
    out
  } else {
    actual_players <- postgame_load_player_actuals(run_date, preloaded_logs = preloaded_logs)
    actual_teams <- postgame_team_actuals_from_schedule(final_state$schedule, run_date, preloaded_logs = preloaded_logs)
    player_resolved <- postgame_resolve_player_accuracy(player_proj, actual_players, run_date)
    team_resolved <- postgame_resolve_team_accuracy(team_proj, actual_teams)
    postgame_build_outputs_from_resolved(
      run_date = run_date,
      final_state = final_state,
      player_proj = player_proj,
      team_proj = team_proj,
      player_resolved = player_resolved,
      team_resolved = team_resolved,
      thresholds = postgame_thresholds()
    )
  }

  postgame_write_accuracy_outputs(
    accuracy_rows = payload$accuracy_rows,
    summary_rows = payload$summary,
    context_lines = payload$context_lines,
    run_date = run_date,
    output_dir = output_dir,
    keep_history = keep_history,
    history_retention = history_retention
  )

  payload$accuracy_rows <- NULL
  payload$context_lines <- NULL
  payload
}

postgame_run_for_date <- function(run_date,
                                  output_dir = "output",
                                  keep_history = NULL,
                                  history_retention = NULL,
                                  force_resolve = FALSE) {
  run_date <- as.Date(run_date)
  if (is.na(run_date)) stop("postgame_run_for_date: run_date must be valid YYYY-MM-DD")
  if (is.null(keep_history)) keep_history <- postgame_bool_env("KEEP_HISTORY", FALSE)
  if (is.null(history_retention)) history_retention <- postgame_int_env("HISTORY_RETENTION", 200L, min_value = 1L)

  snap <- postgame_load_projection_snapshots(run_date, output_dir = output_dir)
  player_proj <- snap$player %||% tibble()
  team_proj <- snap$team %||% tibble()

  if (nrow(player_proj) == 0 || nrow(team_proj) == 0) {
    snap_proj <- postgame_projection_from_snapshot(run_date)
    if (nrow(snap_proj$player) > 0 || nrow(snap_proj$team) > 0) {
      player_proj <- snap_proj$player
      team_proj <- snap_proj$team
    }
  }

  if (nrow(player_proj) == 0 || nrow(team_proj) == 0) {
    latest_results <- file.path(output_dir, "full_results_latest.rds")
    if (file.exists(latest_results)) {
      payload <- tryCatch(readRDS(latest_results), error = function(e) NULL)
      payload <- payload %||% list()
      active_date <- as.Date(payload$schedule_date_used %||% payload$requested_date %||% NA)
      if (!is.na(active_date) && identical(active_date, run_date)) {
        return(postgame_process_run(
          results_payload = payload,
          run_date = run_date,
          output_dir = output_dir,
          keep_history = keep_history,
          history_retention = history_retention,
          force_resolve = force_resolve
        ))
      }
    }
  }

  final_state <- postgame_check_finals(run_date)
  payload <- if (!isTRUE(final_state$all_final) && !isTRUE(force_resolve)) {
    postgame_pending_payload(run_date, final_state)
  } else if (nrow(player_proj) == 0 && nrow(team_proj) == 0) {
    out <- postgame_pending_payload(run_date, final_state)
    out$status <- "unavailable"
    out$message <- sprintf(
      "No projection snapshot available for %s; run the simulation for this slate before resolving postgame accuracy.",
      as.character(run_date)
    )
    out$context_lines <- c(
      sprintf("generated_utc=%s", postgame_now_utc()),
      sprintf("run_date=%s", as.character(as.Date(run_date))),
      "status=unavailable",
      sprintf("message=%s", out$message),
      sprintf("games=%d", final_state$n_games),
      sprintf("games_final=%d", final_state$n_final)
    )
    out
  } else {
    actual_players <- postgame_load_player_actuals(run_date, preloaded_logs = preloaded_logs)
    actual_teams <- postgame_team_actuals_from_schedule(final_state$schedule, run_date, preloaded_logs = preloaded_logs)
    player_resolved <- postgame_resolve_player_accuracy(player_proj, actual_players, run_date)
    team_resolved <- postgame_resolve_team_accuracy(team_proj, actual_teams)
    postgame_build_outputs_from_resolved(
      run_date = run_date,
      final_state = final_state,
      player_proj = player_proj,
      team_proj = team_proj,
      player_resolved = player_resolved,
      team_resolved = team_resolved,
      thresholds = postgame_thresholds()
    )
  }

  postgame_write_accuracy_outputs(
    accuracy_rows = payload$accuracy_rows,
    summary_rows = payload$summary,
    context_lines = payload$context_lines,
    run_date = run_date,
    output_dir = output_dir,
    keep_history = keep_history,
    history_retention = history_retention
  )

  payload$accuracy_rows <- NULL
  payload$context_lines <- NULL
  payload
}
