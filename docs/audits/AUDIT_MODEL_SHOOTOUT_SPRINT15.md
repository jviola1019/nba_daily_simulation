# Sprint 15 — Model Shootout Audit

Generated: 2026-04-24T07:22:46Z

## Pre-registered window

- Spec file: `backtest/eval_windows_sprint15.json`
- Spec sha256: `9d188c71f3756498ee2f30f44eb577507f4ada45110f38d145b7949cb330963b`
- Source CSV: `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
- Source CSV sha256: `1edc49814d1d0e87737080cd26745d38553dda4c95664608bc3d1dae282da05a`
- Frozen at: `2026-04-24T02:14:52Z`
- Player-prop rows resolved: 4363
- Team-market rows resolved: 292
- Folds seed: 20260423

See `docs/audits/PROMOTION_POLICY.md` for the four rules enforced below.

# Model Shootout — 2026-04-24

**Backtest:** `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
**Rows after stat filter:** 5786
**Folds:** initial=30 assess=14 step=7 days

## Winners (per stat)

- **points:** negbin_copula
- **rebounds:** negbin_copula
- **assists:** negbin_copula

## Promotion Gates

| model | family | delta_brier_vs_market | delta_logloss_vs_market | delta_brier_vs_current | max_stat_delta_brier_vs_current | promotion_ok | reason |
|---|---|---:|---:|---:|---:|---|---|
| glm | challenger_glm_residual | 0.0096 | 0.0209 | -0.0101 | -0.0059 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |
| hier_nb | challenger_a_hier_nb | 0.0098 | 0.0212 | -0.0100 | -0.0059 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |
| negbin_copula | current_prod_negbin_copula | 0.0198 | 0.0832 | 0.0000 | 0.0000 | no | current_baseline |
| gbm | challenger_gbm_calibrated | 0.0233 | 0.2552 | 0.0036 | 0.0150 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |
| xgboost | challenger_xgboost_calibrated | 0.0249 | 0.2192 | 0.0051 | 0.0150 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |
| dyn_form | challenger_c_dyn_form | 0.0720 | 0.3713 | 0.0523 | 0.0598 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |

No challenger clears the `above market` claim gate on this window.

## Per-model metrics

| stat | model | n | logloss | brier | ece | cal_slope |
|---|---|---:|---:|---:|---:|---:|
| points | negbin_copula | 1881 | 0.8162 | 0.2746 | 0.1081 | -0.041 |
| points | glm | 1881 | 0.7118 | 0.2583 | 0.0726 | -0.014 |
| points | gbm | 1881 | 0.8853 | 0.2661 | 0.0834 | -0.015 |
| points | xgboost | 1881 | 0.9517 | 0.2698 | 0.1020 | 0.000 |
| points | hier_nb | 1881 | 0.7127 | 0.2587 | 0.0735 | -0.021 |
| points | dyn_form | 1881 | 1.1043 | 0.3297 | 0.2014 | -0.008 |
| points | market | 1881 | 0.6931 | 0.2500 | 0.0280 | 0.499 |
| rebounds | negbin_copula | 1728 | 0.7454 | 0.2648 | 0.0823 | 0.076 |
| rebounds | glm | 1728 | 0.7125 | 0.2590 | 0.0731 | 0.130 |
| rebounds | gbm | 1728 | 0.8924 | 0.2731 | 0.1226 | -0.019 |
| rebounds | xgboost | 1728 | 0.8514 | 0.2799 | 0.1504 | 0.030 |
| rebounds | hier_nb | 1728 | 0.7125 | 0.2590 | 0.0731 | 0.130 |
| rebounds | dyn_form | 1728 | 1.0039 | 0.3084 | 0.1717 | 0.055 |
| rebounds | market | 1728 | 0.6925 | 0.2497 | 0.0282 | 0.578 |
| assists | negbin_copula | 1292 | 0.7505 | 0.2648 | 0.0779 | -0.023 |
| assists | glm | 1292 | 0.7102 | 0.2578 | 0.0692 | 0.065 |
| assists | gbm | 1292 | 1.1060 | 0.2797 | 0.1031 | -0.008 |
| assists | xgboost | 1292 | 0.9275 | 0.2710 | 0.1077 | 0.026 |
| assists | hier_nb | 1292 | 0.7102 | 0.2579 | 0.0685 | 0.065 |
| assists | dyn_form | 1292 | 1.0782 | 0.3245 | 0.1879 | -0.001 |
| assists | market | 1292 | 0.6850 | 0.2460 | 0.0147 | 1.110 |

## Paired statistical tests
_Paired bootstrap (B=
10000
), Diebold-Mariano, McNemar, KS, Levene._

