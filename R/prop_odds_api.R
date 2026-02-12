## =============================================================================
## NBA Prop Odds API Integration
## =============================================================================
## File: R/prop_odds_api.R
## Purpose: Load NBA player prop odds via The Odds API (primary), DraftKings
##          scraping (fallback), or CSV import (offline fallback).
##
## The Odds API uses EVENT-LEVEL endpoints for player props:
##   1. GET /events         — list today's games (FREE, no quota cost)
##   2. GET /events/{id}/odds — player props per game (1 call/event)
##
## The dispatcher scrape_prop_lines() is called by safe_load_lines()
## in NBAsimulation.R.
##
## API Documentation: https://the-odds-api.com/liveapi/guides/v4/
## Free tier: 500 requests/month
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

## NBA API market keys -> internal stat names
.nba_market_map <- c(
  "player_points"                    = "points",
  "player_rebounds"                  = "rebounds",
  "player_assists"                   = "assists",
  "player_points_rebounds_assists"   = "pra"
)

## Module-level storage for events (used as schedule fallback)
.odds_api_events_store <- new.env(parent = emptyenv())
.odds_api_events_store$events <- NULL

.store_odds_api_events <- function(events) {
  .odds_api_events_store$events <- events
}

get_odds_api_events <- function() {
  .odds_api_events_store$events
}

## =============================================================================
## PRIMARY: The Odds API — Event-Level Endpoints
## =============================================================================

## List today's NBA events (FREE — does not count against quota)
theodds_list_events <- function(date = Sys.Date(),
                                api_key = ODDS_API_KEY,
                                sport = ODDS_API_SPORT) {
  date <- as.Date(date)

  if (!nzchar(api_key %||% "")) {
    log_info("ODDS_API_KEY not set; skipping The Odds API")
    return(NULL)
  }

  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    log_warn("httr/jsonlite required for The Odds API")
    return(NULL)
  }

  ## Build URL with date filter (commenceTimeFrom/To)
  ## Use Eastern time zone boundaries for the date
  from_ts <- sprintf("%sT04:00:00Z", format(date, "%Y-%m-%d"))
  to_ts   <- sprintf("%sT04:00:00Z", format(date + 1, "%Y-%m-%d"))

  url <- sprintf(
    "https://api.the-odds-api.com/v4/sports/%s/events?apiKey=%s&commenceTimeFrom=%s&commenceTimeTo=%s&dateFormat=iso",
    sport, api_key, from_ts, to_ts
  )

  resp <- tryCatch({
    httr::GET(url, httr::timeout(15))
  }, error = function(e) {
    log_warn("Events request failed: %s", conditionMessage(e))
    return(NULL)
  })

  if (is.null(resp)) return(NULL)

  status <- httr::status_code(resp)
  if (status != 200) {
    if (status == 401) log_warn("Odds API key invalid or expired")
    else if (status == 429) log_warn("Odds API rate limit exceeded")
    else log_warn("Events endpoint returned status %d", status)
    return(NULL)
  }

  content <- tryCatch({
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                       simplifyVector = FALSE)
  }, error = function(e) {
    log_warn("Failed to parse events response: %s", conditionMessage(e))
    NULL
  })

  if (is.null(content) || length(content) == 0) {
    log_info("No NBA events found for %s", date)
    return(NULL)
  }

  events <- bind_rows(lapply(content, function(ev) {
    tibble(
      event_id       = ev$id %||% NA_character_,
      home_team      = ev$home_team %||% NA_character_,
      away_team      = ev$away_team %||% NA_character_,
      commence_time  = ev$commence_time %||% NA_character_
    )
  }))

  events <- events %>% filter(!is.na(event_id))
  log_info("Found %d NBA events for %s", nrow(events), date)
  events
}

