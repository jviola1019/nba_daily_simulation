## =============================================================================
## Calibration Apply Helpers
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (!exists("clamp_prob_eval", mode = "function")) {
  source(file.path("R", "metrics_eval.R"))
}
if (!exists("predict_calibrator", mode = "function") && file.exists(file.path("R", "calibration_fit.R"))) {
  source(file.path("R", "calibration_fit.R"))
}

load_calibration_index <- function(model_dir = file.path("calibration", "calibration_models")) {
  idx_file <- file.path(model_dir, "calibration_index.rds")
  if (!file.exists(idx_file)) return(tibble())
  idx <- tryCatch(readRDS(idx_file), error = function(e) tibble())
  if (!inherits(idx, "data.frame")) return(tibble())
  as_tibble(idx)
}

select_calibrator_for_stat <- function(stat_type,
                                       model_dir = file.path("calibration", "calibration_models"),
                                       preferred_method = NULL) {
  idx <- load_calibration_index(model_dir)
  if (nrow(idx) == 0) return(NULL)
  st <- tolower(as.character(stat_type))
  sub <- idx %>% filter(tolower(stat_type) == st)
  if (!is.null(preferred_method) && nzchar(preferred_method)) {
    pm <- tolower(preferred_method)
    sub_pm <- sub %>% filter(tolower(method) == pm)
    if (nrow(sub_pm) > 0) sub <- sub_pm
  }
  if (nrow(sub) == 0) return(NULL)
  row <- sub %>% arrange(cv_logloss, cv_brier, cv_ece) %>% slice(1)
  mf <- row$model_file[[1]]
  if (!file.exists(mf)) return(NULL)
  cal <- tryCatch(readRDS(mf), error = function(e) NULL)
  if (is.null(cal)) return(NULL)
  cal
}

apply_calibration_vector <- function(pred,
                                     stat_type,
                                     method = NULL,
                                     model_dir = file.path("calibration", "calibration_models")) {
  p <- clamp_prob_eval(pred)
  st <- tolower(as.character(stat_type))
  out <- p

  unique_stats <- unique(st)
  for (s in unique_stats) {
    idx <- which(st == s)
    cal <- select_calibrator_for_stat(
      stat_type = s,
      model_dir = model_dir,
      preferred_method = method
    )
    if (is.null(cal)) next
    if (exists("predict_calibrator", mode = "function")) {
      out[idx] <- predict_calibrator(cal, p[idx])
    }
  }
  clamp_prob_eval(out)
}
