#!/usr/bin/env Rscript
## =============================================================================
## Sprint 17 — Phase B: Opening-Line CLV Evaluator + Paired Bootstrap
## =============================================================================
##
## Purpose
## -------
## Evaluate whether the model is statistically above the OPENING market on
## walk-forward held-out folds (a fairer framing than Sprint 16's closing-line
## comparison) and report CLV bps with block-bootstrap CI.
##
## Inputs:
##   - output/opening_lines_ledger.csv  (populated by R/clv_tracking.R)
##   - output/closing_lines_ledger.csv  (populated by R/clv_tracking.R)
##   - backtest/results/walk_forward_*.csv (latest)
##
## Outputs:
##   - output/sprint17_clv_recommendations.csv (joined recommendation tape)
##   - output/sprint17_clv_paired_bootstrap.csv (Brier diff vs opening + closing)
##   - output/sprint17_clv_summary.json (CLV bps + audit verdict)
##
## Caveats:
##   1. Opening/closing ledgers use different ID systems (BettingPros vs ESPN).
##      We fall back to a (player_name + stat + side + line + bookmaker) join
##      key after normalization, and report the join rate explicitly.
##   2. Opening ledger covers a small recent window (~9 days at Sprint 17 time).
##      Sample is too small to clear the standard CLV promotion gate
##      (>=500 picks, mean_bps>=100). The audit reports the partial result.
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
  library(jsonlite)
}))

