# Over/Under Skew Audit (2026-03-19)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-03-17.csv`
- Resolved non-push rows (points/rebounds/assists): 3007
- Line timestamp parse: 3007/3007
- Commence timestamp parse: 3007/3007
- Valid line-age rows: 3007/3007
- Valid minutes-context rows: 2863/3007

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=767 | actual_over=47.6% | +EV over=62 under=329 (ratio=5.306) | model-market over=-0.0419 under=0.0419
- `points`: rows=1179 | actual_over=48.2% | +EV over=314 under=488 (ratio=1.554) | model-market over=-0.0383 under=0.0383
- `rebounds`: rows=1061 | actual_over=46.3% | +EV over=100 under=448 (ratio=4.480) | model-market over=-0.0468 under=0.0468

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=62 | stake_u=25.69 | profit_u=-5.85 | ROI=-22.76%
- `assists/under`: bets=328 | stake_u=248.09 | profit_u=17.67 | ROI=7.12%
- `points/over`: bets=312 | stake_u=208.26 | profit_u=-13.98 | ROI=-6.71%
- `points/under`: bets=485 | stake_u=435.22 | profit_u=11.07 | ROI=2.54%
- `rebounds/over`: bets=100 | stake_u=48.19 | profit_u=9.43 | ROI=19.58%
- `rebounds/under`: bets=446 | stake_u=367.90 | profit_u=14.80 | ROI=4.02%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=767): model ll=0.6751 brier=0.2413 ece=0.0256 | delta ll(model-market)=-0.0045 delta brier=-0.0019 delta ece=-0.0116
- `assists/under` (n=767): model ll=0.6751 brier=0.2413 ece=0.0256 | delta ll(model-market)=-0.0045 delta brier=-0.0019 delta ece=-0.0142
- `points/over` (n=1179): model ll=0.7058 brier=0.2553 ece=0.0513 | delta ll(model-market)=0.0156 delta brier=0.0068 delta ece=0.0290
- `points/under` (n=1179): model ll=0.7058 brier=0.2553 ece=0.0513 | delta ll(model-market)=0.0156 delta brier=0.0068 delta ece=0.0307
- `rebounds/over` (n=1061): model ll=0.6955 brier=0.2502 ece=0.0370 | delta ll(model-market)=0.0073 delta brier=0.0027 delta ece=0.0017
- `rebounds/under` (n=1061): model ll=0.6955 brier=0.2502 ece=0.0370 | delta ll(model-market)=0.0073 delta brier=0.0027 delta ece=0.0017

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1179 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.4% | stale_flag=100.0%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1061 | median_age=0.0 min | p90_age=0.0 min | age>60m=3.6% | stale_flag=100.0%
- `assists | bettingpros_scrape | DraftKings`: rows=767 | median_age=0.0 min | p90_age=0.0 min | age>60m=4.4% | stale_flag=100.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=80 | under_share=82.50% | mean_ev=0.0768 | model-market=0.0716 | stale=100.0% | age>120m=5.0%
- `assists | 26-34`: rows=190 | under_share=81.05% | mean_ev=0.0536 | model-market=0.0578 | stale=100.0% | age>120m=5.8%
- `assists | 34+`: rows=26 | under_share=61.54% | mean_ev=0.0534 | model-market=0.0567 | stale=100.0% | age>120m=3.8%
- `assists | <18`: rows=72 | under_share=100.00% | mean_ev=0.3405 | model-market=0.2142 | stale=100.0% | age>120m=2.8%
- `assists | missing`: rows=23 | under_share=91.30% | mean_ev=0.1746 | model-market=0.1159 | stale=100.0% | age>120m=0.0%
- `points | 18-26`: rows=181 | under_share=53.59% | mean_ev=0.0790 | model-market=0.0720 | stale=100.0% | age>120m=3.3%
- `points | 26-34`: rows=314 | under_share=41.08% | mean_ev=0.0571 | model-market=0.0602 | stale=100.0% | age>120m=5.1%
- `points | 34+`: rows=57 | under_share=29.82% | mean_ev=0.0631 | model-market=0.0633 | stale=100.0% | age>120m=3.5%
- `points | <18`: rows=217 | under_share=99.08% | mean_ev=0.3459 | model-market=0.2128 | stale=100.0% | age>120m=2.8%
- `points | missing`: rows=33 | under_share=90.91% | mean_ev=0.1233 | model-market=0.0963 | stale=100.0% | age>120m=0.0%
- `rebounds | 18-26`: rows=129 | under_share=79.07% | mean_ev=0.0662 | model-market=0.0666 | stale=100.0% | age>120m=4.7%
- `rebounds | 26-34`: rows=209 | under_share=71.29% | mean_ev=0.0448 | model-market=0.0537 | stale=100.0% | age>120m=1.9%
- `rebounds | 34+`: rows=21 | under_share=47.62% | mean_ev=0.0297 | model-market=0.0467 | stale=100.0% | age>120m=4.8%
- `rebounds | <18`: rows=160 | under_share=100.00% | mean_ev=0.3398 | model-market=0.2139 | stale=100.0% | age>120m=1.9%
- `rebounds | missing`: rows=29 | under_share=93.10% | mean_ev=0.1586 | model-market=0.1071 | stale=100.0% | age>120m=0.0%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | missing`: rows=391 | under_share=84.14% | mean_ev=0.1183 | model-market=0.0928 | stale=100.0% | age>120m=4.6%
- `points | missing`: rows=802 | under_share=60.85% | mean_ev=0.1433 | model-market=0.1059 | stale=100.0% | age>120m=3.7%
- `rebounds | missing`: rows=548 | under_share=81.75% | mean_ev=0.1414 | model-market=0.1061 | stale=100.0% | age>120m=2.6%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=84.14% (95% CI [0.8014, 0.8762], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.470 (p=0.180576) | fresh<=5m under=84.72% (n=373, p=0.000000) | age>120m under=72.22% (n=18, p=0.096252)
- `points`: +EV under share=60.85% (95% CI [0.5737, 0.6424], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.185 (p=0.000029) | fresh<=5m under=62.31% (n=772, p=0.000000) | age>120m under=23.33% (n=30, p=0.005223)
- `rebounds`: +EV under share=81.75% (95% CI [0.7826, 0.8490], p=0.000000) | stale_flag OR=NA (p=NA) | line_age OR=0.390 (p=0.149756) | fresh<=5m under=82.21% (n=534, p=0.000000) | age>120m under=64.29% (n=14, p=0.423950)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.13281 mean_over=0.04122 diff(under-over)=0.09159 95% CI [0.07218, 0.11074] p=0.000000 (n_under=329 n_over=62)
- `points`: mean_under=0.19400 mean_over=0.06457 diff(under-over)=0.12936 95% CI [0.11325, 0.14546] p=0.000000 (n_under=488 n_over=314)
- `rebounds`: mean_under=0.16282 mean_over=0.04544 diff(under-over)=0.11738 95% CI [0.10053, 0.13552] p=0.000000 (n_under=448 n_over=100)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=84.10% sd=0.0256 min=81.90% max=88.10% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=60.36% sd=0.0433 min=54.17% max=64.29% all_folds_under_gt_0.5=yes
- `rebounds`: folds=5 mean_under_share=81.07% sd=0.0505 min=74.36% max=85.84% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=6014 edge_pos_rate=28.95% converged=yes null_dev=7237.193 resid_dev=6643.074 AIC=6659.074 | terms=side + stat + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `side`: p=0.000000 dev=7182.843 df=1
  - `stat`: p=0.000000 dev=6694.204 df=2
  - `line_bucket`: p=0.000023 dev=6667.207 df=3
  - `feed_age_bucket`: p=0.843647 dev=6643.113 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 2863 | parsed `n_games_value` rows: 0.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
