## =============================================================================
## Production Model Dispatcher (Scope 1)
## =============================================================================
##
## Runtime hook into R/models/ wrappers so NBAsimulation.R can dispatch
## per-stat prob_over computation to the empirical winner from the shootout
## without carrying a second training loop inside the simulation path.
##
## Design constraints:
##  - Pure additive: if a model is not listed in `MODEL_SELECTION_PER_STAT`,
##    or loading/predicting fails, we fall back to the raw NegBin+copula
##    prob_over already on prop_probs (no silent failure).
##  - Feature set is the intersection of backtest CSV columns and columns that
##    exist on `prop_probs` at dispatch time. Context features that live only
##    on the backtest CSV are NOT used to avoid zero-fill bias at inference.
##  - Models are fit lazily from the freshest walk_forward_*.csv on first call,
##    cached on disk at calibration/calibration_models/glm_prod_<stat>.rds,
##    and held in a per-process env cache for the life of the run.
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

## Minimal feature set — every column must exist on prop_probs at dispatch time
## (after raw prob_over is computed and market probs are devigged).
PROD_MODEL_FEATURE_COLS <- c(
  "prob_over",
  "market_prob_over",
  "line",
  "projected_minutes",
  "n_games"
)

.prod_model_cache <- new.env(parent = emptyenv())

.prod_model_dir <- function() {
  d <- file.path("calibration", "calibration_models")
  if (!dir.exists(d)) dir.create(d, recursive = TRUE, showWarnings = FALSE)
  d
}

.prod_model_path <- function(stat, model_type = "glm") {
  file.path(.prod_model_dir(), sprintf("%s_prod_%s.rds", model_type, tolower(stat)))
}