## Fetch player props for a single event
theodds_event_props <- function(event_id,
                                api_key = ODDS_API_KEY,
                                sport = ODDS_API_SPORT,
                                markets = ODDS_API_MARKETS,
                                bookmakers = ODDS_API_BOOKMAKERS) {

  if (!nzchar(api_key %||% "")) return(NULL)
  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)

  ## Check per-event cache
  cache_dir <- file.path("data", "cache", "odds_api")
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("%s.rds", event_id))
  ttl <- if (exists("ODDS_CACHE_TTL_MINUTES")) ODDS_CACHE_TTL_MINUTES else 5

  if (file.exists(cache_file)) {
    age_min <- as.numeric(difftime(Sys.time(), file.mtime(cache_file),
                                   units = "mins"))
    if (age_min < ttl) {
      log_debug("Using cached props for event %s (%.1f min old)", event_id, age_min)
      return(readRDS(cache_file))
    }
  }

  ## Batch all markets in one call
  markets_str <- paste(markets, collapse = ",")
  books_str   <- paste(bookmakers, collapse = ",")

  url <- sprintf(
    "https://api.the-odds-api.com/v4/sports/%s/events/%s/odds?apiKey=%s&regions=us&markets=%s&oddsFormat=american&bookmakers=%s",
    sport, event_id, api_key, markets_str, books_str
  )

  resp <- tryCatch({
    httr::GET(url, httr::timeout(20))
  }, error = function(e) {
    log_warn("Props request failed for event %s: %s", event_id, conditionMessage(e))
    return(NULL)
  })

  if (is.null(resp)) return(NULL)

  status <- httr::status_code(resp)

  ## Log remaining quota from headers
  remaining <- httr::headers(resp)[["x-requests-remaining"]]
  used      <- httr::headers(resp)[["x-requests-used"]]
  if (!is.null(remaining)) {
    log_debug("Odds API quota: %s remaining, %s used", remaining, used)
  }

  if (status != 200) {
    if (status == 401) log_warn("Odds API key invalid or expired")
    else if (status == 429) log_warn("Odds API rate limit exceeded")
    else log_debug("Event %s odds returned status %d", event_id, status)
    return(NULL)
  }

  event_data <- tryCatch({
    jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                       simplifyVector = FALSE)
  }, error = function(e) {
    log_warn("Failed to parse event odds: %s", conditionMessage(e))
    NULL
  })

  if (is.null(event_data) || is.null(event_data$bookmakers)) {
    return(tibble())
  }

  all_props <- list()

  for (book in event_data$bookmakers) {
    if (is.null(book$markets)) next
    book_name    <- book$key %||% "unknown"
    last_update  <- book$last_update %||% NA_character_

    for (mkt in book$markets) {
      if (is.null(mkt$outcomes)) next
      market_key   <- mkt$key %||% ""
      internal_stat <- .nba_market_map[[market_key]] %||% market_key

      ## Group outcomes by player (Over/Under pairs)
      player_outcomes <- list()
      for (outcome in mkt$outcomes) {
        if (is.null(outcome$description)) next
        pname <- outcome$description
        if (is.null(player_outcomes[[pname]])) {
          player_outcomes[[pname]] <- list(
            line = NA_real_, over_odds = NA_real_, under_odds = NA_real_
          )
        }
        if (outcome$name == "Over") {
          player_outcomes[[pname]]$over_odds <- outcome$price
          player_outcomes[[pname]]$line <- outcome$point
        } else if (outcome$name == "Under") {
          player_outcomes[[pname]]$under_odds <- outcome$price
          if (is.na(player_outcomes[[pname]]$line)) {
            player_outcomes[[pname]]$line <- outcome$point
          }
        }
      }

      for (pname in names(player_outcomes)) {
        po <- player_outcomes[[pname]]
        all_props[[length(all_props) + 1]] <- tibble(
          player_id   = NA_character_,
          player_name = pname,
          team        = NA_character_,
          stat        = internal_stat,
          line        = as.numeric(po$line),
          over_odds   = as.numeric(po$over_odds),
          under_odds  = as.numeric(po$under_odds),
          sportsbook  = book_name,
          event_id    = event_id,
          last_update = last_update,
          source      = "odds_api"
        )
      }
    }
  }

  result <- if (length(all_props) > 0) bind_rows(all_props) else tibble()

  ## Cache result
  if (nrow(result) > 0) {
    tryCatch(saveRDS(result, cache_file), error = function(e) NULL)
  }

  result
}

