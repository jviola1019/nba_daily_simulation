# Plan: Source Integrity and Refresh Forensics

Date: 2026-03-06  
Agent: 6

## Goal

Verify ingestion and refresh logic does not introduce side/asymmetry bias or stale-row contamination.

## Inspection Targets

- `R/prop_odds_api.R`
- ingest/overlay helpers in `NBAsimulation.R`
- schedule and key reconciliation helpers in runtime utilities
- team-market fallback chain and health diagnostics

## Findings To Gather

1. Side completeness by source/book (over/under parity).
2. Event/player/team key-match rates and unresolved rates.
3. Duplicate row rates before and after refresh overlay.
4. Late-refresh idempotence and overwrite-only behavior.
5. Source fallback transitions with explicit reason codes.

## Hypotheses To Verify

- Usable under side is present when over side is absent in merged rows.
- Late refresh overlay can be applied twice under rerun/watch paths.
- Partial source rows survive filters and bias final +EV side mix.

## Tests To Add

- Side parity checks by source/book/date.
- Overlay idempotence tests (same refresh applied twice gives identical output).
- Duplicate-key invariant tests on canonical key.
- Source-health-to-rowset consistency tests (no contradictory status/rows).

## Risks / Rollback

- Stricter matching may reduce apparent coverage.
- Mitigate via explicit unmatched diagnostics and fallback transparency.

