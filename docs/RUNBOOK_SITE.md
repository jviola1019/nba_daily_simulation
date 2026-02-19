# Always-On Site Runbook

**Date**: 2026-02-16

---

## Prerequisites

### R Packages (required)

```r
install.packages(c("tibble", "dplyr", "jsonlite", "httr", "lubridate",
                    "MASS", "mvtnorm", "Hmisc", "httpuv", "later"))
```

### R Packages (optional)

```r
install.packages(c("hoopR", "gt"))
```

### API Keys

Set in `.env` file (gitignored) or environment:

```
ODDS_API_KEY=your_key_here
```

---

## Quick Start

### Run Once (generate HTML report)

```bash
Rscript run_day.R
```

Output: `output/nba_latest.html`

### Run Once for Specific Date

```bash
Rscript run_day.R 2026-02-16
```

### Watch Mode (auto-refresh)

```bash
Rscript run_day.R --watch
```

Polls every 120 seconds. Exits when all games are Final.

### Start Always-On HTTP Server

```bash
Rscript scripts/run_always_on_site.R
```

Visit: `http://127.0.0.1:8080`

### Start with Custom Host/Port

```bash
Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=9090
```

### Start Without Initial Prime

```bash
Rscript scripts/run_always_on_site.R --skip-prime
```

Serves existing `output/latest_snapshot.json` immediately without running a fresh simulation.

### Start Without Scheduler

```bash
Rscript scripts/run_always_on_site.R --no_scheduler
```

Primes once and serves static data. No automatic updates.

---

## Configuration

### Key Config Knobs (config.R)

| Parameter | Default | Purpose |
|-----------|---------|---------|
| `SIMULATION_COUNT` | 10000 | Monte Carlo draws per player |
| `SHRINKAGE` | 0.60 | Model-market blend weight |
| `TIMEZONE` | `"America/New_York"` | Date rollover timezone |
| `DEFAULT_RUN_DATE_CUTOFF_HOUR` | 6 | Hour before which prior day is used |
| `INJURY_MODE` | `"sleeper"` | Injury data source |
| `PROP_LINE_SOURCES` | rotowire, dk, odds_api, csv, snapshot, synthetic | Prop source priority |
| `KELLY_FRACTION` | 0.125 | Fraction of Kelly criterion |
| `MAX_EDGE` | 0.10 | Maximum believable edge |
| `WATCH_POLL_SECONDS_DEFAULT` | 120 | Watch mode poll interval |

### Environment Variables

| Variable | Default | Purpose |
|----------|---------|---------|
| `ODDS_API_KEY` | (none) | Odds API authentication |
| `TZ` | `America/New_York` | Timezone override |
| `ALWAYS_ON_HOST` | `127.0.0.1` | Server bind address |
| `ALWAYS_ON_PORT` | `8080` | Server port |
| `KEEP_HISTORY` | `FALSE` | Enable snapshot history |
| `HISTORY_RETENTION` | `200` | Max history files |

---

## HTTP Endpoints

| Path | Method | Response |
|------|--------|----------|
| `/` | GET | HTML shell (always_on_site.html) |
| `/meta` | GET | Snapshot metadata (publish state, counts, providers) |
| `/recs` | GET | Best recommendations |
| `/props` | GET | Player props table |
| `/teams` | GET | Team markets table |
| `/live` | GET | Live in-game table |
| `/qa` | GET | QA check results |
| `/health` | GET | Server health (ok, snapshot source, timestamp) |
| `/refresh` | GET | Trigger manual refresh |

All JSON endpoints return `application/json; charset=utf-8`.

---

## Monitoring

### Server Console Output

On startup:
```
=================================================================
  NBA ALWAYS-ON WEBSITE
=================================================================
  Host:                 127.0.0.1
  Port:                 8080
  Output dir:           output
  Timezone:             America/New_York
  run_day script:       run_day.R
  KEEP_HISTORY:         FALSE
  HISTORY_RETENTION:    200
  Scheduler:            ON
  Skip prime:           NO
=================================================================
```

### Health Check

```bash
curl http://127.0.0.1:8080/health
```

Expected: `{"ok": true, "snapshot_source": "latest", "generated_utc": "2026-02-16T..."}`

### QA Check

```bash
curl http://127.0.0.1:8080/qa
```

Expected: `{"ok": true, "checks": [...], "failures": []}`

---

## Troubleshooting

### Server won't start

1. Check httpuv installed: `Rscript -e "library(httpuv)"`
2. Check port not in use: `netstat -ano | findstr :8080`
3. Check config.R loads without errors: `Rscript -e "source('config.R')"`

### QA failing

1. Check `/qa` endpoint for which checks fail
2. Common: stale prop lines (no fresh data for >2 hours)
3. Common: missing odds display sign (upstream rendering issue)
4. LKG data served automatically — no manual intervention required

### No games showing

1. Check active slate date: `curl http://127.0.0.1:8080/meta | jq .active_slate_date`
2. Verify ESPN API accessible
3. Check TIMEZONE setting matches your intent
4. Off-season: no games expected

### Stale data after hours

1. Check scheduler is running (no `--no_scheduler` flag)
2. Check `/meta` for `update_loop.failure_count`
3. If high failure count: backoff delays increasing. Trigger manual refresh via `/refresh`
4. Check run_day.R can execute standalone: `Rscript run_day.R`

---

## Production Considerations

1. **Bind to 0.0.0.0** for network access: `--host=0.0.0.0`
2. **Reverse proxy** (nginx/caddy) recommended for TLS and rate limiting
3. **Process manager** (systemd/pm2) for auto-restart on crash
4. **Log rotation**: `run_logs/` files grow unbounded; add external rotation
5. **Odds API quota**: Free tier = 500 req/month. Monitor usage via Odds API dashboard
6. **Memory**: R process grows with cached data. Restart periodically if needed
