# Over/Under Skew Audit (2026-04-20)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-19.csv`
- Resolved non-push rows (points/rebounds/assists): 4079
- Line timestamp parse: 4079/4079
- Commence timestamp parse: 4079/4079
- Valid line-age rows: 4079/4079
- Valid minutes-context rows: 4079/4079

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=1086 | actual_over=48.9% | +EV over=208 under=424 (ratio=2.038) | model-market over=-0.0262 under=0.0262
- `points`: rows=1562 | actual_over=47.9% | +EV over=601 under=384 (ratio=0.639) | model-market over=0.0022 under=-0.0022
- `rebounds`: rows=1431 | actual_over=48.6% | +EV over=370 under=417 (ratio=1.127) | model-market over=-0.0047 under=0.0047

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=207 | stake_u=138.26 | profit_u=-11.33 | ROI=-8.20%
- `assists/under`: bets=423 | stake_u=322.33 | profit_u=-10.05 | ROI=-3.12%
- `points/over`: bets=600 | stake_u=421.79 | profit_u=-58.69 | ROI=-13.92%
- `points/under`: bets=384 | stake_u=310.57 | profit_u=-21.10 | ROI=-6.79%
- `rebounds/over`: bets=366 | stake_u=250.57 | profit_u=14.24 | ROI=5.68%
- `rebounds/under`: bets=417 | stake_u=278.10 | profit_u=-17.11 | ROI=-6.15%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=1086): model ll=0.6961 brier=0.2510 ece=0.0243 | delta ll(model-market)=0.0125 delta brier=0.0057 delta ece=0.0109
- `assists/under` (n=1086): model ll=0.6961 brier=0.2510 ece=0.0243 | delta ll(model-market)=0.0125 delta brier=0.0057 delta ece=0.0109
- `points/over` (n=1562): model ll=0.7137 brier=0.2594 ece=0.0720 | delta ll(model-market)=0.0213 delta brier=0.0097 delta ece=0.0513
- `points/under` (n=1562): model ll=0.7137 brier=0.2594 ece=0.0720 | delta ll(model-market)=0.0213 delta brier=0.0097 delta ece=0.0513
- `rebounds/over` (n=1431): model ll=0.6947 brier=0.2506 ece=0.0220 | delta ll(model-market)=0.0033 delta brier=0.0015 delta ece=0.0029
- `rebounds/under` (n=1431): model ll=0.6947 brier=0.2506 ece=0.0220 | delta ll(model-market)=0.0033 delta brier=0.0015 delta ece=0.0050

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1532 | median_age=0.0 min | p90_age=1440.0 min | age>60m=19.6% | stale_flag=65.2%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1411 | median_age=0.0 min | p90_age=1440.0 min | age>60m=20.1% | stale_flag=65.1%
- `assists | bettingpros_scrape | DraftKings`: rows=1072 | median_age=0.0 min | p90_age=1440.0 min | age>60m=19.5% | stale_flag=66.7%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=30 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=70.0% | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=20 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=75.0% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=14 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=71.4% | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=154 | under_share=67.53% | mean_ev=0.0876 | model-market=0.0761 | stale=63.6% | age>120m=24.7%
- `assists | 26-34`: rows=344 | under_share=61.63% | mean_ev=0.0659 | model-market=0.0645 | stale=53.2% | age>120m=26.2%
- `assists | 34+`: rows=50 | under_share=52.00% | mean_ev=0.0774 | model-market=0.0720 | stale=48.0% | age>120m=24.0%
- `assists | <18`: rows=84 | under_share=97.62% | mean_ev=0.3208 | model-market=0.2007 | stale=88.1% | age>120m=9.5%
- `points | 18-26`: rows=273 | under_share=35.90% | mean_ev=0.0897 | model-market=0.0770 | stale=54.9% | age>120m=28.2%
- `points | 26-34`: rows=483 | under_share=24.64% | mean_ev=0.0852 | model-market=0.0750 | stale=47.2% | age>120m=28.2%
- `points | 34+`: rows=65 | under_share=18.46% | mean_ev=0.1018 | model-market=0.0840 | stale=46.2% | age>120m=29.2%
- `points | <18`: rows=164 | under_share=94.51% | mean_ev=0.1950 | model-market=0.1322 | stale=73.8% | age>120m=14.6%
- `rebounds | 18-26`: rows=211 | under_share=54.98% | mean_ev=0.0751 | model-market=0.0703 | stale=58.3% | age>120m=27.5%
- `rebounds | 26-34`: rows=399 | under_share=39.85% | mean_ev=0.0670 | model-market=0.0660 | stale=52.6% | age>120m=25.3%
- `rebounds | 34+`: rows=46 | under_share=32.61% | mean_ev=0.0819 | model-market=0.0725 | stale=50.0% | age>120m=30.4%
- `rebounds | <18`: rows=131 | under_share=96.95% | mean_ev=0.1557 | model-market=0.1118 | stale=78.6% | age>120m=13.0%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=11 | under_share=81.82% | mean_ev=0.2240 | model-market=0.1623 | stale=81.8% | age>120m=9.1%
- `assists | 20+`: rows=608 | under_share=66.12% | mean_ev=0.0985 | model-market=0.0818 | stale=59.2% | age>120m=24.2%
- `assists | 5-9`: rows=9 | under_share=100.00% | mean_ev=0.3313 | model-market=0.2031 | stale=66.7% | age>120m=0.0%
- `assists | <5`: rows=4 | under_share=100.00% | mean_ev=0.4015 | model-market=0.2538 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=17 | under_share=52.94% | mean_ev=0.2154 | model-market=0.1425 | stale=82.4% | age>120m=5.9%
- `points | 20+`: rows=952 | under_share=38.03% | mean_ev=0.1024 | model-market=0.0838 | stale=52.9% | age>120m=26.6%
- `points | 5-9`: rows=12 | under_share=83.33% | mean_ev=0.1969 | model-market=0.1343 | stale=58.3% | age>120m=16.7%
- `points | <5`: rows=4 | under_share=75.00% | mean_ev=0.1829 | model-market=0.1312 | stale=100.0% | age>120m=0.0%
- `rebounds | 10-19`: rows=20 | under_share=70.00% | mean_ev=0.1234 | model-market=0.0928 | stale=85.0% | age>120m=5.0%
- `rebounds | 20+`: rows=757 | under_share=52.05% | mean_ev=0.0837 | model-market=0.0746 | stale=57.5% | age>120m=24.7%
- `rebounds | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.1133 | model-market=0.0973 | stale=57.1% | age>120m=28.6%
- `rebounds | <5`: rows=3 | under_share=100.00% | mean_ev=0.0399 | model-market=0.0550 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=67.09% (95% CI [0.6327, 0.7074], p=0.000000) | stale_flag OR=3.700 (p=0.000000) | line_age OR=0.479 (p=0.000200) | fresh<=5m under=71.07% (n=484, p=0.000000) | age>120m under=54.05% (n=148, p=0.365944)
- `points`: +EV under share=38.98% (95% CI [0.3593, 0.4211], p=0.000000) | stale_flag OR=0.605 (p=0.000144) | line_age OR=1.928 (p=0.000010) | fresh<=5m under=34.84% (n=729, p=0.000000) | age>120m under=50.78% (n=256, p=0.851315)
- `rebounds`: +EV under share=52.99% (95% CI [0.4943, 0.5652], p=0.101002) | stale_flag OR=1.796 (p=0.000066) | line_age OR=0.786 (p=0.156512) | fresh<=5m under=54.44% (n=597, p=0.033232) | age>120m under=48.42% (n=190, p=0.716905)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.12356 mean_over=0.07005 diff(under-over)=0.05355 95% CI [0.03800, 0.06879] p=0.000000 (n_under=424 n_over=208)
- `points`: mean_under=0.14239 mean_over=0.08245 diff(under-over)=0.05976 95% CI [0.04521, 0.07487] p=0.000000 (n_under=384 n_over=601)
- `rebounds`: mean_under=0.08823 mean_over=0.08095 diff(under-over)=0.00731 95% CI [-0.00509, 0.01949] p=0.232800 (n_under=417 n_over=370)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=67.09% sd=0.0931 min=53.03% max=76.84% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=38.44% sd=0.0573 min=29.61% max=45.66% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=53.93% sd=0.0697 min=43.81% max=63.11% all_folds_under_gt_0.5=no

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=8158 edge_pos_rate=29.47% converged=yes null_dev=9892.213 resid_dev=9827.334 AIC=9845.334 | terms=side + stat + book + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `feed_age_bucket`: p=0.000000 dev=9861.226 df=1
  - `line_bucket`: p=0.000992 dev=9843.617 df=3
  - `stat`: p=0.002412 dev=9839.389 df=2
  - `side`: p=0.380720 dev=9828.103 df=1
  - `book`: p=0.761746 dev=9827.426 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 4079 | parsed `n_games_value` rows: 4079.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
