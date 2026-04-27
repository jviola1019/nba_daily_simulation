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

## Brier Skill Score: BSS = 1 - Brier_model / Brier_ref.
## ref_pred = NULL uses climatology (base rate) as reference.
## BSS > 0 means model beats reference; BSS = 0 means equivalent.
metric_bss <- function(pred, actual, ref_pred = NULL) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]; y <- y[ok]
  if (length(p) == 0) return(NA_real_)

  brier_model <- mean((p - y)^2)
  if (is.null(ref_pred)) {
    ## Climatology reference: predict base rate for every obs
    base_rate <- mean(y)
    brier_ref <- mean((base_rate - y)^2)
  } else {
    ref_p <- clamp_prob_eval(ref_pred)[ok]
    brier_ref <- mean((ref_p - y)^2, na.rm = TRUE)
  }
  if (!is.finite(brier_ref) || brier_ref <= 0) return(NA_real_)
  1 - brier_model / brier_ref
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

metric_mce <- function(pred, actual, n_bins = 10L) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  n <- length(p)
  if (n == 0) return(NA_real_)

  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1), include.lowest = TRUE, labels = FALSE)
  max_cal_error <- 0
  for (b in seq_len(n_bins)) {
    idx <- which(bins == b)
    if (length(idx) == 0) next
    max_cal_error <- max(max_cal_error, abs(mean(p[idx]) - mean(y[idx])))
  }
  max_cal_error
}

metric_calibration_slope_intercept <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 10) return(list(slope = NA_real_, intercept = NA_real_, r_squared = NA_real_))

  logit_p <- log(p / (1 - p))
  fit <- tryCatch(suppressWarnings(glm(y ~ logit_p, family = binomial(link = "logit"))),
                  error = function(e) NULL)
  if (is.null(fit)) return(list(slope = NA_real_, intercept = NA_real_, r_squared = NA_real_))

  coefs <- coef(fit)
  dev_null <- fit$null.deviance
  dev_resid <- fit$deviance
  pseudo_r2 <- if (is.finite(dev_null) && dev_null > 0) 1 - dev_resid / dev_null else NA_real_

  list(
    intercept = as.numeric(coefs[[1]]),
    slope = as.numeric(coefs[[2]]),
    r_squared = pseudo_r2
  )
}

metric_directional_accuracy <- function(pred, actual) {
  p <- suppressWarnings(as.numeric(pred))
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) == 0) return(NA_real_)

  predicted_over <- as.numeric(p > 0.5)
  mean(predicted_over == y, na.rm = TRUE)
}

metric_precision_at_k <- function(pred, actual, k = NULL) {
  p <- suppressWarnings(as.numeric(pred))
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  n <- length(p)
  if (n == 0) return(tibble(k = integer(), precision = numeric(), n_selected = integer()))

  if (is.null(k)) k <- unique(pmin(c(10L, 25L, 50L, 100L), n))

  ord <- order(abs(p - 0.5), decreasing = TRUE)
  bind_rows(lapply(as.integer(k), function(ki) {
    ki <- min(ki, n)
    top_idx <- ord[seq_len(ki)]
    predicted_side <- ifelse(p[top_idx] > 0.5, 1, 0)
    tibble(
      k = ki,
      precision = mean(predicted_side == y[top_idx], na.rm = TRUE),
      n_selected = ki
    )
  }))
}

metric_roi_by_decile <- function(pred, actual, odds, stake = 1) {
  p <- suppressWarnings(as.numeric(pred))
  y <- as.numeric(actual)
  o <- suppressWarnings(as.numeric(odds))
  ok <- !is.na(p) & !is.na(y) & !is.na(o) & is.finite(o) & o != 0
  p <- p[ok]
  y <- y[ok]
  o <- o[ok]
  n <- length(p)
  if (n < 10) return(tibble(decile = integer(), edge_mean = numeric(), roi = numeric(), n = integer()))

  edge <- p - ifelse(o < 0, abs(o) / (abs(o) + 100), 100 / (o + 100))
  dec <- ntile(edge, 10)

  payout <- ifelse(o > 0, o / 100, 100 / abs(o))
  profit <- ifelse(y == 1, stake * payout, -stake)

  tibble(edge = edge, decile = dec, profit = profit) %>%
    group_by(decile) %>%
    summarise(
      edge_mean = mean(edge, na.rm = TRUE),
      roi = sum(profit, na.rm = TRUE) / (n() * stake),
      n = n(),
      .groups = "drop"
    ) %>%
    arrange(decile)
}

