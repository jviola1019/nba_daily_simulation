## =============================================================================
## Time-Aware Cross Validation Helpers
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

create_walkforward_splits <- function(dates,
                                      initial_window = 200L,
                                      assess_window = 50L,
                                      step = 25L) {
  d <- as.Date(dates)
  ord <- order(d)
  d <- d[ord]
  n <- length(d)
  splits <- list()
  start_test <- initial_window + 1L
  while ((start_test + assess_window - 1L) <= n) {
    train_idx <- seq_len(start_test - 1L)
    test_idx <- start_test:(start_test + assess_window - 1L)
    splits[[length(splits) + 1L]] <- list(train_idx = ord[train_idx], test_idx = ord[test_idx])
    start_test <- start_test + step
  }
  splits
}

create_blocked_folds <- function(dates, k = 5L) {
  d <- as.Date(dates)
  ord <- order(d)
  n <- length(ord)
  fold_id <- rep(seq_len(k), each = ceiling(n / k))[seq_len(n)]
  folds <- vector("list", k)
  for (i in seq_len(k)) {
    test_local <- which(fold_id == i)
    train_local <- which(fold_id != i)
    folds[[i]] <- list(
      train_idx = ord[train_local],
      test_idx = ord[test_local]
    )
  }
  folds
}

evaluate_method_on_splits <- function(df,
                                      splits,
                                      fit_fn,
                                      predict_fn,
                                      pred_col = "pred",
                                      actual_col = "actual") {
  if (length(splits) == 0) return(list(logloss = Inf, brier = Inf, ece = Inf, n = 0L))

  loglosses <- numeric(0)
  briers <- numeric(0)
  eces <- numeric(0)
  n_total <- 0L

  for (sp in splits) {
    train <- df[sp$train_idx, , drop = FALSE]
    test <- df[sp$test_idx, , drop = FALSE]
    if (nrow(train) < 20 || nrow(test) < 5) next

    model <- tryCatch(fit_fn(train[[pred_col]], train[[actual_col]]), error = function(e) NULL)
    if (is.null(model)) next

    p_hat <- tryCatch(predict_fn(model, test[[pred_col]]), error = function(e) rep(NA_real_, nrow(test)))
    if (!exists("evaluate_prediction_frame", mode = "function")) next
    m <- evaluate_prediction_frame(
      tibble(pred = p_hat, actual = test[[actual_col]]),
      pred_col = "pred",
      actual_col = "actual",
      n_bins = 10L
    )

    if (is.finite(m$logloss)) loglosses <- c(loglosses, m$logloss)
    if (is.finite(m$brier)) briers <- c(briers, m$brier)
    if (is.finite(m$ece)) eces <- c(eces, m$ece)
    n_total <- n_total + nrow(test)
  }

  list(
    logloss = if (length(loglosses) > 0) mean(loglosses) else Inf,
    brier = if (length(briers) > 0) mean(briers) else Inf,
    ece = if (length(eces) > 0) mean(eces) else Inf,
    n = n_total
  )
}

## Sprint 34: Stratified K-fold CV by stat type
## Ensures each fold has balanced representation of all stat types
create_stratified_stat_folds <- function(df, stat_col = "stat", date_col = "date", k = 5L) {
  if (!stat_col %in% names(df)) {
    warning(sprintf("Column '%s' not found, falling back to blocked folds", stat_col))
    if (date_col %in% names(df)) return(create_blocked_folds(df[[date_col]], k = k))
    return(create_blocked_folds(seq_len(nrow(df)), k = k))
  }

  n <- nrow(df)
  if (n < k * 2) return(list())

  stat_groups <- split(seq_len(n), df[[stat_col]])

  ## Within each stat group, assign chronological blocked folds
  fold_assign <- integer(n)
  for (sg in stat_groups) {
    if (date_col %in% names(df)) {
      sg <- sg[order(as.Date(df[[date_col]][sg]))]
    }
    ng <- length(sg)
    fold_assign[sg] <- rep(seq_len(k), each = ceiling(ng / k))[seq_len(ng)]
  }

  folds <- vector("list", k)
  for (i in seq_len(k)) {
    test_idx <- which(fold_assign == i)
    train_idx <- which(fold_assign != i)
    folds[[i]] <- list(train_idx = train_idx, test_idx = test_idx)
  }
  folds
}

