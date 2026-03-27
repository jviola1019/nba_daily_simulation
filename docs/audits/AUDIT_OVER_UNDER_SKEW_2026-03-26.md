# Over/Under Skew Audit (2026-03-26)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-03-24.csv`
- Resolved non-push rows (points/rebounds/assists): 3666
- Line timestamp parse: 3666/3666
- Commence timestamp parse: 3666/3666
- Valid line-age rows: 3666/3666
- Valid minutes-context rows: 3666/3666

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=988 | actual_over=48.1% | +EV over=107 under=398 (ratio=3.720) | model-market over=-0.0375 under=0.0375
- `points`: rows=1392 | actual_over=47.6% | +EV over=541 under=236 (ratio=0.436) | model-market over=0.0044 under=-0.0044
- `rebounds`: rows=1286 | actual_over=46.8% | +EV over=233 under=414 (ratio=1.777) | model-market over=-0.0155 under=0.0155

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=107 | stake_u=50.41 | profit_u=-5.26 | ROI=-10.43%
- `assists/under`: bets=397 | stake_u=302.62 | profit_u=10.83 | ROI=3.58%
- `points/over`: bets=540 | stake_u=373.08 | profit_u=-36.48 | ROI=-9.78%
- `points/under`: bets=236 | stake_u=196.11 | profit_u=-0.20 | ROI=-0.10%
- `rebounds/over`: bets=230 | stake_u=126.68 | profit_u=15.62 | ROI=12.33%
- `rebounds/under`: bets=414 | stake_u=254.57 | profit_u=3.28 | ROI=1.29%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=988): model ll=0.6819 brier=0.2444 ece=0.0247 | delta ll(model-market)=0.0011 delta brier=0.0005 delta ece=-0.0024
- `assists/under` (n=988): model ll=0.6819 brier=0.2444 ece=0.0247 | delta ll(model-market)=0.0011 delta brier=0.0005 delta ece=-0.0054
- `points/over` (n=1392): model ll=0.7021 brier=0.2540 ece=0.0481 | delta ll(model-market)=0.0111 delta brier=0.0050 delta ece=0.0256
- `points/under` (n=1392): model ll=0.7021 brier=0.2540 ece=0.0481 | delta ll(model-market)=0.0111 delta brier=0.0050 delta ece=0.0256
- `rebounds/over` (n=1286): model ll=0.6870 brier=0.2467 ece=0.0228 | delta ll(model-market)=-0.0031 delta brier=-0.0018 delta ece=-0.0066
- `rebounds/under` (n=1286): model ll=0.6870 brier=0.2467 ece=0.0228 | delta ll(model-market)=-0.0031 delta brier=-0.0018 delta ece=-0.0066

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1392 | median_age=0.0 min | p90_age=0.0 min | age>60m=2.7% | stale_flag=99.1%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1286 | median_age=0.0 min | p90_age=0.0 min | age>60m=2.8% | stale_flag=99.0%
- `assists | bettingpros_scrape | DraftKings`: rows=988 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.5% | stale_flag=98.9%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=113 | under_share=76.99% | mean_ev=0.0781 | model-market=0.0714 | stale=99.1% | age>120m=2.7%
- `assists | 26-34`: rows=250 | under_share=73.60% | mean_ev=0.0543 | model-market=0.0579 | stale=97.6% | age>120m=4.8%
- `assists | 34+`: rows=35 | under_share=60.00% | mean_ev=0.0612 | model-market=0.0627 | stale=97.1% | age>120m=2.9%
- `assists | <18`: rows=107 | under_share=99.07% | mean_ev=0.3300 | model-market=0.2069 | stale=100.0% | age>120m=1.9%
- `points | 18-26`: rows=193 | under_share=19.69% | mean_ev=0.0641 | model-market=0.0633 | stale=99.5% | age>120m=2.6%
- `points | 26-34`: rows=351 | under_share=10.83% | mean_ev=0.0582 | model-market=0.0606 | stale=97.7% | age>120m=5.1%
- `points | 34+`: rows=54 | under_share=3.70% | mean_ev=0.0806 | model-market=0.0723 | stale=98.1% | age>120m=5.6%
- `points | <18`: rows=179 | under_share=88.27% | mean_ev=0.1786 | model-market=0.1241 | stale=99.4% | age>120m=2.2%
- `rebounds | 18-26`: rows=158 | under_share=65.82% | mean_ev=0.0651 | model-market=0.0645 | stale=99.4% | age>120m=2.5%
- `rebounds | 26-34`: rows=299 | under_share=48.83% | mean_ev=0.0489 | model-market=0.0554 | stale=98.3% | age>120m=1.3%
- `rebounds | 34+`: rows=38 | under_share=36.84% | mean_ev=0.0447 | model-market=0.0542 | stale=97.4% | age>120m=5.3%
- `rebounds | <18`: rows=152 | under_share=98.68% | mean_ev=0.1459 | model-market=0.1076 | stale=99.3% | age>120m=1.3%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=12 | under_share=83.33% | mean_ev=0.1793 | model-market=0.1335 | stale=100.0% | age>120m=0.0%
- `assists | 20+`: rows=482 | under_share=78.22% | mean_ev=0.1102 | model-market=0.0881 | stale=98.3% | age>120m=3.7%
- `assists | 5-9`: rows=6 | under_share=100.00% | mean_ev=0.4037 | model-market=0.2423 | stale=100.0% | age>120m=0.0%
- `assists | <5`: rows=5 | under_share=100.00% | mean_ev=0.4308 | model-market=0.2705 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=20 | under_share=40.00% | mean_ev=0.1411 | model-market=0.1035 | stale=100.0% | age>120m=5.0%
- `points | 20+`: rows=744 | under_share=29.17% | mean_ev=0.0844 | model-market=0.0743 | stale=98.5% | age>120m=3.8%
- `points | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.2252 | model-market=0.1503 | stale=100.0% | age>120m=0.0%
- `points | <5`: rows=6 | under_share=83.33% | mean_ev=0.3183 | model-market=0.1969 | stale=100.0% | age>120m=16.7%
- `rebounds | 10-19`: rows=21 | under_share=57.14% | mean_ev=0.0885 | model-market=0.0771 | stale=100.0% | age>120m=0.0%
- `rebounds | 20+`: rows=618 | under_share=63.75% | mean_ev=0.0740 | model-market=0.0689 | stale=98.7% | age>120m=1.9%
- `rebounds | 5-9`: rows=4 | under_share=100.00% | mean_ev=0.1557 | model-market=0.1231 | stale=100.0% | age>120m=0.0%
- `rebounds | <5`: rows=4 | under_share=100.00% | mean_ev=0.1409 | model-market=0.1163 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=78.81% (95% CI [0.7499, 0.8230], p=0.000000) | stale_flag OR=3.812 (p=0.066281) | line_age OR=0.524 (p=0.236476) | fresh<=5m under=79.26% (n=487, p=0.000000) | age>120m under=66.67% (n=18, p=0.237885)
- `points`: +EV under share=30.37% (95% CI [0.2716, 0.3374], p=0.000000) | stale_flag OR=0.761 (p=0.743004) | line_age OR=0.342 (p=0.042290) | fresh<=5m under=31.06% (n=747, p=0.000000) | age>120m under=13.33% (n=30, p=0.000059)
- `rebounds`: +EV under share=63.99% (95% CI [0.6015, 0.6769], p=0.000000) | stale_flag OR=1.067 (p=1.000000) | line_age OR=0.557 (p=0.366327) | fresh<=5m under=64.25% (n=635, p=0.000000) | age>120m under=50.00% (n=12, p=1.000000)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.13699 mean_over=0.04981 diff(under-over)=0.08724 95% CI [0.06980, 0.10453] p=0.000000 (n_under=398 n_over=107)
- `points`: mean_under=0.15555 mean_over=0.05993 diff(under-over)=0.09562 95% CI [0.07612, 0.11565] p=0.000000 (n_under=236 n_over=541)
- `rebounds`: mean_under=0.08526 mean_over=0.05794 diff(under-over)=0.02727 95% CI [0.01527, 0.03942] p=0.000000 (n_under=414 n_over=233)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=77.89% sd=0.1038 min=66.28% max=91.75% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=30.11% sd=0.0644 min=20.78% max=36.63% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=63.14% sd=0.0713 min=53.33% max=68.79% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=7332 edge_pos_rate=26.31% converged=yes null_dev=8450.388 resid_dev=8406.317 AIC=8422.317 | terms=side + stat + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `side`: p=0.000018 dev=8424.745 df=1
  - `line_bucket`: p=0.000410 dev=8424.465 df=3
  - `stat`: p=0.047351 dev=8412.418 df=2
  - `feed_age_bucket`: p=0.518202 dev=8406.735 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 3666 | parsed `n_games_value` rows: 3666.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
