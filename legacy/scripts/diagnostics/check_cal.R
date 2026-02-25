## Quick diagnostic: check gating calibration model coefficients and guard behavior
suppressPackageStartupMessages(library(dplyr))

models_dir <- "calibration/calibration_models/gating"
model_files <- list.files(models_dir, pattern = "^gcal_logistic_.*\\.rds$", full.names = TRUE)

for (f in model_files) {
  cat("\n===", basename(f), "===\n")
  mdl <- tryCatch(readRDS(f), error = function(e) { cat("  ERROR loading:", e$message, "\n"); NULL })
  if (is.null(mdl)) next
  cat("  Method:", mdl$method, "\n")
  if (!is.null(mdl$model)) {
    cf <- tryCatch(coef(mdl$model), error = function(e) NULL)
    if (!is.null(cf)) {
      cat("  Intercept:", cf[1], "\n")
      cat("  Slope (logit_pred):", cf[2], "\n")

      ## Simulate what happens: transform a range of raw probs
      test_p <- seq(0.3, 0.7, by = 0.05)
      cal_p <- tryCatch(
        predict(mdl$model, newdata = data.frame(logit_pred = qlogis(test_p)), type = "response"),
        error = function(e) rep(NA, length(test_p))
      )
      cat("  Raw probs:  ", paste(sprintf("%.3f", test_p), collapse = " "), "\n")
      cat("  Cal probs:  ", paste(sprintf("%.3f", cal_p), collapse = " "), "\n")
      cat("  Cal sd:", sd(cal_p, na.rm = TRUE), "  Raw sd:", sd(test_p, na.rm = TRUE), "\n")
      cat("  Spread ratio:", sd(cal_p, na.rm = TRUE) / sd(test_p, na.rm = TRUE), "\n")
    }
  }
}
cat("\nDone.\n")
