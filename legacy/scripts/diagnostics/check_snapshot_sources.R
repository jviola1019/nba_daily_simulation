## Check snapshot sources
files <- list.files("data/snapshots", pattern = "simulation_results_.*\\.rds$", full.names = TRUE)
cat("Snapshot files:", length(files), "\n\n")
for (f in sort(files)[1:5]) {
  df <- tryCatch(readRDS(f), error = function(e) NULL)
  if (!is.null(df) && is.data.frame(df)) {
    dt <- sub(".*simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(f))
    sources <- if ("source" %in% names(df)) unique(df$source) else "NO SOURCE COL"
    cat(dt, ":", nrow(df), "rows, sources:", paste(sources, collapse = ", "), "\n")
  }
}
