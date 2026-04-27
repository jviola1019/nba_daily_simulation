# Over/Under Skew Audit (2026-04-26)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-25.csv`
- Resolved non-push rows (points/rebounds/assists): 4855
- Line timestamp parse: 4855/4855
- Commence timestamp parse: 4855/4855
- Valid line-age rows: 4855/4855
- Valid minutes-context rows: 4855/4855

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=1316 | actual_over=48.0% | +EV over=263 under=494 (ratio=1.878) | model-market over=-0.0226 under=0.0226
- `points`: rows=1842 | actual_over=47.7% | +EV over=731 under=474 (ratio=0.648) | model-market over=0.0035 under=-0.0035
- `rebounds`: rows=1697 | actual_over=49.0% | +EV over=426 under=521 (ratio=1.223) | model-market over=-0.0057 under=0.0057

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=262 | stake_u=179.59 | profit_u=-14.99 | ROI=-8.35%
- `assists/under`: bets=493 | stake_u=378.98 | profit_u=-6.10 | ROI=-1.61%
- `points/over`: bets=730 | stake_u=503.88 | profit_u=-72.25 | ROI=-14.34%
- `points/under`: bets=474 | stake_u=368.88 | profit_u=-19.96 | ROI=-5.41%
- `rebounds/over`: bets=422 | stake_u=289.60 | profit_u=16.12 | ROI=5.57%
- `rebounds/under`: bets=520 | stake_u=346.96 | profit_u=-25.82 | ROI=-7.44%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=1316): model ll=0.6933 brier=0.2497 ece=0.0251 | delta ll(model-market)=0.0102 delta brier=0.0047 delta ece=0.0089
- `assists/under` (n=1316): model ll=0.6933 brier=0.2497 ece=0.0251 | delta ll(model-market)=0.0102 delta brier=0.0047 delta ece=0.0089
- `points/over` (n=1842): model ll=0.7124 brier=0.2589 ece=0.0694 | delta ll(model-market)=0.0198 delta brier=0.0091 delta ece=0.0470
- `points/under` (n=1842): model ll=0.7124 brier=0.2589 ece=0.0694 | delta ll(model-market)=0.0198 delta brier=0.0091 delta ece=0.0470
- `rebounds/over` (n=1697): model ll=0.6963 brier=0.2514 ece=0.0279 | delta ll(model-market)=0.0040 delta brier=0.0018 delta ece=0.0062
- `rebounds/under` (n=1697): model ll=0.6963 brier=0.2514 ece=0.0279 | delta ll(model-market)=0.0040 delta brier=0.0018 delta ece=0.0073

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1812 | median_age=0.0 min | p90_age=1440.0 min | age>60m=18.9% | stale_flag=65.1%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1677 | median_age=0.0 min | p90_age=1440.0 min | age>60m=19.3% | stale_flag=64.9%
- `assists | bettingpros_scrape | DraftKings`: rows=1302 | median_age=0.0 min | p90_age=1440.0 min | age>60m=18.7% | stale_flag=66.6%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=30 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=70.0% | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=20 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=75.0% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=14 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=71.4% | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=175 | under_share=64.00% | mean_ev=0.0856 | model-market=0.0750 | stale=66.3% | age>120m=22.3%
- `assists | 26-34`: rows=421 | under_share=59.86% | mean_ev=0.0662 | model-market=0.0642 | stale=55.3% | age>120m=25.2%
- `assists | 34+`: rows=68 | under_share=57.35% | mean_ev=0.0741 | model-market=0.0702 | stale=48.5% | age>120m=22.1%
- `assists | <18`: rows=93 | under_share=97.85% | mean_ev=0.2991 | model-market=0.1890 | stale=86.0% | age>120m=10.8%
- `points | 18-26`: rows=320 | under_share=34.38% | mean_ev=0.0878 | model-market=0.0761 | stale=58.4% | age>120m=25.0%
- `points | 26-34`: rows=593 | under_share=25.46% | mean_ev=0.0836 | model-market=0.0742 | stale=50.1% | age>120m=27.0%
- `points | 34+`: rows=100 | under_share=32.00% | mean_ev=0.0899 | model-market=0.0776 | stale=48.0% | age>120m=24.0%
- `points | <18`: rows=192 | under_share=94.27% | mean_ev=0.1803 | model-market=0.1245 | stale=73.4% | age>120m=14.6%
- `rebounds | 18-26`: rows=246 | under_share=53.25% | mean_ev=0.0741 | model-market=0.0696 | stale=61.4% | age>120m=24.4%
- `rebounds | 26-34`: rows=479 | under_share=43.63% | mean_ev=0.0640 | model-market=0.0644 | stale=55.7% | age>120m=23.6%
- `rebounds | 34+`: rows=76 | under_share=52.63% | mean_ev=0.0673 | model-market=0.0664 | stale=52.6% | age>120m=22.4%
- `rebounds | <18`: rows=146 | under_share=96.58% | mean_ev=0.1481 | model-market=0.1080 | stale=77.4% | age>120m=13.7%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=13 | under_share=84.62% | mean_ev=0.2053 | model-market=0.1496 | stale=84.6% | age>120m=7.7%
- `assists | 20+`: rows=731 | under_share=64.30% | mean_ev=0.0936 | model-market=0.0790 | stale=60.3% | age>120m=23.1%
- `assists | 5-9`: rows=9 | under_share=100.00% | mean_ev=0.3313 | model-market=0.2031 | stale=66.7% | age>120m=0.0%
- `assists | <5`: rows=4 | under_share=100.00% | mean_ev=0.4015 | model-market=0.2538 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=21 | under_share=52.38% | mean_ev=0.1840 | model-market=0.1264 | stale=81.0% | age>120m=4.8%
- `points | 20+`: rows=1168 | under_share=38.53% | mean_ev=0.0979 | model-market=0.0815 | stale=55.2% | age>120m=24.7%
- `points | 5-9`: rows=12 | under_share=83.33% | mean_ev=0.1969 | model-market=0.1343 | stale=58.3% | age>120m=16.7%
- `points | <5`: rows=4 | under_share=75.00% | mean_ev=0.1829 | model-market=0.1312 | stale=100.0% | age>120m=0.0%
- `rebounds | 10-19`: rows=25 | under_share=60.00% | mean_ev=0.1149 | model-market=0.0896 | stale=80.0% | age>120m=4.0%
- `rebounds | 20+`: rows=912 | under_share=54.50% | mean_ev=0.0788 | model-market=0.0720 | stale=59.6% | age>120m=22.7%
- `rebounds | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.1133 | model-market=0.0973 | stale=57.1% | age>120m=28.6%
- `rebounds | <5`: rows=3 | under_share=100.00% | mean_ev=0.0399 | model-market=0.0550 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=65.26% (95% CI [0.6175, 0.6865], p=0.000000) | stale_flag OR=2.745 (p=0.000000) | line_age OR=0.526 (p=0.000349) | fresh<=5m under=68.65% (n=587, p=0.000000) | age>120m under=53.53% (n=170, p=0.398927)
- `points`: +EV under share=39.34% (95% CI [0.3657, 0.4216], p=0.000000) | stale_flag OR=0.686 (p=0.001646) | line_age OR=1.656 (p=0.000257) | fresh<=5m under=36.36% (n=913, p=0.000000) | age>120m under=48.63% (n=292, p=0.682139)
- `rebounds`: +EV under share=55.02% (95% CI [0.5178, 0.5822], p=0.002237) | stale_flag OR=1.673 (p=0.000139) | line_age OR=0.791 (p=0.136135) | fresh<=5m under=56.31% (n=737, p=0.000692) | age>120m under=50.48% (n=210, p=0.945006)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.11654 mean_over=0.06891 diff(under-over)=0.04770 95% CI [0.03490, 0.06061] p=0.000000 (n_under=494 n_over=263)
- `points`: mean_under=0.13004 mean_over=0.08164 diff(under-over)=0.04836 95% CI [0.03618, 0.06143] p=0.000000 (n_under=474 n_over=731)
- `rebounds`: mean_under=0.08139 mean_over=0.07798 diff(under-over)=0.00342 95% CI [-0.00702, 0.01402] p=0.517600 (n_under=521 n_over=426)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=65.44% sd=0.0796 min=54.80% max=75.97% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=39.08% sd=0.0460 min=32.80% max=43.92% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=56.01% sd=0.0518 min=48.35% max=62.77% all_folds_under_gt_0.5=no

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=9710 edge_pos_rate=29.96% converged=yes null_dev=11856.199 resid_dev=11783.426 AIC=11801.426 | terms=side + stat + book + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `feed_age_bucket`: p=0.000000 dev=11813.099 df=1
  - `stat`: p=0.000018 dev=11805.319 df=2
  - `line_bucket`: p=0.000387 dev=11801.695 df=3
  - `side`: p=0.129160 dev=11785.728 df=1
  - `book`: p=0.759045 dev=11783.520 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 4855 | parsed `n_games_value` rows: 4855.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
