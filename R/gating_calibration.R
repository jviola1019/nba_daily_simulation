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

predict_gating_calibrator <- function(calibrator, pred) {
  p <- clamp_prob_eval(pred)
  if (is.null(calibrator)) return(p)
  method <- tolower(as.character(calibrator$method %||% ""))
  mdl <- calibrator$model %||% calibrator
  out <- p

  if (identical(method, "logistic")) {
    out <- tryCatch(
      predict(mdl, newdata = data.frame(logit_pred = qlogis(p)), type = "response"),
      error = function(e) p
    )
  } else if (identical(method, "beta")) {
    out <- tryCatch(
      predict(mdl, newdata = data.frame(log_p = log(p), log_1mp = log1p(-p)), type = "response"),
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

.gcal_fit_dispatch <- function(method) {
  m <- tolower(as.character(method %||% ""))
  if (identical(m, "logistic")) return(.gcal_fit_logistic)
  if (identical(m, "beta")) return(.gcal_fit_beta)
  NULL
}

.gcal_eval_splits <- function(df, splits, method) {
  fit_fn <- .gcal_fit_dispatch(method)
  if (is.null(fit_fn)) return(tibble())
  out <- list()
  for (i in seq_along(splits)) {
    sp <- splits[[i]]
    tr <- df[sp$train_idx, , drop = FALSE]
    te <- df[sp$test_idx, , drop = FALSE]
    if (nrow(tr) < 30L || nrow(te) < 10L) next
    cal <- tryCatch(fit_fn(tr$pred, tr$actual), error = function(e) NULL)
    if (is.null(cal)) next
    p_hat <- tryCatch(predict_gating_calibrator(cal, te$pred), error = function(e) rep(NA_real_, nrow(te)))
    keep <- !is.na(p_hat) & !is.na(te$actual)
    if (!any(keep)) next
    y <- suppressWarnings(as.numeric(te$actual[keep]))
    p <- clamp_prob_eval(p_hat[keep])
    out[[length(out) + 1L]] <- tibble(
      fold = as.integer(i),
      n = as.integer(length(y)),
      logloss = metric_logloss(p, y),
      brier = metric_brier(p, y),
      ece = metric_ece(p, y, n_bins = 10L),
      accuracy = mean((p >= 0.5) == (y == 1), na.rm = TRUE)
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

fit_gating_calibration_models <- function(predictions_df,
                                          output_dir = if (exists("GATING_CALIBRATION_MODEL_DIR")) GATING_CALIBRATION_MODEL_DIR else file.path("calibration", "calibration_models", "gating"),
                                          stat_col = "stat_type",
                                          pred_col = "pred",
                                          actual_col = "actual",
                                          date_col = "game_date",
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
      .date = as.Date(.data[[date_col]])
    ) %>%
    filter(!is.na(.stat), nzchar(.stat), !is.na(.pred), .actual %in% c(0, 1), !is.na(.date))

  if (nrow(df) == 0) return(tibble())
  methods <- unique(tolower(as.character(methods %||% c("logistic", "beta"))))
  methods <- methods[methods %in% c("logistic", "beta")]
  if (length(methods) == 0) methods <- "logistic"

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
    for (m in methods) {
      fold_tbl <- .gcal_eval_splits(
        df = tibble(pred = sub$.pred, actual = sub$.actual, date = sub$.date),
        splits = splits,
        method = m
      )
      fold_map[[m]] <- fold_tbl
      ll <- .gcal_ci(fold_tbl$logloss)
      br <- .gcal_ci(fold_tbl$brier)
      ec <- .gcal_ci(fold_tbl$ece)
      ac <- .gcal_ci(fold_tbl$accuracy)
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
        cv_ece = as.numeric(ec["mean"]),
        cv_ece_ci_lo = as.numeric(ec["lo"]),
        cv_ece_ci_hi = as.numeric(ec["hi"]),
        cv_accuracy = as.numeric(ac["mean"]),
        cv_accuracy_ci_lo = as.numeric(ac["lo"]),
        cv_accuracy_ci_hi = as.numeric(ac["hi"])
      )
    }

    method_tbl <- bind_rows(method_rows) %>%
      filter(is.finite(cv_logloss), is.finite(cv_brier)) %>%
      arrange(cv_logloss, cv_brier, cv_ece)
    if (nrow(method_tbl) == 0) next

    best <- method_tbl %>% slice(1)
    best_method <- as.character(best$method[[1]])
    fit_fn <- .gcal_fit_dispatch(best_method)
    final_cal <- tryCatch(fit_fn(sub$.pred, sub$.actual), error = function(e) NULL)
    if (is.null(final_cal)) next

    train_start <- min(sub$.date, na.rm = TRUE)
    train_end <- max(sub$.date, na.rm = TRUE)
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
  if (!is.null(preferred_method) && nzchar(as.character(preferred_method))) {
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

  for (s in unique(st)) {
    idx <- which(st == s)
    cal <- select_gating_calibrator_for_stat(
      stat_type = s,
      model_dir = model_dir,
      preferred_method = preferred_method
    )
    if (is.null(cal)) next
    out[idx] <- predict_gating_calibrator(cal, p[idx])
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
  ts <- suppressWarnings(as.POSIXct(df$timestamp_utc %||% NA_character_, tz = "UTC"))
  ord <- order(ts)
  if (length(ord) == nrow(df)) {
    df <- df[ord, , drop = FALSE]
    success <- success[ord]
    msg_vec <- msg_vec[ord]
    event_type <- event_type[ord]
    is_skip <- is_skip[ord]
    pending_due_span <- pending_due_span[ord]
    ts <- ts[ord]
  }

  out$latest_success <- if (length(success) > 0) success[[length(success)]] else NA
  out$latest_message <- as.character(df$message[[nrow(df)]] %||% NA_character_)
  out$latest_event_type <- as.character(event_type[[length(event_type)]] %||% NA_character_)
  out$pending_due_span <- if (length(pending_due_span) > 0) isTRUE(pending_due_span[[length(pending_due_span)]]) else FALSE
  out$pending <- !isTRUE(out$latest_success) || isTRUE(out$pending_due_span)

  consec <- 0L
  if (length(success) > 0 && length(is_skip) == length(success)) {
    for (i in seq(length(success), 1L)) {
      et <- as.character(event_type[[i]] %||% "")
      if (identical(et, "span_recovered")) {
        consec <- 0L
        break
      }
      if (isTRUE(success[[i]])) break
      if (isTRUE(is_skip[[i]])) {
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
