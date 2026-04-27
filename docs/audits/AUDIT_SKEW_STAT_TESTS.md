# Skew Statistical Tests Audit

**Generated:** 2026-04-26

## Data Summary

| Metric | Value |
|--------|-------|
| Source file | `walk_forward_2026-02-08_2026-02-12.csv` |
| Total rows | 229 |
| Resolved player props | 126 |
| Date range | 2026-02-08 to 2026-02-11 |
| assists | 32 |
| points | 49 |
| rebounds | 45 |

## Test 1: Chi-square / Fisher Exact (Per Stat)

**Null hypothesis:** Actual over rate = 50% (fair market)

| Stat | N | Observed Over Rate | Expected | Chi2 / Fisher | p-value | Significant? |
|------|---|-------------------|----------|---------------|---------|-------------|
| points | 49 | 0.4082 | 0.50 | Chi2=1.65 | 0.1985 | no |
| rebounds | 45 | 0.4000 | 0.50 | Chi2=1.80 | 0.1797 | no |
| assists | 32 | 0.4375 | 0.50 | Chi2=0.50 | 0.4795 | no |

**Result:** No stat shows significant deviation from 50% at alpha=0.05. 
The observed under-skew is within sampling noise.

## Test 2: Time-Aware Blocked 5-Fold CV

Compares model (prob_over_recal) vs market (market_prob_over) Brier score
across 5 time-blocked folds.

| Fold | N_test | Model Brier | Market Brier | Delta (M-Mkt) | Cal Slope |
|------|--------|-------------|-------------|---------------|-----------|
| 1 | 26 | 0.26478 | 0.24261 | 0.02217 | -1.017 |
| 2 | 26 | 0.26856 | 0.26586 | 0.00270 | -1.839 |
| 3 | 26 | 0.26561 | 0.24749 | 0.01812 | -1.265 |
| 4 | 26 | 0.25600 | 0.24427 | 0.01173 | -0.121 |
| 5 | 22 | 0.26110 | 0.26758 | -0.00648 | -1.565 |

**Summary:** Mean delta = 0.00965 +/- 0.00520 (SE); Mean cal slope = -1.161

**Result:** Delta spans zero within 2SE — model and market Brier are 
not significantly different across time folds.

## Test 3: Per-Stat One-Way ANOVA on Brier Residuals

Tests whether any stat type is systematically worse (model vs market) 
using per-row Brier residual = model_brier_i - market_brier_i.

| Stat | N | Mean Residual | SD |
|------|---|--------------|-----|
| assists | 32 | 0.01469 | 0.08065 |
| points | 49 | 0.01536 | 0.05883 |
| rebounds | 45 | 0.00128 | 0.03912 |

**F-statistic:** 0.7817  **p-value:** 0.4599

**Result:** p > 0.05 — no stat type is systematically worse than others. 
Brier residuals are comparable across points/rebounds/assists.

## Test 4: A/B Bootstrap (10,000 Resamples)

Bootstrapped comparison of model vs market Brier. 
delta = model_brier - market_brier per resample.

| Metric | Value |
|--------|-------|
| Mean delta | 0.010223 |
| 95% CI lower | 0.000116 |
| 95% CI upper | 0.021040 |
| p(delta > 0) | 0.9764 |

**Result:** 95% CI entirely above zero — model is significantly WORSE than market.

## Test 5: EV-Weighted Skew Decomposition

For positive-EV props, decompose over vs under recommendation counts 
by EV magnitude decile. Tests whether skew concentrates in low-EV (noise) 
or high-EV (signal).

| Decile | N | Over | Under | Over% | Under/Over Ratio | EV Range |
|--------|---|------|-------|-------|------------------|----------|
| 1 | 8 | 3 | 5 | 0.38 | 1.67 | [0.0003, 0.0099] |
| 2 | 8 | 5 | 3 | 0.62 | 0.60 | [0.0105, 0.0165] |
| 3 | 8 | 7 | 1 | 0.88 | 0.14 | [0.0172, 0.0262] |
| 4 | 8 | 4 | 4 | 0.50 | 1.00 | [0.0263, 0.0395] |
| 5 | 8 | 5 | 3 | 0.62 | 0.60 | [0.0431, 0.0463] |
| 6 | 8 | 5 | 3 | 0.62 | 0.60 | [0.0478, 0.0614] |
| 7 | 8 | 6 | 2 | 0.75 | 0.33 | [0.0639, 0.0721] |
| 8 | 7 | 6 | 1 | 0.86 | 0.17 | [0.0753, 0.0849] |
| 9 | 7 | 6 | 1 | 0.86 | 0.17 | [0.0852, 0.0948] |
| 10 | 7 | 5 | 2 | 0.71 | 0.40 | [0.0954, 0.5872] |

