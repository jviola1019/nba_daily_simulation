#!/usr/bin/env Rscript
## =============================================================================
## Under-Skew Rate Prior A/B Analysis
## =============================================================================
## Analyzes the existing walk-forward backtest to decompose under-skew into:
##   (A) Model raw-rate under-prediction (raw prob_over vs actual_over)
##   (B) Market structural over-pricing of overs (market_prob_over vs actual_over)
##   (C) Calibrator compression residual (blended/recal vs actual_over)
##
## Then estimates the effect of hypothetical prior uplift adjustments on the
## raw model probability, without re-running the full simulation. Uses the
## observed relationship between raw and calibrated probabilities to project
## counterfactual outcomes.
##
## Usage:
##   Rscript scripts/audit_rate_prior_ab.R
##
## Output:
##   output/audit_rate_prior_ab_decomposition_latest.csv
##   output/audit_rate_prior_ab_counterfactual_latest.csv
##   docs/audits/AUDIT_RATE_PRIOR_AB_<date>.md
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(readr)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

cat("=== Under-Skew Rate Prior A/B Analysis ===\n\n")

## ---------------------------------------------------------------------------
## 1. Load resolved backtest
## ---------------------------------------------------------------------------
bt_dir <- file.path("backtest", "results")
bt_files <- list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
if (length(bt_files) == 0) stop("No walk-forward backtest CSV found.")
bt_file <- bt_files[which.max(file.size(bt_files))]
cat(sprintf("Backtest: %s\n", basename(bt_file)))

bt <- read_csv(bt_file, show_col_types = FALSE)
bt <- bt %>%
  filter(!is.na(actual_over), stat %in% c("points", "rebounds", "assists")) %>%
  mutate(
    stat = tolower(trimws(stat)),
    prob_over = suppressWarnings(as.numeric(prob_over)),
    prob_over_cal = suppressWarnings(as.numeric(prob_over_cal)),
    blended_prob_over = suppressWarnings(as.numeric(blended_prob_over)),
    prob_over_recal = suppressWarnings(as.numeric(prob_over_recal)),
    market_prob_over = suppressWarnings(as.numeric(market_prob_over)),
    actual_over = suppressWarnings(as.numeric(actual_over))
  )

cat(sprintf("Resolved rows: %d\n", nrow(bt)))

## ---------------------------------------------------------------------------
## 2. Three-way decomposition by stat
## ---------------------------------------------------------------------------
source(file.path("R", "eval_utils.R"))
clamp <- clamp_prob
ll <- function(p, y) logloss(p, y)

decomp <- bt %>%
  group_by(stat) %>%
  summarise(
    n = n(),
    actual_over_rate = mean(actual_over, na.rm = TRUE),
    raw_mean_prob = mean(prob_over, na.rm = TRUE),
    raw_brier = brier(prob_over, actual_over),
    raw_logloss = ll(prob_over, actual_over),
    raw_bias = mean(prob_over, na.rm = TRUE) - mean(actual_over, na.rm = TRUE),
    cal_mean_prob = mean(prob_over_cal, na.rm = TRUE),
    cal_brier = brier(prob_over_cal, actual_over),
    cal_bias = mean(prob_over_cal, na.rm = TRUE) - mean(actual_over, na.rm = TRUE),
    blend_mean_prob = mean(blended_prob_over, na.rm = TRUE),
    blend_brier = brier(blended_prob_over, actual_over),
    blend_bias = mean(blended_prob_over, na.rm = TRUE) - mean(actual_over, na.rm = TRUE),
    recal_mean_prob = mean(prob_over_recal, na.rm = TRUE),
    recal_brier = brier(prob_over_recal, actual_over),
    recal_bias = mean(prob_over_recal, na.rm = TRUE) - mean(actual_over, na.rm = TRUE),
    mkt_mean_prob = mean(market_prob_over, na.rm = TRUE),
    mkt_brier = brier(market_prob_over, actual_over),
    mkt_bias = mean(market_prob_over, na.rm = TRUE) - mean(actual_over, na.rm = TRUE),
    .groups = "drop"
  )

