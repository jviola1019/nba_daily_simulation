# Team-Market Fixed-Row A/B Audit (2026-04-26)

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-25.csv`
- Evaluable resolved rows: 310
- Same exact row set for baseline and candidate.

## Candidate Definition
- Recompute team probabilities from historical `model_prob` with:
  - `TEAM_MODEL_MARKET_MAX_GAP` by market type: `h2h=0.080, spreads=0.120, totals=0.150, team_totals=0.150`
  - `SHRINKAGE_TEAM_MARKETS` by market type: `h2h=0.920, spreads=0.920, totals=0.880, team_totals=0.880`

## Overall Result
- ΔBrier (candidate-base): -0.000075
- ΔLogLoss (candidate-base): -0.000214
- Bootstrap 95% CI ΔBrier: [-0.000169, 0.000021]
- Bootstrap 95% CI ΔLogLoss: [-0.000450, 0.000016]
- CI gate pass (non-worsening with upper CI <= 0): NO

## By Market Type
| slice | n | brier_base | brier_cand | brier_market | logloss_base | logloss_cand | logloss_market | ece_base | ece_cand | ece_market | delta_brier_cand_minus_base | delta_logloss_cand_minus_base | delta_brier_cand_minus_market | delta_logloss_cand_minus_market |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| overall | 310 | 0.222779 | 0.222704 | 0.222496 | 0.630111 | 0.629897 | 0.62928 | 0.037349 | 0.03726 | 0.022219 | -0.000075 | -0.000214 | 0.000207 | 0.000617 |
| h2h | 104 | 0.16932 | 0.169095 | 0.168421 | 0.506163 | 0.505525 | 0.503578 | 0.097835 | 0.097377 | 0.072934 | -0.000225 | -0.000638 | 0.000674 | 0.001947 |
| spreads | 102 | 0.249461 | 0.249461 | 0.249113 | 0.692073 | 0.692073 | 0.691375 | 0.048296 | 0.048296 | 0.031881 | 0 | 0 | 0.000348 | 0.000698 |
| totals | 104 | 0.250069 | 0.250069 | 0.250467 | 0.693288 | 0.693288 | 0.694081 | 0.021203 | 0.021203 | 0.024563 | 0 | 0 | -0.000397 | -0.000793 |
