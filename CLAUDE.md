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
- `LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC` (default `90`; scoped to heavy context loading only)
- `LIVE_PROP_LINE_SOURCES` (default `c("draftkings_scrape", "bettingpros_scrape", "rotowire_scrape")`; live-mode source priority)
- `LIVE_PROP_CACHE_TTL_SECONDS` (default `120`; shorter cache TTL for live prop lines)
- `FORM_HALFLIFE_GAMES` (default `12`; half-life for exponential form weighting)
- `GAME_PACE_SD` (default `0.03`; game-level pace factor SD for cross-player correlation)
- `THETA_ESTIMATION_METHOD` (default `"mle"`; `"mle"` uses MASS::theta.ml, `"mom"` uses method-of-moments)
- `EB_THETA_PSEUDOCOUNT` (default `10`; Empirical Bayes shrinkage strength toward league median theta)
- `CORRELATION_SHRINKAGE_METHOD` (default `"ledoit_wolf"`; `"linear"` for legacy ad-hoc shrinkage)
- `DEFAULT_CORR_PTS_REB` (default `0.15`; population-average pts-reb Spearman correlation)
- `DEFAULT_CORR_PTS_AST` (default `0.20`; population-average pts-ast Spearman correlation)
- `DEFAULT_CORR_REB_AST` (default `0.10`; population-average reb-ast Spearman correlation)
- `USE_EMPIRICAL_MINUTES_SD` (default `TRUE`; per-player minutes SD from game logs)
- `USE_POSITIONAL_OPPONENT_ADJ` (default `TRUE`; guard/wing/big opponent defense factors)
- `SLOPE_RECAL_ENABLE` (default `TRUE`; post-gating slope recalibration with safety guard)
- `SLOPE_RECAL_MAX_MEAN_SHIFT` (default `0.03`; per-stat safety threshold)

## Always-On Site

### Architecture
- Serves both pregame and live data from a single process
- Auto-detects live games via ESPN scoreboard (`espn_list_scores`)
- Pregame: runs `run_day.R` subprocess (process isolation)
- Live: runs `score_games_today(live_mode=TRUE)` in-process after pregame
- Pregame interval: 300s, Live interval: 30s (auto-adapts via `nba_recommended_poll_seconds()`)
- All governance/QA gates apply to both pregame and live snapshots

### Background Deployment (No Terminal Required)
```bash
scripts/start_site.bat              # Start in background
scripts/stop_site.bat               # Stop background process
scripts/deploy_windows_task.bat     # Auto-start on Windows logon
```

### Cloud Deployment (No Local Computer Required)
- Cloud VM (AWS EC2, Oracle Free Tier, DigitalOcean) with systemd service
- PaaS (Railway, Render) via Dockerfile
- See README.md "Cloud Hosting" section for full setup instructions

### Endpoints
- `http://127.0.0.1:8080/` — Live dashboard (dark sportsbook theme)
- `http://127.0.0.1:8080/props` — Player props JSON
- `http://127.0.0.1:8080/teams` — Team markets JSON
- `http://127.0.0.1:8080/live` — Live in-game JSON
- `http://127.0.0.1:8080/refresh` — Manual refresh trigger
- `http://127.0.0.1:8080/health` — Health check
- `http://127.0.0.1:8080/qa` — QA status
- `http://127.0.0.1:8080/accuracy` — Postgame accuracy

### Live Loop Timeout Architecture
- `setTimeLimit` is scoped to heavy context loading only (logs, injuries, rates, correlation matrix)
- Simulation runs without time limit — avoids "reached elapsed time limit" crashes
- `heavy_context_timeout_sec` parameter on `score_games_today()` controls the timeout
- "reached elapsed time limit" errors are classified as transient (auto-retry)

### Date Resolution (Slate Rollover)
- Both the always-on site and live loop use `get_active_slate_date_et()` to determine the active date
- The active date does NOT advance to the next day until ALL games on the prior slate are final
- This prevents missing late-night games (e.g., West Coast 10:30pm ET tip-offs)
- ESPN scoreboard is used to augment the Odds API schedule for live games that appear on a different UTC date
- Explicit `--date` CLI flag overrides auto-resolution
