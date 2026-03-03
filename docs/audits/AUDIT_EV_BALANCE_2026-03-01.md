# EV Balance + Calibration Audit (2026-03-01)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-03-01.csv`
- Resolved prop rows: 9,348  |  Team market rows: 108

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          2445    48.8%    49.6%    48.9%    49.0%       317       487    1.54
| points           3546    47.3%    49.9%    48.4%    48.7%       578      1213    2.10
| rebounds         3357    47.4%    49.6%    48.9%    49.0%       501       728    1.45

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=2445): brier=0.2629  logloss=0.7311  ece=0.0959  delta_brier=NA [NA, NA]
- `blended` (n=2445): brier=0.2478  logloss=0.6887  ece=0.0216  delta_brier=0.0004 [-0.0013, 0.0021]
- `recal` (n=2445): brier=0.2477  logloss=0.6884  ece=0.0200  delta_brier=0.0002 [-0.0012, 0.0016]
- `market` (n=2445): brier=0.2474  logloss=0.6879  ece=0.0102  delta_brier=NA [NA, NA]

### points
- `raw` (n=3546): brier=0.2720  logloss=0.7581  ece=0.1317  delta_brier=NA [NA, NA]
- `blended` (n=3546): brier=0.2492  logloss=0.6915  ece=0.0297  delta_brier=-0.0001 [-0.0018, 0.0017]
- `recal` (n=3546): brier=0.2489  logloss=0.6909  ece=0.0193  delta_brier=-0.0004 [-0.0018, 0.0011]
- `market` (n=3546): brier=0.2493  logloss=0.6918  ece=0.0265  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=3357): brier=0.2652  logloss=0.7363  ece=0.1001  delta_brier=NA [NA, NA]
- `blended` (n=3357): brier=0.2479  logloss=0.6890  ece=0.0164  delta_brier=0.0004 [-0.0011, 0.0022]
- `recal` (n=3357): brier=0.2474  logloss=0.6880  ece=0.0170  delta_brier=-0.0001 [-0.0013, 0.0013]
- `market` (n=3357): brier=0.2474  logloss=0.6880  ece=0.0223  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=36): model brier=0.1810 vs market=0.1538 | model ll=0.5366 vs market=0.4698
- `spreads` (n=36): model brier=0.2603 vs market=0.2503 | model ll=0.7143 vs market=0.6938
- `totals` (n=36): model brier=0.2410 vs market=0.2496 | model ll=0.6749 vs market=0.6922

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.697  intercept=-0.019
- `assists/recal`: slope=0.751  intercept=-0.021
- `assists/market`: slope=0.881  intercept=-0.036
- `points/blended`: slope=0.530  intercept=-0.074
- `points/recal`: slope=0.623  intercept=-0.075
- `points/market`: slope=1.412  intercept=-0.105
- `rebounds/blended`: slope=0.681  intercept=-0.074
- `rebounds/recal`: slope=0.797  intercept=-0.071
- `rebounds/market`: slope=1.033  intercept=-0.088
