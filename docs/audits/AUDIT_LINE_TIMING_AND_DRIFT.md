# Audit: Line Timing And Drift

Date: 2026-03-05
Scope: Pregame two-stage line timing (`pull lines last`) and deterministic EV repricing.

## 1) Implemented Strategy

Mode: `two_stage_refetch_last` (default ON via `PREGAME_TWO_STAGE_LINE_REFRESH=TRUE`)

Pipeline:

1. Stage 1: run full model/simulation path on active slate.
2. Stage 2: late re-fetch lines (`force_refresh=TRUE`) and reprice using stable model outputs.
3. Recompute market implied probabilities/devig/EV/stake with refreshed odds.
4. For line changes, recompute side probability from `sim_list`; otherwise fail-closed unmatched.

## 2) Required Metadata Added

Persisted in `results$meta`:

- `lines_fetch_ts_utc`
- `lines_refetch_ts_utc`
- `report_render_ts_utc`
- `line_timing_mode`
- `line_reprice_rows_attempted`
- `line_reprice_rows_updated`
- `line_reprice_rows_unmatched`
- `line_movement_summary`

Also persisted:

- `results$line_reprice_diagnostics`
- Data Quality HTML sections for line movement + runtime stage timings

## 3) Validation Evidence (`run_day.R 2026-03-03`)

From `output/full_results_latest.rds` and run logs:

- `line_timing_mode=two_stage_refetch_last`
- `lines_fetch_ts_utc=2026-03-06T00:28:17Z`
- `lines_refetch_ts_utc=2026-03-06T00:39:15Z`
- `report_render_ts_utc=2026-03-06T00:42:09Z`

Repricing counters:

- Props attempted/updated/unmatched: `74/74/0`
- Team attempted/updated/unmatched: `6/6/0`

Movement summary for this run:

- `rows_compared=74`
- `delta_line_mean=0`
- `delta_line_abs_mean=0`
- `delta_over_odds_mean=0`
- `delta_under_odds_mean=0`
- `delta_implied_prob_over_mean=0`
- `ev_sign_flips=0`

Meaning: late refetch matched and repriced deterministically; no market movement large enough to alter odds/line fields on this slate.

## 4) Failure Handling

Observed pre-fix issue in this sprint: benchmark-market join collision in repricer path.

Fix applied in `R/pregame_line_timing.R::.pt_apply_benchmark_market(...)`:

- drop existing benchmark/anchor columns before join to prevent `.x/.y` collision and missing-column mutation failure.

Post-fix rerun confirmed successful two-stage completion.

## 5) Live/Pregame Scope Separation

- Pregame path excludes started/live games.
- Live path enforces `only_live_games=TRUE`.
- Covered by passing tests:
  - `test-live-nonlive-separation.R`
  - `test-pregame-live-parity.R`
  - `test-live-loop.R`

## 6) Regression Tests

- `tests/testthat/test-pregame-line-timing.R`
  - deterministic repricing behavior
  - EV recompute tolerance (`<=1e-6`)
- HTML QA checks include line timing metadata and movement panel visibility.
