#!/usr/bin/env Rscript
# ── Probability-Bucketed Calibration Analysis ───────────────────────────────
# Buckets resolved backtest by predicted probability, computes per-bucket
# calibration error and n_obs, per stat.
#
# Usage: Rscript scripts/audit_probability_buckets.R
# Output: Console summary + CSV at output/audit_probability_buckets.csv

suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
})

source(file.path("R", "eval_utils.R"))

cat("═══════════════════════════════════════════════════════════\n")
cat("  Probability-Bucketed Calibration Analysis\n")
cat("═══════════════════════════════════════════════════════════\n\n")

# ── Load backtest data ──────────────────────────────────────────────────────
bt_path <- "output/walk_forward_backtest.csv"
if (!file.exists(bt_path)) {
  bt_path <- list.files("output", pattern = "backtest.*\\.csv$",
                        full.names = TRUE, recursive = TRUE)[1]
}
if (is.na(bt_path) || !file.exists(bt_path)) {
  stop("No backtest CSV found in output/. Run pipeline first.")
}

bt <- read_csv(bt_path, show_col_types = FALSE)
cat(sprintf("Loaded %d rows from %s\n", nrow(bt), bt_path))

# ── Resolve outcomes ───────────────────────────────────────────────────────
if ("resolved" %in% names(bt)) bt <- bt %>% filter(resolved == TRUE)

if (!"actual_over" %in% names(bt)) {
  if ("actual_result" %in% names(bt)) {
    bt <- bt %>% mutate(actual_over = as.integer(actual_result == "over"))
  } else {
    stop("Cannot determine actual over/under outcomes.")
  }
}

prob_col <- intersect(names(bt), c("prob_over_recal", "prob_over_cal", "prob_over"))[1]
if (is.na(prob_col)) stop("No probability column found.")
cat(sprintf("Using probability column: %s\n\n", prob_col))

stat_col <- intersect(names(bt), c("stat_type", "stat", "market_stat"))[1]
if (is.na(stat_col)) stop("No stat type column found.")
bt$stat_type_clean <- tolower(bt[[stat_col]])

# ── Define buckets ─────────────────────────────────────────────────────────
breaks <- c(0, 0.30, 0.40, 0.50, 0.60, 0.70, 1.0)
labels <- c("[0.00,0.30)", "[0.30,0.40)", "[0.40,0.50)",
            "[0.50,0.60)", "[0.60,0.70)", "[0.70,1.00]")

bt$prob_bucket <- cut(bt[[prob_col]], breaks = breaks, labels = labels,
                      include.lowest = TRUE, right = FALSE)

# ── Per-stat, per-bucket analysis ──────────────────────────────────────────
results <- bt %>%
  group_by(stat_type_clean, prob_bucket) %>%
  summarise(
    n_obs = n(),
    mean_predicted = mean(.data[[prob_col]], na.rm = TRUE),
    actual_over_rate = mean(actual_over, na.rm = TRUE),
    calibration_error = actual_over_rate - mean_predicted,
    abs_cal_error = abs(calibration_error),
    brier = brier(.data[[prob_col]], actual_over),
    .groups = "drop"
  ) %>%
  arrange(stat_type_clean, prob_bucket)

# ── Print results ──────────────────────────────────────────────────────────
for (st in unique(results$stat_type_clean)) {
  cat(sprintf("\n── %s ──\n", toupper(st)))
  sub <- results %>% filter(stat_type_clean == st)
  for (i in seq_len(nrow(sub))) {
    r <- sub[i, ]
    cat(sprintf("  %s  n=%4d  pred=%.3f  actual=%.3f  cal_err=%+.3f  brier=%.4f\n",
                r$prob_bucket, r$n_obs, r$mean_predicted,
                r$actual_over_rate, r$calibration_error, r$brier))
  }
}

# ── Overall summary ────────────────────────────────────────────────────────
overall <- bt %>%
  group_by(prob_bucket) %>%
  summarise(
    n_obs = n(),
    mean_predicted = mean(.data[[prob_col]], na.rm = TRUE),
    actual_over_rate = mean(actual_over, na.rm = TRUE),
    calibration_error = actual_over_rate - mean_predicted,
    .groups = "drop"
  )

cat("\n── OVERALL (all stats) ──\n")
for (i in seq_len(nrow(overall))) {
  r <- overall[i, ]
  cat(sprintf("  %s  n=%4d  pred=%.3f  actual=%.3f  cal_err=%+.3f\n",
              r$prob_bucket, r$n_obs, r$mean_predicted,
              r$actual_over_rate, r$calibration_error))
}

# ── Save ───────────────────────────────────────────────────────────────────
out_path <- "output/audit_probability_buckets.csv"
write_csv(results, out_path)
cat(sprintf("\nDetailed results written to %s\n", out_path))
