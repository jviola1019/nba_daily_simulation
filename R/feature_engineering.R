## =============================================================================
## NBA Feature Engineering Module
## =============================================================================
## Opponent-adjusted rates, home court advantage, back-to-back detection,
## and other situational adjustments.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

## Ensure logging functions exist
if (!exists("log_info", mode = "function")) {
  log_info  <- function(msg, ...) message(sprintf(paste0("[INFO] ", msg), ...))
  log_warn  <- function(msg, ...) warning(sprintf(paste0("[WARN] ", msg), ...))
  log_debug <- function(msg, ...) invisible(NULL)
}

## =============================================================================
## OPPONENT DEFENSIVE ADJUSTMENTS
## =============================================================================

## Compute opponent defensive factors relative to league average.
## Returns a data frame with team, opp_pts_factor, opp_reb_factor,
## opp_ast_factor. A factor > 1 means the team allows more than average
## (worse defense), < 1 means tougher defense.
compute_opponent_adjustments <- function(logs) {
  if (is.null(logs) || nrow(logs) == 0) {
    log_warn("No logs provided for opponent adjustments")
    return(tibble(
      opponent = character(),
      opp_pts_factor = numeric(),
      opp_reb_factor = numeric(),
      opp_ast_factor = numeric()
    ))
  }

  ## Compute points/rebounds/assists allowed per minute by each opponent
  opp_stats <- logs %>%
    filter(minutes > 0) %>%
    group_by(opponent) %>%
    summarise(
      n_games     = n_distinct(game_id),
      total_min   = sum(minutes, na.rm = TRUE),
      pts_allowed = sum(points, na.rm = TRUE),
      reb_allowed = sum(rebounds, na.rm = TRUE),
      ast_allowed = sum(assists, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    filter(n_games >= 5, total_min > 0) %>%
    mutate(
      pts_per_min = pts_allowed / total_min,
      reb_per_min = reb_allowed / total_min,
      ast_per_min = ast_allowed / total_min
    )

  if (nrow(opp_stats) == 0) {
    log_warn("Insufficient data for opponent adjustments")
    return(tibble(
      opponent = character(),
      opp_pts_factor = numeric(),
      opp_reb_factor = numeric(),
      opp_ast_factor = numeric()
    ))
  }

  ## League averages
  league_pts <- mean(opp_stats$pts_per_min, na.rm = TRUE)
  league_reb <- mean(opp_stats$reb_per_min, na.rm = TRUE)
  league_ast <- mean(opp_stats$ast_per_min, na.rm = TRUE)

  ## Guard against zero
  if (league_pts <= 0) league_pts <- 1
  if (league_reb <= 0) league_reb <- 1
  if (league_ast <= 0) league_ast <- 1

  ## Compute raw factors
  result <- opp_stats %>%
    transmute(
      opponent,
      n_games,
      opp_pts_factor = pts_per_min / league_pts,
      opp_reb_factor = reb_per_min / league_reb,
      opp_ast_factor = ast_per_min / league_ast
    )

  ## Sprint 19: Shrink small-sample opponent factors toward 1.0 (no adjustment)
  opp_shrink_n <- as.integer(get0("OPP_ADJ_SHRINKAGE_N") %||% 20L)
  if (opp_shrink_n > 0) {
    result <- result %>%
      mutate(
        .w = pmin(n_games / opp_shrink_n, 1.0),
        opp_pts_factor = .w * opp_pts_factor + (1 - .w) * 1.0,
        opp_reb_factor = .w * opp_reb_factor + (1 - .w) * 1.0,
        opp_ast_factor = .w * opp_ast_factor + (1 - .w) * 1.0
      ) %>%
      dplyr::select(-.w)
  }

  result %>% dplyr::select(opponent, opp_pts_factor, opp_reb_factor, opp_ast_factor)
}

## =============================================================================
## POSITIONAL OPPONENT DEFENSE (Sprint 16)
## =============================================================================

## Classify a player into a position bucket based on per-minute stat ratios.
## guard: high assist rate relative to rebounds (playmakers)
## big: high rebound rate relative to assists (paint players)
## wing: balanced or in-between
detect_player_position_bucket <- function(reb_per_min, ast_per_min) {
  ratio <- reb_per_min / pmax(ast_per_min, 0.01)
  ifelse(ratio > 2.5, "big", ifelse(ratio < 0.8, "guard", "wing"))
}

## Compute per-position opponent defensive factors.
## Returns a tibble with opponent, position_bucket, opp_pts_factor,
## opp_reb_factor, opp_ast_factor. Falls back to team-level for
## position-opponent combos with fewer than min_games.
compute_positional_opponent_adjustments <- function(logs, min_games = NULL) {
  min_games <- min_games %||%
    (if (exists("POSITIONAL_OPP_MIN_GAMES")) POSITIONAL_OPP_MIN_GAMES else 3L)
  min_games <- as.integer(min_games)
  if (!is.finite(min_games) || min_games < 1L) min_games <- 3L

  if (is.null(logs) || nrow(logs) == 0) {
    return(tibble(
      opponent = character(), position_bucket = character(),
      opp_pts_factor = numeric(), opp_reb_factor = numeric(),
      opp_ast_factor = numeric()
    ))
  }

  ## Classify each player-game into a position bucket
  player_pos <- logs %>%
    filter(minutes > 0) %>%
    group_by(player_id) %>%
    summarise(
      reb_per_min = sum(rebounds, na.rm = TRUE) / sum(minutes, na.rm = TRUE),
      ast_per_min = sum(assists, na.rm = TRUE) / sum(minutes, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    mutate(position_bucket = detect_player_position_bucket(reb_per_min, ast_per_min)) %>%
    dplyr::select(player_id, position_bucket)

  logs_pos <- logs %>%
    filter(minutes > 0) %>%
    left_join(player_pos, by = "player_id") %>%
    filter(!is.na(position_bucket))

  if (nrow(logs_pos) == 0) {
    return(tibble(
      opponent = character(), position_bucket = character(),
      opp_pts_factor = numeric(), opp_reb_factor = numeric(),
      opp_ast_factor = numeric()
    ))
  }

  ## Per-position opponent stats
  pos_opp <- logs_pos %>%
    group_by(opponent, position_bucket) %>%
    summarise(
      n_games = n_distinct(game_id),
      total_min = sum(minutes, na.rm = TRUE),
      pts_allowed = sum(points, na.rm = TRUE),
      reb_allowed = sum(rebounds, na.rm = TRUE),
      ast_allowed = sum(assists, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    filter(n_games >= min_games, total_min > 0) %>%
    mutate(
      pts_per_min = pts_allowed / total_min,
      reb_per_min = reb_allowed / total_min,
      ast_per_min = ast_allowed / total_min
    )

  if (nrow(pos_opp) == 0) {
    return(tibble(
      opponent = character(), position_bucket = character(),
      opp_pts_factor = numeric(), opp_reb_factor = numeric(),
      opp_ast_factor = numeric()
    ))
  }

  ## League averages per position bucket
  league_pos <- pos_opp %>%
    group_by(position_bucket) %>%
    summarise(
      league_pts = mean(pts_per_min, na.rm = TRUE),
      league_reb = mean(reb_per_min, na.rm = TRUE),
      league_ast = mean(ast_per_min, na.rm = TRUE),
      .groups = "drop"
    )

  pos_opp %>%
    left_join(league_pos, by = "position_bucket") %>%
    transmute(
      opponent,
      position_bucket,
      opp_pts_factor = ifelse(league_pts > 0, pts_per_min / league_pts, 1.0),
      opp_reb_factor = ifelse(league_reb > 0, reb_per_min / league_reb, 1.0),
      opp_ast_factor = ifelse(league_ast > 0, ast_per_min / league_ast, 1.0)
    )
}

## =============================================================================
## BACK-TO-BACK DETECTION
## =============================================================================

## Detect back-to-back games from the schedule. Returns a tibble with
## team, game_date, is_b2b.
detect_back_to_backs <- function(schedule) {
  if (is.null(schedule) || nrow(schedule) == 0) {
    return(tibble(team = character(), game_date = as.Date(character()),
                  is_b2b = logical()))
  }

  ## Combine home and away into one team-date list
  team_dates <- bind_rows(
    schedule %>% transmute(team = home_team, game_date),
    schedule %>% transmute(team = away_team, game_date)
  ) %>%
    distinct() %>%
    arrange(team, game_date) %>%
    group_by(team) %>%
    mutate(
      prev_game = lag(game_date),
      days_rest = as.numeric(game_date - prev_game),
      is_b2b = !is.na(prev_game) & days_rest == 1
    ) %>%
    ungroup() %>%
    dplyr::select(team, game_date, is_b2b, days_rest)

  team_dates
}

## =============================================================================
## APPLY SITUATIONAL ADJUSTMENTS
## =============================================================================

## Apply opponent, home court, and B2B adjustments to player rates.
## Modifies mu_pts, mu_reb, mu_ast in place.
## positional_opp_adjustments: optional output of compute_positional_opponent_adjustments()
apply_situational_adjustments <- function(player_rates,
                                          opp_adjustments = NULL,
                                          schedule_row = NULL,
                                          b2b_info = NULL,
                                          positional_opp_adjustments = NULL) {

  if (is.null(player_rates) || nrow(player_rates) == 0) {
    return(player_rates)
  }

  home_mult <- if (exists("HOME_COURT_MULTIPLIER")) HOME_COURT_MULTIPLIER else 1.01
  b2b_mult  <- if (exists("B2B_RATE_MULTIPLIER")) B2B_RATE_MULTIPLIER else 0.97
  alt_mult  <- if (exists("ALTITUDE_VISITOR_PENALTY")) ALTITUDE_VISITOR_PENALTY else 0.98
  .use_positional <- isTRUE(exists("USE_POSITIONAL_OPPONENT_ADJ") && USE_POSITIONAL_OPPONENT_ADJ)

  ## Apply opponent adjustments
  if (!is.null(opp_adjustments) && nrow(opp_adjustments) > 0 &&
      !is.null(schedule_row)) {
    home_team <- schedule_row$home_team
    away_team <- schedule_row$away_team

    ## Home team plays against away defense, and vice versa
    for (i in seq_len(nrow(player_rates))) {
      team <- player_rates$team[i]
      opp <- if (team == home_team) away_team else home_team

      ## Try positional adjustment first (Sprint 16)
      used_positional <- FALSE
      if (.use_positional && !is.null(positional_opp_adjustments) &&
          nrow(positional_opp_adjustments) > 0 &&
          all(c("rate_reb", "rate_ast") %in% names(player_rates))) {
        pos_bucket <- detect_player_position_bucket(
          player_rates$rate_reb[i],
          player_rates$rate_ast[i]
        )
        pos_row <- positional_opp_adjustments %>%
          filter(opponent == opp, position_bucket == pos_bucket)
        if (nrow(pos_row) == 1) {
          player_rates$mu_pts[i] <- player_rates$mu_pts[i] * pos_row$opp_pts_factor
          player_rates$mu_reb[i] <- player_rates$mu_reb[i] * pos_row$opp_reb_factor
          player_rates$mu_ast[i] <- player_rates$mu_ast[i] * pos_row$opp_ast_factor
          used_positional <- TRUE
        }
      }

      ## Fall back to team-level adjustment
      if (!used_positional) {
        opp_row <- opp_adjustments %>% filter(opponent == opp)
        if (nrow(opp_row) == 1) {
          player_rates$mu_pts[i] <- player_rates$mu_pts[i] * opp_row$opp_pts_factor
          player_rates$mu_reb[i] <- player_rates$mu_reb[i] * opp_row$opp_reb_factor
          player_rates$mu_ast[i] <- player_rates$mu_ast[i] * opp_row$opp_ast_factor
        }
      }
    }
  }

  ## Apply home court advantage (rate-split or flat, Sprint 19)
  if (!is.null(schedule_row)) {
    home_team <- schedule_row$home_team
    .use_ha_split <- isTRUE(get0("USE_HOME_AWAY_RATE_SPLIT")) &&
      all(c("n_home", "n_away") %in% names(player_rates))
    ha_min <- as.integer(get0("HOME_AWAY_MIN_GAMES_PER_SPLIT") %||% 5L)
    ha_shrink <- as.numeric(get0("HOME_AWAY_SHRINK_TOWARD_OVERALL") %||% 0.50)

    for (i in seq_len(nrow(player_rates))) {
      is_home_player <- (player_rates$team[i] == home_team)
      used_split <- FALSE

      if (.use_ha_split) {
        suffix <- if (is_home_player) "home" else "away"
        n_col  <- paste0("n_", suffix)
        n_split <- player_rates[[n_col]][i]

        if (is.finite(n_split) && n_split >= ha_min) {
          for (stat in c("pts", "reb", "ast")) {
            split_col   <- paste0("rate_", stat, "_", suffix)
            overall_col <- paste0("rate_", stat)
            mu_col      <- paste0("mu_", stat)
            if (all(c(split_col, overall_col) %in% names(player_rates))) {
              split_rate   <- player_rates[[split_col]][i]
              overall_rate <- player_rates[[overall_col]][i]
              if (is.finite(split_rate) && is.finite(overall_rate) && overall_rate > 0) {
                blended <- (1 - ha_shrink) * split_rate + ha_shrink * overall_rate
                adj <- pmax(pmin(blended / overall_rate, 1.15), 0.85)  # safety clamp
                player_rates[[mu_col]][i] <- player_rates[[mu_col]][i] * adj
              }
            }
          }
          used_split <- TRUE
        }
      }

      ## Fallback to flat multiplier for home players without split data
      if (!used_split && is_home_player) {
        player_rates$mu_pts[i] <- player_rates$mu_pts[i] * home_mult
        player_rates$mu_reb[i] <- player_rates$mu_reb[i] * home_mult
        player_rates$mu_ast[i] <- player_rates$mu_ast[i] * home_mult
      }
    }

    ## Denver altitude penalty for visitors
    if (home_team == "DEN") {
      is_visitor <- player_rates$team != "DEN"
      player_rates$mu_pts[is_visitor] <- player_rates$mu_pts[is_visitor] * alt_mult
      player_rates$mu_reb[is_visitor] <- player_rates$mu_reb[is_visitor] * alt_mult
      player_rates$mu_ast[is_visitor] <- player_rates$mu_ast[is_visitor] * alt_mult
    }
  }

  ## Apply back-to-back penalty (stat-specific if available, Sprint 19)
  if (!is.null(b2b_info) && nrow(b2b_info) > 0 &&
      !is.null(schedule_row)) {
    game_date <- schedule_row$game_date
    b2b_by_stat <- if (exists("B2B_RATE_MULTIPLIER_BY_STAT") &&
                       is.list(B2B_RATE_MULTIPLIER_BY_STAT)) {
      B2B_RATE_MULTIPLIER_BY_STAT
    } else {
      list(points = b2b_mult, rebounds = b2b_mult, assists = b2b_mult)
    }
    rest_bonus_thresh <- as.integer(get0("REST_DAYS_BONUS_THRESHOLD") %||% 99L)
    rest_bonus_mult   <- as.numeric(get0("REST_DAYS_BONUS_MULTIPLIER") %||% 1.0)

    for (i in seq_len(nrow(player_rates))) {
      team <- player_rates$team[i]
      b2b_row <- b2b_info %>%
        filter(team == !!team, game_date == !!game_date)
      if (nrow(b2b_row) == 1) {
        if (isTRUE(b2b_row$is_b2b)) {
          ## Stat-specific B2B penalty
          player_rates$mu_pts[i] <- player_rates$mu_pts[i] * as.numeric(b2b_by_stat$points %||% b2b_mult)
          player_rates$mu_reb[i] <- player_rates$mu_reb[i] * as.numeric(b2b_by_stat$rebounds %||% b2b_mult)
          player_rates$mu_ast[i] <- player_rates$mu_ast[i] * as.numeric(b2b_by_stat$assists %||% b2b_mult)
        } else if (!is.na(b2b_row$days_rest) && b2b_row$days_rest >= rest_bonus_thresh &&
                   rest_bonus_mult > 1.0) {
          ## Extended rest bonus (3+ days rest)
          player_rates$mu_pts[i] <- player_rates$mu_pts[i] * rest_bonus_mult
          player_rates$mu_reb[i] <- player_rates$mu_reb[i] * rest_bonus_mult
          player_rates$mu_ast[i] <- player_rates$mu_ast[i] * rest_bonus_mult
        }
      }
    }
  }

  ## Ensure non-negative
  player_rates$mu_pts <- pmax(player_rates$mu_pts, 0)
  player_rates$mu_reb <- pmax(player_rates$mu_reb, 0)
  player_rates$mu_ast <- pmax(player_rates$mu_ast, 0)

  player_rates
}
