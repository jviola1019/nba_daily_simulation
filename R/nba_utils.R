## -----------------------------------------------------------------------------
## NBA Utility Functions
##
## Canonical implementations of shared utility functions for the NBA Monte
## Carlo simulation project.  All helper functions should be defined here
## and sourced by other modules rather than being duplicated.  Many of
## these functions are adapted from the NFL project’s `R/utils.R` file,
## with modifications and documentation tailored to basketball.

### NBA Team Name/Abbreviation Mapping

## Canonical full-name → abbreviation map for all 30 NBA teams.
## Used to reconcile The Odds API (full names) with hoopR (abbreviations).
.nba_team_abbrev <- c(
  "Atlanta Hawks"           = "ATL",
  "Boston Celtics"          = "BOS",
  "Brooklyn Nets"           = "BKN",
  "Charlotte Hornets"       = "CHA",
  "Chicago Bulls"           = "CHI",
  "Cleveland Cavaliers"     = "CLE",
  "Dallas Mavericks"        = "DAL",
  "Denver Nuggets"          = "DEN",
  "Detroit Pistons"         = "DET",
  "Golden State Warriors"   = "GSW",
  "Houston Rockets"         = "HOU",
  "Indiana Pacers"          = "IND",
  "Los Angeles Clippers"    = "LAC",
  "Los Angeles Lakers"      = "LAL",
  "Memphis Grizzlies"       = "MEM",
  "Miami Heat"              = "MIA",
  "Milwaukee Bucks"         = "MIL",
  "Minnesota Timberwolves"  = "MIN",
  "New Orleans Pelicans"    = "NOP",
  "New York Knicks"         = "NYK",
  "Oklahoma City Thunder"   = "OKC",
  "Orlando Magic"           = "ORL",
  "Philadelphia 76ers"      = "PHI",
  "Phoenix Suns"            = "PHX",
  "Portland Trail Blazers"  = "POR",
  "Sacramento Kings"        = "SAC",
  "San Antonio Spurs"       = "SAS",
  "Toronto Raptors"         = "TOR",
  "Utah Jazz"               = "UTA",
  "Washington Wizards"      = "WAS"
)

## Common short-name aliases seen in ESPN and sportsbook feeds.
.nba_team_abbrev_alias <- c(
  "LA Clippers"             = "LAC",
  "L.A. Clippers"           = "LAC",
  "LA Lakers"               = "LAL",
  "L.A. Lakers"             = "LAL",
  "N.Y. Knicks"             = "NYK",
  "S.A. Spurs"              = "SAS",
  "OKC Thunder"             = "OKC",
  ## Legacy / alternate abbreviations seen in historical logs and some feeds.
  "GS"                      = "GSW",
  "NO"                      = "NOP",
  "NOR"                     = "NOP",
  "SA"                      = "SAS",
  "PHO"                     = "PHX",
  "BRK"                     = "BKN",
  "WSH"                     = "WAS",
  "UTA"                     = "UTA",
  "UTAH"                    = "UTA",
  "UTH"                     = "UTA"
)

## Convert full team name to standard 3-letter abbreviation.
## Returns the input unchanged if already an abbreviation or not found.
## Pre-computed lookup tables for vectorized team abbreviation resolution.
.nba_abbrev_set <- unname(.nba_team_abbrev)
.nba_alias_lookup <- setNames(
  unname(.nba_team_abbrev_alias),
  tolower(names(.nba_team_abbrev_alias))
)
.nba_fullname_lookup <- setNames(
  unname(.nba_team_abbrev),
  tolower(names(.nba_team_abbrev))
)

