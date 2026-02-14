# NBA Live Monte Carlo Audit and Fix Report

Date: 2026-02-13

## Scope

- Unified report renderer and output contract
- Live in-game simulation math and data flow
- Odds/probability/EV validation
- Status filtering for finished vs. underway games
- UI/UX table behavior (search/sort/scoping)
- Deterministic IDs and schema consistency

Requested `/mnt/data/*.html` inputs were not present in this workspace. Audit used local equivalents:
- `output/2026-02-12/nba_props_2026-02-12.html`
- `output/2026-02-12/nba_teams_2026-02-12.html`

## Findings

### P0

1. Multi-file date-stamped HTML output violated single-latest contract.
- Repro: previous report path generated `nba_props_YYYY-MM-DD.html`, `nba_teams_YYYY-MM-DD.html`, etc.
- Root cause: report generation wrote per-date exports.
- Fix: unified renderer `render_nba_latest_html()` now writes only `output/nba_latest.html` in run path.

2. Global search filter impacted all tables/tabs.
- Repro: legacy HTML used `document.querySelectorAll('table tr')`.
- Root cause: unscoped DOM selection.
- Fix: per-table scoped filter (`filterScopedRows(tableId, query)`), wired to each tab input.

3. Missing hard-fail validation before HTML write.
- Repro: invalid probabilities/odds/EV could pass through silently.
- Root cause: no mandatory pre-render validator.
- Fix: `validate_outputs()` checks probability bounds, odds validity, finite EV/edge, key duplication, and `UNK` tokens; fails run and writes `output/debug_last.rds`.

4. Live monotonic edge case could violate deterministic-over behavior.
- Repro: already-over props were clamped to `0.999999999`.
- Root cause: epsilon clamp after deterministic assignment.
- Fix: live path preserves exact 0/1 bounds for deterministic states.

### P1

1. Live table schema was too wide/noisy for production UX.
- Repro: mixed player/team live joins produced many sparse columns.
- Root cause: raw bind of heterogeneous tables.
- Fix: normalized live long-form table with standardized columns (`market_type`, `side`, `odds`, `market_prob`, `model_prob`, `ev`, `edge`, stakes, state fields).

2. Column fallback logic used `%||%` on data-frame columns.
- Repro: fragile behavior in override/recommendation code with missing columns.
- Root cause: `%||%` is scalar-null semantics, not column-aware.
- Fix: explicit schema guards and deterministic fallback columns in `run_day.R` and `NBAmarket.R`.

3. balldontlie fallback provider raised `invalid 'trim' argument`.
- Repro: provider call for historical logs failed immediately.
- Root cause: `for` loop over `Date` dropped class, then `format()` interpreted `"%Y-%m-%d"` as `trim`.
- Fix: explicit `as.Date(..., origin='1970-01-01')` coercion in loop and safer name parsing.

4. Documentation drift from implementation.
- Repro: README still described date-stamped outputs.
- Root cause: report refactor not reflected in docs.
- Fix: README updated to single-latest output and live override flow.

### P2

1. Legacy renderer helper still exists in codebase.
- Impact: no runtime impact (unused), but maintenance noise.
- Mitigation: active path now routes through `render_nba_latest_html()`.

2. Historical explicit-date runs can hard-stop when no schedule/events are available from providers.
- Impact: expected hard-stop behavior under current QA rules.
- Mitigation: actionable error message preserved; provider/backfill scripts remain available.

## Implemented Changes

- Single latest output renderer + overwrite behavior:
  - `NBAmarket.R`
  - `run_day.R`
  - `scripts/run_nightly.R`
- Live simulation and official status integration:
  - `NBAsimulation.R`
  - `R/prop_odds_api.R`
- Runtime output validation + debug snapshot:
  - `NBAmarket.R`
- Scoped search/sort UI and unified tabs:
  - `NBAmarket.R`
- Live override CLI support:
  - `run_day.R`
- Provider bug fix:
  - `R/providers/provider_balldontlie.R`
- Tests/fixtures for live math and overwrite behavior:
  - `tests/testthat/test-live-math-renderer.R`
  - `tests/testthat/test-live-status-watch.R`

## Verification

Executed:
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"` (pass)
- `Rscript run_day.R 2026-02-12` (pass, writes `output/nba_latest.html`)
- `Rscript run_day.R 2026-02-12 --watch --poll_seconds=30 --max_cycles=1` (pass, overwrites `output/nba_latest.html`)

Latest HTML modified file:
- `output/nba_latest.html`

No new date-stamped HTML files were created by current `run_day.R` runs.
