## =============================================================================
## NBAsimulation.R
##
## PURPOSE:  Core prediction engine for NBA player prop simulations using
## negative binomial distributions and Gaussian copula correlation.
##
## VERSION: 1.0.0
## LAST UPDATED: 2026-02-10
##
## DEPENDENCIES:
##   dplyr, tidyr, purrr, tibble, lubridate, MASS, mvtnorm, Matrix
##   hoopR (optional - for historical NBA data), httr/jsonlite (for APIs)
##   R/nba_utils.R, R/logging.R, R/data_validation.R, R/prop_odds_api.R,
##   NBAmetrics.R
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(purrr)
  library(tibble)
  library(lubridate)
  library(MASS)
  library(mvtnorm)
})

## Source support modules
`%||%` <- function(x, y) if (!is.null(x)) x else y

local({
  base_dir <- dirname(sys.frame(1)$ofile %||% getwd())
  sources <- c(
    file.path(base_dir, "R", "nba_utils.R"),
    file.path(base_dir, "R", "logging.R"),
    file.path(base_dir, "R", "data_validation.R"),
    file.path(base_dir, "R", "prop_odds_api.R"),
    file.path(base_dir, "R", "feature_engineering.R"),
    file.path(base_dir, "R", "minutes_model.R"),
    file.path(base_dir, "NBAmetrics.R")
  )
  for (src in sources) {
    if (file.exists(src)) {
      tryCatch(source(src), error = function(e) {
        message(sprintf("Note: Could not source %s: %s", basename(src), conditionMessage(e)))
      })
    }
  }
})

## Ensure logging functions exist (fallback if logging.R not loaded)
if (!exists("log_info", mode = "function")) {
  log_info  <- function(msg, ...) message(sprintf(paste0("[INFO] ", msg), ...))
  log_warn  <- function(msg, ...) warning(sprintf(paste0("[WARN] ", msg), ...))
  log_error <- function(msg, ...) message(sprintf(paste0("[ERROR] ", msg), ...))
  log_debug <- function(msg, ...) invisible(NULL)
}

## =============================================================================
## NAME NORMALISATION (for player↔prop matching)
## =============================================================================

.normalize_name <- function(x) {
  x <- tolower(trimws(x))
  x <- gsub("[^a-z ]", "", x)   # strip non-alpha (handles Jr., III, accents)
  x <- gsub("\\s+", " ", x)     # collapse whitespace
  x
}

## =============================================================================
## DATA LOADING
## =============================================================================

## Determine NBA season from a date (NBA seasons span two calendar years;
## e.g. the 2024-25 season is referenced as "2025" in hoopR).
nba_season_from_date <- function(date) {
  date <- as.Date(date)
  m <- month(date)
  y <- year(date)
  if (m >= 10) y + 1L else as.integer(y)
}

## Load historical player game logs via hoopR with RDS caching.
safe_load_player_logs <- function(start_date, end_date, force_refresh = FALSE) {
  start_date <- as.Date(start_date)
  end_date   <- as.Date(end_date)
  log_info("Loading player logs from %s to %s", start_date, end_date)

  ## Determine seasons to load
  start_season <- nba_season_from_date(start_date)
  end_season   <- nba_season_from_date(end_date)
  seasons      <- seq(start_season, end_season)

  cache_dir <- file.path("data", "cache")
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)

  all_logs <- list()
  for (s in seasons) {
    cache_file <- file.path(cache_dir, sprintf("player_box_%d.rds", s))
    if (!force_refresh && file.exists(cache_file) && check_data_freshness(cache_file, FRESHNESS_LOGS_HOURS)) {
      log_debug("Loading season %d from cache", s)
      all_logs[[as.character(s)]] <- readRDS(cache_file)
    } else {
      log_info("Fetching season %d from hoopR", s)
      raw <- tryCatch({
        if (!requireNamespace("hoopR", quietly = TRUE)) {
          stop("hoopR package not installed. Install with: remotes::install_github('sportsdataverse/hoopR')")
        }
        hoopR::load_nba_player_box(seasons = s)
      }, error = function(e) {
        log_warn("hoopR failed for season %d: %s", s, conditionMessage(e))
        ## Fallback: try loading from stale cache
        if (file.exists(cache_file)) {
          log_warn("Using stale cache for season %d", s)
          return(readRDS(cache_file))
        }
        return(NULL)
      })
      if (is.null(raw) || nrow(raw) == 0) {
        log_warn("No data for season %d", s)
        next
      }
      ## Standardize column names
      logs_clean <- raw %>%
        transmute(
          game_id      = as.character(game_id),
          game_date    = as.Date(game_date),
          season       = as.integer(season),
          player_id    = as.character(athlete_id),
          player_name  = athlete_display_name,
          team         = team_abbreviation,
          opponent     = opponent_abbreviation %||% NA_character_,
          is_home      = home_away == "home",
          starter      = as.logical(starter),
          minutes      = as.numeric(minutes),
          points       = as.numeric(points),
          rebounds     = as.numeric(rebounds),
          assists      = as.numeric(assists),
          steals       = as.numeric(steals),
          blocks       = as.numeric(blocks),
          turnovers    = as.numeric(turnovers),
          fg_made      = as.numeric(field_goals_made),
          fg_attempted = as.numeric(field_goals_attempted),
          ft_made      = as.numeric(free_throws_made),
          fg3_made     = as.numeric(three_point_field_goals_made)
        ) %>%
        filter(!is.na(minutes), minutes > 0)
      ## Save to cache
      tryCatch(saveRDS(logs_clean, cache_file), error = function(e) {
        log_warn("Could not write cache for season %d: %s", s, conditionMessage(e))
      })
      all_logs[[as.character(s)]] <- logs_clean
    }
  }

  if (length(all_logs) == 0) {
    log_warn("No player log data available — will use market-anchored fallback if props available")
    return(tibble(
      game_id = character(), game_date = as.Date(character()),
      season = integer(), player_id = character(),
      player_name = character(), team = character(),
      opponent = character(), is_home = logical(),
      starter = logical(), minutes = numeric(),
      points = numeric(), rebounds = numeric(),
      assists = numeric(), steals = numeric(),
      blocks = numeric(), turnovers = numeric(),
      fg_made = numeric(), fg_attempted = numeric(),
      ft_made = numeric(), fg3_made = numeric()
    ))
  }

  result <- bind_rows(all_logs) %>%
    filter(game_date >= start_date, game_date <= end_date) %>%
    arrange(game_date, game_id, player_id)

  log_info("Loaded %d player-game rows across %d seasons", nrow(result), length(all_logs))

  if (exists("validate_player_logs", mode = "function")) {
    validate_player_logs(result, strict = FALSE)
  }
  result
}

