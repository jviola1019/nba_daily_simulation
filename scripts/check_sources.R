## Check which prop cache files are synthetic vs real
cache_dir <- "data/cache"
files <- list.files(cache_dir, pattern = "prop_lines_.*\\.rds$", full.names = TRUE)
cat("Total cache files:", length(files), "\n\n")

synth_count <- 0L
real_count <- 0L
synth_dates <- character()
real_dates <- character()

for (f in sort(files)) {
  df <- tryCatch(readRDS(f), error = function(e) NULL)
  if (is.null(df) || !is.data.frame(df)) next
  dt <- sub(".*prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(f))

  sources <- if ("source" %in% names(df)) unique(tolower(trimws(df$source))) else character()
  bookmakers <- if ("bookmaker" %in% names(df)) unique(tolower(trimws(df$bookmaker))) else character()
  n <- nrow(df)

  is_synth <- any(sources %in% c("synthetic_historical", "synthetic")) ||
              any(bookmakers %in% c("synthetic"))

  if (is_synth) {
    synth_count <- synth_count + 1L
    synth_dates <- c(synth_dates, dt)
    cat(dt, ": SYNTHETIC (", n, "rows, sources:", paste(sources, collapse=","),
        "bookmakers:", paste(bookmakers, collapse=","), ")\n")
  } else {
    real_count <- real_count + 1L
    real_dates <- c(real_dates, dt)
    cat(dt, ": REAL (", n, "rows, sources:", paste(sources, collapse=","),
        "bookmakers:", paste(bookmakers, collapse=","), ")\n")
  }
}

cat("\nSummary:\n")
cat("  Synthetic:", synth_count, "files\n")
cat("  Real:", real_count, "files\n")
if (length(real_dates) > 0) {
  cat("  Real date range:", min(real_dates), "to", max(real_dates), "\n")
  cat("  Real date span:", as.numeric(as.Date(max(real_dates)) - as.Date(min(real_dates))), "days\n")
}
