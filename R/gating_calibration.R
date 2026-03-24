## =============================================================================
## Post-Shrinkage Gating Calibration
## =============================================================================
## This layer calibrates published probabilities (after model-market shrinkage).
## It is trained per market/stat type with time-aware CV and applied at publish.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!exists("clamp_prob_eval", mode = "function") && file.exists(file.path("R", "metrics_eval.R"))) {
  source(file.path("R", "metrics_eval.R"))
}
if (!exists("create_walkforward_splits", mode = "function") && file.exists(file.path("R", "cv_walkforward.R"))) {
  source(file.path("R", "cv_walkforward.R"))
}
if (!exists("metric_logloss", mode = "function") && file.exists(file.path("R", "metrics_eval.R"))) {
  source(file.path("R", "metrics_eval.R"))
}
if (!exists("select_calibrator_for_stat", mode = "function") && file.exists(file.path("R", "calibration_apply.R"))) {
  source(file.path("R", "calibration_apply.R"))
}
if (!exists("predict_calibrator", mode = "function") && file.exists(file.path("R", "calibration_fit.R"))) {
  source(file.path("R", "calibration_fit.R"))
}

.gcal_fit_logistic <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- suppressWarnings(as.numeric(actual))
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 30L || length(unique(y)) < 2L) return(NULL)
  df <- data.frame(y = y, logit_pred = qlogis(p))
  mdl <- tryCatch(glm(y ~ logit_pred, data = df, family = binomial()), error = function(e) NULL)
  if (is.null(mdl)) return(NULL)
  list(method = "logistic", model = mdl)
}

.gcal_fit_beta <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- suppressWarnings(as.numeric(actual))
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 30L || length(unique(y)) < 2L) return(NULL)
  df <- data.frame(
    y = y,
    log_p = log(p),
    log_1mp = log1p(-p)
  )
  mdl <- tryCatch(glm(y ~ log_p + log_1mp, data = df, family = binomial()), error = function(e) NULL)
  if (is.null(mdl)) return(NULL)
  list(method = "beta", model = mdl)
}

## Isotonic regression calibrator (nonparametric — gold standard for calibration).
## Uses pool-adjacent-violators algorithm via stats::isoreg().
## Robust to distributional misspecification; preferred by professional modelers.
.gcal_fit_isotonic <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- suppressWarnings(as.numeric(actual))
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 30L || length(unique(y)) < 2L) return(NULL)
  ord <- order(p)
  iso <- tryCatch(stats::isoreg(p[ord], y[ord]), error = function(e) NULL)
  if (is.null(iso)) return(NULL)
  ## Store the step function for prediction via approxfun
  ## stepfun.isoreg gives cumulative isotonic fit
  cal_vals <- iso$yf
  cal_x    <- p[ord]
  ## Use linear interpolation between isotonic knots for smooth prediction
  interp_fn <- tryCatch(
    stats::approxfun(cal_x, cal_vals, method = "linear", rule = 2, ties = mean),
    error = function(e) NULL
  )
  if (is.null(interp_fn)) return(NULL)
  list(method = "isotonic", model = interp_fn)
}

predict_gating_calibrator <- function(calibrator, pred) {
  p <- clamp_prob_eval(pred)
  if (is.null(calibrator)) return(p)
  method <- tolower(as.character(calibrator$method %||% ""))
  mdl <- calibrator$model %||% calibrator
  out <- p

  if (identical(method, "identity")) {
    out <- p
  } else if (identical(method, "logistic")) {
    out <- tryCatch(
      predict(mdl, newdata = data.frame(logit_pred = qlogis(p)), type = "response"),
      error = function(e) p
    )
  } else if (identical(method, "beta")) {
    out <- tryCatch(
      predict(mdl, newdata = data.frame(log_p = log(p), log_1mp = log1p(-p)), type = "response"),
      error = function(e) p
    )
  } else if (identical(method, "isotonic")) {
    ## mdl is an approxfun — call it directly on probability values
    out <- tryCatch(
      mdl(p),
      error = function(e) p
    )
  } else if (identical(method, "legacy") && exists("predict_calibrator", mode = "function")) {
    out <- tryCatch(
      predict_calibrator(mdl, p),
      error = function(e) p
    )
  }

  clamp_prob_eval(out)
}

