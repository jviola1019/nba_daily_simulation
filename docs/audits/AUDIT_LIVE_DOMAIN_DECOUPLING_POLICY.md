# Audit: Live Domain-Decoupling Policy

Date: 2026-03-06  
Scope: Live execution semantics for player props vs team markets.

## Objective

Allow live execution to remain enabled for healthy domains when another domain is degraded, without bypassing governance.

## Implementation

`R/publish_policy.R::evaluate_publish_policy(...)` now accepts:

- `policy_scope = c("pregame","live")` (default remains `pregame`)

When `policy_scope="live"` and `LIVE_POLICY_DECOUPLE_DOMAINS=TRUE`:

- shared structural checks are evaluated first;
- player-domain and team-domain execution gates are evaluated independently;
- outputs include:
  - `execution_enabled_player_props`
  - `execution_enabled_team_markets`
  - `domain_states` (`player_props`, `team_markets`, `overall`)
  - `domain_execution_gate_reasons_player_props`
  - `domain_execution_gate_reasons_team_markets`

## State Logic (Live)

- `State C`: any structural shared failure.
- `State A`: no structural failure and at least one domain executable.
- `State B`: no structural failure but zero executable domains.

This is domain-decoupled execution, not domain-decoupled structural integrity.

## Integration Points

- Pregame path: `run_day.R` calls policy with `policy_scope="pregame"`.
- Live path: `scripts/run_live_loop.R` calls policy with `policy_scope="live"`.
- Rendered visibility:
  - Live Governance panel shows overall state plus per-domain states/reasons.
  - Compatibility panels remain informational and policy-consistent.

## Tests Added

- `tests/testthat/test-live-policy-domain-decoupling.R`
  - verifies player domain can remain executable when team domain is blocked
  - verifies `State B` only when neither domain executable
- `tests/testthat/test-publish-policy.R`
  - extended for new policy fields and scope behavior
- `tests/testthat/test-live-loop.R`
  - validates live logs include per-domain execution signals

## What Was Not Changed

- No A/B/C threshold relaxation.
- No math/probability/EV formula changes.
- No recommendation algorithm changes.
- No source fabrication/synthetic fallback data.
