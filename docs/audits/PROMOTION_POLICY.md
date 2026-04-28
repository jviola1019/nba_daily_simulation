# Model Promotion Policy — Sprint 15+

## Sprint 16 CLV-Primary Rule 2'

Sprint 16 keeps Brier/logloss as non-inferiority diagnostics and makes
closing-line value the primary promotion metric.

| Rule | Metric | Threshold | Correction |
|---|---|---|---|
| 1 | Non-inferiority vs current Brier | BH-adjusted paired bootstrap CI upper <= 0 | BH + block bootstrap |
| 2 | CLV gate | mean CLV >= +100 bps over >= 500 picks; one-sided 95% lower CI > 0 | block bootstrap |
| 3 | Per-stat regression | no stat BH-adjusted CI upper > +0.002 | BH + block bootstrap |
| 4 | SGP-specific | joint_prob > book_implied on >= 60% of published SGPs; mean edge >= +150 bps | block bootstrap |
| 5 | Slice ROI secondary | pre-registered slices ROI > 0 at p_bh <= 0.05 | BH + block bootstrap |
| 6 | Honest default | if any gate fails, no promotion and no above-market claim | none |

All Sprint 16 p-value tables must expose `_bh` adjusted columns.
Promotion rows cite BH-adjusted p-values only. The report shows IID and
block-bootstrap CIs side by side; when they disagree, the block CI is
gate-primary. Diebold-Mariano uses the Harvey-Leybourne-Newbold
small-sample correction for `n < 150`, and McNemar uses Yates'
continuity correction for `25 <= b + c < 50`.

This document codifies the rules under which a challenger model may be
promoted to production against the current NegBin+copula+market-shrinkage
baseline. It is referenced by the shootout harness
(`scripts/run_model_shootout.R`), enforced at test time
(`tests/testthat/test-promotion-rules.R`), and frozen for the 2026 playoff
window.

## Pre-registration (immutability)

- The evaluation window and baseline artifacts are frozen in
  [`backtest/eval_windows_sprint15.json`](../../backtest/eval_windows_sprint15.json).
- The hash `source_csv.sha256` pins the exact walk-forward CSV used for
  evaluation. Changing the CSV changes the hash and invalidates the
  registration — the spec must be re-frozen under a new sprint tag.
- `folds.seed` (20260423) pins the fold construction. Re-running the
  shootout with this seed reproduces identical folds bit-for-bit.

## The four promotion rules

A challenger model is eligible for promotion to production **only if all
four rules below hold** on the pre-registered window.

### Rule 1 — Non-inferiority vs current baseline

The challenger's **overall weighted** Brier and logloss must satisfy:

```
delta_brier_vs_current   <= 0
delta_logloss_vs_current <= 0
```

with the one-sided upper bound of a 10,000-draw paired bootstrap 95%
confidence interval also `≤ 0`.

Rationale: no challenger replaces a working production model on point
estimates alone. The bootstrap CI protects against fold-specific flukes.

### Rule 2 — Above-market claim gate

The challenger's **overall weighted** Brier and logloss must satisfy:

```
delta_brier_vs_market   <= 0
delta_logloss_vs_market <= 0
```

with Diebold-Mariano (equal-predictive-ability) test agreement at
`alpha = 0.05` in the same direction. McNemar (paired directional
accuracy) is reported as a secondary signal.

Rationale: "model is more accurate than market" is a strong claim. It
ships only when two independent tests (paired bootstrap + DM) agree and
point estimates fall on the correct side of zero.

### Rule 3 — Per-stat regression guard

No individual stat may worsen by more than `+0.002` Brier (absolute)
versus the current baseline, unless the challenger produces a larger
offsetting gain on another stat AND the side-skew ratio (over-EV count
/ under-EV count) does not move further from 1.0.

Rationale: a "net-win" challenger that crushes a single stat is a hidden
regression. The guard blocks swapping a known problem for a new one.

### Rule 4 — Honest-result default

If no challenger clears rules 1–3, Sprint 15 publishes the shootout
results honestly and **defers promotion**. The current model stays in
production. No "above market" language ships in README, the site, or any
audit until a challenger passes rules 1 and 2 on the pre-registered
window.

## Harness outputs

The shootout harness (`scripts/run_model_shootout.R`) writes:

- `run_logs/model_shootout_<YYYYMMDD>_per_row.csv`
- `run_logs/model_shootout_<YYYYMMDD>_per_model.csv` — per (stat, model)
  Brier / logloss / ECE / cal_slope / directional_accuracy / BSS
- `run_logs/model_shootout_<YYYYMMDD>_comparisons.csv` — paired bootstrap
  CIs per (stat, challenger, baseline)
- `run_logs/model_shootout_<YYYYMMDD>_stat_tests.csv` — DM, McNemar, KS,
  Levene, permutation-uplift p-values
- `run_logs/model_shootout_<YYYYMMDD>_leaderboard.csv` — overall weighted
  leaderboard with deltas vs market and vs current
- `run_logs/model_shootout_<YYYYMMDD>_promotion_gates.csv` — per-model
  per-rule PASS / FAIL with machine-readable reasons
- `docs/audits/AUDIT_MODEL_SHOOTOUT_SPRINT15.md` — canonical narrative
  report

## What does NOT ship without all four rules

- No "accuracy above market" claim in README, site copy, or any audit doc.
- No changes to production calibration or shrinkage defaults driven by a
  single challenger.
- No changes to `MAX_PROP_EDGE` or ranking weights driven by a single
  challenger.

## Manual-review gate

A challenger that clears rules 1–3 but fails Rule 2 (above-market) may
be proposed for promotion-without-claim: a strictly internal swap that
does not ship above-market copy. This path requires an explicit audit
doc entry referencing this policy and the shootout run that produced the
evidence.
# Market-Relative Governance Addendum

State A, execution, and staking are fail-closed behind the market-relative
governance gate implemented in `R/market_governance.R` and enforced by
`R/publish_policy.R`. State A requires model Brier/log-loss to beat the
market baseline, positive Brier Skill vs market, rolling 14-day Brier no
worse than market, calibration slope in `[0.80, 1.20]`, `ECE <= 0.025`,
zero active raw-probability defects, positive CLV and non-negative ROI
bootstrap lower bound by recommendation tier, and fresh required artifacts.
If any gate fails, execution and staking are disabled and the dashboard
renders `WATCH` or `BLOCK` with explicit staking block reasons.