.gcal_guard_shift <- function(raw_pred, calibrated_pred) {
  raw <- clamp_prob_eval(raw_pred)
  cal <- clamp_prob_eval(calibrated_pred)
  if (length(raw) != length(cal) || length(raw) == 0) {
    return(list(pred = cal, guarded = FALSE, reason = NA_character_))
  }

  max_mean_shift <- if (exists("GATING_CALIBRATION_MAX_MEAN_SHIFT")) {
    suppressWarnings(as.numeric(GATING_CALIBRATION_MAX_MEAN_SHIFT))
  } else {
    0.04
  }
  max_median_abs_shift <- if (exists("GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT")) {
    suppressWarnings(as.numeric(GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT))
  } else {
    0.10
  }
  min_spread_ratio <- if (exists("GATING_CALIBRATION_MIN_SPREAD_RATIO")) {
    suppressWarnings(as.numeric(GATING_CALIBRATION_MIN_SPREAD_RATIO))
  } else {
    0.50
  }
  fallback_raw <- if (exists("GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW")) {
    isTRUE(GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW)
  } else {
    TRUE
  }

  if (!is.finite(max_mean_shift) || max_mean_shift <= 0) max_mean_shift <- 0.04
  if (!is.finite(max_median_abs_shift) || max_median_abs_shift <= 0) max_median_abs_shift <- 0.10
  if (!is.finite(min_spread_ratio) || min_spread_ratio < 0 || min_spread_ratio > 1) min_spread_ratio <- 0.50

  delta <- cal - raw
  mean_shift <- suppressWarnings(mean(delta, na.rm = TRUE))
  med_abs_shift <- suppressWarnings(stats::median(abs(delta), na.rm = TRUE))
  raw_sd <- suppressWarnings(stats::sd(raw, na.rm = TRUE))
  cal_sd <- suppressWarnings(stats::sd(cal, na.rm = TRUE))
  spread_ratio <- if (is.finite(raw_sd) && raw_sd > 1e-9 && is.finite(cal_sd)) cal_sd / raw_sd else 1

  violated <- character()
  if (is.finite(mean_shift) && abs(mean_shift) > max_mean_shift) {
    violated <- c(violated, sprintf("mean_shift=%.4f", mean_shift))
  }
  if (is.finite(med_abs_shift) && med_abs_shift > max_median_abs_shift) {
    violated <- c(violated, sprintf("median_abs_shift=%.4f", med_abs_shift))
  }
  if (is.finite(spread_ratio) && spread_ratio < min_spread_ratio) {
    violated <- c(violated, sprintf("spread_ratio=%.4f", spread_ratio))
  }

  if (length(violated) == 0) {
    return(list(pred = cal, guarded = FALSE, reason = NA_character_))
  }

  ## Blended fallback: when spread_ratio is too low but > 0.01, blend raw and

  ## calibrated predictions to achieve min_spread_ratio.  This preserves partial
  ## calibration (reducing overconfidence) without destroying all signal.
  ## For perfectly correlated raw/cal: sd(blend) ≈ alpha*sd_cal + (1-alpha)*sd_raw
  ## Solving for alpha: alpha = (1 - min_spread_ratio) / (1 - spread_ratio)
  use_blend <- FALSE
  if (is.finite(spread_ratio) && spread_ratio > 0.01 && spread_ratio < min_spread_ratio) {
    alpha_cal <- (1 - min_spread_ratio) / (1 - spread_ratio)
    alpha_cal <- max(0, min(1, alpha_cal))
    blended <- alpha_cal * cal + (1 - alpha_cal) * raw
    ## Verify blended mean_shift is acceptable
    blend_delta <- blended - raw
    blend_mean_shift <- suppressWarnings(mean(blend_delta, na.rm = TRUE))
    blend_med_abs   <- suppressWarnings(stats::median(abs(blend_delta), na.rm = TRUE))
    if (is.finite(blend_mean_shift) && abs(blend_mean_shift) <= max_mean_shift &&
        is.finite(blend_med_abs) && blend_med_abs <= max_median_abs_shift) {
      use_blend <- TRUE
    } else if (is.finite(blend_mean_shift) && abs(blend_mean_shift) <= max_mean_shift * 1.5) {
      ## Allow modest overshoot on mean_shift when blend substantially helps spread
      use_blend <- TRUE
    }
  }

  if (use_blend) {
    return(list(
      pred = clamp_prob_eval(blended),
      guarded = TRUE,
      reason = sprintf("blended(alpha=%.3f); %s", alpha_cal, paste(violated, collapse = "; "))
    ))
  }

  out <- if (fallback_raw) raw else cal
  list(
    pred = clamp_prob_eval(out),
    guarded = TRUE,
    reason = paste(violated, collapse = "; ")
  )
}

.gcal_fit_dispatch <- function(method) {
  m <- tolower(as.character(method %||% ""))
  if (identical(m, "logistic")) return(.gcal_fit_logistic)
  if (identical(m, "beta")) return(.gcal_fit_beta)
  if (identical(m, "isotonic")) return(.gcal_fit_isotonic)
  NULL
}

