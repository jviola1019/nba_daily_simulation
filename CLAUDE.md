# NBA Monte Carlo Site Contract

## Scope
Institutional NBA Monte Carlo pipeline with:
- daily run mode (`run_day.R`)
- always-on website mode (`scripts/run_always_on_site.R`)
- latest snapshot publishing with QA gates (`R/always_on_site.R`)

## Non-Negotiable Product Rules

### 1) Date Rollover (America/Chicago)
- Default timezone is `America/Chicago`.
- Active slate date must not roll to next day until prior slate is Final.
- Fallback behavior (only if game-final status is unavailable): cutoff-hour logic via `DEFAULT_RUN_DATE_CUTOFF_HOUR`.

### 2) Always-On Update Model
- Service updates continuously (pregame + live cadence).
- Latest artifacts are overwritten by default:
  - `output/latest_snapshot.json`
  - `output/latest_snapshot.rds`
  - `output/latest_snapshot_lkg.json`
  - `output/latest_snapshot_lkg.rds`
  - `output/latest_qa.json`
  - `output/latest_qa.rds`
- History is opt-in only:
  - `KEEP_HISTORY=TRUE`
  - bounded by `HISTORY_RETENTION`.

### 3) UI ID Policy
- Never display internal IDs in user-facing UI:
  - `game_id`, `event_id`, `player_id`, `team_id`
- Display labels only:
  - player name, team, matchup, market descriptors.

### 4) Simple vs Analytical Views
- Every market panel supports:
  - `Simple` view (default): core decision columns.
  - `Analytical` view: expanded diagnostics/calibration fields.
- View state persists client-side (`localStorage`).

### 5) QA Hard-Fail Rules
- Snapshot publish/recommendations must hard-fail on:
  - probability bounds violations (`0 <= p <= 1`)
  - positive American odds rendered without `+`
  - EV recompute mismatch over tolerance
  - freshness incoherence (`is_stale=FALSE` but missing/unparseable `last_update_utc`)
  - domain isolation breach (team-domain degrade poisoning global state C while props domain healthy)
- On QA fail:
  - keep serving last-known-good snapshot
  - block recommendations.

### 6) Injury Refresh
- Injury source: Sleeper (+ cache).
- In always-on mode, force injury recheck cadence by `ALWAYS_ON_INJURY_REFRESH_MINUTES`.
- Injury status is surfaced in player-prop rows.

## Core Commands

### Run full tests
```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

### Run daily simulation
```bash
Rscript run_day.R
Rscript run_day.R <YYYY-MM-DD>
```

### Start always-on site
```bash
Rscript scripts/run_always_on_site.R
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080
```

## Key Environment Variables
- `TZ` (default inherits `TIMEZONE` from `config.R`)
- `UPDATE_INTERVAL_PREGAME`
- `UPDATE_INTERVAL_LIVE`
- `UPDATE_JITTER_PCT`
- `UPDATE_BACKOFF_MAX`
- `KEEP_HISTORY`
- `HISTORY_RETENTION`
- `ALWAYS_ON_HOST`
- `ALWAYS_ON_PORT`
- `ODDS_API_KEY`
- `NBA_TEST_REF_DATE` (tests only; must be `< Sys.Date()`)