## Orchestrator: list events + fetch props for each
theodds_load_all_props <- function(date = Sys.Date(),
                                   api_key = ODDS_API_KEY) {
  date <- as.Date(date)

  ## Step 1: List events (FREE)
  events <- theodds_list_events(date, api_key)
  if (is.null(events) || nrow(events) == 0) {
    return(list(props = NULL, events = NULL))
  }

  ## Store events for schedule fallback
  .store_odds_api_events(events)

  ## Step 2: Fetch props for each event (1 API call per event)
  all_props <- list()
  for (i in seq_len(nrow(events))) {
    eid  <- events$event_id[i]
    home <- events$home_team[i]
    away <- events$away_team[i]
    log_info("Fetching props for %s @ %s (event %s)", away, home, eid)

    event_props <- tryCatch(
      theodds_event_props(eid, api_key),
      error = function(e) {
        log_warn("Failed to fetch props for event %s: %s", eid, conditionMessage(e))
        tibble()
      }
    )

    if (!is.null(event_props) && nrow(event_props) > 0) {
      all_props[[length(all_props) + 1]] <- event_props
    }
  }

  if (length(all_props) == 0) {
    log_warn("No player props returned for any event on %s", date)
    return(list(props = NULL, events = events))
  }

  props <- bind_rows(all_props)

  ## Select best book per player+stat
  props <- .select_best_book(props)

  ## Print freshness metrics
  if ("last_update" %in% names(props) && any(!is.na(props$last_update))) {
    update_times <- tryCatch({
      as.POSIXct(props$last_update, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
    }, error = function(e) NULL)

    if (!is.null(update_times) && any(!is.na(update_times))) {
      ages_min <- as.numeric(difftime(Sys.time(), update_times, units = "mins"))
      ages_min <- ages_min[!is.na(ages_min)]
      if (length(ages_min) > 0) {
        log_info("Props freshness: min=%.0fm, median=%.0fm, max=%.0fm ago",
                 min(ages_min), median(ages_min), max(ages_min))
      }
    }
  }

  log_info("Loaded %d props for %d players from %d events via Odds API",
           nrow(props), length(unique(props$player_name)), nrow(events))

  list(props = props, events = events)
}

## Legacy wrapper: sport-level endpoint (kept for backward compatibility)
load_prop_odds <- function(sport = "basketball_nba",
                           markets = names(.nba_market_map),
                           api_key = Sys.getenv("ODDS_API_KEY"),
                           bookmakers = c("draftkings", "fanduel",
                                          "betmgm", "caesars", "bovada")) {
  ## Delegate to event-level orchestrator
  result <- theodds_load_all_props(date = Sys.Date(), api_key = api_key)
  result$props
}

## =============================================================================
## TEAM-LEVEL MARKETS (h2h, spreads, totals) — Featured Markets Endpoint
## =============================================================================

## Fetch team-level odds for all games on a date.
## Uses the featured markets endpoint (1 API call for all games).
## Returns one row per game with h2h, spread, and total markets.
theodds_load_team_markets <- function(date = Sys.Date(),
                                      api_key = ODDS_API_KEY,
                                      sport = ODDS_API_SPORT) {
  date <- as.Date(date)
  if (!nzchar(api_key)) {
    log_warn("No ODDS_API_KEY — cannot load team markets")
    return(NULL)
  }

  ## Cache check
  cache_dir <- file.path("data", "cache", "odds_api")
  dir.create(cache_dir, showWarnings = FALSE, recursive = TRUE)
  cache_file <- file.path(cache_dir, sprintf("team_markets_%s.rds", date))
  ttl <- if (exists("ODDS_CACHE_TTL_MINUTES")) ODDS_CACHE_TTL_MINUTES else 5
  if (file.exists(cache_file)) {
    age_min <- as.numeric(difftime(Sys.time(), file.mtime(cache_file), units = "mins"))
    if (age_min < ttl) {
      log_info("Team markets cache hit (%s, %.1f min old)", date, age_min)
      return(readRDS(cache_file))
    }
  }

  next_day <- date + 1
  url <- sprintf(
    "https://api.the-odds-api.com/v4/sports/%s/odds?apiKey=%s&regions=us&markets=h2h,spreads,totals&oddsFormat=american&commenceTimeFrom=%sT00:00:00Z&commenceTimeTo=%sT05:00:00Z&dateFormat=iso",
    sport, api_key, format(date, "%Y-%m-%d"), format(next_day, "%Y-%m-%d")
  )

  resp <- tryCatch(httr::GET(url, httr::timeout(30)), error = function(e) {
    log_warn("Team markets API request failed: %s", conditionMessage(e))
    return(NULL)
  })
  if (is.null(resp) || httr::status_code(resp) != 200) {
    log_warn("Team markets API returned status %s",
             if (!is.null(resp)) httr::status_code(resp) else "NULL")
    return(NULL)
  }

  remaining <- httr::headers(resp)[["x-requests-remaining"]]
  if (!is.null(remaining)) log_info("Odds API quota remaining: %s", remaining)

  data <- jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                             simplifyVector = FALSE)
  if (length(data) == 0) {
    log_info("No team market events for %s", date)
    return(NULL)
  }

  rows <- list()
  for (event in data) {
    eid <- event$id
    home <- event$home_team %||% NA_character_
    away <- event$away_team %||% NA_character_

    ## Parse bookmaker markets — prefer DraftKings
    book_order <- if (exists("ODDS_API_BOOKMAKERS")) {
      tolower(ODDS_API_BOOKMAKERS)
    } else c("draftkings", "fanduel", "betmgm", "caesars")

    best_h2h    <- list(home = NA_real_, away = NA_real_, book = NA_character_)
    best_spread <- list(home_point = NA_real_, home_price = NA_real_,
                        away_point = NA_real_, away_price = NA_real_, book = NA_character_)
    best_total  <- list(total = NA_real_, over_price = NA_real_,
                        under_price = NA_real_, book = NA_character_)

    ## Sort bookmakers by priority
    books <- event$bookmakers %||% list()
    book_keys <- vapply(books, function(b) tolower(b$key %||% ""), character(1))
    book_ranks <- match(book_keys, book_order)
    book_ranks[is.na(book_ranks)] <- 999L
    books <- books[order(book_ranks)]

    for (bk in books) {
      bk_name <- bk$title %||% bk$key %||% "unknown"
      for (mkt in (bk$markets %||% list())) {
        mkt_key <- mkt$key %||% ""
        outcomes <- mkt$outcomes %||% list()

        if (mkt_key == "h2h" && is.na(best_h2h$home)) {
          for (o in outcomes) {
            if (o$name == home) best_h2h$home <- o$price
            if (o$name == away) best_h2h$away <- o$price
          }
          best_h2h$book <- bk_name
        }

        if (mkt_key == "spreads" && is.na(best_spread$home_point)) {
          for (o in outcomes) {
            if (o$name == home) {
              best_spread$home_point <- o$point
              best_spread$home_price <- o$price
            }
            if (o$name == away) {
              best_spread$away_point <- o$point
              best_spread$away_price <- o$price
            }
          }
          best_spread$book <- bk_name
        }

        if (mkt_key == "totals" && is.na(best_total$total)) {
          for (o in outcomes) {
            if (tolower(o$name) == "over") {
              best_total$total <- o$point
              best_total$over_price <- o$price
            }
            if (tolower(o$name) == "under") {
              best_total$under_price <- o$price
            }
          }
          best_total$book <- bk_name
        }
      }
    }

    rows[[length(rows) + 1]] <- tibble(
      event_id       = eid,
      home_team      = home,
      away_team      = away,
      h2h_home_odds  = best_h2h$home,
      h2h_away_odds  = best_h2h$away,
      spread_home    = best_spread$home_point,
      spread_home_price = best_spread$home_price,
      spread_away    = best_spread$away_point,
      spread_away_price = best_spread$away_price,
      total_line     = best_total$total,
      total_over_price  = best_total$over_price,
      total_under_price = best_total$under_price,
      bookmaker      = best_h2h$book %||% best_spread$book %||% best_total$book
    )
  }

  result <- bind_rows(rows)
  log_info("Team markets: %d games loaded for %s", nrow(result), date)

  ## Cache
  tryCatch(saveRDS(result, cache_file), error = function(e) NULL)

  result
}

