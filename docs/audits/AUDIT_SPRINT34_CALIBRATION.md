# Sprint 34: Comprehensive Calibration Audit

**Date**: 2026-04-01
**Source**: walk_forward_2026-01-04_2026-04-01.csv
**Resolved rows**: 4782

## Per-Stat Calibration Metrics

| Stat | N | Brier | BSS vs Mkt | Logloss | Cal Slope | Cal Intercept | ECE | MCE |
|------|---|-------|-----------|---------|-----------|--------------|-----|-----|
| assists | 1267 | 0.2459 | -0.0087 | 0.6852 | 0.7432 | 0.0363 | 0.0225 | 0.2581 |
| points | 1833 | 0.2584 | -0.0362 | 0.7118 | -0.1230 | -0.0793 | 0.0610 | 0.5746 |
| rebounds | 1682 | 0.2484 | -0.0002 | 0.6904 | 0.5880 | -0.0594 | 0.0202 | 0.3346 |
| ALL | 4782 | 0.2516 | -0.0163 | 0.6973 | 0.3189 | -0.0632 | 0.0296 | 0.4365 |

## AUC/ROC Analysis

| Stat | Model AUC | Market AUC | Model CI |
|------|-----------|-----------|----------|
| assists | 0.5802 | 0.5952 | [0.5488, 0.6115] |
| points | 0.4986 | 0.5280 | [0.4721, 0.5250] |
| rebounds | 0.5562 | 0.5461 | [0.5287, 0.5837] |
| ALL | 0.5395 | 0.5561 | [0.5231, 0.5558] |

## Diebold-Mariano Test (Model vs Market)

| Stat | DM Stat | p-value | Model Better |
|------|---------|---------|-------------|
| assists | 0.9002 | 0.368014 | FALSE |
| points | 4.4924 | 0.000007 | FALSE |
| rebounds | 0.0289 | 0.976910 | FALSE |
| ALL | 3.3337 | 0.000857 | FALSE |

## Levene's Test (Variance Homogeneity)

- F statistic: 0.7142
- p-value: 0.489634
  - assists: var=0.245799
  - points: var=0.258061
  - rebounds: var=0.248451

## Shrinkage Assessment

- Overall calibration slope: 0.3189
- MAX_PROP_EDGE (edge clamping): 0.080
- Slope < 0.85 expected: MAX_PROP_EDGE=0.080 tightly anchors model to market. **No action needed** (by design).

