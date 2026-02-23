# Runbook: Simulation + Always-On Website (24/7)

Date: 2026-02-18

## 1) Prerequisites

### Required
- R 4.x
- Packages: `testthat`, `dplyr`, `tibble`, `jsonlite`, `lubridate`, `httpuv`, `later`, `mvtnorm`, `MASS`
- `ODDS_API_KEY` set in environment or `.env`

### Timezone Rule
- Default timezone is `America/Chicago`.
- Active slate does not roll until prior-day games are Final (status-first rule).

## 2) Full Test Run

```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
Rscript scripts/audit_math.R --html=output/nba_latest.html
```

Optional exact historical reference date for test reproducibility:

```powershell
$env:NBA_TEST_REF_DATE = "2026-02-17"   # must be < system date
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
Remove-Item Env:NBA_TEST_REF_DATE
```

## 3) One-Off Simulation Run

Use an explicit historical date for deterministic backtest context:

```bash
Rscript run_day.R <YYYY-MM-DD>
```

Date behavior:
- no hardcoded "today" date in runtime logic.
- if requested slate has no games, pipeline rolls forward to next playable slate date.
- active league date remains current slate until completion rule passes.

Expected key outputs:
- `output/nba_latest.html`
- `output/full_results_latest.rds`
- `output/latest_snapshot.json`
- `output/latest_qa.json`
- `output/accuracy/accuracy_summary_latest.csv` (resolved when finals complete)
- `run_logs/audit_context_latest.txt`

Run postgame resolver directly (optional/manual trigger):

```bash
Rscript scripts/postgame_accuracy.R --date=<YYYY-MM-DD>
```

## 4) Start the Always-On Site

Standard:

```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080
```

Serve existing snapshot without priming:

```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080 --skip-prime
```

No scheduler (single refresh + serve):

```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080 --no-scheduler
```

## 5) Website + Endpoint Checks

- Site shell: `http://127.0.0.1:8080/`
- Meta: `http://127.0.0.1:8080/meta`
- Props: `http://127.0.0.1:8080/props`
- Teams: `http://127.0.0.1:8080/teams`
- Live: `http://127.0.0.1:8080/live`
- Accuracy: `http://127.0.0.1:8080/accuracy`
- QA: `http://127.0.0.1:8080/qa`
- Health: `http://127.0.0.1:8080/health`

## 6) 24/7 Operations Configuration

Recommended environment:

```powershell
$env:TZ = "America/Chicago"
$env:UPDATE_INTERVAL_PREGAME = "300"
$env:UPDATE_INTERVAL_LIVE = "20"
$env:UPDATE_JITTER_PCT = "0.10"
$env:UPDATE_BACKOFF_MAX = "900"
$env:ALWAYS_ON_INJURY_REFRESH_MINUTES = "30"
$env:PROP_MISSING_TIMESTAMP_FORCE_STALE = "FALSE"
$env:KEEP_HISTORY = "FALSE"
$env:HISTORY_RETENTION = "200"
Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080
```

## 7) Publish + QA Governance Behavior

### QA pass
- `latest_snapshot.*` overwritten
- `latest_snapshot_lkg.*` updated to same snapshot
- recommendations visible only if execution-enabled

### QA fail
- `latest_snapshot.*` not advanced
- last-known-good snapshot stays served
- recommendations blocked
- failures visible via `/qa` and site QA banner

## 8) File Growth Policy

Default (`KEEP_HISTORY=FALSE`):
- only latest snapshot/qa files are maintained (overwrite mode)

History mode (`KEEP_HISTORY=TRUE`):
- files written under `output/snapshot_history/`
- capped by `HISTORY_RETENTION`

## 9) Windows 24/7 Deployment Pattern

1. Register service in Task Scheduler (start at boot).
2. Command:
   `Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080`
3. Enable automatic restart on failure.
4. Monitor:
   - `/health` liveness
   - `/qa` integrity
   - `run_logs/feed_health_log.csv` for provider degradation.

## 10) Common Failure Cases

1. `ODDS_API_KEY` missing:
- Props/team feeds degrade; check `/qa` and provider health details in `/meta`.

2. Team market `401`:
- Team domain should degrade only; props publish path should remain isolated if healthy.

4. Provider timestamps missing (e.g., scrape sources):
- rows are flagged with `timestamp_missing=TRUE`.
- with `PROP_MISSING_TIMESTAMP_FORCE_STALE=FALSE` (default), staleness is age-based from fetch time.
- set `PROP_MISSING_TIMESTAMP_FORCE_STALE=TRUE` for stricter hard-stale behavior.

3. No games found:
- Verify active slate date and rollover status in `/meta`.
- League calendar may legitimately have no playable slate.

4. Postgame accuracy stays pending:
- Check `/accuracy` status and message (`pending` expected until all games are final).
- Re-run resolver after finals:
  `Rscript scripts/postgame_accuracy.R --date=<slate_date>`


