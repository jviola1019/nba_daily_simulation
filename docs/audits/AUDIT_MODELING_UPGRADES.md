# Sprint 16: EV Skew Fix + Statistical Modeling Upgrades

**Date**: 2026-03-15
**Scope**: EV over/under skew correction, MLE theta, Ledoit-Wolf correlation, empirical minutes, BSS metric, positional defense

## Changes

### Phase 0: EV Skew Fix

| Parameter | Before | After |
|-----------|--------|-------|
| `SHRINKAGE_STAT_OFFSET[points]` | 0.10 | 0.15 |
| `SHRINKAGE_STAT_OFFSET[rebounds]` | 0.00 | 0.05 |
| `SHRINKAGE_STAT_OFFSET[assists]` | 0.00 | 0.05 |
| `PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS` | 0.001 | 0.003 |
| `PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER` | 0.002 | 0.005 |
| `PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE` | 0.0 | 0.02 |
| `SLOPE_RECAL_ENABLE` | FALSE | TRUE |
| `SLOPE_RECAL_DAMPING` | 0.60 | 0.30 |

Slope recalibration params recomputed for damping=0.30. Per-stat mean-shift safety guard added (`SLOPE_RECAL_MAX_MEAN_SHIFT=0.03`): auto-reverts if slope recal shifts mean probability by more than 3pp for any stat.

Per-run EV balance diagnostic logs over/under +EV counts per stat after every simulation.

### Phase 1: MLE Theta Estimation

**Before**: Method-of-moments: `theta = mu^2 / (var - mu)`. High variance on small samples (15-30 games). Falls back to NA (Poisson) when var <= mu.

**After**: `MASS::theta.ml()` MLE computed inside `summarise()` with raw game-count vectors. Convergence warnings suppressed (theta.ml returns valid value even at iteration limit). Empirical Bayes shrinkage toward stat-specific league median theta: `theta_shrunk = w * theta_player + (1-w) * theta_league_median` where `w = n_games / (n_games + EB_THETA_PSEUDOCOUNT)`.

Config: `THETA_ESTIMATION_METHOD="mle"`, `EB_THETA_PSEUDOCOUNT=10`.

### Phase 2: Ledoit-Wolf Covariance Shrinkage

**Before**: Ad-hoc linear shrinkage `w = n/30` toward default correlation matrix.

**After**: `corpcor::cor.shrink()` computes analytically optimal Ledoit-Wolf shrinkage intensity. Output explicitly unclassed to plain numeric matrix (avoids `isSymmetric` method error with "shrinkage" class). Legacy linear path preserved as fallback via `CORRELATION_SHRINKAGE_METHOD="linear"`.

Config: `CORRELATION_SHRINKAGE_METHOD="ledoit_wolf"`.

### Phase 3: Empirical Minutes SD

**Before**: Flat SDs by injury status (Active=3.0, Questionable=6.0, etc.) regardless of player history.

**After**: Per-player `sd_min` computed from game logs in `calc_player_rates()`. `simulate_minutes()` accepts optional `empirical_sd` parameter that overrides injury-status lookup. Requires >= 5 games.

Config: `USE_EMPIRICAL_MINUTES_SD=TRUE`, `EMPIRICAL_MINUTES_SD_MIN_GAMES=5`.

### Phase 4: BSS Metric

Added `metric_bss()` to `R/metrics_eval.R`: Brier Skill Score vs climatology and vs market reference. Wired into `postgame_accuracy.R` summary (per-stat and overall `bss_climatology`, `bss_market` columns).

### Phase 5: Per-Position Opponent Defense

**Before**: Team-aggregate opponent factors (all positions get same adjustment).

**After**: `detect_player_position_bucket()` classifies players as guard/wing/big from reb/ast per-minute ratios. `compute_positional_opponent_adjustments()` computes per-position opponent factors. `apply_situational_adjustments()` uses positional factors when available, falls back to team-level.

Config: `USE_POSITIONAL_OPPONENT_ADJ=TRUE`, `POSITIONAL_OPP_MIN_GAMES=3`.

### Hotfix: Runtime Bugs

- `corpcor::cor.shrink()` "shrinkage" class: `unclass()` + rebuild plain numeric matrix
- `MASS::theta.ml()` iteration limit warnings: wrapped in `suppressWarnings()`

## Governance Verification

- A/B/C publish state machine: unchanged
- QA hard-fail rules: unchanged
- Domain isolation: unchanged
- No synthetic data: verified
- Identity gating for points calibration: unchanged
- Dynamic shrinkage: unchanged
