# Under-Skew Improvement Areas (2026-02-28)

## Scope and Rules
- Data source: resolved real rows from `backtest/results/walk_forward_2026-01-04_2026-02-27.csv`.
- No synthetic lines/outcomes.
- No governance-threshold relaxation.
- No publish policy bypass.

## What the Current Audit Proves
Source files:
- `output/audit_ou_side_balance_latest.csv`
- `output/audit_ou_tests_latest.csv`
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_minutes_bucket_latest.csv`

Key measured facts:
- Points +EV under share is high: `67.44%` (`p < 1e-48`).
- Rebounds +EV under share is high: `59.03%` (`p < 1e-9`).
- Assists +EV under share is high: `59.90%` (`p < 1e-7`).
- Stale-line effect is real and material for points/rebounds:
  - points line-age OR `4.085`, `p < 1e-10`
  - rebounds line-age OR `1.848`, `p = 0.0044`
- Under-skew remains significant on fresh lines (`<=5m`) for all three stats, so stale lines are not the sole driver.
- Historical minute-context coverage in this audit window is effectively missing (`minutes bucket = missing`), which blocks low-minute/bench attribution from older rows.

## Improvement Areas (Prioritized)

### P1 — Preserve minute and side-bias diagnostics in resolved archive
Why:
- We cannot isolate low-minute/bench under-skew if these fields are dropped in walk-forward output.

Fix path:
- `R/backtest_archive.R`
  - Persist snapshot fields: `projected_minutes`, `side_bias_minutes_bucket`, `side_bias_shift_source`, `side_bias_shift_logit`, `side_bias_n`, `side_bias_guard_allow`, `side_bias_guard_reason`, `prob_over_model_for_blend_pre_side_bias`.
  - Keep schema deterministic with explicit NA fill for non-prop/team rows.

Validation:
- New extraction check confirmed on `2026-02-28` snapshot build:
  - `projected_minutes_non_missing=177`
  - `side_bias_shift_source_non_missing=177`
  - `side_bias_guard_allow_non_missing=177`

### P1 — Continue stale-line attenuation as a weighting input, not a synthetic probability override
Why:
- The audit shows high under skew in stale-age buckets (`>120m`).
- Fresh-only skew remains; stale attenuation should reduce stale-driven distortion without faking edge.

Fix path:
- `NBAsimulation.R` side-bias profile weighting via real line-age metadata.

Validation contract:
- Holdout guard remains strict per stat (`delta_logloss <= 0`, `delta_brier <= 0`, `delta_ev_imbalance <= 0`).
- No change to publish thresholds.

### P1 — Points/rebounds raw-rate side bias needs controlled exact-row A/B, not global shifts
Why:
- Fresh-line under skew persists, so root cause is not only staleness.
- `mean_model_minus_market_over` remains negative for points/rebounds in resolved rows.

Required protocol:
- Exact-row replay only (same rows, same outcomes) with controlled feature deltas.
- Candidate changes limited to points/rebounds raw-rate components (usage/pace/opponent/bench priors), with per-stat guard.
- Promote only if non-worsening CI on holdout and no EV imbalance regression.

### P2 — Source-quality stratification in under-skew diagnostics
Why:
- Most rows are from one scrape path; small fallback slices can distort conclusions.

Fix path:
- Keep attribution by `source + bookmaker + line_age` in audit outputs.
- Treat sparse slices as insufficient-n, not as tuning targets.

## Changes Applied in This Pass
- `R/backtest_archive.R`
  - Added archive persistence for minute and side-bias diagnostics.
  - Mapped `context_minutes_recent_mean` from `projected_minutes` when available for compatibility.
- `scripts/audit_over_under_skew.R`
  - Added minutes-bucket output: `output/audit_ou_minutes_bucket_latest.csv`.
  - Added minutes-context coverage stamp to markdown audit.

## Tests/Validation Run
- `Rscript -e "testthat::test_file('tests/testthat/test-simulation.R')"` PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-live-loop.R')"` PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-backtest-archive.R')"` PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-backtest-integrity.R')"` PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-professional-audit.R')"` PASS
- `Rscript scripts/audit_over_under_skew.R` PASS

## Immediate Next Gate to Close
- Rebuild/refresh walk-forward on upcoming run dates with the preserved minute/side-bias fields.
- Re-run under-skew A/B with minute buckets populated and keep only stat-level changes that pass the holdout guard.
