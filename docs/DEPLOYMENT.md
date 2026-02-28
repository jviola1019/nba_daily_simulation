# Deployment (Daily Site + Lightweight Live Loop)

## Modes

- Daily main-site job: `Rscript run_day.R <YYYY-MM-DD>`
  - Generates `output/nba_latest.html`
  - Refreshes cumulative Overall Accuracy + evaluation artifacts daily (`output/eval_latest.json`)
  - Applies governance (`publish_policy.R`) and fail-closed execution/staking logic
  - Standard daily mode keeps heavy live simulation off by default (`LIVE_IN_GAME_ENABLE_STANDARD_RUNS=FALSE`)
- Lightweight live loop: `Rscript scripts/run_live_loop.R`
  - Generates `output/live_latest.html`
  - Runs live scoring/render only
  - Skips backtest/postgame/evaluation heavy steps

## Prerequisites

- R 4.0+
- Required packages installed via `Rscript R/install_deps.R`
- Environment variables / `.env`:
  - `ODDS_API_KEY` (events/props/team markets where available)
  - `BALLDONTLIE_API_KEY` (optional fallback historical provider)
- Network access for real feeds (BettingPros scrape / ESPN / Sleeper / provider chain)

## Daily Main-Site Job (Recommended)

Command:

```bash
Rscript run_day.R
```

Notes:

- `run_day.R` now always runs the daily evaluation contract and writes:
  - `output/eval_latest.json`
  - `output/eval_latest/` (overall)
  - `output/eval_latest/player_props/`
  - `output/eval_latest/team_markets/`
- The Overall Accuracy panel in `output/nba_latest.html` shows an evaluation freshness stamp (timestamp + evaluated window + latest resolved archive date).
- On no-game days, evaluation still refreshes from the resolved archive/backtest window.

### Windows Task Scheduler (daily)

Program/script:

```text
Rscript.exe
```

Arguments:

```text
C:\Users\jviol\Downloads\nba\run_day.R
```

Start in:

```text
C:\Users\jviol\Downloads\nba
```

Recommended:

1. Run once after local day rollover (after games resolve).
2. Enable restart on failure.
3. Capture stdout/stderr to your scheduler log.

### Linux systemd timer (daily)

Service (`/etc/systemd/system/nba-daily.service`):

```ini
[Unit]
Description=NBA daily site generation (governed)

[Service]
Type=oneshot
WorkingDirectory=/opt/nba
Environment=TZ=America/Chicago
ExecStart=/usr/bin/Rscript /opt/nba/run_day.R
```

Timer (`/etc/systemd/system/nba-daily.timer`):

```ini
[Unit]
Description=Run NBA daily site generation once per day

[Timer]
OnCalendar=*-*-* 06:10:00
Persistent=true

[Install]
WantedBy=timers.target
```

## Lightweight Live Loop (Continuous)

Command:

```bash
Rscript scripts/run_live_loop.R --interval=60 --max_cycles=0
```

Outputs (overwrite-only):

- `output/live_latest.html`
- `output/live_loop_latest.log`

Behavior:

- Uses live scoring path (`score_games_today(..., live_mode=TRUE)`)
- Forces live-only scoring scope (`only_live_games=TRUE`) so pregame rows are not scored in the live loop
- Disables slate rollover (`allow_rollover=FALSE`) for live-mode truthfulness
- Skips:
  - backtest CSV rebuild
  - `evaluate_model`
  - postgame accuracy processing
- Renders timing and freshness split (feed age vs pipeline latency) plus live skew diagnostics
- Applies parity gate for actionable live odds:
  - player props must be fresh + DraftKings-aligned + synchronized live boxscore
  - team markets must be fresh + ESPN/DraftKings-aligned
- If parity cannot be maintained, odds rows are suppressed and the live page falls back to projection-only panels (team/player projected finals)
- Writes explicit loop telemetry to `output/live_loop_latest.log`:
  - `scoring_scope=only_live_games`
  - `fast_exit_no_live=TRUE/FALSE`
  - `heavy_context_cache_hit`
  - timing per cycle

Latency notes (important):

- On **no-live slates**, the major speed gain comes from the **fast-exit path** (`No in-progress games ...`) before heavy simulation context is built.
- On **active live slates**, the loop still fetches fresh live markets/box scores each cycle, but it can reuse bounded in-process heavy context (historical logs/rates/correlation) to reduce repeated setup overhead.
- The heavy-context cache is bounded and in-memory only (`LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS`, default 900s). It does not cache live odds/lines or outcomes.

### One-shot validation / smoke test

```bash
Rscript scripts/run_live_loop.R --once
```

Check:

- `output/live_latest.html` renders and refresh timestamp updates
- `output/live_loop_latest.log` is overwritten (not appended) and includes timing fields
- `fast_exit_no_live=TRUE` is expected when there are no in-progress games

### Linux systemd service (continuous)

Service (`/etc/systemd/system/nba-live-loop.service`):

```ini
[Unit]
Description=NBA lightweight live in-game loop
After=network-online.target

[Service]
Type=simple
WorkingDirectory=/opt/nba
Environment=TZ=America/Chicago
ExecStart=/usr/bin/Rscript /opt/nba/scripts/run_live_loop.R --interval=60 --max_cycles=0
Restart=always
RestartSec=5
```

Enable:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now nba-live-loop.service
```

## Serving the Website

Static-host option (recommended simplicity):

- Serve `output/` via nginx or any static server.
- Main site: `output/nba_latest.html`
- Live page: `output/live_latest.html`
- Keep both pages available in production:
  - `/` or `/nba_latest.html` -> governed daily main site (pregame + resolved analytics)
  - `/live` or `/live_latest.html` -> lightweight unresolved live in-game view

nginx example:

```nginx
server {
  listen 80;
  server_name _;
  root /opt/nba/output;

  location = / {
    try_files /nba_latest.html =404;
  }

  location = /live {
    try_files /live_latest.html =404;
  }
}
```

Existing always-on app option:

- `Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080`
- This remains available, but the new lightweight live loop is the lower-latency option for live-only refreshes.

## Automation Quickstart (Daily + Live)

Daily job (once per day):

```bash
Rscript run_day.R
```

Continuous live loop (during game windows):

```bash
Rscript scripts/run_live_loop.R --interval=60 --max_cycles=0
```

Operational split:

1. `run_day.R` drives pregame recommendations, governance badge/state, backtest refresh, and Overall Accuracy evaluation artifacts.
2. `scripts/run_live_loop.R` drives unresolved in-game monitoring only and must not be used to replace daily evaluation/statistics updates.

## Security / Ops Practices

1. Keep API keys in environment variables or `.env`; never commit secrets.
2. Use scheduler/service restarts and external health checks (file timestamps or HTTP probe).
3. Keep overwrite-only mode as default; only enable bounded history retention via env vars.
4. Monitor `output/live_loop_latest.log`, `run_logs/audit_context_latest.txt`, and `run_logs/feed_health_log.csv`.
5. If governance returns non-`A`, do not force execution; the site must remain truthful with execution disabled.

## Historical Runs (Backfill / QA)

- Explicit historical runs now default to **strict no-rollover** behavior:

```bash
Rscript run_day.R 2026-02-19
```

- This preserves the requested date for QA/backtesting-style replays and still refreshes daily evaluation artifacts for that run date.
- To intentionally restore legacy forward-roll behavior for a historical replay, use:

```bash
Rscript run_day.R 2026-02-19 --allow_rollover
```