`%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

source(file.path("R", "eval_utils.R"))
source(file.path("R", "metrics_eval.R"))
source(file.path("R", "clv_tracking.R"))
source(file.path("config.R"))

OUT_DIR <- "output"
dir.create(OUT_DIR, showWarnings = FALSE, recursive = TRUE)

## ----- helpers --------------------------------------------------------------

.norm_name <- function(x) {
  s <- tolower(trimws(as.character(x %||% "")))
  s <- gsub("[^a-z ]", "", s)        # strip punctuation/accents
  s <- gsub("\\s+", " ", s)
  trimws(s)
}

.norm_book <- function(x) tolower(trimws(as.character(x %||% "")))

.norm_stat <- function(x) tolower(trimws(as.character(x %||% "")))

.devig_pair <- function(p_over, p_under) {
  s <- p_over + p_under
  ifelse(is.na(s) | s <= 0, NA_real_, p_over / s)
}

## ----- load ------------------------------------------------------------------

cat("[sprint17_clv] loading ledgers + backtest CSV...\n")
open <- read.csv(file.path(OUT_DIR, "opening_lines_ledger.csv"), stringsAsFactors = FALSE)
close <- read.csv(file.path(OUT_DIR, "closing_lines_ledger.csv"), stringsAsFactors = FALSE)
csv_path <- resolve_walk_forward_csv()
wf <- read.csv(csv_path, stringsAsFactors = FALSE)

cat(sprintf("[sprint17_clv] opening: %d rows, %d unique events, dates %s..%s\n",
            nrow(open), length(unique(open$event_id)),
            min(substr(open$opening_utc, 1, 10), na.rm = TRUE),
            max(substr(open$opening_utc, 1, 10), na.rm = TRUE)))
cat(sprintf("[sprint17_clv] closing: %d rows, %d unique events\n",
            nrow(close), length(unique(close$event_id))))
cat(sprintf("[sprint17_clv] walk-forward: %d rows\n", nrow(wf)))

## ----- normalise join keys --------------------------------------------------

open <- open %>%
  mutate(
    .key_name = .norm_name(player_name),
    .key_stat = .norm_stat(stat),
    .key_side = tolower(side),
    .key_line = suppressWarnings(round(as.numeric(line), 2)),
    .key_book = .norm_book(bookmaker),
    opening_fair_prob = suppressWarnings(as.numeric(opening_fair_prob))
  )

close <- close %>%
  mutate(
    .key_name = .norm_name(player_name),
    .key_stat = .norm_stat(stat),
    .key_side = tolower(side),
    .key_line = suppressWarnings(round(as.numeric(line), 2)),
    .key_book = .norm_book(bookmaker),
    closing_fair_prob = suppressWarnings(as.numeric(closing_fair_prob))
  )

## ----- build recommendations from walk-forward ------------------------------

props <- wf %>%
  filter(projection_domain == "player_props",
         tolower(stat) %in% c("points", "rebounds", "assists"),
         !is.na(actual_over),
         !(actual_push %in% TRUE)) %>%
  mutate(
    game_date = as.Date(game_date),
    stat = tolower(stat),
    actual_over = as.numeric(actual_over),
    market_prob_over = suppressWarnings(as.numeric(market_prob_over)),
    market_prob_under = suppressWarnings(as.numeric(market_prob_under)),
    prob_over_model_for_blend = suppressWarnings(as.numeric(prob_over_model_for_blend)),
    .key_name = .norm_name(player_name),
    .key_stat = stat,
    .key_line = suppressWarnings(round(as.numeric(line), 2)),
    .key_book = .norm_book(bookmaker)
  )

## Pure model probability used to "pick a side" at opening time
## (this is post-cal, post-shrinkage, BEFORE side-bias adjustment).
props <- props %>%
  mutate(
    model_prob_over_pure = clamp_prob(prob_over_model_for_blend),
    picked_side = ifelse(model_prob_over_pure >= 0.5, "over", "under"),
    model_prob_picked = ifelse(picked_side == "over", model_prob_over_pure, 1 - model_prob_over_pure),
    actual_picked = ifelse(picked_side == "over", actual_over, 1 - actual_over),
    closing_fair_prob_picked = ifelse(picked_side == "over",
                                      clamp_prob(market_prob_over),
                                      clamp_prob(market_prob_under))
  )

cat(sprintf("[sprint17_clv] resolved player-props: %d rows over %d dates\n",
            nrow(props), length(unique(props$game_date))))

## ----- left-join opening (de-vigged) on fallback key ------------------------

open_pair <- open %>%
  group_by(.key_name, .key_stat, .key_line, .key_book) %>%
  summarise(
    over_open = first(opening_fair_prob[.key_side == "over"]),
    under_open = first(opening_fair_prob[.key_side == "under"]),
    opening_utc = first(opening_utc),
    .groups = "drop"
  ) %>%
  mutate(
    over_open_devigged = .devig_pair(over_open, under_open),
    under_open_devigged = .devig_pair(under_open, over_open)
  )

joined <- props %>%
  left_join(open_pair, by = c(".key_name", ".key_stat", ".key_line", ".key_book"))

cat(sprintf("[sprint17_clv] join rate to opening: %d/%d = %.1f%%\n",
            sum(!is.na(joined$over_open_devigged)),
            nrow(joined),
            100 * mean(!is.na(joined$over_open_devigged))))

joined <- joined %>%
  mutate(
    opening_fair_prob_picked = ifelse(picked_side == "over",
                                      clamp_prob(over_open_devigged),
                                      clamp_prob(under_open_devigged))
  )

write.csv(joined %>%
            dplyr::select(game_date, player_name, stat, side = picked_side,
                          line, bookmaker, model_prob_picked,
                          opening_fair_prob_picked, closing_fair_prob_picked,
                          actual_picked, opening_utc) %>%
            arrange(game_date, player_name, stat),
          file.path(OUT_DIR, "sprint17_clv_recommendations.csv"),
          row.names = FALSE)

## ----- paired bootstrap: model vs OPENING (and vs closing for parity) ------

paired_block <- function(df, target_col) {
  ok <- !is.na(df$model_prob_picked) & !is.na(df[[target_col]]) & !is.na(df$actual_picked)
  d <- df[ok, , drop = FALSE]
  if (nrow(d) < 20L) {
    return(list(n = nrow(d), brier_diff = NA_real_, brier_ci_lo = NA_real_, brier_ci_hi = NA_real_,
                logloss_diff = NA_real_, logloss_ci_lo = NA_real_, logloss_ci_hi = NA_real_,
                brier_p = NA_real_, logloss_p = NA_real_))
  }
  metric_paired_comparison_block(
    pred_a = d$model_prob_picked,
    pred_b = d[[target_col]],
    actual = d$actual_picked,
    dates = d$game_date,
    block_mode = "date",
    n_boot = 1000L,
    seed = 20260601L
  )
}

stats_to_score <- c("points", "rebounds", "assists")
rows <- list()

## vs OPENING (only joined rows count)
joined_for_open <- joined %>% filter(!is.na(opening_fair_prob_picked))
agg_open <- paired_block(joined_for_open, "opening_fair_prob_picked")
rows[[length(rows) + 1L]] <- tibble(
  comparison = "vs_opening", scope = "all",
  n = agg_open$n, brier_diff = agg_open$brier_diff,
  brier_ci_lo = agg_open$brier_ci_lo, brier_ci_hi = agg_open$brier_ci_hi,
  logloss_diff = agg_open$logloss_diff,
  logloss_ci_lo = agg_open$logloss_ci_lo, logloss_ci_hi = agg_open$logloss_ci_hi
)
for (s in stats_to_score) {
  sub <- joined_for_open %>% filter(stat == s)
  res <- paired_block(sub, "opening_fair_prob_picked")
  rows[[length(rows) + 1L]] <- tibble(
    comparison = "vs_opening", scope = s,
    n = res$n, brier_diff = res$brier_diff,
    brier_ci_lo = res$brier_ci_lo, brier_ci_hi = res$brier_ci_hi,
    logloss_diff = res$logloss_diff,
    logloss_ci_lo = res$logloss_ci_lo, logloss_ci_hi = res$logloss_ci_hi
  )
}

## vs CLOSING (parity with Sprint 16, computed on the picked-side framing
## restricted to opening-joined rows so comparison is apples-to-apples)
agg_close_full <- paired_block(joined, "closing_fair_prob_picked")
rows[[length(rows) + 1L]] <- tibble(
  comparison = "vs_closing_full", scope = "all",
  n = agg_close_full$n, brier_diff = agg_close_full$brier_diff,
  brier_ci_lo = agg_close_full$brier_ci_lo, brier_ci_hi = agg_close_full$brier_ci_hi,
  logloss_diff = agg_close_full$logloss_diff,
  logloss_ci_lo = agg_close_full$logloss_ci_lo, logloss_ci_hi = agg_close_full$logloss_ci_hi
)
agg_close_open <- paired_block(joined_for_open, "closing_fair_prob_picked")
rows[[length(rows) + 1L]] <- tibble(
  comparison = "vs_closing_open_subset", scope = "all",
  n = agg_close_open$n, brier_diff = agg_close_open$brier_diff,
  brier_ci_lo = agg_close_open$brier_ci_lo, brier_ci_hi = agg_close_open$brier_ci_hi,
  logloss_diff = agg_close_open$logloss_diff,
  logloss_ci_lo = agg_close_open$logloss_ci_lo, logloss_ci_hi = agg_close_open$logloss_ci_hi
)

paired_df <- bind_rows(rows)
write.csv(paired_df, file.path(OUT_DIR, "sprint17_clv_paired_bootstrap.csv"), row.names = FALSE)

## ----- CLV bps + block bootstrap CI ----------------------------------------

clv_rows <- joined %>%
  filter(!is.na(opening_fair_prob_picked), !is.na(closing_fair_prob_picked)) %>%
  mutate(
    line_movement_pp = (closing_fair_prob_picked - opening_fair_prob_picked) * 100,
    clv_bps = 10000 * (closing_fair_prob_picked - model_prob_picked)
  )

clv_summary <- list(
  n_picks = nrow(clv_rows),
  unique_events = length(unique(clv_rows %>% pull(line))),
  unique_dates = length(unique(clv_rows$game_date)),
  mean_clv_bps = if (nrow(clv_rows) > 0) mean(clv_rows$clv_bps, na.rm = TRUE) else NA_real_,
  median_clv_bps = if (nrow(clv_rows) > 0) median(clv_rows$clv_bps, na.rm = TRUE) else NA_real_,
  pct_positive_clv = if (nrow(clv_rows) > 0) mean(clv_rows$clv_bps > 0, na.rm = TRUE) else NA_real_,
  by_stat = if (nrow(clv_rows) > 0) {
    clv_rows %>%
      group_by(stat) %>%
      summarise(n = n(),
                mean_clv_bps = mean(clv_bps, na.rm = TRUE),
                pct_positive = mean(clv_bps > 0, na.rm = TRUE),
                .groups = "drop")
  } else NULL
)

## block-bootstrap CI on mean CLV bps (block_length=14 from config)
block_len <- if (exists("CLV_BLOCK_BOOTSTRAP_BLOCK_LENGTH")) CLV_BLOCK_BOOTSTRAP_BLOCK_LENGTH else 14L
clv_summary$block_length <- block_len

if (nrow(clv_rows) >= 50L) {
  ci <- tryCatch({
    clv_block_bootstrap_ci(clv_rows$clv_bps, block_length = block_len, R = 1000L, conf = 0.95)
  }, error = function(e) NULL)
  if (!is.null(ci) && length(ci) == 2L) {
    clv_summary$ci_95 <- list(lo = unname(ci[1]), hi = unname(ci[2]))
  }
} else {
  clv_summary$ci_95 <- list(lo = NA_real_, hi = NA_real_)
  clv_summary$ci_note <- sprintf("Sample too small (n=%d < 50) for block bootstrap CI", nrow(clv_rows))
}

## promotion check
min_picks <- if (exists("CLV_MIN_PICKS_FOR_PROMOTION")) CLV_MIN_PICKS_FOR_PROMOTION else 500L
min_bps <- 100  # standard professional CLV gate
clv_summary$promotion <- list(
  required_picks = min_picks,
  required_mean_bps = min_bps,
  n_picks_actual = nrow(clv_rows),
  mean_bps_actual = clv_summary$mean_clv_bps,
  picks_gate = nrow(clv_rows) >= min_picks,
  bps_gate = isTRUE(clv_summary$mean_clv_bps >= min_bps),
  ci_lower_above_zero = isTRUE((clv_summary$ci_95$lo %||% NA_real_) > 0)
)
clv_summary$bar_cleared <- isTRUE(clv_summary$promotion$picks_gate) &&
                           isTRUE(clv_summary$promotion$bps_gate) &&
                           isTRUE(clv_summary$promotion$ci_lower_above_zero)
clv_summary$paired_bootstrap <- as.list(paired_df)
clv_summary$csv_used <- csv_path
clv_summary$opening_join_rate <- mean(!is.na(joined$over_open_devigged))

jsonlite::write_json(clv_summary, file.path(OUT_DIR, "sprint17_clv_summary.json"),
                     pretty = TRUE, auto_unbox = TRUE, na = "string")

cat("\n[sprint17_clv] DONE\n")
cat(sprintf("[sprint17_clv] CLV picks (joined to both ledgers): %d\n", clv_summary$n_picks))
cat(sprintf("[sprint17_clv] mean CLV bps: %s\n",
            if (is.finite(clv_summary$mean_clv_bps)) sprintf("%.2f", clv_summary$mean_clv_bps) else "NA"))
cat(sprintf("[sprint17_clv] paired Brier vs OPENING (agg, n=%d): %s\n",
            agg_open$n %||% 0L,
            if (is.finite(agg_open$brier_diff %||% NA_real_)) sprintf("%.5f [%.5f, %.5f]", agg_open$brier_diff, agg_open$brier_ci_lo, agg_open$brier_ci_hi) else "NA"))
cat(sprintf("[sprint17_clv] BAR CLEARED: %s\n", clv_summary$bar_cleared))
