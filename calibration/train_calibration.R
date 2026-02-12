#!/usr/bin/env Rscript
## =============================================================================
## Calibration Training Pipeline
## =============================================================================
## Trains per-stat calibration models (isotonic, spline, Platt) from
## historical prediction data and selects the best method per stat via
## cross-validated Brier score.
##
## Usage:
##   Rscript calibration/train_calibration.R --data=backtest/results/walk_forward.csv
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

## =============================================================================
## CALIBRATION TRAINING FUNCTIONS
## =============================================================================

## Train an isotonic regression calibration model.
## Returns a stepfun object that maps raw probabilities to calibrated ones.
train_isotonic <- function(pred, actual) {
  pred   <- as.numeric(pred)
  actual <- as.numeric(actual)
  valid  <- !is.na(pred) & !is.na(actual)
  pred   <- pred[valid]
  actual <- actual[valid]

  if (length(pred) < 10) return(NULL)

  iso <- tryCatch(isoreg(pred, actual), error = function(e) NULL)
  if (is.null(iso)) return(NULL)

  ## Return as stepfun for easy prediction
  tryCatch(as.stepfun(iso), error = function(e) NULL)
}

## Train a Platt scaling model (logistic regression on logit of prediction).
train_platt <- function(pred, actual) {
  pred   <- as.numeric(pred)
  actual <- as.numeric(actual)
  valid  <- !is.na(pred) & !is.na(actual) & pred > 0 & pred < 1
  pred   <- pred[valid]
  actual <- actual[valid]

  if (length(pred) < 10) return(NULL)

  logit_pred <- log(pred / (1 - pred))
  df <- data.frame(logit_pred = logit_pred, actual = actual)

  tryCatch(
    glm(actual ~ logit_pred, data = df, family = binomial()),
    error = function(e) NULL
  )
}

## Train a GAM spline calibration model (requires mgcv).
train_spline <- function(pred, actual) {
  pred   <- as.numeric(pred)
  actual <- as.numeric(actual)
  valid  <- !is.na(pred) & !is.na(actual)
  pred   <- pred[valid]
  actual <- actual[valid]

  if (length(pred) < 20) return(NULL)
  if (!requireNamespace("mgcv", quietly = TRUE)) return(NULL)

  df <- data.frame(pred = pred, actual = actual)
  k_val <- min(10, floor(length(pred) / 5))
  if (k_val < 3) k_val <- 3

  tryCatch(
    mgcv::gam(actual ~ s(pred, k = k_val), data = df, family = binomial()),
    error = function(e) NULL
  )
}

## Apply a calibration model to new predictions.
predict_calibrated <- function(model, pred) {
  pred <- as.numeric(pred)

  if (is.null(model)) return(pred)

  if (inherits(model, "stepfun")) {
    return(pmax(pmin(model(pred), 1), 0))
  }

  if (inherits(model, "glm")) {
    logit_pred <- log(pmax(pred, 1e-9) / pmax(1 - pred, 1e-9))
    cal <- predict(model, newdata = data.frame(logit_pred = logit_pred),
                   type = "response")
    return(as.numeric(cal))
  }

  if (inherits(model, "gam")) {
    cal <- predict(model, newdata = data.frame(pred = pred),
                   type = "response")
    return(as.numeric(cal))
  }

  pred
}

## =============================================================================
## CROSS-VALIDATION
## =============================================================================

## 5-fold blocked cross-validation for calibration model selection.
## Returns mean Brier score across folds.
cv_brier <- function(pred, actual, train_fn, n_folds = 5L) {
  n <- length(pred)
  if (n < 20) return(Inf)

  ## Chronological block splits (data assumed to be in temporal order)
  fold_size <- ceiling(n / n_folds)
  fold_ids <- rep(seq_len(n_folds), each = fold_size)[seq_len(n)]

  briers <- numeric(n_folds)
  for (f in seq_len(n_folds)) {
    test_idx  <- which(fold_ids == f)
    train_idx <- which(fold_ids != f)

    model <- train_fn(pred[train_idx], actual[train_idx])
    if (is.null(model)) return(Inf)

    cal_pred <- predict_calibrated(model, pred[test_idx])
    briers[f] <- mean((cal_pred - actual[test_idx])^2, na.rm = TRUE)
  }

  mean(briers, na.rm = TRUE)
}

