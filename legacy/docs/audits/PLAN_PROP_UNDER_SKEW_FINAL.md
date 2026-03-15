# Agent 3 Plan: Player Props Under-Skew Final Forensics

## Forensic Trace
raw sim -> calibration -> side-bias -> shrinkage -> post-shrink recal -> published prob -> EV -> filters -> render/eval.

## Root-Cause Hypotheses
1. Compounding adjustments (`side_bias`, `pending_shrinkage`, post-shrink recal).
2. Published-probability semantic drift across scorer/eval/postgame/render.
3. Side-specific ingestion/filter asymmetry by source/book/freshness.

## Implemented Lock
1. Authoritative player published probability = `prob_over_recal`.
2. Row-level fallback tracking:
   `published_prob_source_col`, `published_prob_fallback_used`.
3. Lineage fields:
   `p_raw_model`, `p_post_cal`, `p_post_side_bias`, `p_post_shrink`, `p_published`, `market_prob`, `ev_over`, `ev_under`, `lineage_hash`.

## Tests
1. Contract and lineage determinism tests (`test-probability-contract.R`).
2. Existing skew statistical suite (`test-skew-statistical.R`) remains authoritative.

## Fixed Definition
1. No deterministic contract/lineage violations.
2. Under-skew recurrence triggers CI and run-monitor alerts.

