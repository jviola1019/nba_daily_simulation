## Diagnostic: verify blended guard behavior for each stat
options(nba_sim.show_config = FALSE)
suppressPackageStartupMessages(library(dplyr))

source("R/metrics_eval.R")
source("R/gating_calibration.R")
source("config.R")

cat("Config thresholds:\n")
cat("  MAX_MEAN_SHIFT:", GATING_CALIBRATION_MAX_MEAN_SHIFT, "\n")
cat("  MAX_MEDIAN_ABS_SHIFT:", GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT, "\n")
cat("  MIN_SPREAD_RATIO:", GATING_CALIBRATION_MIN_SPREAD_RATIO, "\n")

## Simulate realistic prediction spreads for each stat
set.seed(42)
for (stat in c("points", "rebounds", "assists")) {
  cat("\n=== ", toupper(stat), " ===\n")
  mdl_file <- list.files("calibration/calibration_models/gating",
                         pattern = paste0("gcal_logistic_", stat), full.names = TRUE)
  if (length(mdl_file) == 0) { cat("  No model found\n"); next }
  cal_obj <- readRDS(mdl_file[1])

  ## Use realistic raw prob range (centered near 0.5 with some spread)
  raw_p <- sort(runif(50, 0.30, 0.70))
  cal_p <- predict_gating_calibrator(cal_obj, raw_p)

  guard <- .gcal_guard_shift(raw_p, cal_p)

  cat("  Raw mean:", mean(raw_p), " sd:", sd(raw_p), "\n")
  cat("  Cal mean:", mean(cal_p), " sd:", sd(cal_p), "\n")
  cat("  Spread ratio:", sd(cal_p)/sd(raw_p), "\n")
  cat("  Guarded:", guard$guarded, "\n")
  cat("  Reason:", guard$reason, "\n")

  ## Check output predictions
  out_p <- guard$pred
  cat("  Output mean:", mean(out_p), " sd:", sd(out_p), "\n")
  cat("  Output spread ratio:", sd(out_p)/sd(raw_p), "\n")

  ## Check EV implications: how many out of 50 show EV > 0?
  ## Simple model: market_prob = 0.50 (fair), vig=-110 both sides
  market_prob <- rep(0.5, 50)
  edge <- out_p - market_prob
  pos_ev <- sum(edge > 0.02)  # >2% edge threshold
  cat("  Positive EV (>2% edge):", pos_ev, "out of", length(edge), "\n")
}
cat("\nDone.\n")
