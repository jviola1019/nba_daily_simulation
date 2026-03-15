# Over/Under Skew Audit (2026-03-01)

## Pre-Registered Strict Plan
1. Use latest real resolved walk-forward archive only (no synthetic rows, no fabricated outcomes).
2. Restrict to player props: points/rebounds/assists; exclude pushes.
3. Compute side-skew metrics (+EV over vs under, realized ROI, model-vs-market scoring by side).
4. Attribute skew versus freshness/source using `is_stale`, line age to tip-off, source and bookmaker slices.
5. Run strict significance checks (binomial under-share and Fisher exact stale/fresh contrasts).
6. If no pipeline defect is proven, report blocker-grade diagnosis without threshold/model gate relaxation.

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-03-01.csv`
- Resolved non-push rows (points/rebounds/assists): 9348
- Line timestamp parse: 9310/9348
- Commence timestamp parse: 9310/9348
- Valid line-age rows: 9310/9348
- Valid minutes-context rows: 113/9348

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=2445 | actual_over=48.8% | +EV over=317 under=487 (ratio=1.536) | model-market over=-0.0057 under=0.0057
- `points`: rows=3546 | actual_over=47.3% | +EV over=578 under=1213 (ratio=2.099) | model-market over=-0.0128 under=0.0128
- `rebounds`: rows=3357 | actual_over=47.4% | +EV over=501 under=728 (ratio=1.453) | model-market over=-0.0061 under=0.0061

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=311 | stake_u=131.85 | profit_u=6.18 | ROI=4.69%
- `assists/under`: bets=486 | stake_u=238.20 | profit_u=1.23 | ROI=0.52%
- `points/over`: bets=575 | stake_u=286.13 | profit_u=-19.63 | ROI=-6.86%
- `points/under`: bets=1211 | stake_u=715.12 | profit_u=42.31 | ROI=5.92%
- `rebounds/over`: bets=501 | stake_u=235.91 | profit_u=-8.70 | ROI=-3.69%
- `rebounds/under`: bets=723 | stake_u=376.94 | profit_u=-6.68 | ROI=-1.77%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=2445): model ll=0.6884 brier=0.2477 ece=0.0200 | delta ll(model-market)=0.0005 delta brier=0.0002 delta ece=0.0098
- `assists/under` (n=2445): model ll=0.6884 brier=0.2477 ece=0.0200 | delta ll(model-market)=0.0005 delta brier=0.0002 delta ece=0.0114
- `points/over` (n=3546): model ll=0.6909 brier=0.2489 ece=0.0193 | delta ll(model-market)=-0.0009 delta brier=-0.0004 delta ece=-0.0072
- `points/under` (n=3546): model ll=0.6909 brier=0.2489 ece=0.0193 | delta ll(model-market)=-0.0009 delta brier=-0.0004 delta ece=-0.0072
- `rebounds/over` (n=3357): model ll=0.6880 brier=0.2474 ece=0.0170 | delta ll(model-market)=-0.0000 delta brier=-0.0000 delta ece=-0.0053
- `rebounds/under` (n=3357): model ll=0.6880 brier=0.2474 ece=0.0170 | delta ll(model-market)=-0.0000 delta brier=-0.0000 delta ece=-0.0053

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=3497 | median_age=0.0 min | p90_age=0.0 min | age>60m=7.9% | stale_flag=92.6%
- `rebounds | bettingpros_scrape | DraftKings`: rows=3328 | median_age=0.0 min | p90_age=0.0 min | age>60m=8.1% | stale_flag=92.6%
- `assists | bettingpros_scrape | DraftKings`: rows=2426 | median_age=0.0 min | p90_age=0.0 min | age>60m=9.0% | stale_flag=92.6%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=29 | median_age=0.0 min | p90_age=1440.0 min | age>60m=41.4% | stale_flag=0.0%
- `points | csv | DraftKings`: rows=20 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=19 | median_age=0.0 min | p90_age=1440.0 min | age>60m=36.8% | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=11 | median_age=0.0 min | p90_age=1440.0 min | age>60m=27.3% | stale_flag=0.0%
- `rebounds | csv | DraftKings`: rows=10 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%
- `assists | csv | DraftKings`: rows=8 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%

## Minutes-Bucket Slice (+EV picks only)
Source: `output/audit_ou_minutes_bucket_latest.csv`

- `assists | 18-26`: rows=3 | under_share=100.00% | mean_ev=0.0605 | model-market=0.0617 | stale=100.0% | age>120m=0.0%
- `assists | 26-34`: rows=6 | under_share=83.33% | mean_ev=0.0199 | model-market=0.0449 | stale=83.3% | age>120m=0.0%
- `assists | <18`: rows=11 | under_share=90.91% | mean_ev=0.2746 | model-market=0.1661 | stale=72.7% | age>120m=0.0%
- `assists | missing`: rows=784 | under_share=59.82% | mean_ev=0.0391 | model-market=0.0523 | stale=89.2% | age>120m=12.4%
- `points | 18-26`: rows=5 | under_share=80.00% | mean_ev=0.1138 | model-market=0.0928 | stale=80.0% | age>120m=0.0%
- `points | 26-34`: rows=9 | under_share=77.78% | mean_ev=0.0478 | model-market=0.0560 | stale=66.7% | age>120m=0.0%
- `points | <18`: rows=12 | under_share=100.00% | mean_ev=0.2647 | model-market=0.1708 | stale=66.7% | age>120m=0.0%
- `points | missing`: rows=1765 | under_share=67.42% | mean_ev=0.0495 | model-market=0.0563 | stale=90.9% | age>120m=9.4%
- `rebounds | 18-26`: rows=4 | under_share=50.00% | mean_ev=0.0489 | model-market=0.0607 | stale=100.0% | age>120m=0.0%
- `rebounds | 26-34`: rows=5 | under_share=60.00% | mean_ev=0.0385 | model-market=0.0498 | stale=100.0% | age>120m=0.0%
- `rebounds | <18`: rows=8 | under_share=100.00% | mean_ev=0.2819 | model-market=0.1747 | stale=100.0% | age>120m=0.0%
- `rebounds | missing`: rows=1212 | under_share=58.99% | mean_ev=0.0421 | model-market=0.0552 | stale=91.4% | age>120m=9.1%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=60.57% (95% CI [0.5710, 0.6397], p=0.000000) | stale_flag OR=0.746 (p=0.240144) | line_age OR=1.909 (p=0.007575) | fresh<=5m under=58.83% (n=702, p=0.000003) | age>120m under=73.20% (n=97, p=0.000005)
- `points`: +EV under share=67.73% (95% CI [0.6551, 0.6989], p=0.000000) | stale_flag OR=0.284 (p=0.000000) | line_age OR=4.023 (p=0.000000) | fresh<=5m under=65.78% (n=1613, p=0.000000) | age>120m under=88.55% (n=166, p=0.000000)
- `rebounds`: +EV under share=59.24% (95% CI [0.5643, 0.6200], p=0.000000) | stale_flag OR=0.601 (p=0.030708) | line_age OR=1.831 (p=0.005835) | fresh<=5m under=58.18% (n=1112, p=0.000000) | age>120m under=71.82% (n=110, p=0.000005)

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
