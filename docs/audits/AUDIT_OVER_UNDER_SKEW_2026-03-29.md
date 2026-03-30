# Over/Under Skew Audit (2026-03-29)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-03-27.csv`
- Resolved non-push rows (points/rebounds/assists): 4486
- Line timestamp parse: 4486/4486
- Commence timestamp parse: 4486/4486
- Valid line-age rows: 4486/4486
- Valid minutes-context rows: 4486/4486

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=1192 | actual_over=48.5% | +EV over=168 under=477 (ratio=2.839) | model-market over=-0.0336 under=0.0336
- `points`: rows=1718 | actual_over=48.1% | +EV over=672 under=362 (ratio=0.539) | model-market over=0.0025 under=-0.0025
- `rebounds`: rows=1576 | actual_over=47.6% | +EV over=334 under=497 (ratio=1.488) | model-market over=-0.0111 under=0.0111

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=168 | stake_u=93.83 | profit_u=-12.57 | ROI=-13.40%
- `assists/under`: bets=476 | stake_u=365.40 | profit_u=10.39 | ROI=2.84%
- `points/over`: bets=671 | stake_u=480.36 | profit_u=-42.86 | ROI=-8.92%
- `points/under`: bets=362 | stake_u=314.14 | profit_u=-22.38 | ROI=-7.13%
- `rebounds/over`: bets=330 | stake_u=202.19 | profit_u=23.63 | ROI=11.69%
- `rebounds/under`: bets=497 | stake_u=314.54 | profit_u=-0.32 | ROI=-0.10%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=1192): model ll=0.6866 brier=0.2465 ece=0.0265 | delta ll(model-market)=0.0048 delta brier=0.0022 delta ece=-0.0008
- `assists/under` (n=1192): model ll=0.6866 brier=0.2465 ece=0.0265 | delta ll(model-market)=0.0048 delta brier=0.0022 delta ece=-0.0042
- `points/over` (n=1718): model ll=0.7113 brier=0.2581 ece=0.0564 | delta ll(model-market)=0.0197 delta brier=0.0089 delta ece=0.0387
- `points/under` (n=1718): model ll=0.7113 brier=0.2581 ece=0.0564 | delta ll(model-market)=0.0197 delta brier=0.0089 delta ece=0.0387
- `rebounds/over` (n=1576): model ll=0.6889 brier=0.2476 ece=0.0196 | delta ll(model-market)=-0.0012 delta brier=-0.0009 delta ece=-0.0022
- `rebounds/under` (n=1576): model ll=0.6889 brier=0.2476 ece=0.0196 | delta ll(model-market)=-0.0012 delta brier=-0.0009 delta ece=-0.0022

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1690 | median_age=0.0 min | p90_age=1440.0 min | age>60m=11.7% | stale_flag=82.1%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1560 | median_age=0.0 min | p90_age=1440.0 min | age>60m=11.7% | stale_flag=82.4%
- `assists | bettingpros_scrape | DraftKings`: rows=1181 | median_age=0.0 min | p90_age=1440.0 min | age>60m=11.5% | stale_flag=84.0%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=28 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=75.0% | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=16 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=93.8% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=11 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=81.8% | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=148 | under_share=74.32% | mean_ev=0.0908 | model-market=0.0779 | stale=78.4% | age>120m=16.9%
- `assists | 26-34`: rows=336 | under_share=68.15% | mean_ev=0.0627 | model-market=0.0625 | stale=73.5% | age>120m=16.4%
- `assists | 34+`: rows=47 | under_share=53.19% | mean_ev=0.0761 | model-market=0.0710 | stale=72.3% | age>120m=10.6%
- `assists | <18`: rows=114 | under_share=99.12% | mean_ev=0.3277 | model-market=0.2061 | stale=94.7% | age>120m=5.3%
- `points | 18-26`: rows=266 | under_share=28.57% | mean_ev=0.0860 | model-market=0.0749 | stale=73.3% | age>120m=19.2%
- `points | 26-34`: rows=485 | under_share=19.18% | mean_ev=0.0810 | model-market=0.0727 | stale=71.1% | age>120m=18.1%
- `points | 34+`: rows=74 | under_share=8.11% | mean_ev=0.0979 | model-market=0.0818 | stale=71.6% | age>120m=17.6%
- `points | <18`: rows=209 | under_share=89.47% | mean_ev=0.2039 | model-market=0.1373 | stale=85.2% | age>120m=9.6%
- `rebounds | 18-26`: rows=209 | under_share=61.72% | mean_ev=0.0740 | model-market=0.0696 | stale=76.6% | age>120m=16.7%
- `rebounds | 26-34`: rows=404 | under_share=45.79% | mean_ev=0.0618 | model-market=0.0628 | stale=74.0% | age>120m=14.1%
- `rebounds | 34+`: rows=49 | under_share=32.65% | mean_ev=0.0689 | model-market=0.0656 | stale=75.5% | age>120m=14.3%
- `rebounds | <18`: rows=169 | under_share=98.82% | mean_ev=0.1538 | model-market=0.1113 | stale=89.3% | age>120m=7.1%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=15 | under_share=80.00% | mean_ev=0.1956 | model-market=0.1461 | stale=86.7% | age>120m=6.7%
- `assists | 20+`: rows=616 | under_share=73.21% | mean_ev=0.1094 | model-market=0.0877 | stale=78.1% | age>120m=14.6%
- `assists | 5-9`: rows=9 | under_share=100.00% | mean_ev=0.3313 | model-market=0.2031 | stale=66.7% | age>120m=0.0%
- `assists | <5`: rows=5 | under_share=100.00% | mean_ev=0.4308 | model-market=0.2705 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=23 | under_share=47.83% | mean_ev=0.1918 | model-market=0.1304 | stale=87.0% | age>120m=8.7%
- `points | 20+`: rows=995 | under_share=33.87% | mean_ev=0.1037 | model-market=0.0846 | stale=74.2% | age>120m=17.0%
- `points | 5-9`: rows=10 | under_share=90.00% | mean_ev=0.2526 | model-market=0.1653 | stale=70.0% | age>120m=0.0%
- `points | <5`: rows=6 | under_share=83.33% | mean_ev=0.3183 | model-market=0.1969 | stale=100.0% | age>120m=16.7%
- `rebounds | 10-19`: rows=24 | under_share=62.50% | mean_ev=0.1154 | model-market=0.0894 | stale=87.5% | age>120m=4.2%
- `rebounds | 20+`: rows=798 | under_share=59.27% | mean_ev=0.0824 | model-market=0.0737 | stale=77.4% | age>120m=13.8%
- `rebounds | 5-9`: rows=5 | under_share=100.00% | mean_ev=0.1368 | model-market=0.1113 | stale=80.0% | age>120m=0.0%
- `rebounds | <5`: rows=4 | under_share=100.00% | mean_ev=0.1409 | model-market=0.1163 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=73.95% (95% CI [0.7038, 0.7730], p=0.000000) | stale_flag OR=2.867 (p=0.000000) | line_age OR=0.506 (p=0.004612) | fresh<=5m under=75.99% (n=554, p=0.000000) | age>120m under=61.54% (n=91, p=0.035450)
- `points`: +EV under share=35.01% (95% CI [0.3210, 0.3800], p=0.000000) | stale_flag OR=0.470 (p=0.000000) | line_age OR=1.737 (p=0.001194) | fresh<=5m under=32.83% (n=862, p=0.000000) | age>120m under=45.93% (n=172, p=0.321574)
- `rebounds`: +EV under share=59.81% (95% CI [0.5638, 0.6316], p=0.000000) | stale_flag OR=2.040 (p=0.000027) | line_age OR=0.593 (p=0.012355) | fresh<=5m under=61.53% (n=720, p=0.000000) | age>120m under=48.65% (n=111, p=0.849550)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.13516 mean_over=0.06537 diff(under-over)=0.06992 95% CI [0.05473, 0.08482] p=0.000000 (n_under=477 n_over=168)
- `points`: mean_under=0.16636 mean_over=0.07710 diff(under-over)=0.08938 95% CI [0.07233, 0.10609] p=0.000000 (n_under=362 n_over=672)
- `rebounds`: mean_under=0.08868 mean_over=0.07705 diff(under-over)=0.01166 95% CI [-0.00090, 0.02389] p=0.061200 (n_under=497 n_over=334)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=73.98% sd=0.0740 min=66.28% max=86.11% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=33.47% sd=0.0924 min=20.78% max=45.99% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=60.80% sd=0.0537 min=55.20% max=67.18% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=8972 edge_pos_rate=27.98% converged=yes null_dev=10635.872 resid_dev=10568.955 AIC=10586.955 | terms=side + stat + book + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `line_bucket`: p=0.000091 dev=10590.269 df=3
  - `feed_age_bucket`: p=0.000126 dev=10583.655 df=1
  - `side`: p=0.000317 dev=10581.922 df=1
  - `stat`: p=0.001929 dev=10581.457 df=2
  - `book`: p=0.336127 dev=10569.881 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 4486 | parsed `n_games_value` rows: 4486.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
