# Team-Market Fixed-Row A/B Audit (2026-03-01)

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-02-28.csv`
- Evaluable resolved rows: 102
- Same exact row set for baseline and candidate.

## Candidate Definition
- Recompute team probabilities from historical `model_prob` with:
  - `TEAM_MODEL_MARKET_MAX_GAP` by market type: `h2h=0.120, spreads=0.120, totals=0.150, team_totals=0.150`
  - `SHRINKAGE_TEAM_MARKETS` by market type: `h2h=0.950, spreads=0.950, totals=0.920, team_totals=0.920`

## Overall Result
- ΔBrier (candidate-base): -0.010600
- ΔLogLoss (candidate-base): -0.025292
- Bootstrap 95% CI ΔBrier: [-0.023931, 0.001994]
- Bootstrap 95% CI ΔLogLoss: [-0.052668, 0.002595]
- CI gate pass (non-worsening with upper CI <= 0): NO

## By Market Type
| slice | n | brier_base | brier_cand | brier_market | logloss_base | logloss_cand | logloss_market | ece_base | ece_cand | ece_market | delta_brier_cand_minus_base | delta_logloss_cand_minus_base | delta_brier_cand_minus_market | delta_logloss_cand_minus_market |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| overall | 102 | 0.230713 | 0.220113 | 0.220677 | 0.651271 | 0.625979 | 0.626916 | 0.103985 | 0.105296 | 0.071386 | -0.0106 | -0.025292 | -0.000564 | -0.000937 |
| h2h | 34 | 0.191642 | 0.163171 | 0.162802 | 0.566391 | 0.49731 | 0.495996 | 0.202991 | 0.158781 | 0.168941 | -0.028471 | -0.069081 | 0.00037 | 0.001314 |
| spreads | 34 | 0.260089 | 0.248527 | 0.249115 | 0.71385 | 0.6902 | 0.691377 | 0.180505 | 0.07978 | 0.007696 | -0.011562 | -0.02365 | -0.000588 | -0.001177 |
| totals | 34 | 0.240407 | 0.24864 | 0.250113 | 0.673573 | 0.690427 | 0.693375 | 0.032233 | 0.077326 | 0.052914 | 0.008234 | 0.016855 | -0.001473 | -0.002947 |
