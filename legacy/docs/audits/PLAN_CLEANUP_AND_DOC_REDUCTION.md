# Agent 10 Plan: Cleanup and Documentation Reduction

## Active Cleanup Mechanism
`docs/audits/cleanup_manifest.csv` now defines keep/consolidate/archive/delete intent for key paths and is validated in CI.

## Rules
1. Keep: active runtime, policy, scoring, eval, contract modules.
2. Consolidate: currently used but planned for merge into canonical pipeline.
3. Archive: historical provenance only, not operator-critical.
4. Delete: remove when no code/tests/README references remain.

## Verification
1. `test-cleanup-manifest.R` enforces schema and active path coherence.
2. Reference graph checks are required before physical deletion of any path.

## Acceptance
1. Active surface area stays small and semantically current.
2. Stale artifacts cannot silently re-enter production workflows.

