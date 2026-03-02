#!/usr/bin/env Rscript
## =============================================================================
## Live vs Pregame Prop Comparison
## =============================================================================
## Joins live-loop prop snapshots (run_logs/live_props/) against resolved
## pregame backtest (backtest/results/walk_forward_*.csv) to compare:
##   1. Probability accuracy (Brier, logloss) live vs pregame
##   2. EV directional agreement (same side? conflicting?)
##   3. Delta-prob distribution (live − pregame)
##
## Usage:
##   Rscript scripts/audit_live_vs_pregame.R
##
## Requires:
##   - LIVE_PROP_LOG_ENABLE=TRUE to have accumulated data in run_logs/live_props/
##   - At least one resolved walk-forward backtest CSV
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(readr)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

cat("=== Live vs Pregame Prop Comparison ===\n\n")

## ---------------------------------------------------------------------------
## 1. Load live prop logs
## ---------------------------------------------------------------------------
live_dir <- file.path("run_logs", "live_props")
if (!dir.exists(live_dir)) {
  cat("No live prop log directory found at:", live_dir, "\n")
  cat("Enable LIVE_PROP_LOG_ENABLE=TRUE and run live loop to accumulate data.\n")
  quit(save = "no", status = 0)
}

live_files <- list.files(live_dir, pattern = "^live_props_.*\\.csv$", full.names = TRUE)
if (length(live_files) == 0) {
  cat("No live prop log files found in:", live_dir, "\n")
  cat("Enable LIVE_PROP_LOG_ENABLE=TRUE and run live loop to accumulate data.\n")
  quit(save = "no", status = 0)
}

cat(sprintf("Found %d live prop log file(s)\n", length(live_files)))

live_all <- tryCatch(
  bind_rows(lapply(live_files, function(f) {
    tryCatch(read_csv(f, show_col_types = FALSE), error = function(e) tibble())
  })),
  error = function(e) tibble()
)
if (nrow(live_all) == 0) {
  cat("All live prop log files are empty.\n")
  quit(save = "no", status = 0)
}

cat(sprintf("Loaded %d live prop log rows across %d dates\n",
            nrow(live_all),
            dplyr::n_distinct(live_all$game_date_log %||% NA_character_)))

## ---------------------------------------------------------------------------
## 2. Load latest pregame backtest
## ---------------------------------------------------------------------------
bt_dir <- file.path("backtest", "results")
bt_files <- list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
if (length(bt_files) == 0) {
  cat("No walk-forward backtest CSV found.\n")
  quit(save = "no", status = 0)
}
bt_file <- bt_files[which.max(file.size(bt_files))]  # largest = most data
cat(sprintf("Using backtest: %s\n", basename(bt_file)))

bt <- tryCatch(read_csv(bt_file, show_col_types = FALSE), error = function(e) tibble())
if (nrow(bt) == 0) {
  cat("Backtest file is empty.\n")
  quit(save = "no", status = 0)
}

## Filter to resolved rows only (has actual_over)
if (!"actual_over" %in% names(bt)) {
  cat("Backtest has no actual_over column.\n")
  quit(save = "no", status = 0)
}
bt_resolved <- bt %>% filter(!is.na(actual_over))
cat(sprintf("Backtest: %d total rows, %d resolved\n", nrow(bt), nrow(bt_resolved)))

## ---------------------------------------------------------------------------
## 3. Normalize and join
## ---------------------------------------------------------------------------
## Live props key: player_name + stat_type + line + game_date
## Backtest key:   player_name + stat     + line + game_date

## Normalize live log column names
live_norm <- live_all %>%
  mutate(
    .player = tolower(trimws(as.character(player_name %||% NA_character_))),
    .stat   = tolower(trimws(as.character(
      if ("stat_type" %in% names(.)) stat_type
      else if ("stat" %in% names(.)) stat
      else NA_character_
    ))),
    .line   = suppressWarnings(as.numeric(line)),
    .date   = as.character(game_date_log %||% NA_character_),
    live_prob_over  = suppressWarnings(as.numeric(
      if ("prob_over_recal" %in% names(.)) prob_over_recal
      else if ("prob_over" %in% names(.)) prob_over
      else NA_real_
    )),
    live_ev_over  = suppressWarnings(as.numeric(if ("ev_over" %in% names(.)) ev_over else NA_real_)),
    live_ev_under = suppressWarnings(as.numeric(if ("ev_under" %in% names(.)) ev_under else NA_real_))
  ) %>%
  filter(!is.na(.player), !is.na(.stat), !is.na(.line), !is.na(.date))

## Take last live snapshot per prop (highest logged_at_utc)
if ("logged_at_utc" %in% names(live_norm)) {
  live_norm <- live_norm %>%
    group_by(.player, .stat, .line, .date) %>%
    slice_max(order_by = logged_at_utc, n = 1, with_ties = FALSE) %>%
    ungroup()
}

