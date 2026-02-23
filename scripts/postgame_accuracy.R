#!/usr/bin/env Rscript
## =============================================================================
## Postgame Accuracy Resolver
## =============================================================================
## Usage:
##   Rscript scripts/postgame_accuracy.R --date=2026-02-19
##   Rscript scripts/postgame_accuracy.R --date=2026-02-19 --force
## =============================================================================

args <- commandArgs(trailingOnly = TRUE)
`%||%` <- function(x, y) if (!is.null(x)) x else y

.flag_value <- function(flag, default = NULL) {
  hit <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^--", flag, "="), "", hit[1])
}

.has_flag <- function(flag) {
  any(args == paste0("--", flag))
}

source("config.R")
tryCatch(source(file.path("R", "espn_scoreboard.R")), error = function(e) NULL)
tryCatch(source(file.path("R", "nba_utils.R")), error = function(e) NULL)
source("NBAsimulation.R")
source("NBAmarket.R")
source(file.path("R", "postgame_accuracy.R"))

date_arg <- .flag_value("date", NA_character_)
run_date <- suppressWarnings(as.Date(date_arg))
if (is.na(run_date)) {
  if (exists("get_active_slate_date_et", mode = "function")) {
    run_date <- tryCatch(as.Date(get_active_slate_date_et()), error = function(e) as.Date(Sys.Date() - 1L))
  } else {
    run_date <- as.Date(Sys.Date() - 1L)
  }
}
if (is.na(run_date)) stop("Invalid run date. Use --date=YYYY-MM-DD.")

output_dir <- OUTPUT_DIR %||% "output"
force_resolve <- .has_flag("force")
keep_history <- tolower(Sys.getenv("KEEP_HISTORY", unset = "false")) %in% c("1", "true", "yes")
history_retention <- suppressWarnings(as.integer(Sys.getenv("HISTORY_RETENTION", unset = "200")))
if (is.na(history_retention) || history_retention < 1L) history_retention <- 200L

cat("\n=================================================================\n")
cat("  POSTGAME ACCURACY\n")
cat("=================================================================\n")
cat(sprintf("  Run date:            %s\n", as.character(run_date)))
cat(sprintf("  Output dir:          %s\n", output_dir))
cat(sprintf("  Force resolve:       %s\n", ifelse(force_resolve, "YES", "NO")))
cat(sprintf("  KEEP_HISTORY:        %s\n", ifelse(keep_history, "TRUE", "FALSE")))
cat(sprintf("  HISTORY_RETENTION:   %d\n", as.integer(history_retention)))
cat("=================================================================\n\n")

payload <- postgame_run_for_date(
  run_date = run_date,
  output_dir = output_dir,
  keep_history = keep_history,
  history_retention = history_retention,
  force_resolve = force_resolve
)

summary_tbl <- payload$summary %||% data.frame()
meta_row <- if (is.data.frame(summary_tbl) && nrow(summary_tbl) > 0) {
  summary_tbl[summary_tbl$scope == "meta", , drop = FALSE]
} else {
  data.frame()
}
resolved_rows <- if (nrow(meta_row) > 0 && "resolved_rows" %in% names(meta_row)) as.integer(meta_row$resolved_rows[[1]]) else NA_integer_
total_rows <- if (nrow(meta_row) > 0 && "rows" %in% names(meta_row)) as.integer(meta_row$rows[[1]]) else NA_integer_

cat(sprintf("  Status:              %s\n", as.character(payload$status %||% "unavailable")))
cat(sprintf("  Message:             %s\n", as.character(payload$message %||% "")))
cat(sprintf("  Games final:         %s/%s\n",
            ifelse(is.na(resolved_rows), "NA", as.character(resolved_rows)),
            ifelse(is.na(total_rows), "NA", as.character(total_rows))))
cat(sprintf("  Low accuracy:        %s\n", ifelse(isTRUE(payload$low_accuracy), "TRUE", "FALSE")))
cat(sprintf("  Summary rows:        %d\n", as.integer(nrow(summary_tbl))))
cat(sprintf("  Accuracy CSV:        %s\n", file.path(output_dir, "accuracy", "accuracy_latest.csv")))
cat(sprintf("  Summary CSV:         %s\n", file.path(output_dir, "accuracy", "accuracy_summary_latest.csv")))
cat(sprintf("  Context log:         %s\n", file.path(output_dir, "accuracy", "accuracy_context_latest.txt")))
cat("\nDone.\n")
