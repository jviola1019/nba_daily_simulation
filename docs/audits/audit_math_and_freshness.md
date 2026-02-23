# Audit: Math/Calibration/Staleness Hardening (Round 3)

Date: 2026-02-19  
Scope: end-to-end NBA pipeline (`run_day.R` -> `NBAsimulation.R` -> publish/HTML/always-on snapshot)

## 1) Executive Summary

Primary SEV1 root causes were confirmed and fixed:

1. Gating calibration was over-shifting probabilities upward (especially `points`), creating unrealistic over concentration and inflated +EV counts.
2. Retraining calibration used low-fidelity synthetic line outcomes by default, propagating synthetic-source bias into live execution probabilities.
3. Single-sided team markets were incorrectly normalized as if both sides existed, producing invalid `market_prob=1` artifacts.
4. Team market `model_prob` could be displayed as overconfident 0/1 despite missing opposite-side market context.
5. Fresh scrape rows without provider timestamps were being forced stale end-to-end, collapsing freshness realism.

No governance thresholds were relaxed.  
Post-fix behavior is materially more realistic and governance-safe, with explicit `timestamp_missing` lineage retained.

## 2) Evidence and Root Cause Details

### A) Player-prop overs/+EV concentration

Pre-change snapshot evidence (`output/full_results_latest.rds`):
- `prob_over_recal` mean: `0.5951`
- `ev_over > 0`: `1201 / 1239` (97.0%)
- `ev_under > 0`: `0 / 1239` (0.0%)

Root cause:
- `apply_gating_calibration_vector()` applied gating models without runtime shift guards.
- Existing gating models strongly compressed and upward-shifted probabilities.
- Example mapping from installed points calibrator (`gcal_logistic_points_20260104_20260211.rds`):
  - `0.05 -> 0.494`, `0.45 -> 0.562`, `0.95 -> 0.638` (non-discriminative, high intercept).

### B) Synthetic-source bias contaminating retraining

Backtest composition (`backtest/results/walk_forward_2026-01-04_2026-02-16.csv`):
- resolved non-push rows: `3750`
- by source:
  - `synthetic_historical`: `3721` rows, over-rate `0.6149`, binomial p-value vs 0.5 = `6.47e-45`
  - `csv`: `29` rows, over-rate `0.4483`, p-value `0.7111`

Interpretation:
- Retraining dominated by synthetic rows with statistically significant over-rate skew.
- That skew materially distorted gating calibrators for live usage.

### C) Team market no-vig bug on single-sided markets

Pre-change issue:
- If one side odds were missing (e.g., spread away side `NA`), group normalization treated available side as full denominator and yielded `market_prob=1`.

Root cause:
- No-vig normalization assumed paired sides were always present.

### D) Team model overconfidence display

Pre-change:
- Team `model_prob >= 0.99`: `16` rows
- Team `model_prob <= 0.01`: `16` rows

Root cause:
- Raw Monte Carlo indicator means were used directly in published `model_prob`, including contexts with missing market side.

### E) Timestamp-missing rows always stale (freshness realism defect)

Observed after Round 2:
- fresh scrape rows had near-zero `age_minutes` but `is_stale=TRUE` for all rows.
- root cause was dual forcing:
  - `NBAsimulation.R:.cohere_prop_line_metadata(..., force_missing_stale=TRUE)`
  - `NBAmarket.R` and `R/always_on_site.R` stale coherence OR'ed `timestamp_missing` into `is_stale` unconditionally.

Impact:
- stale classification became non-informative for scrape-based providers lacking native update timestamps.
- freshness summary could appear contradictory to operators without explicit `timestamp_missing` visibility.

## 3) Fixes Implemented

### 3.1 Gating calibration hardening (`R/gating_calibration.R`)

- Added runtime distribution-shift guard (`.gcal_guard_shift`) with configurable limits:
  - `GATING_CALIBRATION_MAX_MEAN_SHIFT`
  - `GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT`
  - `GATING_CALIBRATION_MIN_SPREAD_RATIO`
- Guard fallback defaults to raw pre-calibration probabilities:
  - `GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW=TRUE`
- Added identity support in calibrator prediction path.
- Added identity baseline fold evaluation during training.
- Enforced minimum CV logloss gain over identity before accepting a non-identity calibrator:
  - `GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT`
- Added controlled one-time-per-stat warning logs for guarded fallback.

### 3.2 Retraining source-quality filter (`run_day.R` + `R/gating_calibration.R`)

- Added low-fidelity source exclusion before calibrator retraining:
  - `GATING_CALIBRATION_EXCLUDE_SOURCES`
  - default: `synthetic_historical`, `synthetic`
- Propagated source-aware filtering into `fit_gating_calibration_models()` as defensive layer.

### 3.3 Single-sided market handling (`NBAsimulation.R`)