## Normalize backtest
bt_norm <- bt_resolved %>%
  mutate(
    .player = tolower(trimws(as.character(player_name %||% NA_character_))),
    .stat   = tolower(trimws(as.character(stat %||% NA_character_))),
    .line   = suppressWarnings(as.numeric(line)),
    .date   = as.character(game_date %||% NA_character_),
    pregame_prob_over = suppressWarnings(as.numeric(prob_over_recal %||% blended_prob_over %||% NA_real_)),
    pregame_ev_over   = suppressWarnings(as.numeric(ev_over %||% NA_real_)),
    pregame_ev_under  = suppressWarnings(as.numeric(ev_under %||% NA_real_)),
    .actual_over      = suppressWarnings(as.numeric(actual_over))
  ) %>%
  filter(!is.na(.player), !is.na(.stat), !is.na(.line), !is.na(.date)) %>%
  distinct(.player, .stat, .line, .date, .keep_all = TRUE)

## Join
joined <- inner_join(
  live_norm %>% dplyr::select(.player, .stat, .line, .date, live_prob_over, live_ev_over, live_ev_under),
  bt_norm   %>% dplyr::select(.player, .stat, .line, .date, pregame_prob_over, pregame_ev_over, pregame_ev_under, .actual_over),
  by = c(".player", ".stat", ".line", ".date")
)

cat(sprintf("\nJoined: %d matched prop rows (live ∩ pregame resolved)\n", nrow(joined)))

if (nrow(joined) == 0) {
  cat("No matching props found between live logs and pregame backtest.\n")
  cat("This is expected if live logging has not yet accumulated data for resolved games.\n")
  quit(save = "no", status = 0)
}

## ---------------------------------------------------------------------------
## 4. Scoring comparison
## ---------------------------------------------------------------------------
clamp <- function(x, lo = 1e-6, hi = 1 - 1e-6) pmin(pmax(x, lo), hi)

scored <- joined %>%
  filter(!is.na(live_prob_over), !is.na(pregame_prob_over), !is.na(.actual_over)) %>%
  mutate(
    live_brier    = (clamp(live_prob_over) - .actual_over)^2,
    pregame_brier = (clamp(pregame_prob_over) - .actual_over)^2,
    live_ll       = -(.actual_over * log(clamp(live_prob_over)) + (1 - .actual_over) * log(1 - clamp(live_prob_over))),
    pregame_ll    = -(.actual_over * log(clamp(pregame_prob_over)) + (1 - .actual_over) * log(1 - clamp(pregame_prob_over))),
    delta_prob    = live_prob_over - pregame_prob_over,
    live_side     = ifelse(live_ev_over > live_ev_under, "over", "under"),
    pregame_side  = ifelse(pregame_ev_over > pregame_ev_under, "over", "under"),
    side_agree    = (live_side == pregame_side)
  )

cat("\n--- Overall Scoring ---\n")
cat(sprintf("  Matched scored rows: %d\n", nrow(scored)))
cat(sprintf("  Live    Brier: %.4f  |  LogLoss: %.4f\n",
            mean(scored$live_brier, na.rm = TRUE),
            mean(scored$live_ll, na.rm = TRUE)))
cat(sprintf("  Pregame Brier: %.4f  |  LogLoss: %.4f\n",
            mean(scored$pregame_brier, na.rm = TRUE),
            mean(scored$pregame_ll, na.rm = TRUE)))
cat(sprintf("  Delta Brier (live - pregame): %.4f\n",
            mean(scored$live_brier, na.rm = TRUE) - mean(scored$pregame_brier, na.rm = TRUE)))
cat(sprintf("  Mean |delta_prob|: %.4f\n", mean(abs(scored$delta_prob), na.rm = TRUE)))
cat(sprintf("  Side agreement: %.1f%% (%d/%d)\n",
            100 * mean(scored$side_agree, na.rm = TRUE),
            sum(scored$side_agree, na.rm = TRUE),
            sum(!is.na(scored$side_agree))))

## By stat
cat("\n--- By Stat Type ---\n")
by_stat <- scored %>%
  group_by(.stat) %>%
  summarise(
    n = n(),
    live_brier    = round(mean(live_brier, na.rm = TRUE), 4),
    pregame_brier = round(mean(pregame_brier, na.rm = TRUE), 4),
    delta_brier   = round(mean(live_brier, na.rm = TRUE) - mean(pregame_brier, na.rm = TRUE), 4),
    mean_abs_dp   = round(mean(abs(delta_prob), na.rm = TRUE), 4),
    side_agree_pct = round(100 * mean(side_agree, na.rm = TRUE), 1),
    .groups = "drop"
  )
print(as.data.frame(by_stat))

## ---------------------------------------------------------------------------
## 5. Write outputs
## ---------------------------------------------------------------------------
out_dir <- "output"
if (!dir.exists(out_dir)) dir.create(out_dir, recursive = TRUE)

write_csv(scored, file.path(out_dir, "audit_live_vs_pregame_latest.csv"))
write_csv(by_stat, file.path(out_dir, "audit_live_vs_pregame_by_stat_latest.csv"))

cat(sprintf("\nOutputs written to:\n  %s\n  %s\n",
            file.path(out_dir, "audit_live_vs_pregame_latest.csv"),
            file.path(out_dir, "audit_live_vs_pregame_by_stat_latest.csv")))
cat("\nDone.\n")