.gcal_eval_splits <- function(df, splits, method) {
  m <- tolower(as.character(method %||% ""))
  fit_fn <- .gcal_fit_dispatch(m)
  if (!identical(m, "identity") && is.null(fit_fn)) return(tibble())
  out <- list()
  for (i in seq_along(splits)) {
    sp <- splits[[i]]
    tr <- df[sp$train_idx, , drop = FALSE]
    te <- df[sp$test_idx, , drop = FALSE]
    if (nrow(tr) < 30L || nrow(te) < 10L) next
    p_hat <- if (identical(m, "identity")) {
      clamp_prob_eval(te$pred)
    } else {
      cal <- tryCatch(
        fit_fn(tr$pred, tr$actual),
        error = function(e) NULL
      )
      if (is.null(cal)) next
      tryCatch(
        predict_gating_calibrator(cal, te$pred),
        error = function(e) rep(NA_real_, nrow(te))
      )
    }
    keep <- !is.na(p_hat) & !is.na(te$actual)
    if (!any(keep)) next
    y <- suppressWarnings(as.numeric(te$actual[keep]))
    p <- clamp_prob_eval(p_hat[keep])

    ## Brier skill score vs market baseline (BSS > 0 = beats market)
    ## Market baseline = 0.50 for a fair coin; use base rate of
    ## training set as a more principled reference.
    brier_model <- metric_brier(p, y)
    base_rate <- mean(
      suppressWarnings(as.numeric(tr$actual)),
      na.rm = TRUE
    )
    if (!is.finite(base_rate)) base_rate <- 0.5
    brier_ref <- mean((base_rate - y)^2, na.rm = TRUE)
    bss <- if (is.finite(brier_ref) && brier_ref > 1e-9) {
      1 - brier_model / brier_ref
    } else {
      NA_real_
    }

    ## Calibration slope via logistic regression on test fold
    ## (professional standard: slope=1, intercept=0 = perfect)
    cal_slope <- tryCatch({
      cdf <- data.frame(
        y = y, logit_p = qlogis(clamp_prob_eval(p))
      )
      cm <- glm(y ~ logit_p, data = cdf, family = binomial())
      coef(cm)[2]
    }, error = function(e) NA_real_)

    out[[length(out) + 1L]] <- tibble(
      fold = as.integer(i),
      n = as.integer(length(y)),
      logloss = metric_logloss(p, y),
      brier = brier_model,
      bss = bss,
      ece = metric_ece(p, y, n_bins = 10L),
      accuracy = mean(
        (p >= 0.5) == (y == 1), na.rm = TRUE
      ),
      cal_slope = as.numeric(cal_slope)
    )
  }
  bind_rows(out)
}

.gcal_ci <- function(x, conf = 0.95) {
  v <- suppressWarnings(as.numeric(x))
  v <- v[is.finite(v)]
  n <- length(v)
  if (n == 0) return(c(mean = NA_real_, lo = NA_real_, hi = NA_real_, n = 0))
  m <- mean(v)
  if (n == 1) return(c(mean = m, lo = m, hi = m, n = 1))
  se <- stats::sd(v) / sqrt(n)
  z <- stats::qnorm((1 + conf) / 2)
  c(mean = m, lo = m - z * se, hi = m + z * se, n = n)
}

.gcal_should_use_identity <- function(gain,
                                      min_logloss_improvement,
                                      identity_slope = NA_real_,
                                      best_calibrated_slope = NA_real_,
                                      slope_min = if (exists("PUBLISH_CALIBRATION_SLOPE_MIN")) suppressWarnings(as.numeric(PUBLISH_CALIBRATION_SLOPE_MIN)) else 0.75,
                                      slope_max = if (exists("PUBLISH_CALIBRATION_SLOPE_MAX")) suppressWarnings(as.numeric(PUBLISH_CALIBRATION_SLOPE_MAX)) else 1.25) {
  if (!is.finite(min_logloss_improvement) || min_logloss_improvement < 0) {
    min_logloss_improvement <- 0.003
  }
  if (!is.finite(slope_min)) slope_min <- 0.75
  if (!is.finite(slope_max)) slope_max <- 1.25

  id_slope <- suppressWarnings(as.numeric(identity_slope))
  best_slope <- suppressWarnings(as.numeric(best_calibrated_slope))
  id_in_band <- is.finite(id_slope) && id_slope >= slope_min && id_slope <= slope_max
  best_in_band <- is.finite(best_slope) && best_slope >= slope_min && best_slope <= slope_max
  id_dist <- if (is.finite(id_slope)) abs(id_slope - 1) else Inf
  best_dist <- if (is.finite(best_slope)) abs(best_slope - 1) else Inf

  ## If the calibrated method only wins on a small logloss gain but produces a
  ## materially worse calibration slope (especially outside governance band),
  ## keep identity to avoid side-bias amplification from over-compressed tails.
  slope_override_gain <- max(min_logloss_improvement * 4, 0.01)
  if (is.finite(gain) && gain >= min_logloss_improvement && gain < slope_override_gain) {
    if (isTRUE(id_in_band) && !isTRUE(best_in_band)) return(TRUE)
    if (is.finite(id_dist) && is.finite(best_dist) && (best_dist - id_dist) > 0.20) return(TRUE)
  }

  use_identity <- (!is.finite(gain) || gain < min_logloss_improvement)
  if (!isTRUE(use_identity)) return(FALSE)

  best_is_better_cal <- (best_in_band && !id_in_band) || (is.finite(best_dist) && best_dist + 1e-9 < id_dist)

  if (isTRUE(best_is_better_cal)) return(FALSE)
  TRUE
}

