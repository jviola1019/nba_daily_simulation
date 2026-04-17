## =============================================================================
## Model Wrapper — XGBoost (logistic) — Scope 3c rewrite
## =============================================================================
##
## Tuned binary:logistic with:
##  - Chronological train/validation split (last 20% for early stopping)
##  - Hyperparameter grid search: max_depth x eta x subsample x colsample
##  - early_stopping_rounds = 25
##  - Isotonic post-hoc calibration on the validation fold
##
## Tuned model stores the isotonic step function alongside the booster, so
## predict applies isoreg after XGBoost raw output.
## =============================================================================

.xgb_default_grid <- function() {
  expand.grid(
    max_depth = c(3L, 4L, 5L),
    eta = c(0.03, 0.05, 0.08),
    subsample = c(0.7, 0.8),
    colsample_bytree = c(0.7, 0.9),
    stringsAsFactors = FALSE
  )
}

.isoreg_fit <- function(pred, actual) {
  if (length(pred) < 20 || all(actual == actual[1])) return(NULL)
  ord <- order(pred)
  ir <- tryCatch(stats::isoreg(pred[ord], actual[ord]), error = function(e) NULL)
  if (is.null(ir)) return(NULL)
  list(x = pred[ord], yf = ir$yf)
}

.isoreg_predict <- function(iso, newpred) {
  if (is.null(iso)) return(newpred)
  stats::approx(iso$x, iso$yf, xout = newpred, rule = 2, ties = mean)$y
}

fit_model_xgboost <- function(train_df, stat, ...) {
  stat <- tolower(stat)
  if (!requireNamespace("xgboost", quietly = TRUE)) {
    return(list(model_type = "xgboost", stat = stat, fit = NULL,
                feature_cols = character(), isotonic = NULL,
                n_train = 0L, fit_at = Sys.time(),
                reason = "package_missing"))
  }
  df <- .shootout_prep_frame(train_df, require_target = TRUE)
  df <- df[tolower(df$stat) == stat, , drop = FALSE]
  if (nrow(df) < 100L) {
    return(list(model_type = "xgboost", stat = stat, fit = NULL,
                feature_cols = character(), isotonic = NULL,
                n_train = nrow(df), fit_at = Sys.time(),
                reason = "insufficient_training_rows"))
  }

  ## Chronological sort for temporal split
  if ("game_date" %in% names(df)) {
    df <- df[order(df$game_date), , drop = FALSE]
  }

  feat_cols <- SHOOTOUT_FEATURE_COLS
  n <- nrow(df)
  val_start <- max(1L, as.integer(floor(n * 0.8)))
  train_idx <- seq_len(val_start - 1L)
  val_idx <- seq(val_start, n)

  if (length(train_idx) < 50L || length(val_idx) < 20L) {
    train_idx <- seq_len(n)
    val_idx <- integer(0)
  }

  x_train <- as.matrix(df[train_idx, feat_cols, drop = FALSE])
  y_train <- as.numeric(df$actual_over[train_idx])
  dtrain <- xgboost::xgb.DMatrix(data = x_train, label = y_train)

  has_val <- length(val_idx) > 0
  if (has_val) {
    x_val <- as.matrix(df[val_idx, feat_cols, drop = FALSE])
    y_val <- as.numeric(df$actual_over[val_idx])
    dval <- xgboost::xgb.DMatrix(data = x_val, label = y_val)
    watchlist <- list(train = dtrain, eval = dval)
  } else {
    watchlist <- list(train = dtrain)
    y_val <- NULL
  }

  grid <- .xgb_default_grid()
  best_fit <- NULL
  best_logloss <- Inf
  best_params <- NULL
  best_nrounds <- 400L

  for (gi in seq_len(nrow(grid))) {
    params <- list(
      objective = "binary:logistic",
      eval_metric = "logloss",
      max_depth = grid$max_depth[gi],
      eta = grid$eta[gi],
      subsample = grid$subsample[gi],
      colsample_bytree = grid$colsample_bytree[gi]
    )
    fit <- tryCatch(
      suppressWarnings(
        xgboost::xgb.train(
          params = params,
          data = dtrain,
          nrounds = 2000L,
          watchlist = watchlist,
          early_stopping_rounds = if (has_val) 25L else NULL,
          verbose = 0L
        )
      ),
      error = function(e) NULL
    )
    if (is.null(fit)) next
    ll <- tryCatch(fit$best_score, error = function(e) Inf)
    if (is.null(ll) || !is.finite(ll)) {
      if (has_val) {
        p <- suppressWarnings(as.numeric(stats::predict(fit, dval)))
        p <- pmax(1e-7, pmin(1 - 1e-7, p))
        ll <- -mean(y_val * log(p) + (1 - y_val) * log(1 - p))
      } else {
        ll <- Inf
      }
    }
    if (is.finite(ll) && ll < best_logloss) {
      best_logloss <- ll
      best_fit <- fit
      best_params <- grid[gi, , drop = FALSE]
      best_nrounds <- tryCatch(fit$best_iteration, error = function(e) 400L)
      if (is.null(best_nrounds) || !is.finite(best_nrounds)) best_nrounds <- 400L
    }
  }

  ## Isotonic calibration on validation fold
  iso <- NULL
  if (!is.null(best_fit) && has_val) {
    raw_p <- tryCatch(
      suppressWarnings(as.numeric(stats::predict(best_fit, dval))),
      error = function(e) NULL
    )
    if (!is.null(raw_p) && length(raw_p) == length(y_val)) {
      iso <- .isoreg_fit(raw_p, y_val)
    }
  }

  list(
    model_type = "xgboost",
    stat = stat,
    fit = best_fit,
    feature_cols = feat_cols,
    isotonic = iso,
    best_params = best_params,
    best_nrounds = best_nrounds,
    best_logloss = best_logloss,
    n_train = nrow(df),
    fit_at = Sys.time(),
    reason = if (is.null(best_fit)) "xgboost_fit_failed" else NA_character_
  )
}

predict_prob_over_xgboost <- function(model, newdata, ...) {
  df <- .shootout_prep_frame(newdata, require_target = FALSE)
  df <- df[tolower(df$stat) == tolower(model$stat), , drop = FALSE]
  if (is.null(model$fit) || nrow(df) == 0L) {
    return(.shootout_clip(df$prob_over))
  }
  x <- as.matrix(df[, model$feature_cols, drop = FALSE])
  p <- tryCatch(
    suppressWarnings(as.numeric(stats::predict(model$fit, newdata = x))),
    error = function(e) rep(NA_real_, nrow(df))
  )
  ## Apply isotonic calibration if available
  if (!is.null(model$isotonic)) {
    p <- .isoreg_predict(model$isotonic, p)
  }
  na_rows <- !is.finite(p)
  if (any(na_rows)) p[na_rows] <- df$prob_over[na_rows]
  .shootout_clip(p)
}
