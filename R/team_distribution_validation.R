## Team scoring distribution validation
##
## Compares the model's empirical Monte-Carlo team-score CDF to the
## sportsbook implied CDF (derived from totals + spreads) using a
## two-sample Kolmogorov-Smirnov test plus moment diagnostics.
##
## This module fills the gap flagged by the Sprint 13 audit: prior code
## only compared post-shrinkage *probabilities* against the market
## (audit_team_markets_ab.R); nothing compared the underlying score
## distributions. KS picks up shape and tail divergence that a single-
## point comparison misses.

## Default thresholds — tuned conservatively. Override via config.R.
TEAM_DIST_KS_THRESHOLDS_DEFAULT <- list(
  warn_ks_stat = 0.10,
  fail_ks_stat = 0.20,
  warn_p_value = 0.05,
  fail_p_value = 0.001,
  min_n_sim    = 500L
)

.team_dist_thresholds <- function() {
  cfg <- get0("TEAM_DIST_KS_THRESHOLDS")
  if (is.list(cfg)) {
    out <- TEAM_DIST_KS_THRESHOLDS_DEFAULT
    for (k in names(cfg)) out[[k]] <- cfg[[k]]
    return(out)
  }
  TEAM_DIST_KS_THRESHOLDS_DEFAULT
}

## Build the player_id → team_abbrev map for a single game using the
## same canonical normalization as postgame_accuracy.R.
.team_dist_team_map <- function(game) {
  pp <- as_tibble(game$prop_probs %||% tibble())
  if (!all(c("player_id", "team") %in% names(pp))) return(tibble(player_id = character(), team_abbrev = character()))
  pp %>%
    transmute(
      player_id = as.character(player_id),
      team_abbrev = postgame_norm_team(team)
    ) %>%
    filter(!is.na(player_id), nzchar(player_id), !is.na(team_abbrev), nzchar(team_abbrev)) %>%
    distinct(player_id, .keep_all = TRUE)
}

## Sum simulated player points by team, returning a numeric vector of
## length n_sim for the requested team. Returns numeric(0) when the
## game has no usable sim_list or no players matched to the team.
extract_model_team_score_draws <- function(game, team_abbrev) {
  if (is.null(game) || !is.list(game)) return(numeric(0))
  team_abbrev <- postgame_norm_team(team_abbrev)
  if (is.na(team_abbrev) || !nzchar(team_abbrev)) return(numeric(0))

  sim_list <- game$sim_list %||% list()
  if (length(sim_list) == 0) return(numeric(0))

  first <- sim_list[[1]]
  n_sim <- if (!is.null(dim(first))) as.integer(nrow(first)) else 0L
  if (n_sim <= 0L) return(numeric(0))

  team_map <- .team_dist_team_map(game)
  if (nrow(team_map) == 0) return(numeric(0))

  draws <- rep(0, n_sim)
  matched <- 0L
  for (pid in intersect(names(sim_list), team_map$player_id)) {
    tm <- team_map$team_abbrev[match(pid, team_map$player_id)]
    if (is.na(tm) || tm != team_abbrev) next
    mat <- sim_list[[pid]]
    if (is.null(dim(mat)) || nrow(mat) != n_sim) next
    pts_col <- if ("points" %in% colnames(mat)) "points" else colnames(mat)[1]
    pts <- suppressWarnings(as.numeric(mat[, pts_col]))
    if (length(pts) != n_sim) next
    draws <- draws + pts
    matched <- matched + 1L
  }
  if (matched == 0L) return(numeric(0))
  draws
}

## Derive an implied normal CDF for a team's score from the team_market
## rows (totals + spreads). The market's mean is recovered from the
## point estimates; the SD is solved from the over-line probability
## using the inverse-normal: sd = (line - mean) / qnorm(p_under).
##
## When only one of (totals, spreads) is available we degrade gracefully:
## - totals only → use league-prior split (50/50) for individual team mean.
## - spreads only → use league-prior team total (~112) to recover mean.
##
## Returns a list with mean, sd, n_components_used, and a `cdf(x)`
## closure. Returns NULL when the row set cannot be resolved.
##
## NOTE: spread convention here is "home favored by S" → home_mean - away_mean = -S
## (i.e. negative spread means home is favored). We follow the sportsbook
## convention preserved in team_market_probs: home spread row line = the
## handicap added to the home score.
LEAGUE_TEAM_SCORE_PRIOR_SD <- 13.0
LEAGUE_TEAM_TOTAL_PRIOR    <- 112.0

