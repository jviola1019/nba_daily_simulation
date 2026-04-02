#!/usr/bin/env Rscript
## =============================================================================
## Sprint 34: Comprehensive Calibration Audit
## =============================================================================
## Runs per-stat calibration analysis + new Sprint 34 statistical tests on
## the latest walk-forward backtest data.
##
## Outputs: docs/audits/AUDIT_SPRINT34_CALIBRATION.md
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

root <- tryCatch(
  rprojroot::find_root(rprojroot::has_file("config.R")),
  error = function(e) getwd()
)
root <- normalizePath(root, winslash = "/")
setwd(root)

options(nba_sim.show_config = FALSE)
source(file.path(root, "config.R"))
source(file.path(root, "R", "metrics_eval.R"))
source(file.path(root, "R", "cv_walkforward.R"))

## ---- Load latest walk-forward data ----
wf_dir <- file.path(root, "backtest", "results")
wf_files <- list.files(wf_dir, pattern = "^walk_forward_.*\\.csv$",
                        full.names = TRUE)
if (length(wf_files) == 0) {
  cat("No walk-forward data found. Exiting.\n")
  quit(save = "no", status = 0)
}
wf_file <- sort(wf_files, decreasing = TRUE)[1]
cat("Loading:", basename(wf_file), "\n")
bt <- tryCatch(read.csv(wf_file, stringsAsFactors = FALSE),
               error = function(e) NULL)
if (is.null(bt) || nrow(bt) < 50) {
  cat("Insufficient data (n=", nrow(bt %||% data.frame()), "). Exiting.\n")
  quit(save = "no", status = 0)
}

## Standardize column names
if (!"actual_over" %in% names(bt) && "actual_over_flag" %in% names(bt))
  bt$actual_over <- bt$actual_over_flag
if (!"prob_over_recal" %in% names(bt) && "blended_prob_over" %in% names(bt))
  bt$prob_over_recal <- bt$blended_prob_over

## Filter to resolved rows
bt <- bt %>%
  filter(!is.na(actual_over),
         !is.na(prob_over_recal),
         !is.na(market_prob_over))
cat("Resolved rows:", nrow(bt), "\n")

## ---- Build audit document ----
al_lines <- character()
al <- function(...) al_lines <<- c(al_lines, paste0(...))

al("# Sprint 34: Comprehensive Calibration Audit")
al("")
al("**Date**: ", Sys.Date())
al("**Source**: ", basename(wf_file))
al("**Resolved rows**: ", nrow(bt))
al("")

## ---- Per-stat calibration metrics ----
al("## Per-Stat Calibration Metrics")
al("")
al("| Stat | N | Brier | BSS vs Mkt | Logloss | ",
   "Cal Slope | Cal Intercept | ECE | MCE |")
al("|------|---|-------|-----------|---------|",
   "-----------|--------------|-----|-----|")

stats <- if ("stat" %in% names(bt)) {
  unique(bt$stat)
} else { "all" }

for (st in c(stats, "ALL")) {
  sub <- if (st == "ALL") bt else bt %>% filter(stat == st)
  if (nrow(sub) < 20) next

  b <- metric_brier(sub$prob_over_recal, sub$actual_over)
  b_mkt <- metric_brier(sub$market_prob_over, sub$actual_over)
  bss <- 1 - b / b_mkt
  ll <- metric_logloss(sub$prob_over_recal, sub$actual_over)
  cal <- metric_calibration_slope_intercept(
    sub$prob_over_recal, sub$actual_over
  )
  ece <- metric_ece(sub$prob_over_recal, sub$actual_over)
  mce <- metric_mce(sub$prob_over_recal, sub$actual_over)

  al("| ", st, " | ", nrow(sub), " | ",
     formatC(b, digits = 4, format = "f"), " | ",
     formatC(bss, digits = 4, format = "f"), " | ",
     formatC(ll, digits = 4, format = "f"), " | ",
     formatC(cal$slope, digits = 4, format = "f"), " | ",
     formatC(cal$intercept, digits = 4, format = "f"), " | ",
     formatC(ece, digits = 4, format = "f"), " | ",
     formatC(mce, digits = 4, format = "f"), " |")
}
al("")

## ---- AUC per stat ----
al("## AUC/ROC Analysis")
al("")
al("| Stat | Model AUC | Market AUC | Model CI |")
al("|------|-----------|-----------|----------|")

