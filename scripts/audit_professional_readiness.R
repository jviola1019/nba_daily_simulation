#!/usr/bin/env Rscript

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!file.exists("config.R") && file.exists("../config.R")) setwd("..")
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

options(nba_sim.show_config = FALSE)
source("config.R")
source(file.path("R", "market_governance.R"))

output_dir <- if (exists("OUTPUT_DIR")) as.character(OUTPUT_DIR) else "output"
dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

bt_file <- NA_character_
if (exists("SEASON_BACKTEST_RESULTS_DIR")) {
  files <- list.files(SEASON_BACKTEST_RESULTS_DIR, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) > 0L) {
    info <- file.info(files)
    bt_file <- files[order(info$mtime, decreasing = TRUE)][[1]]
  }
}
if (is.na(bt_file) || !nzchar(bt_file) || !file.exists(bt_file)) {
  stop("No walk_forward backtest CSV found for professional readiness audit.")
}

bt <- utils::read.csv(bt_file, stringsAsFactors = FALSE)
art <- write_market_governance_artifacts(
  bt = bt,
  player_props = tibble::tibble(),
  output_dir = output_dir,
  clv_log_file = if (exists("CLV_LOG_FILE")) as.character(CLV_LOG_FILE) else file.path("run_logs", "clv_log.csv")
)
gate <- market_governance_gate(art)
readiness <- tibble::as_tibble(art$readiness %||% tibble())
candidates <- tibble::as_tibble(art$candidates %||% tibble())

verdict <- readiness$value[readiness$metric == "professional_readiness"] %||% "NO"
best <- readiness$value[readiness$metric == "best_candidate"] %||% "unavailable"
cat(sprintf("[audit_professional_readiness] backtest=%s rows=%d verdict=%s best_candidate=%s gate_ok=%s\n",
            bt_file, nrow(bt), verdict, best, isTRUE(gate$ok)))
if (!isTRUE(gate$ok)) {
  cat(sprintf("[audit_professional_readiness] blockers=%s\n", paste(gate$reasons %||% character(), collapse = " | ")))
}
if (nrow(candidates) > 0L) {
  cat("[audit_professional_readiness] candidates:\n")
  print(candidates[, intersect(c("candidate", "n", "model_brier", "market_brier", "delta", "model_logloss", "market_logloss", "brier_skill_vs_market", "professional_ready"), names(candidates)), drop = FALSE])
}

quit(status = 0L)
