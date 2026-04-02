# Skew Statistical Tests Audit

**Generated:** 2026-04-01

## Data Summary

| Metric | Value |
|--------|-------|
| Source file | `walk_forward_2026-01-04_2026-04-01.csv` |
| Total rows | 5304 |
| Resolved player props | 4782 |
| Date range | 2026-01-04 to 2026-03-31 |
| assists | 1267 |
| points | 1833 |
| rebounds | 1682 |

## Test 1: Chi-square / Fisher Exact (Per Stat)

**Null hypothesis:** Actual over rate = 50% (fair market)

| Stat | N | Observed Over Rate | Expected | Chi2 / Fisher | p-value | Significant? |
|------|---|-------------------|----------|---------------|---------|-------------|
| points | 1833 | 0.4801 | 0.50 | Chi2=2.91 | 0.0882 | no |
| rebounds | 1682 | 0.4768 | 0.50 | Chi2=3.62 | 0.0572 | no |
| assists | 1267 | 0.4830 | 0.50 | Chi2=1.46 | 0.2270 | no |

**Result:** No stat shows significant deviation from 50% at alpha=0.05. 
The observed under-skew is within sampling noise.

## Test 2: Time-Aware Blocked 5-Fold CV

Compares model (prob_over_recal) vs market (market_prob_over) Brier score
across 5 time-blocked folds.

| Fold | N_test | Model Brier | Market Brier | Delta (M-Mkt) | Cal Slope |
|------|--------|-------------|-------------|---------------|-----------|
| 1 | 957 | 0.24769 | 0.24678 | 0.00091 | 0.842 |
| 2 | 957 | 0.24819 | 0.24680 | 0.00139 | 0.569 |
| 3 | 957 | 0.24913 | 0.24659 | 0.00254 | 0.588 |
| 4 | 957 | 0.25508 | 0.24977 | 0.00531 | 0.105 |
| 5 | 954 | 0.25774 | 0.24768 | 0.01006 | 0.050 |

**Summary:** Mean delta = 0.00404 +/- 0.00169 (SE); Mean cal slope = 0.431

**Result:** Model is systematically worse than market 
across time folds (delta outside 2SE).

## Test 3: Per-Stat One-Way ANOVA on Brier Residuals

Tests whether any stat type is systematically worse (model vs market) 
using per-row Brier residual = model_brier_i - market_brier_i.

| Stat | N | Mean Residual | SD |
|------|---|--------------|-----|
| assists | 1267 | 0.00212 | 0.08141 |
| points | 1833 | 0.00903 | 0.08529 |
| rebounds | 1682 | 0.00005 | 0.06607 |

**F-statistic:** 6.3432  **p-value:** 0.0018

**Result:** p < 0.05 — at least one stat type has significantly different 
Brier residuals. Investigate per-stat calibration.

## Test 4: A/B Bootstrap (10,000 Resamples)

Bootstrapped comparison of model vs market Brier. 
delta = model_brier - market_brier per resample.

| Metric | Value |
|--------|-------|
| Mean delta | 0.004056 |
| 95% CI lower | 0.001864 |
| 95% CI upper | 0.006279 |
| p(delta > 0) | 0.9999 |

**Result:** 95% CI entirely above zero — model is significantly WORSE than market.

## Test 5: EV-Weighted Skew Decomposition

For positive-EV props, decompose over vs under recommendation counts 
by EV magnitude decile. Tests whether skew concentrates in low-EV (noise) 
or high-EV (signal).

| Decile | N | Over | Under | Over% | Under/Over Ratio | EV Range |
|--------|---|------|-------|-------|------------------|----------|
| 1 | 273 | 122 | 151 | 0.45 | 1.24 | [0.0001, 0.0112] |
| 2 | 273 | 132 | 141 | 0.48 | 1.07 | [0.0112, 0.0229] |
| 3 | 273 | 143 | 130 | 0.52 | 0.91 | [0.0229, 0.0378] |
| 4 | 273 | 158 | 115 | 0.58 | 0.73 | [0.0379, 0.0510] |
| 5 | 273 | 160 | 113 | 0.59 | 0.71 | [0.0510, 0.0658] |
| 6 | 273 | 141 | 132 | 0.52 | 0.94 | [0.0659, 0.0847] |
| 7 | 272 | 160 | 112 | 0.59 | 0.70 | [0.0847, 0.1027] |
| 8 | 272 | 136 | 136 | 0.50 | 1.00 | [0.1029, 0.1411] |
| 9 | 272 | 107 | 165 | 0.39 | 1.54 | [0.1412, 0.2429] |
| 10 | 272 | 45 | 227 | 0.17 | 5.04 | [0.2432, 0.6652] |

**Low-EV deciles (1-3) under/over ratio:** 1.06
**High-EV deciles (8-10) under/over ratio:** 1.83

**Result:** Skew is concentrated in HIGH-EV props — suggests model defect in 
high-confidence predictions.

## Test 6: Tukey HSD Post-Hoc (Pairwise Stat Differences)

