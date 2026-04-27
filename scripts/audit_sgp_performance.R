#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  source("config.R")
  source(file.path("R", "sgp_engine.R"))
})
if (!exists("%||%")) `%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

snap_path <- file.path("output", "latest_snapshot.rds")
rows <- tibble::tibble()
if (file.exists(snap_path)) {
  snap <- tryCatch(readRDS(snap_path), error = function(e) NULL)
  if (is.list(snap)) rows <- tibble::as_tibble(snap$recommendations$rows_sgp %||% tibble::tibble())
}
summary <- tibble::tibble(
  generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  sgp_rows = as.integer(nrow(rows)),
  pct_joint_gt_book = if (nrow(rows) > 0 && all(c("joint_prob", "book_implied_prob") %in% names(rows))) {
    mean(suppressWarnings(as.numeric(rows$joint_prob)) > suppressWarnings(as.numeric(rows$book_implied_prob)), na.rm = TRUE)
  } else NA_real_,
  mean_edge_bps = if (nrow(rows) > 0 && "edge_vs_book" %in% names(rows)) {
    mean(suppressWarnings(as.numeric(rows$edge_vs_book)), na.rm = TRUE) * 10000
  } else NA_real_
)
dir.create("run_logs", recursive = TRUE, showWarnings = FALSE)
utils::write.csv(summary, file.path("run_logs", "audit_sgp_performance.csv"), row.names = FALSE)
cat(sprintf("[audit_sgp_performance] sgp_rows=%d mean_edge_bps=%.1f\n",
            summary$sgp_rows[[1]], summary$mean_edge_bps[[1]] %||% NA_real_))
