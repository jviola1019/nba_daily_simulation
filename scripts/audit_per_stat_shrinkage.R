#!/usr/bin/env Rscript
# ── Per-Stat Shrinkage Offset Analysis ──────────────────────────────────────
# Loads walk-forward backtest CSV, computes per-stat actual over rate vs
# model probability, and finds optimal offset minimizing Brier score.
#
# Usage: Rscript scripts/audit_per_stat_shrinkage.R
# Output: Console summary + CSV at output/audit_shrinkage_offsets.csv

suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
})

cat("═══════════════════════════════════════════════════════════\n")
cat("  Per-Stat Shrinkage Offset Analysis\n")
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

# ── Filter to resolved rows ────────────────────────────────────────────────
if ("resolved" %in% names(bt)) {
  bt <- bt %>% filter(resolved == TRUE)
}
if (!"actual_over" %in% names(bt)) {
  if ("actual_result" %in% names(bt)) {
    bt <- bt %>% mutate(actual_over = as.integer(actual_result == "over"))
  } else {
    stop("Cannot determine actual over/under outcomes from backtest data.")
  }
}

# Identify probability column
prob_col <- intersect(names(bt), c("prob_over_recal", "prob_over_cal", "prob_over"))[1]
if (is.na(prob_col)) stop("No probability column found in backtest.")
cat(sprintf("Using probability column: %s\n", prob_col))

# ── Stat type column ───────────────────────────────────────────────────────
stat_col <- intersect(names(bt), c("stat_type", "stat", "market_stat"))[1]
if (is.na(stat_col)) stop("No stat type column found.")
bt$stat_type_clean <- tolower(bt[[stat_col]])

stats <- unique(bt$stat_type_clean)
cat(sprintf("Stats found: %s\n\n", paste(stats, collapse = ", ")))

# ── Per-stat analysis ──────────────────────────────────────────────────────
## Sprint 21: source shared metric functions instead of inline defs
source(file.path("R", "eval_utils.R"))

results <- list()
for (st in stats) {
  sub <- bt %>% filter(stat_type_clean == st)
  n <- nrow(sub)
  if (n < 30) {
    cat(sprintf("[%s] n=%d — too few rows, skipping\n", st, n))
    next
  }

  p <- sub[[prob_col]]
  y <- sub$actual_over

  actual_rate <- mean(y)
  model_mean <- mean(p)
  baseline_brier <- brier(p, y)

  # Grid search for optimal offset
  offsets <- seq(-0.15, 0.15, by = 0.005)
  briers <- vapply(offsets, function(off) {
    brier(pmin(pmax(p + off, 0.01), 0.99), y)
  }, numeric(1))

  best_idx <- which.min(briers)
  best_offset <- offsets[best_idx]
  best_brier <- briers[best_idx]

  cat(sprintf("[%s] n=%d | actual_over_rate=%.4f | model_mean=%.4f | baseline_brier=%.5f\n",
              st, n, actual_rate, model_mean, baseline_brier))
  cat(sprintf("  optimal_offset=%+.3f | brier_at_optimal=%.5f | improvement=%.5f\n\n",
              best_offset, best_brier, baseline_brier - best_brier))

  results[[st]] <- tibble(
    stat = st,
    n = n,
    actual_over_rate = actual_rate,
    model_mean_prob = model_mean,
    baseline_brier = baseline_brier,
    optimal_offset = best_offset,
    brier_at_optimal = best_brier,
    brier_improvement = baseline_brier - best_brier
  )
}

if (length(results) > 0) {
  out <- bind_rows(results)
  out_path <- "output/audit_shrinkage_offsets.csv"
  write_csv(out, out_path)
  cat(sprintf("\nResults written to %s\n", out_path))

  cat("\n── Recommendation ──\n")
  cat("Current SHRINKAGE_STAT_OFFSET values vs optimal:\n")
  for (i in seq_len(nrow(out))) {
    cat(sprintf("  %s: optimal=%+.3f (Brier improvement: %.5f)\n",
                out$stat[i], out$optimal_offset[i], out$brier_improvement[i]))
  }
  cat("\nOnly apply offsets where Brier improvement > 0.001 (meaningful).\n")
  cat("Offsets within [-0.15, 0.15] are config-validated.\n")
} else {
  cat("\nNo stats had sufficient data for analysis.\n")
}
