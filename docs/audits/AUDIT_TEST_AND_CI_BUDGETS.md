# Audit: Test And CI Budgets

Date: 2026-03-05

## 1) Sprint Regression Coverage Added/Updated

Key protections added or tightened:

- `tests/testthat/test-pregame-line-timing.R`
  - deterministic repricing
  - EV recompute tolerance (`<=1e-6`)
- `tests/testthat/test-daily-eval-contract.R`
  - one backtest preload reused across domains
- `tests/testthat/test-evaluate-model.R`
  - `run_eval(..., backtest_df=...)` path
- `tests/testthat/test-statistics-report.R`
  - preloaded logs path avoids duplicate loader calls
- `tests/testthat/test-postgame-accuracy.R`
  - postgame loaders accept/reuse preloaded logs
- `tests/testthat/test-skew-statistical.R`
  - removed forced 45/55 balance hard-fail; replaced with statistical sanity check
- `tests/testthat/test-latest-html-institutional-qa.R`
  - line timing telemetry presence
  - publish KPI parsing resilient to badge text format (`A` vs `State A`)

## 2) Runtime Budget Controls

Config toggles (validated in `config.R`):

- `RUN_SLOW_TESTS` (default `FALSE`)
- pregame timing/repricing toggles remain deterministic and explicit

Policy:

- fast deterministic unit tests stay always-on
- heavier integration/perf tests can be gated behind `RUN_SLOW_TESTS=1` in CI policy as needed
- governance/math integrity tests remain mandatory

## 3) Validation Execution

Executed full suite:

```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

Latest result:

- Exit: success
- Runtime: ~`1212s`
- Failures: `0`
- Residual warnings: non-fatal statistical CI warning (`requested conf.level not achievable`) in a small-sample evaluation test

## 4) CI Stability Notes

- No destructive/generative artifact explosion introduced.
- Deterministic overwrite behavior preserved for `*_latest` artifacts.
- HTML QA skips still occur when artifact freshness guard detects stale HTML relative to generator source; this is expected and intentional.
