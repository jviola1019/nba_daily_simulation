# Plan: Team Market 0/1 Extreme Probability Forensics

Date: 2026-03-06  
Agent: 4

## Goal

Identify and eliminate transform-path defects that push team market probabilities toward 0 or 1.

## Probability Chain To Trace

`team model raw` -> `market implied/devig` -> `max gap cap` -> `shrink/blend` -> `published team probability` -> `EV/stake` -> `eval/render`.

## Inspection Targets

- `NBAsimulation.R::score_team_markets`
- live team-market branch in `NBAsimulation.R`
- team ingestion/fallback in `R/prop_odds_api.R`
- semantics in `scripts/evaluate_model.R` and `R/postgame_accuracy.R`

## Hypotheses To Verify

1. Duplicate gap/shrink application in pregame or live paths.
2. Incorrect published-probability column used in evaluation or renderer.
3. Malformed fallback odds produce extreme market priors.
4. Live deterministic guards leak into pregame paths.
5. Missing rows/denominator artifacts inflate observed extremes.

## Required Diagnostics

- Tail counts by stage:
  - `p < 0.01, <0.05, >0.95, >0.99`
- Tail counts by market type (`h2h`, `spreads`, `totals`, `team_totals`) and source/book.
- Calibration slope/intercept pre/post blend by market type.

## Tests To Add

- Tail sanity thresholds by market type on fixed fixtures.
- Published-probability semantics lock:
  - evaluation and renderer use `blended_prob_over` for team headline metrics.
- Finite and bounded probability invariants after every team transform stage.

## Risks / Rollback

- Cosmetic clipping would mask root cause and is disallowed.
- Fixes require evidence of transform-path error, not style-level suppression.