.gcal_pick_best_calibrated_row <- function(method_tbl,
                                           min_logloss_improvement = 0.003,
                                           slope_min = if (exists("PUBLISH_CALIBRATION_SLOPE_MIN")) suppressWarnings(as.numeric(PUBLISH_CALIBRATION_SLOPE_MIN)) else 0.75,
                                           slope_max = if (exists("PUBLISH_CALIBRATION_SLOPE_MAX")) suppressWarnings(as.numeric(PUBLISH_CALIBRATION_SLOPE_MAX)) else 1.25) {
  tbl <- as_tibble(method_tbl %||% tibble()) %>%
    filter(tolower(method) != "identity", is.finite(cv_logloss), is.finite(cv_brier))
  if (nrow(tbl) == 0) return(tibble())
  if (!is.finite(min_logloss_improvement) || min_logloss_improvement < 0) min_logloss_improvement <- 0.003
  if (!is.finite(slope_min)) slope_min <- 0.75
  if (!is.finite(slope_max)) slope_max <- 1.25

  best_ll <- suppressWarnings(min(tbl$cv_logloss, na.rm = TRUE))
  cand <- tbl %>%
    mutate(
      .slope = suppressWarnings(as.numeric(cv_cal_slope)),
      .slope_in_band = is.finite(.slope) & .slope >= slope_min & .slope <= slope_max,
      .slope_dist = ifelse(is.finite(.slope), abs(.slope - 1), Inf)
    )
  if (is.finite(best_ll)) {
    near_mask <- is.finite(cand$cv_logloss) & cand$cv_logloss <= best_ll + min_logloss_improvement
    if (any(near_mask, na.rm = TRUE)) cand <- cand[near_mask, , drop = FALSE]
  }
  cand %>%
    arrange(desc(.slope_in_band), .slope_dist, cv_logloss, cv_brier, cv_ece) %>%
    dplyr::select(-dplyr::any_of(c(".slope", ".slope_in_band", ".slope_dist"))) %>%
    slice(1)
}

