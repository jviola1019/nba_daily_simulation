# NBA Daily Monte Carlo Audit

Date: 2026-02-12  
Audited run target: `2026-02-11`  
Environment: Windows 11, R 4.5.1

## Scope

This audit covers:
- Current pipeline behavior and entrypoints
- README contract vs observed behavior
- Deterministic run output and runtime diagnostics
- Concrete defects prioritized by severity (P0/P1/P2)
- Remediation plan before feature implementation

## Repo Tree (Top-Level)

```text
.
|- config.R
|- run_day.R
|- NBAsimulation.R
|- NBAmarket.R
|- NBAmetrics.R
|- README.md
|- R/
|  |- prop_odds_api.R
|  |- nba_utils.R
|  |- data_validation.R
|  |- feature_engineering.R
|  |- minutes_model.R
|  |- logging.R
|- calibration/
|  |- train_calibration.R
|  |- evaluate_calibration.R
|- backtest/
|  |- walk_forward.R
|- tests/
|  |- testthat/
|  |- fixtures/
```

## Entrypoints + Current Pipeline

Primary entrypoint:
- `run_day.R`

Current pipeline flow:
1. Parse date (`Sys.Date()` or `Rscript run_day.R YYYY-MM-DD`)
2. Source `config.R`, `NBAsimulation.R`, `NBAmarket.R`
3. `score_games_today()`:
   - `safe_load_lines()` from Odds API -> DK scrape -> CSV fallback
   - `safe_load_schedule()` from Odds API events -> hoopR -> stale cache -> empty
   - historical logs from hoopR/cache (optional)
   - injuries from Sleeper/cache
   - rate estimation and per-game simulation
4. Build report via `generate_prop_report()`
5. Save artifacts/session info/log context

## README Contract Check (Observed vs Claimed)

README claims include:
- production-ready daily pipeline
- calibration support and usage
- robust data source fallback
- 355 tests with 0 failures

Audit observations:
- Historical date replay is currently brittle without hoopR/schedule cache.
- Calibration defaults to identity when no trained files exist, with no hard warning.
- Team markets are fetched in one helper but not integrated into scoring/report.
- Current local test run has 1 failure (not 0).

## Deterministic Local Run (2026-02-11)

Command:
- `Rscript run_day.R 2026-02-11`

Log:
- `run_logs/audit_baseline_20260212_175952.log`

Session info:
- `output/2026-02-11/session_info.txt`

Observed counts (from `run_logs/audit_context_20260212_180006.txt`):
- games: `0`
- total_props: `0`
- positive_ev: `0`
- simulations: `10,000`
- elapsed_sec: `2.8`

Warnings/errors:
- warning count: `4` (package build mismatch + no schedule/games warnings)
- error count: `0` (process exits successfully despite zero games)

Data freshness (`last_update`):
- Run-path props source was CSV (`data/props/prop_lines_2026-02-11.csv`)
- CSV has no `last_update` column
- Cached Odds API event files contain `last_update` column but values are all `NA`
- Result: freshness min/median/max unavailable for deterministic run

## Concrete Findings

### P0 (must fix first)

1. Historical-date run can succeed with zero games and zero props  
Root cause:
- Schedule fallback chain has no resilient historical provider when Odds API returns no past events and hoopR is unavailable.
- Pipeline returns success instead of hard-stop with actionable message.
Evidence:
- Deterministic run (`2026-02-11`) returns 0 games, 0 props.
Fix plan:
- Add provider interface with mandatory historical backfill source (hoopR primary, fallback adapter).
- Add hard-stop QA gate when no events are available for requested date.

2. No integrated team-market model/report path  
Root cause:
- `theodds_load_team_markets()` exists but is not connected to simulation outputs or HTML report.
- No team tab, no team EV/staking recommendations.
Fix plan:
- Normalize team market schema and wire into scoring pipeline.
- Add teams model + Teams tab + +EV team recommendations.

3. Data QA gates are not strict enough for production usage  
Root cause:
- Missing odds/lines often pass through silently.
- Staleness based on file cache age; bookmaker row-level `last_update` not enforced.
- No hard-stop when all books stale.
Fix plan:
- Add explicit exclusion reasons with row-level QA logging.
- Add stale-row flags and hard-stop when all books stale beyond TTL.