metric_sharpness_decomposition <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  n <- length(p)
  if (n == 0) return(list(brier = NA_real_, reliability = NA_real_, resolution = NA_real_, uncertainty = NA_real_))

  brier <- mean((p - y)^2)
  bar_y <- mean(y)
  uncertainty <- bar_y * (1 - bar_y)

  n_bins <- min(10L, max(2L, as.integer(sqrt(n))))
  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1), include.lowest = TRUE, labels = FALSE)

  reliability <- 0
  resolution <- 0
  for (b in seq_len(n_bins)) {
    idx <- which(bins == b)
    if (length(idx) == 0) next
    w <- length(idx) / n
    p_bar_k <- mean(p[idx])
    y_bar_k <- mean(y[idx])
    reliability <- reliability + w * (p_bar_k - y_bar_k)^2
    resolution <- resolution + w * (y_bar_k - bar_y)^2
  }

  list(
    brier = brier,
    reliability = reliability,
    resolution = resolution,
    uncertainty = uncertainty
  )
}

metric_paired_comparison <- function(pred_a, pred_b, actual, n_boot = 1000L, seed = 42L) {
  pa <- clamp_prob_eval(pred_a)
  pb <- clamp_prob_eval(pred_b)
  y <- as.numeric(actual)
  ok <- !is.na(pa) & !is.na(pb) & !is.na(y)
  pa <- pa[ok]
  pb <- pb[ok]
  y <- y[ok]
  n <- length(pa)
  if (n < 20) {
    return(list(
      n = n, logloss_diff = NA_real_, brier_diff = NA_real_,
      logloss_p = NA_real_, brier_p = NA_real_,
      logloss_ci_lo = NA_real_, logloss_ci_hi = NA_real_,
      brier_ci_lo = NA_real_, brier_ci_hi = NA_real_,
      a_better_logloss = NA, a_better_brier = NA
    ))
  }

  ll_a <- -(y * log(pa) + (1 - y) * log(1 - pa))
  ll_b <- -(y * log(pb) + (1 - y) * log(1 - pb))
  br_a <- (pa - y)^2
  br_b <- (pb - y)^2
  ll_diff <- ll_a - ll_b
  br_diff <- br_a - br_b
  obs_ll <- mean(ll_diff)
  obs_br <- mean(br_diff)

  set.seed(seed)
  boot_ll <- numeric(n_boot)
  boot_br <- numeric(n_boot)
  for (i in seq_len(n_boot)) {
    idx <- sample.int(n, n, replace = TRUE)
    boot_ll[i] <- mean(ll_diff[idx])
    boot_br[i] <- mean(br_diff[idx])
  }

  ll_p <- mean(boot_ll > 0)
  if (obs_ll < 0) ll_p <- 1 - ll_p
  ll_p <- 2 * min(ll_p, 1 - ll_p)

  br_p <- mean(boot_br > 0)
  if (obs_br < 0) br_p <- 1 - br_p
  br_p <- 2 * min(br_p, 1 - br_p)

  list(
    n = n,
    logloss_diff = obs_ll,
    brier_diff = obs_br,
    logloss_p = ll_p,
    brier_p = br_p,
    logloss_ci_lo = quantile(boot_ll, 0.025, names = FALSE),
    logloss_ci_hi = quantile(boot_ll, 0.975, names = FALSE),
    brier_ci_lo = quantile(boot_br, 0.025, names = FALSE),
    brier_ci_hi = quantile(boot_br, 0.975, names = FALSE),
    a_better_logloss = obs_ll < 0,
    a_better_brier = obs_br < 0
  )
}