cat("\n--- Three-Way Decomposition ---\n")
for (i in seq_len(nrow(decomp))) {
  s <- decomp[i, ]
  cat(sprintf("\n  %s (n=%d):\n", s$stat, s$n))
  cat(sprintf("    Actual over rate:  %.3f\n", s$actual_over_rate))
  cat(sprintf("    Raw model prob:    %.3f  (bias=%+.4f, brier=%.4f)\n", s$raw_mean_prob, s$raw_bias, s$raw_brier))
  cat(sprintf("    Calibrated prob:   %.3f  (bias=%+.4f, brier=%.4f)\n", s$cal_mean_prob, s$cal_bias, s$cal_brier))
  cat(sprintf("    Blended prob:      %.3f  (bias=%+.4f, brier=%.4f)\n", s$blend_mean_prob, s$blend_bias, s$blend_brier))
  cat(sprintf("    Recal prob:        %.3f  (bias=%+.4f, brier=%.4f)\n", s$recal_mean_prob, s$recal_bias, s$recal_brier))
  cat(sprintf("    Market prob:       %.3f  (bias=%+.4f, brier=%.4f)\n", s$mkt_mean_prob, s$mkt_bias, s$mkt_brier))
}

## ---------------------------------------------------------------------------
## 3. EV side split by probability chain stage
## ---------------------------------------------------------------------------
ev_split <- bt %>%
  mutate(
    raw_ev_over = (prob_over * (1 + 100 / abs(suppressWarnings(as.numeric(over_odds)))) - 1),
    recal_ev_over = (prob_over_recal * (1 + 100 / abs(suppressWarnings(as.numeric(over_odds)))) - 1),
    raw_ev_under = ((1 - prob_over) * (1 + 100 / abs(suppressWarnings(as.numeric(under_odds)))) - 1),
    recal_ev_under = ((1 - prob_over_recal) * (1 + 100 / abs(suppressWarnings(as.numeric(under_odds)))) - 1)
  ) %>%
  group_by(stat) %>%
  summarise(
    n = n(),
    raw_ev_over_n = sum(raw_ev_over > 0, na.rm = TRUE),
    raw_ev_under_n = sum(raw_ev_under > 0, na.rm = TRUE),
    raw_ev_ratio = ifelse(raw_ev_over_n > 0, raw_ev_under_n / raw_ev_over_n, NA_real_),
    recal_ev_over_n = sum(recal_ev_over > 0, na.rm = TRUE),
    recal_ev_under_n = sum(recal_ev_under > 0, na.rm = TRUE),
    recal_ev_ratio = ifelse(recal_ev_over_n > 0, recal_ev_under_n / recal_ev_over_n, NA_real_),
    .groups = "drop"
  )

cat("\n--- EV Side Split by Chain Stage ---\n")
for (i in seq_len(nrow(ev_split))) {
  s <- ev_split[i, ]
  cat(sprintf(
    "  %s: raw +EV over=%d under=%d (ratio=%.2f) | recal +EV over=%d under=%d (ratio=%.2f)\n",
    s$stat,
    s$raw_ev_over_n, s$raw_ev_under_n, s$raw_ev_ratio,
    s$recal_ev_over_n, s$recal_ev_under_n, s$recal_ev_ratio
  ))
}

## ---------------------------------------------------------------------------
## 4. Counterfactual raw-probability shift analysis
## ---------------------------------------------------------------------------
shifts <- c(-0.02, -0.01, 0.0, 0.01, 0.02, 0.03, 0.05)

cat("\n--- Counterfactual Raw-Prob Shift Analysis ---\n")
cat("  (Shift applied to raw prob_over; blended re-computed with observed shrinkage ratio)\n\n")

bt_cf <- bt %>%
  filter(!is.na(prob_over), !is.na(blended_prob_over), !is.na(market_prob_over)) %>%
  mutate(
    denom = market_prob_over - prob_over,
    shrink_est = ifelse(abs(denom) > 0.001,
                        (blended_prob_over - prob_over) / denom,
                        NA_real_),
    shrink_est = pmin(pmax(shrink_est, 0), 1)
  )

