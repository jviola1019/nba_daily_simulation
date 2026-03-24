# EV Balance + Calibration Audit (2026-03-23)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-03-21.csv`
- Resolved prop rows: 2,703  |  Team market rows: 0

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists           716    46.9%    49.8%    45.4%    45.4%        42       310    7.38
| points           1031    48.1%    49.9%    46.1%    46.1%       244       421    1.73
| rebounds          956    46.7%    49.6%    45.1%    45.1%        73       409    5.60

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=716): brier=0.2461  logloss=0.7050  ece=0.0549  delta_brier=NA [NA, NA]
- `blended` (n=716): brier=0.2406  logloss=0.6742  ece=0.0289  delta_brier=-0.0015 [-0.0072, 0.0045]
- `recal` (n=716): brier=0.2406  logloss=0.6742  ece=0.0289  delta_brier=-0.0015 [-0.0072, 0.0045]
- `market` (n=716): brier=0.2419  logloss=0.6768  ece=0.0393  delta_brier=NA [NA, NA]

### points
- `raw` (n=1031): brier=0.2661  logloss=0.7665  ece=0.0811  delta_brier=NA [NA, NA]
- `blended` (n=1031): brier=0.2544  logloss=0.7034  ece=0.0400  delta_brier=0.0055 [-0.0008, 0.0116]
- `recal` (n=1031): brier=0.2544  logloss=0.7034  ece=0.0400  delta_brier=0.0055 [-0.0008, 0.0116]
- `market` (n=1031): brier=0.2488  logloss=0.6907  ece=0.0199  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=956): brier=0.2564  logloss=0.7183  ece=0.0493  delta_brier=NA [NA, NA]
- `blended` (n=956): brier=0.2490  logloss=0.6923  ece=0.0219  delta_brier=0.0012 [-0.0047, 0.0069]
- `recal` (n=956): brier=0.2490  logloss=0.6923  ece=0.0219  delta_brier=0.0012 [-0.0047, 0.0069]
- `market` (n=956): brier=0.2475  logloss=0.6881  ece=0.0304  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`


## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=1.101  intercept=0.078
- `assists/recal`: slope=1.101  intercept=0.078
- `assists/market`: slope=1.767  intercept=-0.115
- `points/blended`: slope=0.232  intercept=-0.037
- `points/recal`: slope=0.232  intercept=-0.037
- `points/market`: slope=2.244  intercept=-0.064
- `rebounds/blended`: slope=0.463  intercept=-0.040
- `rebounds/recal`: slope=0.463  intercept=-0.040
- `rebounds/market`: slope=1.002  intercept=-0.119
