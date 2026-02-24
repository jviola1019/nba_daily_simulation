# Commit Verification

Date: 2026-02-24

## Result

- `git status` after commit: **clean**
- Latest commit (includes commit-proof doc): `4524eea` (`Add commit verification audit for final sprint`)
- Core sprint code/data commit: `f0305f3d9f0484fb71602819426e1cd474835502`

## Commit Proof (excerpt from `git log --name-status -n 20`)

### `4524eea` — Add commit verification audit for final sprint

Key touched files:

- `docs/audits/COMMIT_VERIFICATION.md`

### `f0305f3` — Finalize closed-loop accuracy, proactive recal, and team eval semantics

Key touched files:

- `NBAmarket.R`
- `R/backtest_archive.R`
- `R/postgame_accuracy.R`
- `R/statistics_report.R`
- `config.R`
- `run_day.R`
- `scripts/evaluate_model.R`
- `tests/testthat/test-backtest-archive.R`
- `tests/testthat/test-cumulative-accuracy.R`
- `tests/testthat/test-evaluate-model.R`
- `tests/testthat/test-latest-html-institutional-qa.R`
- `tests/testthat/test-proactive-recal.R`
- `tests/testthat/test-simulation.R`
- `docs/audits/AUDIT_*` (multiple)

### `7a412d4` — Add cumulative backtest accuracy and UI

Key touched files:

- `NBAmarket.R`
- `R/postgame_accuracy.R`
- `config.R`
- `run_day.R`

### `d908ed8` — Enhance UI, freshness, simulation & backtest handling

Key touched files:

- `NBAmarket.R`
- `R/backtest_archive.R`
- `R/backtest_integrity.R`
- `R/publish_policy.R`
- `scripts/evaluate_model.R`
- `tests/testthat/test-latest-html-institutional-qa.R`
- `tests/testthat/test-backtest-integrity.R`
- `tests/testthat/test-postgame-accuracy.R`

## Required Feature Verification (committed)

### 1) JS sort blank-to-bottom logic (asc + desc)

- Commit(s): `7a412d4`, `f0305f3`
- File/function:
  - `NBAmarket.R` -> embedded JS `sortTableByColumn(...)`
- Evidence:
  - Numeric comparator uses explicit blank handling (`isNaN` -> blank flags) so blanks sort to bottom regardless of direction
- Tests:
  - `tests/testthat/test-latest-html-institutional-qa.R` (DOM/sort simulation assertions)

### 2) HTML DOM/CSS/EV/freshness/governance QA suite

- Commit(s): `d908ed8`, `f0305f3`
- Test file:
  - `tests/testthat/test-latest-html-institutional-qa.R`
- Coverage includes:
  - duplicate headers
  - internal/snake_case leak checks
  - CSS selector lint
  - EV recomputation checks
  - freshness consistency
  - publish-state / execution gate consistency
  - blank numeric sort key checks
  - p-value formatting checks

### 3) Overall Accuracy tab wiring stable (`Overall Accuracy` -> `postgame-accuracy`)

- Commit(s): `d908ed8` (baseline), `f0305f3` (preserved/extended)
- File/function:
  - `NBAmarket.R` (tab nav button + `<section id=\"postgame-accuracy\">`)
- Tests:
  - `tests/testthat/test-postgame-accuracy.R`
  - `tests/testthat/test-latest-html-institutional-qa.R`

### 4) Cumulative accuracy from backtest wired into run_day + HTML

- Commit(s): `7a412d4`, `f0305f3`
- Files/functions:
  - `R/postgame_accuracy.R` -> `postgame_cumulative_from_backtest()`
  - `run_day.R` -> `results$cumulative_accuracy` wiring
  - `NBAmarket.R` -> cumulative payload rendering in Overall Accuracy
- Tests:
  - `tests/testthat/test-cumulative-accuracy.R`

### 5) Proactive recalibration config + trigger + orchestration + logs

- Commit(s): `7a412d4`, `f0305f3`
- Files/functions:
  - `config.R` -> `PROACTIVE_RECAL_*` config + validation
  - `run_day.R` -> `should_trigger_proactive_recal(...)`, proactive orchestration, re-score path, metadata/logging
- Tests:
  - `tests/testthat/test-proactive-recal.R`

### 6) Daily profit/loss columns in Overall Accuracy (player props)

- Commit(s): `f0305f3`
- Files/functions:
  - `R/postgame_accuracy.R` -> per-date profit accounting (`total_units_wagered`, `profit_units`, `profit_$`, `cumulative_profit_$`, `cumulative_roi`)
  - `NBAmarket.R` -> cumulative trend table rendering in Overall Accuracy
- Tests:
  - `tests/testthat/test-cumulative-accuracy.R` (hand-calculated fixture, pushes excluded, cumulative consistency)

## Additional “Next Step” Fixes Completed in `f0305f3`

### A) Team-market evaluation probability semantics (P0)

- `R/backtest_archive.R`
  - Team rows no longer misuse `prob_over_recal` for pre-blend values
  - Added explicit diagnostic column `team_model_prob_preblend`
- `scripts/evaluate_model.R`
  - Team-market headline evaluation uses published blended probability (`blended_prob_over`) as primary
- Tests:
  - `tests/testthat/test-backtest-archive.R`
  - `tests/testthat/test-evaluate-model.R`

### B) Under-heavy EV monitoring + side-calibration guardrails (P1)

- `R/postgame_accuracy.R`
  - `side_balance_monitor`
  - `side_calibration_slices`
- `NBAmarket.R`
  - renders Side Balance Monitor + Side Calibration Slice panels
- Tests:
  - `tests/testthat/test-cumulative-accuracy.R`

### C) Team-market sample size + source fallback transparency (P1)

- `R/postgame_accuracy.R`
  - `team_market_quality_by_market`
  - `team_market_quality_by_source`
  - `team_market_quality_by_book`
  - `team_market_quality_blockers`
- `NBAmarket.R`
  - renders Team Market Data Quality panel and deterministic blockers
- Tests:
  - `tests/testthat/test-cumulative-accuracy.R`
