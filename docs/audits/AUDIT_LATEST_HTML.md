# AUDIT_LATEST_HTML

## Scope / Forensic Input

- Requested authoritative forensic file: `/mnt/data/nba_latest.html`
- Result in this Windows session: path not accessible (`/mnt/data` unavailable; WSL not installed)
- Fallback used for forensic/UI evidence and validation: `output/nba_latest.html`
- Root-cause fixes were applied in generators/tests (not by hand-editing HTML)

## Confirmed Defects (Accessible Latest HTML Artifact)

Status legend:
- `Confirmed` = directly observed in the available `output/nba_latest.html`
- `Not confirmable here` = `/mnt/data/nba_latest.html` path unavailable in this session

1. `DEFECT 1` CSS selector typo (`.data-table th,data-table td`, etc.)
- Status: `Not confirmable here`
- Evidence in available artifact: not present; embedded CSS already had corrected selectors in `output/nba_latest.html:1`
- Root generator status: `NBAmarket.R` already emits corrected selectors

1. `DEFECT 2` Duplicate header label `Model P(Over)` (and `Model P(Under)`) in `player-props-table`
- Status: `Confirmed`
- Evidence (pre-fix available artifact, `output/nba_latest.html:1`, table `id="player-props-table"`):
  - duplicate headers included `Model P(Over)` twice and `Model P(Under)` twice
- Root cause:
  - raw columns (`prob_over`, `prob_under`) and final columns (`model_prob_over_final`, `model_prob_under_final`) mapped to same display names
- Fix:
  - relabeled raw columns to `Raw P(Over)` / `Raw P(Under)` in `NBAmarket.R`

1. `DEFECT 3` Raw internal feature names leaked into UI (`prob_over_recal`, `prob_under_recal`)
- Status: `Confirmed`
- Evidence (pre-fix available artifact, `output/nba_latest.html:1`, `player-props-table` headers)
- Fix:
  - mapped to `Recal P(Over)` / `Recal P(Under)` in `NBAmarket.R`
  - added allowlist/humanized fallback header labeling to block snake_case leaks
  - added DOM regression test for duplicate headers and raw-name leaks

1. `DEFECT 4` KPI grid template mismatch (`repeat(5, ...)` with 7 KPI tiles)
- Status: `Confirmed`
- Evidence (pre-fix available artifact, embedded CSS in `output/nba_latest.html:1`)
  - `.kpis{display:grid;grid-template-columns:repeat(5,minmax(120px,1fr));...}`
  - rendered 7 KPI tiles (`Games`, `Player Props`, `Team Markets`, `Live Rows`, `Validation`, `Publish`, `Execution`)
- Fix:
  - changed base layout to responsive `repeat(auto-fit,minmax(140px,1fr))` in `NBAmarket.R`
  - preserved mobile media override

1. `DEFECT 5` Visible label `Postgame Accuracy` not matching current spec intent
- Status: `Confirmed`
- Evidence (pre-fix available artifact, nav button text and panel titles in `output/nba_latest.html:1`)
- Fix:
  - visible label renamed to `Overall Accuracy`
  - panel titles renamed to `Overall Accuracy ...`
  - anchor/panel id preserved as `postgame-accuracy` for compatibility (no broken tab wiring)

## Additional Defects (Only Proven Ones)

- None added beyond the user-listed items from the accessible artifact.

## Root Fixes Applied (File-by-File)

### `NBAmarket.R`

- Added strict UI header labeling fallback (`.ui_header_raw_allowlist`, `.humanize_col_header`, `.display_name_for_col`) to prevent raw snake_case/internal labels leaking.
- Remapped duplicate/raw player prop probability headers:
  - `prob_over` -> `Raw P(Over)`
  - `prob_under` -> `Raw P(Under)`
  - `prob_over_recal` -> `Recal P(Over)`
  - `prob_under_recal` -> `Recal P(Under)`
- Added additional display-name mappings for freshness/statistics columns to keep headers human-readable.
- Extended `.freshness_summary()` with:
  - `rows_total`
  - `stale_rows`
  - `timestamp_missing_rows`
  - `ref_time` parameter for deterministic age consistency
- Changed freshness panel summary to compute from displayed tables (`player_table_display`, `team_table_display`) so row-level flags match summary counts.
- Changed KPI grid CSS to responsive auto-fit.
- Renamed visible accuracy tab/panel labels to `Overall Accuracy` while keeping `postgame-accuracy` ids stable.

### `scripts/evaluate_model.R`

- Added domain-aware evaluation handling:
  - `player_props`
  - `team_markets`
  - `overall`
- Added explicit unevaluable artifact generation (no fabricated data) when a requested domain has zero resolved rows.
- Kept short-window evaluation runnable even when CV splits are unavailable (core metrics still compute; CV outputs degrade gracefully).
- Added/expanded institutional metrics:
  - `AUC`
  - `Precision@K` default `10, 25`
  - delta-vs-market metrics (`ΔBrier`, `ΔLogLoss`, `ΔECE`)
  - secondary paired tests (sign test / Wilcoxon) on per-event logloss deltas
  - richer bootstrap output details/effect-size fields
  - integrity checks section
  - stale/fresh split metrics section (or explicit unevaluable status)
  - outlier diagnostics rows (largest probability deltas / misses) in metrics bucket artifact

