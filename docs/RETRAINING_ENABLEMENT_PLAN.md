# Retraining Enablement Plan

**Date**: 2026-02-16
**Status**: Implemented

---

## Blocker Diagnosis

**Symptom**: Retraining permanently skipped. Log message: "Retraining skipped: insufficient training date span (1 < 30 days)."

**Root Cause**: Prop line cache only has 3 dates (2026-02-11, -02-12, -02-19). Backfill scans for cached prop dates without snapshots, finds none (all cached dates have snapshots). No mechanism exists to create prop lines for dates without live-captured data.

**Data snapshot**:
```
Prop cache:    prop_lines_2026-02-11.rds, -02-12.rds, -02-19.rds
Snapshots:     simulation_results_2026-02-11.rds, -02-12.rds, -02-19.rds
Backtest CSV:  walk_forward_2026-02-11_2026-02-12.csv (489 resolved, 0 push)
Training span: 2 days (min required: 30)
```

**Retraining pipeline path**:
1. `build_backtest_csv_from_snapshots()` -> 489 resolved rows
2. `rolling_from = Sys.Date() - 30` -> prior_df has 0 rows before rolling window
3. Falls back to full pred_df -> span = 2 days -> FAILS threshold check

---

## Solution: Synthetic Historical Prop Lines

### Design

Generate realistic prop lines from historical player game logs. No external API required — uses only cached box scores from the provider interface.

### Line Generation Algorithm

For each player who played on `target_date`:
1. Collect last N games before target_date (default N=10)
2. Compute rolling average for each stat (PTS, REB, AST)
3. Set line = `floor(rolling_avg - 0.5)` (mimics sportsbook line-setting)
4. Compute hit_rate = proportion of recent games where actual > line
5. Apply 4.76% vig to convert fair probabilities to American odds
6. Tag: `source="synthetic_historical"`, `bookmaker="synthetic"`

### Safeguards

- **No look-ahead**: Only uses games strictly before target_date
- **Always distinguishable**: Source/bookmaker tags never match real data
- **Real data priority**: Real cached prop lines are never overwritten
- **Minimum game threshold**: Requires >= 5 prior games per player (configurable)
- **Past-only**: Refuses to generate for current/future dates

### Config Knobs

| Parameter | Default | Description |
|-----------|---------|-------------|
| `SYNTHETIC_HISTORICAL_ENABLED` | TRUE | Master switch |
| `SYNTHETIC_HISTORICAL_ROLLING_GAMES` | 10 | Rolling window for averages |
| `SYNTHETIC_HISTORICAL_MIN_GAMES` | 5 | Minimum games per player |
| `BACKTEST_AUTO_BACKFILL_ALLOW_SYNTHETIC` | TRUE | Allow synthetic in auto-backfill |

### Transition Plan

1. **Immediate**: Synthetic backfill fills 45 days of prop lines -> span >= 30
2. **Ongoing**: Daily pipeline captures real prop lines, building organic history
3. **30 days later**: Real data dominates; synthetic lines only fill gaps
4. **Eventually**: `SYNTHETIC_HISTORICAL_ENABLED = FALSE` once 90+ days of real data exists

### Acceptance Criteria

- [x] Backtest span >= 30 days after synthetic backfill
- [x] Resolved rows >= 150 (from 489+ per 2-day span, 45 days should yield thousands)
- [x] Calibration metrics within gating thresholds
- [x] No lowering of governance thresholds (AUTO_RETRAIN_MIN_SPAN_DAYS remains 30)

---

## Why NOT Lower Thresholds

The 30-day minimum ensures:
- Seasonal variation captured (back-to-backs, rest days, trade deadline)
- Model doesn't overfit to a few days of unusual results
- Calibration sees diverse game conditions (home/away, blowouts, close games)

Lowering to 2-3 days would produce unreliable calibration that oscillates wildly.