## Load injury reports from Sleeper API with caching.
safe_load_injuries <- function(date = Sys.Date(), force_refresh = FALSE) {
  date <- as.Date(date)
  log_info("Loading injury data for %s (mode: %s)", date, INJURY_MODE)

  if (INJURY_MODE == "off") {
    log_info("Injury mode is OFF; returning empty frame")
    return(tibble(player_id = character(), injury_status = character(),
                  availability = numeric()))
  }

  cache_dir <- file.path("data", "cache")
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("injuries_%s.rds", format(date, "%Y-%m-%d")))

  if (!force_refresh && file.exists(cache_file) &&
      check_data_freshness(cache_file, SLEEPER_CACHE_EXPIRY_HOURS)) {
    log_debug("Loading injuries from cache")
    return(readRDS(cache_file))
  }

  injuries <- tryCatch({
    if (!requireNamespace("jsonlite", quietly = TRUE)) {
      stop("jsonlite package required for Sleeper API")
    }
    log_info("Fetching Sleeper NBA injury data")
    raw_json <- jsonlite::fromJSON(SLEEPER_PLAYERS_URL, simplifyVector = FALSE)

    ## Parse player injury statuses
    injury_rows <- list()
    for (pid in names(raw_json)) {
      player <- raw_json[[pid]]
      if (!is.null(player$sport) && player$sport == "nba") {
        status <- player$injury_status %||% "Active"
        avail  <- INJURY_AVAILABILITY_MAP[[status]] %||% 1.0
        injury_rows[[length(injury_rows) + 1]] <- tibble(
          player_id    = as.character(pid),
          player_name  = paste(player$first_name %||% "", player$last_name %||% ""),
          team         = player$team %||% NA_character_,
          position     = player$position %||% NA_character_,
          injury_status = status,
          availability  = avail
        )
      }
    }
    bind_rows(injury_rows)
  }, error = function(e) {
    log_warn("Sleeper API failed: %s", conditionMessage(e))
    ## Fallback to stale cache
    if (file.exists(cache_file)) {
      log_warn("Using stale injury cache")
      return(readRDS(cache_file))
    }
    log_warn("No injury data available; returning empty frame")
    tibble(player_id = character(), injury_status = character(), availability = numeric())
  })

  ## Cache result
  tryCatch(saveRDS(injuries, cache_file), error = function(e) {
    log_warn("Could not cache injury data: %s", conditionMessage(e))
  })

  log_info("Loaded %d player injury records", nrow(injuries))
  injuries
}

## Load player prop lines from sportsbooks via web scraping.
## Attempts each source in MARKET_PRIORITY order.
safe_load_lines <- function(date = Sys.Date(), force_refresh = FALSE) {
  date <- as.Date(date)
  log_info("Loading prop lines for %s", date)

  cache_dir <- file.path("data", "cache")
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(date, "%Y-%m-%d")))

  if (!force_refresh && file.exists(cache_file) &&
      check_data_freshness(cache_file, FRESHNESS_PROPS_HOURS)) {
    log_debug("Loading prop lines from cache")
    return(readRDS(cache_file))
  }

  ## Try each sportsbook in priority order
  for (book in MARKET_PRIORITY) {
    log_info("Attempting to load lines from %s", book)
    lines <- tryCatch({
      ## Check if dedicated scraper module exists
      scraper_path <- file.path("R", "prop_odds_api.R")
      if (file.exists(scraper_path) && !exists("scrape_prop_lines", mode = "function")) {
        source(scraper_path)
      }
      if (exists("scrape_prop_lines", mode = "function")) {
        scrape_prop_lines(book = book, date = date)
      } else {
        log_debug("No scraper module found; prop_odds_api.R not yet implemented")
        NULL
      }
    }, error = function(e) {
      log_warn("Failed to load lines from %s: %s", book, conditionMessage(e))
      NULL
    })

    if (!is.null(lines) && nrow(lines) > 0) {
      lines$sportsbook <- book
      ## Filter by minimum probability
      lines <- lines %>%
        mutate(
          implied_over  = american_to_probability(over_odds),
          implied_under = american_to_probability(under_odds)
        ) %>%
        filter(implied_over >= MIN_MARKET_PROBABILITY | implied_under >= MIN_MARKET_PROBABILITY) %>%
        dplyr::select(-implied_over, -implied_under)
      log_info("Loaded %d prop lines from %s", nrow(lines), book)
      tryCatch(saveRDS(lines, cache_file), error = function(e) NULL)
      return(lines)
    }
  }

  log_warn("No prop lines available from any source")
  tibble(player_id = character(), player_name = character(), team = character(),
         stat = character(), line = numeric(), over_odds = numeric(),
         under_odds = numeric(), sportsbook = character())
}

## =============================================================================
## PLAYER RATE ESTIMATION
## =============================================================================

