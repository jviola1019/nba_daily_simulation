context("Gating calibration selection")

test_that("gating calibration selector uses best indexed method unless pinned", {
  root <- if (exists("project_root", inherits = TRUE)) get("project_root", inherits = TRUE) else getwd()
  gcal_path <- file.path(root, "R", "gating_calibration.R")
  skip_if_not(file.exists(gcal_path))
  source(gcal_path)
  skip_if_not(exists("select_gating_calibrator_for_stat", mode = "function"))

  td <- tempfile("gcal_sel_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  beta_file <- file.path(td, "beta_points.rds")
  log_file <- file.path(td, "logistic_points.rds")
  saveRDS(list(method = "beta", model = list(id = "beta_model")), beta_file)
  saveRDS(list(method = "logistic", model = list(id = "logistic_model")), log_file)

  idx <- tibble::tibble(
    stat_type = c("points", "points"),
    method = c("beta", "logistic"),
    cv_logloss = c(0.600, 0.640),
    cv_brier = c(0.210, 0.220),
    cv_ece = c(0.030, 0.040),
    model_file = c(beta_file, log_file),
    train_start = as.Date(c("2026-01-01", "2026-01-01")),
    train_end = as.Date(c("2026-02-20", "2026-02-20")),
    train_rows = c(300L, 300L),
    resolved_rows = c(300L, 300L)
  )
  saveRDS(idx, file.path(td, "gating_calibration_index.rds"))

  best_auto <- select_gating_calibrator_for_stat(
    stat_type = "points",
    model_dir = td,
    preferred_method = NULL
  )
  best_pinned <- select_gating_calibrator_for_stat(
    stat_type = "points",
    model_dir = td,
    preferred_method = "logistic"
  )

  expect_equal(as.character(best_auto$method %||% NA_character_), "beta")
  expect_equal(as.character(best_pinned$method %||% NA_character_), "logistic")
})

test_that("gating identity fallback prefers in-band slope on marginal gain", {
  root <- if (exists("project_root", inherits = TRUE)) get("project_root", inherits = TRUE) else getwd()
  gcal_path <- file.path(root, "R", "gating_calibration.R")
  skip_if_not(file.exists(gcal_path))
  source(gcal_path)
  skip_if_not(exists(".gcal_should_use_identity", mode = "function"))

  # Marginal logloss gain by calibrated method, but slope is badly out of band.
  expect_true(.gcal_should_use_identity(
    gain = 0.004,
    min_logloss_improvement = 0.003,
    identity_slope = 0.98,
    best_calibrated_slope = 0.35,
    slope_min = 0.75,
    slope_max = 1.25
  ))

  # Large gain should still allow calibrated model even if slope is imperfect.
  expect_false(.gcal_should_use_identity(
    gain = 0.020,
    min_logloss_improvement = 0.003,
    identity_slope = 0.98,
    best_calibrated_slope = 0.35,
    slope_min = 0.75,
    slope_max = 1.25
  ))
})

test_that("gating calibrated method ranking prefers better slope within small logloss margin", {
  root <- if (exists("project_root", inherits = TRUE)) get("project_root", inherits = TRUE) else getwd()
  gcal_path <- file.path(root, "R", "gating_calibration.R")
  skip_if_not(file.exists(gcal_path))
  source(gcal_path)
  skip_if_not(exists(".gcal_pick_best_calibrated_row", mode = "function"))

  tbl <- tibble::tibble(
    stat_type = c("points", "points"),
    method = c("logistic", "beta"),
    cv_logloss = c(0.6910, 0.6919), # beta within 0.003 margin
    cv_brier = c(0.2490, 0.2491),
    cv_ece = c(0.0170, 0.0130),
    cv_cal_slope = c(1.43, 1.11)
  )

  best <- .gcal_pick_best_calibrated_row(tbl, min_logloss_improvement = 0.003, slope_min = 0.75, slope_max = 1.25)
  expect_equal(as.character(best$method[[1]]), "beta")
})
