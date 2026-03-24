## Test all available real data sources for historical NBA player props
## Goal: determine which sources can serve past-date prop lines

options(nba_sim.show_config = FALSE)
suppressPackageStartupMessages(library(dplyr))

## Source only what's needed
source("config.R")
source("R/nba_utils.R")
source("R/prop_odds_api.R")

## Test date: 30 days ago (should have had real games)
test_date <- Sys.Date() - 14  # 2 weeks ago
cat("Testing historical prop sources for:", as.character(test_date), "\n\n")

## 1. BettingPros (primary scraper)
cat("=== BettingPros ===\n")
bp <- tryCatch({
  load_prop_odds_from_bettingpros(date = test_date)
}, error = function(e) { cat("  ERROR:", e$message, "\n"); NULL })
if (!is.null(bp) && is.data.frame(bp) && nrow(bp) > 0) {
  cat("  SUCCESS:", nrow(bp), "rows\n")
  cat("  Stats:", paste(unique(bp$stat_type), collapse = ", "), "\n")
  cat("  Bookmakers:", paste(unique(bp$bookmaker), collapse = ", "), "\n")
  cat("  Players:", length(unique(bp$player_name)), "\n")
} else {
  cat("  No data returned\n")
}

## 2. Prop-Odds API
cat("\n=== Prop-Odds API ===\n")
pa_key <- Sys.getenv("PROP_ODDS_API_KEY", unset = "")
if (nzchar(pa_key)) {
  pa <- tryCatch(load_prop_odds_from_prop_odds_api(date = test_date), error = function(e) { cat("  ERROR:", e$message, "\n"); NULL })
  if (!is.null(pa) && nrow(pa) > 0) {
    cat("  SUCCESS:", nrow(pa), "rows\n")
  } else {
    cat("  No data returned\n")
  }
} else {
  cat("  PROP_ODDS_API_KEY not set — skipping\n")
}

## 3. SportsDataIO
cat("\n=== SportsDataIO ===\n")
sd_key <- Sys.getenv("SPORTSDATAIO_API_KEY", unset = "")
if (nzchar(sd_key)) {
  sd <- tryCatch(load_prop_odds_from_sportsdataio_api(date = test_date), error = function(e) { cat("  ERROR:", e$message, "\n"); NULL })
  if (!is.null(sd) && nrow(sd) > 0) {
    cat("  SUCCESS:", nrow(sd), "rows\n")
  } else {
    cat("  No data returned\n")
  }
} else {
  cat("  SPORTSDATAIO_API_KEY not set — skipping\n")
}

## 4. The Odds API historical
cat("\n=== Odds API (event-level) ===\n")
oa_key <- Sys.getenv("ODDS_API_KEY", unset = "")
if (!nzchar(oa_key) && exists("ODDS_API_KEY")) oa_key <- ODDS_API_KEY
if (nzchar(oa_key) && !is.na(oa_key)) {
  ## Check if historical endpoint works
  url <- sprintf(
    "https://api.the-odds-api.com/v4/historical/sports/basketball_nba/events?apiKey=%s&date=%sT12:00:00Z",
    oa_key, format(test_date, "%Y-%m-%d")
  )
  resp <- tryCatch(httr::GET(url, httr::timeout(15)), error = function(e) NULL)
  if (!is.null(resp)) {
    cat("  Status:", httr::status_code(resp), "\n")
    if (httr::status_code(resp) == 200) {
      payload <- tryCatch(jsonlite::fromJSON(httr::content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE), error = function(e) NULL)
      if (!is.null(payload)) {
        events <- payload$data %||% list()
        cat("  Historical events:", length(events), "\n")
        remaining <- resp$headers[["x-requests-remaining"]] %||% "?"
        cat("  API requests remaining:", remaining, "\n")
      }
    } else {
      body <- httr::content(resp, "text", encoding = "UTF-8")
      cat("  Response:", substr(body, 1, 200), "\n")
    }
  }
} else {
  cat("  ODDS_API_KEY not set — skipping\n")
}

## 5. Odds API archive (local files)
cat("\n=== Odds API Archive (local) ===\n")
arch <- tryCatch(load_prop_odds_from_odds_api_archive(date = test_date), error = function(e) NULL)
if (!is.null(arch) && nrow(arch) > 0) {
  cat("  SUCCESS:", nrow(arch), "rows\n")
} else {
  cat("  No local archive data for this date\n")
}

## 6. CSV
cat("\n=== CSV ===\n")
csv <- tryCatch(load_prop_odds_from_csv(date = test_date), error = function(e) NULL)
if (!is.null(csv) && nrow(csv) > 0) {
  cat("  SUCCESS:", nrow(csv), "rows\n")
} else {
  cat("  No CSV data\n")
}

cat("\n=== Summary ===\n")
cat("BettingPros is the most promising source for historical backfill\n")
cat("since it accepts a date parameter and requires no API key.\n")
