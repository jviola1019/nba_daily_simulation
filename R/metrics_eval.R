## =============================================================================
## Model Metrics Evaluation
## =============================================================================
## Computes logloss, Brier, ECE, and reliability-bin diagnostics.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

clamp_prob_eval <- function(p, eps = 1e-6) {
  p <- suppressWarnings(as.numeric(p))
  pmin(pmax(p, eps), 1 - eps)
}

metric_logloss <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  -mean(y * log(p) + (1 - y) * log(1 - p), na.rm = TRUE)
}

metric_brier <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  mean((p - y)^2, na.rm = TRUE)
}

metric_ece <- function(pred, actual, n_bins = 10L) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  n <- length(p)
  if (n == 0) return(NA_real_)

  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1), include.lowest = TRUE, labels = FALSE)
  ece <- 0
  for (b in seq_len(n_bins)) {
    idx <- which(bins == b)
    if (length(idx) == 0) next
    ece <- ece + (length(idx) / n) * abs(mean(p[idx]) - mean(y[idx]))
  }
  ece
}

reliability_bins <- function(pred, actual, n_bins = 10L) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) == 0) {
    return(tibble(
      bin = integer(), bin_lower = numeric(), bin_upper = numeric(),
      predicted_mean = numeric(), observed_rate = numeric(), count = integer()
    ))
  }

  breaks <- seq(0, 1, length.out = n_bins + 1)
  bins <- cut(p, breaks = breaks, include.lowest = TRUE, labels = FALSE)

  out <- tibble(
    bin = seq_len(n_bins),
    bin_lower = breaks[seq_len(n_bins)],
    bin_upper = breaks[seq_len(n_bins) + 1]
  ) %>%
    rowwise() %>%
    mutate(
      count = sum(bins == bin),
      predicted_mean = ifelse(count > 0, mean(p[bins == bin]), NA_real_),
      observed_rate = ifelse(count > 0, mean(y[bins == bin]), NA_real_)
    ) %>%
    ungroup()
  out
}

evaluate_prediction_frame <- function(df,
                                      pred_col = "pred",
                                      actual_col = "actual",
                                      n_bins = 10L) {
  if (!all(c(pred_col, actual_col) %in% names(df))) {
    stop(sprintf("Missing required columns: %s, %s", pred_col, actual_col))
  }
  pred <- df[[pred_col]]
  actual <- df[[actual_col]]
  list(
    logloss = metric_logloss(pred, actual),
    brier = metric_brier(pred, actual),
    ece = metric_ece(pred, actual, n_bins = n_bins),
    reliability = reliability_bins(pred, actual, n_bins = n_bins)
  )
}

print_metrics_eval <- function(metrics, title = "Evaluation Metrics") {
  cat(sprintf("\n%s\n", title))
  cat("----------------------------------------\n")
  cat(sprintf("Logloss: %.6f\n", metrics$logloss))
  cat(sprintf("Brier:   %.6f\n", metrics$brier))
  cat(sprintf("ECE:     %.6f\n", metrics$ece))
  cat("Reliability bins:\n")
  print(metrics$reliability)
}
