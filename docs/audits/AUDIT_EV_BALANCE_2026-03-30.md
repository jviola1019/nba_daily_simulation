# EV Balance + Calibration Audit (2026-03-30)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-03-29.csv`
- Resolved prop rows: 4,486  |  Team market rows: 155

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          1192    48.5%    49.7%    46.4%    46.4%       168       477    2.84
| points           1718    48.1%    49.9%    50.2%    50.2%       672       362    0.54
| rebounds         1576    47.6%    49.6%    48.5%    48.5%       334       497    1.49

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=1192): brier=0.2530  logloss=0.7139  ece=0.0596  delta_brier=NA [NA, NA]
- `blended` (n=1192): brier=0.2465  logloss=0.6866  ece=0.0265  delta_brier=0.0022 [-0.0023, 0.0068]
- `recal` (n=1192): brier=0.2465  logloss=0.6866  ece=0.0265  delta_brier=0.0022 [-0.0023, 0.0068]
- `market` (n=1192): brier=0.2443  logloss=0.6818  ece=0.0273  delta_brier=NA [NA, NA]

### points
- `raw` (n=1718): brier=0.2707  logloss=0.8030  ece=0.0883  delta_brier=NA [NA, NA]
- `blended` (n=1718): brier=0.2581  logloss=0.7113  ece=0.0564  delta_brier=0.0091 [0.0049, 0.0131]
- `recal` (n=1718): brier=0.2581  logloss=0.7113  ece=0.0564  delta_brier=0.0091 [0.0049, 0.0131]
- `market` (n=1718): brier=0.2492  logloss=0.6916  ece=0.0177  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1576): brier=0.2587  logloss=0.7289  ece=0.0575  delta_brier=NA [NA, NA]
- `blended` (n=1576): brier=0.2476  logloss=0.6889  ece=0.0196  delta_brier=-0.0009 [-0.0043, 0.0023]
- `recal` (n=1576): brier=0.2476  logloss=0.6889  ece=0.0196  delta_brier=-0.0009 [-0.0043, 0.0023]
- `market` (n=1576): brier=0.2484  logloss=0.6900  ece=0.0218  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=52): model brier=0.1342 vs market=0.1330 | model ll=0.4251 vs market=0.4216
- `spreads` (n=51): model brier=0.2480 vs market=0.2490 | model ll=0.6892 vs market=0.6911
- `totals` (n=52): model brier=0.2494 vs market=0.2504 | model ll=0.6919 vs market=0.6939

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.711  intercept=0.047
- `assists/recal`: slope=0.711  intercept=0.047
- `assists/market`: slope=1.363  intercept=-0.047
- `points/blended`: slope=-0.095  intercept=-0.074
- `points/recal`: slope=-0.095  intercept=-0.074
- `points/market`: slope=1.576  intercept=-0.069
- `rebounds/blended`: slope=0.664  intercept=-0.055
- `rebounds/recal`: slope=0.664  intercept=-0.055
- `rebounds/market`: slope=0.802  intercept=-0.083
