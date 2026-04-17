## =============================================================================
## R/playoffs.R — NBA Playoff & Play-In Awareness (Sprint 13 + Scope 2)
## =============================================================================
## Helpers for season-type detection, rotation clamping, and series context.
## All functions are defensive: unknown/unparseable inputs yield FALSE/NA
## rather than raising, so they are safe to call from regular-season paths.
##
## Key contract:
##   * is_playoffs(date)               — legacy: TRUE for season_type 3 or 5
##   * is_playoff_rotation_tight(date) — TRUE for season_type in {3, 5}
##   * is_playoff_series(date)         — TRUE for season_type == 3 only
##   * get_playoff_series_context(date, team_abbrev)
##                                     — named list with series fields or NA
##   * get_series_rest_diff(home_abbrev, away_abbrev, date)
##                                     — numeric (home_rest - away_rest)
##   * apply_playoff_rotation_clamp(player_rates, date)
##                                     — redistribute bench minutes to top-N
##
## ESPN scoreboard is the authoritative source via espn_list_scores(). When
## ESPN is unavailable we fall back to the static PLAYOFFS_START_DATE window.
## ESPN season_type codes: 2=regular, 3=playoffs, 5=play-in.
## =============================================================================

## Config defaults so this file works even if sourced stand-alone in a test.
.playoffs_start_default <- function() {
  if (exists("PLAYOFFS_START_DATE", envir = globalenv(), inherits = FALSE)) {
    as.Date(get("PLAYOFFS_START_DATE", envir = globalenv()))
  } else {
    as.Date("2026-04-18")
  }
}

.playin_start_default <- function() {
  if (exists("PLAYIN_START_DATE", envir = globalenv(), inherits = FALSE)) {
    as.Date(get("PLAYIN_START_DATE", envir = globalenv()))
  } else {
    as.Date("2026-04-15")
  }
}

.playoffs_auto_detect <- function() {
  if (exists("IS_PLAYOFFS_AUTO_DETECT", envir = globalenv(), inherits = FALSE)) {
    isTRUE(get("IS_PLAYOFFS_AUTO_DETECT", envir = globalenv()))
  } else {
    TRUE
  }
}

## Internal: get ESPN season_type(s) for a date.  Returns integer vector of
## unique season types found, or integer(0) if unavailable.
.espn_season_types <- function(date) {
  if (!exists("espn_list_scores", mode = "function")) return(integer(0))
  sb <- tryCatch(espn_list_scores(date), error = function(e) NULL)
  if (is.null(sb) || !is.data.frame(sb) || nrow(sb) == 0) return(integer(0))
  if (!"season_type" %in% names(sb)) {
    if ("is_playoffs_espn" %in% names(sb)) {
      any_pl <- any(isTRUE(as.logical(sb$is_playoffs_espn)), na.rm = TRUE)
      return(if (any_pl) 3L else 2L)
    }
    return(integer(0))
  }
  unique(suppressWarnings(as.integer(sb$season_type)))
}

#' Should the tight playoff rotation clamp engage?
#'
#' Returns TRUE when the slate contains any game with season_type in {3, 5}
#' (true playoffs or play-in). Play-in games are single-elimination: star
#' minutes spike to 38-42 and bench depth collapses to ~8, mirroring
#' playoff Game 1. Static fallback: date >= PLAYIN_START_DATE.
is_playoff_rotation_tight <- function(date = Sys.Date()) {
  date <- tryCatch(as.Date(date), error = function(e) NA)
  if (length(date) != 1L || is.na(date)) return(FALSE)
  if (!.playoffs_auto_detect()) return(FALSE)

  st <- .espn_season_types(date)
  if (length(st) > 0) return(any(st %in% c(3L, 5L)))

  playin <- .playin_start_default()
  if (!is.na(playin) && date >= playin) return(TRUE)
  start <- .playoffs_start_default()
  if (!is.na(start) && date >= start) return(TRUE)
  FALSE
}

#' Is the date in a true playoff series (best-of-7)?
#'
#' Returns TRUE only for season_type == 3 (not play-in). Series context
#' features (series_game_number, is_elimination_game, etc.) make no sense
#' for a single-elimination play-in game.
is_playoff_series <- function(date = Sys.Date()) {
  date <- tryCatch(as.Date(date), error = function(e) NA)
  if (length(date) != 1L || is.na(date)) return(FALSE)
  if (!.playoffs_auto_detect()) return(FALSE)

  st <- .espn_season_types(date)
  if (length(st) > 0) return(any(st == 3L))

  start <- .playoffs_start_default()
  if (is.na(start)) return(FALSE)
  isTRUE(date >= start)
}

