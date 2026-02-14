## =============================================================================
## Calibration Fitting and Selection
## =============================================================================
## Compares isotonic, spline/GAM, Platt, and beta calibration using
## time-aware CV and selects by:
##   1) logloss, 2) Brier, 3) ECE
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!exists("clamp_prob_eval", mode = "function")) {
  source(file.path("R", "metrics_eval.R"))
}
if (!exists("create_walkforward_splits", mode = "function")) {
  source(file.path("R", "cv_walkforward.R"))
}

fit_isotonic_calibrator <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 20) return(NULL)
  iso <- tryCatch(isoreg(p, y), error = function(e) NULL)
  if (is.null(iso)) return(NULL)
  sf <- tryCatch(as.stepfun(iso), error = function(e) NULL)
  if (is.null(sf)) return(NULL)
  list(method = "isotonic", model = sf)
}

fit_platt_calibrator <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 20) return(NULL)
  df <- data.frame(y = y, logit_pred = qlogis(p))
  mdl <- tryCatch(glm(y ~ logit_pred, data = df, family = binomial()), error = function(e) NULL)
  if (is.null(mdl)) return(NULL)
  list(method = "platt", model = mdl)
}

fit_spline_calibrator <- function(pred, actual) {
  if (!requireNamespace("mgcv", quietly = TRUE)) return(NULL)
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 40) return(NULL)
  k <- max(4, min(12, floor(length(p) / 10)))
  df <- data.frame(y = y, pred = p)
  mdl <- tryCatch(mgcv::gam(y ~ s(pred, k = k), data = df, family = binomial()), error = function(e) NULL)
  if (is.null(mdl)) return(NULL)
  list(method = "spline", model = mdl)
}

fit_beta_calibrator <- function(pred, actual) {
  p <- clamp_prob_eval(pred)
  y <- as.numeric(actual)
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 30) return(NULL)
  df <- data.frame(
    y = y,
    log_p = log(p),
    log_1mp = log1p(-p)
  )
  mdl <- tryCatch(glm(y ~ log_p + log_1mp, data = df, family = binomial()), error = function(e) NULL)
  if (is.null(mdl)) return(NULL)
  list(method = "beta", model = mdl)
}

predict_calibrator <- function(calibrator, pred) {
  p <- clamp_prob_eval(pred)
  if (is.null(calibrator)) return(p)
  m <- calibrator$method %||% ""
  mdl <- calibrator$model
  out <- p

  if (identical(m, "isotonic") && is.function(mdl)) {
    out <- mdl(p)
  } else if (identical(m, "platt")) {
    out <- predict(mdl, newdata = data.frame(logit_pred = qlogis(p)), type = "response")
  } else if (identical(m, "spline")) {
    out <- predict(mdl, newdata = data.frame(pred = p), type = "response")
  } else if (identical(m, "beta")) {
    out <- predict(mdl, newdata = data.frame(log_p = log(p), log_1mp = log1p(-p)), type = "response")
  }

  clamp_prob_eval(out)
}

fit_calibration_models <- function(predictions_df,
                                   output_dir = file.path("calibration", "calibration_models"),
                                   stat_col = "stat_type",
                                   pred_col = "pred",
                                   actual_col = "actual",
                                   date_col = "game_date") {
  req <- c(stat_col, pred_col, actual_col, date_col)
  if (!all(req %in% names(predictions_df))) {
    stop("Missing required columns: ", paste(setdiff(req, names(predictions_df)), collapse = ", "))
  }

  dir.create(output_dir, showWarnings = FALSE, recursive = TRUE)

  df <- predictions_df %>%
    mutate(
      .stat = tolower(as.character(.data[[stat_col]])),
      .pred = clamp_prob_eval(.data[[pred_col]]),
      .actual = as.numeric(.data[[actual_col]]),
      .date = as.Date(.data[[date_col]])
    ) %>%
    filter(!is.na(.stat), !is.na(.pred), !is.na(.actual), !is.na(.date))

  methods <- list(
    isotonic = fit_isotonic_calibrator,
    spline = fit_spline_calibrator,
    platt = fit_platt_calibrator,
    beta = fit_beta_calibrator
  )

  index_rows <- list()
  stats <- sort(unique(df$.stat))

  for (st in stats) {
    sub <- df %>% filter(.stat == st) %>% arrange(.date)
    if (nrow(sub) < 50) next

    wf_splits <- create_walkforward_splits(sub$.date, initial_window = max(30L, floor(nrow(sub) * 0.5)))
    if (length(wf_splits) < 2) {
      wf_splits <- create_blocked_folds(sub$.date, k = 5L)
    }

    metric_rows <- list()
    for (mname in names(methods)) {
      fit_fn <- methods[[mname]]
      eval_res <- evaluate_method_on_splits(
        tibble(pred = sub$.pred, actual = sub$.actual, date = sub$.date),
        splits = wf_splits,
        fit_fn = fit_fn,
        predict_fn = function(model_obj, p_new) {
          predict_calibrator(model_obj, p_new)
        },
        pred_col = "pred",
        actual_col = "actual"
      )
      metric_rows[[mname]] <- tibble(
        stat_type = st,
        method = mname,
        cv_logloss = eval_res$logloss,
        cv_brier = eval_res$brier,
        cv_ece = eval_res$ece,
        n_eval = eval_res$n
      )
    }

    metric_df <- bind_rows(metric_rows) %>%
      arrange(cv_logloss, cv_brier, cv_ece)
    best <- metric_df %>% slice(1)
    best_method <- best$method[[1]]

    final_cal <- methods[[best_method]](sub$.pred, sub$.actual)
    if (is.null(final_cal)) next

    train_start <- min(sub$.date, na.rm = TRUE)
    train_end <- max(sub$.date, na.rm = TRUE)
    model_file <- file.path(
      output_dir,
      sprintf("cal_%s_%s_%s_%s.rds", best_method, st, format(train_start, "%Y%m%d"), format(train_end, "%Y%m%d"))
    )
    saveRDS(final_cal, model_file)

    index_rows[[length(index_rows) + 1L]] <- tibble(
      stat_type = st,
      method = best_method,
      model_file = model_file,
      train_start = as.Date(train_start),
      train_end = as.Date(train_end),
      cv_logloss = best$cv_logloss[[1]],
      cv_brier = best$cv_brier[[1]],
      cv_ece = best$cv_ece[[1]]
    )
  }

  idx <- if (length(index_rows) > 0) bind_rows(index_rows) else tibble()
  if (nrow(idx) > 0) {
    saveRDS(idx, file.path(output_dir, "calibration_index.rds"))
  }
  idx
}
