# EV Side-Skew Audit (Points/Assists/Rebounds + Team Totals)

## Scope
- Date: 2026-02-28
- Data: real resolved walk-forward archive only (`backtest/results/walk_forward_2026-01-04_2026-02-26.csv`)
- No synthetic lines, no fabricated outcomes, no threshold relaxation.

## Validation Commands Run
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
- `Rscript run_day.R 2026-02-28`
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=player_props`
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=team_markets`
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=overall`

## Over/Under EV Differences (Resolved Rows)
Source artifact: `output/audit_props_side_split_latest.csv`

- `points`:
  - `pos_ev_over_n=575`, `pos_ev_under_n=1190` (under-heavy)
  - `chosen_over_n=1353`, `chosen_under_n=2151`
  - `mean_model_minus_market=-0.0122`
- `rebounds`:
  - `pos_ev_over_n=497`, `pos_ev_under_n=715` (under-heavy)
  - `chosen_over_n=1455`, `chosen_under_n=1869`
  - `mean_model_minus_market=-0.0057`
- `assists`:
  - `pos_ev_over_n=315`, `pos_ev_under_n=469` (under-heavy, smaller gap)
  - `chosen_over_n=1074`, `chosen_under_n=1333`
  - `mean_model_minus_market=-0.0049`

## Team Totals EV Differences
Source artifact: `output/audit_team_totals_side_split_latest.csv`

- `over`: `n=16`, `pos_ev_n=3`, `mean_ev=-0.0466`, `total_stake_units=2.30`
- `under`: `n=16`, `pos_ev_n=3`, `mean_ev=-0.0442`, `total_stake_units=2.28`

Conclusion: team totals are not side-skewed in this resolved window; over/under counts and stake are symmetric.

## Deep Diagnosis (Where Skew Occurs)
### 1) Props skew is primarily model-vs-market delta, not fabricated outcomes
Source artifact: `output/audit_props_stage_metrics_latest.csv`

- `points`: `actual_over_rate=0.4746`, `mean_p_recal=0.4872`, `mean_p_market=0.4995`
- `rebounds`: `actual_over_rate=0.4732`, `mean_p_recal=0.4902`, `mean_p_market=0.4959`
- `assists`: `actual_over_rate=0.4873`, `mean_p_recal=0.4908`, `mean_p_market=0.4957`

Interpretation:
- Market probabilities are consistently higher than model published probabilities.
- This creates more +EV under opportunities even when model is near outcome rates.

### 2) Team-market raw extremeness is pre-cap diagnostic, not final published behavior
Source artifact: `output/audit_team_market_type_metrics_latest.csv`

- `raw_extreme_01=0.1875` for `h2h/spreads/totals` rows.
- Published/team-evaluated probabilities are cap+blend outputs; totals logloss/brier are better than market in this sample (`logloss_blend=0.6713` vs `logloss_market=0.6908`).

### 3) Model comparison vs market (resolved window)
Source artifacts:
- `output/eval_latest/player_props/metrics_summary.csv`
- `output/eval_latest/team_markets/metrics_summary.csv`

Player props (`n=1253`):
- market: `brier=0.2470`, `logloss=0.6871`, `ece=0.0434`
- model: `brier=0.2445`, `logloss=0.6820`, `ece=0.0253`
- blended: `brier=0.2442`, `logloss=0.6814`, `ece=0.0209`

Team markets (`n=96`):
- market: `brier=0.2184`, `logloss=0.6219`, `ece=0.0875`
- model/blended: `brier=0.2298`, `logloss=0.6493`, `ece=0.1219`

Interpretation:
- Props: model/blended outperform market on this window.
- Team markets: market baseline outperforms model/blended on this window; sample remains small and fallback-heavy.

## Fix Applied
### Problem
- Existing per-stat side-bias guard was based on holdout `delta_logloss` and `delta_brier` only.
- For rebounds, shift improved those metrics slightly but worsened side imbalance (more under tilt).

### Change
- Added a third holdout guard criterion: EV side-imbalance non-worsening.
- New config:
  - `config.R:429` `PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE <- 0.0`
  - validation at `config.R:1030`
- Guard logic update:
  - `NBAsimulation.R:620`
  - `NBAsimulation.R:691`
  - `NBAsimulation.R:698`
  - `NBAsimulation.R:718`
- New tests:
  - `tests/testthat/test-simulation.R:338`

### Before/After (Same Holdout, Same Rows)
Source artifact: `output/audit_side_bias_guard_compare_latest.csv`

- Relaxed (`delta_ev_imbalance <= 1.0`):
  - rebounds: `allow=TRUE`, `delta_ev_imbalance=+0.0429`
- Strict (`delta_ev_imbalance <= 0.0`):
  - rebounds: `allow=FALSE`, reason=`delta_ev_imbalance>0.000000`
- points remain allowed (improves both scoring and imbalance).

Result: points gain preserved; rebounds skew regression blocked.

## Retest Results
- `tests/testthat/test-simulation.R` PASS
- full `testthat::test_dir` PASS (2 expected skips due empty artifact sections on current no-slate context)
- `evaluate_model` PASS:
  - player_props rows: `1253`
  - team_markets rows: `96`
  - overall rows: `1349`
- `run_day.R 2026-02-28` completed fail-closed with no fabricated data; no active real lines available in that run window, so publish state remained `B` and execution/staking stayed disabled.

## Artifacts Produced
- `output/audit_props_side_split_latest.csv`
- `output/audit_props_stage_metrics_latest.csv`
- `output/audit_team_market_type_metrics_latest.csv`
- `output/audit_team_totals_side_split_latest.csv`
- `output/audit_side_bias_guard_compare_latest.csv`
