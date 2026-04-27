# Over/Under Skew Audit (2026-04-24)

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
- Resolved non-push rows (points/rebounds/assists): 4363
- Line timestamp parse: 4363/4363
- Commence timestamp parse: 4363/4363
- Valid line-age rows: 4363/4363
- Valid minutes-context rows: 4363/4363

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=1174 | actual_over=49.1% | +EV over=219 under=460 (ratio=2.100) | model-market over=-0.0257 under=0.0257
- `points`: rows=1662 | actual_over=47.7% | +EV over=638 under=419 (ratio=0.657) | model-market over=0.0022 under=-0.0022
- `rebounds`: rows=1527 | actual_over=48.2% | +EV over=380 under=451 (ratio=1.187) | model-market over=-0.0053 under=0.0053

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=218 | stake_u=145.61 | profit_u=-15.17 | ROI=-10.42%
- `assists/under`: bets=459 | stake_u=352.69 | profit_u=-8.74 | ROI=-2.48%
- `points/over`: bets=637 | stake_u=445.39 | profit_u=-63.16 | ROI=-14.18%
- `points/under`: bets=419 | stake_u=332.96 | profit_u=-18.36 | ROI=-5.52%
- `rebounds/over`: bets=376 | stake_u=256.55 | profit_u=10.86 | ROI=4.23%
- `rebounds/under`: bets=451 | stake_u=296.52 | profit_u=-11.23 | ROI=-3.79%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=1174): model ll=0.6954 brier=0.2507 ece=0.0249 | delta ll(model-market)=0.0120 delta brier=0.0055 delta ece=0.0086
- `assists/under` (n=1174): model ll=0.6954 brier=0.2507 ece=0.0249 | delta ll(model-market)=0.0120 delta brier=0.0055 delta ece=0.0086
- `points/over` (n=1662): model ll=0.7130 brier=0.2591 ece=0.0692 | delta ll(model-market)=0.0204 delta brier=0.0093 delta ece=0.0467
- `points/under` (n=1662): model ll=0.7130 brier=0.2591 ece=0.0692 | delta ll(model-market)=0.0204 delta brier=0.0093 delta ece=0.0467
- `rebounds/over` (n=1527): model ll=0.6956 brier=0.2510 ece=0.0247 | delta ll(model-market)=0.0032 delta brier=0.0014 delta ece=0.0002
- `rebounds/under` (n=1527): model ll=0.6956 brier=0.2510 ece=0.0247 | delta ll(model-market)=0.0032 delta brier=0.0014 delta ece=0.0021

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=1632 | median_age=0.0 min | p90_age=1440.0 min | age>60m=19.2% | stale_flag=63.8%
- `rebounds | bettingpros_scrape | DraftKings`: rows=1507 | median_age=0.0 min | p90_age=1440.0 min | age>60m=19.7% | stale_flag=63.6%
- `assists | bettingpros_scrape | DraftKings`: rows=1160 | median_age=0.0 min | p90_age=1440.0 min | age>60m=19.3% | stale_flag=65.3%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=30 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=70.0% | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=20 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=75.0% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=14 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=71.4% | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=157 | under_share=68.15% | mean_ev=0.0874 | model-market=0.0759 | stale=63.7% | age>120m=24.8%
- `assists | 26-34`: rows=376 | under_share=62.23% | mean_ev=0.0665 | model-market=0.0646 | stale=52.7% | age>120m=26.1%
- `assists | 34+`: rows=59 | under_share=57.63% | mean_ev=0.0751 | model-market=0.0708 | stale=45.8% | age>120m=22.0%
- `assists | <18`: rows=87 | under_share=97.70% | mean_ev=0.3128 | model-market=0.1966 | stale=87.4% | age>120m=9.2%
- `points | 18-26`: rows=282 | under_share=35.82% | mean_ev=0.0891 | model-market=0.0767 | stale=54.3% | age>120m=27.7%
- `points | 26-34`: rows=525 | under_share=25.52% | mean_ev=0.0844 | model-market=0.0746 | stale=46.9% | age>120m=27.8%
- `points | 34+`: rows=79 | under_share=27.85% | mean_ev=0.0969 | model-market=0.0814 | stale=44.3% | age>120m=25.3%
- `points | <18`: rows=171 | under_share=94.74% | mean_ev=0.1910 | model-market=0.1301 | stale=73.1% | age>120m=14.0%
- `rebounds | 18-26`: rows=216 | under_share=54.63% | mean_ev=0.0744 | model-market=0.0700 | stale=57.4% | age>120m=26.9%
- `rebounds | 26-34`: rows=422 | under_share=41.71% | mean_ev=0.0658 | model-market=0.0653 | stale=51.9% | age>120m=25.4%
- `rebounds | 34+`: rows=60 | under_share=46.67% | mean_ev=0.0721 | model-market=0.0682 | stale=50.0% | age>120m=25.0%
- `rebounds | <18`: rows=133 | under_share=96.99% | mean_ev=0.1543 | model-market=0.1111 | stale=78.2% | age>120m=12.8%

## N-Games Slice (+EV picks only)
Source: `output/audit_ou_n_games_bucket_latest.csv`