.prod_latest_backtest_csv <- function(dir = file.path("backtest", "results")) {
  if (!dir.exists(dir)) return(NULL)
  files <- list.files(dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (!length(files)) return(NULL)
  files[which.max(file.info(files)$mtime)]
}

.prod_prep_features <- function(df) {
  out <- tibble::as_tibble(df)
  for (cc in PROD_MODEL_FEATURE_COLS) {
    if (!cc %in% names(out)) out[[cc]] <- NA_real_
    out[[cc]] <- suppressWarnings(as.numeric(out[[cc]]))
    out[[cc]][!is.finite(out[[cc]])] <- 0
  }
  out
}

.prod_clip <- function(p, eps = 1e-6) {
  p <- suppressWarnings(as.numeric(p))
  p[!is.finite(p)] <- 0.5
  pmax(eps, pmin(1 - eps, p))
}

## Fit a GLM from the freshest backtest CSV.  Trains on rows whose game_date is
## within `window_days` of the CSV's max game_date.
fit_glm_prod_from_backtest <- function(stat,
                                       csv_path = NULL,
                                       window_days = NULL,
                                       min_rows = NULL) {
  if (is.null(csv_path)) csv_path <- .prod_latest_backtest_csv()
  if (is.null(csv_path) || !file.exists(csv_path)) {
    return(list(stat = tolower(stat), fit = NULL, n_train = 0L,
                reason = "no_backtest_csv"))
  }
  if (is.null(window_days)) {
    window_days <- if (exists("GLM_PROD_TRAIN_WINDOW_DAYS")) GLM_PROD_TRAIN_WINDOW_DAYS else 60L
  }
  if (is.null(min_rows)) {
    min_rows <- if (exists("GLM_PROD_MIN_TRAIN_ROWS")) GLM_PROD_MIN_TRAIN_ROWS else 200L
  }

  bt <- tryCatch(
    suppressWarnings(utils::read.csv(csv_path, stringsAsFactors = FALSE)),
    error = function(e) NULL
  )
  if (is.null(bt) || !nrow(bt) || !"stat" %in% names(bt)) {
    return(list(stat = tolower(stat), fit = NULL, n_train = 0L,
                reason = "backtest_csv_unreadable"))
  }

  bt <- bt[tolower(bt$stat) == tolower(stat), , drop = FALSE]
  if (!nrow(bt)) {
    return(list(stat = tolower(stat), fit = NULL, n_train = 0L,
                reason = "no_rows_for_stat"))
  }

  if ("game_date" %in% names(bt)) {
    bt$game_date <- suppressWarnings(as.Date(bt$game_date))
    max_d <- suppressWarnings(max(bt$game_date, na.rm = TRUE))
    if (is.finite(max_d)) {
      keep <- is.finite(bt$game_date) & bt$game_date >= (max_d - window_days)
      bt <- bt[keep, , drop = FALSE]
    }
  }

  bt <- .prod_prep_features(bt)
  if (!"actual_over" %in% names(bt)) {
    return(list(stat = tolower(stat), fit = NULL, n_train = 0L,
                reason = "no_actual_over"))
  }
  bt$actual_over <- suppressWarnings(as.numeric(bt$actual_over))
  bt <- bt[is.finite(bt$actual_over), , drop = FALSE]
  ## Drop rows where either model prob or market prob is missing/degenerate —
  ## these are the only two features that carry the bulk of the signal.
  bt <- bt[bt$prob_over > 0 & bt$prob_over < 1 &
             bt$market_prob_over > 0 & bt$market_prob_over < 1, , drop = FALSE]

  if (nrow(bt) < min_rows) {
    return(list(stat = tolower(stat), fit = NULL, n_train = nrow(bt),
                reason = sprintf("insufficient_training_rows (%d < %d)", nrow(bt), min_rows)))
  }

  form <- actual_over ~ prob_over + market_prob_over + line +
    projected_minutes + n_games

  fit <- tryCatch(
    suppressWarnings(stats::glm(form, data = bt, family = stats::binomial())),
    error = function(e) NULL
  )
  if (is.null(fit)) {
    return(list(stat = tolower(stat), fit = NULL, n_train = nrow(bt),
                reason = "glm_fit_failed"))
  }

  ## In-sample sanity: slope of fit vs prob_over must be strictly positive.
  ## Catches the -0.108 cal_slope sign-reversal regression at fit time.
  beta <- tryCatch(as.numeric(stats::coef(fit)["prob_over"]), error = function(e) NA_real_)
  sign_ok <- is.finite(beta) && beta > 0

  list(
    model_type = "glm",
    stat = tolower(stat),
    fit = fit,
    n_train = nrow(bt),
    csv_path = csv_path,
    fit_at = Sys.time(),
    prob_over_beta = beta,
    sign_ok = sign_ok,
    reason = if (sign_ok) NA_character_ else "non_positive_prob_over_slope"
  )
}

## Load GLM from disk or (re-)fit from the freshest backtest CSV.  Caches in
## an env keyed by stat so repeated score_games_today() calls don't re-fit.
ensure_glm_prod_model <- function(stat,
                                  refresh = FALSE,
                                  csv_path = NULL) {
  key <- tolower(stat)
  if (!refresh && exists(key, envir = .prod_model_cache, inherits = FALSE)) {
    return(get(key, envir = .prod_model_cache, inherits = FALSE))
  }
  path <- .prod_model_path(stat)
  model <- NULL
  if (!refresh && file.exists(path)) {
    model <- tryCatch(readRDS(path), error = function(e) NULL)
  }
  if (is.null(model) || isTRUE(refresh) || is.null(model$fit)) {
    model <- fit_glm_prod_from_backtest(stat, csv_path = csv_path)
    if (!is.null(model$fit) && isTRUE(model$sign_ok)) {
      tryCatch(saveRDS(model, path), error = function(e) NULL)
    }
  }
  assign(key, model, envir = .prod_model_cache)
  model
}

## Predict prob_over for rows in `df` using a pre-fit GLM production model.
## Returns a numeric vector the same length as nrow(df).  On any failure the
## vector is filled with the raw df$prob_over (pass-through fallback).
predict_prob_over_glm_prod <- function(model, df) {
  feats <- .prod_prep_features(df)
  n <- nrow(feats)
  if (n == 0L) return(numeric(0))
  fallback <- .prod_clip(feats$prob_over)
  if (is.null(model) || is.null(model$fit) || !isTRUE(model$sign_ok)) {
    return(fallback)
  }
  p <- tryCatch(
    suppressWarnings(as.numeric(stats::predict(model$fit, newdata = feats, type = "response"))),
    error = function(e) rep(NA_real_, n)
  )
  bad <- !is.finite(p)
  if (any(bad)) p[bad] <- fallback[bad]
  .prod_clip(p)
}

## Resolve the configured model name for a stat ("glm", "negbin_copula", ...).
## Defaults to "negbin_copula" when unlisted.
dispatch_prop_model_name <- function(stat) {
  cfg <- if (exists("MODEL_SELECTION_PER_STAT") && is.list(MODEL_SELECTION_PER_STAT)) {
    MODEL_SELECTION_PER_STAT
  } else {
    list()
  }
  name <- tryCatch(as.character(cfg[[tolower(stat)]]), error = function(e) NA_character_)
  if (!length(name) || !nzchar(name) || is.na(name)) return("negbin_copula")
  tolower(name)
}

## Apply the per-stat dispatcher to a prop_probs frame, overwriting prob_over
## on rows whose stat maps to a non-passthrough model.  Rows whose dispatcher
## resolves to negbin_copula are left untouched (pass-through).
apply_prop_model_dispatch <- function(prop_probs, stat_col = "stat") {
  if (!nrow(prop_probs) || !stat_col %in% names(prop_probs)) return(prop_probs)
  stats_present <- unique(tolower(trimws(as.character(prop_probs[[stat_col]]))))
  for (s in stats_present) {
    if (!nzchar(s) || is.na(s)) next
    model_name <- dispatch_prop_model_name(s)
    if (model_name == "negbin_copula") next

    mask <- tolower(trimws(as.character(prop_probs[[stat_col]]))) == s
    if (!any(mask)) next

    if (model_name == "glm") {
      model <- tryCatch(ensure_glm_prod_model(s), error = function(e) NULL)
      if (is.null(model) || is.null(model$fit) || !isTRUE(model$sign_ok)) {
        if (exists("log_warn", mode = "function")) {
          log_warn("Dispatcher: GLM unavailable for stat=%s (reason=%s); using negbin_copula pass-through",
                   s, model$reason %||% "unknown")
        }
        next
      }
      new_p <- tryCatch(
        predict_prob_over_glm_prod(model, prop_probs[mask, , drop = FALSE]),
        error = function(e) NULL
      )
      if (!is.null(new_p) && length(new_p) == sum(mask) && all(is.finite(new_p))) {
        prop_probs$prob_over[mask] <- new_p
        if (exists("log_info", mode = "function")) {
          log_info("Dispatcher: stat=%s -> glm_prod (n_train=%d, beta_prob_over=%.3f, rows=%d)",
                   s, as.integer(model$n_train %||% NA_integer_),
                   as.numeric(model$prob_over_beta %||% NA_real_), sum(mask))
        }
      } else if (exists("log_warn", mode = "function")) {
        log_warn("Dispatcher: GLM predict failed for stat=%s; pass-through", s)
      }
    } else if (exists("log_warn", mode = "function")) {
      log_warn("Dispatcher: unknown model '%s' for stat=%s; pass-through", model_name, s)
    }
  }
  prop_probs
}
