# EV Balance + Calibration Audit (2026-04-26)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-04-25.csv`
- Resolved prop rows: 4,855  |  Team market rows: 310

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          1316    48.0%    49.6%    47.1%    47.4%       263       494    1.88
| points           1842    47.7%    50.0%    50.2%    50.3%       731       474    0.65
| rebounds         1697    49.0%    49.6%    49.0%    49.0%       426       521    1.22

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=1316): brier=0.2573  logloss=0.7570  ece=0.0492  delta_brier=NA [NA, NA]
- `blended` (n=1316): brier=0.2508  logloss=0.6959  ece=0.0250  delta_brier=0.0059 [0.0018, 0.0102]
- `recal` (n=1316): brier=0.2497  logloss=0.6933  ece=0.0251  delta_brier=0.0046 [0.0010, 0.0084]
- `market` (n=1316): brier=0.2450  logloss=0.6831  ece=0.0163  delta_brier=NA [NA, NA]

### points
- `raw` (n=1842): brier=0.2760  logloss=0.8608  ece=0.1078  delta_brier=NA [NA, NA]
- `blended` (n=1842): brier=0.2636  logloss=0.7241  ece=0.0820  delta_brier=0.0137 [0.0086, 0.0186]
- `recal` (n=1842): brier=0.2589  logloss=0.7124  ece=0.0694  delta_brier=0.0090 [0.0050, 0.0130]
- `market` (n=1842): brier=0.2497  logloss=0.6926  ece=0.0225  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1697): brier=0.2632  logloss=0.7376  ece=0.0658  delta_brier=NA [NA, NA]
- `blended` (n=1697): brier=0.2522  logloss=0.6982  ece=0.0286  delta_brier=0.0025 [-0.0011, 0.0061]
- `recal` (n=1697): brier=0.2514  logloss=0.6963  ece=0.0279  delta_brier=0.0017 [-0.0015, 0.0048]
- `market` (n=1697): brier=0.2496  logloss=0.6923  ece=0.0217  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=104): model brier=0.1693 vs market=0.1684 | model ll=0.5062 vs market=0.5036
- `spreads` (n=102): model brier=0.2495 vs market=0.2491 | model ll=0.6921 vs market=0.6914
- `totals` (n=104): model brier=0.2501 vs market=0.2505 | model ll=0.6933 vs market=0.6941

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.393  intercept=-0.031
- `assists/recal`: slope=0.466  intercept=-0.028
- `assists/market`: slope=1.192  intercept=-0.064
- `points/blended`: slope=-0.150  intercept=-0.091
- `points/recal`: slope=-0.190  intercept=-0.090
- `points/market`: slope=0.848  intercept=-0.090
- `rebounds/blended`: slope=0.258  intercept=-0.028
- `rebounds/recal`: slope=0.326  intercept=-0.025
- `rebounds/market`: slope=0.578  intercept=-0.029

## Market Symmetry by Stat
Source: `output/audit_market_symmetry_latest.csv`
Tests whether market implied P(over) is centred at 0.50.
symmetry_gap < -0.02 = market prices overs as < 50-50 (validates model under-bias).
symmetry_gap ≈ 0     = market symmetric; model under-bias is a calibration concern.

- `assists` (n=1316): mean_mkt_prob_over=0.4965  symmetry_gap=-0.0035  -> market_symmetric
- `points` (n=1842): mean_mkt_prob_over=0.4997  symmetry_gap=-0.0003  -> market_symmetric
- `rebounds` (n=1697): mean_mkt_prob_over=0.4956  symmetry_gap=-0.0044  -> market_symmetric
