#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  source("config.R")
  source(file.path("R", "referee_ingestion.R"))
})
if (!exists("%||%")) `%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

priors <- tryCatch(fetch_nbastuffer_crew_priors(csv_file = REF_CREW_PRIOR_FILE), error = function(e) tibble::tibble())
summary <- tibble::tibble(
  generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  prior_rows = as.integer(nrow(priors)),
  sources_present = paste(unique(as.character(priors$source %||% character())), collapse = ","),
  mean_ft_multiplier = if (nrow(priors) > 0 && "ft_rate_multiplier" %in% names(priors)) {
    mean(suppressWarnings(as.numeric(priors$ft_rate_multiplier)), na.rm = TRUE)
  } else NA_real_
)
dir.create("run_logs", recursive = TRUE, showWarnings = FALSE)
utils::write.csv(summary, file.path("run_logs", "audit_referee_prior_calibration.csv"), row.names = FALSE)
cat(sprintf("[audit_referee_prior_calibration] prior_rows=%d\n", summary$prior_rows[[1]]))
