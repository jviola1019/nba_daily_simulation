# Agent 4 Plan: Team-Market Extreme Skew Final Forensics

## Forensic Trace
team raw model -> gap constraints -> shrink toward market -> blended prob -> EV -> evaluation semantics -> HTML.

## Root-Cause Hypotheses
1. Tail inflation from transform sequencing or duplicated usage.
2. Fallback priors with malformed implied probabilities.
3. Semantic mismatch where non-published team probability is consumed.

## Implemented Lock
1. Authoritative team published probability = `blended_prob_over`.
2. Evaluation normalization uses contract resolver by domain.
3. Team rows receive the same lineage stamp and hash for stage-level diagnostics.

## Tests
1. Existing team sanity checks in simulation/eval suites.
2. Contract semantics checks in `test-forensic-regression-contracts.R` and `test-probability-contract.R`.

## Fixed Definition
1. Extreme tails attributable only to market/data context, not semantic drift.
2. Team semantics parity across scorer/eval/render enforced in CI.

