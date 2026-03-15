# Agent 7 Plan: Rerun Drift and State Integrity

## Findings Collection
1. Cache provenance and TTL usage.
2. Backtest/calibration artifact selection determinism.
3. Overwrite vs append behavior for latest artifacts.

## Implemented Provenance Fields
1. `input_snapshot_hash`
2. `calibration_artifact_hash`
3. `backtest_file_hash`
4. `cache_provenance`
5. `pipeline_version_hash`

## Tests
1. Existing no-growth/determinism tests plus forensic contract tests.
2. Policy immutability assertions prevent mixed-state mutation.

## Acceptance
1. Same snapshot inputs produce stable semantics and lineage.
2. Hidden-state recurrence paths are observable in metadata and logs.

