#!/usr/bin/env Rscript
## =============================================================================
## Model Shootout Driver
## =============================================================================
##
## Runs the V1 shootout harness defined in R/cv_walkforward.R::run_model_shootout
## over a walk-forward backtest window. For each stat × fold, fits all four
## model wrappers on the same train set and predicts on the same test set, then
## pivots the long per-row output wide and feeds it through
## R/metrics_eval.R::evaluate_multi_model.
##
## Outputs (under run_logs/):
##   model_shootout_<YYYYMMDD>_per_row.csv        one row per (fold, stat, model, prop)
##   model_shootout_<YYYYMMDD>_per_model.csv      Brier/LogLoss/ECE/CalSlope per (stat, model)
##   model_shootout_<YYYYMMDD>_comparisons.csv    paired bootstrap comparisons per stat
##   model_shootout_<YYYYMMDD>.md                 short summary with winners per stat
##
## Usage:
##   Rscript scripts/run_model_shootout.R
##   Rscript scripts/run_model_shootout.R --backtest=backtest/results/walk_forward_X.csv
##   Rscript scripts/run_model_shootout.R --stats=points,rebounds,assists
##
## =============================================================================

suppressPackageStartupMessages({
  options(nba_sim.show_config = FALSE)
  source("config.R")
  source("R/nba_utils.R")
  source("R/metrics_eval.R")
  source("R/cv_walkforward.R")
  source("R/models/model_interface.R")
  source("R/models/model_negbin_copula.R")
  source("R/models/model_glm.R")
  source("R/models/model_gbm.R")
  source("R/models/model_xgboost.R")
})

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

## ---------------------------------------------------------------------------
## CLI parsing
## ---------------------------------------------------------------------------
.parse_args <- function(argv) {
  out <- list(
    backtest = NULL,
    stats = c("points", "rebounds", "assists"),
    initial_window_days = 30L,
    assess_window_days = 14L,
    step_days = 7L,
    out_dir = file.path("run_logs")
  )
  for (a in argv) {
    if (startsWith(a, "--backtest=")) {
      out$backtest <- sub("^--backtest=", "", a)
    } else if (startsWith(a, "--stats=")) {
      out$stats <- trimws(strsplit(sub("^--stats=", "", a), ",")[[1]])
    } else if (startsWith(a, "--initial=")) {
      out$initial_window_days <- as.integer(sub("^--initial=", "", a))
    } else if (startsWith(a, "--assess=")) {
      out$assess_window_days <- as.integer(sub("^--assess=", "", a))
    } else if (startsWith(a, "--step=")) {
      out$step_days <- as.integer(sub("^--step=", "", a))
    } else if (startsWith(a, "--out=")) {
      out$out_dir <- sub("^--out=", "", a)
    }
  }
  out
}

.latest_backtest <- function() {
  files <- list.files("backtest/results", pattern = "^walk_forward_.*\\.csv$",
                      full.names = TRUE)
  if (length(files) == 0) stop("No walk_forward_*.csv found in backtest/results")
  info <- file.info(files)
  files[which.max(info$mtime)]
}

args <- .parse_args(commandArgs(trailingOnly = TRUE))
if (is.null(args$backtest)) args$backtest <- .latest_backtest()

cat(sprintf("[shootout] backtest=%s\n", args$backtest))
cat(sprintf("[shootout] stats=%s\n", paste(args$stats, collapse = ",")))
cat(sprintf("[shootout] folds: initial=%d assess=%d step=%d (days)\n",
            args$initial_window_days, args$assess_window_days, args$step_days))

dir.create(args$out_dir, recursive = TRUE, showWarnings = FALSE)

## ---------------------------------------------------------------------------
## Load backtest, filter to stats of interest
## ---------------------------------------------------------------------------
bt <- suppressWarnings(read.csv(args$backtest, stringsAsFactors = FALSE))
.id_cols <- c("player_id", "game_id", "event_id", "home_team", "away_team",
              "bookmaker", "source", "player_name")
for (cc in intersect(.id_cols, names(bt))) bt[[cc]] <- as.character(bt[[cc]])
bt$game_date <- suppressWarnings(as.Date(bt$game_date))
bt <- bt[is.finite(bt$game_date), , drop = FALSE]
bt <- bt[tolower(bt$stat) %in% tolower(args$stats), , drop = FALSE]
cat(sprintf("[shootout] backtest rows (after stat filter): %d\n", nrow(bt)))

## ---------------------------------------------------------------------------
## Define models and run shootout
## ---------------------------------------------------------------------------
models <- list(
  negbin_copula = list(fit = fit_model_negbin_copula,
                       predict = predict_prob_over_negbin_copula),
  glm           = list(fit = fit_model_glm,
                       predict = predict_prob_over_glm),
  gbm           = list(fit = fit_model_gbm,
                       predict = predict_prob_over_gbm),
  xgboost       = list(fit = fit_model_xgboost,
                       predict = predict_prob_over_xgboost)
)

per_row <- run_model_shootout(
  backtest_df = bt,
  stats = tolower(args$stats),
  models = models,
  initial_window_days = args$initial_window_days,
  assess_window_days = args$assess_window_days,
  step_days = args$step_days,
  log_fn = function(msg) cat(sprintf("%s\n", msg))
)
cat(sprintf("[shootout] per-row rows: %d\n", nrow(per_row)))
if (nrow(per_row) == 0L) {
  stop("Shootout produced zero rows — check backtest coverage / window size")
}