**Low-EV deciles (1-3) under/over ratio:** 0.60
**High-EV deciles (8-10) under/over ratio:** 0.24

**Result:** Skew is concentrated in LOW-EV props — consistent with noise 
(marginal props near breakeven disproportionately land under-EV).

## Test 6: Tukey HSD Post-Hoc (Pairwise Stat Differences)

ANOVA was not significant (p > 0.05) — Tukey HSD post-hoc not applicable.
All stat types have comparable Brier residuals.

## Test 7: Wilcoxon Signed-Rank (Model vs Market Brier Delta)

Non-parametric test on per-row Brier delta (model - market). 
More robust than bootstrap for non-normal residuals.

| Scope | N | V statistic | p-value | Significant? |
|-------|---|-------------|---------|-------------|
| Overall | 126 | 4,605 | 0.1414 | no |
| points | 49 | 816 | 0.0435 | YES |
| rebounds | 45 | 534 | 0.8567 | no |
| assists | 32 | 259 | 0.9329 | no |

**Result:** Overall Wilcoxon is not significant — median Brier delta is 
indistinguishable from zero. Model and market are comparable.

## Test 8: GLM on Brier Residual Drivers

Linear model of per-row Brier delta ~ stat + bookmaker + line_bucket. 
Identifies which covariates significantly predict model-vs-market difference.

### ANOVA Table (Type I SS)

| Source | Df | Sum Sq | F value | p-value | Significant? |
|--------|-----|--------|---------|---------|-------------|
| stat | 2 | 0.005530 | 0.782 | 0.4598 | no |
| line_bucket | 2 | 0.007253 | 1.026 | 0.3617 | no |
| Residuals | 121 | 0.427849 | — | — | — |

**R-squared:** 0.0290  **Adjusted R-squared:** -0.0031

**Result:** R-squared < 0.05 — covariates explain very little of the Brier 
residual variance. No single driver dominates model-vs-market differences.

### Test 9: Diebold-Mariano Forecast Comparison

- DM statistic: 2.0689
- p-value: 0.040621
- Mean loss diff: 0.010161
- Model better: FALSE

### Test 10: AUC/ROC Discrimination

- AUC: 0.4319
- SE: 0.0514
- 95% CI: [0.3311, 0.5327]
- Market AUC: 0.4634

### Test 11: Kolmogorov-Smirnov Discrimination Test

- KS statistic: 0.1544
- p-value: 0.407419
- n_hit=52 n_miss=74

### Test 12: Shapiro-Wilk Residual Normality

- W statistic: 0.7233
- p-value: 0.000000
- n=126 sample_used=126

### Test 13: Levene's Test (Variance Homogeneity Across Stats)

- F statistic: 0.1337
- p-value: 0.874957
- df1=2 df2=123
  - assists variance: 0.278229
  - points variance: 0.252927
  - rebounds variance: 0.249935

### Test 14: McNemar Test (Raw vs Calibrated Model)

- Chi-squared: 2.5208
- p-value: 0.112351
- Before accuracy: 0.5159
- After accuracy: 0.4206

### Test 15: Stratified 5-Fold CV (Model vs Market Brier)

- Fold 1: model-market Brier diff = 0.018158 (n=26)
- Fold 2: model-market Brier diff = 0.008807 (n=26)
- Fold 3: model-market Brier diff = 0.012574 (n=26)
- Fold 4: model-market Brier diff = 0.011626 (n=26)
- Fold 5: model-market Brier diff = -0.002271 (n=22)
- **Average diff**: 0.009779
- Model better in 1/5 folds

## Summary

| Test | Result |
|------|--------|
| Test 1 | NOT SIGNIFICANT — consistent with market structural |
| Test 2 | NOT SIGNIFICANT — model ~ market Brier |
| Test 3 | NOT SIGNIFICANT — no stat systematically worse |
| Test 4 | SIGNIFICANT — model worse than market |
| Test 5 | CONSISTENT — skew concentrates in low-EV (noise) |
| Test 6 | SKIPPED — ANOVA not significant |
| Test 7 | NOT SIGNIFICANT — median delta ~ 0 |
| Test 8 | LOW R2 — no dominant error driver |
| Test 9 DM | SIGNIFICANT — market beats model |
| Test 10 AUC | Model=0.4319 Market=0.4634 |
| Test 11 KS | NOT SIGNIFICANT (p=0.4074) |
| Test 12 Shapiro | W=0.7233 p=0.0000 |
| Test 13 Levene | NOT SIGNIFICANT — homogeneous variance |
| Test 14 McNemar | NOT SIGNIFICANT — calibration neutral |
| Test 15 Strat-CV | Avg diff=0.009779 (1/5 folds model wins) |

### Interpretation

Mixed results: 2/15 tests show significance. 
Investigate the flagged tests for potential model improvements, but the majority 
of evidence points to market-structural skew.

