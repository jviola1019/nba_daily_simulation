#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  source("config.R")
  source(file.path("R", "blowout_model.R"))
})
if (!exists("%||%")) `%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

snap_path <- file.path("output", "latest_snapshot.rds")
props <- tibble::tibble()
if (file.exists(snap_path)) {
  snap <- tryCatch(readRDS(snap_path), error = function(e) NULL)
  if (is.list(snap)) props <- tibble::as_tibble(snap$props$rows %||% tibble::tibble())
}
damp <- suppressWarnings(as.numeric(props$blowout_damp %||% numeric()))
summary <- tibble::tibble(
  generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  prop_rows = as.integer(nrow(props)),
  rows_with_damp = as.integer(sum(is.finite(damp), na.rm = TRUE)),
  rows_positive_damp = as.integer(sum(is.finite(damp) & damp > 0, na.rm = TRUE)),
  max_damp = if (length(damp) > 0 && any(is.finite(damp))) max(damp, na.rm = TRUE) else NA_real_
)
dir.create("run_logs", recursive = TRUE, showWarnings = FALSE)
utils::write.csv(summary, file.path("run_logs", "audit_blowout_discount_fit.csv"), row.names = FALSE)
cat(sprintf("[audit_blowout_discount_fit] rows=%d positive=%d\n",
            summary$prop_rows[[1]], summary$rows_positive_damp[[1]]))
