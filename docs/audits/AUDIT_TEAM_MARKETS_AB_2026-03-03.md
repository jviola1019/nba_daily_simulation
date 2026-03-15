# Team-Market Fixed-Row A/B Audit (2026-03-03)

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-03-02.csv`
- Evaluable resolved rows: 114
- Same exact row set for baseline and candidate.

## Candidate Definition
- Recompute team probabilities from historical `model_prob` with:
  - `TEAM_MODEL_MARKET_MAX_GAP` by market type: `h2h=0.120, spreads=0.120, totals=0.150, team_totals=0.150`
  - `SHRINKAGE_TEAM_MARKETS` by market type: `h2h=0.950, spreads=0.950, totals=0.920, team_totals=0.920`

## Overall Result
- ΔBrier (candidate-base): -0.009484
- ΔLogLoss (candidate-base): -0.022630
- Bootstrap 95% CI ΔBrier: [-0.021772, 0.001678]
- Bootstrap 95% CI ΔLogLoss: [-0.046418, 0.003225]
- CI gate pass (non-worsening with upper CI <= 0): NO

## By Market Type
| slice | n | brier_base | brier_cand | brier_market | logloss_base | logloss_cand | logloss_market | ece_base | ece_cand | ece_market | delta_brier_cand_minus_base | delta_logloss_cand_minus_base | delta_brier_cand_minus_market | delta_logloss_cand_minus_market |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| overall | 114 | 0.231785 | 0.222301 | 0.222462 | 0.651759 | 0.629129 | 0.629047 | 0.087386 | 0.087673 | 0.074854 | -0.009484 | -0.02263 | -0.000161 | 0.000082 |
| h2h | 38 | 0.187837 | 0.162363 | 0.162028 | 0.552081 | 0.490271 | 0.488805 | 0.196132 | 0.156576 | 0.16557 | -0.025474 | -0.061809 | 0.000334 | 0.001466 |
| spreads | 38 | 0.262278 | 0.251933 | 0.252608 | 0.718627 | 0.697466 | 0.698772 | 0.143351 | 0.053228 | 0.043293 | -0.010345 | -0.021161 | -0.000675 | -0.001306 |
| totals | 38 | 0.245241 | 0.252608 | 0.25275 | 0.684569 | 0.69965 | 0.699564 | 0.027211 | 0.055873 | 0.086285 | 0.007367 | 0.015081 | -0.000141 | 0.000086 |
