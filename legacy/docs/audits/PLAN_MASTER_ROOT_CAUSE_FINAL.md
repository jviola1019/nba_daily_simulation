# Final Root-Cause Sprint (Implemented Scope + Verification)

Date: 2026-03-06  
Owner: Quant Engineering / Production QA

## Objective
Eliminate recurring prop under-skew and team-market extreme skew by locking published-probability semantics, adding lineage/provenance, enforcing policy immutability, and hardening regression coverage.

## Implemented Workstreams
1. Published probability contract centralized in `R/probability_contract.R`.
2. Per-row lineage fields and `lineage_hash` added for prop/team/live scoring frames.
3. Runtime provenance hashes wired into pregame/live metadata:
   `input_snapshot_hash`, `calibration_artifact_hash`, `backtest_file_hash`, `cache_provenance`, `pipeline_version_hash`.
4. Policy immutability assertions enforced before/after render in pregame/live and within renderers.
5. Cleanup manifest added and consumed by CI tests.

## Close Criteria
1. Contract semantics and immutability tests pass.
2. Full test suite passes without regression failures.
3. Mandatory run/eval commands complete and outputs are policy-truthful.
4. Recurrence monitors remain available in deterministic artifacts.

