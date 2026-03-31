# EV Balance + Calibration Audit (2026-03-22)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-03-21.csv`
- Resolved prop rows: 3,099  |  Team market rows: 0

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists           825    48.2%    49.9%    45.6%    45.6%        70       355    5.07
| points           1179    48.2%    49.9%    46.0%    46.0%       314       488    1.55
| rebounds         1095    46.5%    49.6%    44.8%    44.8%       109       462    4.24

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=825): brier=0.2498  logloss=0.7104  ece=0.0646  delta_brier=NA [NA, NA]
- `blended` (n=825): brier=0.2433  logloss=0.6795  ece=0.0304  delta_brier=0.0006 [-0.0050, 0.0061]
- `recal` (n=825): brier=0.2433  logloss=0.6795  ece=0.0304  delta_brier=0.0006 [-0.0050, 0.0061]
- `market` (n=825): brier=0.2427  logloss=0.6784  ece=0.0381  delta_brier=NA [NA, NA]

### points
- `raw` (n=1179): brier=0.2692  logloss=0.7869  ece=0.0918  delta_brier=NA [NA, NA]
- `blended` (n=1179): brier=0.2553  logloss=0.7058  ece=0.0513  delta_brier=0.0069 [0.0008, 0.0137]
- `recal` (n=1179): brier=0.2553  logloss=0.7058  ece=0.0513  delta_brier=0.0069 [0.0008, 0.0137]
- `market` (n=1179): brier=0.2485  logloss=0.6901  ece=0.0223  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1095): brier=0.2596  logloss=0.7367  ece=0.0531  delta_brier=NA [NA, NA]
- `blended` (n=1095): brier=0.2501  logloss=0.6951  ece=0.0335  delta_brier=0.0025 [-0.0032, 0.0091]
- `recal` (n=1095): brier=0.2501  logloss=0.6951  ece=0.0335  delta_brier=0.0025 [-0.0032, 0.0091]
- `market` (n=1095): brier=0.2476  logloss=0.6883  ece=0.0331  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`


## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.953  intercept=0.100
- `assists/recal`: slope=0.953  intercept=0.100
- `assists/market`: slope=1.630  intercept=-0.063
- `points/blended`: slope=0.236  intercept=-0.032
- `points/recal`: slope=0.236  intercept=-0.032
- `points/market`: slope=2.648  intercept=-0.060
- `rebounds/blended`: slope=0.389  intercept=-0.056
- `rebounds/recal`: slope=0.389  intercept=-0.056
- `rebounds/market`: slope=0.969  intercept=-0.125