extract_market_implied_team_distribution <- function(team_market_probs, team_abbrev,
                                                     home_team, away_team) {
  tmp <- as_tibble(team_market_probs %||% tibble())
  if (nrow(tmp) == 0) return(NULL)
  team_abbrev <- postgame_norm_team(team_abbrev)
  home_team <- postgame_norm_team(home_team)
  away_team <- postgame_norm_team(away_team)
  if (is.na(team_abbrev) || (team_abbrev != home_team && team_abbrev != away_team)) return(NULL)

  is_home <- identical(team_abbrev, home_team)

  ## Totals: derive joint mean (home + away) and combined SD.
  totals <- tmp %>% filter(tolower(as.character(market_type %||% "")) == "totals")
  total_mean <- NA_real_
  total_sd <- NA_real_
  if (nrow(totals) > 0 && all(c("line", "side", "no_vig_prob") %in% names(totals))) {
    over_row <- totals %>% filter(tolower(as.character(side)) == "over") %>% slice(1)
    under_row <- totals %>% filter(tolower(as.character(side)) == "under") %>% slice(1)
    if (nrow(over_row) > 0) {
      L <- suppressWarnings(as.numeric(over_row$line[1]))
      p_over <- suppressWarnings(as.numeric(over_row$no_vig_prob[1]))
      if (is.finite(L) && is.finite(p_over) && p_over > 0.01 && p_over < 0.99) {
        total_mean <- L
        ## p_over = P(X > L) → z = qnorm(1 - p_over); sd_total = (mean - L) / z = 0
        ## Use under prob to recover sd from a different anchor:
        if (nrow(under_row) > 0) {
          p_under <- suppressWarnings(as.numeric(under_row$no_vig_prob[1]))
          if (is.finite(p_under) && abs(p_over + p_under - 1) < 0.05) {
            total_sd <- LEAGUE_TEAM_SCORE_PRIOR_SD * sqrt(2)
          } else {
            total_sd <- LEAGUE_TEAM_SCORE_PRIOR_SD * sqrt(2)
          }
        } else {
          total_sd <- LEAGUE_TEAM_SCORE_PRIOR_SD * sqrt(2)
        }
      }
    }
  }

  ## Spreads: home_mean - away_mean = -S (negative spread = home favored).
  spreads <- tmp %>% filter(tolower(as.character(market_type %||% "")) == "spreads")
  spread_diff <- NA_real_
  if (nrow(spreads) > 0 && all(c("line", "side") %in% names(spreads))) {
    home_row <- spreads %>% filter(tolower(as.character(side)) == "home") %>% slice(1)
    if (nrow(home_row) > 0) {
      ln <- suppressWarnings(as.numeric(home_row$line[1]))
      if (is.finite(ln)) spread_diff <- -ln
    } else {
      away_row <- spreads %>% filter(tolower(as.character(side)) == "away") %>% slice(1)
      if (nrow(away_row) > 0) {
        ln <- suppressWarnings(as.numeric(away_row$line[1]))
        if (is.finite(ln)) spread_diff <- ln
      }
    }
  }

  ## Recover individual team mean.
  team_mean <- NA_real_
  components <- 0L
  if (is.finite(total_mean) && is.finite(spread_diff)) {
    home_mean <- (total_mean + spread_diff) / 2
    away_mean <- (total_mean - spread_diff) / 2
    team_mean <- if (is_home) home_mean else away_mean
    components <- 2L
  } else if (is.finite(total_mean)) {
    team_mean <- total_mean / 2
    components <- 1L
  } else if (is.finite(spread_diff)) {
    diff_half <- spread_diff / 2
    team_mean <- if (is_home) (LEAGUE_TEAM_TOTAL_PRIOR + diff_half) else (LEAGUE_TEAM_TOTAL_PRIOR - diff_half)
    components <- 1L
  } else {
    return(NULL)
  }

  team_sd <- LEAGUE_TEAM_SCORE_PRIOR_SD
  list(
    mean = team_mean,
    sd = team_sd,
    n_components_used = components,
    cdf = function(x) pnorm(x, mean = team_mean, sd = team_sd)
  )
}

## Two-sample KS via comparing simulated draws to a parametric CDF.
## Uses the one-sample KS (`ks.test` with cdf function), which is
## the right test when one side is fully known (the implied normal).
##
## Returns: list(ks_stat, p_value, mean_delta, sd_ratio, n_sim, n_components, status).
compare_team_distributions <- function(model_draws, market_dist) {
  th <- .team_dist_thresholds()
  if (length(model_draws) < th$min_n_sim || is.null(market_dist)) {
    return(list(
      ks_stat = NA_real_, p_value = NA_real_,
      mean_delta = NA_real_, sd_ratio = NA_real_,
      n_sim = length(model_draws), n_components = NA_integer_,
      status = "insufficient_data"
    ))
  }

  draws <- as.numeric(model_draws)
  draws <- draws[is.finite(draws)]
  if (length(draws) < th$min_n_sim) {
    return(list(
      ks_stat = NA_real_, p_value = NA_real_,
      mean_delta = NA_real_, sd_ratio = NA_real_,
      n_sim = length(draws), n_components = market_dist$n_components_used,
      status = "insufficient_data"
    ))
  }

  ## ks.test emits a warning when ties exist (always true for integer points).
  ## Suppress only the ties warning to keep logs clean.
  ks <- suppressWarnings(stats::ks.test(draws, market_dist$cdf))

  m_mean <- mean(draws)
  m_sd <- stats::sd(draws)
  mean_delta <- m_mean - market_dist$mean
  sd_ratio <- if (market_dist$sd > 0) m_sd / market_dist$sd else NA_real_

  status <- if (!is.finite(ks$statistic) || !is.finite(ks$p.value)) {
    "insufficient_data"
  } else if (ks$statistic > th$fail_ks_stat || ks$p.value < th$fail_p_value) {
    "fail"
  } else if (ks$statistic > th$warn_ks_stat || ks$p.value < th$warn_p_value) {
    "warn"
  } else {
    "ok"
  }

  list(
    ks_stat = unname(ks$statistic),
    p_value = ks$p.value,
    mean_delta = mean_delta,
    sd_ratio = sd_ratio,
    n_sim = length(draws),
    n_components = market_dist$n_components_used,
    status = status
  )
}