- For props and team markets:
  - If both sides are present: no-vig normalize as before.
  - If one side is missing: use raw implied probability (no forced normalization to 1).
  - Added `vig_unknown` flag for auditable lineage.

### 3.4 Team model probability regularization (`NBAsimulation.R`)

- Added `raw_model_prob` (auditable raw output).
- Published `model_prob` is now regularized relative to market by configurable cap:
  - `TEAM_MODEL_MARKET_MAX_GAP`
- For rows with missing odds/market context, published `model_prob` is set `NA` (no artificial 0/1 certainty).

### 3.5 Snapshot/UI consistency (`R/always_on_site.R`, `NBAmarket.R`)

- Team row mapping now carries:
  - `raw_model_prob`, `model_prob`, `blended_prob`, `vig_unknown`
- EV consistency QA now validates against `blended_prob` when present (execution probability), else `model_prob`.
- Added display labels for new auditable fields.

### 3.6 Timestamp-missing staleness policy fix (`config.R`, `NBAsimulation.R`, `NBAmarket.R`, `R/always_on_site.R`)

- Added config:
  - `PROP_MISSING_TIMESTAMP_FORCE_STALE` (default `FALSE`)
- Default behavior now:
  - keep `timestamp_missing=TRUE` for rows lacking provider timestamps
  - compute `is_stale` by age/TTL instead of forced stale
- Optional strict mode:
  - set `PROP_MISSING_TIMESTAMP_FORCE_STALE=TRUE` to force missing-timestamp rows stale.
- Renderer/snapshot coherence now preserves incoming `timestamp_missing` flags instead of recomputing solely from parseability.
- Data quality line now includes timestamp-missing counts for props/teams.

## 4) Quantitative Pre/Post Comparison

Baseline used: same slate pipeline context (`2026-02-19`) with identical governance thresholds.

### Player props (realism)

- `prob_over_recal` mean:
  - pre: `0.5951`
  - post: `0.4860`
- `ev_over > 0`:
  - pre: `1201 / 1239` (97.0%)
  - post: `183 / 1223` (15.0%)
- `ev_under > 0`:
  - pre: `0 / 1239` (0.0%)
  - post: `323 / 1223` (26.4%)
- mean edge (`prob_over_recal - market_prob_over`):
  - pre: strongly positive from guarded calibrator drift
  - post: `-0.0086` (balanced; no forced over tilt)

- staleness/timestamp coherence (Round 3):
  - `is_stale=TRUE`: `0 / 1223`
  - `timestamp_missing=TRUE`: `1223 / 1223` (expected for scrape source without native timestamp fields)
  - `last_update_utc` populated from fetch observation time for age tracking.

### Team markets

- published `model_prob >= 0.99`:
  - pre: `16`
  - post: `1` (bounded by market-gap cap; auditable via `raw_model_prob`)
- published `model_prob <= 0.01`:
  - pre: `16`
  - post: `1` (bounded by market-gap cap; auditable via `raw_model_prob`)
- `market_prob == 1` artifacts:
  - pre: present on single-sided rows
  - post: `0`
- single-sided example now:
  - `spreads home -120`: `market_prob=0.545`, `vig_unknown=TRUE` (correct)

### Publish/governance

- Post-fix run remained governance-strict and moved to research-only (`State B`) due calibration drift checks.
- No threshold was weakened; behavior reflects corrected probability chain and strict policy.

## 5) Leakage and Statistical Caveats

- No post-game leakage was introduced by fixes.
- Source-quality filtering explicitly prevents synthetic-line label dominance from silently contaminating live calibration.
- If real-source resolved rows are insufficient, retraining correctly skips (governance-preserving) rather than fitting unstable models.
- Existing backtest remains synthetic-heavy; this is now surfaced as a model-risk caveat, not hidden by calibration transforms.

## 6) Tests Added/Updated

- `tests/testthat/test-math-qc.R`
  - single-sided team market uses raw implied probability (`vig_unknown=TRUE`)
  - gating shift guard fallback behavior
  - synthetic-only calibration training exclusion
  - prop metadata coherence: timestamp-missing vs stale policy (`force_missing_stale` TRUE/FALSE)
- `tests/testthat/test-always-on-site.R`
  - staleness coherence respects `PROP_MISSING_TIMESTAMP_FORCE_STALE`
  - timestamp-missing preserved without forced stale in default mode
- Existing QA tests continue to pass (bounds, odds sign, market-prob coherence, freshness coherence, HTML schema safety).

## 7) Reproducible Verification Commands

```bash
Rscript run_day.R 2026-02-19
Rscript scripts/audit_math.R --html=output/nba_latest.html
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

Expected:
- no impossible odds->prob mappings,
- no single-sided `market_prob=1` artifacts,
- no published team `model_prob` pegs at 0/1,
- no extreme over-only +EV concentration from gating calibration drift,
- full tests passing with strict governance intact.
