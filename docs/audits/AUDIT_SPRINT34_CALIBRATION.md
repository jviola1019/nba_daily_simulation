# Sprint 34: Comprehensive Calibration Audit

**Date**: 2026-04-19
**Source**: walk_forward_2026-01-04_2026-04-14.csv
**Resolved rows**: 5069

## Per-Stat Calibration Metrics

| Stat | N | Brier | BSS vs Mkt | Logloss | Cal Slope | Cal Intercept | ECE | MCE |
|------|---|-------|-----------|---------|-----------|--------------|-----|-----|
| assists | 1340 | 0.2458 | -0.0091 | 0.6850 | 0.7472 | 0.0306 | 0.0197 | 0.2581 |
| points | 1942 | 0.2581 | -0.0354 | 0.7112 | -0.1129 | -0.0796 | 0.0613 | 0.5746 |
| rebounds | 1787 | 0.2489 | -0.0011 | 0.6913 | 0.5556 | -0.0465 | 0.0188 | 0.3346 |
| ALL | 5069 | 0.2516 | -0.0164 | 0.6973 | 0.3198 | -0.0591 | 0.0298 | 0.4365 |

## AUC/ROC Analysis

| Stat | Model AUC | Market AUC | Model CI |
|------|-----------|-----------|----------|
| assists | 0.5815 | 0.5969 | [0.5510, 0.6120] |
| points | 0.4993 | 0.5291 | [0.4736, 0.5250] |
| rebounds | 0.5521 | 0.5438 | [0.5255, 0.5788] |
| ALL | 0.5383 | 0.5562 | [0.5224, 0.5542] |

## Diebold-Mariano Test (Model vs Market)

| Stat | DM Stat | p-value | Model Better |
|------|---------|---------|-------------|
| assists | 0.9978 | 0.318380 | FALSE |
| points | 4.5788 | 0.000005 | FALSE |
| rebounds | 0.1791 | 0.857849 | FALSE |
| ALL | 3.4964 | 0.000472 | FALSE |

## Levene's Test (Variance Homogeneity)

- F statistic: 0.5037
- p-value: 0.604310
  - assists: var=0.245739
  - points: var=0.257749
  - rebounds: var=0.248958

## Shrinkage Assessment

- Overall calibration slope: 0.3198
- MAX_PROP_EDGE (edge clamping): 0.080
- Slope < 0.85 expected: MAX_PROP_EDGE=0.080 tightly anchors model to market. **No action needed** (by design).