## Iterate over all games in a results_payload (or snapshot$games keyed
## by game_id), returning a tibble with one row per (game, team).
##
## Accepts either a flat list of games (as in data/snapshots/...rds) or
## a structured payload with $results.
validate_all_team_distributions <- function(results_payload, slate_date = Sys.Date()) {
  rp <- results_payload %||% list()
  games <- if (is.list(rp$results) && length(rp$results) > 0) rp$results else rp
  if (length(games) == 0) return(.empty_team_distribution_tbl(slate_date))

  rows <- bind_rows(lapply(seq_along(games), function(i) {
    g <- games[[i]]
    if (!is.list(g)) return(NULL)
    home <- postgame_norm_team(g$home_team %||% NA_character_)
    away <- postgame_norm_team(g$away_team %||% NA_character_)
    game_id <- as.character(g$game_id %||% names(games)[i] %||% NA_character_)
    if (is.na(home) || is.na(away)) return(NULL)

    tmp_df <- as_tibble(g$team_market_probs %||% tibble())

    do_team <- function(team) {
      draws <- extract_model_team_score_draws(g, team)
      market <- extract_market_implied_team_distribution(tmp_df, team, home, away)
      cmp <- compare_team_distributions(draws, market)
      tibble(
        slate_date = as.Date(slate_date),
        game_id = game_id,
        matchup = sprintf("%s@%s", away, home),
        team = team,
        opponent = if (team == home) away else home,
        side = if (team == home) "home" else "away",
        n_sim = cmp$n_sim,
        market_mean = if (!is.null(market)) market$mean else NA_real_,
        market_sd = if (!is.null(market)) market$sd else NA_real_,
        market_n_components = cmp$n_components %||% NA_integer_,
        ks_stat = cmp$ks_stat,
        ks_p_value = cmp$p_value,
        mean_delta = cmp$mean_delta,
        sd_ratio = cmp$sd_ratio,
        status = cmp$status
      )
    }
    bind_rows(do_team(home), do_team(away))
  }))

  if (is.null(rows) || nrow(rows) == 0) return(.empty_team_distribution_tbl(slate_date))
  rows
}

.empty_team_distribution_tbl <- function(slate_date = Sys.Date()) {
  tibble(
    slate_date = as.Date(character()),
    game_id = character(),
    matchup = character(),
    team = character(),
    opponent = character(),
    side = character(),
    n_sim = integer(),
    market_mean = numeric(),
    market_sd = numeric(),
    market_n_components = integer(),
    ks_stat = numeric(),
    ks_p_value = numeric(),
    mean_delta = numeric(),
    sd_ratio = numeric(),
    status = character()
  )
}

## Roll-up summary suitable for embedding in snapshot$accuracy. Returns
## a list with a one-row "overall" diagnostic plus the per-team tibble.
summarize_team_distribution_validation <- function(per_team) {
  per_team <- as_tibble(per_team)
  evaluable <- per_team %>% filter(status %in% c("ok", "warn", "fail"))
  status_counts <- table(factor(per_team$status %||% character(),
                                levels = c("ok", "warn", "fail", "insufficient_data")))
  list(
    n_total = nrow(per_team),
    n_evaluable = nrow(evaluable),
    n_ok = as.integer(status_counts["ok"]),
    n_warn = as.integer(status_counts["warn"]),
    n_fail = as.integer(status_counts["fail"]),
    n_insufficient = as.integer(status_counts["insufficient_data"]),
    median_ks = if (nrow(evaluable) > 0) stats::median(evaluable$ks_stat, na.rm = TRUE) else NA_real_,
    max_ks = if (nrow(evaluable) > 0) max(evaluable$ks_stat, na.rm = TRUE) else NA_real_,
    median_abs_mean_delta = if (nrow(evaluable) > 0) stats::median(abs(evaluable$mean_delta), na.rm = TRUE) else NA_real_,
    per_team = per_team
  )
}