metric_paired_comparison_block <- function(pred_a, pred_b, actual,
                                           dates = NULL,
                                           folds = NULL,
                                           n_boot = 1000L,
                                           seed = 42L,
                                           block_length = 14L,
                                           block_mode = c("fold", "date", "iid")) {
  block_mode <- match.arg(block_mode)
  if (identical(block_mode, "iid")) {
    out <- metric_paired_comparison(pred_a, pred_b, actual, n_boot = n_boot, seed = seed)
    out$block_mode <- "iid"
    out$block_length <- NA_integer_
    return(out)
  }

  pa <- clamp_prob_eval(pred_a)
  pb <- clamp_prob_eval(pred_b)
  y <- as.numeric(actual)
  ok <- !is.na(pa) & !is.na(pb) & !is.na(y)
  if (!is.null(dates)) {
    d <- as.Date(dates)
    ok <- ok & !is.na(d)
  } else {
    d <- rep(as.Date(NA), length(pa))
  }
  if (!is.null(folds)) {
    f <- as.character(folds)
  } else {
    f <- rep(NA_character_, length(pa))
  }
  pa <- pa[ok]
  pb <- pb[ok]
  y <- y[ok]
  d <- d[ok]
  f <- f[ok]
  n <- length(pa)
  if (n < 20) {
    return(list(
      n = n, logloss_diff = NA_real_, brier_diff = NA_real_,
      logloss_p = NA_real_, brier_p = NA_real_,
      logloss_ci_lo = NA_real_, logloss_ci_hi = NA_real_,
      brier_ci_lo = NA_real_, brier_ci_hi = NA_real_,
      a_better_logloss = NA, a_better_brier = NA,
      block_mode = block_mode, block_length = as.integer(block_length)
    ))
  }

  if (identical(block_mode, "date") && any(!is.na(d))) {
    ord <- order(d)
  } else if (identical(block_mode, "fold") && any(!is.na(f))) {
    ord <- order(f, d)
  } else {
    ord <- seq_len(n)
  }
  pa <- pa[ord]
  pb <- pb[ord]
  y <- y[ord]

  ll_a <- -(y * log(pa) + (1 - y) * log(1 - pa))
  ll_b <- -(y * log(pb) + (1 - y) * log(1 - pb))
  br_a <- (pa - y)^2
  br_b <- (pb - y)^2
  ll_diff <- ll_a - ll_b
  br_diff <- br_a - br_b
  obs_ll <- mean(ll_diff)
  obs_br <- mean(br_diff)

  block_length <- suppressWarnings(as.integer(block_length))
  if (is.na(block_length) || block_length < 1L) block_length <- 14L
  block_length <- min(block_length, n)

  boot_stat <- function(z, ...) mean(z, na.rm = TRUE)
  set.seed(seed)
  if (requireNamespace("boot", quietly = TRUE)) {
    boot_ll <- as.numeric(boot::tsboot(ll_diff, statistic = boot_stat,
                                       R = as.integer(n_boot), l = block_length,
                                       sim = "fixed")$t)
    boot_br <- as.numeric(boot::tsboot(br_diff, statistic = boot_stat,
                                       R = as.integer(n_boot), l = block_length,
                                       sim = "fixed")$t)
  } else {
    starts <- seq_len(max(1L, n - block_length + 1L))
    draw_blocks <- function(vals) {
      replicate(as.integer(n_boot), {
        pieces <- numeric(0)
        while (length(pieces) < n) {
          s <- sample(starts, 1L)
          pieces <- c(pieces, vals[s:min(n, s + block_length - 1L)])
        }
        mean(pieces[seq_len(n)], na.rm = TRUE)
      })
    }
    boot_ll <- draw_blocks(ll_diff)
    boot_br <- draw_blocks(br_diff)
  }

  ll_p <- mean(boot_ll > 0, na.rm = TRUE)
  if (obs_ll < 0) ll_p <- 1 - ll_p
  ll_p <- 2 * min(ll_p, 1 - ll_p)

  br_p <- mean(boot_br > 0, na.rm = TRUE)
  if (obs_br < 0) br_p <- 1 - br_p
  br_p <- 2 * min(br_p, 1 - br_p)

  list(
    n = n,
    logloss_diff = obs_ll,
    brier_diff = obs_br,
    logloss_p = ll_p,
    brier_p = br_p,
    logloss_ci_lo = quantile(boot_ll, 0.025, names = FALSE, na.rm = TRUE),
    logloss_ci_hi = quantile(boot_ll, 0.975, names = FALSE, na.rm = TRUE),
    brier_ci_lo = quantile(boot_br, 0.025, names = FALSE, na.rm = TRUE),
    brier_ci_hi = quantile(boot_br, 0.975, names = FALSE, na.rm = TRUE),
    a_better_logloss = obs_ll < 0,
    a_better_brier = obs_br < 0,
    block_mode = block_mode,
    block_length = as.integer(block_length)
  )
}

