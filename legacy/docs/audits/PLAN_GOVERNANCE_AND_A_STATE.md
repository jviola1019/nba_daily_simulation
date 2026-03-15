# Agent 2 Plan: Governance and Truthful A-State

## Findings Collection
1. Validate gate numerator/denominator and domain isolation in `R/publish_policy.R`.
2. Verify no downstream state mutation after policy output.
3. Verify HTML badges/flags match policy fields exactly.

## Implemented Guard
1. `assert_publish_policy_immutable(...)` added and called:
   - pre/post render in `run_day.R`
   - pre/post render in `scripts/run_live_loop.R`
   - inside `NBAmarket.R` render functions

## Tests
1. `tests/testthat/test-policy-immutability.R`
2. Existing publish-policy and live-domain tests remain mandatory.

## Acceptance
1. A/B/C determined only by policy.
2. Any mutation mismatch fails closed.