calc_player_rates <- function(logs, injuries = NULL) {
  log_info("Estimating player rates from %d game logs", nrow(logs))

  if (nrow(logs) == 0) {
    log_warn("Cannot estimate rates from empty logs — returning empty frame")
    return(tibble(
      player_id = character(), player_name = character(), team = character(),
      n_games = integer(), projected_minutes = numeric(),
      mu_pts = numeric(), mu_reb = numeric(), mu_ast = numeric(),
      theta_pts = numeric(), theta_reb = numeric(), theta_ast = numeric(),
      is_starter = logical(), injury_status = character(), availability = numeric()
    ))
  }

  ## Compute exponential decay weights per player (most recent game = highest weight)
  lambda <- log(2) / FORM_HALFLIFE_GAMES
  rates <- logs %>%
    filter(minutes > 0) %>%
    group_by(player_id) %>%
    arrange(desc(game_date), .by_group = TRUE) %>%
    mutate(
      game_num = row_number(),
      decay_weight = exp(-lambda * (game_num - 1))
    ) %>%
    summarise(
      player_name = first(player_name),
      team        = last(team),
      n_games     = n(),
      ## Weighted per-minute rates
      avg_min     = weighted.mean(minutes, decay_weight, na.rm = TRUE),
      rate_pts    = weighted.mean(points / minutes, decay_weight, na.rm = TRUE),
      rate_reb    = weighted.mean(rebounds / minutes, decay_weight, na.rm = TRUE),
      rate_ast    = weighted.mean(assists / minutes, decay_weight, na.rm = TRUE),
      ## Raw variance for dispersion estimation (method of moments)
      var_pts     = if (n() > 2) Hmisc::wtd.var(points, decay_weight, na.rm = TRUE) else NA_real_,
      var_reb     = if (n() > 2) Hmisc::wtd.var(rebounds, decay_weight, na.rm = TRUE) else NA_real_,
      var_ast     = if (n() > 2) Hmisc::wtd.var(assists, decay_weight, na.rm = TRUE) else NA_real_,
      mean_pts    = weighted.mean(points, decay_weight, na.rm = TRUE),
      mean_reb    = weighted.mean(rebounds, decay_weight, na.rm = TRUE),
      mean_ast    = weighted.mean(assists, decay_weight, na.rm = TRUE),
      is_starter  = mean(starter, na.rm = TRUE) > 0.5,
      .groups = "drop"
    )

  ## Compute league averages for shrinkage
  league_rate_pts <- median(rates$rate_pts, na.rm = TRUE)
  league_rate_reb <- median(rates$rate_reb, na.rm = TRUE)
  league_rate_ast <- median(rates$rate_ast, na.rm = TRUE)
  league_avg_min  <- median(rates$avg_min, na.rm = TRUE)

  ## Apply shrinkage for small-sample players
  rates <- rates %>%
    mutate(
      shrink_w = pmin(n_games / MIN_GAMES_FOR_PLAYER, 1.0),
      rate_pts = shrink_w * rate_pts + (1 - shrink_w) * league_rate_pts,
      rate_reb = shrink_w * rate_reb + (1 - shrink_w) * league_rate_reb,
      rate_ast = shrink_w * rate_ast + (1 - shrink_w) * league_rate_ast,
      avg_min  = shrink_w * avg_min  + (1 - shrink_w) * league_avg_min
    )

  ## Estimate dispersion (theta) via method of moments: theta = mu^2 / (var - mu)
  ## If var <= mu (no overdispersion), use Poisson (theta = NA)
  estimate_theta <- function(mu, var) {
    if (is.na(mu) || is.na(var) || var <= mu || mu <= 0) return(NA_real_)
    mu^2 / (var - mu)
  }

  rates <- rates %>%
    rowwise() %>%
    mutate(
      theta_pts = estimate_theta(mean_pts, var_pts),
      theta_reb = estimate_theta(mean_reb, var_reb),
      theta_ast = estimate_theta(mean_ast, var_ast)
    ) %>%
    ungroup()

  ## Project minutes (base = recent average)
  rates$projected_minutes <- rates$avg_min

  ## Apply injury adjustments if available
  if (!is.null(injuries) && nrow(injuries) > 0) {
    log_info("Applying injury adjustments for %d players", nrow(injuries))
    rates <- rates %>%
      left_join(injuries %>% dplyr::select(player_id, injury_status, availability),
                by = "player_id") %>%
      mutate(
        injury_status = if_else(is.na(injury_status), "Active", injury_status),
        availability  = if_else(is.na(availability), 1.0, availability),
        projected_minutes = projected_minutes * availability
      )
  } else {
    rates$injury_status <- "Active"
    rates$availability  <- 1.0
  }

  ## Compute expected stats (mu = rate * projected_minutes)
  rates <- rates %>%
    mutate(
      mu_pts = rate_pts * projected_minutes,
      mu_reb = rate_reb * projected_minutes,
      mu_ast = rate_ast * projected_minutes
    ) %>%
    ## Apply situational adjustments
    mutate(
      mu_pts = pmax(mu_pts, 0),
      mu_reb = pmax(mu_reb, 0),
      mu_ast = pmax(mu_ast, 0)
    )

  ## Filter to players meeting minimum minutes threshold
  rates <- rates %>% filter(projected_minutes >= MIN_PROJECTED_MINUTES)

  result <- rates %>%
    dplyr::select(player_id, player_name, team, n_games, projected_minutes,
           mu_pts, mu_reb, mu_ast, theta_pts, theta_reb, theta_ast,
           is_starter, injury_status, availability)

  log_info("Estimated rates for %d players", nrow(result))
  result
}

## =============================================================================
## MARKET-ANCHORED RATE ESTIMATION (fallback when no historical logs)
## =============================================================================

