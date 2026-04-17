## =============================================================================
## Model Wrapper — GLM (logistic)
## =============================================================================
##
## Learns a logistic residual correction on top of `prob_over` and the core
## context features. Uses base `stats::glm(family=binomial)` so no external
## dependency beyond base R.
##
## Model formula (per stat):
##   actual_over ~ prob_over + market_prob_over + line
##               + projected_minutes + n_games
##               + context_point_diff + context_total_points
##               + context_rest_days + context_minutes_recent_mean
##
## The stat column is filtered upstream (one model per stat), so no factor.
## =============================================================================

fit_model_glm <- function(train_df, stat, ...) {
  df <- .shootout_prep_frame(train_df, require_target = TRUE)
  df <- df[tolower(df$stat) == tolower(stat), , drop = FALSE]
  if (nrow(df) < 50L) {
    return(list(model_type = "glm", stat = tolower(stat), fit = NULL,
                n_train = nrow(df), fit_at = Sys.time(),
                reason = "insufficient_training_rows"))
  }

  form <- actual_over ~ prob_over + market_prob_over + line +
    projected_minutes + n_games +
    context_point_diff + context_total_points +
    context_rest_days + context_minutes_recent_mean

  fit <- tryCatch(
    suppressWarnings(stats::glm(form, data = df, family = stats::binomial())),
    error = function(e) NULL
  )
  list(
    model_type = "glm",
    stat = tolower(stat),
    fit = fit,
    n_train = nrow(df),
    fit_at = Sys.time(),
    reason = if (is.null(fit)) "glm_fit_failed" else NA_character_
  )
}

predict_prob_over_glm <- function(model, newdata, ...) {
  df <- .shootout_prep_frame(newdata, require_target = FALSE)
  df <- df[tolower(df$stat) == tolower(model$stat), , drop = FALSE]
  if (is.null(model$fit) || nrow(df) == 0L) {
    ## Fallback: pass-through prob_over so we never fail silently.
    return(.shootout_clip(df$prob_over))
  }
  p <- tryCatch(
    suppressWarnings(as.numeric(stats::predict(model$fit, newdata = df, type = "response"))),
    error = function(e) rep(NA_real_, nrow(df))
  )
  ## Any NA falls back to raw prob_over for that row.
  na_rows <- !is.finite(p)
  if (any(na_rows)) p[na_rows] <- df$prob_over[na_rows]
  .shootout_clip(p)
}
