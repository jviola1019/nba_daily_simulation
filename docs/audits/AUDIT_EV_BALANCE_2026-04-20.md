# EV Balance + Calibration Audit (2026-04-20)

Superseded by Sprint 16 edge-engine audit policy; retained as historical EV-balance evidence.

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
- Resolved prop rows: 4,079  |  Team market rows: 268

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          1086    48.9%    49.6%    47.0%    47.0%       208       424    2.04
| points           1562    47.9%    50.0%    50.1%    50.2%       601       384    0.64
| rebounds         1431    48.6%    49.6%    49.1%    49.1%       370       417    1.13

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=1086): brier=0.2590  logloss=0.7396  ece=0.0611  delta_brier=NA [NA, NA]
- `blended` (n=1086): brier=0.2516  logloss=0.6975  ece=0.0267  delta_brier=0.0064 [0.0015, 0.0111]
- `recal` (n=1086): brier=0.2510  logloss=0.6961  ece=0.0243  delta_brier=0.0057 [0.0012, 0.0103]
- `market` (n=1086): brier=0.2452  logloss=0.6836  ece=0.0134  delta_brier=NA [NA, NA]

### points
- `raw` (n=1562): brier=0.2734  logloss=0.8050  ece=0.0986  delta_brier=NA [NA, NA]
- `blended` (n=1562): brier=0.2616  logloss=0.7187  ece=0.0779  delta_brier=0.0119 [0.0072, 0.0165]
- `recal` (n=1562): brier=0.2594  logloss=0.7137  ece=0.0720  delta_brier=0.0096 [0.0054, 0.0137]
- `market` (n=1562): brier=0.2496  logloss=0.6924  ece=0.0206  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=1431): brier=0.2634  logloss=0.7393  ece=0.0638  delta_brier=NA [NA, NA]
- `blended` (n=1431): brier=0.2512  logloss=0.6961  ece=0.0232  delta_brier=0.0020 [-0.0018, 0.0057]
- `recal` (n=1431): brier=0.2506  logloss=0.6947  ece=0.0220  delta_brier=0.0014 [-0.0022, 0.0048]
- `market` (n=1431): brier=0.2491  logloss=0.6914  ece=0.0191  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=90): model brier=0.1639 vs market=0.1627 | model ll=0.4943 vs market=0.4910
- `spreads` (n=88): model brier=0.2501 vs market=0.2496 | model ll=0.6934 vs market=0.6924
- `totals` (n=90): model brier=0.2503 vs market=0.2503 | model ll=0.6938 vs market=0.6937

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.375  intercept=0.003
- `assists/recal`: slope=0.415  intercept=0.008
- `assists/market`: slope=1.212  intercept=-0.028
- `points/blended`: slope=-0.208  intercept=-0.084
- `points/recal`: slope=-0.195  intercept=-0.084
- `points/market`: slope=0.975  intercept=-0.083
- `rebounds/blended`: slope=0.348  intercept=-0.045
- `rebounds/recal`: slope=0.403  intercept=-0.043
- `rebounds/market`: slope=0.675  intercept=-0.046

## Market Symmetry by Stat
Source: `output/audit_market_symmetry_latest.csv`
Tests whether market implied P(over) is centred at 0.50.
symmetry_gap < -0.02 = market prices overs as < 50-50 (validates model under-bias).
symmetry_gap ≈ 0     = market symmetric; model under-bias is a calibration concern.

- `assists` (n=1086): mean_mkt_prob_over=0.4964  symmetry_gap=-0.0036  -> market_symmetric
- `points` (n=1562): mean_mkt_prob_over=0.4995  symmetry_gap=-0.0005  -> market_symmetric
- `rebounds` (n=1431): mean_mkt_prob_over=0.4957  symmetry_gap=-0.0043  -> market_symmetric
