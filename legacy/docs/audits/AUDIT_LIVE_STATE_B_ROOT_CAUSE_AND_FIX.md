# Audit: Live State-B Root Cause And Fix

Date: 2026-03-06  
Scope: Live loop publish-state reliability.

## Baseline Evidence

From `output/live_loop_latest.log` (baseline run):

- `publish_state=B`
- `execution_enabled=FALSE`
- `execution_gate_reasons=Backtest rows too low (0 < 50) | Backtest resolved outcomes too low (0 < 25)`

## Root Cause

Live policy input used zeroed backtest metadata (`rows=0`, `resolved_rows=0`) rather than real latest walk-forward metadata.  
This triggered execution gates even when valid historical backtest artifacts existed.

## Fix Implemented

Updated `scripts/run_live_loop.R`:

- Added `.latest_walk_forward_file(...)` to deterministically select newest `walk_forward_*.csv`.
- Added `.live_latest_backtest_meta(...)` to build real policy metadata from that file.
- `.apply_live_publish_policy(...)` now passes this metadata into:
  - `evaluate_publish_policy(..., policy_scope="live")`

New transparency fields added to live results/meta/logging:

- `live_backtest_meta_source`
- `live_backtest_meta_message`
- `backtest_rows`, `backtest_resolved_rows`, `backtest_resolved_non_push`, `backtest_span_days`

## Governance Behavior

- Fail-closed is preserved:
  - If no walk-forward file exists or is unreadable, metadata source is explicit and policy can still output `B`.
- No threshold relaxation was introduced.
- `publish_policy.R` remains sole authority for `A/B/C`.

## Tests Added

- `tests/testthat/test-live-backtest-meta-source.R`
  - proves latest real walk-forward metadata is consumed
  - verifies `policy_scope="live"` call path
- `tests/testthat/test-live-loop.R`
  - validates live loop logs include domain execution and backtest-meta source diagnostics

## Result

Avoidable `State B` caused by artificial zero metadata is removed.  
Remaining `State B` outcomes are now due to genuine policy inputs (real coverage/backtest constraints), with explicit reasons.
