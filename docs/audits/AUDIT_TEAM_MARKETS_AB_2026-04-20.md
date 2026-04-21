# Team-Market Fixed-Row A/B Audit (2026-04-20)

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
- Evaluable resolved rows: 268
- Same exact row set for baseline and candidate.

## Candidate Definition
- Recompute team probabilities from historical `model_prob` with:
  - `TEAM_MODEL_MARKET_MAX_GAP` by market type: `h2h=0.080, spreads=0.120, totals=0.150, team_totals=0.150`
  - `SHRINKAGE_TEAM_MARKETS` by market type: `h2h=0.920, spreads=0.920, totals=0.880, team_totals=0.880`

## Overall Result
- ΔBrier (candidate-base): -0.000087
- ΔLogLoss (candidate-base): -0.000248
- Bootstrap 95% CI ΔBrier: [-0.000199, 0.000020]
- Bootstrap 95% CI ΔLogLoss: [-0.000501, 0.000018]
- CI gate pass (non-worsening with upper CI <= 0): NO

## By Market Type
| slice | n | brier_base | brier_cand | brier_market | logloss_base | logloss_cand | logloss_market | ece_base | ece_cand | ece_market | delta_brier_cand_minus_base | delta_logloss_cand_minus_base | delta_brier_cand_minus_market | delta_logloss_cand_minus_market |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| overall | 268 | 0.221241 | 0.221154 | 0.220648 | 0.626687 | 0.626439 | 0.625201 | 0.026929 | 0.026728 | 0.025334 | -0.000087 | -0.000248 | 0.000506 | 0.001239 |
| h2h | 90 | 0.163919 | 0.163659 | 0.162689 | 0.494347 | 0.49361 | 0.491002 | 0.102947 | 0.102123 | 0.073326 | -0.00026 | -0.000737 | 0.00097 | 0.002607 |
| spreads | 88 | 0.250125 | 0.250125 | 0.249603 | 0.693401 | 0.693401 | 0.692354 | 0.045919 | 0.045919 | 0.015064 | 0 | 0 | 0.000522 | 0.001047 |
| totals | 90 | 0.250323 | 0.250323 | 0.250295 | 0.693795 | 0.693795 | 0.693738 | 0.015638 | 0.015638 | 0.01684 | 0 | 0 | 0.000027 | 0.000057 |
