## Check cache file contents and sources
options(nba_sim.show_config = FALSE)
files <- list.files("data/cache", pattern = "prop_lines_.*\\.rds$", full.names = TRUE)
dates <- sort(sub(".*prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(files)))
cat("Cache dates:", length(dates), "\n")
cat("Range:", min(dates), "to", max(dates), "\n\n")

## Check a few sample files
for (d in c("2026-01-15", "2026-02-10", "2026-02-23")) {
  f <- files[grepl(d, files)]
  if (length(f) > 0) {
    df <- tryCatch(readRDS(f[1]), error = function(e) NULL)
    if (!is.null(df)) {
      cat(d, ":", nrow(df), "rows\n")
      if ("source" %in% names(df)) cat("  Sources:", paste(unique(df[["source"]]), collapse = ", "), "\n")
      if ("bookmaker" %in% names(df)) cat("  Books:", paste(unique(df[["bookmaker"]]), collapse = ", "), "\n")
      cat("\n")
    }
  }
}

## Check for any synthetic data remaining
synth_count <- 0
for (f in files) {
  df <- tryCatch(readRDS(f), error = function(e) NULL)
  if (!is.null(df) && is.data.frame(df)) {
    if ("source" %in% names(df)) {
      if (any(grepl("synth", tolower(df[["source"]])))) {
        synth_count <- synth_count + 1
        cat("SYNTHETIC FOUND:", basename(f), "\n")
      }
    }
  }
}
cat("Synthetic files found:", synth_count, "\n")