| stat | challenger | reference | n | boot Δbrier | boot Δlogloss | boot brier p | DM p | McNemar p | KS p | Levene p |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| points | glm | market | 1881 | +0.00835 | +0.01873 | 0.0004 | 0.0009 | 0.0208 | 0.3582 | 0.6255 |
| points | glm | current | 1881 | -0.01629 | -0.10439 | 0.0000 | 0.0000 | 0.1851 | 0.1862 | 0.3704 |
| points | gbm | market | 1881 | +0.01608 | +0.19219 | 0.0000 | 0.0000 | 0.0909 | 0.5570 | 0.6404 |
| points | gbm | current | 1881 | -0.00856 | +0.06907 | 0.0146 | 0.0227 | 0.5060 | 0.6456 | 0.3946 |
| points | xgboost | market | 1881 | +0.01985 | +0.25858 | 0.0000 | 0.0000 | 0.2761 | 0.2960 | 0.2208 |
| points | xgboost | current | 1881 | -0.00479 | +0.13547 | 0.2876 | 0.3068 | 0.8488 | 0.5541 | 0.9168 |
| points | hier_nb | market | 1881 | +0.00871 | +0.01958 | 0.0002 | 0.0005 | 0.0093 | 0.2015 | 0.6135 |
| points | hier_nb | current | 1881 | -0.01593 | -0.10353 | 0.0000 | 0.0000 | 0.0855 | 0.1525 | 0.3780 |
| points | dyn_form | market | 1881 | +0.07974 | +0.41122 | 0.0000 | 0.0000 | 0.8296 | 0.9850 | 0.0266 |
| points | dyn_form | current | 1881 | +0.05511 | +0.28811 | 0.0000 | 0.0000 | 0.3068 | 0.8962 | 0.1896 |
| rebounds | glm | market | 1728 | +0.00929 | +0.01999 | 0.0000 | 0.0002 | 0.9032 | 0.8227 | 0.9576 |
| rebounds | glm | current | 1728 | -0.00588 | -0.03291 | 0.0488 | 0.0755 | 0.1306 | 0.2769 | 0.7582 |
| rebounds | gbm | market | 1728 | +0.02345 | +0.19990 | 0.0000 | 0.0000 | 0.1041 | 0.2099 | 0.6040 |
| rebounds | gbm | current | 1728 | +0.00827 | +0.14700 | 0.0604 | 0.0444 | 0.0008 | 0.1707 | 0.1518 |
| rebounds | xgboost | market | 1728 | +0.03018 | +0.15890 | 0.0000 | 0.0000 | 0.1517 | 0.1957 | 0.6774 |
| rebounds | xgboost | current | 1728 | +0.01500 | +0.10601 | 0.0016 | 0.0019 | 0.0063 | 0.0937 | 0.2559 |
| rebounds | hier_nb | market | 1728 | +0.00929 | +0.01999 | 0.0000 | 0.0002 | 0.9032 | 0.8227 | 0.9576 |
| rebounds | hier_nb | current | 1728 | -0.00588 | -0.03291 | 0.0488 | 0.0755 | 0.1306 | 0.2769 | 0.7582 |
| rebounds | dyn_form | market | 1728 | +0.05875 | +0.31143 | 0.0000 | 0.0000 | 0.3914 | 0.0494 | 0.2320 |
| rebounds | dyn_form | current | 1728 | +0.04357 | +0.25853 | 0.0000 | 0.0000 | 0.6113 | 0.1610 | 0.1044 |
| assists | glm | market | 1292 | +0.01187 | +0.02515 | 0.0000 | 0.0000 | 0.0003 | 0.0219 | 0.5591 |
| assists | glm | current | 1292 | -0.00692 | -0.04032 | 0.0532 | 0.0372 | 0.6986 | 0.6193 | 0.9338 |
| assists | gbm | market | 1292 | +0.03374 | +0.42093 | 0.0000 | 0.0000 | 0.0043 | 0.0373 | 0.2106 |
| assists | gbm | current | 1292 | +0.01495 | +0.35545 | 0.0064 | 0.0069 | 0.7866 | 0.1886 | 0.4087 |
| assists | xgboost | market | 1292 | +0.02503 | +0.24242 | 0.0000 | 0.0000 | 0.0349 | 0.7566 | 0.6814 |
| assists | xgboost | current | 1292 | +0.00625 | +0.17694 | 0.2218 | 0.2329 | 0.4909 | 0.7270 | 0.6135 |
| assists | hier_nb | market | 1292 | +0.01189 | +0.02517 | 0.0000 | 0.0000 | 0.0004 | 0.0238 | 0.5591 |
| assists | hier_nb | current | 1292 | -0.00690 | -0.04030 | 0.0544 | 0.0376 | 0.7363 | 0.6193 | 0.9340 |
| assists | dyn_form | market | 1292 | +0.07855 | +0.39319 | 0.0000 | 0.0000 | 0.0275 | 0.6198 | 0.3736 |
| assists | dyn_form | current | 1292 | +0.05976 | +0.32771 | 0.0000 | 0.0000 | 0.3113 | 0.2315 | 0.7412 |
