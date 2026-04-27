#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  source("config.R")
  source(file.path("R", "clv_tracking.R"))
})
if (!exists("%||%")) `%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

dir.create("output", recursive = TRUE, showWarnings = FALSE)
dir.create("run_logs", recursive = TRUE, showWarnings = FALSE)

res <- clv_audit(log_file = CLV_LOG_FILE)
summary_path <- file.path("output", "clv_summary.json")
payload <- list(
  generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  log_file = CLV_LOG_FILE,
  overall = res$overall,
  by_track_stat_side = res$rows
)
if (requireNamespace("jsonlite", quietly = TRUE)) {
  jsonlite::write_json(payload, summary_path, pretty = TRUE, auto_unbox = TRUE, na = "null")
}
utils::write.csv(res$rows, file.path("run_logs", "audit_clv_by_slice.csv"), row.names = FALSE)
cat(sprintf("[audit_clv] rows=%d overall_n=%d promotion=%s\n",
            nrow(res$rows), as.integer(res$overall$n[[1]] %||% 0L),
            as.character(isTRUE(res$overall$promotion_ok[[1]]))))