## =============================================================================
## Model Shootout — walk-forward comparator for alternative model wrappers.
## =============================================================================
##
## Runs N walk-forward splits over a backtest CSV and fits/predicts each model
## on identical folds. Returns a per-row long frame: one row per
## (fold, stat, model, prop-row) with prob_over predicted by that model +
## the realized `actual_over` target and the market prob for baseline scoring.
##
## Expected input: a data.frame shaped like backtest/results/walk_forward_*.csv
## containing columns `game_date`, `stat`, `prob_over`, `market_prob_over`,
## `line`, `actual_over`, plus context_* feature columns (see SHOOTOUT_FEATURE_COLS).
##
## Models argument: named list of (fit_fn, predict_fn) pairs, e.g.
##   list(
##     negbin_copula = list(fit=fit_model_negbin_copula,
##                          predict=predict_prob_over_negbin_copula),
##     glm           = list(fit=fit_model_glm,
##                          predict=predict_prob_over_glm),
##     gbm           = list(fit=fit_model_gbm,
##                          predict=predict_prob_over_gbm),
##     xgboost       = list(fit=fit_model_xgboost,
##                          predict=predict_prob_over_xgboost)
##   )
run_model_shootout <- function(backtest_df,
                               stats = c("points", "rebounds", "assists"),
                               models = NULL,
                               initial_window_days = 30L,
                               assess_window_days = 14L,
                               step_days = 7L,
                               log_fn = message) {
  if (!is.data.frame(backtest_df) || nrow(backtest_df) == 0) {
    stop("run_model_shootout: backtest_df empty or not a data frame")
  }
  if (!"game_date" %in% names(backtest_df)) {
    stop("run_model_shootout: backtest_df missing `game_date`")
  }
  if (is.null(models) || !is.list(models) || length(models) == 0) {
    stop("run_model_shootout: models must be a non-empty named list")
  }

  df <- tibble::as_tibble(backtest_df)
  df$game_date <- suppressWarnings(as.Date(df$game_date))
  df <- df[is.finite(df$game_date) & !is.na(df$game_date), , drop = FALSE]
  if (nrow(df) == 0) stop("run_model_shootout: no rows after date coercion")

  dates <- sort(unique(df$game_date))
  n_days <- length(dates)
  initial_window_days <- as.integer(initial_window_days)
  assess_window_days <- as.integer(assess_window_days)
  step_days <- max(1L, as.integer(step_days))
  if (n_days < initial_window_days + assess_window_days) {
    stop(sprintf(
      "run_model_shootout: not enough unique dates (%d) for initial_window=%d + assess_window=%d",
      n_days, initial_window_days, assess_window_days
    ))
  }

  splits <- list()
  start_test <- initial_window_days + 1L
  while ((start_test + assess_window_days - 1L) <= n_days) {
    train_dates <- dates[seq_len(start_test - 1L)]
    test_dates  <- dates[start_test:(start_test + assess_window_days - 1L)]
    splits[[length(splits) + 1L]] <- list(
      train_dates = train_dates,
      test_dates  = test_dates,
      fold_id     = length(splits) + 1L,
      train_end   = max(train_dates),
      test_start  = min(test_dates),
      test_end    = max(test_dates)
    )
    start_test <- start_test + step_days
  }
  if (length(splits) == 0) {
    stop("run_model_shootout: produced zero walk-forward splits")
  }

  stats <- unique(tolower(stats))
  model_names <- names(models)

  rows_out <- list()
  for (sp in splits) {
    train <- df[df$game_date %in% sp$train_dates, , drop = FALSE]
    test  <- df[df$game_date %in% sp$test_dates,  , drop = FALSE]
    if (nrow(train) == 0L || nrow(test) == 0L) next

    for (stat in stats) {
      train_stat <- train[tolower(train$stat) == stat, , drop = FALSE]
      test_stat  <- test [tolower(test$stat)  == stat, , drop = FALSE]
      if (nrow(train_stat) == 0L || nrow(test_stat) == 0L) next

      for (mn in model_names) {
        fit_fn <- models[[mn]]$fit
        pred_fn <- models[[mn]]$predict
        if (!is.function(fit_fn) || !is.function(pred_fn)) next

        m <- tryCatch(fit_fn(train_stat, stat), error = function(e) {
          if (is.function(log_fn)) log_fn(sprintf("[shootout] fit fail model=%s stat=%s: %s", mn, stat, conditionMessage(e)))
          NULL
        })
        if (is.null(m)) next

        ## .shootout_prep_frame may drop rows lacking prob/market — we must
        ## reconstruct the kept set to align predictions with rows.
        test_kept <- .shootout_prep_frame(test_stat, require_target = FALSE)
        test_kept <- test_kept[tolower(test_kept$stat) == stat, , drop = FALSE]
        if (nrow(test_kept) == 0L) next

        p_hat <- tryCatch(pred_fn(m, test_kept), error = function(e) {
          if (is.function(log_fn)) log_fn(sprintf("[shootout] predict fail model=%s stat=%s: %s", mn, stat, conditionMessage(e)))
          rep(NA_real_, nrow(test_kept))
        })
        if (length(p_hat) != nrow(test_kept)) next

        .col <- function(nm, default) {
          if (nm %in% names(test_kept)) test_kept[[nm]] else default
        }
        rows_out[[length(rows_out) + 1L]] <- tibble::tibble(
          fold = sp$fold_id,
          train_end = as.character(sp$train_end),
          test_start = as.character(sp$test_start),
          test_end = as.character(sp$test_end),
          model = mn,
          stat = stat,
          game_date = as.Date(.col("game_date", rep(NA, nrow(test_kept)))),
          player_id = as.character(.col("player_id", rep(NA_character_, nrow(test_kept)))),
          player_name = as.character(.col("player_name", rep(NA_character_, nrow(test_kept)))),
          line = as.numeric(.col("line", rep(NA_real_, nrow(test_kept)))),
          market_prob_over = as.numeric(test_kept$market_prob_over),
          prob_over_model = as.numeric(p_hat),
          actual_over = as.numeric(test_kept$actual_over),
          n_train = as.integer(m$n_train %||% nrow(train_stat)),
          reason = as.character(m$reason %||% NA)
        )
      }
    }
  }

  if (length(rows_out) == 0L) {
    return(tibble::tibble())
  }
  dplyr::bind_rows(rows_out)
}