### `evaluate_model.R` (new)

- Added root-level wrapper so the required command works:
  - `Rscript evaluate_model.R ...`
- Wrapper delegates to `scripts/evaluate_model.R`

### `tests/testthat/test-latest-html-institutional-qa.R` (new)

- Added mandatory DOM/CSS/content regression tests for generated `output/nba_latest.html`
- Enforces:
  - no duplicate `<th>` labels (case-sensitive and case-insensitive)
  - no raw/internal header leaks (`prob_`, `_recal`, snake_case leak patterns, etc.)
  - numeric-sort columns have `data-sort` attributes
  - CSS selector typo lint (` ,data-table`, `,method-block`, malformed combined selectors)
  - EV recomputation consistency (within `1e-6`) for displayed tables
  - freshness summary vs row-level stale/timestamp flags consistency
  - publish state / execution indicator consistency vs pipeline state output (`output/full_results_latest.rds`)
- Team-market table checks are conditional (`if present`) to respect degraded-domain runs

### `tests/testthat/test-postgame-accuracy.R`

- Updated HTML expectation to `Overall Accuracy`
- Added assertion that stable `postgame-accuracy` anchor id remains present

## Verified Working Checklist (Post-Fix)

- `BettingPros` ingestion works:
  - observed during `run_day.R` reruns (`bettingpros_scrape:ok(262)`, selected as primary)
- Namespace mismatch regression remains resolved:
  - full test suite passed (includes market/provider/integration coverage)
- Temp artifacts cleaned:
  - removed stray `nul`
  - removed `output/_team_debug.csv`, `output/_team_debug.rds`
  - removed temporary validation eval directories created during audit
- Date rollover logic not hardcoded:
  - `run_day.R 2026-02-19` and `run_day.R 2026-02-20` explicitly rolled to active slate `2026-02-23` while preserving requested-date postgame resolution
- `evaluate_model.R` deterministic overwrite-only artifacts:
  - `tests/testthat/test-evaluate-model.R` passed
- Skip counter inflation protection:
  - publish-policy/retraining-health tests passed (includes duplicate same-day skip dedupe coverage)

## Model vs Market Evaluation (Since 2026-02-19)

Date window used in required commands:
- Start: `2026-02-19`
- End: `2026-02-24` (current date in this session)

Observed data availability in repo backtest slice:
- Real resolved `player_props` rows present: `603`
- Real resolved `team_markets` rows present in backtest slice: `0`

Results:
- `player_props`: evaluated on real rows (603)
- `team_markets`: explicitly marked `unevaluable` (no resolved rows in slice; no fabrication/backfill)
- `overall`: evaluated on available real rows (603; same as player props in current repo state)

Example metrics present in `output/eval_latest/metrics_summary.csv` (final `overall` run):
- Brier
- LogLoss
- ECE
- AUC
- calibration slope / intercept
- delta vs market (`delta_brier_model_minus_market`, `delta_logloss_model_minus_market`, `delta_ece_model_minus_market`)
- stale/fresh split metrics
- integrity checks

Paired / statistical comparisons present in `output/eval_latest/stat_tests.csv`:
- paired logloss deltas
- sign tests
- Wilcoxon signed-rank
- bootstrap CI rows (with effect-size details in `detail`)

Reliability table present:
- `output/eval_latest/calibration_plot_data.csv`

## Cleanup Actions

- Removed unnecessary local artifacts generated during audit:
  - `nul`
  - `output/_team_debug.csv`
  - `output/_team_debug.rds`
  - temporary eval output dirs used for intermediate validation (`output/eval_latest_player_props`, `output/eval_latest_team_markets`, `output/eval_latest_overall`)
- Preserved bounded overwrite behavior for primary outputs (`output/nba_latest.html`, `output/eval_latest/*`)

## Validation Runs (Command Summary)

### 1) Full test suite

Command:
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`

Result:
- `PASS` (rerun after final fixes)

### 2) Pipeline reruns

Commands:
- `Rscript run_day.R 2026-02-19`
- `Rscript run_day.R 2026-02-20`

Result:
- `PASS` for both

Observed behavior (important):
- Both runs rolled forward to active playable slate `2026-02-23` for live simulation inputs
- Postgame accuracy remained resolved for the requested historical dates:
  - `2026-02-19` -> resolved (`10/10` final)
  - `2026-02-20` -> resolved (`9/9` final)
- Publish state remained `A`, execution/staking `ENABLED`

### 3) Evaluation reruns (required commands)

Commands:
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=player_props`
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=team_markets`
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=overall`