metric_apply_bh <- function(df, p_cols) {
  out <- as_tibble(df %||% tibble())
  for (nm in intersect(as.character(p_cols), names(out))) {
    vals <- suppressWarnings(as.numeric(out[[nm]]))
    adj <- rep(NA_real_, length(vals))
    ok <- is.finite(vals)
    if (any(ok)) adj[ok] <- p.adjust(vals[ok], method = "BH")
    out[[paste0(nm, "_bh")]] <- adj
  }
  out
}

metric_permutation_uplift <- function(pred_a, pred_b, actual, n_perm = 1000L, seed = 42L) {
  pa <- clamp_prob_eval(pred_a)
  pb <- clamp_prob_eval(pred_b)
  y <- as.numeric(actual)
  ok <- !is.na(pa) & !is.na(pb) & !is.na(y)
  pa <- pa[ok]
  pb <- pb[ok]
  y <- y[ok]
  n <- length(pa)
  if (n < 20) return(list(n = n, obs_diff = NA_real_, p_value = NA_real_))

  ll_a <- mean(-(y * log(pa) + (1 - y) * log(1 - pa)))
  ll_b <- mean(-(y * log(pb) + (1 - y) * log(1 - pb)))
  obs_diff <- ll_a - ll_b

  set.seed(seed)
  perm_diffs <- numeric(n_perm)
  for (i in seq_len(n_perm)) {
    swap <- runif(n) > 0.5
    pa_s <- ifelse(swap, pb, pa)
    pb_s <- ifelse(swap, pa, pb)
    perm_diffs[i] <- mean(-(y * log(pa_s) + (1 - y) * log(1 - pa_s))) -
                     mean(-(y * log(pb_s) + (1 - y) * log(1 - pb_s)))
  }

  p_val <- mean(abs(perm_diffs) >= abs(obs_diff))
  list(n = n, obs_diff = obs_diff, p_value = p_val)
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
  cal <- metric_calibration_slope_intercept(pred, actual)
  sharp <- metric_sharpness_decomposition(pred, actual)
  list(
    logloss = metric_logloss(pred, actual),
    brier = metric_brier(pred, actual),
    ece = metric_ece(pred, actual, n_bins = n_bins),
    mce = metric_mce(pred, actual, n_bins = n_bins),
    directional_accuracy = metric_directional_accuracy(pred, actual),
    calibration_slope = cal$slope,
    calibration_intercept = cal$intercept,
    calibration_r2 = cal$r_squared,
    sharpness_reliability = sharp$reliability,
    sharpness_resolution = sharp$resolution,
    sharpness_uncertainty = sharp$uncertainty,
    reliability = reliability_bins(pred, actual, n_bins = n_bins)
  )
}