## =============================================================================
## FALLBACK 1: DraftKings HTML Scraping
## =============================================================================

scrape_prop_lines_dk <- function(date = Sys.Date()) {
  date <- as.Date(date)

  if (!requireNamespace("httr", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    log_warn("httr/jsonlite required for DraftKings scraping")
    return(NULL)
  }

  ## DraftKings sportsbook API endpoint for NBA player props
  base_url <- "https://sportsbook-nash.draftkings.com/sites/US-SB/api/v5/eventgroups/42648/categories/1215"
  ua <- "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"

  all_props <- tibble()
  delay <- if (exists("PROP_ODDS_SCRAPE_DELAY_SEC")) PROP_ODDS_SCRAPE_DELAY_SEC else 0.5

  subcategories <- list(
    points   = "9524",
    rebounds = "9525",
    assists  = "9526",
    pra      = "9531"
  )

  for (stat_name in names(subcategories)) {
    subcat_id <- subcategories[[stat_name]]
    url <- sprintf("%s/subcategories/%s", base_url, subcat_id)

    resp <- tryCatch({
      httr::GET(url, httr::timeout(15), httr::user_agent(ua),
                httr::add_headers(Accept = "application/json"))
    }, error = function(e) {
      log_debug("DK request failed for %s: %s", stat_name, conditionMessage(e))
      NULL
    })

    if (is.null(resp) || httr::status_code(resp) != 200) {
      log_debug("DK returned status %s for %s",
                if (!is.null(resp)) httr::status_code(resp) else "NULL", stat_name)
      next
    }

    content <- tryCatch({
      jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"),
                         simplifyVector = FALSE)
    }, error = function(e) NULL)

    if (is.null(content)) next

    rows <- .parse_dk_response(content, stat_name)
    if (!is.null(rows) && nrow(rows) > 0) {
      all_props <- bind_rows(all_props, rows)
    }

    if (delay > 0) Sys.sleep(delay)
  }

  if (nrow(all_props) > 0) {
    log_info("Scraped %d prop lines from DraftKings", nrow(all_props))
  } else {
    log_info("No prop lines scraped from DraftKings")
    return(NULL)
  }

  all_props
}