nba_team_to_abbrev <- function(team) {
  t <- trimws(as.character(team))
  out <- rep(NA_character_, length(t))
  valid <- !is.na(t) & nzchar(t)
  if (!any(valid)) return(out)

  tv <- t[valid]
  res <- tv  # default: return as-is

  ## 1) Already a standard abbreviation (most common path in registry)
  upper <- toupper(tv)
  is_abbrev <- nchar(tv) <= 3 & upper %in% .nba_abbrev_set
  res[is_abbrev] <- upper[is_abbrev]

  ## 2) Alias lookup (case-insensitive)
  need <- !is_abbrev
  if (any(need)) {
    alias_hit <- .nba_alias_lookup[tolower(tv[need])]
    found <- !is.na(alias_hit)
    idx_need <- which(need)
    res[idx_need[found]] <- unname(alias_hit[found])
    need[idx_need[found]] <- FALSE
  }

  ## 3) Full name lookup (case-insensitive)
  if (any(need)) {
    name_hit <- .nba_fullname_lookup[tolower(tv[need])]
    found <- !is.na(name_hit)
    idx_need <- which(need)
    res[idx_need[found]] <- unname(name_hit[found])
  }

  out[valid] <- res
  out
}

### Probability handling

## Small epsilon used to clamp probabilities away from 0 and 1 to avoid
## numerical issues (e.g. log(0)).
PROB_EPSILON <- 1e-9

## Clamp probability values to the closed interval [eps, 1 - eps].
##
## @param p  Numeric vector of probability values.
## @param eps Optional epsilon for numerical stability.
## @return Numeric vector with values truncated into [eps, 1 - eps].
clamp_probability <- function(p, eps = PROB_EPSILON) {
  p <- suppressWarnings(as.numeric(p))
  pmin(pmax(p, eps), 1 - eps)
}

### Odds conversion functions

## Convert American odds to implied probability (de‑vigged).  Positive odds
## represent underdogs (return >1) and negative odds represent favourites.
## @param odds Numeric vector of American odds (e.g. -110, +150).
## @return Implied probability without vig.
american_to_probability <- function(odds) {
  odds <- suppressWarnings(as.numeric(odds))
  dplyr::case_when(
    is.na(odds) ~ NA_real_,
    !is.finite(odds) ~ NA_real_,
    odds == 0 ~ NA_real_,
    odds < 0 ~ (-odds) / ((-odds) + 100),
    TRUE ~ 100 / (odds + 100)
  )
}

## Convert mixed-format odds into implied probability.
## Supported inputs:
## - American odds: <= -100 or >= +100
## - Decimal odds: >= 1.01 and <= 20 (returns 1 / decimal)
## - Probability decimals: (0, 1)
## - Percentage-like values: (20, 100) interpreted as p/100
##
## Ambiguous values in (1, 20] are treated as decimal odds by default.
## Values in (0, 1) are treated as already-probabilities.
##
## @param odds Numeric vector of mixed-format odds/probability values.
## @return Numeric implied probabilities in [0,1], NA when unparseable.
odds_to_implied_probability <- function(odds) {
  x <- suppressWarnings(as.numeric(odds))
  out <- rep(NA_real_, length(x))
  ok <- !is.na(x) & is.finite(x)

  # Already a probability.
  mask_prob <- ok & x > 0 & x < 1
  out[mask_prob] <- x[mask_prob]

  # Decimal odds (common range).
  mask_decimal <- ok & is.na(out) & x >= 1.01 & x <= 20
  out[mask_decimal] <- 1 / x[mask_decimal]

  # Percentage-like values (defensive path for provider quirks).
  mask_percent <- ok & is.na(out) & x > 20 & x < 100
  out[mask_percent] <- x[mask_percent] / 100

  # American odds.
  mask_american <- ok & is.na(out) & (x <= -100 | x >= 100)
  out[mask_american] <- american_to_probability(x[mask_american])

  out[!is.na(out) & (out < 0 | out > 1)] <- NA_real_
  out
}

## Convert American odds to decimal odds (1 + return on wager).
## @param odds Numeric vector of American odds.
## @return Numeric vector of decimal odds.
american_to_decimal <- function(odds) {
  odds <- suppressWarnings(as.numeric(odds))
  dec <- rep(NA_real_, length(odds))
  valid <- is.finite(odds) & odds != 0
  neg_mask <- valid & odds < 0
  pos_mask <- valid & odds > 0
  dec[neg_mask] <- 1 + 100 / abs(odds[neg_mask])
  dec[pos_mask] <- 1 + odds[pos_mask] / 100
  dec
}