fit_gating_calibration_models <- function(predictions_df,
                                          output_dir = if (exists("GATING_CALIBRATION_MODEL_DIR")) GATING_CALIBRATION_MODEL_DIR else file.path("calibration", "calibration_models", "gating"),
                                          stat_col = "stat_type",
                                          pred_col = "pred",
                                          actual_col = "actual",
                                          date_col = "game_date",
                                          source_col = if ("source" %in% names(predictions_df)) "source" else NULL,
                                          methods = if (exists("GATING_CALIBRATION_METHODS")) as.character(GATING_CALIBRATION_METHODS) else c("logistic", "beta")) {
  req <- c(stat_col, pred_col, actual_col, date_col)
  if (!all(req %in% names(predictions_df))) {
    stop("Missing required columns: ", paste(setdiff(req, names(predictions_df)), collapse = ", "))
  }

  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

  df <- as_tibble(predictions_df) %>%
    mutate(
      .stat = tolower(as.character(.data[[stat_col]])),
      .pred = clamp_prob_eval(.data[[pred_col]]),
      .actual = suppressWarnings(as.numeric(.data[[actual_col]])),
      .date = as.Date(.data[[date_col]]),
      .source = if (!is.null(source_col) && source_col %in% names(predictions_df)) {
        tolower(trimws(as.character(.data[[source_col]])))
      } else {
        NA_character_
      }
    ) %>%
    filter(!is.na(.stat), nzchar(.stat), !is.na(.pred), .actual %in% c(0, 1), !is.na(.date))

  ## Source exclusion: remove ALL non-real data from calibration training.
  ## Only real market-sourced prop lines are used for model fitting.
  ## This is a hard requirement — no synthetic or snapshot-archive data.
  exclude_sources <- if (exists("GATING_CALIBRATION_EXCLUDE_SOURCES")) {
    tolower(trimws(as.character(GATING_CALIBRATION_EXCLUDE_SOURCES)))
  } else {
    c("synthetic_historical", "synthetic", "snapshot_archive")
  }
  if (length(exclude_sources) > 0 && any(!is.na(df$.source))) {
    pre_n <- nrow(df)
    df <- df %>%
      filter(is.na(.source) | !(.source %in% exclude_sources))
    if (nrow(df) < pre_n && exists("log_info", mode = "function")) {
      log_info(
        "Gating calibration: excluded %d/%d rows (sources: %s)",
        pre_n - nrow(df), pre_n,
        paste(exclude_sources, collapse = ", ")
      )
    }
  }

  if (nrow(df) == 0) return(tibble())
  methods <- unique(tolower(as.character(
    methods %||% c("logistic", "beta", "isotonic")
  )))
  methods <- methods[methods %in% c("logistic", "beta", "isotonic")]
  if (length(methods) == 0) methods <- "logistic"
  eval_methods <- unique(c("identity", methods))
  min_logloss_improvement <- if (exists("GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT")) {
    suppressWarnings(as.numeric(GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT))
  } else {
    0.003
  }
  if (!is.finite(min_logloss_improvement) || min_logloss_improvement < 0) {
    min_logloss_improvement <- 0.003
  }

  ## Per-stat override: look up stat-specific logloss improvement thresholds
  ## from GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT list. Falls back

  ## to the global min_logloss_improvement when stat is not in the list.
  min_logloss_by_stat <- if (exists("GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT") &&
                             is.list(GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT)) {
    GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT
  } else {
    list()
  }

  min_rows <- if (exists("GATING_CALIBRATION_MIN_ROWS")) suppressWarnings(as.integer(GATING_CALIBRATION_MIN_ROWS)) else 75L
  if (is.na(min_rows) || min_rows < 30L) min_rows <- 75L

  idx_rows <- list()
  stats <- sort(unique(df$.stat))
  for (st in stats) {
    sub <- df %>% filter(.stat == st) %>% arrange(.date)
    if (nrow(sub) < min_rows || length(unique(sub$.actual)) < 2) next

    n <- nrow(sub)
    initial_window <- max(50L, floor(n * 0.6))
    assess_window <- max(25L, floor(n * 0.15))
    step <- max(10L, floor(assess_window / 2))
    splits <- create_walkforward_splits(
      sub$.date,
      initial_window = initial_window,
      assess_window = assess_window,
      step = step
    )
    if (length(splits) < 2L) splits <- create_blocked_folds(sub$.date, k = 5L)

    method_rows <- list()
    fold_map <- list()
    for (m in eval_methods) {
      fold_tbl <- .gcal_eval_splits(
        df = tibble(pred = sub$.pred, actual = sub$.actual, date = sub$.date),
        splits = splits,
        method = m
      )
      fold_map[[m]] <- fold_tbl
      ll <- .gcal_ci(fold_tbl$logloss)
      br <- .gcal_ci(fold_tbl$brier)
      bs <- .gcal_ci(
        if ("bss" %in% names(fold_tbl)) fold_tbl$bss
        else numeric(0)
      )
      ec <- .gcal_ci(fold_tbl$ece)
      ac <- .gcal_ci(fold_tbl$accuracy)
      cs <- .gcal_ci(
        if ("cal_slope" %in% names(fold_tbl)) fold_tbl$cal_slope
        else numeric(0)
      )
      method_rows[[length(method_rows) + 1L]] <- tibble(
        stat_type = st,
        method = m,
        folds = as.integer(ll["n"]),
        cv_logloss = as.numeric(ll["mean"]),
        cv_logloss_ci_lo = as.numeric(ll["lo"]),
        cv_logloss_ci_hi = as.numeric(ll["hi"]),
        cv_brier = as.numeric(br["mean"]),
        cv_brier_ci_lo = as.numeric(br["lo"]),
        cv_brier_ci_hi = as.numeric(br["hi"]),
        cv_bss = as.numeric(bs["mean"]),
        cv_bss_ci_lo = as.numeric(bs["lo"]),
        cv_bss_ci_hi = as.numeric(bs["hi"]),
        cv_ece = as.numeric(ec["mean"]),
        cv_ece_ci_lo = as.numeric(ec["lo"]),
        cv_ece_ci_hi = as.numeric(ec["hi"]),
        cv_accuracy = as.numeric(ac["mean"]),
        cv_accuracy_ci_lo = as.numeric(ac["lo"]),
        cv_accuracy_ci_hi = as.numeric(ac["hi"]),
        cv_cal_slope = as.numeric(cs["mean"]),
        cv_cal_slope_ci_lo = as.numeric(cs["lo"]),
        cv_cal_slope_ci_hi = as.numeric(cs["hi"])
      )
    }

    method_tbl <- bind_rows(method_rows) %>%
      filter(is.finite(cv_logloss), is.finite(cv_brier)) %>%
      arrange(cv_logloss, cv_brier, cv_ece)
    if (nrow(method_tbl) == 0) next

    train_start <- min(sub$.date, na.rm = TRUE)
    train_end <- max(sub$.date, na.rm = TRUE)
    identity_row <- method_tbl %>% filter(tolower(method) == "identity") %>% slice(1)

    ## Resolve stat-specific logloss improvement threshold
    stat_logloss_threshold <- min_logloss_improvement
    if (length(min_logloss_by_stat) > 0 && st %in% names(min_logloss_by_stat)) {
      stat_val <- suppressWarnings(as.numeric(min_logloss_by_stat[[st]]))
      if (is.finite(stat_val) && stat_val >= 0) stat_logloss_threshold <- stat_val
    }

    best_calibrated <- .gcal_pick_best_calibrated_row(
      method_tbl = method_tbl,
      min_logloss_improvement = stat_logloss_threshold
    )
    if (nrow(best_calibrated) == 0) next

    use_identity <- FALSE
    if (nrow(identity_row) > 0 && is.finite(identity_row$cv_logloss[[1]])) {
      gain <- identity_row$cv_logloss[[1]] - best_calibrated$cv_logloss[[1]]
      use_identity <- .gcal_should_use_identity(
        gain = gain,
        min_logloss_improvement = stat_logloss_threshold,
        identity_slope = suppressWarnings(as.numeric(identity_row$cv_cal_slope[[1]])),
        best_calibrated_slope = suppressWarnings(as.numeric(best_calibrated$cv_cal_slope[[1]]))
      )
    }

    if (use_identity) {
      model_file <- file.path(
        output_dir,
        sprintf("gcal_identity_%s_%s_%s.rds", st, format(train_start, "%Y%m%d"), format(train_end, "%Y%m%d"))
      )
      saveRDS(list(method = "identity", model = NULL), model_file)
      idx_rows[[length(idx_rows) + 1L]] <- identity_row %>%
        mutate(
          method = "identity",
          model_file = model_file,
          train_start = as.Date(train_start),
          train_end = as.Date(train_end),
          train_rows = as.integer(nrow(sub)),
          resolved_rows = as.integer(sum(sub$.actual %in% c(0, 1), na.rm = TRUE))
        )
      next
    }

    best <- best_calibrated
    best_method <- as.character(best$method[[1]])
    fit_fn <- .gcal_fit_dispatch(best_method)
    final_cal <- tryCatch(fit_fn(sub$.pred, sub$.actual), error = function(e) NULL)
    if (is.null(final_cal)) {
      # Fallback to identity if calibrated fit fails unexpectedly.
      model_file <- file.path(
        output_dir,
        sprintf("gcal_identity_%s_%s_%s.rds", st, format(train_start, "%Y%m%d"), format(train_end, "%Y%m%d"))
      )
      saveRDS(list(method = "identity", model = NULL), model_file)
      id_fallback <- if (nrow(identity_row) > 0) identity_row else tibble(
        stat_type = st,
        method = "identity",
        folds = as.integer(length(splits)),
        cv_logloss = NA_real_,
        cv_logloss_ci_lo = NA_real_,
        cv_logloss_ci_hi = NA_real_,
        cv_brier = NA_real_,
        cv_brier_ci_lo = NA_real_,
        cv_brier_ci_hi = NA_real_,
        cv_ece = NA_real_,
        cv_ece_ci_lo = NA_real_,
        cv_ece_ci_hi = NA_real_,
        cv_accuracy = NA_real_,
        cv_accuracy_ci_lo = NA_real_,
        cv_accuracy_ci_hi = NA_real_
      )
      idx_rows[[length(idx_rows) + 1L]] <- id_fallback %>%
        mutate(
          method = "identity",
          model_file = model_file,
          train_start = as.Date(train_start),
          train_end = as.Date(train_end),
          train_rows = as.integer(nrow(sub)),
          resolved_rows = as.integer(sum(sub$.actual %in% c(0, 1), na.rm = TRUE))
        )
      next
    }

    model_file <- file.path(
      output_dir,
      sprintf("gcal_%s_%s_%s_%s.rds", best_method, st, format(train_start, "%Y%m%d"), format(train_end, "%Y%m%d"))
    )
    saveRDS(final_cal, model_file)

    idx_rows[[length(idx_rows) + 1L]] <- best %>%
      mutate(
        model_file = model_file,
        train_start = as.Date(train_start),
        train_end = as.Date(train_end),
        train_rows = as.integer(nrow(sub)),
        resolved_rows = as.integer(sum(sub$.actual %in% c(0, 1), na.rm = TRUE))
      )
  }

  idx <- if (length(idx_rows) > 0) bind_rows(idx_rows) else tibble()
  if (nrow(idx) > 0) {
    saveRDS(idx, file.path(output_dir, "gating_calibration_index.rds"))
  }
  idx
}

