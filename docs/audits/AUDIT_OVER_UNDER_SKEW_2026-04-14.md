# Over/Under Skew Audit (2026-04-14)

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
- Source file: `backtest/results/walk_forward_2026-01-04_2026-04-02.csv`
- Resolved non-push rows (points/rebounds/assists): 5031
- Line timestamp parse: 5031/5031
- Commence timestamp parse: 5031/5031
- Valid line-age rows: 5031/5031
- Valid minutes-context rows: 5031/5031

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=1330 | actual_over=48.3% | +EV over=231 under=507 (ratio=2.195) | model-market over=-0.0283 under=0.0283
- `points`: rows=1927 | actual_over=48.0% | +EV over=775 under=429 (ratio=0.554) | model-market over=0.0037 under=-0.0037
- `rebounds`: rows=1774 | actual_over=48.1% | +EV over=421 under=544 (ratio=1.292) | model-market over=-0.0082 under=0.0082

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=230 | stake_u=146.22 | profit_u=-12.92 | ROI=-8.84%
- `assists/under`: bets=506 | stake_u=385.02 | profit_u=9.80 | ROI=2.54%
- `points/over`: bets=774 | stake_u=548.67 | profit_u=-54.24 | ROI=-9.89%
- `points/under`: bets=429 | stake_u=355.13 | profit_u=-22.91 | ROI=-6.45%
- `rebounds/over`: bets=416 | stake_u=273.56 | profit_u=20.04 | ROI=7.33%
- `rebounds/under`: bets=544 | stake_u=352.26 | profit_u=-8.25 | ROI=-2.34%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=1330): model ll=0.6849 brier=0.2457 ece=0.0197 | delta ll(model-market)=0.0045 delta brier=0.0021 delta ece=-0.0108
- `assists/under` (n=1330): model ll=0.6849 brier=0.2457 ece=0.0197 | delta ll(model-market)=0.0045 delta brier=0.0021 delta ece=-0.0131
- `points/over` (n=1927): model ll=0.7111 brier=0.2581 ece=0.0604 | delta ll(model-market)=0.0193 delta brier=0.0088 delta ece=0.0413
- `points/under` (n=1927): model ll=0.7111 brier=0.2581 ece=0.0604 | delta ll(model-market)=0.0193 delta brier=0.0088 delta ece=0.0413
- `rebounds/over` (n=1774): model ll=0.6908 brier=0.2486 ece=0.0174 | delta ll(model-market)=0.0006 delta brier=0.0000 delta ece=0.0009
- `rebounds/under` (n=1774): model ll=0.6908 brier=0.2486 ece=0.0174 | delta ll(model-market)=0.0006 delta brier=0.0000 delta ece=0.0009

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1897 | median_age=0.0 min | p90_age=1440.0 min | age>60m=15.8% | stale_flag=75.5%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1754 | median_age=0.0 min | p90_age=1440.0 min | age>60m=16.0% | stale_flag=75.7%
- `assists | bettingpros_scrape | DraftKings`: rows=1316 | median_age=0.0 min | p90_age=1440.0 min | age>60m=15.7% | stale_flag=77.3%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=30 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=70.0% | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=20 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=75.0% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=14 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=71.4% | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=171 | under_share=69.59% | mean_ev=0.0858 | model-market=0.0754 | stale=71.3% | age>120m=21.6%
- `assists | 26-34`: rows=392 | under_share=61.99% | mean_ev=0.0638 | model-market=0.0632 | stale=65.1% | age>120m=21.9%
- `assists | 34+`: rows=56 | under_share=50.00% | mean_ev=0.0761 | model-market=0.0710 | stale=62.5% | age>120m=16.1%
- `assists | <18`: rows=119 | under_share=98.32% | mean_ev=0.3168 | model-market=0.2004 | stale=92.4% | age>120m=6.7%
- `points | 18-26`: rows=322 | under_share=31.68% | mean_ev=0.0853 | model-market=0.0747 | stale=65.2% | age>120m=23.9%
- `points | 26-34`: rows=573 | under_share=20.24% | mean_ev=0.0806 | model-market=0.0726 | stale=62.5% | age>120m=23.0%
- `points | 34+`: rows=84 | under_share=10.71% | mean_ev=0.0979 | model-market=0.0818 | stale=64.3% | age>120m=22.6%
- `points | <18`: rows=225 | under_share=89.78% | mean_ev=0.1961 | model-market=0.1331 | stale=82.2% | age>120m=11.6%
- `rebounds | 18-26`: rows=250 | under_share=58.40% | mean_ev=0.0727 | model-market=0.0691 | stale=68.0% | age>120m=23.2%
- `rebounds | 26-34`: rows=477 | under_share=42.56% | mean_ev=0.0634 | model-market=0.0639 | stale=64.8% | age>120m=19.3%
- `rebounds | 34+`: rows=57 | under_share=31.58% | mean_ev=0.0709 | model-market=0.0669 | stale=64.9% | age>120m=22.8%
- `rebounds | <18`: rows=181 | under_share=97.79% | mean_ev=0.1488 | model-market=0.1088 | stale=85.6% | age>120m=9.9%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=15 | under_share=80.00% | mean_ev=0.1956 | model-market=0.1461 | stale=86.7% | age>120m=6.7%
- `assists | 20+`: rows=709 | under_share=67.84% | mean_ev=0.1038 | model-market=0.0848 | stale=70.2% | age>120m=19.6%
- `assists | 5-9`: rows=9 | under_share=100.00% | mean_ev=0.3313 | model-market=0.2031 | stale=66.7% | age>120m=0.0%
- `assists | <5`: rows=5 | under_share=100.00% | mean_ev=0.4308 | model-market=0.2705 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=23 | under_share=47.83% | mean_ev=0.1918 | model-market=0.1304 | stale=87.0% | age>120m=8.7%
- `points | 20+`: rows=1162 | under_share=34.60% | mean_ev=0.1006 | model-market=0.0829 | stale=66.5% | age>120m=21.4%
- `points | 5-9`: rows=13 | under_share=84.62% | mean_ev=0.2159 | model-market=0.1456 | stale=61.5% | age>120m=15.4%
- `points | <5`: rows=6 | under_share=83.33% | mean_ev=0.3183 | model-market=0.1969 | stale=100.0% | age>120m=16.7%
- `rebounds | 10-19`: rows=24 | under_share=62.50% | mean_ev=0.1154 | model-market=0.0894 | stale=87.5% | age>120m=4.2%
- `rebounds | 20+`: rows=930 | under_share=55.81% | mean_ev=0.0809 | model-market=0.0731 | stale=69.0% | age>120m=19.1%
- `rebounds | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.1133 | model-market=0.0973 | stale=57.1% | age>120m=28.6%
- `rebounds | <5`: rows=4 | under_share=100.00% | mean_ev=0.1409 | model-market=0.1163 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=68.70% (95% CI [0.6522, 0.7203], p=0.000000) | stale_flag OR=3.861 (p=0.000000) | line_age OR=0.428 (p=0.000012) | fresh<=5m under=72.41% (n=598, p=0.000000) | age>120m under=52.86% (n=140, p=0.554269)
- `points`: +EV under share=35.63% (95% CI [0.3292, 0.3841], p=0.000000) | stale_flag OR=0.583 (p=0.000023) | line_age OR=1.675 (p=0.000389) | fresh<=5m under=33.05% (n=950, p=0.000000) | age>120m under=45.28% (n=254, p=0.148835)
- `rebounds`: +EV under share=56.37% (95% CI [0.5318, 0.5953], p=0.000084) | stale_flag OR=2.487 (p=0.000000) | line_age OR=0.578 (p=0.001145) | fresh<=5m under=58.93% (n=784, p=0.000001) | age>120m under=45.30% (n=181, p=0.234245)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.13041 mean_over=0.06726 diff(under-over)=0.06344 95% CI [0.04931, 0.07748] p=0.000000 (n_under=507 n_over=231)
- `points`: mean_under=0.15294 mean_over=0.07792 diff(under-over)=0.07514 95% CI [0.06091, 0.08964] p=0.000000 (n_under=429 n_over=775)
- `rebounds`: mean_under=0.08679 mean_over=0.07639 diff(under-over)=0.01054 95% CI [-0.00044, 0.02114] p=0.061600 (n_under=544 n_over=421)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=69.70% sd=0.0796 min=64.13% max=83.19% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=34.03% sd=0.0782 min=22.75% max=43.77% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=58.12% sd=0.0719 min=51.14% max=67.38% all_folds_under_gt_0.5=yes

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=10062 edge_pos_rate=28.89% converged=yes null_dev=12097.980 resid_dev=12020.772 AIC=12038.772 | terms=side + stat + book + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `feed_age_bucket`: p=0.000000 dev=12048.961 df=1
  - `line_bucket`: p=0.000002 dev=12049.657 df=3
  - `stat`: p=0.000209 dev=12037.720 df=2
  - `side`: p=0.434458 dev=12021.383 df=1
  - `book`: p=0.665393 dev=12020.959 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 5031 | parsed `n_games_value` rows: 5031.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
