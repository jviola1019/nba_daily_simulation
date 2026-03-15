# Plan: Player Props Under-Skew Forensics

Date: 2026-03-06  
Agent: 3

## Goal

Trace and isolate the source(s) of recurring prop under-skew across reruns.

## Probability Chain To Trace

`sim raw` -> `prob_over` -> `prob_over_cal` -> `prob_over_model_for_blend` -> `side_bias adjusted` -> `market devig` -> `shrink/blend` -> `prob_over_recal` -> `EV/stake` -> `publish/eval/render`.

## Inspection Targets

- `NBAsimulation.R`:
  - `.build_prop_side_bias_profile`
  - `.apply_prop_side_bias_adjustment`
  - `apply_calibration`
  - shrink/blend/recalibration blocks
- `scripts/audit_over_under_skew.R`
- `scripts/evaluate_model.R`
- `R/postgame_accuracy.R`

## Hypotheses To Verify

1. Side-bias adjustment is asymmetric and/or applied more than once.
2. Calibration compresses overs near 0.5 without logloss gain.
3. Shrinkage weights are repeatedly applied in certain flows.
4. Side odds mapping errors exist in some sources/rows.
5. Source availability asymmetry yields under-heavy actionable rows.
6. Reruns reuse stale side-bias artifacts and compound shift.

## Required Diagnostics

- Stepwise distribution table by stat/source/book (`mean`, `sd`, `q01`, `q05`, `q95`, `q99`).
- +EV side counts and edge means by stat/source/book/freshness bucket.
- Per-step drift deltas on rerun replay for same date.

## Tests To Add

- Property tests: over/under odds symmetry and EV symmetry.
- Side-specific calibration curve checks by stat.
- Fisher/chi-square + bootstrap CI for +EV side imbalance.
- Blocked k-fold skew persistence by stat/source/book.
- Rerun replay test asserting no monotonic under drift for identical input snapshot.

## Risks / Rollback

- Disabling side-bias logic without evidence can worsen calibration.
- Any side-bias changes require out-of-sample non-worsening gates.