### P1 (important quality/accuracy issues)

1. Calibration effectively no-op in current setup  
Root cause:
- No calibration model files in `calibration/calibration_models/`.
- `apply_calibration()` silently falls back to identity.
Evidence:
- Prior artifact sample: `prob_over_cal == prob_over` for `504/504` rows.
Fix plan:
- Add CV calibrator fitting/selection (isotonic, spline/GAM, Platt, beta) with persisted models by stat/range.
- Add diagnostics output (logloss/Brier/ECE + reliability bins).

2. Player/team identity mapping is inconsistent and non-governed  
Root cause:
- No canonical registry files.
- Market-ingest rows generally have `player_id = NA`, `team = NA`; IDs assigned later by name matching.
- Existing artifacts include placeholder IDs (`mkt_###`) from prior runs.
Fix plan:
- Add deterministic registry mapping with priority: NBA Stats `player_id`, else normalized hash(name+team).
- Persist to `data/registry_players.csv` and `data/registry_teams.csv`.

3. Recommendations table still carries negative-side clutter  
Root cause:
- Rows are filtered if either side is +EV, but both over/under EV columns remain in table.
Fix plan:
- Emit side-specific recommendation rows (`side`, `model_prob`, `market_prob`, `ev`, `edge`, `stake_units`, `stake_usd`).
- Keep full table separate from recommendations.

4. CLI/config staking controls are incomplete for bankroll governance  
Root cause:
- Unit value exists, but no persistent bankroll units parameter or CLI overrides for unit settings.
Fix plan:
- Add `BANKROLL_UNITS`, CLI overrides, and stake computation/output in units first, USD derived.

### P2 (cleanups and correctness gaps)

1. Test suite currently not clean  
Evidence:
- `tests/testthat/test-prop-odds.R` failure at line 168 (book preference expectation mismatch).
Fix plan:
- Align selection logic/tests to explicit bookmaker priority policy.

2. Calibration trainer CLI has a bug
Root cause:
- `calibration/train_calibration.R` references undefined `.parse_bt_arg`.
Fix plan:
- Add local arg parser and tests.

3. README drift vs actual state
Root cause:
- Claims "355 tests, 0 failures" do not match current run.
- Does not describe current hard-stop behavior gaps and missing team tab integration.
Fix plan:
- Update README with accurate runbook, provider fallback behavior, CV/calibration, team tab outputs, and QA gates.

## Summary of Root Causes

- Missing provider abstraction and historical backfill guarantees
- Incomplete integration of team markets/modeling into core pipeline
- Weak runtime QA gates around availability/freshness/exclusions
- Calibration infrastructure exists but is not operationalized end-to-end
- Identity mapping lacks canonical registry persistence

## Implementation Plan (post-audit)

1. Data layer + provider interface + install/backfill scripts
2. Deterministic canonical ID registries (players/teams)
3. Market normalization and strict QA/staleness gates
4. Model evaluation stack (walk-forward, blocked CV, calibrator selection, metrics)
5. Team model + normalized team recommendations
6. Report redesign (Summary/Players/Teams/Recommendations/Diagnostics)
7. Test fixtures and testthat coverage for new paths
8. README + CHANGELOG + runbook demonstration

## Live-Mode Addendum (2026-02-13)

Implemented in this pass for underway/finished-game handling:
- official status priority: NBA official scoreboard -> Odds API scores -> ESPN fallback
- schedule-first live flow: attach status, then remove final/completed games before simulation
- active-event scoping: props/team markets load only for non-finished games
- watch loop support in `run_day.R`:
  - `--watch`
  - `--poll_seconds=<n>`
  - `--max_cycles=<n>`
- overwrite semantics in watch mode: report/CSV/RDS outputs are regenerated at the same date path each cycle
- live cache tuning to reduce request churn while still refreshing underway games

Residual operational note:
- The Odds API monthly quota still applies to event-odds calls in watch mode. Status updates continue through non-quota official endpoints, while odds fallback remains DK scrape/CSV when API data is unavailable.
