# Audit: Always-Running Architecture (Workstream E)

**Date:** 2026-03-03

## Finding

The pregame and live paths are already well-unified. Both paths share `score_games_today()` as the core simulation engine, differing only in the `live_mode` flag. No refactoring was needed — this workstream documents the architecture and adds parity tests.

## Shared Core

| Component | Pregame | Live | Shared? |
|-----------|---------|------|---------|
| Simulation engine | `score_games_today(live_mode=FALSE)` | `score_games_today(live_mode=TRUE)` | Yes (same function) |
| Dynamic shrinkage | `effective_shrinkage` from `n_games` | `.live_median_n_games` → same formula | Yes |
| Gating calibration | `apply_gating_calibration_vector()` | Same function | Yes |
| EV formula | `(fair_prob * decimal_odds) - 1` | Same formula | Yes |
| Publish state machine | publish_policy.R | publish_policy.R | Yes |
| QA gates | always_on_site.R | always_on_site.R | Yes |

## Deployment Modes

### 1. Daily Pregame (`run_day.R`)
- Runs once per day via cron / Windows Task Scheduler
- Calls `score_games_today(live_mode = FALSE)`
- Produces `output/nba_latest.html`
- Triggers proactive recalibration if enough new resolved rows

### 2. Live Loop (`run_live_loop.R`)
- Background process: `Rscript scripts/run_live_loop.R --max_cycles=0`
- Calls `run_live_loop_once()` repeatedly with configurable cadence
- Heavy context cache (TTL = 900s) avoids redundant data loading
- Each cycle calls `score_games_today(live_mode = TRUE)`

### 3. Always-On HTTP Site (`scripts/run_always_on_site.R`)
- Plumber-based HTTP server serving latest snapshot
- Endpoints: `/latest`, `/accuracy`, `/qa`
- Last-known-good fallback on QA failure
- Host/port configurable via `ALWAYS_ON_HOST` / `ALWAYS_ON_PORT`

## Process Isolation

The shell-out architecture (pregame and live as separate R processes) is intentional:
- R is single-threaded; concurrent simulation would require complex parallelism
- Separate processes provide natural fault isolation
- Each process loads its own config, avoiding shared mutable state
- Crash in live loop does not affect pregame or HTTP server

## Parity Tests Added

File: `tests/testthat/test-pregame-live-parity.R`

| Test | Assertion |
|------|-----------|
| Dynamic shrinkage formula | Same `n_games` → same `effective_shrinkage` in both paths (tolerance 1e-6) |
| Gating calibration determinism | Same raw probability → same calibrated output (exact match) |
| EV formula consistency | Both paths use `(fair_prob * decimal_odds) - 1` |
| Points forced-identity | `GATING_CALIBRATION_FORCE_IDENTITY_STATS` includes "points" |

## Deployment Section in README

Added to README.md covering:
- Windows Task Scheduler setup for daily pregame
- Background process instructions for live loop
- Always-on site startup with host/port configuration
- Architecture rationale for process isolation
