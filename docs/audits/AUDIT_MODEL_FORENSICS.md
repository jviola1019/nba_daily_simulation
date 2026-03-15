# Model Forensics: Backtest Accuracy + Player Prop Skew + Team Market Analysis

Generated: 2026-03-14 | Recovery Sprint 12 | Backtest: walk_forward_2026-01-04_2026-03-06.csv

## Backtest Summary

- Total rows: 11,888
- Resolved (non-push): 10,261
- Span: 62 days (2026-01-04 to 2026-03-06)
- Evaluation window (recent 15 days): 1,975 rows
- Player props: 1,831 rows | Team markets: 144 rows

## Core Accuracy Metrics (n=1,975)

| Entity  | Brier  | LogLoss | ECE    | AUC   | CalSlope | CalIntercept | DirAccuracy |
|---------|--------|---------|--------|-------|----------|--------------|-------------|
| Model   | 0.2437 | 0.6800  | 0.0188 | 0.570 | 1.082    | -0.058       | 54.8%       |
| Market  | 0.2452 | 0.6829  | 0.0387 | 0.559 | 1.231    | -0.139       | 53.9%       |

Model beats market on all primary metrics. ECE particularly strong (0.019 vs 0.039).

## Statistical Tests

### Paired Bootstrap (n=1,975, 1000 resamples)
- Model vs Market Brier: delta=-0.0015, CI [-0.0036, 0.0006], win_rate=91.6%
- Model vs Market LogLoss: delta=-0.0029, CI [-0.0077, 0.0017], win_rate=88.2%

### Wilcoxon Signed-Rank
- Model vs Market: p=0.047 (significant at 5%)

### Blended vs Market
- Brier: delta=-0.0013, CI [-0.0039, 0.0015], win_rate=81.8%

### ANOVA (Structure Effect)
- Deviance reduction: 120.49, p=0.012 (significant player/team/opponent structure)

## Player Prop Skew Analysis

### Three-Way Gap (Root Cause — documented Sprint 9)
- Actual over rate: ~47.4%
- Model recalibrated: ~48.7%
- Market implied: ~49.9%
- Gap is structural (market systematically over-prices overs by ~2.5pp)

### Mitigations Applied (Sprint 11/11b)
1. SHRINKAGE_STAT_OFFSET[points] = +0.10 (trusts market more for points)
2. GATING_CALIBRATION_FORCE_IDENTITY_STATS = c("points") (bypasses Beta calibrator that maps p=0.55 -> p=0.503)
3. Side-bias guard MAX_DELTA_BRIER = 0.001 (allows noise-level corrections)
4. Slope recalibration DISABLED (amplifies under-skew when raw model under-predicts)

### EV Balance (latest run)
- 74 positive EV positions out of 154 props (48%)
- Under-skew reduced from 9x to ~3.7x (Sprint 11b improvement)

### Calibration Slope by Stat
- Points: ~0.499 (at monitoring threshold 0.48-0.50 range)
- Rebounds/assists: above 0.50

## Team Market Analysis

### Performance (n=144 recent)
- Team market Brier vs market: +0.01141 (model slightly worse)
- p=0.0935 (NOT statistically significant at 5%)
- Sample size too small for definitive conclusions (n=96 in earlier window)

### Current Configuration
- SHRINKAGE_TEAM_MARKETS = 0.92 (very high market trust — correct for low signal)
- SHRINKAGE_TEAM_MARKETS_BY_TYPE: h2h/spreads=0.95, totals=0.92
- TEAM_MODEL_MARKET_MAX_GAP = 0.15 (caps raw deviation from market)
- ODDS_API_KEY: empty — ESPN is only functional source
- Team markets dedup fix (Sprint 11): removed source/odds from distinct() key

### Known Limitation
- ESPN summary API returns HTTP 401 intermittently
- ESPN scoreboard fallback provides team markets (42 rows in latest run)
- Coverage depends on ESPN availability

## Forward Stability

All metrics are auto-computed by `run_day.R` daily evaluation refresh. The evaluation window slides forward automatically (last 15 resolved days). No manual intervention needed to keep these metrics current.