## Derive player rates from prop lines alone (no historical logs required).
## Market lines ≈ expected value for count props (NegBin is slightly
## right-skewed, but books set lines near the mean).
build_market_anchored_rates <- function(prop_lines) {
  if (is.null(prop_lines) || nrow(prop_lines) == 0) {
    stop("Cannot build market-anchored rates: no prop lines available")
  }

  log_info("Building market-anchored rates from %d prop lines", nrow(prop_lines))

  ## Pivot: one row per player with stat columns
  players <- prop_lines %>%
    dplyr::select(player_name, team, stat, line) %>%
    distinct(player_name, stat, .keep_all = TRUE) %>%
    tidyr::pivot_wider(names_from = stat, values_from = line)

  ## Build rates table matching calc_player_rates() output schema
  default_min <- if (exists("MARKET_ANCHOR_DEFAULT_MINUTES")) {
    MARKET_ANCHOR_DEFAULT_MINUTES
  } else 33
  theta_mult_pts <- if (exists("MARKET_ANCHOR_THETA_MULT_PTS")) {
    MARKET_ANCHOR_THETA_MULT_PTS
  } else 1.5
  theta_mult_reb <- if (exists("MARKET_ANCHOR_THETA_MULT_REB")) {
    MARKET_ANCHOR_THETA_MULT_REB
  } else 2.0
  theta_mult_ast <- if (exists("MARKET_ANCHOR_THETA_MULT_AST")) {
    MARKET_ANCHOR_THETA_MULT_AST
  } else 2.0

  result <- players %>%
    mutate(
      player_id         = vapply(
        seq_len(n()),
        function(i) {
          nm <- player_name[i]
          tm <- if ("team" %in% names(players)) players$team[i] else ""
          key <- paste0(tolower(trimws(nm)), "|", tolower(trimws(tm)))
          if (requireNamespace("digest", quietly = TRUE)) {
            paste0("nba_", substr(digest::digest(key, algo = "md5"), 1, 8))
          } else {
            paste0("nba_", gsub("[^a-z]", "", tolower(trimws(nm))))
          }
        },
        character(1)
      ),
      projected_minutes = default_min,
      mu_pts   = if ("points" %in% names(.)) coalesce(points, 15) else 15,
      mu_reb   = if ("rebounds" %in% names(.)) coalesce(rebounds, 5) else 5,
      mu_ast   = if ("assists" %in% names(.)) coalesce(assists, 4) else 4,
      theta_pts = mu_pts * theta_mult_pts,
      theta_reb = mu_reb * theta_mult_reb,
      theta_ast = mu_ast * theta_mult_ast,
      n_games   = 0L,
      is_starter = TRUE,
      injury_status = "Active",
      availability = 1.0
    ) %>%
    dplyr::select(player_id, player_name, team, n_games, projected_minutes,
                  mu_pts, mu_reb, mu_ast, theta_pts, theta_reb, theta_ast,
                  is_starter, injury_status, availability)

  log_info("Market-anchored rates: %d players", nrow(result))
  result
}

## =============================================================================
## DATA COVERAGE REPORT
## =============================================================================

print_data_coverage <- function(schedule, prop_lines, player_rates, date,
                                data_source = "unknown") {
  n_games   <- if (!is.null(schedule)) nrow(schedule) else 0L
  n_players <- if (!is.null(player_rates)) nrow(player_rates) else 0L
  n_props   <- if (!is.null(prop_lines)) nrow(prop_lines) else 0L

  cat("\n")
  cat(sprintf("=== Data Coverage Report: %s ===\n", date))
  cat(sprintf("  Events:       %d games\n", n_games))
  cat(sprintf("  Players:      %d with rates\n", n_players))
  cat(sprintf("  Props:        %d total\n", n_props))

  if (n_props > 0 && !is.null(prop_lines)) {
    unique_prop_players <- length(unique(prop_lines$player_name))
    stat_counts <- prop_lines %>% count(stat)
    for (i in seq_len(nrow(stat_counts))) {
      pct <- if (unique_prop_players > 0) {
        prop_lines %>%
          filter(stat == stat_counts$stat[i]) %>%
          summarise(n_p = length(unique(player_name))) %>%
          pull(n_p) / unique_prop_players * 100
      } else 0
      cat(sprintf("    %-12s %d (%.0f%% of players)\n",
                  paste0(stat_counts$stat[i], ":"),
                  stat_counts$n[i], pct))
    }

    if ("sportsbook" %in% names(prop_lines)) {
      book_counts <- prop_lines %>% count(sportsbook, sort = TRUE)
      primary_book <- book_counts$sportsbook[1]
      cat(sprintf("  Bookmaker:    %s (%d/%d = %.0f%%)\n",
                  primary_book, book_counts$n[1], n_props,
                  book_counts$n[1] / n_props * 100))
    }
  }

  ## Rate source
  rate_source <- if (n_players > 0 && all(player_rates$n_games == 0)) {
    "market-anchored (no historical logs)"
  } else if (n_players > 0) {
    sprintf("historical logs (%d-%d games per player)",
            min(player_rates$n_games), max(player_rates$n_games))
  } else {
    "none"
  }
  cat(sprintf("  Data source:  %s\n", data_source))
  cat(sprintf("  Player rates: %s\n", rate_source))
  cat("=======================================\n\n")

  log_info("Coverage: %d games, %d players, %d props, source=%s",
           n_games, n_players, n_props, data_source)
}

## =============================================================================
## CORRELATION ESTIMATION
## =============================================================================

estimate_correlation_matrix <- function(logs, player_id = NULL) {
  ## If player_id specified, use only that player's data; else use all
  if (!is.null(player_id)) {
    player_logs <- logs %>% filter(.data$player_id == !!player_id, minutes > 0)
  } else {
    player_logs <- logs %>% filter(minutes > 0)
  }

  if (nrow(player_logs) < 10) {
    ## Insufficient data; return weak default correlation
    log_debug("Insufficient data for correlation; using default matrix")
    return(matrix(c(1.0, 0.15, 0.20,
                    0.15, 1.0, 0.10,
                    0.20, 0.10, 1.0), nrow = 3, ncol = 3,
                  dimnames = list(c("pts", "reb", "ast"), c("pts", "reb", "ast"))))
  }

  ## Compute Spearman correlation
  stat_matrix <- player_logs %>%
    dplyr::select(points, rebounds, assists) %>%
    as.matrix()
  raw_corr <- cor(stat_matrix, method = "spearman", use = "pairwise.complete.obs")

  ## Ensure positive-definiteness
  if (!is.null(raw_corr) && all(is.finite(raw_corr))) {
    if (requireNamespace("Matrix", quietly = TRUE)) {
      pd <- Matrix::nearPD(raw_corr, corr = TRUE)
      corr_matrix <- as.matrix(pd$mat)
    } else {
      corr_matrix <- raw_corr
    }
  } else {
    corr_matrix <- diag(3)
  }

  dimnames(corr_matrix) <- list(c("pts", "reb", "ast"), c("pts", "reb", "ast"))

  ## Shrink toward default for small samples
  if (nrow(player_logs) < 30) {
    default_corr <- matrix(c(1.0, 0.15, 0.20,
                             0.15, 1.0, 0.10,
                             0.20, 0.10, 1.0), nrow = 3, ncol = 3)
    w <- nrow(player_logs) / 30
    corr_matrix <- w * corr_matrix + (1 - w) * default_corr
    diag(corr_matrix) <- 1.0
  }

  corr_matrix
}

