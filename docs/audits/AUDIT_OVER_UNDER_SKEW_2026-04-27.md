# Over/Under Skew Audit (2026-04-27)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-26.csv`
- Resolved non-push rows (points/rebounds/assists): 4967
- Line timestamp parse: 4967/4967
- Commence timestamp parse: 4967/4967
- Valid line-age rows: 4967/4967
- Valid minutes-context rows: 4967/4967

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=1347 | actual_over=48.0% | +EV over=274 under=504 (ratio=1.839) | model-market over=-0.0222 under=0.0222
- `points`: rows=1884 | actual_over=47.7% | +EV over=747 under=489 (ratio=0.655) | model-market over=0.0035 under=-0.0035
- `rebounds`: rows=1736 | actual_over=49.2% | +EV over=430 under=540 (ratio=1.256) | model-market over=-0.0061 under=0.0061

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=273 | stake_u=184.80 | profit_u=-16.23 | ROI=-8.78%
- `assists/under`: bets=503 | stake_u=388.28 | profit_u=-8.55 | ROI=-2.20%
- `points/over`: bets=746 | stake_u=513.73 | profit_u=-76.08 | ROI=-14.81%
- `points/under`: bets=489 | stake_u=378.02 | profit_u=-21.78 | ROI=-5.76%
- `rebounds/over`: bets=426 | stake_u=291.97 | profit_u=16.29 | ROI=5.58%
- `rebounds/under`: bets=539 | stake_u=360.40 | profit_u=-26.76 | ROI=-7.42%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=1347): model ll=0.6931 brier=0.2496 ece=0.0249 | delta ll(model-market)=0.0106 delta brier=0.0049 delta ece=0.0068
- `assists/under` (n=1347): model ll=0.6931 brier=0.2496 ece=0.0249 | delta ll(model-market)=0.0106 delta brier=0.0049 delta ece=0.0068
- `points/over` (n=1884): model ll=0.7129 brier=0.2591 ece=0.0707 | delta ll(model-market)=0.0201 delta brier=0.0093 delta ece=0.0478
- `points/under` (n=1884): model ll=0.7129 brier=0.2591 ece=0.0707 | delta ll(model-market)=0.0201 delta brier=0.0093 delta ece=0.0478
- `rebounds/over` (n=1736): model ll=0.6957 brier=0.2511 ece=0.0255 | delta ll(model-market)=0.0041 delta brier=0.0018 delta ece=0.0059
- `rebounds/under` (n=1736): model ll=0.6957 brier=0.2511 ece=0.0255 | delta ll(model-market)=0.0041 delta brier=0.0018 delta ece=0.0071

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1854 | median_age=0.0 min | p90_age=1440.0 min | age>60m=18.4% | stale_flag=65.9%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1716 | median_age=0.0 min | p90_age=1440.0 min | age>60m=18.8% | stale_flag=65.7%
- `assists | bettingpros_scrape | DraftKings`: rows=1333 | median_age=0.0 min | p90_age=1440.0 min | age>60m=18.3% | stale_flag=67.4%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=30 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=70.0% | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=20 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=75.0% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=14 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=71.4% | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=175 | under_share=64.00% | mean_ev=0.0856 | model-market=0.0750 | stale=66.3% | age>120m=22.3%
- `assists | 26-34`: rows=436 | under_share=59.17% | mean_ev=0.0660 | model-market=0.0640 | stale=56.9% | age>120m=24.3%
- `assists | 34+`: rows=74 | under_share=58.11% | mean_ev=0.0737 | model-market=0.0698 | stale=52.7% | age>120m=20.3%
- `assists | <18`: rows=93 | under_share=97.85% | mean_ev=0.2991 | model-market=0.1890 | stale=86.0% | age>120m=10.8%
- `points | 18-26`: rows=321 | under_share=34.58% | mean_ev=0.0878 | model-market=0.0761 | stale=58.6% | age>120m=24.9%
- `points | 26-34`: rows=611 | under_share=25.70% | mean_ev=0.0832 | model-market=0.0740 | stale=51.6% | age>120m=26.2%
- `points | 34+`: rows=109 | under_share=33.94% | mean_ev=0.0881 | model-market=0.0766 | stale=52.3% | age>120m=22.0%
- `points | <18`: rows=195 | under_share=94.36% | mean_ev=0.1790 | model-market=0.1238 | stale=73.8% | age>120m=14.4%
- `rebounds | 18-26`: rows=247 | under_share=53.44% | mean_ev=0.0741 | model-market=0.0696 | stale=61.5% | age>120m=24.3%
- `rebounds | 26-34`: rows=490 | under_share=44.49% | mean_ev=0.0637 | model-market=0.0642 | stale=56.7% | age>120m=23.1%
- `rebounds | 34+`: rows=85 | under_share=55.29% | mean_ev=0.0658 | model-market=0.0657 | stale=57.6% | age>120m=20.0%
- `rebounds | <18`: rows=148 | under_share=96.62% | mean_ev=0.1473 | model-market=0.1075 | stale=77.7% | age>120m=13.5%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=13 | under_share=84.62% | mean_ev=0.2053 | model-market=0.1496 | stale=84.6% | age>120m=7.7%
- `assists | 20+`: rows=752 | under_share=63.83% | mean_ev=0.0928 | model-market=0.0784 | stale=61.4% | age>120m=22.5%
- `assists | 5-9`: rows=9 | under_share=100.00% | mean_ev=0.3313 | model-market=0.2031 | stale=66.7% | age>120m=0.0%
- `assists | <5`: rows=4 | under_share=100.00% | mean_ev=0.4015 | model-market=0.2538 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=21 | under_share=52.38% | mean_ev=0.1840 | model-market=0.1264 | stale=81.0% | age>120m=4.8%
- `points | 20+`: rows=1199 | under_share=38.78% | mean_ev=0.0972 | model-market=0.0812 | stale=56.4% | age>120m=24.1%
- `points | 5-9`: rows=12 | under_share=83.33% | mean_ev=0.1969 | model-market=0.1343 | stale=58.3% | age>120m=16.7%
- `points | <5`: rows=4 | under_share=75.00% | mean_ev=0.1829 | model-market=0.1312 | stale=100.0% | age>120m=0.0%
- `rebounds | 10-19`: rows=25 | under_share=60.00% | mean_ev=0.1149 | model-market=0.0896 | stale=80.0% | age>120m=4.0%
- `rebounds | 20+`: rows=935 | under_share=55.19% | mean_ev=0.0782 | model-market=0.0717 | stale=60.6% | age>120m=22.1%
- `rebounds | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.1133 | model-market=0.0973 | stale=57.1% | age>120m=28.6%
- `rebounds | <5`: rows=3 | under_share=100.00% | mean_ev=0.0399 | model-market=0.0550 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=64.78% (95% CI [0.6131, 0.6814], p=0.000000) | stale_flag OR=2.586 (p=0.000000) | line_age OR=0.544 (p=0.000744) | fresh<=5m under=67.93% (n=608, p=0.000000) | age>120m under=53.53% (n=170, p=0.398927)
- `points`: +EV under share=39.56% (95% CI [0.3682, 0.4235], p=0.000000) | stale_flag OR=0.704 (p=0.003293) | line_age OR=1.628 (p=0.000361) | fresh<=5m under=36.76% (n=944, p=0.000000) | age>120m under=48.63% (n=292, p=0.682139)
- `rebounds`: +EV under share=55.67% (95% CI [0.5248, 0.5883], p=0.000460) | stale_flag OR=1.735 (p=0.000038) | line_age OR=0.766 (p=0.099280) | fresh<=5m under=57.11% (n=760, p=0.000101) | age>120m under=50.48% (n=210, p=0.945006)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.11595 mean_over=0.06787 diff(under-over)=0.04812 95% CI [0.03566, 0.06077] p=0.000000 (n_under=504 n_over=274)
- `points`: mean_under=0.12830 mean_over=0.08142 diff(under-over)=0.04682 95% CI [0.03471, 0.05923] p=0.000000 (n_under=489 n_over=747)
- `rebounds`: mean_under=0.08051 mean_over=0.07770 diff(under-over)=0.00283 95% CI [-0.00703, 0.01318] p=0.584000 (n_under=540 n_over=430)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=64.89% sd=0.0786 min=54.80% max=75.97% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=39.41% sd=0.0453 min=32.80% max=43.92% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=56.68% sd=0.0558 min=48.35% max=62.77% all_folds_under_gt_0.5=no

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=9934 edge_pos_rate=30.04% converged=yes null_dev=12143.084 resid_dev=12069.324 AIC=12087.324 | terms=side + stat + book + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `feed_age_bucket`: p=0.000000 dev=12097.841 df=1
  - `stat`: p=0.000012 dev=12092.015 df=2
  - `line_bucket`: p=0.000317 dev=12088.015 df=3
  - `side`: p=0.073615 dev=12072.524 df=1
  - `book`: p=0.773712 dev=12069.406 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 4967 | parsed `n_games_value` rows: 4967.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
