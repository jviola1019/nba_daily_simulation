# Plan: Regression Suite and CI Hardening

Date: 2026-03-06  
Agent: 8

## Goal

Prevent skew/extremes regressions and policy-semantic drift.

## Mandatory Regression Areas

1. Transform-once guarantees for side-bias/calibration/shrink paths.
2. Published probability semantics:
   - props headline paths use `prob_over_recal`
   - team headline paths use `blended_prob_over`
3. Odds/EV symmetry checks.
4. Team tail sanity checks (extreme rates monitored, bounded, finite).
5. Policy truthfulness and renderer parity.
6. Rerun determinism in fixture/snapshot mode.
7. Live/pregame isolation guarantees.
8. Source fallback correctness and side completeness.

## CI Budgeting

- Fast tests always-on.
- Heavy statistical/integration checks behind `RUN_SLOW_TESTS=1`.
- Governance/math and semantic contract tests always-on.

## New Test Buckets To Add

- `test-probability-lineage-contract.R`
- `test-transform-idempotence.R`
- `test-team-tail-sanity.R`
- `test-rerun-determinism.R`

## Risks / Rollback

- CI runtime growth from heavy diagnostics.
- Use slow-test gating and fixed fixture sizes for reproducibility.

