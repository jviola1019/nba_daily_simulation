# Live vs Pregame Accuracy Evaluation
Date: 2026-03-03

## Status
Live prop logging enabled as of Sprint 12 (2026-03-03).
Data accumulation in progress — statistical comparison pending.

## Data Availability
- Live prop logging: ENABLED (LIVE_PROP_LOG_ENABLE=TRUE)
- Retention: 30 days (LIVE_PROP_LOG_RETENTION_DAYS=30)
- Log directory: run_logs/live_props/
- Current data: Awaiting accumulation

## Governance Parity Attestation
Both pregame and live paths apply:
- [x] Dynamic shrinkage (n_games-based + SHRINKAGE_STAT_OFFSET)
- [x] Gating calibration (apply_gating_calibration_vector with FORCE_IDENTITY_STATS)
- [x] Side-bias adjustment (same profile, same guards)
- [x] Slope recalibration (disabled in both paths)

Verified in NBAsimulation.R:
- Pregame: ~line 2847 (shrinkage), ~line 2900 (gating cal)
- Live: ~line 3950 (shrinkage), ~line 4000 (gating cal)

## Planned Analyses (once data accumulates)
1. Paired Brier comparison (live vs pregame for same prop)
2. Elapsed-time bucketing (accuracy by game progress)
3. Per-stat breakdown
4. Live odds parity impact assessment

## Conclusion
Infrastructure deployed. Statistical evaluation deferred until sufficient live data
accumulates (~1-2 weeks of operation).
