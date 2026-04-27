# EV Balance + Calibration Audit (2026-04-19)

Superseded by Sprint 16 edge-engine audit policy; retained as historical EV-balance evidence.

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-04-14.csv`
- Resolved prop rows: 5,069  |  Team market rows: 244

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          1340    48.3%    49.6%    46.8%    46.8%       233       511    2.19
| points           1942    48.0%    49.9%    50.3%    50.3%       783       436    0.56
| rebounds         1787    48.1%    49.6%    48.7%    48.7%       424       550    1.30

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=1340): brier=0.2519  logloss=0.7100  ece=0.0584  delta_brier=NA [NA, NA]
- `blended` (n=1340): brier=0.2459  logloss=0.6851  ece=0.0208  delta_brier=0.0023 [-0.0020, 0.0074]
- `recal` (n=1340): brier=0.2458  logloss=0.6850  ece=0.0197  delta_brier=0.0022 [-0.0021, 0.0070]
- `market` (n=1340): brier=0.2436  logloss=0.6802  ece=0.0313  delta_brier=NA [NA, NA]

### points
- `raw` (n=1942): brier=0.2722  logloss=0.8017  ece=0.0900  delta_brier=NA [NA, NA]
- `blended` (n=1942): brier=0.2596  logloss=0.7144  ece=0.0651  delta_brier=0.0105 [0.0066, 0.0145]
- `recal` (n=1942): brier=0.2581  logloss=0.7112  ece=0.0613  delta_brier=0.0091 [0.0054, 0.0129]
- `market` (n=1942): brier=0.2493  logloss=0.6918  ece=0.0192  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1787): brier=0.2607  logloss=0.7333  ece=0.0628  delta_brier=NA [NA, NA]
- `blended` (n=1787): brier=0.2493  logloss=0.6924  ece=0.0198  delta_brier=0.0007 [-0.0025, 0.0039]
- `recal` (n=1787): brier=0.2489  logloss=0.6913  ece=0.0188  delta_brier=0.0002 [-0.0028, 0.0032]
- `market` (n=1787): brier=0.2486  logloss=0.6903  ece=0.0167  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=82): model brier=0.1510 vs market=0.1496 | model ll=0.4656 vs market=0.4617
- `spreads` (n=80): model brier=0.2502 vs market=0.2496 | model ll=0.6935 vs market=0.6923
- `totals` (n=82): model brier=0.2500 vs market=0.2500 | model ll=0.6930 vs market=0.6930

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.737  intercept=0.028
- `assists/recal`: slope=0.747  intercept=0.031
- `assists/market`: slope=1.471  intercept=-0.047
- `points/blended`: slope=-0.130  intercept=-0.079
- `points/recal`: slope=-0.113  intercept=-0.080
- `points/market`: slope=1.421  intercept=-0.076
- `rebounds/blended`: slope=0.501  intercept=-0.049
- `rebounds/recal`: slope=0.556  intercept=-0.046
- `rebounds/market`: slope=0.783  intercept=-0.062

## Market Symmetry by Stat
Source: `output/audit_market_symmetry_latest.csv`
Tests whether market implied P(over) is centred at 0.50.
symmetry_gap < -0.02 = market prices overs as < 50-50 (validates model under-bias).
symmetry_gap ≈ 0     = market symmetric; model under-bias is a calibration concern.

- `assists` (n=1340): mean_mkt_prob_over=0.4961  symmetry_gap=-0.0039  -> market_symmetric
- `points` (n=1942): mean_mkt_prob_over=0.4992  symmetry_gap=-0.0008  -> market_symmetric
- `rebounds` (n=1787): mean_mkt_prob_over=0.4956  symmetry_gap=-0.0044  -> market_symmetric
