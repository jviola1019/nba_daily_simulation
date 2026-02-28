# Under-Skew Focused Pass (2026-02-27)

## Scope
- Objective: reduce player-prop under-skew using only real resolved rows.
- Constraints honored: no synthetic lines/outcomes, no threshold relaxation, deterministic run-time profile build.

## Implemented
- Added rolling resolved-data side-bias profile in `NBAsimulation.R`:
  - `.build_prop_side_bias_profile()`
  - `.apply_prop_side_bias_adjustment()`
  - `.prop_minutes_bucket()`
- Profile source: latest `walk_forward_*.csv` in `backtest/results` (or configured directory).
- Applied before market shrinkage in:
  - pregame path (`simulate_game_nb()`)
  - live path (`simulate_live_game_state()`)
- Added profile metadata to scoring output (`prop_side_bias_profile_meta`).

## Config (all runtime, no hardcoded data)
- `PROP_SIDE_BIAS_ADJUST_ENABLE`
- `PROP_SIDE_BIAS_BACKTEST_DIR`
- `PROP_SIDE_BIAS_LOOKBACK_DAYS`
- `PROP_SIDE_BIAS_MIN_ROWS_BUCKET`
- `PROP_SIDE_BIAS_MIN_ROWS_STAT`
- `PROP_SIDE_BIAS_SHRINK_K`
- `PROP_SIDE_BIAS_MAX_LOGIT_SHIFT`
- `PROP_SIDE_BIAS_REFERENCE_COL`
- `PROP_SIDE_BIAS_TARGET_STATS`
- `PROP_SIDE_BIAS_GUARD_ENABLE`
- `PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS`
- `PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT`
- `PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS`
- `PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER`

## Per-Stat Holdout Guard (New)
- Shift is now enabled per stat only if recent holdout deltas are non-worsening:
  - `delta_logloss <= PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS`
  - `delta_brier <= PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER`
- Additional non-skew guard:
  - `delta_ev_imbalance <= PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE`
  - where `delta_ev_imbalance` is holdout change in +EV over/under imbalance on rows with valid two-sided odds.
- Guard runs on resolved rows only, with deterministic train/holdout split by `game_date`.
- If a stat fails holdout checks, rows for that stat are tagged `side_bias_shift_source="guard_blocked"` and no shift is applied.

## Tests Added
- `tests/testthat/test-simulation.R`
  - profile build from resolved fixture rows
  - per-stat holdout guard test (`points` allowed, `rebounds` blocked in controlled fixture)
  - deterministic bucket/stat gate behavior for probability adjustment

## Focused A/B Replay (Exact-Row, Resolved-Only)
- Window: `2026-02-23` to `2026-02-25`
- Arms:
  - OFF: `PROP_SIDE_BIAS_ADJUST_ENABLE=FALSE`
  - ON: `PROP_SIDE_BIAS_ADJUST_ENABLE=TRUE`
- Metrics file: `output/under_skew_side_bias_ab_metrics_20260223_20260225.csv`
- Side count file: `output/under_skew_side_bias_ab_side_20260223_20260225.csv`

### Key Results
- Points (`blended_prob_over`): improved logloss/brier; model-market gap moved less negative.
- Rebounds (`blended_prob_over`): slight degradation in this slice; gap moved slightly more negative.
- +EV side counts:
  - Points under count decreased by 7.
  - Rebounds under count increased by 3.
  - Net under-heavy count improvement: -4.

## Current Guard Snapshot (Real Resolved Data, 2026-02-27 as-of)
- Source file: `backtest/results/walk_forward_2026-01-04_2026-02-26.csv`
- Rows used: 7,723 (train 6,987 / holdout 736)
- Per-stat guard result:
  - `points`: allow=TRUE (`delta_logloss=-0.00421`, `delta_brier=-0.00161`)
  - `rebounds`: allow=FALSE (`delta_logloss=+0.00111`)
  - `assists`: allow=FALSE (`delta_brier=+0.000135`)
- Effective behavior: points keeps the gain; rebounds/assists shifts are blocked until holdout deltas are non-worsening.

## Validation Notes
- `testthat::test_file('tests/testthat/test-simulation.R')` passed.
- `testthat::test_file('tests/testthat/test-live-loop.R')` passed.
- `testthat::test_file('tests/testthat/test-rollover.R')` passed.
- `testthat::test_file('tests/testthat/test-live-math-renderer.R')` hit execution timeout in this environment.
