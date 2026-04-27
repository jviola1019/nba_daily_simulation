# EV Balance + Calibration Audit (2026-04-24)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
- Resolved prop rows: 4,363  |  Team market rows: 292

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          1174    49.1%    49.6%    46.9%    47.1%       219       460    2.10
| points           1662    47.7%    50.0%    50.1%    50.2%       638       419    0.66
| rebounds         1527    48.2%    49.5%    49.0%    49.0%       380       451    1.19

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=1174): brier=0.2588  logloss=0.7466  ece=0.0635  delta_brier=NA [NA, NA]
- `blended` (n=1174): brier=0.2514  logloss=0.6971  ece=0.0283  delta_brier=0.0063 [0.0018, 0.0110]
- `recal` (n=1174): brier=0.2507  logloss=0.6954  ece=0.0249  delta_brier=0.0055 [0.0014, 0.0099]
- `market` (n=1174): brier=0.2451  logloss=0.6833  ece=0.0163  delta_brier=NA [NA, NA]

### points
- `raw` (n=1662): brier=0.2735  logloss=0.8151  ece=0.0995  delta_brier=NA [NA, NA]
- `blended` (n=1662): brier=0.2619  logloss=0.7194  ece=0.0772  delta_brier=0.0121 [0.0073, 0.0165]
- `recal` (n=1662): brier=0.2591  logloss=0.7130  ece=0.0692  delta_brier=0.0092 [0.0052, 0.0131]
- `market` (n=1662): brier=0.2497  logloss=0.6926  ece=0.0225  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1527): brier=0.2630  logloss=0.7373  ece=0.0632  delta_brier=NA [NA, NA]
- `blended` (n=1527): brier=0.2515  logloss=0.6968  ece=0.0253  delta_brier=0.0019 [-0.0016, 0.0055]
- `recal` (n=1527): brier=0.2510  logloss=0.6956  ece=0.0247  delta_brier=0.0013 [-0.0018, 0.0048]
- `market` (n=1527): brier=0.2496  logloss=0.6924  ece=0.0246  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=98): model brier=0.1632 vs market=0.1622 | model ll=0.4919 vs market=0.4889
- `spreads` (n=96): model brier=0.2494 vs market=0.2491 | model ll=0.6919 vs market=0.6913
- `totals` (n=98): model brier=0.2504 vs market=0.2505 | model ll=0.6940 vs market=0.6941

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.396  intercept=0.014
- `assists/recal`: slope=0.442  intercept=0.017
- `assists/market`: slope=1.198  intercept=-0.020
- `points/blended`: slope=-0.167  intercept=-0.092
- `points/recal`: slope=-0.188  intercept=-0.091
- `points/market`: slope=0.880  intercept=-0.090
- `rebounds/blended`: slope=0.304  intercept=-0.060
- `rebounds/recal`: slope=0.348  intercept=-0.058
- `rebounds/market`: slope=0.556  intercept=-0.062

## Market Symmetry by Stat
Source: `output/audit_market_symmetry_latest.csv`
Tests whether market implied P(over) is centred at 0.50.
symmetry_gap < -0.02 = market prices overs as < 50-50 (validates model under-bias).
symmetry_gap ≈ 0     = market symmetric; model under-bias is a calibration concern.

- `assists` (n=1174): mean_mkt_prob_over=0.4963  symmetry_gap=-0.0037  -> market_symmetric
- `points` (n=1662): mean_mkt_prob_over=0.4996  symmetry_gap=-0.0004  -> market_symmetric
- `rebounds` (n=1527): mean_mkt_prob_over=0.4955  symmetry_gap=-0.0045  -> market_symmetric
