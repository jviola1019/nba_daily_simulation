# EV Balance + Calibration Audit (2026-04-27)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-04-27.csv`
- Resolved prop rows: 4,967  |  Team market rows: 310

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          1347    48.0%    49.7%    47.2%    47.4%       274       504    1.84
| points           1884    47.7%    50.0%    50.1%    50.3%       747       489    0.66
| rebounds         1736    49.2%    49.6%    49.0%    49.0%       430       540    1.26

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=1347): brier=0.2572  logloss=0.7556  ece=0.0488  delta_brier=NA [NA, NA]
- `blended` (n=1347): brier=0.2507  logloss=0.6956  ece=0.0247  delta_brier=0.0060 [0.0021, 0.0102]
- `recal` (n=1347): brier=0.2496  logloss=0.6931  ece=0.0249  delta_brier=0.0048 [0.0014, 0.0086]
- `market` (n=1347): brier=0.2447  logloss=0.6825  ece=0.0181  delta_brier=NA [NA, NA]

### points
- `raw` (n=1884): brier=0.2768  logloss=0.8723  ece=0.1098  delta_brier=NA [NA, NA]
- `blended` (n=1884): brier=0.2643  logloss=0.7257  ece=0.0839  delta_brier=0.0142 [0.0092, 0.0191]
- `recal` (n=1884): brier=0.2591  logloss=0.7129  ece=0.0707  delta_brier=0.0091 [0.0052, 0.0128]
- `market` (n=1884): brier=0.2498  logloss=0.6928  ece=0.0229  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1736): brier=0.2628  logloss=0.7363  ece=0.0659  delta_brier=NA [NA, NA]
- `blended` (n=1736): brier=0.2520  logloss=0.6977  ece=0.0269  delta_brier=0.0026 [-0.0009, 0.0059]
- `recal` (n=1736): brier=0.2511  logloss=0.6957  ece=0.0255  delta_brier=0.0017 [-0.0014, 0.0049]
- `market` (n=1736): brier=0.2493  logloss=0.6917  ece=0.0196  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=104): model brier=0.1693 vs market=0.1684 | model ll=0.5062 vs market=0.5036
- `spreads` (n=102): model brier=0.2495 vs market=0.2491 | model ll=0.6921 vs market=0.6914
- `totals` (n=104): model brier=0.2501 vs market=0.2505 | model ll=0.6933 vs market=0.6941

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.398  intercept=-0.031
- `assists/recal`: slope=0.472  intercept=-0.029
- `assists/market`: slope=1.230  intercept=-0.064
- `points/blended`: slope=-0.170  intercept=-0.094
- `points/recal`: slope=-0.212  intercept=-0.092
- `points/market`: slope=0.717  intercept=-0.092
- `rebounds/blended`: slope=0.282  intercept=-0.020
- `rebounds/recal`: slope=0.354  intercept=-0.017
- `rebounds/market`: slope=0.649  intercept=-0.022

## Market Symmetry by Stat
Source: `output/audit_market_symmetry_latest.csv`
Tests whether market implied P(over) is centred at 0.50.
symmetry_gap < -0.02 = market prices overs as < 50-50 (validates model under-bias).
symmetry_gap ≈ 0     = market symmetric; model under-bias is a calibration concern.

- `assists` (n=1347): mean_mkt_prob_over=0.4967  symmetry_gap=-0.0033  -> market_symmetric
- `points` (n=1884): mean_mkt_prob_over=0.4996  symmetry_gap=-0.0004  -> market_symmetric
- `rebounds` (n=1736): mean_mkt_prob_over=0.4959  symmetry_gap=-0.0041  -> market_symmetric