#' Legacy: is the given date in the NBA playoffs or play-in window?
#' Kept for backward compatibility — callers should prefer the split helpers.
is_playoffs <- function(date = Sys.Date()) {
  is_playoff_rotation_tight(date)
}

#' Series context for a specific team on a given date.
#'
#' Returns a list with: series_game_number, team_wins, opp_wins,
#' is_elimination_game, is_closeout_opportunity. All NA when context is
#' unknown (regular season / ESPN miss / team not playing / play-in).
get_playoff_series_context <- function(date = Sys.Date(), team_abbrev = NULL) {
  empty <- list(
    series_game_number = NA_integer_,
    team_wins = NA_integer_,
    opp_wins = NA_integer_,
    is_elimination_game = NA,
    is_closeout_opportunity = NA
  )
  date <- tryCatch(as.Date(date), error = function(e) NA)
  if (is.na(date) || is.null(team_abbrev) || !nzchar(team_abbrev)) return(empty)
  if (!isTRUE(is_playoff_series(date))) return(empty)

  if (!exists("espn_list_scores", mode = "function")) return(empty)
  sb <- tryCatch(espn_list_scores(date), error = function(e) NULL)
  if (is.null(sb) || !is.data.frame(sb) || nrow(sb) == 0) return(empty)
  need_cols <- c("home_team_abbrev", "away_team_abbrev",
                 "series_game_number", "series_home_wins", "series_away_wins")
  if (!all(need_cols %in% names(sb))) return(empty)

  t <- toupper(team_abbrev)
  row_idx <- which(toupper(sb$home_team_abbrev) == t | toupper(sb$away_team_abbrev) == t)
  if (length(row_idx) == 0) return(empty)
  r <- sb[row_idx[1], , drop = FALSE]

  is_home <- identical(toupper(r$home_team_abbrev), t)
  team_wins <- if (is_home) r$series_home_wins else r$series_away_wins
  opp_wins  <- if (is_home) r$series_away_wins else r$series_home_wins
  team_wins <- suppressWarnings(as.integer(team_wins))
  opp_wins  <- suppressWarnings(as.integer(opp_wins))
  g_num     <- suppressWarnings(as.integer(r$series_game_number))

  elim <- if (!is.na(opp_wins))  opp_wins  >= 3L else NA
  close <- if (!is.na(team_wins)) team_wins >= 3L else NA

  list(
    series_game_number = g_num,
    team_wins = team_wins,
    opp_wins = opp_wins,
    is_elimination_game = elim,
    is_closeout_opportunity = close
  )
}

