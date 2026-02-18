# RUNBOOK: Unblock Retraining + Publish Governance

## 0) Preconditions
- Run from repo root.
- Ensure provider credentials/env are set (Odds API, etc).
- Keep strict governance thresholds unchanged.

## 1) Backfill Historical Player Logs (player_box prerequisite)
```bash
Rscript R/data_backfill.R --start=2026-01-04 --end=2026-02-17 --provider=nba_official
```

## 2) Backfill Synthetic Historical Prop Lines (45-day bootstrap)
```bash
Rscript -e "source('config.R'); source('R/providers/provider_interface.R'); source('R/providers/provider_hoopr.R'); source('R/providers/provider_nba_official.R'); source('R/providers/provider_balldontlie.R'); source('R/providers/provider_synthetic_history.R'); backfill_synthetic_prop_lines(Sys.Date() - 45, Sys.Date() - 1)"
```

## 3) Rebuild Snapshot-Derived Backtest File
```bash
Rscript -e "options(nba_sim.show_config=FALSE); source('config.R'); source('NBAsimulation.R'); source('R/backtest_archive.R'); print(build_backtest_csv_from_snapshots(snapshot_dir=file.path('data','snapshots'), out_dir=file.path('backtest','results'), end_date=Sys.Date()-1))"
```

Expected:
- `resolved_non_push` meets governance minimum.
- `resolved_span_days >= 30`.

## 4) (Optional) Legacy Walk-Forward Script
```bash
Rscript backtest/walk_forward.R --start=2026-01-04 --end=2026-02-17
```

Use this only if you explicitly need rolling simulation generation from the legacy engine.

## 5) Run Full Test Suite
```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

## 6) Run Production-Day Pipeline
```bash
Rscript run_day.R 2026-02-19
```

## 7) Verify Publish State + Span + Retraining
- Confirm console summary includes:
  - `Publish state`
  - `Backtest CSV (... resolved_non_push; span=... days)`
  - `Retraining: SUCCESS` (or explicit skip reason)

Quick structured check:
```bash
Rscript -e "x <- read.csv('run_logs/retraining_log.csv', stringsAsFactors=FALSE); print(tail(x, 3))"
Rscript -e "f <- tail(list.files('backtest/results', pattern='^walk_forward_.*\\\\.csv$', full.names=TRUE), 1); bt <- read.csv(f, stringsAsFactors=FALSE); y <- as.numeric(bt[['actual_over']]); push <- if('actual_push' %in% names(bt)) as.integer(bt[['actual_push']]) else rep(NA_integer_, nrow(bt)); keep <- !is.na(y) & (is.na(push) | push != 1L); d <- as.Date(bt[['game_date']]); cat('file=', f, '\\nrows=', nrow(bt), '\\nresolved_non_push=', sum(keep), '\\nspan_days=', as.integer(max(d[keep], na.rm=TRUE)-min(d[keep], na.rm=TRUE)+1L), '\\n', sep='')"
```

## 8) Verify Team-Market Domain Health (scoped degradation)
```bash
Rscript -e "h <- read.csv('run_logs/feed_health_log.csv', stringsAsFactors=FALSE); print(tail(subset(h, component=='team_markets'), 10))"
```

If `status=auth_401_degraded`, team domain should be degraded/research-only without forcing global State C when player-props path is healthy.

## 9) Verify No File Growth (default overwrite mode)
```bash
Rscript -e "cat('latest_exists=', file.exists('run_logs/audit_context_latest.txt'), '\\n', sep=''); cat('history_count=', length(list.files('run_logs', pattern='^audit_context_\\\\d{8}_\\\\d{6}\\\\.txt$')), '\\n', sep='')"
Rscript -e "cat('html_latest_exists=', file.exists('output/nba_latest.html'), '\\n', sep=''); cat('html_latest_count=', length(list.files('output', pattern='^nba_latest\\\\.html$')), '\\n', sep='')"
```

Default behavior:
- `run_logs/audit_context_latest.txt` overwritten each run.
- `output/nba_latest.html` overwritten each run.
- Historical run-context files created only if `RUN_LOG_KEEP_HISTORY=TRUE`.
