# Audit: Team/Player Market Compatibility

Date: 2026-03-06  
Scope: Pregame + Live compatibility framework; governance-safe integration.

## Objective

Implement deterministic compatibility diagnostics between player props and team markets without changing EV/probability math, publish thresholds, or recommendation semantics.

## Implementation

New module:

- `R/market_compatibility.R::compute_market_compatibility(results, scope, as_of_date, backtest_df)`

Integrated in policy:

- `R/publish_policy.R::evaluate_publish_policy(...)` now executes compatibility checks for `policy_scope="pregame"` and `policy_scope="live"`.

Policy/result payload fields:

- `compatibility_rows`
- `compatibility_summary`
- `compatibility_report$game_metrics`
- `compatibility_report$side_mix_metrics`
- `compatibility_report$baseline_stats`
- `results$meta$compatibility_summary`

## Metrics Produced

Per-game compatibility metrics include:

- `team_points_projection_home/away`
- `team_points_from_player_sims_home/away`
- home/away deltas
- total consistency (`expected_total_points`, `market_total_line`, `delta_total_points`)
- spread/margin consistency (`expected_margin_home`, `market_spread_home`, `delta_spread_points`)
- player-points coverage ratios

Side-mix diagnostics include:

- `pos_ev_over_n`, `pos_ev_under_n`, `under_share`
- Wilson interval versus resolved-history baseline
- adaptive z-score diagnostics from recent resolved backtest rows

## Governance Routing

Hybrid mode (locked):

- Hard contradictions only (`critical` + `fail`) escalate into structural policy failures.
- Statistical drift rows are advisory-only (`warning`/`severe`) and do not force `State B/C`.
- Insufficient baseline history is explicit (`insufficient_history`) and non-failing.

This preserves fail-closed behavior for true incoherence while avoiding forced balancing.

## Determinism And Data Integrity

- No synthetic lines/outcomes introduced.
- Baselines use real resolved walk-forward rows only.
- Stable thresholds/config:
  - `COMPATIBILITY_LOOKBACK_DAYS=60`
  - `COMPATIBILITY_WARN_Z=2.5`
  - `COMPATIBILITY_SEVERE_Z=3.5`
  - `COMPATIBILITY_MIN_BASELINE_N=200`
  - `COMPATIBILITY_HARD_TOL=1e-6`

## Tests Added

- `tests/testthat/test-team-player-compatibility.R`
  - hard invariant coherence checks
  - advisory drift behavior
- `tests/testthat/test-publish-policy.R`
  - compatibility integration and policy-level behavior
- Rendering presence checks:
  - `tests/testthat/test-live-math-renderer.R`
  - `tests/testthat/test-latest-html-institutional-qa.R`

## What Was Intentionally Not Changed

- EV formulas
- implied probability/devig formulas
- calibration math
- publish thresholds
- recommendation inclusion logic
- source selection logic
