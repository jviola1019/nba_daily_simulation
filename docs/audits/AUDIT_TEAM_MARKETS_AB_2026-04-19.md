# Team-Market Fixed-Row A/B Audit (2026-04-19)

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-14.csv`
- Evaluable resolved rows: 244
- Same exact row set for baseline and candidate.

## Candidate Definition
- Recompute team probabilities from historical `model_prob` with:
  - `TEAM_MODEL_MARKET_MAX_GAP` by market type: `h2h=0.080, spreads=0.120, totals=0.150, team_totals=0.150`
  - `SHRINKAGE_TEAM_MARKETS` by market type: `h2h=0.920, spreads=0.920, totals=0.880, team_totals=0.880`

## Overall Result
- ΔBrier (candidate-base): -0.000096
- ΔLogLoss (candidate-base): -0.000272
- Bootstrap 95% CI ΔBrier: [-0.000218, 0.000023]
- Bootstrap 95% CI ΔLogLoss: [-0.000585, 0.000026]
- CI gate pass (non-worsening with upper CI <= 0): NO

## By Market Type
| slice | n | brier_base | brier_cand | brier_market | logloss_base | logloss_cand | logloss_market | ece_base | ece_cand | ece_market | delta_brier_cand_minus_base | delta_logloss_cand_minus_base | delta_brier_cand_minus_market | delta_logloss_cand_minus_market |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| overall | 244 | 0.216772 | 0.216676 | 0.216084 | 0.616753 | 0.616481 | 0.615031 | 0.030722 | 0.030418 | 0.036849 | -0.000096 | -0.000272 | 0.000593 | 0.00145 |
| h2h | 82 | 0.151024 | 0.150739 | 0.149561 | 0.465616 | 0.464807 | 0.461667 | 0.136203 | 0.135299 | 0.132832 | -0.000285 | -0.000809 | 0.001178 | 0.00314 |
| spreads | 80 | 0.250156 | 0.250156 | 0.249557 | 0.693463 | 0.693463 | 0.692263 | 0.026566 | 0.026566 | 0.017112 | 0 | 0 | 0.000599 | 0.0012 |
| totals | 82 | 0.24995 | 0.24995 | 0.24995 | 0.69305 | 0.69305 | 0.693047 | 0.018868 | 0.018868 | 0.006488 | 0 | 0 | 0 | 0.000002 |
