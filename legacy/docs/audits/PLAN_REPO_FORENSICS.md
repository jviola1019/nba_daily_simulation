# Plan: Repository Structure, Duplication, and Dead-Path Forensics

Date: 2026-03-06  
Agent: 1

## Goal

Build a decision-complete map of duplicate logic, dead paths, and semantic drift that can produce skew recurrence.

## Scope Map

- Entrypoints: `run_day.R`, `scripts/run_live_loop.R`, `scripts/evaluate_model.R`
- Core model path: `NBAsimulation.R`
- Policy path: `R/publish_policy.R`
- Eval path: `R/daily_eval_contract.R`, `R/postgame_accuracy.R`, `scripts/evaluate_model.R`
- Renderer path: `NBAmarket.R`
- Ingestion path: `R/prop_odds_api.R`

## Findings To Gather

1. All probability columns and their semantic meaning by file (`prob_over`, `prob_over_cal`, `blended_prob_over`, `prob_over_recal`, `model_prob`, `p_blended`, `p_model_cal`).
2. All transform application points (devig, shrink, side-bias, gating cal, slope cal).
3. All late refresh/overlay entry points and idempotence guarantees.
4. All places where policy fields are consumed for UI state.
5. Dead readers/writers that still reference legacy semantics.

## Hypotheses To Verify

- Same transform is applied twice in some branches.
- Team and prop branches use inconsistent published probability definitions.
- Legacy/diagnostic columns are still used by production summaries.
- Live and pregame branches diverge in semantics in non-obvious ways.

## Required Outputs

1. `probability_lineage_catalog.csv` (symbol, producer, consumer, semantics).
2. `transform_call_graph.md` (ordered transform chain per domain).
3. `dead_path_inventory.md` (callable but deprecated paths + removal plan).

## Tests To Add

- Applied-once assertions for side-bias and calibration in both pregame and live paths.
- Semantic contract tests for published probability consumers (eval + HTML + recommendations).
- No-legacy-column test for production headline metrics.

## Risks / Rollback

- Removing duplicate paths may affect historical dashboards.  
- Use feature-flagged deprecation and parity snapshots prior to deletion.

