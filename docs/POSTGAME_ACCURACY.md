# Postgame Accuracy

## Purpose
Compute automated postgame accuracy after finals, publish results into latest artifacts, and surface diagnostics on the website without manual edits.

## Data Flow
1. `run_day.R` writes pregame projection snapshots for the active slate.
2. `R/postgame_accuracy.R` checks game-final status for that slate.
3. If all games are final, it joins projections to official box-score logs and computes metrics.
4. If games are not final, status is `pending` and metrics remain deferred.
5. Always-on snapshot exposes the result at `/accuracy` and in the `Postgame Accuracy` tab.

## Artifacts (latest overwrite)
- `output/projections/projections_latest.csv`
- `output/projections/team_projections_latest.csv`
- `output/projections/projections_context_latest.txt`
- `output/accuracy/accuracy_latest.csv`
- `output/accuracy/accuracy_summary_latest.csv`
- `output/accuracy/accuracy_context_latest.txt`

Optional date history is enabled only when `KEEP_HISTORY=TRUE`, bounded by `HISTORY_RETENTION`.

## Metrics
### Player props
- `MAE = mean(|actual - model_mean|)`
- `RMSE = sqrt(mean((actual - model_mean)^2))`
- interval coverage (`p10`..`p90`) hit rate
- if line/probability exists:
  - `Brier = mean((p_over - y_over)^2)`
  - `LogLoss = mean(-y*log(p) - (1-y)*log(1-p))`

### Team score
- team points MAE/RMSE
- worst misses by absolute error

## Low-Accuracy Trigger (configurable)
Defaults:
- `POSTGAME_TEAM_MAE_MAX=11.0`
- `POSTGAME_PLAYER_MAE_POINTS_MAX=6.5`
- `POSTGAME_PLAYER_MAE_REBOUNDS_MAX=3.0`
- `POSTGAME_PLAYER_MAE_ASSISTS_MAX=2.5`
- `POSTGAME_INTERVAL_COVERAGE_MIN=0.70`
- `POSTGAME_BRIER_MAX=0.27`
- `POSTGAME_LOGLOSS_MAX=0.70`

When breached, diagnostics section flags likely causes (join quality, stale data, minutes drift, variance calibration).

## Commands
Run standard pipeline:
```bash
Rscript run_day.R 2026-02-19
```

Resolve postgame explicitly:
```bash
Rscript scripts/postgame_accuracy.R --date=2026-02-19
```

Force resolve even when finals are not detected:
```bash
Rscript scripts/postgame_accuracy.R --date=2026-02-20 --force
```

## Website
- Always-on API: `GET /accuracy`
- HTML shell tab: `Postgame Accuracy`
- Static report (`output/nba_latest.html`) includes a `Postgame Accuracy` panel.
