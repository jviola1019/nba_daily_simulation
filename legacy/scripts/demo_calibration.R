#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  source("R/metrics_eval.R")
  source("R/cv_walkforward.R")
  source("R/calibration_fit.R")
  source("R/calibration_apply.R")
})

set.seed(42)
n <- 240
dates <- seq.Date(as.Date("2026-01-01"), by = "day", length.out = n)
stat_type <- rep(c("points", "rebounds"), each = n / 2)

raw <- pmin(
  pmax(
    rbeta(
      n,
      ifelse(stat_type == "points", 4, 3),
      ifelse(stat_type == "points", 3, 4)
    ),
    0.01
  ),
  0.99
)

true_p <- ifelse(
  stat_type == "points",
  pmin(pmax(0.05 + 0.85 * raw, 0.01), 0.99),
  pmin(pmax(raw ^ 1.15, 0.01), 0.99)
)

actual <- rbinom(n, 1, true_p)

df <- data.frame(
  stat_type = as.character(stat_type),
  pred = as.numeric(raw),
  actual = as.numeric(actual),
  game_date = as.Date(dates),
  stringsAsFactors = FALSE
)

idx <- fit_calibration_models(
  predictions_df = df,
  output_dir = "calibration/calibration_models_demo",
  stat_col = "stat_type",
  pred_col = "pred",
  actual_col = "actual",
  date_col = "game_date"
)

cat("Selected calibrators:\n")
print(idx)

stats <- unique(df$stat_type)
for (stat_name in stats) {
  sub <- df[df$stat_type == stat_name, , drop = FALSE]
  cal <- apply_calibration_vector(
    pred = sub$pred,
    stat_type = sub$stat_type,
    model_dir = "calibration/calibration_models_demo"
  )
  m_raw <- evaluate_prediction_frame(data.frame(pred = sub$pred, actual = sub$actual))
  m_cal <- evaluate_prediction_frame(data.frame(pred = cal, actual = sub$actual))

  cat(sprintf("\n%s\n", stat_name))
  cat(sprintf("raw: logloss=%.4f brier=%.4f ece=%.4f\n", m_raw$logloss, m_raw$brier, m_raw$ece))
  cat(sprintf("cal: logloss=%.4f brier=%.4f ece=%.4f\n", m_cal$logloss, m_cal$brier, m_cal$ece))
}