evaluate_multi_model <- function(df,
                                 actual_col = "actual",
                                 model_cols = c("model_raw", "model_cal", "model_blended", "market"),
                                 odds_col = NULL,
                                 n_bins = 10L,
                                 n_boot = 1000L) {
  actual <- as.numeric(df[[actual_col]])
  available <- intersect(model_cols, names(df))
  if (length(available) == 0) return(list(per_model = tibble(), comparisons = tibble()))

  per_model <- bind_rows(lapply(available, function(mc) {
    pred <- suppressWarnings(as.numeric(df[[mc]]))
    ok <- !is.na(pred) & !is.na(actual)
    if (sum(ok) < 10) {
      return(tibble(model = mc, n = sum(ok), logloss = NA_real_, brier = NA_real_,
                    ece = NA_real_, mce = NA_real_, directional_accuracy = NA_real_,
                    cal_slope = NA_real_, cal_intercept = NA_real_, cal_r2 = NA_real_,
                    sharp_reliability = NA_real_, sharp_resolution = NA_real_))
    }
    pred_ok <- pred[ok]
    actual_ok <- actual[ok]
    cal <- metric_calibration_slope_intercept(pred_ok, actual_ok)
    sharp <- metric_sharpness_decomposition(pred_ok, actual_ok)
    tibble(
      model = mc,
      n = sum(ok),
      logloss = metric_logloss(pred_ok, actual_ok),
      brier = metric_brier(pred_ok, actual_ok),
      ece = metric_ece(pred_ok, actual_ok, n_bins = n_bins),
      mce = metric_mce(pred_ok, actual_ok, n_bins = n_bins),
      directional_accuracy = metric_directional_accuracy(pred_ok, actual_ok),
      cal_slope = cal$slope,
      cal_intercept = cal$intercept,
      cal_r2 = cal$r_squared,
      sharp_reliability = sharp$reliability,
      sharp_resolution = sharp$resolution
    )
  }))

  comparisons <- tibble()
  if (length(available) >= 2) {
    pairs <- combn(available, 2, simplify = FALSE)
    comparisons <- bind_rows(lapply(pairs, function(pair) {
      pa <- suppressWarnings(as.numeric(df[[pair[1]]]))
      pb <- suppressWarnings(as.numeric(df[[pair[2]]]))
      ok <- !is.na(pa) & !is.na(pb) & !is.na(actual)
      if (sum(ok) < 20) {
        return(tibble(model_a = pair[1], model_b = pair[2], n = sum(ok),
                      logloss_diff = NA_real_, brier_diff = NA_real_,
                      logloss_p = NA_real_, brier_p = NA_real_,
                      a_better_logloss = NA, a_better_brier = NA))
      }
      comp <- metric_paired_comparison(pa[ok], pb[ok], actual[ok], n_boot = n_boot)
      tibble(
        model_a = pair[1], model_b = pair[2], n = comp$n,
        logloss_diff = comp$logloss_diff, brier_diff = comp$brier_diff,
        logloss_p = comp$logloss_p, brier_p = comp$brier_p,
        a_better_logloss = comp$a_better_logloss, a_better_brier = comp$a_better_brier
      )
    }))
  }

  roi_tbl <- tibble()
  pk_tbl <- tibble()
  if (!is.null(odds_col) && odds_col %in% names(df)) {
    odds <- suppressWarnings(as.numeric(df[[odds_col]]))
    best_model <- if (nrow(per_model) > 0) per_model$model[which.min(per_model$logloss)] else available[1]
    pred_best <- suppressWarnings(as.numeric(df[[best_model]]))
    ok <- !is.na(pred_best) & !is.na(actual) & !is.na(odds) & is.finite(odds) & odds != 0
    if (sum(ok) >= 10) {
      roi_tbl <- metric_roi_by_decile(pred_best[ok], actual[ok], odds[ok])
      pk_tbl <- metric_precision_at_k(pred_best[ok], actual[ok])
    }
  }

  list(per_model = per_model, comparisons = comparisons, roi = roi_tbl, precision_at_k = pk_tbl)
}

## =============================================================================
## Sprint 34: Extended Statistical Tests
## =============================================================================

## Diebold-Mariano test for forecast comparison (HAC variance)
metric_diebold_mariano <- function(pred_a, pred_b, actual, loss = "squared") {
  pa <- clamp_prob_eval(pred_a)
  pb <- clamp_prob_eval(pred_b)
  y  <- as.numeric(actual)
  ok <- !is.na(pa) & !is.na(pb) & !is.na(y)
  pa <- pa[ok]; pb <- pb[ok]; y <- y[ok]
  n  <- length(y)
  if (n < 20) {
    out <- list(stat = NA_real_, p_value = NA_real_, n = n,
                mean_diff = NA_real_, a_better = NA)
    attr(out, "dm_stat_raw") <- NA_real_
    attr(out, "method") <- "insufficient_n"
    return(out)
  }

  if (loss == "squared") {
    ea <- (pa - y)^2
    eb <- (pb - y)^2
  } else {
    ea <- abs(pa - y)
    eb <- abs(pb - y)
  }
  d <- ea - eb
  d_bar <- mean(d)

  ## Newey-West HAC variance (lag = floor(n^(1/3)))
  max_lag <- max(1L, floor(n^(1/3)))
  gamma_0 <- var(d)
  hac_var <- gamma_0
  for (j in seq_len(max_lag)) {
    w <- 1 - j / (max_lag + 1)
    gamma_j <- mean((d[1:(n - j)] - d_bar) * (d[(1 + j):n] - d_bar))
    hac_var <- hac_var + 2 * w * gamma_j
  }
  hac_var <- max(hac_var, 1e-12)
  dm_stat <- d_bar / sqrt(hac_var / n)
  h <- 1
  if (n < 150L) {
    hln_scale <- sqrt((n + 1 - 2 * h + h * (h - 1) / n) / n)
    dm_hln <- dm_stat * hln_scale
    p_value <- 2 * pt(-abs(dm_hln), df = n - 1)
    method <- "HLN_t"
    stat_out <- dm_hln
  } else {
    p_value <- 2 * pnorm(-abs(dm_stat))
    method <- "normal"
    stat_out <- dm_stat
  }

  out <- list(stat = stat_out, p_value = p_value, n = n,
              mean_diff = d_bar, a_better = d_bar < 0)
  attr(out, "dm_stat_raw") <- dm_stat
  attr(out, "method") <- method
  out
}

