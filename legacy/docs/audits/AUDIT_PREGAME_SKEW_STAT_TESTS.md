# Audit: Pregame Skew Statistical Tests

Date: 2026-03-05
Primary source window: `backtest/results/walk_forward_2026-01-04_2026-03-03.csv`

## 1) Scope And Method

- Real resolved outcomes only; pushes excluded.
- Player-prop skew tests run on points/rebounds/assists via `scripts/audit_over_under_skew.R`.
- Team-market skew diagnostics run on resolved `projection_domain=team_markets` rows.
- No synthetic balancing, no threshold relaxation.

Generated artifacts:

- `output/audit_ou_side_balance_latest.csv`
- `output/audit_ou_side_roi_latest.csv`
- `output/audit_ou_scoring_latest.csv`
- `output/audit_ou_tests_latest.csv`
- `output/audit_ou_edge_bootstrap_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `docs/audits/AUDIT_OVER_UNDER_SKEW_2026-03-05.md`

## 2) Player Props: Significant Under-Side Skew (Measured)

Resolved rows:

- points: `3707`
- rebounds: `3509`
- assists: `2550`

+EV under share tests (`output/audit_ou_tests_latest.csv`):

- points: under share `68.08%`, p `5.40e-56`
- rebounds: under share `60.03%`, p `5.83e-13`
- assists: under share `60.26%`, p `2.50e-09`

Bootstrap mean edge difference under-over (`output/audit_ou_edge_bootstrap_latest.csv`):

- points: `+0.01299` (95% CI `[0.00921, 0.01680]`, p ~ `0`)
- rebounds: `+0.01039` (95% CI `[0.00614, 0.01479]`, p ~ `0`)
- assists: `+0.01150` (95% CI `[0.00593, 0.01710]`, p ~ `0`)

Blocked-fold stability (`output/audit_ou_skew_kfold_summary_latest.csv`):

- points: all 5 folds under share > 0.5
- assists: all 5 folds under share > 0.5
- rebounds: 4/5 folds under share > 0.5 (still mean 59.4%)

Logistic effect test (`output/audit_ou_logit_effects_latest.csv`):

- `side` term significant (p `1.09e-82`)
- `stat` term significant (p `7.90e-37`)
- `feed_age_bucket` and `line_bucket` significant

Interpretation: under skew is statistically real and persistent, not random noise.

## 3) Team Markets: No Reliable Side-Skew Conclusion (Low N)

Resolved team-market rows (window): `114`.

+EV team picks: `18` total, split:

- h2h: away `4`, home `3`
- spreads: away `4`, home `1`
- totals: over `3`, under `3`

Totals-side binomial with n=6 is non-informative (`under=50%`, p=1.0). Sample is too small for robust side-skew claims.

## 4) Math-Integrity And Guarding

Protection retained/added:

- side-odds mapping and EV integrity tests (`test-skew-statistical.R`, math/QC tests)
- forced 45/55 balance gate removed; replaced with statistical sanity checks
- no hard-force balancing was introduced

## 5) Outcome And Action

- Player-prop under skew is confirmed significant and stable.
- Freshness/line-age contributes but does not fully explain skew.
- Team-market side skew is inconclusive due sample size.
- Pipeline remains governance-safe; no synthetic corrections applied.
