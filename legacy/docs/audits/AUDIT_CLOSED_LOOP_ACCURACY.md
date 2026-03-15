# Audit: Closed-Loop Accuracy + Proactive Calibration

Date: 2026-02-24

## Scope

- Closed-loop cumulative accuracy from resolved backtest (not only same-day postgame)
- Box-score-vs-model table in Overall Accuracy UI
- JS numeric sort blank-cell fix (blank-to-bottom)
- Proactive daily calibration trigger + orchestration
- Final validation and cleanup audit

## Defect -> Fix -> Test -> Validation Checklist

### 1) Postgame/Overall Accuracy showed resolved rows = 0 (today-only view)

Fix
- Added/extended cumulative backtest loader `postgame_cumulative_from_backtest()` in `R/postgame_accuracy.R:1132`
- Function computes cumulative metrics from resolved walk-forward CSV rows, excludes pushes, and reuses `evaluate_multi_model()` (`R/postgame_accuracy.R:1305`, `R/metrics_eval.R:341`)
- Added `model_recal` into multi-model comparison frame (`R/postgame_accuracy.R:1300`)
- Added cumulative `coverage` metric in `cumulative_summary`

Wiring
- `run_day.R:1554` adds `results$cumulative_accuracy <- postgame_cumulative_from_backtest(...)` via `tryCatch`

Tests
- `tests/testthat/test-cumulative-accuracy.R:5`
- `tests/testthat/test-cumulative-accuracy.R:64`

Validation
- `output/nba_latest.html` now renders cumulative status and populated cumulative panels (see below)

### 2) No per-game box-score-vs-model comparison table

Fix
- `postgame_cumulative_from_backtest()` now emits `per_game_detail` with deterministic latest-500 limit (`R/postgame_accuracy.R:1272`, `R/postgame_accuracy.R:1284`)
- Includes fields: date, player/stat/line, model probability, actual value, actual over, correctness

UI Render
- `NBAmarket.R:1746` adds `Game-by-Game Box Score vs Model` panel
- `NBAmarket.R:1713` adds `Accuracy Trend by Date`
- `NBAmarket.R:1695` adds `Cumulative Summary`

Tests
- `tests/testthat/test-cumulative-accuracy.R:5` asserts `per_game_detail` fields and non-null outputs

Validation
- `output/nba_latest.html` contains all three panel titles and the `postgame-accuracy` panel remains stable (`NBAmarket.R:1863`)

### 3) Blank numeric cells sorted to top due `NaN -> -Infinity`

Fix
- JS comparator changed to explicit blank detection (`aB`/`bB`) so blanks always sort to bottom in both asc/desc
- Generator code: `NBAmarket.R:1908`

Tests
- `tests/testthat/test-latest-html-institutional-qa.R:200`
- `tests/testthat/test-latest-html-institutional-qa.R:202`
- DOM-level blank-sort simulation added in same file

Validation
- Latest generated `output/nba_latest.html` contains the new comparator string and no legacy `-Infinity` fallback comparator

### 4) Model only updated reactively (no proactive recalibration)

Fix (config)
- Added proactive recal config and validation:
  - `config.R:500` `PROACTIVE_RECAL_ENABLED`
  - `config.R:501` `PROACTIVE_RECAL_MIN_NEW_RESOLVED`
  - `config.R:502` `PROACTIVE_RECAL_MIN_TOTAL_RESOLVED`
  - `config.R:503` `PROACTIVE_RECAL_STALE_DAYS`
  - validation in `config.R:822`

Fix (logic)
- Added last-successful-calibration helper:
  - `run_day.R:227` `.last_successful_cal_info()`
- Added trigger decision function:
  - `run_day.R:272` `should_trigger_proactive_recal()`
- Added orchestration after reactive retrain:
  - proactive retrain call `run_day.R:1424`
  - re-score current slate on success `run_day.R:1467`
  - logs trigger reason `run_day.R:1423`

Tests
- `tests/testthat/test-proactive-recal.R:37` (stale calibration trigger)
- `tests/testthat/test-proactive-recal.R:94` (new resolved rows trigger)
- `tests/testthat/test-proactive-recal.R:151` (disabled config)
- `tests/testthat/test-proactive-recal.R:165` (skip when reactive succeeded)

Validation
- Real run observed proactive trigger on resolved-row threshold (55 >= 50), retrain succeeded, re-score executed, and final state remained governance-compliant
- Subsequent same-day runs correctly did not re-trigger

### 5) Domain stake differences suspected to be hidden constants

Fix / Audit result
- No hidden per-domain stake constants found in runtime stake path
- Team markets and props share the same Kelly/unit functions and config

Tests
- `tests/testthat/test-simulation.R:298` verifies team-market stake math matches shared Kelly + unit config exactly

