# Over/Under Skew Audit (2026-03-24)

## Pre-Registered Strict Plan
1. Use latest real resolved walk-forward archive only (no synthetic rows, no fabricated outcomes).
2. Restrict to player props: points/rebounds/assists; exclude pushes.
3. Compute side-skew metrics (+EV over vs under, realized ROI, model-vs-market scoring by side).
4. Attribute skew versus freshness/source using `is_stale`, line age to tip-off, source and bookmaker slices.
5. Run strict significance checks (binomial under-share and Fisher exact stale/fresh contrasts).
6. Estimate bootstrap CI for mean +EV edge difference (under - over) by stat.
7. Check time-blocked fold stability for +EV under-share skew.
8. Fit logistic model: edge>0 ~ side + stat + source + book + feed_age_bucket + line_bucket.
9. If no pipeline defect is proven, report blocker-grade diagnosis without threshold/model gate relaxation.

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-03-21.csv`
- Resolved non-push rows (points/rebounds/assists): 3074
- Line timestamp parse: 3074/3074
- Commence timestamp parse: 3074/3074
- Valid line-age rows: 3074/3074
- Valid minutes-context rows: 3074/3074

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=825 | actual_over=48.2% | +EV over=65 under=351 (ratio=5.400) | model-market over=-0.0417 under=0.0417
- `points`: rows=1166 | actual_over=48.3% | +EV over=415 under=207 (ratio=0.499) | model-market over=0.0010 under=-0.0010
- `rebounds`: rows=1083 | actual_over=46.8% | +EV over=164 under=370 (ratio=2.256) | model-market over=-0.0200 under=0.0200

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=65 | stake_u=28.90 | profit_u=-2.45 | ROI=-8.47%
- `assists/under`: bets=350 | stake_u=265.01 | profit_u=5.13 | ROI=1.94%
- `points/over`: bets=414 | stake_u=284.97 | profit_u=-26.57 | ROI=-9.32%
- `points/under`: bets=207 | stake_u=173.27 | profit_u=-2.67 | ROI=-1.54%
- `rebounds/over`: bets=161 | stake_u=79.82 | profit_u=13.72 | ROI=17.19%
- `rebounds/under`: bets=370 | stake_u=228.60 | profit_u=0.66 | ROI=0.29%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=825): model ll=0.6790 brier=0.2430 ece=0.0331 | delta ll(model-market)=0.0006 delta brier=0.0003 delta ece=-0.0050
- `assists/under` (n=825): model ll=0.6790 brier=0.2430 ece=0.0331 | delta ll(model-market)=0.0006 delta brier=0.0003 delta ece=-0.0087
- `points/over` (n=1166): model ll=0.7018 brier=0.2538 ece=0.0407 | delta ll(model-market)=0.0115 delta brier=0.0052 delta ece=0.0202
- `points/under` (n=1166): model ll=0.7018 brier=0.2538 ece=0.0407 | delta ll(model-market)=0.0115 delta brier=0.0052 delta ece=0.0219
- `rebounds/over` (n=1083): model ll=0.6848 brier=0.2456 ece=0.0190 | delta ll(model-market)=-0.0037 delta brier=-0.0021 delta ece=-0.0108
- `rebounds/under` (n=1083): model ll=0.6848 brier=0.2456 ece=0.0190 | delta ll(model-market)=-0.0037 delta brier=-0.0021 delta ece=-0.0108

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1166 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.1% | stale_flag=100.0%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1083 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.2% | stale_flag=100.0%
- `assists | bettingpros_scrape | DraftKings`: rows=825 | median_age=0.0 min | p90_age=0.0 min | age>60m=4.1% | stale_flag=100.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=92 | under_share=82.61% | mean_ev=0.0729 | model-market=0.0691 | stale=100.0% | age>120m=3.3%
- `assists | 26-34`: rows=208 | under_share=80.77% | mean_ev=0.0542 | model-market=0.0578 | stale=100.0% | age>120m=5.8%
- `assists | 34+`: rows=27 | under_share=66.67% | mean_ev=0.0582 | model-market=0.0599 | stale=100.0% | age>120m=3.7%
- `assists | <18`: rows=89 | under_share=100.00% | mean_ev=0.3431 | model-market=0.2133 | stale=100.0% | age>120m=2.2%
- `points | 18-26`: rows=153 | under_share=22.88% | mean_ev=0.0647 | model-market=0.0638 | stale=100.0% | age>120m=3.3%
- `points | 26-34`: rows=272 | under_share=12.50% | mean_ev=0.0576 | model-market=0.0603 | stale=100.0% | age>120m=6.6%
- `points | 34+`: rows=43 | under_share=2.33% | mean_ev=0.0783 | model-market=0.0712 | stale=100.0% | age>120m=7.0%
- `points | <18`: rows=154 | under_share=88.96% | mean_ev=0.1851 | model-market=0.1276 | stale=100.0% | age>120m=2.6%
- `rebounds | 18-26`: rows=129 | under_share=72.09% | mean_ev=0.0618 | model-market=0.0630 | stale=100.0% | age>120m=3.1%
- `rebounds | 26-34`: rows=248 | under_share=55.24% | mean_ev=0.0443 | model-market=0.0529 | stale=100.0% | age>120m=1.6%
- `rebounds | 34+`: rows=28 | under_share=39.29% | mean_ev=0.0368 | model-market=0.0513 | stale=100.0% | age>120m=7.1%
- `rebounds | <18`: rows=129 | under_share=100.00% | mean_ev=0.1484 | model-market=0.1087 | stale=100.0% | age>120m=1.6%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=12 | under_share=83.33% | mean_ev=0.1793 | model-market=0.1335 | stale=100.0% | age>120m=0.0%
- `assists | 20+`: rows=395 | under_share=84.05% | mean_ev=0.1116 | model-market=0.0887 | stale=100.0% | age>120m=4.6%
- `assists | 5-9`: rows=6 | under_share=100.00% | mean_ev=0.4037 | model-market=0.2423 | stale=100.0% | age>120m=0.0%
- `assists | <5`: rows=3 | under_share=100.00% | mean_ev=0.4761 | model-market=0.2919 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=16 | under_share=50.00% | mean_ev=0.1553 | model-market=0.1112 | stale=100.0% | age>120m=6.2%
- `points | 20+`: rows=594 | under_share=31.82% | mean_ev=0.0868 | model-market=0.0756 | stale=100.0% | age>120m=4.7%
- `points | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.2252 | model-market=0.1503 | stale=100.0% | age>120m=0.0%
- `points | <5`: rows=5 | under_share=80.00% | mean_ev=0.3654 | model-market=0.2205 | stale=100.0% | age>120m=20.0%
- `rebounds | 10-19`: rows=19 | under_share=57.89% | mean_ev=0.0938 | model-market=0.0791 | stale=100.0% | age>120m=0.0%
- `rebounds | 20+`: rows=509 | under_share=69.35% | mean_ev=0.0711 | model-market=0.0674 | stale=100.0% | age>120m=2.4%
- `rebounds | 5-9`: rows=4 | under_share=100.00% | mean_ev=0.1557 | model-market=0.1231 | stale=100.0% | age>120m=0.0%
- `rebounds | <5`: rows=2 | under_share=100.00% | mean_ev=0.2741 | model-market=0.1935 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=84.38% (95% CI [0.8052, 0.8773], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.349 (p=0.046022) | fresh<=5m under=85.18% (n=398, p=0.000000) | age>120m under=66.67% (n=18, p=0.237885)
- `points`: +EV under share=33.28% (95% CI [0.2958, 0.3714], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.295 (p=0.016769) | fresh<=5m under=34.29% (n=592, p=0.000000) | age>120m under=13.33% (n=30, p=0.000059)
- `rebounds`: +EV under share=69.29% (95% CI [0.6518, 0.7318], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.435 (p=0.201936) | fresh<=5m under=69.73% (n=522, p=0.000000) | age>120m under=50.00% (n=12, p=1.000000)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.13455 mean_over=0.04415 diff(under-over)=0.09060 95% CI [0.07211, 0.10852] p=0.000000 (n_under=351 n_over=65)
- `points`: mean_under=0.15837 mean_over=0.05942 diff(under-over)=0.09886 95% CI [0.07779, 0.12068] p=0.000000 (n_under=207 n_over=415)
- `rebounds`: mean_under=0.08469 mean_over=0.04756 diff(under-over)=0.03706 95% CI [0.02488, 0.04947] p=0.000000 (n_under=370 n_over=164)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=83.90% sd=0.0445 min=80.39% max=91.25% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=32.93% sd=0.0984 min=20.00% max=44.16% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=68.72% sd=0.0610 min=60.81% max=75.24% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=6148 edge_pos_rate=25.57% converged=yes null_dev=6990.318 resid_dev=6895.999 AIC=6911.999 | terms=side + stat + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `side`: p=0.000000 dev=6963.802 df=1
  - `line_bucket`: p=0.000084 dev=6917.463 df=3
  - `feed_age_bucket`: p=0.245278 dev=6897.349 df=1
  - `stat`: p=0.260402 dev=6898.690 df=2

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 3074 | parsed `n_games_value` rows: 3074.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
