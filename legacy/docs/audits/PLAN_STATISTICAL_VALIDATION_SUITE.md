# Plan: Statistical Validation Suite

Date: 2026-03-06  
Agent: 5

## Goal

Define authoritative statistical tests to approve or reject skew/extremes fixes.

## Authoritative Tests (Gate Fix Promotion)

1. Blocked/rolling k-fold CV.
2. Brier and logloss deltas.
3. ECE and calibration slope/intercept.
4. Fisher/chi-square for +EV side imbalance.
5. Bootstrap CI for mean edge differences.
6. Paired bootstrap model-vs-market deltas.
7. Domain-specific checks:
  - props by stat/source/book/freshness bucket
  - team by market type/source/book

## Diagnostic Tests (Non-Gating, Mandatory Reporting)

1. ANOVA/GLM/logistic effect decomposition.
2. Tukey HSD and CLD grouping where sample supports.
3. ROI deciles and Precision@K decomposition.
4. Residual by bucket and temporal drift charts.

## Sample Thresholds

- Side-mix inference: `current_n >= 40`, `baseline_n >= 300`.
- Team subgroup inference requires minimum rows per market type; otherwise `insufficient_evidence`.
- Promotion blocked if confidence intervals overlap with harmful regression bounds.

## Promotion Rules

- Accept a fix only if:
  - logloss/Brier are non-worse with significance support,
  - calibration and side-balance do not materially regress,
  - rerun determinism checks pass.

## Outputs

- `stat_validation_summary.csv`
- `stat_validation_significance.csv`
- `stat_validation_reject_reasons.md`