## Parse DraftKings API response JSON into prop lines
.parse_dk_response <- function(content, stat_name) {
  rows <- list()

  events <- content$eventGroup$offerCategories
  if (is.null(events)) events <- content$offerCategories
  if (is.null(events)) return(tibble())

  for (cat in events) {
    subcats <- cat$offerSubcategoryDescriptors %||% list()
    for (subcat in subcats) {
      offers <- subcat$offerSubcategory$offers %||% list()
      for (offer_group in offers) {
        for (offer in offer_group) {
          if (is.null(offer$outcomes)) next

          over_outcome <- NULL
          under_outcome <- NULL
          for (oc in offer$outcomes) {
            label <- tolower(oc$label %||% "")
            if (grepl("over", label)) over_outcome <- oc
            else if (grepl("under", label)) under_outcome <- oc
          }

          if (is.null(over_outcome) && is.null(under_outcome)) next

          pname <- over_outcome$participant %||%
            under_outcome$participant %||%
            over_outcome$label %||% NA_character_

          line_val <- over_outcome$line %||% under_outcome$line %||% NA_real_
          over_price <- over_outcome$oddsAmerican %||% NA_character_
          under_price <- under_outcome$oddsAmerican %||% NA_character_

          rows[[length(rows) + 1]] <- tibble(
            player_id   = NA_character_,
            player_name = pname,
            team        = NA_character_,
            stat        = stat_name,
            line        = suppressWarnings(as.numeric(line_val)),
            over_odds   = suppressWarnings(as.numeric(over_price)),
            under_odds  = suppressWarnings(as.numeric(under_price)),
            sportsbook  = "DraftKings",
            source      = "dk_scrape"
          )
        }
      }
    }
  }

  if (length(rows) > 0) bind_rows(rows) else tibble()
}

## =============================================================================
## FALLBACK 2: CSV Import
## =============================================================================

load_prop_odds_from_csv <- function(date = Sys.Date(), path = NULL) {
  date <- as.Date(date)

  if (is.null(path)) {
    candidates <- c(
      file.path("data", "props", sprintf("prop_lines_%s.csv", format(date, "%Y-%m-%d"))),
      file.path("data", "props", "prop_lines.csv"),
      file.path("data", sprintf("prop_lines_%s.csv", format(date, "%Y-%m-%d")))
    )
    for (p in candidates) {
      if (file.exists(p)) { path <- p; break }
    }
  }

  if (is.null(path) || !file.exists(path)) {
    log_debug("No prop lines CSV found")
    return(NULL)
  }

  log_info("Loading prop lines from CSV: %s", path)

  raw <- tryCatch({
    utils::read.csv(path, stringsAsFactors = FALSE)
  }, error = function(e) {
    log_warn("Failed to read prop CSV: %s", conditionMessage(e))
    NULL
  })

  if (is.null(raw) || nrow(raw) == 0) return(NULL)

  required <- c("player_name", "stat", "line", "over_odds", "under_odds")
  names(raw) <- tolower(names(raw))

  if ("player" %in% names(raw) && !"player_name" %in% names(raw)) {
    raw$player_name <- raw$player
  }
  if ("prop_type" %in% names(raw) && !"stat" %in% names(raw)) {
    raw$stat <- raw$prop_type
  }

  missing <- setdiff(required, names(raw))
  if (length(missing) > 0) {
    log_warn("Prop CSV missing columns: %s", paste(missing, collapse = ", "))
    return(NULL)
  }

  raw %>%
    transmute(
      player_id   = if ("player_id" %in% names(raw)) as.character(player_id) else NA_character_,
      player_name = as.character(player_name),
      team        = if ("team" %in% names(raw)) as.character(team) else NA_character_,
      stat        = tolower(as.character(stat)),
      line        = suppressWarnings(as.numeric(line)),
      over_odds   = suppressWarnings(as.numeric(over_odds)),
      under_odds  = suppressWarnings(as.numeric(under_odds)),
      sportsbook  = if ("sportsbook" %in% names(raw)) as.character(sportsbook) else "csv",
      source      = "csv"
    ) %>%
    filter(!is.na(line), !is.na(over_odds))
}