## Convert decimal odds back to American odds.  Values below 1 yield NA.
## @param dec Numeric vector of decimal odds.
## @return Numeric vector of American odds.
decimal_to_american <- function(dec) {
  dec <- suppressWarnings(as.numeric(dec))
  dplyr::case_when(
    is.na(dec) | dec <= 1 ~ NA_real_,
    dec >= 2 ~ round((dec - 1) * 100),
    TRUE ~ round(-100 / (dec - 1))
  )
}

## Convert probability to American odds (vigged).  For a fair coin (p=0.5)
## this returns +100.  Probabilities of 0 or 1 are clamped to avoid
## infinite odds.
## @param prob Numeric vector of probabilities.
## @return Numeric vector of American odds.
probability_to_american <- function(prob) {
  prob <- clamp_probability(prob)
  dplyr::case_when(
    is.na(prob) ~ NA_real_,
    prob == 0.5 ~ 100,
    prob > 0.5 ~ -round(100 * prob / (1 - prob)),
    TRUE ~ round(100 * (1 - prob) / prob)
  )
}

## Apply vig (juice) to a true probability in order to approximate realistic
## market odds.  A vig percentage of 0.10 (10 %) implies that the total
## implied probability sums to 110 %.  The vig is split between both sides.
##
## @param prob Numeric vector of true probabilities.
## @param vig_pct Decimal vig percentage (0.10 for 10 %).
## @return Numeric vector of American odds with vig applied.
apply_model_vig <- function(prob, vig_pct = 0.10) {
  prob <- clamp_probability(prob)
  # Vig inflates both sides proportionally
  vig_factor <- 1 + vig_pct
  vigged_prob <- pmin(prob * vig_factor, 0.99)
  probability_to_american(vigged_prob)
}

## Remove vig from a pair of American odds to recover true probabilities.
## Rescales the implied probabilities to sum to 1.
## @param over_odds  American odds for the over/side A.
## @param under_odds American odds for the under/side B.
## @return Named list with de-vigged probabilities (over, under).
devig_american_odds <- function(over_odds, under_odds) {
  over_implied  <- american_to_probability(over_odds)
  under_implied <- american_to_probability(under_odds)
  total_implied <- over_implied + under_implied
  if (is.na(total_implied) || total_implied <= 0) {
    return(list(over = NA_real_, under = NA_real_))
  }
  list(over = over_implied / total_implied, under = under_implied / total_implied)
}

### Join key metadata

## Canonical names and their common aliases for joining NBA data frames.  Use
## these lists to standardise joins across modules.
JOIN_KEY_ALIASES <- list(
  game_id   = c("game_id", "gameid", "gameId", "gid"),
  season    = c("season", "season_std", "Season", "season_year", "year"),
  date      = c("date", "game_date", "GameDate"),
  team      = c("team", "team_id", "Team", "franchise"),
  opponent  = c("opponent", "opponent_id", "opp", "opp_team"),
  player_id = c("player_id", "playerId", "PlayerId", "pid", "athlete_id")
)

## Derive the canonical join keys used for prediction tables.
PREDICTION_JOIN_KEYS <- names(JOIN_KEY_ALIASES)

### Miscellaneous helpers

## Safely coerce a vector to numeric, returning NA for non‑coercible
## elements.  This wrapper prevents warnings from cluttering logs.
coerce_numeric_safely <- function(x) {
  if (is.numeric(x)) return(x)
  suppressWarnings(as.numeric(x))
}

## Return the first non‑missing element in a vector, preserving the type of
## the vector where possible.  Used when collapsing duplicate rows.
## @param x Vector with potential NAs.
## @return The first non‑NA element or NA if all are missing.
first_non_missing_typed <- function(x) {
  idx <- which(!is.na(x) & !is.nan(x))
  if (length(idx)) x[[idx[[1L]]]] else x[[1L]]
}

### Slate date logic (game-completion-based rollover)

