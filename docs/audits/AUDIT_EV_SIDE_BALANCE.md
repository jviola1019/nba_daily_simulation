# EV Side Balance Audit (Player Props)

Date: 2026-02-24

## Objective

Audit whether the observed under-heavy +EV profile is a math bug or a real market/model effect, and implement resolved-only monitoring guardrails.

## What Was Implemented

### New resolved-only monitoring outputs (Overall Accuracy / cumulative backtest)

Added to `postgame_cumulative_from_backtest()` and rendered in `NBAmarket.R`:

- `Side Balance Monitor (Player Props)`
  - Rolling windows: 7D and 30D (resolved non-push rows only)
  - Positive-EV counts by side (`over` / `under`) and stat
  - Realized ROI by chosen side
  - Sample sizes and EV coverage counts

- `Side Calibration Slice (Player Props)`
  - Slices by:
    - chosen side (`over`/`under`)
    - stat type
    - source
    - bookmaker
  - Returns slope/intercept only when sample size threshold is met
  - Otherwise deterministic status label: `insufficient n (<N)`

## Data Integrity Rules Enforced

- Uses only resolved rows from walk-forward backtest CSV
- Pushes excluded
- No live-slate leakage into resolved panels
- Real odds/stakes only (coverage surfaced where missing)

## Real 30-Day Side Balance Snapshot (resolved backtest rows)

Current cumulative window from `backtest/results/walk_forward_2026-01-04_2026-02-23.csv`:

- Cumulative status: `cumulative`
- Resolved rows: `8897` (of `10808` total)

### 30D player-prop side monitor (resolved-only)

- `assists` (`n=1194`)
  - +EV over count: `148`
  - +EV under count: `255`
  - Realized over ROI (U): `+0.0806`
  - Realized under ROI (U): `-0.1225`

- `points` (`n=1773`)
  - +EV over count: `266`
  - +EV under count: `637`
  - Realized over ROI (U): `-0.0218`
  - Realized under ROI (U): `+0.0735`

- `rebounds` (`n=1673`)
  - +EV over count: `256`
  - +EV under count: `361`
  - Realized over ROI (U): `-0.1016`
  - Realized under ROI (U): `-0.0605`

## Interpretation

- The under-heavy +EV distribution is real in the resolved data and now monitored explicitly.
- It is not treated as a hardcoded/systematic assumption.
- Side performance is mixed by stat (e.g., points under positive, assists under negative in the displayed 30D sample), which is exactly why the new side-calibration and side-balance panels are required.

## Tests Added / Updated

- `tests/testthat/test-cumulative-accuracy.R`
  - Resolved-only side monitor output exists
  - Push rows excluded from side counts
  - Side count totals reconcile with resolved player-prop rows
  - Team-market quality outputs present and fallback-only blocker detected (mixed-domain fixture)

