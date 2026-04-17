## =============================================================================
## Model Shootout — Common Interface
## =============================================================================
##
## All shootout model wrappers implement:
##
##   fit(train_df, stat, ...) -> model object
##   predict_prob_over(model, newdata) -> numeric vector in [0,1], one per row
##
## Optional (deferred to V2 when full distributional refit lands):
##   predict_distribution(model, newdata) -> tibble(mean, shape)
##
## V1 scope (2026 playoffs): wrappers operate on backtest CSV rows produced by
## backtest_archive.R. The backtest CSV already carries model/market prob_over,
## line, projected_minutes, n_games, and context_* features. Each wrapper learns
## a mapping from these features to the binary target `actual_over` on the
## training fold, then predicts prob_over on the test fold.
##
## The NegBin+copula wrapper is pass-through on prob_over (preserves current
## production behavior). GLM/GBM/XGBoost wrappers learn residual corrections.
##
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

## Shared feature set used by all classifier-style wrappers.
## Keep deliberately small and stable; every column must exist in the backtest
## CSV produced by R/backtest_archive.R::build_backtest_csv_from_snapshots.
SHOOTOUT_FEATURE_COLS <- c(
  "prob_over",              ## raw NegBin+copula model prob_over
  "market_prob_over",       ## devigged market
  "line",                   ## prop line
  "projected_minutes",      ## minutes projection
  "n_games",                ## sample size used by dynamic shrinkage
  "context_point_diff",     ## model-expected margin
  "context_total_points",   ## model-expected total
  "context_rest_days",      ## days rest
  "context_minutes_recent_mean"  ## recent minutes form
)

## Build a clean design frame for fitting / predicting. Guarantees:
## - stat column as character
## - every SHOOTOUT_FEATURE_COLS column exists (fills missing with 0)
## - actual_over coerced to 0/1 numeric (NA rows kept for predict, dropped for fit)
## - drops rows where prob_over or market_prob_over is NA (no useful signal)
.shootout_prep_frame <- function(df, require_target = FALSE) {
  if (!is.data.frame(df)) stop(".shootout_prep_frame: df is not a data.frame")
  out <- tibble::as_tibble(df)
  if (!"stat" %in% names(out)) stop(".shootout_prep_frame: missing `stat` column")
  out$stat <- as.character(out$stat)

  ## Coerce prob/market to numeric first so we can drop rows missing either
  ## signal BEFORE zero-filling the auxiliary feature columns.
  if (!"prob_over" %in% names(out)) out$prob_over <- NA_real_
  if (!"market_prob_over" %in% names(out)) out$market_prob_over <- NA_real_
  out$prob_over <- suppressWarnings(as.numeric(out$prob_over))
  out$market_prob_over <- suppressWarnings(as.numeric(out$market_prob_over))
  keep <- is.finite(out$prob_over) & is.finite(out$market_prob_over)
  out <- out[keep, , drop = FALSE]

  for (cc in SHOOTOUT_FEATURE_COLS) {
    if (!cc %in% names(out)) out[[cc]] <- NA_real_
    out[[cc]] <- suppressWarnings(as.numeric(out[[cc]]))
    out[[cc]][!is.finite(out[[cc]])] <- 0
  }

  if (!"actual_over" %in% names(out)) {
    out$actual_over <- NA_real_
  } else {
    out$actual_over <- suppressWarnings(as.numeric(out$actual_over))
  }

  if (isTRUE(require_target)) {
    out <- out[is.finite(out$actual_over), , drop = FALSE]
  }
  out
}

## Clip probabilities to (eps, 1-eps) to keep logloss finite.
.shootout_clip <- function(p, eps = 1e-6) {
  p <- suppressWarnings(as.numeric(p))
  p[!is.finite(p)] <- 0.5
  pmax(eps, pmin(1 - eps, p))
}
