# Agent 9 Plan: Regression and Monitoring Lock-In

## Regression Coverage
1. Published probability contract and lineage determinism (`test-probability-contract.R`).
2. Policy immutability (`test-policy-immutability.R`).
3. Existing skew/team/eval/policy/live separation suites remain mandatory.
4. Cleanup manifest validity (`test-cleanup-manifest.R`) for active-surface control.

## Monitoring Outputs (Deterministic)
1. Row-level `lineage_hash` and contract fallback counts.
2. Provenance hashes in run metadata for snapshot/backtest/calibration/pipeline identity.
3. Existing skew and team diagnostics under `output/audit_*_latest.csv`.

## Alert Conditions
1. Contract fallback spikes unexpectedly.
2. Policy immutability assertion fails.
3. Team tail/skew diagnostics breach configured severe thresholds across consecutive runs.

## Acceptance
1. Recurrence paths convert to failing tests or explicit deterministic alerts.

