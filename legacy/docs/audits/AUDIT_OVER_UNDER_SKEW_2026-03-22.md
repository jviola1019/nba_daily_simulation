# Over/Under Skew Audit (2026-03-22)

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
- Resolved non-push rows (points/rebounds/assists): 3099
- Line timestamp parse: 3099/3099
- Commence timestamp parse: 3099/3099
- Valid line-age rows: 3099/3099
- Valid minutes-context rows: 3099/3099

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=825 | actual_over=48.2% | +EV over=70 under=355 (ratio=5.071) | model-market over=-0.0421 under=0.0421
- `points`: rows=1179 | actual_over=48.2% | +EV over=314 under=488 (ratio=1.554) | model-market over=-0.0383 under=0.0383
- `rebounds`: rows=1095 | actual_over=46.5% | +EV over=109 under=462 (ratio=4.239) | model-market over=-0.0472 under=0.0472

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=70 | stake_u=29.97 | profit_u=-3.21 | ROI=-10.73%
- `assists/under`: bets=353 | stake_u=269.27 | profit_u=7.89 | ROI=2.93%
- `points/over`: bets=312 | stake_u=208.35 | profit_u=-13.95 | ROI=-6.69%
- `points/under`: bets=485 | stake_u=435.18 | profit_u=11.11 | ROI=2.55%
- `rebounds/over`: bets=109 | stake_u=52.71 | profit_u=11.79 | ROI=22.37%
- `rebounds/under`: bets=459 | stake_u=382.17 | profit_u=17.47 | ROI=4.57%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=825): model ll=0.6795 brier=0.2433 ece=0.0304 | delta ll(model-market)=0.0011 delta brier=0.0006 delta ece=-0.0077
- `assists/under` (n=825): model ll=0.6795 brier=0.2433 ece=0.0304 | delta ll(model-market)=0.0011 delta brier=0.0006 delta ece=-0.0114
- `points/over` (n=1179): model ll=0.7058 brier=0.2553 ece=0.0513 | delta ll(model-market)=0.0156 delta brier=0.0068 delta ece=0.0290
- `points/under` (n=1179): model ll=0.7058 brier=0.2553 ece=0.0513 | delta ll(model-market)=0.0156 delta brier=0.0068 delta ece=0.0307
- `rebounds/over` (n=1095): model ll=0.6951 brier=0.2501 ece=0.0335 | delta ll(model-market)=0.0067 delta brier=0.0025 delta ece=0.0004
- `rebounds/under` (n=1095): model ll=0.6951 brier=0.2501 ece=0.0335 | delta ll(model-market)=0.0067 delta brier=0.0025 delta ece=0.0004

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1179 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.4% | stale_flag=100.0%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1095 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.5% | stale_flag=100.0%
- `assists | bettingpros_scrape | DraftKings`: rows=825 | median_age=0.0 min | p90_age=0.0 min | age>60m=4.1% | stale_flag=100.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=93 | under_share=81.72% | mean_ev=0.0750 | model-market=0.0703 | stale=100.0% | age>120m=4.3%
- `assists | 26-34`: rows=215 | under_share=80.00% | mean_ev=0.0524 | model-market=0.0570 | stale=100.0% | age>120m=5.1%
- `assists | 34+`: rows=28 | under_share=64.29% | mean_ev=0.0532 | model-market=0.0566 | stale=100.0% | age>120m=3.6%
- `assists | <18`: rows=89 | under_share=100.00% | mean_ev=0.3513 | model-market=0.2178 | stale=100.0% | age>120m=2.2%
- `points | 18-26`: rows=194 | under_share=55.67% | mean_ev=0.0763 | model-market=0.0707 | stale=100.0% | age>120m=3.1%
- `points | 26-34`: rows=323 | under_share=42.41% | mean_ev=0.0562 | model-market=0.0598 | stale=100.0% | age>120m=5.0%
- `points | 34+`: rows=59 | under_share=32.20% | mean_ev=0.0619 | model-market=0.0627 | stale=100.0% | age>120m=3.4%
- `points | <18`: rows=226 | under_share=99.12% | mean_ev=0.3466 | model-market=0.2132 | stale=100.0% | age>120m=2.7%
- `rebounds | 18-26`: rows=144 | under_share=79.86% | mean_ev=0.0678 | model-market=0.0672 | stale=100.0% | age>120m=4.2%
- `rebounds | 26-34`: rows=228 | under_share=69.74% | mean_ev=0.0452 | model-market=0.0533 | stale=100.0% | age>120m=1.8%
- `rebounds | 34+`: rows=22 | under_share=50.00% | mean_ev=0.0284 | model-market=0.0463 | stale=100.0% | age>120m=4.5%
- `rebounds | <18`: rows=177 | under_share=100.00% | mean_ev=0.3432 | model-market=0.2153 | stale=100.0% | age>120m=1.7%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=11 | under_share=81.82% | mean_ev=0.1926 | model-market=0.1415 | stale=100.0% | age>120m=0.0%
- `assists | 20+`: rows=405 | under_share=83.21% | mean_ev=0.1095 | model-market=0.0877 | stale=100.0% | age>120m=4.4%
- `assists | 5-9`: rows=6 | under_share=100.00% | mean_ev=0.5132 | model-market=0.3021 | stale=100.0% | age>120m=0.0%
- `assists | <5`: rows=3 | under_share=100.00% | mean_ev=0.4771 | model-market=0.2925 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=28 | under_share=64.29% | mean_ev=0.1617 | model-market=0.1143 | stale=100.0% | age>120m=3.6%
- `points | 20+`: rows=759 | under_share=60.21% | mean_ev=0.1371 | model-market=0.1026 | stale=100.0% | age>120m=3.7%
- `points | 5-9`: rows=10 | under_share=90.00% | mean_ev=0.4038 | model-market=0.2467 | stale=100.0% | age>120m=0.0%
- `points | <5`: rows=5 | under_share=80.00% | mean_ev=0.4660 | model-market=0.2743 | stale=100.0% | age>120m=20.0%
- `rebounds | 10-19`: rows=16 | under_share=62.50% | mean_ev=0.1815 | model-market=0.1234 | stale=100.0% | age>120m=0.0%
- `rebounds | 20+`: rows=547 | under_share=81.35% | mean_ev=0.1385 | model-market=0.1045 | stale=100.0% | age>120m=2.6%
- `rebounds | 5-9`: rows=6 | under_share=83.33% | mean_ev=0.3193 | model-market=0.2076 | stale=100.0% | age>120m=0.0%
- `rebounds | <5`: rows=2 | under_share=100.00% | mean_ev=0.4313 | model-market=0.2755 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=83.53% (95% CI [0.7965, 0.8693], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.495 (p=0.194232) | fresh<=5m under=84.03% (n=407, p=0.000000) | age>120m under=72.22% (n=18, p=0.096252)
- `points`: +EV under share=60.85% (95% CI [0.5737, 0.6424], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.185 (p=0.000029) | fresh<=5m under=62.31% (n=772, p=0.000000) | age>120m under=23.33% (n=30, p=0.005223)
- `rebounds`: +EV under share=80.91% (95% CI [0.7744, 0.8405], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.414 (p=0.157985) | fresh<=5m under=81.33% (n=557, p=0.000000) | age>120m under=64.29% (n=14, p=0.423950)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.13528 mean_over=0.04239 diff(under-over)=0.09295 95% CI [0.07455, 0.11204] p=0.000000 (n_under=355 n_over=70)
- `points`: mean_under=0.19399 mean_over=0.06459 diff(under-over)=0.12933 95% CI [0.11319, 0.14545] p=0.000000 (n_under=488 n_over=314)
- `rebounds`: mean_under=0.16568 mean_over=0.04487 diff(under-over)=0.12078 95% CI [0.10350, 0.13762] p=0.000000 (n_under=462 n_over=109)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=83.11% sd=0.0324 min=80.23% max=88.10% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=60.36% sd=0.0433 min=54.17% max=64.29% all_folds_under_gt_0.5=yes
- `rebounds`: folds=5 mean_under_share=80.53% sd=0.0492 min=74.36% max=85.84% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=6198 edge_pos_rate=29.01% converged=yes null_dev=7465.311 resid_dev=6862.463 AIC=6878.463 | terms=side + stat + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `side`: p=0.000000 dev=7413.839 df=1
  - `stat`: p=0.000000 dev=6911.379 df=2
  - `line_bucket`: p=0.000080 dev=6884.042 df=3
  - `feed_age_bucket`: p=0.790822 dev=6862.533 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 3099 | parsed `n_games_value` rows: 3099.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
