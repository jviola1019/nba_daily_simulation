# Team Markets Probability Semantics Audit

Date: 2026-02-24

## Scope

This audit verifies that team-market evaluation metrics use the published team probability (`blended_prob_over`) as the primary probability, and that pre-blend team model probabilities are retained only as explicit diagnostics.

## Confirmed Problem (Pre-Fix)

Team rows in the backtest archive were storing:

- `blended_prob_over` = published blended probability
- `prob_over_recal` = pre-blend team model probability (misleading name)

And `scripts/evaluate_model.R` selected:

- `p_model_cal <- coalesce(prob_over_recal, prob_over_cal, ...)`

This caused team headline "model" metrics to use a pre-blend probability rather than the published one.

## Root Cause Paths

- `R/backtest_archive.R` (`.bt_extract_snapshot_team_market_rows()`)
- `scripts/evaluate_model.R` (`load_backtest()`)

## Fix Applied

### Archive semantics

In `R/backtest_archive.R`:

- Team snapshot rows no longer write pre-blend team values into `prob_over_recal`
- Team rows now write:
  - `prob_over_recal = NA` (unless a true team recal column exists in future)
  - `team_model_prob_preblend` = explicit diagnostic pre-blend team probability

### Evaluation semantics

In `scripts/evaluate_model.R` `load_backtest()`:

- Team rows (`eval_domain == "team_markets"`) now use published probability as primary:
  - `p_model_cal := blended_prob_over` (fallbacks only if blended missing)
  - `p_blended := blended_prob_over` (same published semantics)
- Added `p_team_preblend_diag` for diagnostics only

## Tests Added / Updated

- `tests/testthat/test-backtest-archive.R`
  - Team rows must have `prob_over_recal` all `NA`
  - Team rows must include `team_model_prob_preblend`
  - `team_model_prob_preblend` matches stored pre-blend team model column (`prob_over_cal` in fixture)

- `tests/testthat/test-evaluate-model.R`
  - Team evaluation "model" Brier uses `blended_prob_over` (not pre-blend)
  - Team evaluation "model" LogLoss uses `blended_prob_over` (not pre-blend)
  - Loaded team rows satisfy `p_model_cal == p_blended`

## Real Artifact Verification (2026-02-19 .. 2026-02-24)

Using current real backtest/eval artifacts:

- Team rows loaded: `36`
- `prob_over_recal` non-NA in backtest team rows: `0`
- `team_model_prob_preblend` non-NA in backtest team rows: `36`

### Before/After Metric Semantics Check (real rows)

- `Brier (used headline team model)` = `0.241636`
- `Brier (published blended)` = `0.241636`
- `Brier (pre-blend diagnostic)` = `0.353220`

- `LogLoss (used headline team model)` = `0.676226`
- `LogLoss (published blended)` = `0.676226`
- `LogLoss (pre-blend diagnostic)` = `0.991874`

- Mean abs gap (`preblend diagnostic` vs `published blended`) = `0.185785`

This confirms the headline team metrics now align with the published blended probabilities.

## UI Clarification

`NBAmarket.R` now renders an explicit note in Overall Accuracy:

- Team-market headline evaluation uses published blended probabilities.
- Pre-blend team model probabilities are diagnostic-only.

