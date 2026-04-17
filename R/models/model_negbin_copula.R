## =============================================================================
## Model Wrapper — NegBin + Copula (current production)
## =============================================================================
##
## Pass-through on the raw model prob_over from the backtest CSV. This wrapper
## exists so the shootout can compare "do nothing" (current production pipeline)
## against alternative classifier wrappers on identical folds.
##
## Fit is a no-op. Predict returns `prob_over` from newdata unchanged.
## =============================================================================

fit_model_negbin_copula <- function(train_df, stat, ...) {
  train_df <- .shootout_prep_frame(train_df, require_target = TRUE)
  train_df <- train_df[tolower(train_df$stat) == tolower(stat), , drop = FALSE]
  list(
    model_type = "negbin_copula",
    stat = tolower(stat),
    n_train = nrow(train_df),
    fit_at = Sys.time()
  )
}

predict_prob_over_negbin_copula <- function(model, newdata, ...) {
  df <- .shootout_prep_frame(newdata, require_target = FALSE)
  df <- df[tolower(df$stat) == tolower(model$stat), , drop = FALSE]
  .shootout_clip(df$prob_over)
}
