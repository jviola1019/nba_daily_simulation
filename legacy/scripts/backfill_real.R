## Backfill REAL historical prop lines via BettingPros scraper
## Target: 45+ days of real data for proper calibration training

options(nba_sim.show_config = FALSE)
suppressPackageStartupMessages(library(dplyr))

source("config.R")
source("R/nba_utils.R")
source("R/prop_odds_api.R")

cache_dir <- file.path("data", "cache")
dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)

## Date range: from 45 days ago to yesterday
end_date   <- Sys.Date() - 1
start_date <- Sys.Date() - 50  # extra buffer

## Get existing real cache dates
existing <- list.files(cache_dir, pattern = "prop_lines_.*\\.rds$")
existing_dates <- as.Date(sub("prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", existing))

## Generate all dates to fill
all_dates <- seq.Date(start_date, end_date, by = 1)
## Skip dates we already have
need_dates <- all_dates[!all_dates %in% existing_dates]

cat("=== BettingPros Historical Backfill ===\n")
cat("Date range:", as.character(start_date), "to", as.character(end_date), "\n")
cat("Existing real cache files:", length(existing_dates), "\n")
cat("Dates to backfill:", length(need_dates), "\n\n")

success_count <- 0L
fail_count <- 0L
skip_count <- 0L

for (d in as.character(need_dates)) {
  d_date <- as.Date(d)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", d))

  ## Double-check file doesn't exist
  if (file.exists(cache_file)) {
    cat(d, ": SKIP (already cached)\n")
    skip_count <- skip_count + 1L
    next
  }

  cat(d, ": fetching... ")
  result <- tryCatch({
    props <- load_prop_odds_from_bettingpros(date = d_date)
    if (is.null(props) || !is.data.frame(props) || nrow(props) == 0) {
      cat("no data (no games?)\n")
      fail_count <- fail_count + 1L
      NULL
    } else {
      saveRDS(props, cache_file)
      cat(nrow(props), "rows from", paste(unique(props$bookmaker), collapse = ","), "\n")
      success_count <- success_count + 1L
      props
    }
  }, error = function(e) {
    cat("ERROR:", e$message, "\n")
    fail_count <<- fail_count + 1L
    NULL
  })

  ## Rate limiting: 1.5 second delay between requests to be respectful
  Sys.sleep(1.5)
}

cat("\n=== BACKFILL COMPLETE ===\n")
cat("Success:", success_count, "\n")
cat("Failed/No data:", fail_count, "\n")
cat("Skipped:", skip_count, "\n")

## Final count
all_cache <- list.files(cache_dir, pattern = "prop_lines_.*\\.rds$")
all_dates_final <- sort(as.Date(sub("prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", all_cache)))
cat("Total cache files:", length(all_cache), "\n")
cat("Date span:", as.character(min(all_dates_final)), "to", as.character(max(all_dates_final)),
    "(", as.numeric(max(all_dates_final) - min(all_dates_final)), "days )\n")
