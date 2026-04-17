## =============================================================================
## Model Wrapper — GBM (bernoulli) — Scope 3d rewrite
## =============================================================================
##
## Tuned gbm::gbm() binary classifier with:
##  - n.trees up to 2000, optimal tree count via gbm::gbm.perf(method="OOB")
##  - Hyperparameter grid: shrinkage x interaction.depth, fixed bag.fraction=0.7
##  - Isotonic post-hoc calibration on held-out validation fold
## =============================================================================

.gbm_default_grid <- function() {
  expand.grid(
    shrinkage = c(0.01, 0.03, 0.05),
    interaction.depth = c(3L, 5L),
    stringsAsFactors = FALSE
  )
}

fit_model_gbm <- function(train_df, stat, ...) {
  stat <- tolower(stat)
  if (!requireNamespace("gbm", quietly = TRUE)) {
    return(list(model_type = "gbm", stat = stat, fit = NULL,
                isotonic = NULL,
                n_train = 0L, fit_at = Sys.time(),
                reason = "package_missing"))
  }
  df <- .shootout_prep_frame(train_df, require_target = TRUE)
  df <- df[tolower(df$stat) == stat, , drop = FALSE]
  if (nrow(df) < 100L) {
    return(list(model_type = "gbm", stat = stat, fit = NULL,
                isotonic = NULL,
                n_train = nrow(df), fit_at = Sys.time(),
                reason = "insufficient_training_rows"))
  }

  if ("game_date" %in% names(df)) {
    df <- df[order(df$game_date), , drop = FALSE]
  }

  n <- nrow(df)
  val_start <- max(1L, as.integer(floor(n * 0.8)))
  train_idx <- seq_len(val_start - 1L)
  val_idx <- seq(val_start, n)
  if (length(train_idx) < 50L || length(val_idx) < 20L) {
    train_idx <- seq_len(n)
    val_idx <- integer(0)
  }
  has_val <- length(val_idx) > 0

  form <- actual_over ~ prob_over + market_prob_over + line +
    projected_minutes + n_games +
    context_point_diff + context_total_points +
    context_rest_days + context_minutes_recent_mean

  grid <- .gbm_default_grid()
  best_fit <- NULL
  best_logloss <- Inf
  best_ntrees <- 400L
  best_params <- NULL

  train_data <- df[train_idx, , drop = FALSE]

  for (gi in seq_len(nrow(grid))) {
    fit <- tryCatch(
      suppressWarnings(
        gbm::gbm(
          form, data = train_data, distribution = "bernoulli",
          n.trees = 2000L,
          interaction.depth = grid$interaction.depth[gi],
          shrinkage = grid$shrinkage[gi],
          bag.fraction = 0.7,
          keep.data = FALSE, verbose = FALSE
        )
      ),
      error = function(e) NULL
    )
    if (is.null(fit)) next

    ntrees <- tryCatch(
      suppressWarnings(gbm::gbm.perf(fit, method = "OOB", plot.it = FALSE)),
      error = function(e) fit$n.trees
    )
    if (!is.finite(ntrees) || ntrees < 10) ntrees <- fit$n.trees

    if (has_val) {
      p_val <- tryCatch(
        suppressWarnings(as.numeric(
          gbm::predict.gbm(fit, newdata = df[val_idx, , drop = FALSE],
                           n.trees = ntrees, type = "response")
        )),
        error = function(e) NULL
      )
      if (!is.null(p_val) && length(p_val) == length(val_idx)) {
        p_val <- pmax(1e-7, pmin(1 - 1e-7, p_val))
        y_val <- as.numeric(df$actual_over[val_idx])
        ll <- -mean(y_val * log(p_val) + (1 - y_val) * log(1 - p_val))
      } else {
        ll <- Inf
      }
    } else {
      ll <- Inf
    }

    if (is.finite(ll) && ll < best_logloss) {
      best_logloss <- ll
      best_fit <- fit
      best_ntrees <- ntrees
      best_params <- grid[gi, , drop = FALSE]
    }
  }

  ## If no grid entry beat Inf (no validation), keep the last fit
  if (is.null(best_fit) && exists("fit") && !is.null(fit)) {
    best_fit <- fit
    best_ntrees <- tryCatch(
      suppressWarnings(gbm::gbm.perf(fit, method = "OOB", plot.it = FALSE)),
      error = function(e) fit$n.trees
    )
    if (!is.finite(best_ntrees)) best_ntrees <- fit$n.trees
  }

  ## Isotonic calibration on validation fold
  iso <- NULL
  if (!is.null(best_fit) && has_val) {
    raw_p <- tryCatch(
      suppressWarnings(as.numeric(
        gbm::predict.gbm(best_fit, newdata = df[val_idx, , drop = FALSE],
                         n.trees = best_ntrees, type = "response")
      )),
      error = function(e) NULL
    )
    y_val <- as.numeric(df$actual_over[val_idx])
    if (!is.null(raw_p) && length(raw_p) == length(y_val)) {
      iso <- tryCatch({
        ord <- order(raw_p)
        ir <- stats::isoreg(raw_p[ord], y_val[ord])
        list(x = raw_p[ord], yf = ir$yf)
      }, error = function(e) NULL)
    }
  }

  list(
    model_type = "gbm",
    stat = stat,
    fit = best_fit,
    isotonic = iso,
    best_ntrees = best_ntrees,
    best_params = best_params,
    best_logloss = best_logloss,
    n_train = nrow(df),
    fit_at = Sys.time(),
    reason = if (is.null(best_fit)) "gbm_fit_failed" else NA_character_
  )
}

predict_prob_over_gbm <- function(model, newdata, ...) {
  df <- .shootout_prep_frame(newdata, require_target = FALSE)
  df <- df[tolower(df$stat) == tolower(model$stat), , drop = FALSE]
  if (is.null(model$fit) || nrow(df) == 0L) {
    return(.shootout_clip(df$prob_over))
  }
  ntrees <- model$best_ntrees %||% model$fit$n.trees
  p <- tryCatch(
    suppressWarnings(
      as.numeric(gbm::predict.gbm(model$fit, newdata = df,
                                  n.trees = ntrees, type = "response"))
    ),
    error = function(e) rep(NA_real_, nrow(df))
  )
  ## Apply isotonic calibration if available
  if (!is.null(model$isotonic)) {
    p <- tryCatch(
      stats::approx(model$isotonic$x, model$isotonic$yf,
                    xout = p, rule = 2, ties = mean)$y,
      error = function(e) p
    )
  }
  na_rows <- !is.finite(p)
  if (any(na_rows)) p[na_rows] <- df$prob_over[na_rows]
  .shootout_clip(p)
}
