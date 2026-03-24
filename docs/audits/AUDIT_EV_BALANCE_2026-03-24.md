# EV Balance + Calibration Audit (2026-03-24)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-03-21.csv`
- Resolved prop rows: 3,074  |  Team market rows: 0

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists           825    48.2%    49.9%    45.7%    45.7%        65       351    5.40
| points           1166    48.3%    49.9%    50.0%    50.0%       415       207    0.50
| rebounds         1083    46.8%    49.6%    47.6%    47.6%       164       370    2.26

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=825): brier=0.2492  logloss=0.7093  ece=0.0641  delta_brier=NA [NA, NA]
- `blended` (n=825): brier=0.2430  logloss=0.6790  ece=0.0331  delta_brier=0.0003 [-0.0053, 0.0057]
- `recal` (n=825): brier=0.2430  logloss=0.6790  ece=0.0331  delta_brier=0.0003 [-0.0053, 0.0057]
- `market` (n=825): brier=0.2427  logloss=0.6784  ece=0.0381  delta_brier=NA [NA, NA]

### points
- `raw` (n=1166): brier=0.2661  logloss=0.7725  ece=0.0800  delta_brier=NA [NA, NA]
- `blended` (n=1166): brier=0.2538  logloss=0.7018  ece=0.0407  delta_brier=0.0055 [0.0010, 0.0095]
- `recal` (n=1166): brier=0.2538  logloss=0.7018  ece=0.0407  delta_brier=0.0055 [0.0010, 0.0095]
- `market` (n=1166): brier=0.2486  logloss=0.6903  ece=0.0205  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1083): brier=0.2569  logloss=0.7181  ece=0.0524  delta_brier=NA [NA, NA]
- `blended` (n=1083): brier=0.2456  logloss=0.6848  ece=0.0190  delta_brier=-0.0021 [-0.0057, 0.0013]
- `recal` (n=1083): brier=0.2456  logloss=0.6848  ece=0.0190  delta_brier=-0.0021 [-0.0057, 0.0013]
- `market` (n=1083): brier=0.2477  logloss=0.6886  ece=0.0299  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`


## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.987  intercept=0.104
- `assists/recal`: slope=0.987  intercept=0.104
- `assists/market`: slope=1.630  intercept=-0.063
- `points/blended`: slope=0.094  intercept=-0.068
- `points/recal`: slope=0.094  intercept=-0.068
- `points/market`: slope=2.544  intercept=-0.057
- `rebounds/blended`: slope=0.930  intercept=-0.037
- `rebounds/recal`: slope=0.930  intercept=-0.037
- `rebounds/market`: slope=0.946  intercept=-0.112
