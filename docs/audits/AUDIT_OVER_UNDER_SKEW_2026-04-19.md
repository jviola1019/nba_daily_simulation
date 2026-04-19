# Over/Under Skew Audit (2026-04-19)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-14.csv`
- Resolved non-push rows (points/rebounds/assists): 5069
- Line timestamp parse: 5069/5069
- Commence timestamp parse: 5069/5069
- Valid line-age rows: 5069/5069
- Valid minutes-context rows: 5069/5069

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=1340 | actual_over=48.3% | +EV over=233 under=511 (ratio=2.193) | model-market over=-0.0283 under=0.0283
- `points`: rows=1942 | actual_over=48.0% | +EV over=783 under=436 (ratio=0.557) | model-market over=0.0036 under=-0.0036
- `rebounds`: rows=1787 | actual_over=48.1% | +EV over=424 under=550 (ratio=1.297) | model-market over=-0.0083 under=0.0083

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=232 | stake_u=148.15 | profit_u=-14.85 | ROI=-10.02%
- `assists/under`: bets=510 | stake_u=388.99 | profit_u=9.30 | ROI=2.39%
- `points/over`: bets=782 | stake_u=553.68 | profit_u=-55.50 | ROI=-10.02%
- `points/under`: bets=436 | stake_u=359.80 | profit_u=-23.85 | ROI=-6.63%
- `rebounds/over`: bets=419 | stake_u=276.74 | profit_u=16.86 | ROI=6.09%
- `rebounds/under`: bets=550 | stake_u=358.28 | profit_u=-9.33 | ROI=-2.60%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=1340): model ll=0.6850 brier=0.2458 ece=0.0197 | delta ll(model-market)=0.0048 delta brier=0.0022 delta ece=-0.0116
- `assists/under` (n=1340): model ll=0.6850 brier=0.2458 ece=0.0197 | delta ll(model-market)=0.0048 delta brier=0.0022 delta ece=-0.0139
- `points/over` (n=1942): model ll=0.7112 brier=0.2581 ece=0.0613 | delta ll(model-market)=0.0195 delta brier=0.0088 delta ece=0.0421
- `points/under` (n=1942): model ll=0.7112 brier=0.2581 ece=0.0613 | delta ll(model-market)=0.0195 delta brier=0.0088 delta ece=0.0421
- `rebounds/over` (n=1787): model ll=0.6913 brier=0.2489 ece=0.0188 | delta ll(model-market)=0.0010 delta brier=0.0003 delta ece=0.0021
- `rebounds/under` (n=1787): model ll=0.6913 brier=0.2489 ece=0.0188 | delta ll(model-market)=0.0010 delta brier=0.0003 delta ece=0.0021

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1912 | median_age=0.0 min | p90_age=1440.0 min | age>60m=15.6% | stale_flag=74.9%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1767 | median_age=0.0 min | p90_age=1440.0 min | age>60m=15.9% | stale_flag=75.1%
- `assists | bettingpros_scrape | DraftKings`: rows=1326 | median_age=0.0 min | p90_age=1440.0 min | age>60m=15.6% | stale_flag=76.7%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=30 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=70.0% | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=20 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=75.0% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=14 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=71.4% | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=173 | under_share=69.36% | mean_ev=0.0854 | model-market=0.0752 | stale=70.5% | age>120m=21.4%
- `assists | 26-34`: rows=396 | under_share=62.12% | mean_ev=0.0641 | model-market=0.0634 | stale=64.4% | age>120m=21.7%
- `assists | 34+`: rows=56 | under_share=50.00% | mean_ev=0.0761 | model-market=0.0710 | stale=62.5% | age>120m=16.1%
- `assists | <18`: rows=119 | under_share=98.32% | mean_ev=0.3168 | model-market=0.2004 | stale=92.4% | age>120m=6.7%
- `points | 18-26`: rows=326 | under_share=31.60% | mean_ev=0.0853 | model-market=0.0747 | stale=64.4% | age>120m=23.6%
- `points | 26-34`: rows=583 | under_share=20.75% | mean_ev=0.0806 | model-market=0.0726 | stale=61.4% | age>120m=22.6%
- `points | 34+`: rows=84 | under_share=10.71% | mean_ev=0.0979 | model-market=0.0818 | stale=64.3% | age>120m=22.6%
- `points | <18`: rows=226 | under_share=89.82% | mean_ev=0.1956 | model-market=0.1329 | stale=81.9% | age>120m=11.5%
- `rebounds | 18-26`: rows=253 | under_share=58.10% | mean_ev=0.0730 | model-market=0.0692 | stale=67.2% | age>120m=22.9%
- `rebounds | 26-34`: rows=482 | under_share=42.95% | mean_ev=0.0637 | model-market=0.0640 | stale=64.1% | age>120m=19.1%
- `rebounds | 34+`: rows=57 | under_share=31.58% | mean_ev=0.0709 | model-market=0.0669 | stale=64.9% | age>120m=22.8%
- `rebounds | <18`: rows=182 | under_share=97.80% | mean_ev=0.1484 | model-market=0.1086 | stale=85.2% | age>120m=9.9%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=15 | under_share=80.00% | mean_ev=0.1956 | model-market=0.1461 | stale=86.7% | age>120m=6.7%
- `assists | 20+`: rows=715 | under_share=67.83% | mean_ev=0.1036 | model-market=0.0847 | stale=69.7% | age>120m=19.4%
- `assists | 5-9`: rows=9 | under_share=100.00% | mean_ev=0.3313 | model-market=0.2031 | stale=66.7% | age>120m=0.0%
- `assists | <5`: rows=5 | under_share=100.00% | mean_ev=0.4308 | model-market=0.2705 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=23 | under_share=47.83% | mean_ev=0.1918 | model-market=0.1304 | stale=87.0% | age>120m=8.7%
- `points | 20+`: rows=1177 | under_share=34.75% | mean_ev=0.1004 | model-market=0.0828 | stale=65.7% | age>120m=21.2%
- `points | 5-9`: rows=13 | under_share=84.62% | mean_ev=0.2159 | model-market=0.1456 | stale=61.5% | age>120m=15.4%
- `points | <5`: rows=6 | under_share=83.33% | mean_ev=0.3183 | model-market=0.1969 | stale=100.0% | age>120m=16.7%
- `rebounds | 10-19`: rows=24 | under_share=62.50% | mean_ev=0.1154 | model-market=0.0894 | stale=87.5% | age>120m=4.2%
- `rebounds | 20+`: rows=939 | under_share=55.91% | mean_ev=0.0810 | model-market=0.0731 | stale=68.4% | age>120m=19.0%
- `rebounds | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.1133 | model-market=0.0973 | stale=57.1% | age>120m=28.6%
- `rebounds | <5`: rows=4 | under_share=100.00% | mean_ev=0.1409 | model-market=0.1163 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=68.68% (95% CI [0.6521, 0.7200], p=0.000000) | stale_flag OR=3.780 (p=0.000000) | line_age OR=0.429 (p=0.000013) | fresh<=5m under=72.35% (n=604, p=0.000000) | age>120m under=52.86% (n=140, p=0.554269)
- `points`: +EV under share=35.77% (95% CI [0.3307, 0.3853], p=0.000000) | stale_flag OR=0.581 (p=0.000017) | line_age OR=1.659 (p=0.000527) | fresh<=5m under=33.26% (n=965, p=0.000000) | age>120m under=45.28% (n=254, p=0.148835)
- `rebounds`: +EV under share=56.47% (95% CI [0.5329, 0.5961], p=0.000061) | stale_flag OR=2.409 (p=0.000000) | line_age OR=0.576 (p=0.000880) | fresh<=5m under=59.02% (n=793, p=0.000000) | age>120m under=45.30% (n=181, p=0.234245)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.12995 mean_over=0.06746 diff(under-over)=0.06277 95% CI [0.04904, 0.07701] p=0.000000 (n_under=511 n_over=233)
- `points`: mean_under=0.15195 mean_over=0.07789 diff(under-over)=0.07411 95% CI [0.05991, 0.08880] p=0.000000 (n_under=436 n_over=783)
- `rebounds`: mean_under=0.08687 mean_over=0.07651 diff(under-over)=0.01033 95% CI [-0.00053, 0.02103] p=0.062800 (n_under=550 n_over=424)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=69.73% sd=0.0794 min=64.29% max=83.19% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=34.42% sd=0.0713 min=24.73% max=43.77% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=58.25% sd=0.0714 min=51.14% max=67.38% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=10138 edge_pos_rate=28.97% converged=yes null_dev=12203.815 resid_dev=12128.422 AIC=12146.422 | terms=side + stat + book + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `feed_age_bucket`: p=0.000000 dev=12155.741 df=1
  - `line_bucket`: p=0.000007 dev=12155.187 df=3
  - `stat`: p=0.000125 dev=12146.403 df=2
  - `side`: p=0.373318 dev=12129.215 df=1
  - `book`: p=0.670371 dev=12128.603 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 5069 | parsed `n_games_value` rows: 5069.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
