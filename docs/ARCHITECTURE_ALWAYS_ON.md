# Always-On NBA Website Architecture

## Overview
The pipeline now supports an always-on website model:
1. Run simulation/governance cycle via `run_day.R`.
2. Build normalized website snapshot from latest results.
3. Run QA checks.
4. Publish snapshot only if QA passes, otherwise serve last-known-good.
5. Serve JSON endpoints + HTML shell continuously.

Core runtime module: `R/always_on_site.R`  
Server launcher: `scripts/run_always_on_site.R`  
Front-end shell: `reporting/always_on_site.html`

## Data Flow
1. `run_day.R` writes:
- `output/full_results_latest.rds`
- `output/nba_latest.html`
- latest logs/config artifacts

2. Snapshot builder reads `full_results_latest.rds` and produces:
- `output/latest_snapshot.json`
- `output/latest_snapshot.rds`
- `output/latest_snapshot_lkg.json`
- `output/latest_snapshot_lkg.rds`
- `output/latest_qa.json`
- `output/latest_qa.rds`

3. API server reads snapshot files and serves endpoints.

## Endpoints
- `GET /meta`
  - active slate metadata, publish state, provider health, backtest metrics, update loop state
- `GET /recs`
  - governed recommendation rows (shown only when execution + QA conditions are met in UI)
- `GET /props`
  - player props long-form rows (team/stat/book/stale/status filterable)
- `GET /teams`
  - team market rows + domain degradation metadata
- `GET /live`
  - live rows or explicit no-live message with next starts
- `GET /qa`
  - QA checks and pass/fail status
- `GET /health`
  - service health and snapshot source
- `GET /refresh`
  - manual immediate refresh trigger

## Update Loop Design
Scheduler function: `nba_schedule_updates(...)`

Cadence:
- Pregame interval: `UPDATE_INTERVAL_PREGAME` (default `300s`)
- Live interval: `UPDATE_INTERVAL_LIVE` (default `20s`)
- Jitter: `UPDATE_JITTER_PCT` (default `0.10`)
- Failure backoff cap: `UPDATE_BACKOFF_MAX` (default `900s`)

The loop:
1. Resolves active slate date (`get_active_slate_date_et()` when available).
2. Executes one run cycle (`run_day.R <date>`).
3. Rebuilds snapshot.
4. Applies QA gate.
5. Schedules next tick based on live state + jitter/backoff.

## QA Gate (Hard Conditions)
Checks include:
- Probability bounds on model/market probabilities
- Odds sign display integrity (`+` required for positive American odds)
- EV consistency (`displayed EV` vs recomputed EV, tolerance-based)
- Freshness coherence (`is_stale == FALSE` requires parseable `last_update_utc`)
- Domain isolation (team-market degradation must not poison healthy props path)

Publish policy:
- If QA passes: overwrite `latest_snapshot.*` and refresh LKG.
- If QA fails: keep existing LKG/served snapshot; update `latest_qa.*` only.

## Governance/Domain Isolation
- Team-market auth failures (e.g., repeated `401`) are represented as domain degradation.
- Team domain can be disabled while props remain publishable/research-safe.
- Publish state and retraining span pending status are surfaced in `/meta`.

## Rollover / Timezone
- `TZ` defaults to `America/New_York` (config + env aware).
- Active slate resolution uses completion-aware logic:
  - avoid day rollover until prior slate is complete.

## Runtime Controls
- `ALWAYS_ON_HOST` (default `127.0.0.1`)
- `ALWAYS_ON_PORT` (default `8080`)
- `RUN_DAY_SCRIPT` (default `run_day.R`)
- `TZ` (default `America/New_York`)
- `KEEP_HISTORY` (default `FALSE`)
- `HISTORY_RETENTION` (default `200`)

## File Growth Governance
Default (no growth):
- latest snapshot and QA files are overwritten in place.

Optional history mode:
- `KEEP_HISTORY=TRUE` enables `snapshot_history_*.json/.rds`
- retention trimming enforces `HISTORY_RETENTION`.

## Local Run Commands
1. Run tests:
```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```
2. Start always-on website:
```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080
```
3. Open:
`http://127.0.0.1:8080`
