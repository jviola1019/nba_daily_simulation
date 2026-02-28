# EV Balance + Calibration Audit (2026-02-27)

## Scope
- Source: `backtest/results/walk_forward_2026-01-04_2026-02-27.csv`
- Resolved prop rows: 9,235  |  Team market rows: 96

## EV Side Split (resolved props)
Source: `output/audit_ev_side_split_latest.csv`

| stat                n  actual%  market%   blend%   recal% +EV over +EV under    ratio
| ---               ---      ---      ---      ---      ---      ---      ---      ---
| assists          2407    48.7%    49.6%    48.9%    49.1%       315       469    1.49
| points           3504    47.5%    49.9%    48.4%    48.7%       575      1190    2.07
| rebounds         3324    47.3%    49.6%    48.9%    49.0%       497       715    1.44

## Model Tier Metrics (per stat, blended/recal vs market)
Source: `output/audit_model_tiers_latest.csv`

Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.
Negative delta = model better than market.

### assists
- `raw` (n=2407): brier=0.2630  logloss=0.7271  ece=0.0966  delta_brier=NA [NA, NA]
- `blended` (n=2407): brier=0.2481  logloss=0.6894  ece=0.0228  delta_brier=0.0005 [-0.0012, 0.0022]
- `recal` (n=2407): brier=0.2479  logloss=0.6888  ece=0.0200  delta_brier=0.0003 [-0.0011, 0.0016]
- `market` (n=2407): brier=0.2475  logloss=0.6882  ece=0.0101  delta_brier=NA [NA, NA]

### points
- `raw` (n=3504): brier=0.2728  logloss=0.7603  ece=0.1317  delta_brier=NA [NA, NA]
- `blended` (n=3504): brier=0.2496  logloss=0.6924  ece=0.0301  delta_brier=0.0003 [-0.0014, 0.0022]
- `recal` (n=3504): brier=0.2493  logloss=0.6918  ece=0.0197  delta_brier=-0.0000 [-0.0014, 0.0015]
- `market` (n=3504): brier=0.2493  logloss=0.6918  ece=0.0249  delta_brier=NA [NA, NA]

### rebounds
- `raw` (n=3324): brier=0.2651  logloss=0.7348  ece=0.0996  delta_brier=NA [NA, NA]
- `blended` (n=3324): brier=0.2480  logloss=0.6892  ece=0.0179  delta_brier=0.0005 [-0.0011, 0.0022]
- `recal` (n=3324): brier=0.2475  logloss=0.6881  ece=0.0186  delta_brier=-0.0000 [-0.0013, 0.0013]
- `market` (n=3324): brier=0.2475  logloss=0.6881  ece=0.0233  delta_brier=NA [NA, NA]

## Team Markets by Type
Source: `output/audit_team_markets_latest.csv`

- `h2h` (n=32): model brier=0.1899 vs market=0.1586 | model ll=0.5624 vs market=0.4862
- `spreads` (n=32): model brier=0.2602 vs market=0.2478 | model ll=0.7141 vs market=0.6887
- `totals` (n=32): model brier=0.2393 vs market=0.2488 | model ll=0.6713 vs market=0.6908

## Calibration Slope/Intercept
Source: `output/audit_calibration_slope_latest.csv`
Well-calibrated: slope=1.0, intercept=0.0

- `assists/blended`: slope=0.671  intercept=-0.022
- `assists/recal`: slope=0.734  intercept=-0.024
- `assists/market`: slope=0.863  intercept=-0.036
- `points/blended`: slope=0.474  intercept=-0.072
- `points/recal`: slope=0.545  intercept=-0.074
- `points/market`: slope=1.392  intercept=-0.099
- `rebounds/blended`: slope=0.668  intercept=-0.079
- `rebounds/recal`: slope=0.790  intercept=-0.077
- `rebounds/market`: slope=1.023  intercept=-0.091

## Key Interpretations

### EV Skew
- Under-heavy EV ratios (1.44–2.07x) are driven by systematic market over-pricing of overs
  (~1.1–2.4pp above actual outcome rates). Model vs market mean-prob gap is the mechanism.
- The per-stat side-bias guard (from prior audit) correctly blocks rebounds/assists shifts
  that would worsen EV imbalance. The root cause is not the model — it is the market.

### Model vs Market Accuracy
- Brier and logloss deltas for `recal` vs market are near zero with wide bootstrap CIs
  (all CIs span zero). No statistically significant difference at this sample size.
- Props: model/blended outperforms market on ECE for points and rebounds (0.020 vs 0.025/0.023);
  market has slightly better ECE for assists (0.010 vs 0.020).
- Totals: model brier 0.2393 vs market 0.2488 (model BETTER; consistent with earlier audit).
- h2h / spreads: model underperforms market (small sample, fallback-heavy).

### Calibration Slopes
- All model slopes are below 1.0 (0.47–0.79), indicating predictions are too compressed
  toward 0.5 after shrinkage. This is expected for a model with a mid-season shrinkage of
  0.55 blending toward market. Gating calibration improves slope but does not fully correct.
- Market slope for rebounds is ~1.02 (well-calibrated); for points it is 1.39 (over-extreme).

### Live Path Fix (this sprint)
- Live path now uses `effective_shrinkage` (currently ~0.55 at 65 games) instead of
  static 0.70, matching the pregame path.
- Live path now applies `apply_gating_calibration_vector()` → `prob_over_recal`, so
  live EV is computed from the same calibrated probability as pregame.
- Live prop logging infrastructure added (`LIVE_PROP_LOG_ENABLE=FALSE` default) for
  future live vs pregame comparison once data accumulates.
