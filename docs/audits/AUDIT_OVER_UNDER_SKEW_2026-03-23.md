# Over/Under Skew Audit (2026-03-23)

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
- Resolved non-push rows (points/rebounds/assists): 2703
- Line timestamp parse: 2703/2703
- Commence timestamp parse: 2703/2703
- Valid line-age rows: 2703/2703
- Valid minutes-context rows: 2703/2703

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=716 | actual_over=46.9% | +EV over=42 under=310 (ratio=7.381) | model-market over=-0.0437 under=0.0437
- `points`: rows=1031 | actual_over=48.1% | +EV over=244 under=421 (ratio=1.725) | model-market over=-0.0375 under=0.0375
- `rebounds`: rows=956 | actual_over=46.7% | +EV over=73 under=409 (ratio=5.603) | model-market over=-0.0450 under=0.0450

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=42 | stake_u=18.70 | profit_u=-2.42 | ROI=-12.97%
- `assists/under`: bets=309 | stake_u=232.11 | profit_u=12.70 | ROI=5.47%
- `points/over`: bets=244 | stake_u=149.84 | profit_u=-14.24 | ROI=-9.51%
- `points/under`: bets=421 | stake_u=353.60 | profit_u=6.56 | ROI=1.85%
- `rebounds/over`: bets=73 | stake_u=30.19 | profit_u=7.97 | ROI=26.40%
- `rebounds/under`: bets=408 | stake_u=310.73 | profit_u=14.47 | ROI=4.66%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=716): model ll=0.6742 brier=0.2406 ece=0.0289 | delta ll(model-market)=-0.0026 delta brier=-0.0013 delta ece=-0.0104
- `assists/under` (n=716): model ll=0.6742 brier=0.2406 ece=0.0289 | delta ll(model-market)=-0.0026 delta brier=-0.0013 delta ece=-0.0145
- `points/over` (n=1031): model ll=0.7034 brier=0.2544 ece=0.0400 | delta ll(model-market)=0.0127 delta brier=0.0056 delta ece=0.0201
- `points/under` (n=1031): model ll=0.7034 brier=0.2544 ece=0.0400 | delta ll(model-market)=0.0127 delta brier=0.0056 delta ece=0.0225
- `rebounds/over` (n=956): model ll=0.6923 brier=0.2490 ece=0.0219 | delta ll(model-market)=0.0041 delta brier=0.0015 delta ece=-0.0086
- `rebounds/under` (n=956): model ll=0.6923 brier=0.2490 ece=0.0219 | delta ll(model-market)=0.0041 delta brier=0.0015 delta ece=-0.0086

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1031 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.5% | stale_flag=100.0%
- `rebounds | bettingpros_scrape | DraftKings`: rows=956 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.5% | stale_flag=100.0%
- `assists | bettingpros_scrape | DraftKings`: rows=716 | median_age=0.0 min | p90_age=0.0 min | age>60m=4.5% | stale_flag=100.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=75 | under_share=86.67% | mean_ev=0.0770 | model-market=0.0709 | stale=100.0% | age>120m=4.0%
- `assists | 26-34`: rows=174 | under_share=86.21% | mean_ev=0.0540 | model-market=0.0578 | stale=100.0% | age>120m=6.9%
- `assists | 34+`: rows=27 | under_share=70.37% | mean_ev=0.0584 | model-market=0.0600 | stale=100.0% | age>120m=3.7%
- `assists | <18`: rows=76 | under_share=100.00% | mean_ev=0.3563 | model-market=0.2190 | stale=100.0% | age>120m=2.6%
- `points | 18-26`: rows=159 | under_share=56.60% | mean_ev=0.0677 | model-market=0.0661 | stale=100.0% | age>120m=2.5%
- `points | 26-34`: rows=258 | under_share=45.74% | mean_ev=0.0501 | model-market=0.0565 | stale=100.0% | age>120m=7.4%
- `points | 34+`: rows=50 | under_share=32.00% | mean_ev=0.0574 | model-market=0.0603 | stale=100.0% | age>120m=4.0%
- `points | <18`: rows=198 | under_share=99.49% | mean_ev=0.3130 | model-market=0.1950 | stale=100.0% | age>120m=2.5%
- `rebounds | 18-26`: rows=120 | under_share=83.33% | mean_ev=0.0653 | model-market=0.0653 | stale=100.0% | age>120m=2.5%
- `rebounds | 26-34`: rows=190 | under_share=75.79% | mean_ev=0.0439 | model-market=0.0520 | stale=100.0% | age>120m=2.1%
- `rebounds | 34+`: rows=18 | under_share=61.11% | mean_ev=0.0274 | model-market=0.0449 | stale=100.0% | age>120m=0.0%
- `rebounds | <18`: rows=154 | under_share=100.00% | mean_ev=0.2988 | model-market=0.1911 | stale=100.0% | age>120m=1.3%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=10 | under_share=90.00% | mean_ev=0.1961 | model-market=0.1427 | stale=100.0% | age>120m=0.0%
- `assists | 20+`: rows=333 | under_share=87.69% | mean_ev=0.1142 | model-market=0.0897 | stale=100.0% | age>120m=5.4%
- `assists | 5-9`: rows=6 | under_share=100.00% | mean_ev=0.4037 | model-market=0.2423 | stale=100.0% | age>120m=0.0%
- `assists | <5`: rows=3 | under_share=100.00% | mean_ev=0.4761 | model-market=0.2919 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=24 | under_share=70.83% | mean_ev=0.1551 | model-market=0.1106 | stale=100.0% | age>120m=4.2%
- `points | 20+`: rows=627 | under_share=62.52% | mean_ev=0.1268 | model-market=0.0970 | stale=100.0% | age>120m=4.5%
- `points | 5-9`: rows=9 | under_share=88.89% | mean_ev=0.3304 | model-market=0.2065 | stale=100.0% | age>120m=0.0%
- `points | <5`: rows=5 | under_share=80.00% | mean_ev=0.4624 | model-market=0.2722 | stale=100.0% | age>120m=20.0%
- `rebounds | 10-19`: rows=14 | under_share=71.43% | mean_ev=0.1641 | model-market=0.1151 | stale=100.0% | age>120m=0.0%
- `rebounds | 20+`: rows=461 | under_share=85.03% | mean_ev=0.1265 | model-market=0.0975 | stale=100.0% | age>120m=2.0%
- `rebounds | 5-9`: rows=5 | under_share=100.00% | mean_ev=0.2398 | model-market=0.1654 | stale=100.0% | age>120m=0.0%
- `rebounds | <5`: rows=2 | under_share=100.00% | mean_ev=0.4336 | model-market=0.2768 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=88.07% (95% CI [0.8422, 0.9126], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.325 (p=0.049927) | fresh<=5m under=88.92% (n=334, p=0.000000) | age>120m under=72.22% (n=18, p=0.096252)
- `points`: +EV under share=63.31% (95% CI [0.5952, 0.6698], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.196 (p=0.000048) | fresh<=5m under=65.04% (n=635, p=0.000000) | age>120m under=26.67% (n=30, p=0.016125)
- `rebounds`: +EV under share=84.85% (95% CI [0.8134, 0.8794], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.619 (p=0.631326) | fresh<=5m under=84.99% (n=473, p=0.000000) | age>120m under=77.78% (n=9, p=0.179688)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.13497 mean_over=0.04729 diff(under-over)=0.08813 95% CI [0.06638, 0.10890] p=0.000000 (n_under=310 n_over=42)
- `points`: mean_under=0.17814 mean_over=0.05548 diff(under-over)=0.12269 95% CI [0.10726, 0.13871] p=0.000000 (n_under=421 n_over=244)
- `rebounds`: mean_under=0.14631 mean_over=0.03890 diff(under-over)=0.10732 95% CI [0.09082, 0.12417] p=0.000000 (n_under=409 n_over=73)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=86.65% sd=0.0834 min=73.17% max=95.24% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=63.63% sd=0.0867 min=49.38% max=71.52% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=83.62% sd=0.0706 min=71.67% max=90.18% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=5406 edge_pos_rate=27.73% converged=yes null_dev=6383.084 resid_dev=5737.202 AIC=5753.202 | terms=side + stat + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `side`: p=0.000000 dev=6343.585 df=1
  - `stat`: p=0.000000 dev=5773.905 df=2
  - `line_bucket`: p=0.000038 dev=5760.329 df=3
  - `feed_age_bucket`: p=0.669155 dev=5737.385 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 2703 | parsed `n_games_value` rows: 2703.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