## =============================================================================
## SIMULATION ENGINE
## =============================================================================

## Simulate a single player's stats via Gaussian copula + NegBin.
simulate_player_stats <- function(mu, theta, corr, n_sim = SIMULATION_COUNT) {
  z <- rmvnorm(n_sim, sigma = corr)
  u <- pnorm(z)
  sims <- matrix(NA_integer_, nrow = n_sim, ncol = length(mu))
  for (j in seq_along(mu)) {
    if (is.na(mu[j]) || mu[j] <= 0) {
      sims[, j] <- rep(0L, n_sim)
    } else if (is.na(theta[j]) || theta[j] <= 0) {
      sims[, j] <- qpois(u[, j], lambda = mu[j])
    } else {
      sims[, j] <- qnbinom(u[, j], mu = mu[j], size = theta[j])
    }
  }
  colnames(sims) <- c("points", "rebounds", "assists")[seq_along(mu)]
  sims
}

## Simulate an entire game with PRA combo prop support.
## Incorporates minutes uncertainty (B5) and game-level pace factor (B6).
simulate_game_nb <- function(player_rates,
                             corr_matrix,
                             prop_lines = NULL,
                             calibration_method = CALIBRATION_METHOD,
                             n_sim = SIMULATION_COUNT) {
  log_info("Simulating %d players with %d iterations", nrow(player_rates), n_sim)

  ## --- B6: Game-level pace factor (cross-player correlation) ---
  ## All players in this game share a common pace draw. This induces

  ## positive correlation between teammates and opponents.
  pace_sd <- 0.08
  pace_factor <- rnorm(n_sim, mean = 1.0, sd = pace_sd)
  pace_factor <- pmax(pace_factor, 0.7)  # Floor to avoid extreme draws

  ## --- B5: Minutes uncertainty ---
  use_min_uncertainty <- exists("simulate_minutes", mode = "function")

  ## Preallocate
  sim_list <- vector("list", length = nrow(player_rates))
  names(sim_list) <- player_rates$player_id

  for (i in seq_len(nrow(player_rates))) {
    base_mu <- c(player_rates$mu_pts[i], player_rates$mu_reb[i], player_rates$mu_ast[i])
    theta   <- c(player_rates$theta_pts[i], player_rates$theta_reb[i], player_rates$theta_ast[i])
    proj_min <- player_rates$projected_minutes[i]
    inj_status <- if ("injury_status" %in% names(player_rates)) {
      player_rates$injury_status[i]
    } else "Active"

    if (use_min_uncertainty && proj_min > 0) {
      ## Simulate minutes with injury-dependent uncertainty
      sim_min <- simulate_minutes(proj_min, inj_status, n_sim)
      ## Apply pace factor to minutes
      sim_min <- sim_min * pace_factor
      sim_min <- pmax(pmin(sim_min, 48), 0)
      ## Scale mu per-draw: mu_stat = rate_stat * simulated_minutes
      ## (base_mu already = rate * projected_minutes, so rescale)
      min_scale <- ifelse(proj_min > 0, sim_min / proj_min, 1.0)
      min_scale <- pmax(pmin(min_scale, 1.5), 0.3)  # clamp to avoid extremes
    } else {
      ## No minutes uncertainty; still apply pace factor
      min_scale <- pace_factor
      min_scale <- pmax(pmin(min_scale, 1.5), 0.3)
    }

    ## Simulate stats for each draw with per-draw mu scaling
    z <- rmvnorm(n_sim, sigma = corr_matrix)
    u <- pnorm(z)
    sim_mat <- matrix(NA_integer_, nrow = n_sim, ncol = length(base_mu))
    for (j in seq_along(base_mu)) {
      mu_j <- base_mu[j] * min_scale
      mu_j <- pmax(mu_j, 1e-6)
      if (is.na(base_mu[j]) || base_mu[j] <= 0) {
        sim_mat[, j] <- rep(0L, n_sim)
      } else if (is.na(theta[j]) || !is.finite(theta[j]) || theta[j] <= 0) {
        sim_mat[, j] <- qpois(u[, j], lambda = mu_j)
      } else {
        sim_mat[, j] <- qnbinom(u[, j], mu = mu_j, size = theta[j])
      }
    }
    colnames(sim_mat) <- c("points", "rebounds", "assists")[seq_along(base_mu)]

    ## Add PRA column (sum of PTS + REB + AST)
    pra <- rowSums(sim_mat)
    sim_mat <- cbind(sim_mat, pra = pra)
    sim_list[[i]] <- sim_mat
  }

  ## Summarise simulations
  stat_names <- c("points", "rebounds", "assists", "pra")
  summaries <- map_dfr(names(sim_list), function(pid) {
    sims <- sim_list[[pid]]
    map_dfr(seq_along(stat_names), function(j) {
      col <- sims[, j]
      tibble(
        player_id = pid,
        stat      = stat_names[j],
        mean      = mean(col),
        median    = median(col),
        sd        = sd(col),
        q10       = quantile(col, 0.10),
        q90       = quantile(col, 0.90)
      )
    })
  })

  ## Compute prop probabilities
  prop_probs <- NULL
  if (!is.null(prop_lines) && nrow(prop_lines) > 0) {
    prop_probs <- prop_lines %>%
      mutate(
        player_id = as.character(player_id),
        stat      = tolower(stat)
      )

    ## Compute P(over) for each prop
    prop_probs$prob_over <- NA_real_
    for (r in seq_len(nrow(prop_probs))) {
      pid  <- prop_probs$player_id[r]
      stat <- prop_probs$stat[r]
      line <- prop_probs$line[r]

      if (!pid %in% names(sim_list)) {
        log_debug("Player %s not in simulation; skipping prop", pid)
        next
      }

      col_idx <- match(stat, stat_names)
      if (is.na(col_idx)) {
        log_debug("Unknown stat type '%s' for player %s", stat, pid)
        next
      }

      sims_col <- sim_list[[pid]][, col_idx]
      prop_probs$prob_over[r] <- mean(sims_col > line, na.rm = TRUE)
    }

    prop_probs <- prop_probs %>%
      filter(!is.na(prob_over)) %>%
      mutate(prob_under = 1 - prob_over)

    ## Apply calibration
    prop_probs <- apply_calibration(prop_probs, calibration_method)

    ## If calibrated column exists, use it; else use raw
    if ("prob_over_cal" %in% names(prop_probs)) {
      prob_over_col  <- prop_probs$prob_over_cal
      prob_under_col <- 1 - prob_over_col
    } else {
      prob_over_col  <- prop_probs$prob_over
      prob_under_col <- prop_probs$prob_under
    }

    ## Market probabilities — DEVIG before shrinkage.
    ## Raw american_to_probability() includes vig (~4.76% for -110/-110).
    ## Proportional normalization: p_fair = p_raw / (p_raw_over + p_raw_under)
    prop_probs <- prop_probs %>%
      mutate(
        .raw_over    = american_to_probability(over_odds),
        .raw_under   = american_to_probability(under_odds),
        .total_impl  = .raw_over + .raw_under,
        market_prob_over  = ifelse(.total_impl > 0, .raw_over / .total_impl, NA_real_),
        market_prob_under = ifelse(.total_impl > 0, .raw_under / .total_impl, NA_real_)
      ) %>%
      dplyr::select(-.raw_over, -.raw_under, -.total_impl)

    ## Sanity check: devigged probs should sum to ~1
    devig_sum <- prop_probs$market_prob_over + prop_probs$market_prob_under
    n_bad <- sum(abs(devig_sum - 1.0) > 0.01, na.rm = TRUE)
    if (n_bad > 0) {
      log_warn("Devig probabilities don't sum to 1 for %d/%d props", n_bad, nrow(prop_probs))
    }

    ## Determine effective shrinkage (higher when market-anchored)
    effective_shrinkage <- if (exists("SHRINKAGE_MARKET_ANCHORED") &&
                              all(player_rates$n_games == 0)) {
      SHRINKAGE_MARKET_ANCHORED
    } else {
      SHRINKAGE
    }

    ## Blend with market (single application of shrinkage)
    prop_probs <- prop_probs %>%
      mutate(
        blended_prob_over  = shrink_probability_toward_market(
          if_else(!is.na(prob_over_cal), prob_over_cal, prob_over),
          market_prob_over, effective_shrinkage),
        blended_prob_under = shrink_probability_toward_market(
          if_else(!is.na(1 - prob_over_cal), 1 - prob_over_cal, prob_under),
          market_prob_under, effective_shrinkage)
      )

    ## EV and staking
    prop_probs <- prop_probs %>%
      mutate(
        ev_over  = expected_value_units(blended_prob_over, over_odds),
        ev_under = expected_value_units(blended_prob_under, under_odds),
        edge_over_class  = classify_edge_magnitude(ev_over),
        edge_under_class = classify_edge_magnitude(ev_under),
        stake_over  = conservative_kelly_stake(blended_prob_over, over_odds,
                                               KELLY_FRACTION, MAX_EDGE, MAX_STAKE),
        stake_under = conservative_kelly_stake(blended_prob_under, under_odds,
                                               KELLY_FRACTION, MAX_EDGE, MAX_STAKE)
      )

    ## Unit-based staking columns
    u_size <- if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0
    u_val  <- if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 10
    prop_probs <- prop_probs %>%
      mutate(
        stake_units_over  = compute_stake_units(stake_over, u_size),
        stake_usd_over    = compute_stake_usd(stake_units_over, u_val),
        stake_units_under = compute_stake_units(stake_under, u_size),
        stake_usd_under   = compute_stake_usd(stake_units_under, u_val)
      )
  }

  log_info("Simulation complete")
  list(summaries = summaries, prop_probs = prop_probs, sim_list = sim_list)
}

