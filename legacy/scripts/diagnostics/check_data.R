## Check backtest data composition
bt <- list.files("data/backtests", pattern = "walk_forward.*\\.csv$", full.names = TRUE)
cat("Backtest files:", length(bt), "\n")

for (f in bt) {
  df <- tryCatch(read.csv(f, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(df)) {
    cat(basename(f), ": ERROR\n")
    next
  }
  cat(basename(f), ":", nrow(df), "rows\n")
  if ("source" %in% names(df)) {
    src <- table(tolower(trimws(df[["source"]])))
    for (nm in names(src)) cat("  source:", nm, "=", src[[nm]], "\n")
  }
  if ("game_date" %in% names(df)) {
    dates <- as.Date(df[["game_date"]])
    real_sources <- c("odds_api", "bettingpros_scrape", "csv", "cache")
    if ("source" %in% names(df)) {
      real_mask <- tolower(trimws(df[["source"]])) %in% real_sources
      real_dates <- dates[real_mask]
      cat("  Real data date range:", as.character(min(real_dates, na.rm = TRUE)),
          "to", as.character(max(real_dates, na.rm = TRUE)), "\n")
      cat("  Real data unique dates:", length(unique(real_dates)), "\n")
      cat("  Real data rows:", sum(real_mask), "\n")
    }
    cat("  Total date range:", as.character(min(dates, na.rm = TRUE)),
        "to", as.character(max(dates, na.rm = TRUE)), "\n")
    cat("  Total unique dates:", length(unique(dates)), "\n")
  }
}

## Check prop line cache
cache_files <- list.files("data/cache", pattern = "prop_lines_.*\\.rds$")
cat("\nProp line cache files:", length(cache_files), "\n")
if (length(cache_files) > 0) {
  cat("  Files:", paste(head(sort(cache_files), 10), collapse = ", "))
  if (length(cache_files) > 10) cat("...(+", length(cache_files) - 10, "more)")
  cat("\n")
}