date_tag <- format(Sys.Date(), "%Y%m%d")
per_row_path <- file.path(args$out_dir, sprintf("model_shootout_%s_per_row.csv", date_tag))
write.csv(per_row, per_row_path, row.names = FALSE)
cat(sprintf("[shootout] wrote %s\n", per_row_path))

## ---------------------------------------------------------------------------
## Pivot wide per stat and evaluate via metrics_eval::evaluate_multi_model
## ---------------------------------------------------------------------------
per_model_rows <- list()
comparison_rows <- list()

for (stat in unique(per_row$stat)) {
  stat_rows <- per_row[per_row$stat == stat, , drop = FALSE]
  if (nrow(stat_rows) == 0L) next

  ## Wide pivot: key = (fold, game_date, player_id, line) plus market_prob_over
  key_cols <- c("fold", "game_date", "player_id", "line")
  wide <- stat_rows %>%
    dplyr::select(dplyr::all_of(key_cols), market_prob_over, actual_over,
                  model, prob_over_model) %>%
    tidyr::pivot_wider(names_from = model, values_from = prob_over_model,
                       values_fn = mean)

  model_cols_present <- intersect(names(wide), names(models))
  if (length(model_cols_present) == 0L) next
  wide$market <- wide$market_prob_over

  res <- evaluate_multi_model(
    wide,
    actual_col = "actual_over",
    model_cols = c(model_cols_present, "market"),
    n_bins = 10L,
    n_boot = 500L
  )
  pm <- res$per_model
  if (nrow(pm) > 0L) {
    pm$stat <- stat
    per_model_rows[[length(per_model_rows) + 1L]] <- pm
  }
  cm <- res$comparisons
  if (nrow(cm) > 0L) {
    cm$stat <- stat
    comparison_rows[[length(comparison_rows) + 1L]] <- cm
  }
}

per_model_df <- if (length(per_model_rows) > 0L) dplyr::bind_rows(per_model_rows) else tibble::tibble()
comparison_df <- if (length(comparison_rows) > 0L) dplyr::bind_rows(comparison_rows) else tibble::tibble()

per_model_path <- file.path(args$out_dir, sprintf("model_shootout_%s_per_model.csv", date_tag))
comparisons_path <- file.path(args$out_dir, sprintf("model_shootout_%s_comparisons.csv", date_tag))
write.csv(per_model_df, per_model_path, row.names = FALSE)
write.csv(comparison_df, comparisons_path, row.names = FALSE)
cat(sprintf("[shootout] wrote %s (%d rows)\n", per_model_path, nrow(per_model_df)))
cat(sprintf("[shootout] wrote %s (%d rows)\n", comparisons_path, nrow(comparison_df)))

## ---------------------------------------------------------------------------
## Selection rule (plan 3c): per stat, pick model with lowest logloss that also
## passes cal_slope ∈ [0.75, 1.25] AND BSS > 0 vs market — else fall back to
## negbin_copula.
## ---------------------------------------------------------------------------
.select_winner <- function(per_model_df, stat) {
  rows <- per_model_df[per_model_df$stat == stat, , drop = FALSE]
  if (nrow(rows) == 0L) return("negbin_copula")
  market_brier <- suppressWarnings(rows$brier[rows$model == "market"][1])
  if (!is.finite(market_brier)) market_brier <- NA_real_

  cand <- rows[rows$model != "market", , drop = FALSE]
  ## BSS vs market = 1 - model_brier/market_brier > 0 ⇔ model_brier < market_brier
  ok <- is.finite(cand$logloss) & is.finite(cand$brier) & is.finite(cand$cal_slope) &
    cand$cal_slope >= 0.75 & cand$cal_slope <= 1.25 &
    (if (is.finite(market_brier)) cand$brier < market_brier else TRUE)
  elig <- cand[ok, , drop = FALSE]
  if (nrow(elig) == 0L) return("negbin_copula")
  elig$model[which.min(elig$logloss)]
}

winners <- sapply(unique(args$stats), function(s) .select_winner(per_model_df, s))

summary_md_path <- file.path(args$out_dir, sprintf("model_shootout_%s.md", date_tag))
md_lines <- c(
  sprintf("# Model Shootout — %s", format(Sys.Date())),
  "",
  sprintf("**Backtest:** `%s`", args$backtest),
  sprintf("**Rows after stat filter:** %d", nrow(bt)),
  sprintf("**Folds:** initial=%d assess=%d step=%d days",
          args$initial_window_days, args$assess_window_days, args$step_days),
  "",
  "## Winners (per stat)",
  ""
)
for (s in names(winners)) {
  md_lines <- c(md_lines, sprintf("- **%s:** %s", s, winners[[s]]))
}
md_lines <- c(md_lines, "", "## Per-model metrics", "")
if (nrow(per_model_df) > 0L) {
  md_lines <- c(
    md_lines,
    "| stat | model | n | logloss | brier | ece | cal_slope |",
    "|---|---|---:|---:|---:|---:|---:|"
  )
  for (i in seq_len(nrow(per_model_df))) {
    md_lines <- c(md_lines, sprintf(
      "| %s | %s | %d | %.4f | %.4f | %.4f | %.3f |",
      per_model_df$stat[i], per_model_df$model[i], per_model_df$n[i],
      per_model_df$logloss[i], per_model_df$brier[i],
      per_model_df$ece[i], per_model_df$cal_slope[i]
    ))
  }
}
writeLines(md_lines, summary_md_path)
cat(sprintf("[shootout] wrote %s\n", summary_md_path))

cat("[shootout] DONE\n")