## =============================================================================
## MAIN TRAINING PIPELINE
## =============================================================================

## Train all calibration models for all stat types.
## Returns a list with per-stat best model and method selection metadata.
train_all_calibration_models <- function(predictions_df) {
  if (is.null(predictions_df) || nrow(predictions_df) == 0) {
    message("No prediction data for calibration training")
    return(NULL)
  }

  ## Expect columns: stat, prob_over (or pred), actual_over (or actual)
  pred_col <- if ("prob_over" %in% names(predictions_df)) "prob_over" else "pred"
  act_col  <- if ("actual_over" %in% names(predictions_df)) "actual_over" else "actual"

  if (!pred_col %in% names(predictions_df) ||
      !act_col %in% names(predictions_df)) {
    stop("predictions_df must have prediction and actual columns")
  }

  stat_types <- if ("stat" %in% names(predictions_df)) {
    unique(predictions_df$stat)
  } else {
    "all"
  }

  model_dir <- file.path("calibration", "calibration_models")
  dir.create(model_dir, showWarnings = FALSE, recursive = TRUE)

  selection_log <- list()

  for (s in stat_types) {
    sub <- if (s == "all") predictions_df else {
      predictions_df %>% filter(stat == s)
    }
    sub <- sub %>% filter(!is.na(.data[[pred_col]]), !is.na(.data[[act_col]]))
    if (nrow(sub) < 20) {
      message(sprintf("  Skipping %s: only %d samples", s, nrow(sub)))
      next
    }

    pred <- sub[[pred_col]]
    actual <- sub[[act_col]]

    ## Evaluate each method via cross-validation
    methods <- list(
      iso    = train_isotonic,
      platt  = train_platt,
      spline = train_spline
    )
    cv_scores <- sapply(methods, function(fn) cv_brier(pred, actual, fn))
    best_method <- names(which.min(cv_scores))
    best_score  <- min(cv_scores, na.rm = TRUE)

    ## Baseline: uncalibrated Brier
    uncal_brier <- mean((pred - actual)^2, na.rm = TRUE)

    message(sprintf("  %s: best=%s (Brier=%.4f, uncalibrated=%.4f)",
                    s, best_method, best_score, uncal_brier))

    ## Train final model on all data
    final_model <- methods[[best_method]](pred, actual)
    if (!is.null(final_model)) {
      model_file <- file.path(model_dir,
                              sprintf("%s_calibration_%s.rds", best_method, s))
      saveRDS(final_model, model_file)

      ## Also save as the default calibration model for this method
      default_file <- file.path(model_dir,
                                sprintf("%s_calibration.rds", best_method))
      if (!file.exists(default_file) || s == "all") {
        saveRDS(final_model, default_file)
      }
    }

    selection_log[[s]] <- list(
      stat = s,
      best_method = best_method,
      cv_brier = best_score,
      uncalibrated_brier = uncal_brier,
      improvement = uncal_brier - best_score,
      n_samples = nrow(sub),
      all_cv_scores = as.list(cv_scores)
    )
  }

  ## Save method selection metadata
  saveRDS(selection_log,
          file.path(model_dir, "method_selection.rds"))
  message("Calibration models saved to: ", model_dir)

  selection_log
}

## =============================================================================
## CLI EXECUTION
## =============================================================================

if (!interactive()) {
  args <- commandArgs(trailingOnly = TRUE)
  data_path <- .parse_bt_arg %||% NULL
  if (is.null(data_path)) {
    ## Look for most recent backtest results
    bt_files <- list.files("backtest/results", pattern = "walk_forward.*\\.csv$",
                           full.names = TRUE)
    if (length(bt_files) > 0) {
      data_path <- bt_files[length(bt_files)]
    }
  }

  if (!is.null(data_path) && file.exists(data_path)) {
    cat(sprintf("Training calibration from: %s\n", data_path))
    predictions <- utils::read.csv(data_path, stringsAsFactors = FALSE)
    train_all_calibration_models(predictions)
  } else {
    cat("No backtest data found. Run walk_forward.R first.\n")
  }
}