## =============================================================================
## DISPATCHER: Called by safe_load_lines() in NBAsimulation.R
## =============================================================================

scrape_prop_lines <- function(book = "DraftKings", date = Sys.Date()) {
  date <- as.Date(date)
  log_info("scrape_prop_lines: book=%s, date=%s", book, date)

  result <- NULL

  ## 1. Try The Odds API event-level (if key is set)
  api_key <- if (exists("ODDS_API_KEY")) ODDS_API_KEY else Sys.getenv("ODDS_API_KEY", unset = "")
  if (nzchar(api_key)) {
    log_info("Trying The Odds API (event-level)...")
    api_result <- tryCatch(
      theodds_load_all_props(date = date, api_key = api_key),
      error = function(e) {
        log_warn("Odds API failed: %s", conditionMessage(e))
        list(props = NULL, events = NULL)
      }
    )
    result <- api_result$props
  }

  ## 2. Try DraftKings scraping
  if (is.null(result) || nrow(result) == 0) {
    if (tolower(book) %in% c("draftkings", "dk")) {
      log_info("Trying DraftKings scraping...")
      result <- tryCatch(scrape_prop_lines_dk(date), error = function(e) {
        log_warn("DraftKings scrape failed: %s", conditionMessage(e))
        NULL
      })
    }
  }

  ## 3. Try CSV fallback
  if (is.null(result) || nrow(result) == 0) {
    log_info("Trying CSV fallback...")
    result <- tryCatch(load_prop_odds_from_csv(date), error = function(e) {
      log_warn("CSV fallback failed: %s", conditionMessage(e))
      NULL
    })
  }

  ## Return NULL gracefully if all sources fail
  if (is.null(result) || nrow(result) == 0) {
    log_warn("All prop line sources exhausted for %s", date)
    return(NULL)
  }

  ## Keep provenance columns (source, last_update, event_id) for data quality reporting

  result
}

## =============================================================================
## INTERNAL HELPERS
## =============================================================================

## Select best book per player+stat using ordinal priority (DK > FD > BetMGM > Caesars),
## then lowest vig as tiebreaker.
.select_best_book <- function(props) {
  if (nrow(props) == 0) return(props)

  book_order <- if (exists("ODDS_API_BOOKMAKERS")) {
    tolower(ODDS_API_BOOKMAKERS)
  } else {
    c("draftkings", "fanduel", "betmgm", "caesars")
  }

  props %>%
    mutate(
      .book_lower = tolower(sportsbook),
      .book_rank  = match(.book_lower, book_order),
      .book_rank  = ifelse(is.na(.book_rank), 999L, .book_rank),
      .vig = {
        p_over  <- american_to_probability(over_odds)
        p_under <- american_to_probability(under_odds)
        ifelse(is.na(p_over) | is.na(p_under), Inf, p_over + p_under)
      }
    ) %>%
    group_by(player_name, stat) %>%
    arrange(.book_rank, .vig, .by_group = TRUE) %>%
    slice(1) %>%
    ungroup() %>%
    dplyr::select(-.book_lower, -.book_rank, -.vig)
}

## Normalize player names for fuzzy matching
.normalize_player_name <- function(x) {
  x <- tolower(trimws(x))
  x <- gsub("[^a-z ]", "", x)       # strip non-alpha
  x <- gsub("\\s+", " ", x)         # collapse whitespace
  x
}