- `assists | 10-19`: rows=12 | under_share=83.33% | mean_ev=0.2129 | model-market=0.1554 | stale=83.3% | age>120m=8.3%
- `assists | 20+`: rows=654 | under_share=66.82% | mean_ev=0.0967 | model-market=0.0807 | stale=58.3% | age>120m=24.0%
- `assists | 5-9`: rows=9 | under_share=100.00% | mean_ev=0.3313 | model-market=0.2031 | stale=66.7% | age>120m=0.0%
- `assists | <5`: rows=4 | under_share=100.00% | mean_ev=0.4015 | model-market=0.2538 | stale=100.0% | age>120m=0.0%
- `points | 10-19`: rows=18 | under_share=55.56% | mean_ev=0.2084 | model-market=0.1390 | stale=83.3% | age>120m=5.6%
- `points | 20+`: rows=1023 | under_share=38.71% | mean_ev=0.1006 | model-market=0.0829 | stale=52.1% | age>120m=25.9%
- `points | 5-9`: rows=12 | under_share=83.33% | mean_ev=0.1969 | model-market=0.1343 | stale=58.3% | age>120m=16.7%
- `points | <5`: rows=4 | under_share=75.00% | mean_ev=0.1829 | model-market=0.1312 | stale=100.0% | age>120m=0.0%
- `rebounds | 10-19`: rows=21 | under_share=66.67% | mean_ev=0.1223 | model-market=0.0922 | stale=81.0% | age>120m=4.8%
- `rebounds | 20+`: rows=800 | under_share=53.50% | mean_ev=0.0815 | model-market=0.0735 | stale=56.6% | age>120m=24.2%
- `rebounds | 5-9`: rows=7 | under_share=85.71% | mean_ev=0.1133 | model-market=0.0973 | stale=57.1% | age>120m=28.6%
- `rebounds | <5`: rows=3 | under_share=100.00% | mean_ev=0.0399 | model-market=0.0550 | stale=100.0% | age>120m=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=67.75% (95% CI [0.6409, 0.7125], p=0.000000) | stale_flag OR=3.453 (p=0.000000) | line_age OR=0.470 (p=0.000064) | fresh<=5m under=71.79% (n=521, p=0.000000) | age>120m under=54.43% (n=158, p=0.301016)
- `points`: +EV under share=39.64% (95% CI [0.3668, 0.4266], p=0.000000) | stale_flag OR=0.677 (p=0.002039) | line_age OR=1.697 (p=0.000226) | fresh<=5m under=36.38% (n=789, p=0.000000) | age>120m under=49.25% (n=268, p=0.854642)
- `rebounds`: +EV under share=54.27% (95% CI [0.5081, 0.5770], p=0.015121) | stale_flag OR=1.784 (p=0.000044) | line_age OR=0.747 (p=0.085444) | fresh<=5m under=55.99% (n=634, p=0.002866) | age>120m under=48.73% (n=197, p=0.775739)

## Bootstrap Edge Difference (+EV only)
Source: `output/audit_ou_edge_bootstrap_latest.csv`

- `assists`: mean_under=0.11985 mean_over=0.06964 diff(under-over)=0.05025 95% CI [0.03631, 0.06416] p=0.000000 (n_under=460 n_over=219)
- `points`: mean_under=0.13662 mean_over=0.08232 diff(under-over)=0.05426 95% CI [0.04026, 0.06872] p=0.000000 (n_under=419 n_over=638)
- `rebounds`: mean_under=0.08487 mean_over=0.08005 diff(under-over)=0.00482 95% CI [-0.00696, 0.01631] p=0.422400 (n_under=451 n_over=380)

## Time-Blocked K-Fold Skew Stability
Sources:
- `output/audit_ou_skew_kfold_latest.csv`
- `output/audit_ou_skew_kfold_summary_latest.csv`

- `assists`: folds=5 mean_under_share=67.97% sd=0.0864 min=55.97% max=78.26% all_folds_under_gt_0.5=yes
- `points`: folds=5 mean_under_share=39.13% sd=0.0599 min=29.61% max=44.44% all_folds_under_gt_0.5=no
- `rebounds`: folds=5 mean_under_share=55.38% sd=0.0785 min=46.36% max=67.77% all_folds_under_gt_0.5=no

## Logistic Regression (edge>0)
Sources:
- `output/audit_ou_logit_meta_latest.csv`
- `output/audit_ou_logit_effects_latest.csv`
- `output/audit_ou_logit_terms_latest.csv`

- model_n=8726 edge_pos_rate=29.42% converged=yes null_dev=10573.305 resid_dev=10501.346 AIC=10519.346 | terms=side + stat + book + feed_age_bucket + line_bucket | skipped_reason=NA
- Effect tests (Chi-square drop1):
  - `feed_age_bucket`: p=0.000000 dev=10536.541 df=1
  - `stat`: p=0.000232 dev=10518.084 df=2
  - `line_bucket`: p=0.003083 dev=10515.219 df=3
  - `side`: p=0.038962 dev=10505.608 df=1
  - `book`: p=0.749257 dev=10501.448 df=1

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- Parsed `minutes_value` rows: 4363 | parsed `n_games_value` rows: 4363.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