## AUC/ROC curve — pure R trapezoidal implementation (no pROC dependency)
metric_auc_roc <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y) & (y == 0 | y == 1)
  p <- p[ok]; y <- y[ok]
  n <- length(y)
  n1 <- sum(y == 1); n0 <- n - n1
  if (n < 10 || n1 < 2 || n0 < 2)
    return(list(auc = NA_real_, roc_curve = tibble(), n = n, se_auc = NA_real_, ci_lower = NA_real_, ci_upper = NA_real_))

  ord <- order(p, decreasing = TRUE)
  p_s <- p[ord]; y_s <- y[ord]

  tpr <- numeric(n + 1); fpr <- numeric(n + 1); thresh <- numeric(n + 1)
  tp <- 0; fp <- 0
  tpr[1] <- 0; fpr[1] <- 0; thresh[1] <- Inf
  for (i in seq_len(n)) {
    if (y_s[i] == 1) tp <- tp + 1 else fp <- fp + 1
    tpr[i + 1] <- tp / n1
    fpr[i + 1] <- fp / n0
    thresh[i + 1] <- p_s[i]
  }

  ## Trapezoidal AUC
  auc <- sum(diff(fpr) * (tpr[-1] + tpr[-(n + 1)]) / 2)

  ## DeLong SE approximation
  q1 <- auc / (2 - auc)
  q2 <- 2 * auc^2 / (1 + auc)
  se_auc <- sqrt((auc * (1 - auc) + (n1 - 1) * (q1 - auc^2) + (n0 - 1) * (q2 - auc^2)) / (n1 * n0))

  ## Keep ~100 points for the ROC curve table
  keep <- unique(c(1, seq(1, n + 1, length.out = min(100, n + 1)), n + 1))
  keep <- sort(unique(round(keep)))
  roc_tbl <- tibble(threshold = thresh[keep], tpr = tpr[keep], fpr = fpr[keep])

  list(auc = auc, roc_curve = roc_tbl, n = n, se_auc = se_auc,
       ci_lower = max(0, auc - 1.96 * se_auc), ci_upper = min(1, auc + 1.96 * se_auc))
}

## Kolmogorov-Smirnov distribution test — model discrimination
metric_ks_test <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y) & (y == 0 | y == 1)
  p <- p[ok]; y <- y[ok]
  p_hit  <- p[y == 1]
  p_miss <- p[y == 0]
  if (length(p_hit) < 5 || length(p_miss) < 5)
    return(list(ks_stat = NA_real_, p_value = NA_real_, n_hit = length(p_hit), n_miss = length(p_miss)))

  ks <- ks.test(p_hit, p_miss)
  list(ks_stat = unname(ks$statistic), p_value = ks$p.value, n_hit = length(p_hit), n_miss = length(p_miss))
}

## Shapiro-Wilk normality test on prediction residuals
metric_shapiro_residuals <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  r <- (y - p)[ok]
  n <- length(r)
  if (n < 10) return(list(w_stat = NA_real_, p_value = NA_real_, n = n, sample_used = n))

  samp <- if (n > 5000) sample(r, 5000) else r
  sw <- shapiro.test(samp)
  list(w_stat = unname(sw$statistic), p_value = sw$p.value, n = n, sample_used = length(samp))
}

