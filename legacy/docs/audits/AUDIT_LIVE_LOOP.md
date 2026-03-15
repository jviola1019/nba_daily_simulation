# Audit: Lightweight Live Loop

Date: 2026-02-28

## Objective

Provide a lightweight live refresh path that updates the live view continuously without running backtest/postgame/evaluation heavy steps.

## Deliverables Implemented

- New script: `scripts/run_live_loop.R`
- New renderer: `render_live_latest_html()` in `NBAmarket.R`
- New output: `output/live_latest.html` (overwrite-only)
- New log: `output/live_loop_latest.log` (overwrite-only)
- Parity gate + projection fallback in live renderer (`NBAmarket.R`)
- Bounded heavy-context cache for live loop reuse (`scripts/run_live_loop.R`)

## What the Live Loop Does (and Does Not Do)

Runs:
- live scoring via `score_games_today(..., live_mode=TRUE, only_live_games=TRUE, allow_rollover=FALSE)`
- live HTML rendering only

Skips (explicitly logged):
- backtest CSV rebuild
- `evaluate_model`
- postgame accuracy processing

Evidence:
- `output/live_loop_latest.log` contains:
  - `heavy_steps_skipped=backtest_csv,evaluate_model,postgame_accuracy`

## Root-Cause Fixes During Implementation

1. Live loop bootstrap failed due missing helper functions
- Observed errors:
  - missing `odds_to_implied_probability()`
  - missing `shrink_probability_toward_market()`
- Root cause:
  - script bootstrap did not source the same dependency set as `run_day.R`
- Fix:
  - hardened `.load_live_loop_dependencies()` in `scripts/run_live_loop.R` to source:
    - `config.R`
    - `R/espn_scoreboard.R`
    - `R/nba_utils.R`
    - `R/logging.R`
    - `NBAmetrics.R`
    - `R/prop_odds_api.R`
    - then `NBAsimulation.R` and `NBAmarket.R`

2. Script sourcing was cwd-sensitive in tests/automation
- Root cause:
  - `source('config.R')` resolved relative to caller working directory
- Fix:
  - script captures project root at source time and resolves dependency paths from that root

## Live Page Features Added (`output/live_latest.html`)

- `Live Summary` panel
- `Live Loop Timing` panel (step timings)
- `Live Odds Parity` panel (domain-level pass/fail and enforced rule)
- `Live Freshness Split` panel (feed age vs pipeline latency)
- `Live Projection Snapshot` (team + player projected finals)
- `Live Skew Diagnostic` panel:
  - +EV counts by side/stat
  - feed-age bucket relationship
  - market vs model probability quantile snapshot
- `Live Game State Summary` panel
- `Live Source / Book Coverage` panel
- `Live Model vs Market Gap Buckets` panel
- `Live In-Game Rows` table (live-only; unresolved)

Parity fallback behavior:
- When parity requirements are not met (stale/non-trusted/non-synchronized rows), live odds rows are suppressed.
- Team/player projection panels remain available so the live page stays informative without publishing unsynchronized odds rows.

## Real Validation Run (this pass)

Command:

- `Rscript scripts/run_live_loop.R --once --date=2026-02-28`

Result:

- PASS
- `output/live_latest.html` written
- `output/live_loop_latest.log` written
- cycle summary (from console/log):
  - `score_live_elapsed_sec ~ 3.87`
  - `render_elapsed_sec ~ 2.00`
  - `cycle_total_elapsed_sec ~ 5.87`
  - `fast_exit_no_live=TRUE` (no in-progress games; fast-exit before heavy context build)

This snapshot had `live_rows=0`, so the live page correctly rendered the empty-state message with timing/diagnostic panels still present.

## Tests Added

- `tests/testthat/test-live-loop.R`
  - one-shot overwrite behavior (stubbed scorer/renderer)
  - renderer smoke test for timing/skew panels
  - projection-only fallback assertion when parity suppression triggers
- `tests/testthat/test-live-math-renderer.R`
  - parity gate suppression test for untrusted/stale live rows

## Validation Commands (this pass)

- `Rscript -e "testthat::test_file('tests/testthat/test-live-loop.R', reporter='summary')"` -> PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-live-math-renderer.R', reporter='summary')"` -> PASS
- `Rscript scripts/run_live_loop.R --once --date=2026-02-28` -> PASS

## Notes / Remaining Truthful Limits

- Live latency remains bounded by real feed age + scoring runtime. The live loop removes postgame/evaluation overhead, but upstream feed freshness can still dominate.
- On no-live slates, the large runtime improvement is primarily the deterministic fast-exit path; on active live slates, the bounded heavy-context cache reduces repeated setup work while live feeds remain fresh-fetched.
- Team-market live rows may still be absent when the primary feed degrades and ESPN fallback has no usable odds for the active snapshot (truthfully shown as empty rows).
