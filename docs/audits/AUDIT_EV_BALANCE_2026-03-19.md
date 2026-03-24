# EV Balance + Calibration Audit (2026-03-19)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-03-17.csv`
- Resolved prop rows: 3,007  |  Team market rows: 0

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists           767    47.6%    49.8%    45.6%    45.6%        62       329    5.31
| points           1179    48.2%    49.9%    46.0%    46.0%       314       488    1.55
| rebounds         1061    46.3%    49.6%    44.9%    44.9%       100       448    4.48

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=767): brier=0.2461  logloss=0.6869  ece=0.0573  delta_brier=NA [NA, NA]
- `blended` (n=767): brier=0.2413  logloss=0.6751  ece=0.0256  delta_brier=-0.0020 [-0.0073, 0.0038]
- `recal` (n=767): brier=0.2413  logloss=0.6751  ece=0.0256  delta_brier=-0.0020 [-0.0073, 0.0038]
- `market` (n=767): brier=0.2432  logloss=0.6795  ece=0.0372  delta_brier=NA [NA, NA]

### points
- `raw` (n=1179): brier=0.2692  logloss=0.7869  ece=0.0918  delta_brier=NA [NA, NA]
- `blended` (n=1179): brier=0.2553  logloss=0.7058  ece=0.0513  delta_brier=0.0069 [0.0008, 0.0137]
- `recal` (n=1179): brier=0.2553  logloss=0.7058  ece=0.0513  delta_brier=0.0069 [0.0008, 0.0137]
- `market` (n=1179): brier=0.2485  logloss=0.6901  ece=0.0223  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1061): brier=0.2596  logloss=0.7371  ece=0.0537  delta_brier=NA [NA, NA]
- `blended` (n=1061): brier=0.2502  logloss=0.6955  ece=0.0370  delta_brier=0.0026 [-0.0032, 0.0082]
- `recal` (n=1061): brier=0.2502  logloss=0.6955  ece=0.0370  delta_brier=0.0026 [-0.0032, 0.0082]
- `market` (n=1061): brier=0.2475  logloss=0.6882  ece=0.0353  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`


## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=1.089  intercept=0.097
- `assists/recal`: slope=1.089  intercept=0.097
- `assists/market`: slope=1.534  intercept=-0.087
- `points/blended`: slope=0.236  intercept=-0.032
- `points/recal`: slope=0.236  intercept=-0.032
- `points/market`: slope=2.648  intercept=-0.060
- `rebounds/blended`: slope=0.363  intercept=-0.071
- `rebounds/recal`: slope=0.363  intercept=-0.071
- `rebounds/market`: slope=0.984  intercept=-0.133