load_gating_calibration_index <- function(model_dir = if (exists("GATING_CALIBRATION_MODEL_DIR")) GATING_CALIBRATION_MODEL_DIR else file.path("calibration", "calibration_models", "gating")) {
  idx_file <- file.path(model_dir, "gating_calibration_index.rds")
  if (!file.exists(idx_file)) return(tibble())
  idx <- tryCatch(readRDS(idx_file), error = function(e) tibble())
  if (!inherits(idx, "data.frame")) return(tibble())
  as_tibble(idx)
}

select_gating_calibrator_for_stat <- function(stat_type,
                                              model_dir = if (exists("GATING_CALIBRATION_MODEL_DIR")) GATING_CALIBRATION_MODEL_DIR else file.path("calibration", "calibration_models", "gating"),
                                              preferred_method = NULL) {
  idx <- load_gating_calibration_index(model_dir)
  st <- tolower(as.character(stat_type))
  sub <- if (nrow(idx) > 0) idx %>% filter(tolower(stat_type) == st) else tibble()
  if (!is.null(preferred_method) && nzchar(as.character(preferred_method)) &&
      nrow(sub) > 0 && "method" %in% names(sub)) {
    pm <- tolower(as.character(preferred_method))
    sub_pm <- sub %>% filter(tolower(method) == pm)
    if (nrow(sub_pm) > 0) sub <- sub_pm
  }
  if (nrow(sub) > 0) {
    row <- sub %>% arrange(cv_logloss, cv_brier, cv_ece) %>% slice(1)
    mf <- as.character(row$model_file[[1]] %||% "")
    if (nzchar(mf) && file.exists(mf)) {
      cal <- tryCatch(readRDS(mf), error = function(e) NULL)
      if (!is.null(cal)) return(cal)
    }
  }

  allow_legacy <- if (exists("GATING_LAST_GOOD_ALLOW_LEGACY_FALLBACK")) {
    isTRUE(GATING_LAST_GOOD_ALLOW_LEGACY_FALLBACK)
  } else {
    TRUE
  }
  if (!allow_legacy || !exists("select_calibrator_for_stat", mode = "function")) return(NULL)

  legacy_dir <- if (exists("AUTO_RETRAIN_MODEL_DIR")) {
    as.character(AUTO_RETRAIN_MODEL_DIR)
  } else {
    file.path("calibration", "calibration_models")
  }
  legacy <- tryCatch(
    select_calibrator_for_stat(
      stat_type = st,
      model_dir = legacy_dir,
      preferred_method = NULL
    ),
    error = function(e) NULL
  )
  if (is.null(legacy)) return(NULL)
  list(method = "legacy", model = legacy)
}