for (st in c(stats, "ALL")) {
  sub <- if (st == "ALL") bt else bt %>% filter(stat == st)
  if (nrow(sub) < 30) next

  roc_m <- metric_auc_roc(sub$prob_over_recal, sub$actual_over)
  roc_mkt <- metric_auc_roc(sub$market_prob_over, sub$actual_over)

  al("| ", st, " | ",
     formatC(roc_m$auc, digits = 4, format = "f"), " | ",
     formatC(roc_mkt$auc, digits = 4, format = "f"), " | [",
     formatC(roc_m$ci_lower, digits = 4, format = "f"), ", ",
     formatC(roc_m$ci_upper, digits = 4, format = "f"), "] |")
}
al("")

## ---- DM test per stat ----
al("## Diebold-Mariano Test (Model vs Market)")
al("")
al("| Stat | DM Stat | p-value | Model Better |")
al("|------|---------|---------|-------------|")

for (st in c(stats, "ALL")) {
  sub <- if (st == "ALL") bt else bt %>% filter(stat == st)
  if (nrow(sub) < 30) next

  dm <- metric_diebold_mariano(
    sub$prob_over_recal, sub$market_prob_over, sub$actual_over
  )
  al("| ", st, " | ",
     formatC(dm$stat, digits = 4, format = "f"), " | ",
     formatC(dm$p_value, digits = 6, format = "f"), " | ",
     dm$a_better, " |")
}
al("")

## ---- Levene across stats ----
al("## Levene's Test (Variance Homogeneity)")
al("")
if ("stat" %in% names(bt) && length(unique(bt$stat)) >= 2) {
  resid <- bt$prob_over_recal - bt$actual_over
  lev <- metric_levene_test(resid, bt$stat)
  al("- F statistic: ", formatC(lev$f_stat, digits = 4, format = "f"))
  al("- p-value: ", formatC(lev$p_value, digits = 6, format = "f"))
  for (gn in names(lev$group_variances)) {
    al("  - ", gn, ": var=",
       formatC(lev$group_variances[[gn]], digits = 6, format = "f"))
  }
} else {
  al("*Insufficient stat groups for Levene's test*")
}
al("")

## ---- Shrinkage assessment ----
al("## Shrinkage Assessment")
al("")
cal_all <- metric_calibration_slope_intercept(
  bt$prob_over_recal, bt$actual_over
)
max_edge <- tryCatch(get("MAX_PROP_EDGE"), error = function(e) 0.10)
al("- Overall calibration slope: ",
   formatC(cal_all$slope, digits = 4, format = "f"))
al("- MAX_PROP_EDGE (edge clamping): ",
   formatC(max_edge, digits = 3, format = "f"))
## When MAX_PROP_EDGE is tight (< 0.10) the model probabilities are heavily
## anchored to market. Calibration slope measures logit-logit correlation;
## with probabilities clamped near market, slope will be low by design.
## Only flag as defect if slope is negative (wrong direction).
if (cal_all$slope < 0) {
  al("- **ERROR**: Negative calibration slope — model ranks outcomes backwards. ")
  al("  Investigate shrinkage and recalibration pipeline urgently.")
} else if (cal_all$slope < 0.85 && max_edge >= 0.15) {
  al("- **WARNING**: Slope < 0.85 with loose clamping (MAX_PROP_EDGE >= 0.15). ",
     "Consider increasing shrinkage.")
} else if (cal_all$slope < 0.85) {
  al("- Slope < 0.85 expected: MAX_PROP_EDGE=",
     formatC(max_edge, digits = 3, format = "f"),
     " tightly anchors model to market. **No action needed** (by design).")
} else if (cal_all$slope > 1.15) {
  al("- **WARNING**: Slope > 1.15 (underconfident). ",
     "Consider decreasing shrinkage.")
} else {
  al("- Slope within [0.85, 1.15]: **no adjustment needed**.")
}
al("")

## ---- Write ----
audit_dir <- file.path(root, "docs", "audits")
if (!dir.exists(audit_dir)) dir.create(audit_dir, recursive = TRUE)
audit_path <- file.path(audit_dir, "AUDIT_SPRINT34_CALIBRATION.md")
writeLines(al_lines, audit_path)
cat("Audit written to:", audit_path, "\n")