median_shrink <- bt_cf %>%
  group_by(stat) %>%
  summarise(med_shrink = median(shrink_est, na.rm = TRUE), .groups = "drop")

cat(sprintf(
  "  Estimated effective shrinkage: %s\n\n",
  paste(sprintf("%s=%.3f", median_shrink$stat, median_shrink$med_shrink), collapse = ", ")
))

cf_results <- list()
for (delta in shifts) {
  cf <- bt_cf %>%
    left_join(median_shrink, by = "stat") %>%
    mutate(
      cf_raw = clamp(prob_over + delta),
      cf_blended = clamp((1 - med_shrink) * cf_raw + med_shrink * market_prob_over),
      cf_brier = (cf_blended - actual_over)^2,
      orig_brier = (blended_prob_over - actual_over)^2
    ) %>%
    group_by(stat) %>%
    summarise(
      delta = delta,
      n = n(),
      cf_blend_mean = mean(cf_blended, na.rm = TRUE),
      cf_brier = mean(cf_brier, na.rm = TRUE),
      orig_brier = mean(orig_brier, na.rm = TRUE),
      delta_brier = mean(cf_brier, na.rm = TRUE) - mean(orig_brier, na.rm = TRUE),
      cf_blend_bias = mean(cf_blended, na.rm = TRUE) - mean(actual_over, na.rm = TRUE),
      orig_blend_bias = mean(blended_prob_over, na.rm = TRUE) - mean(actual_over, na.rm = TRUE),
      .groups = "drop"
    )
  cf_results[[length(cf_results) + 1L]] <- cf
}

cf_all <- bind_rows(cf_results)

for (s in unique(cf_all$stat)) {
  cat(sprintf("  %s:\n", s))
  sub <- cf_all %>% filter(stat == s)
  cat(sprintf("    %8s  %10s  %10s  %12s  %10s\n",
              "delta", "blend_mean", "blend_bias", "delta_brier", "brier"))
  for (j in seq_len(nrow(sub))) {
    r <- sub[j, ]
    marker <- if (r$delta == 0) " <-- current" else ""
    cat(sprintf(
      "    %+7.3f  %10.4f  %+10.4f  %+12.5f  %10.4f%s\n",
      r$delta, r$cf_blend_mean, r$cf_blend_bias, r$delta_brier, r$cf_brier, marker
    ))
  }
  cat("\n")
}

overall_best <- cf_all %>%
  group_by(delta) %>%
  summarise(mean_delta_brier = mean(delta_brier, na.rm = TRUE), .groups = "drop") %>%
  arrange(mean_delta_brier, abs(delta))

per_stat_best <- cf_all %>%
  group_by(stat) %>%
  arrange(delta_brier, abs(delta), .by_group = TRUE) %>%
  slice(1L) %>%
  ungroup() %>%
  mutate(
    conclusion = case_when(
      !is.finite(delta_brier) ~ "no finite counterfactual result available",
      delta_brier < 0 & delta > 0 ~ "higher raw prob_over improves blended accuracy",
      delta_brier < 0 & delta < 0 ~ "lower raw prob_over improves blended accuracy",
      abs(delta_brier) < 1e-6 ~ "tested shifts are effectively neutral at the best row",
      TRUE ~ "no tested shift beats the current baseline"
    )
  )

## ---------------------------------------------------------------------------
## 5. Write outputs
## ---------------------------------------------------------------------------
out_dir <- "output"
if (!dir.exists(out_dir)) dir.create(out_dir, recursive = TRUE)

write_csv(decomp, file.path(out_dir, "audit_rate_prior_ab_decomposition_latest.csv"))
write_csv(cf_all, file.path(out_dir, "audit_rate_prior_ab_counterfactual_latest.csv"))

