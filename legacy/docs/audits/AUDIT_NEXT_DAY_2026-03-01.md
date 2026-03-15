# Next-Day Audit (2026-03-01)

## Scope
- Full next-day pipeline audit on real sources only.
- No synthetic lines/outcomes added.
- Generator-level fixes only.

## Baseline Reproduction
- Command: `Rscript run_day.R 2026-03-01`
- Initial state (before fix): `Publish State B`, `coverage=81.8%`.
- Coverage blocker: two games missing required player markets (`rebounds`, `assists`).
- Live one-shot (`Rscript scripts/run_live_loop.R --once`): no in-progress games; fast-exit path valid.

## Root Cause (Coverage)
- BettingPros primary feed returned points-only coverage for two matchups (SAC@LAL and NOP@LAC), while other matchups had full market mix.
- Secondary scrape (RotoWire) had real rebounds/assists rows for those same matchups.
- Existing dispatcher stopped on first successful source and did not fill matchup-level stat gaps.

## Fixes Applied

### 1) Deterministic pregame prop supplement merge
- File: `R/prop_odds_api.R`
- Added helper pipeline:
  - `.norm_prop_team_abbrev()`
  - `.prop_matchup_key()`
  - `.prop_required_stats()`
  - `.prop_supplement_missing_market_rows()`
- Dispatcher update in `scrape_prop_lines()`:
  - Only when primary source is BettingPros and `live_mode=FALSE`.
  - Pulls secondary scraped rows (`rotowire_scrape`, `draftkings_scrape` in source order).
  - Preserves primary rows.
  - Adds only missing matchup-stat rows (`points/rebounds/assists` requirements).
  - Deterministic de-dup key: matchup + normalized player + stat + line + bookmaker.

### 2) Freshness summary reconciliation fix
- File: `NBAmarket.R`
- Function: `.freshness_summary()`
- Fixed age metric calculation to exclude rows with `timestamp_missing=TRUE` from:
  - rows-with-timestamp count
  - min/median/max/mean/p90 feed-age metrics
- Keeps stale/missing row counters intact.

## Test Coverage Added/Updated
- File: `tests/testthat/test-prop-odds.R`
- Added tests:
  - `.prop_supplement_missing_market_rows` fills missing matchup stats without overriding primary rows.
  - No-op behavior when required stats already present.

## Validation Results
- `Rscript -e "testthat::test_file('tests/testthat/test-prop-odds.R', reporter='summary')"` -> PASS
- `Rscript run_day.R 2026-03-01` -> PASS
  - Post-fix state: `Publish State A`
  - Execution: `ENABLED`
  - Staking: `ENABLED`
  - Coverage by game: all required complete (`coverage=100%`)
- `Rscript -e "testthat::test_file('tests/testthat/test-latest-html-institutional-qa.R', reporter='summary')"` -> PASS
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"` -> PASS
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-01 --domain=player_props` -> PASS
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-01 --domain=team_markets` -> PASS
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-01 --domain=overall` -> PASS
- `Rscript scripts/run_live_loop.R --once` -> PASS (no live games; correct fast-exit)

## Adjacent-Date Check (2026-03-02)
- Command: `Rscript run_day.R 2026-03-02`
- Result: PASS (no crash), but `Publish State B` because no active slate with posted prop lines was available across rollover scan (`2026-03-03..2026-03-09`).
- Daily evaluation still refreshed (`output/eval_latest` updated through `2026-03-02` window).
- This is an expected fail-closed governance outcome, not a threshold bypass.
- Live one-shot check: `Rscript scripts/run_live_loop.R --once --date=2026-03-02` -> `live_rows=0`, fast-exit path active, no leakage into pregame tabs.

## Notes
- Remaining console warnings are source/health notices (ID alignment, source fallback, guarded calibration) and did not produce governance contradictions or corrupt output.
- Output remains overwrite-only for `output/nba_latest.html` and `output/live_latest.html`.
