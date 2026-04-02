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
