# Plan: Governance and Truthful State-A Verification

Date: 2026-03-06  
Agent: 2

## Goal

Prove `A/B/C` derives only from `R/publish_policy.R` and is semantically consistent across pregame/live and renderer outputs.

## Inspection Targets

- `R/publish_policy.R::evaluate_publish_policy`
- `run_day.R::validate_publish_readiness` and policy propagation
- `scripts/run_live_loop.R::.apply_live_publish_policy`
- `NBAmarket.R` state badge and execution flags rendering

## Findings To Gather

1. Exact coverage denominator/numerator and benchmark-book gates.
2. Shared-vs-domain gate routing for live policy (`policy_scope="live"`).
3. Team-domain degradation behavior under 401/fallback.
4. Exact mapping from policy fields to HTML badges and execution labels.

## Hypotheses To Verify

- False State B from mixed domain gate aggregation.
- Policy status correctly computed but renderer showing stale fields.
- No-data scenarios conflated with structural failures.

## Tests To Add

- Truth-table tests:
  - shared structural fail -> `C`
  - player pass/team fail -> live `A` with domain split
  - both fail no structural -> live `B`
  - healthy both -> `A`
- Renderer parity tests: badges and execution chips match `publish_policy`.
- Coverage denominator tests: live games excluded from pregame coverage.

## Risks / Rollback

- Gate routing changes can alter publish-state frequency.
- Protect with policy snapshot diffs and replay tests on historical dates.