#' Playoff/play-in rotation clamp with proportional minute redistribution.
#'
#' Keeps top-N players per team, zeros bench, and redistributes removed
#' minutes proportionally to the retained top-N so the 240-minute team
#' invariant is preserved. Caps any single player at
#' PLAYOFF_MAX_SINGLE_PLAYER_MINUTES (default 44).
apply_playoff_rotation_clamp <- function(player_rates, date = Sys.Date()) {
  if (is.null(player_rates) || !is.data.frame(player_rates) || nrow(player_rates) == 0) {
    return(player_rates)
  }
  if (!isTRUE(is_playoff_rotation_tight(date))) return(player_rates)
  if (!("projected_minutes" %in% names(player_rates)) ||
      !("team" %in% names(player_rates))) return(player_rates)

  depth <- if (exists("PLAYOFF_ROTATION_DEPTH", envir = globalenv(), inherits = FALSE)) {
    as.integer(get("PLAYOFF_ROTATION_DEPTH", envir = globalenv()))
  } else 8L
  if (!is.finite(depth) || depth < 1L) depth <- 8L

  max_single <- if (exists("PLAYOFF_MAX_SINGLE_PLAYER_MINUTES", envir = globalenv(), inherits = FALSE)) {
    as.numeric(get("PLAYOFF_MAX_SINGLE_PLAYER_MINUTES", envir = globalenv()))
  } else 44
  if (!is.finite(max_single) || max_single < 20) max_single <- 44

  pr <- player_rates
  pr$.orig_row <- seq_len(nrow(pr))
  pr$projected_minutes <- suppressWarnings(as.numeric(pr$projected_minutes))

  .avg_min_vec <- if ("avg_min" %in% names(pr)) {
    suppressWarnings(as.numeric(pr$avg_min))
  } else rep(0, nrow(pr))
  .pid_vec <- if ("player_id" %in% names(pr)) {
    as.character(pr$player_id)
  } else as.character(seq_len(nrow(pr)))

  ord <- order(
    pr$team,
    -suppressWarnings(as.numeric(pr$projected_minutes)),
    -.avg_min_vec,
    .pid_vec
  )
  pr_sorted <- pr[ord, , drop = FALSE]
  pr_sorted$.team_rank <- ave(seq_len(nrow(pr_sorted)),
                              pr_sorted$team, FUN = seq_along)
  keep <- pr_sorted$.team_rank <= depth

  teams <- unique(pr_sorted$team)
  n_benched_total <- 0L

  for (tm in teams) {
    tm_mask <- pr_sorted$team == tm
    kept_mask <- tm_mask & keep
    bench_mask <- tm_mask & !keep

    kept_mins <- pr_sorted$projected_minutes[kept_mask]
    bench_mins <- pr_sorted$projected_minutes[bench_mask]

    kept_mins[!is.finite(kept_mins)] <- 0
    bench_mins[!is.finite(bench_mins)] <- 0

    removed <- sum(bench_mins)
    kept_total <- sum(kept_mins)

    if (removed > 0 && kept_total > 0) {
      shares <- kept_mins / kept_total
      pr_sorted$projected_minutes[kept_mask] <- kept_mins + removed * shares

      ## Cap at max_single with iterative overflow redistribution
      for (.iter in 1:5) {
        cur <- pr_sorted$projected_minutes[kept_mask]
        over <- pmax(cur - max_single, 0)
        overflow <- sum(over)
        if (overflow < 0.5) break
        pr_sorted$projected_minutes[kept_mask] <- pmin(cur, max_single)
        below_cap <- cur < max_single
        if (!any(below_cap)) break
        headroom <- max_single - pmin(cur[below_cap], max_single)
        hr_total <- sum(headroom)
        if (hr_total < 0.1) break
        add <- overflow * headroom / hr_total
        pr_sorted$projected_minutes[kept_mask][below_cap] <-
          pr_sorted$projected_minutes[kept_mask][below_cap] + add
      }
    }

    ## Zero bench
    zero_cols <- intersect(c("projected_minutes", "mu_pts", "mu_reb", "mu_ast",
                             "mu_pra", "availability"),
                           names(pr_sorted))
    for (cc in zero_cols) {
      pr_sorted[[cc]][bench_mask] <- 0
    }
    if ("injury_status" %in% names(pr_sorted)) {
      pr_sorted$injury_status[bench_mask] <- "Out"
    }

    n_benched_total <- n_benched_total + sum(bench_mask)

    ## Log per-team diagnostics
    post_total <- sum(pr_sorted$projected_minutes[kept_mask])
    if (exists("log_debug", mode = "function")) {
      log_debug("Rotation clamp [%s]: kept=%d, benched=%d, pre=%.0f, post=%.0f",
                tm, sum(kept_mask), sum(bench_mask), kept_total + removed, post_total)
    }
  }

  ## Restore original row order
  pr_sorted <- pr_sorted[order(pr_sorted$.orig_row), , drop = FALSE]
  pr_sorted$.orig_row <- NULL
  pr_sorted$.team_rank <- NULL

  if (n_benched_total > 0 && exists("log_info", mode = "function")) {
    log_info("Playoff rotation clamp: benched %d player(s) beyond top-%d per team, minutes redistributed",
             n_benched_total, depth)
  }
  pr_sorted
}

#' Rest differential between home and away teams at a playoff game date.
#'
#' Returns (home_rest - away_rest) in days. Pulls last-game dates from the
#' provided player_logs or team_logs frame if present in the global env;
#' else returns NA. Positive = home team more rested.
get_series_rest_diff <- function(home_abbrev, away_abbrev, date = Sys.Date(),
                                  team_logs = NULL) {
  date <- tryCatch(as.Date(date), error = function(e) NA)
  if (is.na(date)) return(NA_real_)
  if (is.null(home_abbrev) || is.null(away_abbrev)) return(NA_real_)

  if (is.null(team_logs) && exists("player_logs", envir = globalenv(),
                                   inherits = FALSE)) {
    pl <- get("player_logs", envir = globalenv())
    if (is.data.frame(pl) && all(c("team", "game_date") %in% names(pl))) {
      team_logs <- pl
    }
  }
  if (is.null(team_logs) || !is.data.frame(team_logs)) return(NA_real_)
  if (!all(c("team", "game_date") %in% names(team_logs))) return(NA_real_)

  .last_game <- function(abbrev) {
    hits <- team_logs$game_date[toupper(team_logs$team) == toupper(abbrev) &
                                !is.na(team_logs$game_date) &
                                team_logs$game_date < date]
    if (length(hits) == 0) return(NA)
    max(as.Date(hits), na.rm = TRUE)
  }
  home_last <- .last_game(home_abbrev)
  away_last <- .last_game(away_abbrev)
  if (is.na(home_last) || is.na(away_last)) return(NA_real_)
  as.numeric(difftime(date, home_last, units = "days")) -
    as.numeric(difftime(date, away_last, units = "days"))
}
