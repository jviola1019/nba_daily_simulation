# Runbook: Always-On NBA Site

## 0) Pick a Historical Run Date (<= Yesterday ET)
PowerShell:
```powershell
$target = (Get-Date).AddDays(-1).ToString("yyyy-MM-dd")
```

## 1) Run Full Test Suite
```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

Optional exact historical test date:
```powershell
$env:NBA_TEST_REF_DATE = "2026-02-17"
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
Remove-Item Env:NBA_TEST_REF_DATE
```

## 2) One-Off Daily Cycle (writes latest HTML + snapshot)
```bash
Rscript run_day.R <YYYY-MM-DD>
```

## 3) Start Always-On Server
Standard (with scheduler + initial prime):
```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080
```

Fast start using existing snapshot files:
```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080 --skip-prime
```

## 4) Configuration (Env Vars)
- `UPDATE_INTERVAL_PREGAME` default `300` seconds
- `UPDATE_INTERVAL_LIVE` default `20` seconds
- `UPDATE_JITTER_PCT` default `0.10`
- `UPDATE_BACKOFF_MAX` default `900`
- `KEEP_HISTORY` default `FALSE`
- `HISTORY_RETENTION` default `200`
- `ALWAYS_ON_HOST` default `127.0.0.1`
- `ALWAYS_ON_PORT` default `8080`
- `TZ` default `America/New_York`

Example:
```bash
set UPDATE_INTERVAL_PREGAME=420
set UPDATE_INTERVAL_LIVE=15
set KEEP_HISTORY=TRUE
set HISTORY_RETENTION=200
Rscript scripts/run_always_on_site.R
```

## 5) Endpoint Checks
- Meta:
```bash
curl http://127.0.0.1:8080/meta
```
- Props:
```bash
curl http://127.0.0.1:8080/props
```
- Teams:
```bash
curl http://127.0.0.1:8080/teams
```
- Live:
```bash
curl http://127.0.0.1:8080/live
```
- QA:
```bash
curl http://127.0.0.1:8080/qa
```

## 6) QA/Publish Validation
1. Verify `meta.publish_state` and `qa.ok`.
2. If `qa.ok == false`, confirm:
- `output/latest_qa.json` reflects failure checks.
- `output/latest_snapshot.json` timestamp remains at last-known-good.
3. For team market `401` degradation, confirm:
- `meta.team_market_domain_disabled == true`
- publish state is not forced to `C` when props path is healthy.

## 7) File Growth Governance
Default behavior should only maintain latest files:
- `output/latest_snapshot.json`
- `output/latest_snapshot.rds`
- `output/latest_snapshot_lkg.json`
- `output/latest_snapshot_lkg.rds`
- `output/latest_qa.json`
- `output/latest_qa.rds`

No `snapshot_history_*` files should appear unless `KEEP_HISTORY=TRUE`.

## 8) 24/7 Reliability Pattern (Windows)
1. Register `Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080` in Task Scheduler (start at boot).
2. Configure automatic restart on failure.
3. Keep `KEEP_HISTORY=FALSE` for latest-only overwrite mode.
4. Poll `/health` and `/qa`; alert if `qa.ok=false` or server unreachable.
