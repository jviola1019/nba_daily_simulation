# Sprint 34: Comprehensive Calibration Audit

**Date**: 2026-04-20
**Source**: walk_forward_2026-02-08_2026-02-12.csv
**Resolved rows**: 126

## Per-Stat Calibration Metrics

| Stat | N | Brier | BSS vs Mkt | Logloss | Cal Slope | Cal Intercept | ECE | MCE |
|------|---|-------|-----------|---------|-----------|--------------|-----|-----|
| assists | 32 | 0.2706 | -0.0574 | 0.7367 | -2.1089 | -0.5206 | 0.1480 | 0.7314 |
| points | 49 | 0.2672 | -0.0610 | 0.7279 | -3.3346 | 0.2590 | 0.1425 | 0.1607 |
| rebounds | 45 | 0.2538 | -0.0051 | 0.7008 | -0.4750 | -0.4119 | 0.0970 | 0.2109 |
| ALL | 126 | 0.2633 | -0.0401 | 0.7205 | -1.2439 | -0.3102 | 0.1257 | 0.7314 |

## AUC/ROC Analysis

| Stat | Model AUC | Market AUC | Model CI |
|------|-----------|-----------|----------|
| assists | 0.3651 | 0.4722 | [0.1716, 0.5586] |
| points | 0.3690 | 0.4224 | [0.2124, 0.5255] |
| rebounds | 0.4609 | 0.4856 | [0.2884, 0.6334] |
| ALL | 0.4319 | 0.4634 | [0.3311, 0.5327] |

## Diebold-Mariano Test (Model vs Market)

| Stat | DM Stat | p-value | Model Better |
|------|---------|---------|-------------|
| assists | 1.2935 | 0.195828 | FALSE |
| points | 1.5292 | 0.126215 | FALSE |
| rebounds | 0.2132 | 0.831204 | FALSE |
| ALL | 2.0771 | 0.037791 | FALSE |

## Levene's Test (Variance Homogeneity)

- F statistic: 0.1337
- p-value: 0.874957
  - assists: var=0.278229
  - points: var=0.252927
  - rebounds: var=0.249935

## Shrinkage Assessment

- Overall calibration slope: -1.2439
- MAX_PROP_EDGE (edge clamping): 0.080
- **ERROR**: Negative calibration slope — model ranks outcomes backwards. 
  Investigate shrinkage and recalibration pipeline urgently.