apply_gating_calibration_vector <- function(pred,
                                            stat_type,
                                            model_dir = if (exists("GATING_CALIBRATION_MODEL_DIR")) GATING_CALIBRATION_MODEL_DIR else file.path("calibration", "calibration_models", "gating"),
                                            preferred_method = NULL) {
  p <- clamp_prob_eval(pred)
  st <- tolower(as.character(stat_type))
  out <- p
  if (!isTRUE(exists("GATING_CALIBRATION_ENABLED")) || !isTRUE(GATING_CALIBRATION_ENABLED)) {
    return(out)
  }
  if (length(out) == 0 || length(st) == 0) return(out)

  force_identity_stats <- if (exists("GATING_CALIBRATION_FORCE_IDENTITY_STATS")) {
    tolower(trimws(as.character(GATING_CALIBRATION_FORCE_IDENTITY_STATS)))
  } else {
    character()
  }

  ## Per-stat preferred method (Sprint 17): allows isotonic for points while

  ## other stats use whatever retrained best.
  per_stat_pref <- if (exists("GATING_CALIBRATION_PREFERRED_METHOD_BY_STAT")) {
    GATING_CALIBRATION_PREFERRED_METHOD_BY_STAT
  } else {
    list()
  }

  for (s in unique(st)) {
    idx <- which(st == s)
    if (s %in% force_identity_stats) next
    stat_pref <- per_stat_pref[[s]] %||% preferred_method
    cal <- select_gating_calibrator_for_stat(
      stat_type = s,
      model_dir = model_dir,
      preferred_method = stat_pref
    )
    if (is.null(cal)) next
    pred_cal <- predict_gating_calibrator(cal, p[idx])
    guard <- .gcal_guard_shift(raw_pred = p[idx], calibrated_pred = pred_cal)
    if (isTRUE(guard$guarded) && exists("log_warn", mode = "function")) {
      warned_stats <- if (exists(".gcal_guard_warned_stats", envir = .GlobalEnv, inherits = FALSE)) {
        as.character(get(".gcal_guard_warned_stats", envir = .GlobalEnv))
      } else {
        character()
      }
      if (!(s %in% warned_stats)) {
        log_warn(
          "Gating calibration guarded for stat=%s (%s); fallback=%s",
          s,
          as.character(guard$reason %||% "distribution_shift"),
          ifelse(exists("GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW") && isTRUE(GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW), "raw_pred", "calibrated")
        )
        assign(".gcal_guard_warned_stats", unique(c(warned_stats, s)), envir = .GlobalEnv)
      }
    }
    out[idx] <- guard$pred
  }
  clamp_prob_eval(out)
}

gating_calibration_catalog_summary <- function(model_dir = if (exists("GATING_CALIBRATION_MODEL_DIR")) GATING_CALIBRATION_MODEL_DIR else file.path("calibration", "calibration_models", "gating"),
                                               legacy_model_dir = if (exists("AUTO_RETRAIN_MODEL_DIR")) AUTO_RETRAIN_MODEL_DIR else file.path("calibration", "calibration_models")) {
  idx <- load_gating_calibration_index(model_dir)
  legacy_idx <- if (exists("load_calibration_index", mode = "function")) {
    tryCatch(load_calibration_index(legacy_model_dir), error = function(e) tibble())
  } else {
    tibble()
  }
  latest_train_end <- as.Date(NA)
  if (nrow(idx) > 0 && "train_end" %in% names(idx)) {
    tt <- suppressWarnings(as.Date(idx$train_end))
    if (length(tt) > 0 && any(!is.na(tt))) latest_train_end <- max(tt, na.rm = TRUE)
  }
  list(
    gating_models = as.integer(nrow(idx)),
    gating_stats = if (nrow(idx) > 0 && "stat_type" %in% names(idx)) as.integer(length(unique(as.character(idx$stat_type)))) else 0L,
    latest_train_end = latest_train_end,
    legacy_models = as.integer(nrow(legacy_idx))
  )
}