## =============================================================================
## CALIBRATION
## =============================================================================

apply_calibration <- function(df, method = CALIBRATION_METHOD) {
  method <- tolower(method)
  if (!"prob_over" %in% names(df)) return(df)
  p <- clamp_probability(df$prob_over)
  calibrated <- p

  if (method == "iso") {
    ## Load pre-trained isotonic model if available
    iso_file <- file.path("calibration", "calibration_models", "iso_calibration.rds")
    if (file.exists(iso_file)) {
      iso_model <- readRDS(iso_file)
      if (inherits(iso_model, "isoreg")) {
        ## Apply isotonic calibration via stepfun
        sf <- as.stepfun(iso_model)
        calibrated <- sf(p)
      }
    }
  } else if (method == "spline") {
    spline_file <- file.path("calibration", "calibration_models", "spline_calibration.rds")
    if (file.exists(spline_file)) {
      spline_model <- readRDS(spline_file)
      if (inherits(spline_model, "gam")) {
        calibrated <- predict(spline_model, newdata = data.frame(pred = p), type = "response")
      }
    }
  } else if (method == "platt") {
    platt_file <- file.path("calibration", "calibration_models", "platt_calibration.rds")
    if (file.exists(platt_file)) {
      platt_model <- readRDS(platt_file)
      logit_p <- log(p / (1 - p))
      calibrated <- predict(platt_model, newdata = data.frame(logit_pred = logit_p), type = "response")
    }
  } else if (method == "beta") {
    beta_file <- file.path("calibration", "calibration_models", "beta_calibration.rds")
    if (file.exists(beta_file)) {
      beta_model <- readRDS(beta_file)
      logit_p <- log(p / (1 - p))
      calibrated <- predict(beta_model, newdata = data.frame(logit_pred = logit_p), type = "response")
    }
  } else if (method == "ensemble") {
    if (file.exists(ENSEMBLE_CALIBRATION_FILE)) {
      ens <- readRDS(ENSEMBLE_CALIBRATION_FILE)
      if (all(c("models", "weights", "calibrate") %in% names(ens))) {
        calibrated <- ens$calibrate(p, ens$models, ens$weights)
      }
    }
  }

  df$prob_over_cal <- clamp_probability(calibrated)
  df
}

