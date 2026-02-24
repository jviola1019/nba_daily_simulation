# AUDIT_A_BLOCKERS

Date: 2026-02-24
Scope: Final re-audit for Publish State A readiness and end-to-end execution safety, including future-date run behavior (`2026-02-25`) and postgame/backtest accuracy persistence.

## Defect -> Fix -> Test -> Validation Checklist

### 1) Coverage blocker (missing playable game due to team code mismatch)
- Defect:
  - Coverage gate failed because one real game (`GSW @ NOP`) dropped from simulation when player-rate team codes used legacy abbreviations (`GS`, `NO`) that did not match schedule/game mapping.
- Fix:
  - Added legacy alias normalization in `R/nba_utils.R` (`GS` -> `GSW`, `NO` -> `NOP`, and related aliases).
  - Canonicalized `team` in `calc_player_rates()` in `NBAsimulation.R` before downstream matching.
- Test:
  - `tests/testthat/test-utils.R` alias normalization regression.
  - `tests/testthat/test-simulation.R` `calc_player_rates()` canonicalization regression.
- Validation:
  - `Rscript run_day.R 2026-02-24` now simulates all 11 games and includes `GSW vs NOP` with matched props.
  - Publish state returns `A` on the real 2026-02-24 run.

### 2) Calibration slope drift blocker (selector picked identity despite slope failure)
- Defect:
  - Gating calibration selector could choose `identity` based on small logloss threshold logic even when identity slope was outside publish bounds and calibrated alternatives materially improved slope.
- Fix:
  - Added slope-aware identity selection guard in `R/gating_calibration.R` via `.gcal_should_use_identity(...)`.
  - No publish thresholds changed; selection logic only avoids identity when it demonstrably worsens calibration governance.
- Test:
  - `tests/testthat/test-calibration.R` selector regression tests for both:
    - reject identity when slope fails and calibrated method is better
    - keep identity when slope is already acceptable and gain is immaterial
- Validation:
  - `Rscript run_day.R 2026-02-24` returns `Publish state: A`, `Execution: ENABLED`, `Staking: ENABLED`.

### 3) Future-date hard stop (`2026-02-25`) when real lines are not yet posted
- Defect:
  - `run_day.R 2026-02-25` previously hard-stopped when real prop feeds returned no rows.
- Fix:
  - `NBAsimulation.R` `safe_load_lines()` now auto-allows empty real-source results for future dates only (`date > Sys.Date()` equivalent run context), preserving strict behavior for current/past dates.
- Test:
  - `tests/testthat/test-live-status-watch.R` regression for future-date no-lines graceful degradation.
- Validation:
  - `Rscript run_day.R 2026-02-25` exits successfully with:
    - `Games simulated: 0`
    - availability message explaining no active slate/lines
    - `Publish state: B`
    - `Execution/Staking: DISABLED`
  - This is expected and compliant (no synthetic lines/outcomes).

### 4) Team-market resolved rows (real archived snapshots + real finals)
- Defect:
  - Team-market domain had no usable resolved rows in evaluation for the target range.
- Fix:
  - Implemented extraction/resolution from archived `team_market_probs` snapshots in `R/backtest_archive.R` and aligned integrity checks.
- Test:
  - `tests/testthat/test-backtest-archive.R` snapshot coverage checks.
  - `tests/testthat/test-backtest-integrity.R` mixed-domain integrity regression.
- Validation:
  - `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=team_markets`
    completed with `rows=36`.

## Baseline + Final Reproduction Results (PASS/FAIL)

### Full test suite
- Command:
  - `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
- Result:
  - PASS (full suite)

### Production run (A-state target)
- Command:
  - `Rscript run_day.R 2026-02-24`
- Result:
  - PASS
  - `Games simulated: 11`
  - `Props analyzed: 680`
  - `Backtest CSV: backtest/results/walk_forward_2026-01-04_2026-02-23.csv (10808 rows; 8842 resolved_non_push; span=50 days)`
  - `Publish state: A`
  - `Execution: ENABLED`
  - `Staking: ENABLED`

### Historical settled-date postgame/accuracy save path
- Command:
  - `Rscript run_day.R 2026-02-20`
- Result:
  - PASS
  - Postgame status resolved (`All games final for 2026-02-20 (9/9)`)
  - Accuracy outputs refreshed in `output/accuracy/`
  - Backtest walk-forward artifact refreshed (overwrite behavior preserved)

### Future-date operational safety check (`2026-02-25`)
- Command:
  - `Rscript run_day.R 2026-02-25`
- Result:
  - PASS (graceful no-data)
  - No hard stop when markets are not posted yet
  - `Games simulated: 0`, `Publish state: B`, `Execution/Staking: DISABLED`

### Evaluation (since 2026-02-19)
- Commands:
  - `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=player_props`
  - `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=team_markets`
  - `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=overall`
- Results:
  - PASS (`player_props rows=824`)
  - PASS (`team_markets rows=36`)
  - PASS (`overall rows=860`)

## HTML / UI Re-audit (Latest Generated Artifact)

Artifact checked: `output/nba_latest.html`

- `Overall Accuracy` tab/panel wiring remains functional (stable `postgame-accuracy` anchor/panel retained).
- Institutional HTML QA test passes (DOM/CSS/EV/freshness/governance checks).
- Publish badge accurately reflects current run state:
  - `A` on `2026-02-24`
  - `B` on `2026-02-25` no-data future-date run

## Artifact Hygiene / Determinism Checks

- `output/accuracy/accuracy_latest.csv`, `accuracy_summary_latest.csv`, `accuracy_context_latest.txt` refreshed in-place.
- Backtest results remain bounded to overwrite-style rolling artifacts (no runaway file generation observed in this re-audit).
- No `.tmp_*` directories found in repo tree.

## Final Status

- Publish State A is achieved on a real run date (`2026-02-24`) without threshold relaxation.
- Future-date no-market scenarios (`2026-02-25`) now fail safe (graceful no-data) instead of hard-stopping.
- Backtesting, evaluation, and postgame accuracy save flows pass re-audit.
