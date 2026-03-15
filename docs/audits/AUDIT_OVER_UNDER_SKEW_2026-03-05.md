# Over/Under Skew Audit (2026-03-05)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-03-03.csv`
- Resolved non-push rows (points/rebounds/assists): 9766
- Line timestamp parse: 9728/9766
- Commence timestamp parse: 9728/9766
- Valid line-age rows: 9728/9766
- Valid minutes-context rows: 227/9766

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=2550 | actual_over=48.7% | +EV over=337 under=511 (ratio=1.516) | model-market over=-0.0056 under=0.0056
- `points`: rows=3707 | actual_over=47.5% | +EV over=595 under=1269 (ratio=2.133) | model-market over=-0.0131 under=0.0131
- `rebounds`: rows=3509 | actual_over=47.5% | +EV over=516 under=775 (ratio=1.502) | model-market over=-0.0066 under=0.0066

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=331 | stake_u=140.58 | profit_u=5.53 | ROI=3.94%
- `assists/under`: bets=510 | stake_u=251.44 | profit_u=-0.34 | ROI=-0.14%
- `points/over`: bets=592 | stake_u=297.33 | profit_u=-19.36 | ROI=-6.51%
- `points/under`: bets=1267 | stake_u=751.58 | profit_u=36.02 | ROI=4.79%
- `rebounds/over`: bets=516 | stake_u=241.54 | profit_u=-11.49 | ROI=-4.76%
- `rebounds/under`: bets=770 | stake_u=402.64 | profit_u=-8.55 | ROI=-2.12%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=2550): model ll=0.6886 brier=0.2477 ece=0.0218 | delta ll(model-market)=0.0007 delta brier=0.0003 delta ece=0.0123
- `assists/under` (n=2550): model ll=0.6886 brier=0.2477 ece=0.0218 | delta ll(model-market)=0.0007 delta brier=0.0003 delta ece=0.0128
- `points/over` (n=3707): model ll=0.6916 brier=0.2493 ece=0.0213 | delta ll(model-market)=-0.0003 delta brier=-0.0002 delta ece=-0.0031
- `points/under` (n=3707): model ll=0.6916 brier=0.2493 ece=0.0213 | delta ll(model-market)=-0.0003 delta brier=-0.0002 delta ece=-0.0031
- `rebounds/over` (n=3509): model ll=0.6891 brier=0.2479 ece=0.0188 | delta ll(model-market)=0.0006 delta brier=0.0003 delta ece=-0.0027
- `rebounds/under` (n=3509): model ll=0.6891 brier=0.2479 ece=0.0188 | delta ll(model-market)=0.0006 delta brier=0.0003 delta ece=-0.0027

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=3658 | median_age=0.0 min | p90_age=0.0 min | age>60m=7.5% | stale_flag=92.6%
- `rebounds | bettingpros_scrape | DraftKings`: rows=3480 | median_age=0.0 min | p90_age=0.0 min | age>60m=7.7% | stale_flag=92.6%
- `assists | bettingpros_scrape | DraftKings`: rows=2531 | median_age=0.0 min | p90_age=0.0 min | age>60m=8.7% | stale_flag=92.4%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=29 | median_age=0.0 min | p90_age=1440.0 min | age>60m=41.4% | stale_flag=0.0%
- `points | csv | DraftKings`: rows=20 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=19 | median_age=0.0 min | p90_age=1440.0 min | age>60m=36.8% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=11 | median_age=0.0 min | p90_age=1440.0 min | age>60m=27.3% | stale_flag=0.0%
- `rebounds | csv | DraftKings`: rows=10 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%
- `assists | csv | DraftKings`: rows=8 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=6 | under_share=83.33% | mean_ev=0.0774 | model-market=0.0674 | stale=66.7% | age>120m=0.0%
- `assists | 26-34`: rows=13 | under_share=61.54% | mean_ev=0.0269 | model-market=0.0459 | stale=69.2% | age>120m=0.0%
- `assists | 34+`: rows=1 | under_share=0.00% | mean_ev=0.1127 | model-market=0.0846 | stale=100.0% | age>120m=0.0%
- `assists | <18`: rows=11 | under_share=90.91% | mean_ev=0.2746 | model-market=0.1661 | stale=72.7% | age>120m=0.0%
- `assists | missing`: rows=817 | under_share=59.73% | mean_ev=0.0390 | model-market=0.0524 | stale=89.6% | age>120m=12.0%
- `points | 18-26`: rows=8 | under_share=87.50% | mean_ev=0.1064 | model-market=0.0890 | stale=87.5% | age>120m=0.0%
- `points | 26-34`: rows=14 | under_share=78.57% | mean_ev=0.0431 | model-market=0.0531 | stale=57.1% | age>120m=0.0%
- `points | <18`: rows=15 | under_share=100.00% | mean_ev=0.2598 | model-market=0.1662 | stale=66.7% | age>120m=0.0%
- `points | missing`: rows=1827 | under_share=67.65% | mean_ev=0.0496 | model-market=0.0564 | stale=91.2% | age>120m=9.1%
- `rebounds | 18-26`: rows=13 | under_share=76.92% | mean_ev=0.0537 | model-market=0.0607 | stale=69.2% | age>120m=0.0%
- `rebounds | 26-34`: rows=14 | under_share=71.43% | mean_ev=0.0392 | model-market=0.0510 | stale=71.4% | age>120m=0.0%
- `rebounds | <18`: rows=12 | under_share=91.67% | mean_ev=0.2372 | model-market=0.1527 | stale=91.7% | age>120m=0.0%
- `rebounds | missing`: rows=1252 | under_share=59.42% | mean_ev=0.0419 | model-market=0.0551 | stale=91.7% | age>120m=8.9%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=60.26% (95% CI [0.5688, 0.6357], p=0.000000) | stale_flag OR=0.749 (p=0.252354) | line_age OR=1.961 (p=0.004273) | fresh<=5m under=58.52% (n=745, p=0.000004) | age>120m under=73.47% (n=98, p=0.000004)
- `points`: +EV under share=68.08% (95% CI [0.6591, 0.7019], p=0.000000) | stale_flag OR=0.281 (p=0.000000) | line_age OR=3.939 (p=0.000000) | fresh<=5m under=66.25% (n=1686, p=0.000000) | age>120m under=88.55% (n=166, p=0.000000)
- `rebounds`: +EV under share=60.03% (95% CI [0.5730, 0.6272], p=0.000000) | stale_flag OR=0.544 (p=0.006866) | line_age OR=1.787 (p=0.008151) | fresh<=5m under=59.08% (n=1173, p=0.000000) | age>120m under=72.07% (n=111, p=0.000004)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.04670 mean_over=0.03523 diff(under-over)=0.01150 95% CI [0.00593, 0.01710] p=0.000000 (n_under=508 n_over=335)
- `points`: mean_under=0.05545 mean_over=0.04246 diff(under-over)=0.01299 95% CI [0.00921, 0.01680] p=0.000000 (n_under=1264 n_over=588)
- `rebounds`: mean_under=0.04796 mean_over=0.03757 diff(under-over)=0.01039 95% CI [0.00614, 0.01479] p=0.000000 (n_under=773 n_over=511)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=59.43% sd=0.0584 min=50.40% max=65.98% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=67.74% sd=0.0423 min=62.89% max=73.92% all_folds_under_gt_0.5=yes
- `rebounds`: folds=5 mean_under_share=59.41% sd=0.0728 min=48.57% max=68.58% all_folds_under_gt_0.5=no

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=19532 edge_pos_rate=20.49% converged=yes null_dev=19812.585 resid_dev=19216.885 AIC=19236.885
- Effect tests (Chi-square drop1):
  - `side`: p=0.000000 dev=19587.955 df=1
  - `stat`: p=0.000000 dev=19383.142 df=2
  - `line_bucket`: p=0.000033 dev=19240.330 df=3
  - `feed_age_bucket`: p=0.000501 dev=19228.996 df=1
  - `book`: p=0.530030 dev=19217.279 df=1
  - `source`: p=NA dev=19216.885 df=0

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