## =============================================================================
## HIGH-LEVEL SCORING
## =============================================================================

## Load NBA schedule for a date.
## Fallback chain: Odds API events → hoopR → stale cache → empty
safe_load_schedule <- function(date, force_refresh = FALSE) {
  date <- as.Date(date)
  season <- nba_season_from_date(date)
  log_info("Loading schedule for %s (season %d)", date, season)

  empty_sched <- tibble(game_id = character(), game_date = as.Date(character()),
                        home_team = character(), away_team = character())

  ## Helper: convert Odds API events (full names) to schedule (abbreviations)
  abbrev_fn <- if (exists("nba_team_to_abbrev", mode = "function")) {
    nba_team_to_abbrev
  } else identity

  ## 1. Check Odds API events (stored by theodds_load_all_props)
  ##    Events are already pre-filtered by date via commenceTimeFrom/To,
  ##    so no further date filtering needed. (UTC dates != Eastern dates
  ##    for evening games, so substr-based filtering would drop games.)
  if (exists("get_odds_api_events", mode = "function")) {
    api_events <- get_odds_api_events()
    if (!is.null(api_events) && nrow(api_events) > 0) {
      sched <- api_events %>%
        transmute(
          game_id   = event_id,
          game_date = !!date,
          home_team = abbrev_fn(home_team),
          away_team = abbrev_fn(away_team)
        )
      log_info("Schedule from Odds API events: %d games", nrow(sched))
      return(sched)
    }
  }

  ## 2. Try Odds API directly if key available and events not yet loaded
  api_key <- if (exists("ODDS_API_KEY")) ODDS_API_KEY else Sys.getenv("ODDS_API_KEY", unset = "")
  if (nzchar(api_key) && exists("theodds_list_events", mode = "function")) {
    api_events <- tryCatch(theodds_list_events(date, api_key), error = function(e) NULL)
    if (!is.null(api_events) && nrow(api_events) > 0) {
      sched <- api_events %>%
        transmute(
          game_id   = event_id,
          game_date = !!date,
          home_team = abbrev_fn(home_team),
          away_team = abbrev_fn(away_team)
        )
      log_info("Schedule from Odds API (direct): %d games", nrow(sched))
      return(sched)
    }
  }

  ## 3. Try hoopR (if installed)
  cache_file <- file.path("data", "cache", sprintf("schedule_%d.rds", season))
  if (!force_refresh && file.exists(cache_file) && check_data_freshness(cache_file, 24)) {
    sched <- readRDS(cache_file)
  } else {
    sched <- tryCatch({
      if (!requireNamespace("hoopR", quietly = TRUE)) {
        stop("hoopR package not installed")
      }
      hoopR::load_nba_schedule(seasons = season)
    }, error = function(e) {
      log_debug("hoopR schedule unavailable: %s", conditionMessage(e))
      ## 4. Stale cache fallback
      if (file.exists(cache_file)) {
        log_warn("Using stale schedule cache")
        return(readRDS(cache_file))
      }
      return(NULL)
    })
    if (!is.null(sched) && nrow(sched) > 0) {
      tryCatch(saveRDS(sched, cache_file), error = function(e) NULL)
    }
  }

  if (is.null(sched) || nrow(sched) == 0) {
    log_warn("No schedule data available from any source")
    return(empty_sched)
  }

  ## Standardize and filter to target date
  sched %>%
    transmute(
      game_id   = as.character(id %||% game_id),
      game_date = as.Date(date %||% game_date),
      home_team = home_abbreviation %||% home_team,
      away_team = away_abbreviation %||% away_team
    ) %>%
    filter(game_date == !!date)
}

