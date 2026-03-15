# EV Balance + Calibration Audit (2026-02-28)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-02-27.csv`
- Resolved prop rows: 9,284  |  Team market rows: 102

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          2424    48.8%    49.6%    49.0%    49.1%       316       472    1.49
| points           3520    47.4%    49.9%    48.4%    48.7%       576      1193    2.07
| rebounds         3340    47.4%    49.6%    49.0%    49.0%       499       719    1.44

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=2424): brier=0.2627  logloss=0.7263  ece=0.0958  delta_brier=NA [NA, NA]
- `blended` (n=2424): brier=0.2479  logloss=0.6890  ece=0.0221  delta_brier=0.0004 [-0.0013, 0.0021]
- `recal` (n=2424): brier=0.2478  logloss=0.6887  ece=0.0198  delta_brier=0.0002 [-0.0011, 0.0016]
- `market` (n=2424): brier=0.2475  logloss=0.6881  ece=0.0099  delta_brier=NA [NA, NA]

### points
- `raw` (n=3520): brier=0.2726  logloss=0.7597  ece=0.1314  delta_brier=NA [NA, NA]
- `blended` (n=3520): brier=0.2495  logloss=0.6922  ece=0.0301  delta_brier=0.0002 [-0.0014, 0.0021]
- `recal` (n=3520): brier=0.2492  logloss=0.6917  ece=0.0198  delta_brier=-0.0001 [-0.0014, 0.0014]
- `market` (n=3520): brier=0.2493  logloss=0.6918  ece=0.0253  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=3340): brier=0.2650  logloss=0.7346  ece=0.0992  delta_brier=NA [NA, NA]
- `blended` (n=3340): brier=0.2479  logloss=0.6891  ece=0.0171  delta_brier=0.0005 [-0.0011, 0.0021]
- `recal` (n=3340): brier=0.2475  logloss=0.6881  ece=0.0176  delta_brier=-0.0000 [-0.0013, 0.0013]
- `market` (n=3340): brier=0.2474  logloss=0.6880  ece=0.0226  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=34): model brier=0.1916 vs market=0.1628 | model ll=0.5664 vs market=0.4960
- `spreads` (n=34): model brier=0.2601 vs market=0.2491 | model ll=0.7139 vs market=0.6914
- `totals` (n=34): model brier=0.2404 vs market=0.2501 | model ll=0.6736 vs market=0.6934

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.688  intercept=-0.019
- `assists/recal`: slope=0.743  intercept=-0.021
- `assists/market`: slope=0.869  intercept=-0.034
- `points/blended`: slope=0.484  intercept=-0.073
- `points/recal`: slope=0.557  intercept=-0.075
- `points/market`: slope=1.419  intercept=-0.101
- `rebounds/blended`: slope=0.678  intercept=-0.076
- `rebounds/recal`: slope=0.795  intercept=-0.074
- `rebounds/market`: slope=1.035  intercept=-0.088
