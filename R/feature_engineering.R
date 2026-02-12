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

  opp_stats %>%
    transmute(
      opponent,
      opp_pts_factor = pts_per_min / league_pts,
      opp_reb_factor = reb_per_min / league_reb,
      opp_ast_factor = ast_per_min / league_ast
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
      is_b2b = !is.na(prev_game) & as.numeric(game_date - prev_game) == 1
    ) %>%
    ungroup() %>%
    dplyr::select(team, game_date, is_b2b)

  team_dates
}

## =============================================================================
## APPLY SITUATIONAL ADJUSTMENTS
## =============================================================================

## Apply opponent, home court, and B2B adjustments to player rates.
## Modifies mu_pts, mu_reb, mu_ast in place.
apply_situational_adjustments <- function(player_rates,
                                          opp_adjustments = NULL,
                                          schedule_row = NULL,
                                          b2b_info = NULL) {

  if (is.null(player_rates) || nrow(player_rates) == 0) {
    return(player_rates)
  }

  home_mult <- if (exists("HOME_COURT_MULTIPLIER")) HOME_COURT_MULTIPLIER else 1.01
  b2b_mult  <- if (exists("B2B_RATE_MULTIPLIER")) B2B_RATE_MULTIPLIER else 0.97
  alt_mult  <- if (exists("ALTITUDE_VISITOR_PENALTY")) ALTITUDE_VISITOR_PENALTY else 0.98

  ## Apply opponent adjustments
  if (!is.null(opp_adjustments) && nrow(opp_adjustments) > 0 &&
      !is.null(schedule_row)) {
    home_team <- schedule_row$home_team
    away_team <- schedule_row$away_team

    ## Home team plays against away defense, and vice versa
    for (i in seq_len(nrow(player_rates))) {
      team <- player_rates$team[i]
      opp <- if (team == home_team) away_team else home_team

      opp_row <- opp_adjustments %>% filter(opponent == opp)
      if (nrow(opp_row) == 1) {
        player_rates$mu_pts[i] <- player_rates$mu_pts[i] * opp_row$opp_pts_factor
        player_rates$mu_reb[i] <- player_rates$mu_reb[i] * opp_row$opp_reb_factor
        player_rates$mu_ast[i] <- player_rates$mu_ast[i] * opp_row$opp_ast_factor
      }
    }
  }

  ## Apply home court advantage
  if (!is.null(schedule_row)) {
    home_team <- schedule_row$home_team
    is_home <- player_rates$team == home_team
    player_rates$mu_pts[is_home] <- player_rates$mu_pts[is_home] * home_mult
    player_rates$mu_reb[is_home] <- player_rates$mu_reb[is_home] * home_mult
    player_rates$mu_ast[is_home] <- player_rates$mu_ast[is_home] * home_mult

    ## Denver altitude penalty for visitors
    if (home_team == "DEN") {
      is_visitor <- !is_home
      player_rates$mu_pts[is_visitor] <- player_rates$mu_pts[is_visitor] * alt_mult
      player_rates$mu_reb[is_visitor] <- player_rates$mu_reb[is_visitor] * alt_mult
      player_rates$mu_ast[is_visitor] <- player_rates$mu_ast[is_visitor] * alt_mult
    }
  }

  ## Apply back-to-back penalty
  if (!is.null(b2b_info) && nrow(b2b_info) > 0 &&
      !is.null(schedule_row)) {
    game_date <- schedule_row$game_date
    for (i in seq_len(nrow(player_rates))) {
      team <- player_rates$team[i]
      b2b_row <- b2b_info %>%
        filter(team == !!team, game_date == !!game_date)
      if (nrow(b2b_row) == 1 && isTRUE(b2b_row$is_b2b)) {
        player_rates$mu_pts[i] <- player_rates$mu_pts[i] * b2b_mult
        player_rates$mu_reb[i] <- player_rates$mu_reb[i] * b2b_mult
        player_rates$mu_ast[i] <- player_rates$mu_ast[i] * b2b_mult
      }
    }
  }

  ## Ensure non-negative
  player_rates$mu_pts <- pmax(player_rates$mu_pts, 0)
  player_rates$mu_reb <- pmax(player_rates$mu_reb, 0)
  player_rates$mu_ast <- pmax(player_rates$mu_ast, 0)

  player_rates
}