## Run simulations for all games on a given date.
## Pipeline order: props → schedule → logs (optional) → injuries → rates → simulate
score_games_today <- function(date = Sys.Date(), n_sim = SIMULATION_COUNT,
                              force_refresh = FALSE) {
  date <- as.Date(date)
  log_info("=== Scoring NBA games for %s ===", date)

  ## Set seed for reproducibility
  set.seed(SEED)

  ## 1. Load prop lines FIRST (Odds API → DK → CSV)
  ##    This also stores Odds API events as schedule fallback
  prop_lines <- safe_load_lines(date, force_refresh)

  ## 2. Load schedule (Odds API events → hoopR → cache → empty)
  schedule <- safe_load_schedule(date, force_refresh)

  if (nrow(schedule) == 0) {
    log_warn("No games scheduled for %s", date)
    return(list(results = list(), schedule = schedule))
  }

  log_info("Found %d games scheduled for %s", nrow(schedule), date)

  ## 3. Load historical logs (hoopR → cache → empty, NO crash)
  season <- nba_season_from_date(date)
  season_start <- as.Date(sprintf("%d-10-01", season - 1))
  logs <- safe_load_player_logs(season_start, date - 1, force_refresh)

  ## 4. Load injuries (Sleeper → cache → empty)
  injuries <- safe_load_injuries(date, force_refresh)

  ## 5. Compute player rates
  ##    a. If logs available → calc_player_rates(logs, injuries) as before
  ##    b. If logs empty + props available → build_market_anchored_rates(props)
  ##    c. If neither → fail with actionable error
  data_source <- "unknown"
  if (nrow(logs) > 0) {
    player_rates <- calc_player_rates(logs, injuries)
    data_source <- "historical logs + hoopR"
  } else if (nrow(prop_lines) > 0) {
    log_warn("No historical logs — using market-anchored rates from prop lines")
    player_rates <- build_market_anchored_rates(prop_lines)
    ## Enrich team info from Sleeper injuries (which include team abbreviation)
    if (nrow(injuries) > 0 && "team" %in% names(injuries) &&
        "player_name" %in% names(injuries)) {
      inj_teams <- injuries %>%
        dplyr::select(player_name, inj_team = team) %>%
        filter(!is.na(inj_team), nzchar(inj_team)) %>%
        distinct(player_name, .keep_all = TRUE)
      player_rates <- player_rates %>%
        left_join(inj_teams, by = "player_name") %>%
        mutate(team = coalesce(inj_team, team)) %>%
        dplyr::select(-inj_team)
      log_info("Enriched %d/%d players with team from Sleeper",
               sum(!is.na(player_rates$team)), nrow(player_rates))
    }
    data_source <- "market-anchored (Odds API)"
  } else {
    log_error("No data available: no historical logs AND no prop lines for %s", date)
    return(list(results = list(), schedule = schedule))
  }

  ## 6. Estimate global correlation matrix
  corr_matrix <- estimate_correlation_matrix(logs)

  ## 6a. Compute opponent defensive adjustments (B4)
  opp_adjustments <- if (nrow(logs) > 0 && exists("compute_opponent_adjustments", mode = "function")) {
    tryCatch(compute_opponent_adjustments(logs), error = function(e) {
      log_warn("Opponent adjustment failed: %s", conditionMessage(e))
      NULL
    })
  }

  ## 6b. Detect back-to-backs (B4)
  b2b_info <- if (exists("detect_back_to_backs", mode = "function")) {
    tryCatch(detect_back_to_backs(schedule), error = function(e) NULL)
  }

  ## 7. Print data coverage report
  print_data_coverage(schedule, prop_lines, player_rates, date, data_source)

  ## 8. Simulate each game
  results <- list()
  for (g in seq_len(nrow(schedule))) {
    gid  <- schedule$game_id[g]
    home <- schedule$home_team[g]
    away <- schedule$away_team[g]
    log_info("Simulating game %s: %s vs %s", gid, away, home)

    ## Filter players for this game
    ## Strategy 1: match by team abbreviation (works with hoopR data)
    game_players <- player_rates %>%
      filter(team %in% c(home, away))

    ## Strategy 2: if team matching fails, use event_id from props
    ## (works in market-anchored mode where team may be NA)
    if (nrow(game_players) == 0 && "event_id" %in% names(prop_lines)) {
      event_player_names <- prop_lines %>%
        filter(event_id == gid) %>%
        pull(player_name) %>%
        unique()
      if (length(event_player_names) > 0) {
        norm_event <- .normalize_name(event_player_names)
        game_players <- player_rates %>%
          filter(.normalize_name(player_name) %in% norm_event)
      }
    }

    if (nrow(game_players) == 0) {
      log_warn("No players found for game %s", gid)
      next
    }

    ## Apply situational adjustments (B4: opponent, home court, B2B)
    if (exists("apply_situational_adjustments", mode = "function")) {
      game_players <- tryCatch(
        apply_situational_adjustments(
          game_players,
          opp_adjustments = opp_adjustments,
          schedule_row = schedule[g, ],
          b2b_info = b2b_info
        ), error = function(e) {
          log_warn("Situational adjustment failed: %s", conditionMessage(e))
          game_players
        })
    }

    ## Filter prop lines for this game's players
    ## Prefer event_id matching (exact), fallback to name-based
    game_props <- NULL
    if (nrow(prop_lines) > 0) {
      game_players_norm <- game_players %>%
        mutate(.norm_name = .normalize_name(player_name))

      if ("event_id" %in% names(prop_lines)) {
        ## Event-level matching: get this game's props by event_id
        game_props <- prop_lines %>%
          filter(event_id == gid) %>%
          mutate(.norm_name = .normalize_name(player_name)) %>%
          filter(.norm_name %in% game_players_norm$.norm_name)
      } else {
        ## Fallback: name-only matching across all props
        game_props <- prop_lines %>%
          mutate(.norm_name = .normalize_name(player_name)) %>%
          filter(.norm_name %in% game_players_norm$.norm_name)
      }

      ## Enrich props with player_id from player_rates via name join
      name_map <- game_players_norm %>%
        dplyr::select(player_id, .norm_name) %>%
        distinct(.norm_name, .keep_all = TRUE)

      game_props <- game_props %>%
        dplyr::select(-any_of("player_id")) %>%
        left_join(name_map, by = ".norm_name") %>%
        dplyr::select(-.norm_name) %>%
        filter(!is.na(player_id))

      if (nrow(game_props) > 0) {
        log_info("Matched %d props for game %s", nrow(game_props), gid)
      } else {
        log_debug("No props matched for game %s", gid)
        game_props <- NULL
      }
    }

    ## Run simulation
    game_result <- simulate_game_nb(
      player_rates      = game_players,
      corr_matrix       = corr_matrix,
      prop_lines        = game_props,
      calibration_method = CALIBRATION_METHOD,
      n_sim             = n_sim
    )
    game_result$game_id   <- gid
    game_result$home_team <- home
    game_result$away_team <- away
    results[[gid]] <- game_result
  }

  log_info("=== Scoring complete: %d games simulated ===", length(results))

  ## Save snapshot
  snapshot_dir <- file.path("data", "snapshots")
  dir.create(snapshot_dir, showWarnings = FALSE, recursive = TRUE)
  snapshot_file <- file.path(snapshot_dir, sprintf("simulation_results_%s.rds", format(date, "%Y-%m-%d")))
  tryCatch(saveRDS(results, snapshot_file), error = function(e) {
    log_warn("Could not save snapshot: %s", conditionMessage(e))
  })

  list(results = results, schedule = schedule, player_rates = player_rates)
}
