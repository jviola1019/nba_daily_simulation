#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  source("config.R")
  source(file.path("R", "late_news_detector.R"))
})
if (!exists("%||%")) `%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

snap_path <- file.path("output", "latest_snapshot.rds")
meta <- list()
if (file.exists(snap_path)) {
  snap <- tryCatch(readRDS(snap_path), error = function(e) NULL)
  if (is.list(snap)) meta <- snap$meta %||% list()
}
flips <- tibble::as_tibble(meta$late_news_flip_events %||% tibble::tibble())
summary <- tibble::tibble(
  generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  detector_enabled = isTRUE(get0("LATE_NEWS_DETECTOR_ENABLE") %||% FALSE),
  flip_events = as.integer(nrow(flips)),
  refresh_reason = as.character(meta$late_news_refresh_reason %||% NA_character_),
  minutes_to_tipoff_utc = suppressWarnings(as.numeric(meta$minutes_to_tipoff_utc %||% NA_real_))
)
dir.create("run_logs", recursive = TRUE, showWarnings = FALSE)
utils::write.csv(summary, file.path("run_logs", "audit_late_news_effectiveness.csv"), row.names = FALSE)
cat(sprintf("[audit_late_news_effectiveness] flips=%d reason=%s\n",
            summary$flip_events[[1]], summary$refresh_reason[[1]]))