Result:
- `player_props`: `PASS` (`rows=603`)
- `team_markets`: `PASS` with explicit `unevaluable` output (`rows=0`, no resolved team-market rows in backtest slice)
- `overall`: `PASS` (`rows=603`)

Note:
- `output/eval_latest` is overwrite-only; final contents correspond to the last command (`domain=overall`)

### 4) Post-pipeline HTML institutional QA

Command:
- `Rscript -e "testthat::test_file('tests/testthat/test-latest-html-institutional-qa.R', reporter='summary')"`

Result:
- `PASS`

Verified by test:
- no broken/duplicate headers
- no raw feature name leakage
- EV consistency within `1e-6`
- freshness consistency
- publish state / execution gate consistency
- CSS selector lint (no malformed class selector typos)

## Final Status

- Audit/repair cycle completed on the available latest HTML artifact in this session (`output/nba_latest.html`)
- Root generator patched
- Mandatory institutional QA tests added and passing
- Required validation commands executed successfully
- No synthetic lines/outcomes introduced

## Follow-Up Addendum (2026-02-24, Current Sprint Work)

This addendum supersedes the earlier note that `team_markets` were unevaluable in the `2026-02-19` onward slice.

### Additional Root Fixes Applied

#### `R/backtest_archive.R`

- Added snapshot extraction for `team_market_probs` into backtest rows (`projection_domain = "team_markets"`).
- Added real team-market outcome resolution from historical final scores (derived from real player logs only):
  - `h2h`
  - `spreads`
  - `totals`
  - `team_totals`
- Fixed team/opponent context construction when upstream logs omit opponent (two-team game inference fallback).
- Expanded team abbreviation normalization aliases (including `NY -> NYK`, `SA -> SAS`, `NO -> NOP`, `GS -> GSW`, `WSH -> WAS`) for deterministic matchup resolution.

#### `R/backtest_integrity.R`

- Fixed a false `State C` hard-fail in mixed-domain backtests:
  - `label_alignment_rows` now validates expected labels by domain/market semantics, not player-prop logic for every row.
- Excluded `team_markets` rows from the player-log sample label-resolution audit path.

#### `R/publish_policy.R`

- Hardened bookmaker normalization (`.pp_norm_book`) to canonicalize live-feed aliases/spelling variants:
  - e.g., `Draft Kings`, `draft-kings`, `DK` -> `draftkings`
- This prevents false benchmark/primary-book coverage misses when live feeds emit spaced book names.

### Additional Regression Tests Added

#### `tests/testthat/test-backtest-integrity.R` (new)

- Verifies `audit_backtest_integrity()` accepts valid mixed-domain labels for:
  - player props
  - team spreads
  - team totals (over/under)
  - team h2h

#### `tests/testthat/test-publish-policy.R`

- Added bookmaker alias normalization assertions (e.g., `Draft Kings` -> `draftkings`).

### Team Markets: Real Resolved Rows (Current State)

Backtest file:
- `backtest/results/walk_forward_2026-01-04_2026-02-22.csv`

Observed:
- `team_markets` rows are now present and resolved using real outcomes.
- Latest validated resolved team-market rows in the backtest file: `36/36` (for the added archive snapshot coverage in the current data slice).

### Current Evaluation Reruns (2026-02-19 through 2026-02-24)

Commands rerun after team-market resolution fixes:
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=team_markets`
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=overall`
- `Rscript evaluate_model.R --start=2026-02-19 --end=2026-02-24 --domain=player_props`

Results:
- `team_markets`: `PASS` (`rows=36`)
- `overall`: `PASS` (`rows=851`)
- `player_props`: `PASS` (`rows=815`)

Note:
- `output/eval_latest` remains overwrite-only by design; after the final rerun above, it contains the `player_props` run outputs.

### HTML Realism / Structure Follow-Up (Current `output/nba_latest.html`)

Verified in generated HTML:
- `Overall Accuracy` nav label is present and uses stable panel id `postgame-accuracy`.
- Tab buttons use `type="button"` and `onclick="switchTab(this,event)"`.
- Hash-based panel activation script present (`activatePanelById(...)` + `DOMContentLoaded` hash handler).
- No duplicate player-prop header labels.
- No raw internal header leaks (`prob_over_recal`, `prob_under_recal` absent from `<th>`).
- CSS selector typo regressions absent (`.data-table`, `.method-block` selectors correct).

### `run_day.R 2026-02-24` (Current Validation State)

Command:
- `Rscript run_day.R 2026-02-24`

Result:
- `PASS` (full run completed, HTML written)
- Publish summary reported:
  - `Publish state: B`
  - `Execution: DISABLED`
  - `Staking: DISABLED`

Current real blockers (no threshold changes applied):
- `Required market coverage 81.8% is below 95.0%`
- `Calibration slope drift (0.6493 outside [0.7500, 1.2500])`

Important governance note:
- `A` state could not be forced without violating the project guardrails.
- No thresholds were relaxed and no publish-policy bypasses were introduced.
