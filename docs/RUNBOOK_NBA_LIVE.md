# NBA Live Monte Carlo Runbook

## Prerequisites

1. Configure `.env` in repo root:

```env
ODDS_API_KEY=your_key
BALLDONTLIE_API_KEY=optional
```

2. Install dependencies/providers:

```bash
Rscript R/install_deps.R
```

## Commands

### Pregame (single latest output)

```bash
# Today
Rscript run_day.R

# Explicit date
Rscript run_day.R 2026-02-12
```

If no provider returns events for the requested date, run hard-stops with:
- `No events/schedule available for <date>. Hard stop.`

### Live Watch Mode

```bash
# Poll every 120s until no active games remain
Rscript run_day.R 2026-02-12 --watch --poll_seconds=120 --max_cycles=0

# One live cycle only
Rscript run_day.R 2026-02-12 --watch --poll_seconds=30 --max_cycles=1
```

### Live Watch With Explicit State Overrides

```bash
Rscript run_day.R 2026-02-12 --watch \
  --live_game_state=live_games.csv \
  --live_player_state=live_players.csv
```

`live_games.csv` minimum columns:
- `game_id` (or `event_id`)
- `home_score`
- `away_score`
- `period`
- `clock_display` (e.g. `05:23`) or `seconds_remaining`

Optional:
- `home_team`, `away_team`

`live_players.csv` minimum columns:
- `game_id` (recommended)
- `player_id` (or resolvable `player_name`)
- `current_points`
- `current_rebounds`
- `current_assists`
- `minutes_played`
- `status` (`active`, `out`, `inactive`)

## Outputs

All run artifacts overwrite in `output/`:
- `nba_latest.html`
- `full_results_latest.rds`
- `config_snapshot_latest.rds`
- `session_info_latest.txt`
- `debug_last.rds` (only when `validate_outputs()` fails)

## Validation and Safety Gates

Before HTML write, runtime validation checks:
- probabilities in `[0,1]`
- non-zero/finite odds
- finite EV/edge
- no duplicated market keys
- no `UNK` tokens in output tables

On failure:
- run stops
- debug snapshot written to `output/debug_last.rds`

## Testing

Run full suite:

```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

Run live-render specific checks only:

```bash
Rscript -e "testthat::test_file('tests/testthat/test-live-math-renderer.R', reporter='summary')"
```

## Backtest / Calibration Utilities

Walk-forward and calibrator tooling:
- `R/cv_walkforward.R`
- `R/calibration_fit.R`
- `R/calibration_apply.R`
- `R/metrics_eval.R`

Example:

```bash
Rscript scripts/demo_calibration.R
```
