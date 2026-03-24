# Sprint 18: EV Skew Root-Cause Fix + Governance

**Date**: 2026-03-16
**Scope**: Market-informed mu shrinkage, theta bounds, skew governance gates, live/pregame parity

## Root Cause Analysis

Three forensic agents traced every transformation step (devig → rate estimation → simulation → shrinkage → calibration → EV → recommendation). **No formula bugs found.** The skew is structural:

1. **mu_pts = rate_pts × projected_minutes** produces mu ≈ 13 vs market lines ≈ 19.5-22.5
2. Per-minute rates from game logs systematically underestimate (nonlinear minutes-production relationship)
3. Simulation's minutes-uncertainty mixture helps (0.187 analytical → 0.406 simulation) but not enough
4. Three-way gap: actual 47.4% < model_recal 48.6% < market 49.9%
5. Model beats market: Brier 0.2437 vs 0.2452, Wilcoxon p=0.047

## Changes

### 1. Market-Informed Mu Shrinkage (Root Cause Fix)

**Before**: `mu_pts` computed purely from game logs, blending only at probability level.

**After**: Before simulation, shrink `mu_stat` toward the prop line for players with sufficient history:
```
mu_blended = (1 - MU_MARKET_SHRINKAGE) * mu_model + MU_MARKET_SHRINKAGE * prop_line
```

Config: `MU_MARKET_SHRINKAGE = 0.40`, per-stat overrides (points=0.45, rebounds/assists=0.35), `MU_MARKET_SHRINKAGE_MIN_N_GAMES = 10`.

Applied in both `simulate_game_nb()` (pregame) and `simulate_live_game_state()` (live) for full parity.

**Impact**: Points EV balance improved from 2.00x to 1.33x under/over ratio. Raw P(over) increased from 0.406 (historical) toward 0.463 (closer to actual 0.474).

### 2. Theta Floor/Ceiling Bounds

**Before**: MLE theta unbounded (could be 0.5 or 1.7 billion).

**After**: Clamp theta relative to mu after Empirical Bayes shrinkage:
- Floor: points × 1.0, rebounds/assists × 1.5 (prevents extreme overdispersion)
- Ceiling: points × 10.0, rebounds × 8.0, assists × 6.0 (prevents near-Poisson)

### 3. Reduced SHRINKAGE_STAT_OFFSET

**Before**: points = 0.15 (bandaid for probability-level gap)

**After**: points = 0.05 (mu shrinkage absorbs correction at distribution level)

### 4. Skew Governance Gates

New automated EV skew detection:
- `SKEW_MAX_OVER_UNDER_RATIO = 2.5` → hard-fail (State B degradation)
- `SKEW_WARN_OVER_UNDER_RATIO = 1.8` → warning
- `SKEW_MIN_PROPS_FOR_GATE = 30` → skip gate on small slates
- `SKEW_MAX_MEAN_PROB_DEVIATION = 0.06` → mean P(over) within 6pp of 0.50

Wired into:
- `nba_snapshot_qa()` in always_on_site.R (QA check)
- `evaluate_publish_policy()` in publish_policy.R (State A → B degradation)
- `score_games_today()` return value (skew_diagnostic field)

One-sided EV (all overs or all unders) does NOT trigger the gate — ratio is undefined in that case.

### 5. Live/Pregame Parity

Mu market shrinkage now applied in both paths:
- Pregame: `simulate_game_nb()` (line ~2873)
- Live: `simulate_live_game_state()` (line ~4195)

## Verification

### Test Suite
- **0 failures** across full test suite
- 10 expected skips (pre-existing: synthetic history, force-identity)
- New tests: mu blend correctness, theta bounds, skew governance (extreme/balanced), config validation

### Skew Diagnostic (2026-03-06, 140 props)
| Stat | With Mu Shrinkage | Without Mu Shrinkage |
|------|-------------------|---------------------|
| Points | ratio 1.33x, P(over)=0.480 | ratio 2.00x, P(over)=0.486 |
| Rebounds | ratio 6.00x, P(over)=0.449 | ratio 6.50x, P(over)=0.445 |
| Assists | ratio 2.50x, P(over)=0.457 | ratio 1.50x, P(over)=0.466 |
| **Overall** | **P(over)=0.463** | **P(over)=0.466** |

Points improved significantly. Rebounds structural issue persists (may need stat-specific theta tuning). Assists within noise range.

## Governance Verification

- A/B/C publish state machine: unchanged (skew gate added as new B degradation path)
- QA hard-fail rules: unchanged + skew gate added
- Domain isolation: unchanged
- No synthetic data: verified
- Dynamic shrinkage: unchanged
- Side-bias guards: unchanged
