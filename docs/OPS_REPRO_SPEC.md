# Operations & Reproducibility Specification

**Date**: 2026-02-16
**Scope**: Serve mode, date rollover, bounded caching, run reproducibility

---

## Run Modes

### 1. Single Run (CLI)

```bash
Rscript run_day.R [YYYY-MM-DD]
```

- Runs simulation for specified date (or auto-detected active slate)
- Outputs: `output/nba_latest.html`, `output/full_results_latest.rds`
- No HTTP server, no polling

### 2. Watch Mode (CLI)

```bash
Rscript run_day.R --watch [YYYY-MM-DD]
```

- Polls at `WATCH_POLL_SECONDS_DEFAULT=120` intervals
- Re-runs simulation each cycle
- Exits when no active games remain (or max cycles reached)
- Config: `WATCH_MAX_CYCLES_DEFAULT=0` (0 = unlimited)

### 3. Always-On Serve Mode (HTTP)

```bash
Rscript scripts/run_always_on_site.R [--host=0.0.0.0] [--port=8080]
```

- Starts httpuv server
- Primes initial snapshot
- Schedules continuous updates via `later::later()`
- Serves JSON endpoints + HTML shell
- Adaptive poll interval with exponential backoff on failure

---

## Date Rollover Logic

### Active Slate Date Resolution

Function: `get_active_slate_date_et()` in `R/nba_utils.R`

```
1. Get current time in TIMEZONE (default America/New_York)
2. If current hour < DEFAULT_RUN_DATE_CUTOFF_HOUR (6 AM):
   - Use yesterday's date
3. Else:
   - Use today's date
4. Check if ESPN reports all games Final for that date:
   - If all Final AND hour >= cutoff: advance to next day
   - If games still in progress: keep current date
```

### Timezone Configuration

| Config | Default | Description |
|--------|---------|-------------|
| `TIMEZONE` | `"America/New_York"` | Primary timezone for date rollover |
| `DEFAULT_RUN_DATE_CUTOFF_HOUR` | `6` | Hour before which prior day is used |
| `TZ` (env var) | Falls back to `TIMEZONE` | Overrides config |

Supported values: Any valid `OlsonNames()` timezone. Common: `America/New_York`, `America/Chicago`, `America/Denver`, `America/Los_Angeles`.

### ESPN Game Completion Check

Function: `espn_all_games_final()` in `R/espn_scoreboard.R`

Returns TRUE only when all scheduled games for the date have status "Final". This prevents premature date rollover during late-running games (e.g., West Coast games ending after midnight ET).

---

## Bounded File Growth

### Output Files (Always-On Mode)

| File | Behavior | Growth |
|------|----------|--------|
| `latest_snapshot.json` | Overwritten each cycle | Bounded (1 file) |
| `latest_snapshot.rds` | Overwritten each cycle | Bounded (1 file) |
| `latest_snapshot_lkg.json` | Updated on QA pass | Bounded (1 file) |
| `latest_snapshot_lkg.rds` | Updated on QA pass | Bounded (1 file) |
| `latest_qa.json` | Overwritten each cycle | Bounded (1 file) |
| `latest_qa.rds` | Overwritten each cycle | Bounded (1 file) |
| `snapshot_history_*.json` | Appended, pruned | Bounded (`HISTORY_RETENTION=200`) |
| `snapshot_history_*.rds` | Appended, pruned | Bounded (`HISTORY_RETENTION=200`) |

### History Pruning

Implemented in `nba_write_snapshot_files()` (`always_on_site.R:699-708`):
```r
prune <- function(pattern) {
  files <- list.files(output_dir, pattern = pattern, full.names = TRUE)
  if (length(files) <= history_retention) return(invisible(NULL))
  files <- sort(files, decreasing = TRUE)
  old <- files[(history_retention + 1):length(files)]
  suppressWarnings(file.remove(old))
}
```

**Guarantee**: At most `2 * HISTORY_RETENTION` history files (JSON + RDS) at any time.

### Log Files (Unbounded — Monitoring Required)

| File | Purpose | Rotation |
|------|---------|----------|
| `run_logs/retraining_log.csv` | Retraining attempts | Manual |
| `run_logs/backfill_log.csv` | Backfill activity | Manual |
| `run_logs/feed_health_log.csv` | Source health events | Manual |
| `run_logs/integrity_audit_log.csv` | Integrity checks | Manual |

**Recommendation**: Add log rotation or size-based pruning for production deployments.

---

## Scheduler Details (Always-On)

### Update Loop

```
nba_schedule_updates() -> later::later(tick, 0.1)
  tick():
    1. nba_update_once() -> run_day.R -> publish snapshot
    2. If success: reset failure_count, use base interval
    3. If failure: increment failure_count, apply backoff
    4. Schedule next tick with computed delay
```

### Delay Computation

Function: `nba_compute_delay_sec()` (`always_on_site.R:856-868`)

| Parameter | Source | Default |
|-----------|--------|---------|
| Base interval | `recommended_poll_seconds` from snapshot | 300s (pregame), 30s (live) |
| Jitter | `UPDATE_JITTER_PCT` env var | 10% |
| Backoff max | `UPDATE_BACKOFF_MAX` env var | 900s |
| Backoff formula | `base * 2^min(failure_count, 6)` | Exponential |

### Adaptive Polling

Server tells client recommended poll interval via `meta.recommended_poll_seconds`:
- Live games active: shorter interval (30-60s)
- Pre-game / post-game: longer interval (300s)

---

## Reproducibility

### Seed Control

```r
SEED <- 42L
set.seed(SEED)
```

R 4.5+ compatibility: `RNGversion("4.5.0")` called before seeding.

### Deterministic Paths

All output paths use deterministic naming:
- `output/nba_latest.html` (always same name)
- `output/full_results_latest.rds` (always same name)
- `data/cache/prop_lines_YYYY-MM-DD.rds` (date-stamped)

### Config Snapshot

All configuration parameters are defined in `config.R` with validation via `.validate_config()`. No hidden defaults.

---

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `ODDS_API_KEY` | (none) | The Odds API key |
| `TZ` | `America/New_York` | Override timezone |
| `ALWAYS_ON_HOST` | `127.0.0.1` | HTTP server bind address |
| `ALWAYS_ON_PORT` | `8080` | HTTP server port |
| `KEEP_HISTORY` | `FALSE` | Enable snapshot history |
| `HISTORY_RETENTION` | `200` | Max history files |
| `UPDATE_INTERVAL_PREGAME` | `300` | Pregame update interval (seconds) |
| `UPDATE_JITTER_PCT` | `0.10` | Jitter percentage for update interval |
| `UPDATE_BACKOFF_MAX` | `900` | Max backoff delay (seconds) |
| `RUN_DAY_SCRIPT` | `run_day.R` | Path to run_day script |
