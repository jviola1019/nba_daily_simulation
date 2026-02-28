# Over/Under Skew Audit (2026-02-28)

## Pre-Registered Strict Plan
1. Use latest real resolved walk-forward archive only (no synthetic rows, no fabricated outcomes).
2. Restrict to player props: points/rebounds/assists; exclude pushes.
3. Compute side-skew metrics (+EV over vs under, realized ROI, model-vs-market scoring by side).
4. Attribute skew versus freshness/source using `is_stale`, line age to tip-off, source and bookmaker slices.
5. Run strict significance checks (binomial under-share and Fisher exact stale/fresh contrasts).
6. If no pipeline defect is proven, report blocker-grade diagnosis without threshold/model gate relaxation.

## Scope
- Source file: `backtest/results/walk_forward_2026-01-04_2026-02-27.csv`
- Resolved non-push rows (points/rebounds/assists): 9284
- Line timestamp parse: 9246/9284
- Commence timestamp parse: 9246/9284
- Valid line-age rows: 9246/9284

## Side Balance (resolved, +EV counts)
Source: `output/audit_ou_side_balance_latest.csv`

- `assists`: rows=2424 | actual_over=48.8% | +EV over=316 under=472 (ratio=1.494) | model-market over=-0.0050 under=0.0050
- `points`: rows=3520 | actual_over=47.4% | +EV over=576 under=1193 (ratio=2.071) | model-market over=-0.0122 under=0.0122
- `rebounds`: rows=3340 | actual_over=47.4% | +EV over=499 under=719 (ratio=1.441) | model-market over=-0.0058 under=0.0058

## Realized ROI By Side (+EV picks only)
Source: `output/audit_ou_side_roi_latest.csv`

- `assists/over`: bets=310 | stake_u=131.59 | profit_u=6.44 | ROI=4.90%
- `assists/under`: bets=471 | stake_u=226.56 | profit_u=0.01 | ROI=0.00%
- `points/over`: bets=573 | stake_u=285.06 | profit_u=-18.56 | ROI=-6.51%
- `points/under`: bets=1191 | stake_u=696.93 | profit_u=33.91 | ROI=4.87%
- `rebounds/over`: bets=499 | stake_u=234.39 | profit_u=-8.99 | ROI=-3.84%
- `rebounds/under`: bets=714 | stake_u=369.00 | profit_u=-8.08 | ROI=-2.19%

## Model vs Market Proper Scoring By Side
Source: `output/audit_ou_scoring_latest.csv`

- `assists/over` (n=2424): model ll=0.6887 brier=0.2478 ece=0.0198 | delta ll(model-market)=0.0006 delta brier=0.0003 delta ece=0.0099
- `assists/under` (n=2424): model ll=0.6887 brier=0.2478 ece=0.0198 | delta ll(model-market)=0.0006 delta brier=0.0003 delta ece=0.0115
- `points/over` (n=3520): model ll=0.6917 brier=0.2492 ece=0.0198 | delta ll(model-market)=-0.0001 delta brier=-0.0001 delta ece=-0.0055
- `points/under` (n=3520): model ll=0.6917 brier=0.2492 ece=0.0198 | delta ll(model-market)=-0.0001 delta brier=-0.0001 delta ece=-0.0055
- `rebounds/over` (n=3340): model ll=0.6881 brier=0.2475 ece=0.0176 | delta ll(model-market)=0.0001 delta brier=0.0000 delta ece=-0.0049
- `rebounds/under` (n=3340): model ll=0.6881 brier=0.2475 ece=0.0176 | delta ll(model-market)=0.0001 delta brier=0.0000 delta ece=-0.0049

## Freshness / Source Attribution
Sources:
- `output/audit_ou_line_age_latest.csv`
- `output/audit_ou_freshness_source_latest.csv`

- `points | bettingpros_scrape | DraftKings`: rows=3480 | median_age=0.0 min | p90_age=0.0 min | age>60m=7.9% | stale_flag=92.6%
- `rebounds | bettingpros_scrape | DraftKings`: rows=3311 | median_age=0.0 min | p90_age=0.0 min | age>60m=8.1% | stale_flag=92.6%
- `assists | bettingpros_scrape | DraftKings`: rows=2409 | median_age=0.0 min | p90_age=0.0 min | age>60m=9.0% | stale_flag=92.5%
- `points | bettingpros_scrape | BettingPros Consensus`: rows=20 | median_age=1440.0 min | p90_age=1440.0 min | age>60m=60.0% | stale_flag=0.0%
- `points | csv | DraftKings`: rows=20 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%
- `rebounds | bettingpros_scrape | BettingPros Consensus`: rows=19 | median_age=0.0 min | p90_age=1440.0 min | age>60m=36.8% | stale_flag=0.0%
- `rebounds | csv | DraftKings`: rows=10 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%
- `assists | csv | DraftKings`: rows=8 | median_age=NA min | p90_age=NA min | age>60m=NA | stale_flag=0.0%
- `assists | bettingpros_scrape | BettingPros Consensus`: rows=7 | median_age=0.0 min | p90_age=1440.0 min | age>60m=42.9% | stale_flag=0.0%

## Statistical Tests (Strict Attribution)
Source: `output/audit_ou_tests_latest.csv`

- `assists`: +EV under share=59.90% (95% CI [0.5638, 0.6334], p=0.000000) | stale_flag OR=0.769 (p=0.338251) | line_age OR=1.974 (p=0.004016) | fresh<=5m under=58.02% (n=686, p=0.000030) | age>120m under=73.20% (n=97, p=0.000005)
- `points`: +EV under share=67.44% (95% CI [0.6520, 0.6962], p=0.000000) | stale_flag OR=0.299 (p=0.000000) | line_age OR=4.085 (p=0.000000) | fresh<=5m under=65.43% (n=1591, p=0.000000) | age>120m under=88.55% (n=166, p=0.000000)
- `rebounds`: +EV under share=59.03% (95% CI [0.5621, 0.6181], p=0.000000) | stale_flag OR=0.595 (p=0.023719) | line_age OR=1.848 (p=0.004406) | fresh<=5m under=57.95% (n=1101, p=0.000000) | age>120m under=71.82% (n=110, p=0.000005)

## Interpretation
- Under-heavy +EV signal is statistically present in at least one stat.
- At least one freshness test is significant; stale/age effects should be treated as a plausible contributor.
- Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver.
- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.
- No calibration/coverage thresholds were changed in this audit pass.

## Determinism
- All outputs overwrite fixed `*_latest.csv` paths.
- No temp artifact retention and no synthetic data paths used.
