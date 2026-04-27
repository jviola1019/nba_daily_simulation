# Sprint 16 - Edge Engine Audit

Generated: 2026-04-24T18:12:59Z

## Pre-registered window

- Spec file: `backtest/eval_windows_sprint16.json`
- Spec sha256: ``
- Source CSV: `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
- Source CSV sha256: `1edc49814d1d0e87737080cd26745d38553dda4c95664608bc3d1dae282da05a`
- Frozen at: `2026-04-24T12:00:00Z`
- Player-prop rows resolved: 4363
- Team-market rows resolved: 292
- Folds seed: 20260517

See `docs/audits/PROMOTION_POLICY.md` for the promotion rules enforced below.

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
| gbm | challenger_gbm_calibrated | 0.0252 | 0.3244 | 0.0054 | 0.0197 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |
| xgboost | challenger_xgboost_calibrated | 0.0276 | 0.2518 | 0.0078 | 0.0224 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |
| dyn_form | challenger_c_dyn_form | 0.0720 | 0.3713 | 0.0523 | 0.0598 | no | fails_overall_noninferiority_vs_current_or_bootstrap_ci |

No challenger clears the `above market` claim gate on this window.

## Per-model metrics

| stat | model | n | logloss | brier | ece | cal_slope |
|---|---|---:|---:|---:|---:|---:|
| points | negbin_copula | 1881 | 0.8162 | 0.2746 | 0.1081 | -0.041 |
| points | glm | 1881 | 0.7118 | 0.2583 | 0.0726 | -0.014 |
| points | gbm | 1881 | 0.8594 | 0.2634 | 0.0703 | -0.006 |
| points | xgboost | 1881 | 0.8411 | 0.2665 | 0.0908 | 0.016 |
| points | hier_nb | 1881 | 0.7127 | 0.2587 | 0.0735 | -0.021 |
| points | dyn_form | 1881 | 1.1043 | 0.3297 | 0.2014 | -0.008 |
| points | market | 1881 | 0.6931 | 0.2500 | 0.0280 | 0.499 |
| rebounds | negbin_copula | 1728 | 0.7454 | 0.2648 | 0.0823 | 0.076 |
| rebounds | glm | 1728 | 0.7125 | 0.2590 | 0.0731 | 0.130 |
| rebounds | gbm | 1728 | 1.0207 | 0.2777 | 0.1163 | 0.005 |
| rebounds | xgboost | 1728 | 0.9763 | 0.2792 | 0.1313 | -0.020 |
| rebounds | hier_nb | 1728 | 0.7125 | 0.2590 | 0.0731 | 0.130 |
| rebounds | dyn_form | 1728 | 1.0039 | 0.3084 | 0.1717 | 0.055 |
| rebounds | market | 1728 | 0.6925 | 0.2497 | 0.0282 | 0.578 |
| assists | negbin_copula | 1292 | 0.7505 | 0.2648 | 0.0779 | -0.023 |
| assists | glm | 1292 | 0.7102 | 0.2578 | 0.0692 | 0.065 |
| assists | gbm | 1292 | 1.2344 | 0.2844 | 0.1150 | -0.014 |
| assists | xgboost | 1292 | 1.0451 | 0.2871 | 0.1309 | -0.002 |
| assists | hier_nb | 1292 | 0.7102 | 0.2579 | 0.0685 | 0.065 |
| assists | dyn_form | 1292 | 1.0782 | 0.3245 | 0.1879 | -0.001 |
| assists | market | 1292 | 0.6850 | 0.2460 | 0.0147 | 1.110 |

## Paired statistical tests
_Paired bootstrap uses `block` mode for gates (B=10). IID and block CIs are both reported; BH-adjusted p-values drive promotion rows._

| stat | challenger | reference | n | mode | boot delta brier | block brier CI | IID brier CI | boot brier p_bh | DM p_bh | McNemar p_bh | KS p_bh | Levene p_bh |
|---|---|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|
| points | glm | market | 1881 | fold | +0.00835 | [0.00410, 0.01013] | [0.00431, 0.01343] | 0.0000 | 0.0012 | 0.0778 | 0.6320 | 0.8749 |
| points | glm | current | 1881 | fold | -0.01629 | [-0.02039, -0.01382] | [-0.02211, -0.01192] | 0.0000 | 0.0000 | 0.3165 | 0.5869 | 0.8724 |
| points | gbm | market | 1881 | fold | +0.01347 | [0.00811, 0.01490] | [0.00947, 0.01774] | 0.0000 | 0.0000 | 0.0778 | 0.6405 | 0.8749 |
| points | gbm | current | 1881 | fold | -0.01116 | [-0.01595, -0.00811] | [-0.01956, -0.00552] | 0.0000 | 0.0050 | 0.2692 | 0.7425 | 0.8724 |
| points | xgboost | market | 1881 | fold | +0.01651 | [0.00839, 0.02028] | [0.01203, 0.02368] | 0.0000 | 0.0000 | 0.0958 | 0.7425 | 0.8749 |
| points | xgboost | current | 1881 | fold | -0.00813 | [-0.01654, -0.00172] | [-0.01769, 0.00043] | 0.0000 | 0.0755 | 0.4271 | 0.5869 | 0.8749 |
| points | hier_nb | market | 1881 | fold | +0.00871 | [0.00457, 0.01042] | [0.00475, 0.01406] | 0.0000 | 0.0008 | 0.0420 | 0.5869 | 0.8749 |
| points | hier_nb | current | 1881 | fold | -0.01593 | [-0.01999, -0.01348] | [-0.02182, -0.01130] | 0.0000 | 0.0000 | 0.1918 | 0.5869 | 0.8724 |
| points | dyn_form | market | 1881 | fold | +0.07974 | [0.07023, 0.09800] | [0.07679, 0.10037] | 0.0000 | 0.0000 | 0.8531 | 0.9850 | 0.7978 |
| points | dyn_form | current | 1881 | fold | +0.05511 | [0.04437, 0.07482] | [0.04683, 0.07994] | 0.0000 | 0.0000 | 0.4271 | 0.9271 | 0.8724 |
| rebounds | glm | market | 1728 | fold | +0.00929 | [0.00628, 0.01354] | [0.00701, 0.01269] | 0.0000 | 0.0003 | 0.8711 | 0.8815 | 0.9576 |
| rebounds | glm | current | 1728 | fold | -0.00588 | [-0.01447, 0.00001] | [-0.01023, -0.00264] | 0.2000 | 0.0755 | 0.2525 | 0.5869 | 0.8749 |
| rebounds | gbm | market | 1728 | fold | +0.02800 | [0.02254, 0.03455] | [0.02265, 0.03263] | 0.0000 | 0.0000 | 0.3994 | 0.5292 | 0.8749 |
| rebounds | gbm | current | 1728 | fold | +0.01282 | [0.00433, 0.02134] | [0.00245, 0.01665] | 0.0000 | 0.0050 | 0.0354 | 0.3167 | 0.8724 |
| rebounds | xgboost | market | 1728 | fold | +0.02951 | [0.01964, 0.03821] | [0.02555, 0.03499] | 0.0000 | 0.0000 | 0.6404 | 0.6320 | 0.8749 |
| rebounds | xgboost | current | 1728 | fold | +0.01433 | [0.00689, 0.01913] | [0.00561, 0.01895] | 0.0000 | 0.0050 | 0.0877 | 0.7082 | 0.8724 |
| rebounds | hier_nb | market | 1728 | fold | +0.00929 | [0.00628, 0.01354] | [0.00701, 0.01269] | 0.0000 | 0.0003 | 0.8711 | 0.8815 | 0.9576 |
| rebounds | hier_nb | current | 1728 | fold | -0.00588 | [-0.01447, 0.00001] | [-0.01023, -0.00264] | 0.2000 | 0.0755 | 0.2525 | 0.5869 | 0.8749 |
| rebounds | dyn_form | market | 1728 | fold | +0.05875 | [0.05122, 0.06965] | [0.04978, 0.06621] | 0.0000 | 0.0000 | 0.4985 | 0.3167 | 0.8724 |
| rebounds | dyn_form | current | 1728 | fold | +0.04357 | [0.02914, 0.05535] | [0.03329, 0.05030] | 0.0000 | 0.0000 | 0.7327 | 0.5869 | 0.8724 |
| assists | glm | market | 1292 | fold | +0.01187 | [0.00810, 0.01447] | [0.01011, 0.01329] | 0.0000 | 0.0000 | 0.0045 | 0.2379 | 0.8749 |
| assists | glm | current | 1292 | fold | -0.00692 | [-0.01667, -0.00309] | [-0.01141, -0.00045] | 0.0000 | 0.0418 | 0.7652 | 0.7425 | 0.9576 |
| assists | gbm | market | 1292 | fold | +0.03846 | [0.03200, 0.05488] | [0.03273, 0.04900] | 0.0000 | 0.0000 | 0.0045 | 0.1365 | 0.8724 |
| assists | gbm | current | 1292 | fold | +0.01967 | [0.01278, 0.03344] | [0.01063, 0.03160] | 0.0000 | 0.0008 | 0.3994 | 0.6405 | 0.8724 |
| assists | xgboost | market | 1292 | fold | +0.04116 | [0.03173, 0.04675] | [0.03424, 0.05367] | 0.0000 | 0.0000 | 0.0117 | 0.5869 | 0.8724 |
| assists | xgboost | current | 1292 | fold | +0.02237 | [0.00913, 0.02537] | [0.01555, 0.03291] | 0.0000 | 0.0003 | 0.7652 | 0.7425 | 0.8749 |
| assists | hier_nb | market | 1292 | fold | +0.01189 | [0.00811, 0.01454] | [0.01018, 0.01335] | 0.0000 | 0.0000 | 0.0045 | 0.2379 | 0.8749 |
| assists | hier_nb | current | 1292 | fold | -0.00690 | [-0.01660, -0.00304] | [-0.01142, -0.00047] | 0.0000 | 0.0418 | 0.7781 | 0.7425 | 0.9576 |
| assists | dyn_form | market | 1292 | fold | +0.07855 | [0.06786, 0.08729] | [0.06657, 0.09493] | 0.0000 | 0.0000 | 0.0778 | 0.7425 | 0.8724 |
| assists | dyn_form | current | 1292 | fold | +0.05976 | [0.05123, 0.06917] | [0.04447, 0.07793] | 0.0000 | 0.0000 | 0.4271 | 0.5869 | 0.8749 |

## Tukey HSD Cross-Check

| stat | pair | diff | lwr | upr | p_adj |
|---|---|---:|---:|---:|---:|
| points | gbm-dyn_form | -0.06488 | -0.08333 | -0.04643 | 0.0000 |
| points | glm-dyn_form | -0.06998 | -0.08843 | -0.05154 | 0.0000 |
| points | hier_nb-dyn_form | -0.06952 | -0.08797 | -0.05108 | 0.0000 |
| points | negbin_copula-dyn_form | -0.05496 | -0.07340 | -0.03651 | 0.0000 |
| points | xgboost-dyn_form | -0.06183 | -0.08028 | -0.04339 | 0.0000 |
| points | glm-gbm | -0.00510 | -0.02355 | 0.01334 | 0.9468 |
| points | hier_nb-gbm | -0.00464 | -0.02309 | 0.01380 | 0.9639 |
| points | negbin_copula-gbm | 0.00992 | -0.00852 | 0.02837 | 0.5430 |
| points | xgboost-gbm | 0.00305 | -0.01540 | 0.02149 | 0.9944 |
| points | hier_nb-glm | 0.00046 | -0.01799 | 0.01891 | 1.0000 |
| points | negbin_copula-glm | 0.01503 | -0.00342 | 0.03347 | 0.1509 |
| points | xgboost-glm | 0.00815 | -0.01030 | 0.02660 | 0.7243 |
| points | negbin_copula-hier_nb | 0.01457 | -0.00388 | 0.03301 | 0.1730 |
| points | xgboost-hier_nb | 0.00769 | -0.01076 | 0.02614 | 0.7681 |
| points | xgboost-negbin_copula | -0.00688 | -0.02532 | 0.01157 | 0.8383 |
| rebounds | gbm-dyn_form | -0.02769 | -0.05933 | 0.00395 | 0.1068 |
| rebounds | glm-dyn_form | -0.04246 | -0.07410 | -0.01082 | 0.0053 |
| rebounds | hier_nb-dyn_form | -0.04246 | -0.07410 | -0.01082 | 0.0053 |
| rebounds | negbin_copula-dyn_form | -0.03949 | -0.07113 | -0.00785 | 0.0099 |
| rebounds | xgboost-dyn_form | -0.02452 | -0.05616 | 0.00712 | 0.1873 |
| rebounds | glm-gbm | -0.01477 | -0.04641 | 0.01687 | 0.6783 |
| rebounds | hier_nb-gbm | -0.01477 | -0.04641 | 0.01687 | 0.6783 |
| rebounds | negbin_copula-gbm | -0.01180 | -0.04344 | 0.01984 | 0.8380 |
| rebounds | xgboost-gbm | 0.00317 | -0.02847 | 0.03481 | 0.9995 |
| rebounds | hier_nb-glm | -0.00000 | -0.03164 | 0.03164 | 1.0000 |
| rebounds | negbin_copula-glm | 0.00297 | -0.02867 | 0.03461 | 0.9996 |
| rebounds | xgboost-glm | 0.01794 | -0.01370 | 0.04958 | 0.4885 |
| rebounds | negbin_copula-hier_nb | 0.00297 | -0.02867 | 0.03461 | 0.9996 |
| rebounds | xgboost-hier_nb | 0.01794 | -0.01370 | 0.04958 | 0.4885 |
| rebounds | xgboost-negbin_copula | 0.01498 | -0.01666 | 0.04661 | 0.6661 |
| assists | gbm-dyn_form | -0.03491 | -0.07898 | 0.00915 | 0.1704 |
| assists | glm-dyn_form | -0.06100 | -0.10507 | -0.01694 | 0.0040 |
| assists | hier_nb-dyn_form | -0.06099 | -0.10505 | -0.01692 | 0.0040 |
| assists | negbin_copula-dyn_form | -0.05525 | -0.09932 | -0.01119 | 0.0095 |
| assists | xgboost-dyn_form | -0.02895 | -0.07302 | 0.01511 | 0.3359 |
| assists | glm-gbm | -0.02609 | -0.07015 | 0.01797 | 0.4434 |
| assists | hier_nb-gbm | -0.02607 | -0.07014 | 0.01799 | 0.4441 |
| assists | negbin_copula-gbm | -0.02034 | -0.06440 | 0.02372 | 0.6881 |
| assists | xgboost-gbm | 0.00596 | -0.03810 | 0.05002 | 0.9978 |
| assists | hier_nb-glm | 0.00002 | -0.04405 | 0.04408 | 1.0000 |
| assists | negbin_copula-glm | 0.00575 | -0.03831 | 0.04981 | 0.9982 |
| assists | xgboost-glm | 0.03205 | -0.01201 | 0.07611 | 0.2397 |
| assists | negbin_copula-hier_nb | 0.00573 | -0.03833 | 0.04980 | 0.9982 |
| assists | xgboost-hier_nb | 0.03203 | -0.01203 | 0.07610 | 0.2402 |
| assists | xgboost-negbin_copula | 0.02630 | -0.01776 | 0.07036 | 0.4349 |

## CLV Gate Outcome

| n | mean_clv_bps | lower_95 | promotion_ok |
|---:|---:|---:|---|
| 0 | NA | NA | red |
_No CLV rows available yet; Rule 2' fails honest-default._

## Audit Driver Run - 2026-04-24T18:15:19Z

## Audit Drivers

| script | status |
|---|---:|
| `scripts/audit_clv.R` | 0 |
| `scripts/audit_sgp_performance.R` | 0 |
| `scripts/audit_late_news_effectiveness.R` | 0 |
| `scripts/audit_referee_prior_calibration.R` | 0 |
| `scripts/audit_blowout_discount_fit.R` | 0 |

## Statistical Gate Requirements

- Promotion p-values must reference BH-adjusted columns.
- Block bootstrap CIs are gate-primary; IID CIs are diagnostic.
- CLV is the primary promotion metric; ROI is secondary.

## Audit Driver Run - 2026-04-26T06:33:29Z

## Audit Drivers

| script | status |
|---|---:|
| `scripts/audit_clv.R` | 0 |
| `scripts/audit_sgp_performance.R` | 0 |
| `scripts/audit_late_news_effectiveness.R` | 0 |
| `scripts/audit_referee_prior_calibration.R` | 0 |
| `scripts/audit_blowout_discount_fit.R` | 0 |

## Statistical Gate Requirements

- Promotion p-values must reference BH-adjusted columns.
- Block bootstrap CIs are gate-primary; IID CIs are diagnostic.
- CLV is the primary promotion metric; ROI is secondary.
