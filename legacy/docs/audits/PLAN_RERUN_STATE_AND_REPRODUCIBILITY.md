# Plan: Rerun State, Cache, and Reproducibility Forensics

Date: 2026-03-06  
Agent: 7

## Goal

Eliminate hidden-state drift across repeated runs.

## Inspection Targets

- `run_day.R` artifact writing, historical backfill, snapshot handling
- `scripts/run_live_loop.R` heavy-context cache load/save TTL behavior
- calibration artifact index and selection logic
- output overwrite semantics (`full_results_latest.rds`, HTML outputs, logs)

## Findings To Gather

1. Deterministic file selection for walk-forward and calibration artifacts.
2. Cache keying and TTL behavior across reruns.
3. Any append-like behavior in HTML/log outputs.
4. Duplicate transform state persistence across cycles.

## Hypotheses To Verify

- Stale cache/artifact reuse compounds side-bias or shrinkage drift.
- Different backtest files are selected across equivalent reruns.
- Prior run state leaks into next run through partial in-memory contexts.

## Tests To Add

- Same-input repeated-run hash test on fixed snapshot.
- HTML single-document overwrite test.
- Cache hit/miss determinism tests with fixed TTL and inputs.
- Calibration artifact index timestamp/hash consistency assertions.

## Risks / Rollback

- Strict determinism can conflict with live source nondeterminism.
- Scope hard determinism to fixture/snapshot mode and enforce provenance logs in live mode.