## Levene's test for homogeneity of variance across groups
metric_levene_test <- function(residuals, group) {
  ok <- !is.na(residuals) & !is.na(group)
  r <- residuals[ok]; g <- as.factor(group[ok])
  levels_g <- levels(g)
  if (length(levels_g) < 2 || length(r) < 10)
    return(list(f_stat = NA_real_, p_value = NA_real_, df1 = NA_integer_, df2 = NA_integer_, group_variances = list()))

  ## Levene with median (Brown-Forsythe variant, more robust)
  medians <- tapply(r, g, median)
  z <- abs(r - medians[g])
  fit <- summary(aov(z ~ g))
  f_stat <- fit[[1]]["g", "F value"]
  p_value <- fit[[1]]["g", "Pr(>F)"]
  gvar <- as.list(tapply(r, g, var))

  list(f_stat = f_stat, p_value = p_value,
       df1 = length(levels_g) - 1L, df2 = length(r) - length(levels_g),
       group_variances = gvar)
}

## McNemar test for before/after classification comparison
metric_mcnemar <- function(pred_before, pred_after, actual, threshold = 0.5) {
  pb <- clamp_prob_eval(pred_before)
  pa <- clamp_prob_eval(pred_after)
  y  <- as.numeric(actual)
  ok <- !is.na(pb) & !is.na(pa) & !is.na(y) & (y == 0 | y == 1)
  pb <- pb[ok]; pa <- pa[ok]; y <- y[ok]
  n <- length(y)
  if (n < 20) {
    out <- list(chi2 = NA_real_, p_value = NA_real_, n = n,
                before_accuracy = NA_real_, after_accuracy = NA_real_)
    attr(out, "b") <- NA_integer_
    attr(out, "c") <- NA_integer_
    attr(out, "correct") <- NA
    return(out)
  }

  correct_b <- as.integer((pb >= threshold) == y)
  correct_a <- as.integer((pa >= threshold) == y)

  ## Off-diagonal counts
  b <- sum(correct_b == 1 & correct_a == 0)  # before right, after wrong
  c_val <- sum(correct_b == 0 & correct_a == 1)  # before wrong, after right

  if (b + c_val < 1) {
    out <- list(chi2 = 0, p_value = 1, n = n,
                before_accuracy = mean(correct_b), after_accuracy = mean(correct_a))
    attr(out, "b") <- b
    attr(out, "c") <- c_val
    attr(out, "correct") <- FALSE
    return(out)
  }

  ## Exact binomial if counts small, else chi-squared approximation
  if (b + c_val < 25) {
    p_value <- binom.test(c_val, b + c_val, 0.5)$p.value
    chi2 <- (b - c_val)^2 / (b + c_val)
    correct <- FALSE
  } else {
    correct <- (b + c_val) < 50
    mt <- mcnemar.test(matrix(c(sum(correct_b & correct_a), b, c_val,
                                 sum(!correct_b & !correct_a)), nrow = 2),
                        correct = correct)
    chi2 <- unname(mt$statistic)
    p_value <- mt$p.value
  }

  out <- list(chi2 = chi2, p_value = p_value, n = n,
              before_accuracy = mean(correct_b), after_accuracy = mean(correct_a))
  attr(out, "b") <- b
  attr(out, "c") <- c_val
  attr(out, "correct") <- correct
  out
}

print_metrics_eval <- function(metrics, title = "Evaluation Metrics") {
  cat(sprintf("\n%s\n", title))
  cat("----------------------------------------\n")
  cat(sprintf("Logloss: %.6f\n", metrics$logloss))
  cat(sprintf("Brier:   %.6f\n", metrics$brier))
  cat(sprintf("ECE:     %.6f\n", metrics$ece))
  if (!is.null(metrics$mce)) cat(sprintf("MCE:     %.6f\n", metrics$mce))
  if (!is.null(metrics$directional_accuracy)) cat(sprintf("Dir Acc: %.4f\n", metrics$directional_accuracy))
  if (!is.null(metrics$calibration_slope)) cat(sprintf("Cal Slope: %.4f  Intercept: %.4f\n", metrics$calibration_slope, metrics$calibration_intercept))
  cat("Reliability bins:\n")
  print(metrics$reliability)
}
