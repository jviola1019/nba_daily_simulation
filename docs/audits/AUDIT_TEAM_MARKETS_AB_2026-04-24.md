# Team-Market Fixed-Row A/B Audit (2026-04-24)

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
- Evaluable resolved rows: 292
- Same exact row set for baseline and candidate.

## Candidate Definition
- Recompute team probabilities from historical `model_prob` with:
  - `TEAM_MODEL_MARKET_MAX_GAP` by market type: `h2h=0.080, spreads=0.120, totals=0.150, team_totals=0.150`
  - `SHRINKAGE_TEAM_MARKETS` by market type: `h2h=0.920, spreads=0.920, totals=0.880, team_totals=0.880`

## Overall Result
- ΔBrier (candidate-base): -0.000080
- ΔLogLoss (candidate-base): -0.000227
- Bootstrap 95% CI ΔBrier: [-0.000181, 0.000026]
- Bootstrap 95% CI ΔLogLoss: [-0.000457, 0.000021]
- CI gate pass (non-worsening with upper CI <= 0): NO

## By Market Type
| slice | n | brier_base | brier_cand | brier_market | logloss_base | logloss_cand | logloss_market | ece_base | ece_cand | ece_market | delta_brier_cand_minus_base | delta_logloss_cand_minus_base | delta_brier_cand_minus_market | delta_logloss_cand_minus_market |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| overall | 292 | 0.220829 | 0.220749 | 0.220388 | 0.62549 | 0.625262 | 0.624327 | 0.033932 | 0.033838 | 0.023343 | -0.00008 | -0.000227 | 0.000361 | 0.000936 |
| h2h | 98 | 0.163249 | 0.163011 | 0.162196 | 0.491883 | 0.491206 | 0.488947 | 0.103483 | 0.102997 | 0.077021 | -0.000239 | -0.000677 | 0.000815 | 0.002259 |
| spreads | 96 | 0.249394 | 0.249394 | 0.249057 | 0.691939 | 0.691939 | 0.691262 | 0.062161 | 0.062161 | 0.034054 | 0 | 0 | 0.000337 | 0.000677 |
| totals | 98 | 0.250427 | 0.250427 | 0.250495 | 0.694003 | 0.694003 | 0.694137 | 0.013222 | 0.013222 | 0.025891 | 0 | 0 | -0.000068 | -0.000134 |