get_retraining_health <- function(log_file = if (exists("AUTO_RETRAIN_LOG_FILE")) as.character(AUTO_RETRAIN_LOG_FILE) else file.path("run_logs", "retraining_log.csv")) {
  out <- list(
    has_log = FALSE,
    attempts = 0L,
    latest_success = NA,
    latest_message = NA_character_,
    consecutive_skips = 0L,
    last_success_date = as.Date(NA),
    days_since_last_success = NA_integer_,
    pending = FALSE,
    pending_due_span = FALSE,
    latest_event_type = NA_character_
  )
  if (!nzchar(as.character(log_file %||% "")) || !file.exists(log_file)) return(out)

  df <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(out)

  out$has_log <- TRUE
  out$attempts <- as.integer(nrow(df))
  success <- tolower(as.character(df$success %||% "")) %in% c("true", "t", "1", "yes")
  msg_vec <- tolower(trimws(as.character(df$message %||% "")))
  event_type <- if ("event_type" %in% names(df)) {
    tolower(trimws(as.character(df$event_type %||% "")))
  } else {
    rep("retrain_attempt", nrow(df))
  }
  is_skip <- if ("is_skip" %in% names(df)) {
    tolower(as.character(df$is_skip %||% "")) %in% c("true", "t", "1", "yes")
  } else {
    grepl("^retraining skipped", msg_vec)
  }
  pending_due_span <- if ("pending_due_span" %in% names(df)) {
    tolower(as.character(df$pending_due_span %||% "")) %in% c("true", "t", "1", "yes")
  } else {
    is_skip & grepl("span", msg_vec)
  }
  skip_reason <- if ("skip_reason" %in% names(df)) {
    tolower(trimws(as.character(df$skip_reason %||% "")))
  } else {
    ifelse(
      is_skip & grepl("span", msg_vec), "insufficient_span",
      ifelse(
        is_skip & grepl("resolved backtest rows", msg_vec), "insufficient_resolved_rows",
        ifelse(is_skip, "other_skip", "")
      )
    )
  }
  backtest_file <- if ("backtest_file" %in% names(df)) as.character(df$backtest_file %||% "") else rep("", nrow(df))
  ts <- suppressWarnings(as.POSIXct(df$timestamp_utc %||% NA_character_, tz = "UTC"))
  ord <- order(ts)
  if (length(ord) == nrow(df)) {
    df <- df[ord, , drop = FALSE]
    success <- success[ord]
    msg_vec <- msg_vec[ord]
    event_type <- event_type[ord]
    is_skip <- is_skip[ord]
    pending_due_span <- pending_due_span[ord]
    skip_reason <- skip_reason[ord]
    backtest_file <- backtest_file[ord]
    ts <- ts[ord]
  }

  out$latest_success <- if (length(success) > 0) success[[length(success)]] else NA
  out$latest_message <- as.character(df$message[[nrow(df)]] %||% NA_character_)
  out$latest_event_type <- as.character(event_type[[length(event_type)]] %||% NA_character_)
  out$pending_due_span <- if (length(pending_due_span) > 0) isTRUE(pending_due_span[[length(pending_due_span)]]) else FALSE
  out$pending <- !isTRUE(out$latest_success) || isTRUE(out$pending_due_span)

  consec <- 0L
  seen_skip_keys <- character(0)
  if (length(success) > 0 && length(is_skip) == length(success)) {
    for (i in seq(length(success), 1L)) {
      et <- as.character(event_type[[i]] %||% "")
      if (identical(et, "span_recovered")) {
        consec <- 0L
        break
      }
      if (isTRUE(success[[i]])) break
      if (isTRUE(is_skip[[i]])) {
        dkey <- if (!is.na(ts[[i]])) as.character(as.Date(ts[[i]], tz = "UTC")) else sprintf("idx_%d", as.integer(i))
        skey <- paste(
          dkey,
          as.character(backtest_file[[i]] %||% ""),
          as.character(skip_reason[[i]] %||% ""),
          sep = "|"
        )
        if (skey %in% seen_skip_keys) next
        seen_skip_keys <- c(seen_skip_keys, skey)
        consec <- consec + 1L
      } else {
        break
      }
    }
  }
  out$consecutive_skips <- as.integer(consec)

  if (any(success, na.rm = TRUE)) {
    last_ok <- suppressWarnings(max(ts[success], na.rm = TRUE))
    if (is.finite(as.numeric(last_ok))) {
      out$last_success_date <- as.Date(last_ok, tz = "UTC")
      out$days_since_last_success <- as.integer(as.Date(Sys.time(), tz = "UTC") - out$last_success_date)
    }
  }
  out
}