doc_dir <- file.path("docs", "audits")
if (!dir.exists(doc_dir)) dir.create(doc_dir, recursive = TRUE)
doc_file <- file.path(doc_dir, sprintf("AUDIT_RATE_PRIOR_AB_%s.md", Sys.Date()))

doc_lines <- c(
  sprintf("# Rate Prior A/B Analysis (%s)", Sys.Date()),
  "",
  "## Scope",
  sprintf("- Source: `%s`", basename(bt_file)),
  sprintf("- Resolved prop rows: %d", nrow(bt)),
  sprintf("- Stats: %s", paste(unique(bt$stat), collapse = ", ")),
  "",
  "## Three-Way Decomposition",
  "Source: `output/audit_rate_prior_ab_decomposition_latest.csv`",
  ""
)

for (i in seq_len(nrow(decomp))) {
  s <- decomp[i, ]
  doc_lines <- c(doc_lines,
    sprintf("### %s (n=%d)", s$stat, s$n),
    sprintf("- Actual over rate: %.3f", s$actual_over_rate),
    sprintf("- Raw model: mean=%.3f bias=%+.4f brier=%.4f", s$raw_mean_prob, s$raw_bias, s$raw_brier),
    sprintf("- Calibrated: mean=%.3f bias=%+.4f brier=%.4f", s$cal_mean_prob, s$cal_bias, s$cal_brier),
    sprintf("- Blended: mean=%.3f bias=%+.4f brier=%.4f", s$blend_mean_prob, s$blend_bias, s$blend_brier),
    sprintf("- Recal: mean=%.3f bias=%+.4f brier=%.4f", s$recal_mean_prob, s$recal_bias, s$recal_brier),
    sprintf("- Market: mean=%.3f bias=%+.4f brier=%.4f", s$mkt_mean_prob, s$mkt_bias, s$mkt_brier),
    ""
  )
}

doc_lines <- c(doc_lines,
  "## Counterfactual Shift Analysis",
  "Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`",
  "",
  sprintf(
    "Estimated effective shrinkage: %s",
    paste(sprintf("%s=%.3f", median_shrink$stat, median_shrink$med_shrink), collapse = ", ")
  ),
  "",
  "Interpretation: `delta` is a hypothetical shift to raw model prob_over.",
  "Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.",
  "`delta_brier` < 0 means the shift improved accuracy.",
  ""
)

for (s in unique(cf_all$stat)) {
  sub <- cf_all %>% filter(stat == s)
  doc_lines <- c(doc_lines,
    sprintf("### %s", s),
    "| delta | blend_mean | blend_bias | delta_brier | brier |",
    "| --- | --- | --- | --- | --- |"
  )
  for (j in seq_len(nrow(sub))) {
    r <- sub[j, ]
    doc_lines <- c(
      doc_lines,
      sprintf("| %+.3f | %.4f | %+.4f | %+.5f | %.4f |",
              r$delta, r$cf_blend_mean, r$cf_blend_bias, r$delta_brier, r$cf_brier)
    )
  }
  doc_lines <- c(doc_lines, "")
}

doc_lines <- c(
  doc_lines,
  "## Conclusion",
  if (nrow(overall_best) > 0) {
    sprintf(
      "- Overall best tested shift: `%+.3f` with mean `delta_brier=%+.5f` across points/rebounds/assists.",
      overall_best$delta[[1]], overall_best$mean_delta_brier[[1]]
    )
  } else {
    "- Overall best tested shift: unavailable (counterfactual table empty)."
  },
  vapply(seq_len(nrow(per_stat_best)), function(i) {
    r <- per_stat_best[i, ]
    sprintf(
      "- `%s`: best tested shift `%+.3f` (`delta_brier=%+.5f`, blend_bias=%+.4f`) -> %s.",
      r$stat, r$delta, r$delta_brier, r$cf_blend_bias, r$conclusion
    )
  }, character(1)),
  "- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.",
  ""
)

writeLines(doc_lines, doc_file)
cat(sprintf("\nAudit doc: %s\n", doc_file))
cat("Done.\n")
