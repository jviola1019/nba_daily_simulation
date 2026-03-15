# Audit: Runtime Efficiency (Workstream A)

**Date:** 2026-03-03

## Changes

### Phase Timing Telemetry
Added `proc.time()` instrumentation to `score_games_today()` in NBAsimulation.R at 6 phase boundaries:

| Phase | Description | Location |
|-------|-------------|----------|
| `schedule_load` | Load schedule + attach status + filter | ~L5084-5268 |
| `props_load` | Load prop lines for active events | ~L5272-5386 |
| `heavy_context` | Player logs, injuries, rates, correlation | ~L5387-5612 |
| `team_markets` | Load team markets (ESPN multi-source) | ~L5614-5650 |
| `prop_side_bias` | Build rolling side-bias profile | ~L5653-5677 |
| `simulation_loop` | Per-game simulation + scoring | ~L5680-end |

Timings are attached to the return value as `phase_times_sec` (named list) and logged via `log_info()`.

### Runtime Budget Test
Added to `tests/testthat/test-live-loop.R`: asserts `run_live_loop_once()` with stub scorer/renderer completes within 5s (framework overhead only, no network).

## How to Read Phase Timings

After running `Rscript run_day.R`, check log output for:
```
Phase timings (sec): schedule=X.XX props=X.XX heavy_ctx=X.XX team_mkts=X.XX side_bias=X.XX sim=X.XX total=X.XX
```

The `phase_times_sec` field is also available programmatically in the return value of `score_games_today()`.

## Architecture Note

`score_games_today()` is a ~1000-line monolithic function. Refactoring it into smaller modules was considered but deferred — the function is well-tested at integration level, and the risk-benefit ratio of a major restructure is not justified at this stage. Phase timing telemetry provides the diagnostic value without the refactoring risk.
