# Audit: Daily Evaluation Contract

Date: 2026-02-25

## Objective

Make evaluation/statistics refresh non-optional for the daily main-site run and expose a machine-readable freshness stamp.

## Changes Implemented

## Defect -> Fix -> Test -> Validation

1. Daily evaluation was not guaranteed on every `run_day.R` execution
- Fix:
  - Added `R/daily_eval_contract.R` with `daily_stats_update()`
  - `run_day.R` now calls `daily_stats_update()` on every cycle (including no-games/live-only days)
  - Writes overwrite-only `output/eval_latest.json`
  - Refreshes domain outputs:
    - `output/eval_latest/player_props/`
    - `output/eval_latest/team_markets/`
    - `output/eval_latest/` (overall)
- Tests:
  - `tests/testthat/test-daily-eval-contract.R`
  - `tests/testthat/test-eval-freshness.R`
- Validation:
  - `Rscript run_day.R 2026-02-25` log emitted:
    - `Daily evaluation refresh: domain=player_props ...`
    - `Daily evaluation refresh: domain=team_markets ...`
    - `Daily evaluation refresh: domain=overall ...`

2. No machine-readable evaluation freshness stamp
- Fix:
  - `output/eval_latest.json` now written by `daily_stats_update()`
  - Includes:
    - `generated_utc`
    - `run_date`
    - `eval_window_start`, `eval_window_end`
    - `latest_resolved_archive_date`
    - lag metrics
    - per-domain rows/status/out_dir
- Tests:
  - `tests/testthat/test-daily-eval-contract.R`
  - `tests/testthat/test-eval-freshness.R`
- Validation (real artifact, current latest run):
  - `output/eval_latest.json` shows:
    - `run_date = 2026-02-25`
    - `eval_window_end = 2026-02-23`
    - `latest_resolved_archive_date = 2026-02-23`
    - `lag_vs_latest_resolved_days = 0`

3. Overall Accuracy HTML did not show evaluation freshness explicitly
- Fix:
  - `NBAmarket.R` renders an `Evaluation refresh:` status line in `postgame-accuracy`
  - Metadata table includes:
    - `Evaluation refreshed UTC`
    - `Evaluation window`
    - `Evaluation latest resolved archive date`
    - `Evaluation lag vs latest resolved (days)`
- Tests:
  - `tests/testthat/test-latest-html-institutional-qa.R` (new assertions)
- Validation (real HTML):
  - `output/nba_latest.html` contains:
    - `Evaluation refresh: 2026-02-25T05:00:05Z | Window: 2026-02-19 to 2026-02-23 ...`

## Files Changed

- `R/daily_eval_contract.R`
- `run_day.R`
- `NBAmarket.R`
- `tests/testthat/test-daily-eval-contract.R`
- `tests/testthat/test-eval-freshness.R`
- `tests/testthat/test-latest-html-institutional-qa.R`

## Validation Commands (this pass)

- `Rscript -e "testthat::test_file('tests/testthat/test-daily-eval-contract.R', reporter='summary')"` -> PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-eval-freshness.R', reporter='summary')"` -> PASS
- `Rscript run_day.R 2026-02-25` -> PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-latest-html-institutional-qa.R', reporter='summary')"` -> PASS (EV test skipped on live-only pregame-empty snapshot)

## Notes

- The evaluation contract is resolved-outcomes only and remains deterministic/overwrite-only.
- `run_day.R` still applies governance independently; evaluation refresh runs even when publish state is not `A`.
