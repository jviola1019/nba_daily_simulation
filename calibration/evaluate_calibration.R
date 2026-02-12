## =============================================================================
## Calibration Diagnostics
## =============================================================================
## Expected Calibration Error (ECE), reliability diagrams, and
## Hosmer-Lemeshow goodness-of-fit tests for evaluating calibration quality.
## =============================================================================

suppressPackageStartupMessages(library(dplyr))

## =============================================================================
## EXPECTED CALIBRATION ERROR
## =============================================================================

## Compute the Expected Calibration Error (ECE).
## ECE is the weighted average of absolute calibration error across bins.
## Lower values indicate better calibration.
expected_calibration_error <- function(pred, actual, n_bins = 10L) {
  pred   <- as.numeric(pred)
  actual <- as.numeric(actual)
  valid  <- !is.na(pred) & !is.na(actual)
  pred   <- pred[valid]
  actual <- actual[valid]
  n <- length(pred)
  if (n == 0) return(NA_real_)

  breaks <- seq(0, 1, length.out = n_bins + 1)
  bins <- cut(pred, breaks, include.lowest = TRUE, labels = FALSE)

  ece <- 0
  for (b in seq_len(n_bins)) {
    idx <- which(bins == b)
    if (length(idx) == 0) next
    bin_pred <- mean(pred[idx])
    bin_actual <- mean(actual[idx])
    ece <- ece + (length(idx) / n) * abs(bin_pred - bin_actual)
  }

  ece
}

## =============================================================================
## RELIABILITY DIAGRAM DATA
## =============================================================================

## Compute data for a reliability diagram: for each bin, the mean predicted
## probability and the actual observed frequency.
reliability_diagram_data <- function(pred, actual, n_bins = 10L) {
  pred   <- as.numeric(pred)
  actual <- as.numeric(actual)
  valid  <- !is.na(pred) & !is.na(actual)
  pred   <- pred[valid]
  actual <- actual[valid]
  n <- length(pred)

  if (n == 0) {
    return(tibble(
      bin = integer(),
      predicted_mean = numeric(),
      actual_freq = numeric(),
      count = integer(),
      bin_lower = numeric(),
      bin_upper = numeric()
    ))
  }

  breaks <- seq(0, 1, length.out = n_bins + 1)
  bins <- cut(pred, breaks, include.lowest = TRUE, labels = FALSE)

  result <- tibble(
    bin = seq_len(n_bins),
    bin_lower = breaks[seq_len(n_bins)],
    bin_upper = breaks[seq_len(n_bins) + 1]
  )

  result$predicted_mean <- NA_real_
  result$actual_freq    <- NA_real_
  result$count          <- 0L

  for (b in seq_len(n_bins)) {
    idx <- which(bins == b)
    result$count[b] <- length(idx)
    if (length(idx) > 0) {
      result$predicted_mean[b] <- mean(pred[idx])
      result$actual_freq[b]    <- mean(actual[idx])
    }
  }

  result
}

## =============================================================================
## RELIABILITY DIAGRAM PLOT
## =============================================================================

## Create a ggplot2 reliability diagram. Returns a ggplot object.
## Requires ggplot2 to be installed.
plot_reliability_diagram <- function(rel_data, title = "Reliability Diagram") {
  if (!requireNamespace("ggplot2", quietly = TRUE)) {
    message("ggplot2 required for reliability diagram plot")
    return(invisible(NULL))
  }

  rel_data <- rel_data %>% filter(!is.na(predicted_mean), count > 0)

  ggplot2::ggplot(rel_data, ggplot2::aes(x = predicted_mean, y = actual_freq)) +
    ggplot2::geom_abline(slope = 1, intercept = 0, linetype = "dashed",
                         color = "gray50") +
    ggplot2::geom_point(ggplot2::aes(size = count), color = "#2c7bb6") +
    ggplot2::geom_line(color = "#2c7bb6") +
    ggplot2::scale_x_continuous(limits = c(0, 1), name = "Predicted Probability") +
    ggplot2::scale_y_continuous(limits = c(0, 1), name = "Observed Frequency") +
    ggplot2::labs(title = title, size = "Count") +
    ggplot2::theme_minimal()
}

## =============================================================================
## HOSMER-LEMESHOW TEST
## =============================================================================

## Hosmer-Lemeshow goodness-of-fit test.
## Returns a list with statistic, p_value, and df.
hosmer_lemeshow_test <- function(pred, actual, n_groups = 10L) {
  pred   <- as.numeric(pred)
  actual <- as.numeric(actual)
  valid  <- !is.na(pred) & !is.na(actual)
  pred   <- pred[valid]
  actual <- actual[valid]
  n <- length(pred)
  if (n < n_groups * 2) {
    return(list(statistic = NA_real_, p_value = NA_real_, df = NA_integer_))
  }

  ## Create groups based on predicted probability quantiles
  breaks <- quantile(pred, probs = seq(0, 1, length.out = n_groups + 1),
                     na.rm = TRUE)
  breaks <- unique(breaks)
  if (length(breaks) < 3) {
    return(list(statistic = NA_real_, p_value = NA_real_, df = NA_integer_))
  }

  groups <- cut(pred, breaks, include.lowest = TRUE, labels = FALSE)

  hl_stat <- 0
  n_valid_groups <- 0
  for (g in unique(groups)) {
    idx <- which(groups == g)
    n_g <- length(idx)
    if (n_g == 0) next

    o_g <- sum(actual[idx])
    e_g <- sum(pred[idx])

    ## Observed vs expected for events and non-events
    if (e_g > 0 && e_g < n_g) {
      hl_stat <- hl_stat +
        (o_g - e_g)^2 / e_g +
        ((n_g - o_g) - (n_g - e_g))^2 / (n_g - e_g)
      n_valid_groups <- n_valid_groups + 1
    }
  }

  df <- max(n_valid_groups - 2, 1)
  p_value <- 1 - pchisq(hl_stat, df = df)

  list(statistic = hl_stat, p_value = p_value, df = df)
}