## Determine the active slate date using scoreboard completion status.
## Primary rule: do not roll to next slate until yesterday is Final.
## Fallback rule (if status unavailable): cutoff-hour behavior.
## @return Date (the active slate date)
get_active_slate_date_et <- function(now_time = Sys.time(),
                                     timezone = NULL,
                                     cutoff_hour = NULL,
                                     all_games_final_fn = NULL) {
  tz <- as.character(
    timezone %||%
      if (exists("TIMEZONE", inherits = TRUE) && nzchar(TIMEZONE %||% "")) TIMEZONE else "America/Chicago"
  )
  if (!nzchar(tz)) tz <- "America/Chicago"

  now_local <- as.POSIXct(now_time, tz = tz)
  today_local <- as.Date(now_local)
  yesterday_local <- today_local - 1

  cutoff <- suppressWarnings(as.integer(
    cutoff_hour %||%
      if (exists("DEFAULT_RUN_DATE_CUTOFF_HOUR", inherits = TRUE)) DEFAULT_RUN_DATE_CUTOFF_HOUR else 6L
  ))
  if (is.na(cutoff) || cutoff < 0L || cutoff > 23L) cutoff <- 6L

  status_fn <- all_games_final_fn
  if (is.null(status_fn) && exists("espn_all_games_final", mode = "function")) {
    status_fn <- espn_all_games_final
  }

  if (is.function(status_fn)) {
    y_done <- tryCatch(status_fn(yesterday_local), error = function(e) NA)
    if (isFALSE(y_done)) return(yesterday_local)
    if (isTRUE(y_done)) return(today_local)
  }

  hour_local <- as.integer(format(now_local, "%H"))
  if (!is.na(hour_local) && hour_local < cutoff) return(yesterday_local)
  today_local
}

### Upcoming games helper

## List upcoming NBA games with start times in ET.
## Uses Odds API events if available.
## @param days_ahead Integer, how many days ahead to look (default 2)
## @return tibble with date, home, away, start_et columns
get_next_games_et <- function(days_ahead = 2L) {
  tz <- if (exists("TIMEZONE", inherits = TRUE) &&
            nzchar(TIMEZONE %||% "")) TIMEZONE else "America/Chicago"
  api_key <- if (exists("ODDS_API_KEY", inherits = TRUE)) {
    ODDS_API_KEY
  } else {
    ""
  }
  today <- Sys.Date()

  ## Try ESPN first (free, no API quota)
  if (exists("espn_nba_scoreboard", mode = "function")) {
    all_events <- list()
    for (d in 0:days_ahead) {
      target <- today + d
      sb <- tryCatch(
        espn_nba_scoreboard(target),
        error = function(e) NULL
      )
      if (!is.null(sb) && nrow(sb) > 0) {
        all_events[[length(all_events) + 1]] <- sb %>%
          dplyr::mutate(date = target)
      }
    }
    if (length(all_events) > 0) {
      return(dplyr::bind_rows(all_events) %>%
        dplyr::transmute(
          date = date,
          home = home,
          away = away,
          status = status,
          start_et = detail
        ) %>%
        dplyr::arrange(date))
    }
  }

  ## Fallback: Odds API events
  if (nzchar(api_key) &&
      exists("theodds_list_events", mode = "function")) {
    all_events <- list()
    for (d in 0:days_ahead) {
      target <- today + d
      evts <- tryCatch(
        theodds_list_events(target, api_key),
        error = function(e) NULL
      )
      if (!is.null(evts) && nrow(evts) > 0) {
        all_events[[length(all_events) + 1]] <- evts %>%
          dplyr::mutate(target_date = target)
      }
    }
    if (length(all_events) > 0) {
      return(dplyr::bind_rows(all_events) %>%
        dplyr::transmute(
          date = target_date,
          home = home_team,
          away = away_team,
          status = NA_character_,
          start_et = format(
            as.POSIXct(commence_time, tz = "UTC"),
            "%I:%M %p", tz = tz
          )
        ) %>%
        dplyr::arrange(date, start_et))
    }
  }

  tibble::tibble(
    date = as.Date(character()),
    home = character(),
    away = character(),
    status = character(),
    start_et = character()
  )
}
