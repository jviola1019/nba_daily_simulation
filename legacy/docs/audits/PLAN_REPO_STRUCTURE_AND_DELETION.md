# Agent 1 Plan: Repo Structure, Duplication, and Deletion Matrix

## Findings Collection
1. Build call graph for `run_day.R`, `scripts/run_live_loop.R`, `NBAsimulation.R`, `NBAmarket.R`, `scripts/evaluate_model.R`.
2. Identify duplicate transform/eval/render paths and wrapper overlap.
3. Build keep/consolidate/archive/delete matrix (`cleanup_manifest.csv`).

## Hypotheses
1. Probability transforms are duplicated across pregame/live/eval.
2. Historical audit scripts/docs create semantic drift and operator confusion.

## Tests
1. Contract tests for single semantics source (`test-probability-contract.R`).
2. Cleanup manifest schema/path tests (`test-cleanup-manifest.R`).

## Acceptance
1. Every active runtime path has a single owner.
2. Every non-active path is marked consolidate/archive/delete with justification.

