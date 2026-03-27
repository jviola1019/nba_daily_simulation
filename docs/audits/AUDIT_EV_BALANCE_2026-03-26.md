# EV Balance + Calibration Audit (2026-03-26)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-03-24.csv`
- Resolved prop rows: 3,666  |  Team market rows: 6

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists           988    48.1%    49.8%    46.0%    46.0%       107       398    3.72
| points           1392    47.6%    49.9%    50.3%    50.3%       541       236    0.44
| rebounds         1286    46.8%    49.5%    48.0%    48.0%       233       414    1.78

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=988): brier=0.2502  logloss=0.7093  ece=0.0582  delta_brier=NA [NA, NA]
- `blended` (n=988): brier=0.2444  logloss=0.6819  ece=0.0247  delta_brier=0.0004 [-0.0048, 0.0048]
- `recal` (n=988): brier=0.2444  logloss=0.6819  ece=0.0247  delta_brier=0.0004 [-0.0048, 0.0048]
- `market` (n=988): brier=0.2439  logloss=0.6808  ece=0.0270  delta_brier=NA [NA, NA]

### points
- `raw` (n=1392): brier=0.2642  logloss=0.7633  ece=0.0739  delta_brier=NA [NA, NA]
- `blended` (n=1392): brier=0.2540  logloss=0.7021  ece=0.0481  delta_brier=0.0053 [0.0015, 0.0090]
- `recal` (n=1392): brier=0.2540  logloss=0.7021  ece=0.0481  delta_brier=0.0053 [0.0015, 0.0090]
- `market` (n=1392): brier=0.2489  logloss=0.6910  ece=0.0226  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1286): brier=0.2576  logloss=0.7230  ece=0.0499  delta_brier=NA [NA, NA]
- `blended` (n=1286): brier=0.2467  logloss=0.6870  ece=0.0228  delta_brier=-0.0018 [-0.0048, 0.0014]
- `recal` (n=1286): brier=0.2467  logloss=0.6870  ece=0.0228  delta_brier=-0.0018 [-0.0048, 0.0014]
- `market` (n=1286): brier=0.2485  logloss=0.6902  ece=0.0294  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=2): model brier=0.1160 vs market=0.1096 | model ll=0.4164 vs market=0.4020
- `spreads` (n=2): model brier=0.2300 vs market=0.2393 | model ll=0.6531 vs market=0.6717
- `totals` (n=2): model brier=0.2220 vs market=0.2393 | model ll=0.6371 vs market=0.6717

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.855  intercept=0.063
- `assists/recal`: slope=0.855  intercept=0.063
- `assists/market`: slope=1.430  intercept=-0.065
- `points/blended`: slope=0.084  intercept=-0.096
- `points/recal`: slope=0.084  intercept=-0.096
- `points/market`: slope=1.926  intercept=-0.087
- `rebounds/blended`: slope=0.772  intercept=-0.065
- `rebounds/recal`: slope=0.772  intercept=-0.065
- `rebounds/market`: slope=0.764  intercept=-0.113
