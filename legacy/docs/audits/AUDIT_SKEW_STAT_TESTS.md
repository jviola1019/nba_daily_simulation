# Skew Statistical Tests Audit

**Generated:** 2026-03-03

## Data Summary

| Metric | Value |
|--------|-------|
| Source file | `walk_forward_2026-01-04_2026-03-01.csv` |
| Total rows | 11454 |
| Resolved player props | 9422 |
| Date range | 2026-01-04 to 2026-03-01 |
| assists | 2463 |
| points | 3574 |
| rebounds | 3385 |

## Test 1: Chi-square / Fisher Exact (Per Stat)

**Null hypothesis:** Actual over rate = 50% (fair market)

| Stat | N | Observed Over Rate | Expected | Chi2 / Fisher | p-value | Significant? |
|------|---|-------------------|----------|---------------|---------|-------------|
| points | 3574 | 0.4729 | 0.50 | Chi2=10.53 | 0.0012 | YES |
| rebounds | 3385 | 0.4744 | 0.50 | Chi2=8.84 | 0.0029 | YES |
| assists | 2463 | 0.4872 | 0.50 | Chi2=1.61 | 0.2043 | no |

**Result:** At least one stat shows significant deviation from 50%. 
This indicates the over-rate skew is statistically real, not sampling noise.

## Test 2: Time-Aware Blocked 5-Fold CV

Compares model (prob_over_recal) vs market (market_prob_over) Brier score
across 5 time-blocked folds.

| Fold | N_test | Model Brier | Market Brier | Delta (M-Mkt) | Cal Slope |
|------|--------|-------------|-------------|---------------|-----------|
| 1 | 1885 | 0.24719 | 0.24783 | -0.00064 | 0.889 |
| 2 | 1885 | 0.24855 | 0.24819 | 0.00037 | 0.711 |
| 3 | 1885 | 0.24782 | 0.24667 | 0.00115 | 0.789 |
| 4 | 1885 | 0.25065 | 0.25014 | 0.00051 | 0.368 |
| 5 | 1882 | 0.24674 | 0.24832 | -0.00158 | 0.772 |

**Summary:** Mean delta = -0.00004 +/- 0.00048 (SE); Mean cal slope = 0.706

**Result:** Delta spans zero within 2SE — model and market Brier are 
not significantly different across time folds.

## Test 3: Per-Stat One-Way ANOVA on Brier Residuals

Tests whether any stat type is systematically worse (model vs market) 
using per-row Brier residual = model_brier_i - market_brier_i.

| Stat | N | Mean Residual | SD |
|------|---|--------------|-----|
| assists | 2463 | 0.00033 | 0.03655 |
| points | 3574 | -0.00036 | 0.04493 |
| rebounds | 3385 | 0.00003 | 0.03908 |

**F-statistic:** 0.2198  **p-value:** 0.8027

**Result:** p > 0.05 — no stat type is systematically worse than others. 
Brier residuals are comparable across points/rebounds/assists.

## Test 4: A/B Bootstrap (10,000 Resamples)

Bootstrapped comparison of model vs market Brier. 
delta = model_brier - market_brier per resample.

| Metric | Value |
|--------|-------|
| Mean delta | -0.000035 |
| 95% CI lower | -0.000864 |
| 95% CI upper | 0.000775 |
| p(delta > 0) | 0.4747 |

**Result:** 95% CI spans zero — no significant difference between model and 
market Brier scores. Under-skew is market-structural, not model defect.

## Test 5: EV-Weighted Skew Decomposition

For positive-EV props, decompose over vs under recommendation counts 
by EV magnitude decile. Tests whether skew concentrates in low-EV (noise) 
or high-EV (signal).

| Decile | N | Over | Under | Over% | Under/Over Ratio | EV Range |
|--------|---|------|-------|-------|------------------|----------|
| 1 | 385 | 164 | 221 | 0.43 | 1.35 | [0.0000, 0.0061] |
| 2 | 385 | 156 | 229 | 0.41 | 1.47 | [0.0061, 0.0127] |
| 3 | 385 | 163 | 222 | 0.42 | 1.36 | [0.0127, 0.0196] |
| 4 | 385 | 149 | 236 | 0.39 | 1.58 | [0.0196, 0.0276] |
| 5 | 385 | 154 | 231 | 0.40 | 1.50 | [0.0276, 0.0363] |
| 6 | 385 | 157 | 228 | 0.41 | 1.45 | [0.0363, 0.0464] |
| 7 | 385 | 141 | 244 | 0.37 | 1.73 | [0.0464, 0.0577] |
| 8 | 385 | 138 | 247 | 0.36 | 1.79 | [0.0578, 0.0753] |
| 9 | 385 | 101 | 284 | 0.26 | 2.81 | [0.0754, 0.1022] |
| 10 | 384 | 81 | 303 | 0.21 | 3.74 | [0.1023, 0.4699] |

**Low-EV deciles (1-3) under/over ratio:** 1.39
**High-EV deciles (8-10) under/over ratio:** 2.61

**Result:** Skew is concentrated in HIGH-EV props — suggests model defect in 
high-confidence predictions.

## Summary

| Test | Result |
|------|--------|
| Test 1 | SIGNIFICANT — over-rate deviates from 50% |
| Test 2 | NOT SIGNIFICANT — model ~ market Brier |
| Test 3 | NOT SIGNIFICANT — no stat systematically worse |
| Test 4 | NOT SIGNIFICANT — CI spans zero |
| Test 5 | CONCERN — skew concentrates in high-EV |

### Interpretation

Mixed results: 1/5 tests show significance. 
Investigate the flagged tests for potential model improvements, but the majority 
of evidence points to market-structural skew.