| Pair | Diff | Lower 95% CI | Upper 95% CI | p adj |
|------|------|-------------|-------------|-------|
| points-assists | 0.006911 | 0.000232 | 0.013590 | 0.0405 |
| rebounds-assists | -0.002072 | -0.008872 | 0.004729 | 0.7551 |
| rebounds-points | -0.008983 | -0.015155 | -0.002810 | 0.0019 |

### Compact Letter Display (CLD)

| Stat | Group |
|------|-------|
| assists | a |
| points | b |
| rebounds | a |

Stats sharing a letter are not significantly different (p adj > 0.05).

## Test 7: Wilcoxon Signed-Rank (Model vs Market Brier Delta)

Non-parametric test on per-row Brier delta (model - market). 
More robust than bootstrap for non-normal residuals.

| Scope | N | V statistic | p-value | Significant? |
|-------|---|-------------|---------|-------------|
| Overall | 4782 | 5,759,382 | 0.6653 | no |
| points | 1833 | 888,057 | 0.0356 | YES |
| rebounds | 1682 | 681,732 | 0.1924 | no |
| assists | 1267 | 399,996 | 0.8997 | no |

**Result:** Overall Wilcoxon is not significant — median Brier delta is 
indistinguishable from zero. Model and market are comparable.

## Test 8: GLM on Brier Residual Drivers

Linear model of per-row Brier delta ~ stat + bookmaker + line_bucket. 
Identifies which covariates significantly predict model-vs-market difference.

### ANOVA Table (Type I SS)

| Source | Df | Sum Sq | F value | p-value | Significant? |
|--------|-----|--------|---------|---------|-------------|
| stat | 2 | 0.077135 | 6.342 | 0.0018 | YES |
| bookmaker_top | 1 | 0.004874 | 0.801 | 0.3707 | no |
| line_bucket | 3 | 0.013076 | 0.717 | 0.5419 | no |
| Residuals | 4775 | 29.039067 | — | — | — |

**R-squared:** 0.0033  **Adjusted R-squared:** 0.0020

**Result:** R-squared < 0.05 — covariates explain very little of the Brier 
residual variance. No single driver dominates model-vs-market differences.

### Test 9: Diebold-Mariano Forecast Comparison

- DM statistic: 3.3337
- p-value: 0.000857
- Mean loss diff: 0.004039
- Model better: FALSE

### Test 10: AUC/ROC Discrimination

- AUC: 0.5395
- SE: 0.0083
- 95% CI: [0.5231, 0.5558]
- Market AUC: 0.5561

### Test 11: Kolmogorov-Smirnov Discrimination Test

- KS statistic: 0.0688
- p-value: 0.000025
- n_hit=2294 n_miss=2488

### Test 12: Shapiro-Wilk Residual Normality

- W statistic: 0.7693
- p-value: 0.000000
- n=4782 sample_used=4782

### Test 13: Levene's Test (Variance Homogeneity Across Stats)

- F statistic: 0.7142
- p-value: 0.489634
- df1=2 df2=4779
  - assists variance: 0.245799
  - points variance: 0.258061
  - rebounds variance: 0.248451

### Test 14: McNemar Test (Raw vs Calibrated Model)

- Chi-squared: 2.0371
- p-value: 0.153498
- Before accuracy: 0.5412
- After accuracy: 0.5309

### Test 15: Stratified 5-Fold CV (Model vs Market Brier)

- Fold 1: model-market Brier diff = 0.001021 (n=958)
- Fold 2: model-market Brier diff = 0.001231 (n=958)
- Fold 3: model-market Brier diff = 0.002140 (n=958)
- Fold 4: model-market Brier diff = 0.005898 (n=958)
- Fold 5: model-market Brier diff = 0.009953 (n=950)
- **Average diff**: 0.004049
- Model better in 0/5 folds

## Summary

| Test | Result |
|------|--------|
| Test 1 | NOT SIGNIFICANT — consistent with market structural |
| Test 2 | SIGNIFICANT — model worse than market |
| Test 3 | SIGNIFICANT — stat-level Brier differences exist |
| Test 4 | SIGNIFICANT — model worse than market |
| Test 5 | CONCERN — skew concentrates in high-EV |
| Test 6 | Tukey HSD completed — see CLD table |
| Test 7 | NOT SIGNIFICANT — median delta ~ 0 |
| Test 8 | LOW R2 — no dominant error driver |
| Test 9 DM | SIGNIFICANT — market beats model |
| Test 10 AUC | Model=0.5395 Market=0.5561 |
| Test 11 KS | SIGNIFICANT (D=0.0688) — model discriminates |
| Test 12 Shapiro | W=0.7693 p=0.0000 |
| Test 13 Levene | NOT SIGNIFICANT — homogeneous variance |
| Test 14 McNemar | NOT SIGNIFICANT — calibration neutral |
| Test 15 Strat-CV | Avg diff=0.004049 (0/5 folds model wins) |

### Interpretation

**Warning:** 5/15 tests show significance. 
Strong evidence of a model defect contributing to under-skew. 
Prioritize calibration and shrinkage tuning.