Validation
- Team stakes differ because team probabilities are heavily market-shrunk and gap-capped, reducing edge and Kelly fraction outputs

## Closed-Loop Accuracy Implementation Details

### Data source and integrity

- Source is the real walk-forward CSV produced by snapshot archive builder (no synthetic fills)
- Function filters to resolved rows only and excludes pushes
- No fabricated outcomes or synthetic market lines introduced

### Metric engine reuse (no duplicate scoring logic)

- Multi-model comparisons, paired tests, ROI deciles, and Precision@K reuse `R/metrics_eval.R:341` `evaluate_multi_model()`
- `evaluate_multi_model()` uses:
  - ECE: `R/metrics_eval.R:31`
  - Precision@K: `R/metrics_eval.R:137`
  - Paired bootstrap comparison: `R/metrics_eval.R:225`

## UI / HTML Rendering (Overall Accuracy)

Verified generator paths:
- Tab label `Overall Accuracy` with stable panel id `postgame-accuracy`: `NBAmarket.R:1827`, `NBAmarket.R:1863`
- Cumulative status line format begins `Status: cumulative | ...`: `NBAmarket.R:1670`
- Cumulative panels:
  - `NBAmarket.R:1695`
  - `NBAmarket.R:1713`
  - `NBAmarket.R:1746`

Verified current artifact:
- `output/nba_latest.html` contains:
  - `Overall Accuracy`
  - `Status: cumulative`
  - `Cumulative Summary`
  - `Accuracy Trend by Date`
  - `Game-by-Game Box Score vs Model`

## Validation Results (Post-Fix)

Core validation already executed and passed in this sprint (no threshold relaxation / no governance bypass):

- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"` -> PASS
- `Rscript run_day.R 2026-02-19` -> PASS (`Publish A`, execution/staking enabled)
- `Rscript run_day.R 2026-02-20` -> PASS (`Publish A`, execution/staking enabled)
- `Rscript run_day.R 2026-02-24` -> PASS (`Publish A`, execution/staking enabled)
- `Rscript run_day.R 2026-02-25` -> PASS (graceful no-data future-slate behavior; execution/staking disabled)
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=player_props` -> PASS
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=team_markets` -> PASS
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=overall` -> PASS
- `tests/testthat/test-latest-html-institutional-qa.R` -> PASS

## Final System Audit / Cleanup (This Pass)

Executed at end of sprint (2026-02-24 local run time):

Validation commands and results:
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"` -> PASS
- `Rscript run_day.R 2026-02-25` -> PASS (graceful no-data future-slate behavior; `Publish=B`, execution/staking disabled)
- `Rscript run_day.R 2026-02-19` -> PASS (`Publish=A`, execution/staking enabled, postgame resolved `10/10`)
- `Rscript run_day.R 2026-02-20` -> PASS (`Publish=A`, execution/staking enabled, postgame resolved `9/9`)
- `Rscript run_day.R 2026-02-24` -> PASS (`Publish=A`, execution/staking enabled, postgame pending `0/11`)
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=player_props` -> PASS (`rows=879`)
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=team_markets` -> PASS (`rows=36`)
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=overall` -> PASS (`rows=915`)
- `Rscript -e "testthat::test_file('tests/testthat/test-latest-html-institutional-qa.R', reporter='summary')"` -> PASS (after final `2026-02-24` run)

Cleanup actions:
- Removed temporary forensic scripts:
  - `tmp_forensics_extract.R`
  - `tmp_props_stale_outliers.R`
  - `tmp_snapshot_age_by_book.R`
  - `tmp_snapshot_age_from_stored.R`
  - `tmp_snapshot_inspect.R`
  - `tmp_snapshot_stale_audit.R`
- Removed temporary forensic artifact:
  - `output/forensics_extract_latest.rds`

File-hygiene / compaction checks:
- `0` `.tmp_*` directories found in repo tree
- No `tmp_*` files remain in workspace root
- Overwrite-only `latest` artifacts refreshed in place on final `2026-02-24` run:
  - `output/nba_latest.html`
  - `output/latest_snapshot.rds`
  - `output/latest_snapshot.json`
  - `output/full_results_latest.rds`
  - `output/latest_qa.rds`
  - `output/latest_qa.json`
  - `output/accuracy/accuracy_latest.csv`
  - `output/accuracy/accuracy_summary_latest.csv`
  - `output/accuracy/accuracy_context_latest.txt`
  - `output/eval_latest/*` (single overwrite directory updated by final `overall` eval run)

## Notes

- `/mnt/data/nba_latest.html` was unavailable in this Windows session; forensic/UI verification used `output/nba_latest.html` and real pipeline output RDS/CSV artifacts.
- Team markets remain correctly marked degraded/research-only when primary team-market API is unavailable (e.g., 401 with ESPN fallback), without bypassing publish governance.
