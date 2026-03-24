# Sprint 19: Stat-Specific Tuning + Professional Model Upgrades

**Date**: 2026-03-16
**Scope**: Rebounds/assists skew fix, home/away rate splits, stat-specific B2B, opponent defense shrinkage

## Problem Statement

Sprint 18 fixed points EV skew (2.00x to 1.33x) but rebounds remained at 6.00x and assists at 2.50x. Five compounding factors identified for rebounds:

1. MU_MARKET_SHRINKAGE_BY_STAT$rebounds = 0.35 (vs points 0.45)
2. THETA_FLOOR_MULT$rebounds = 1.5 (vs points 1.0)
3. MARKET_ANCHOR_THETA_MULT_REB = 3.0 (vs PTS 0.70)
4. Logistic calibration for rebounds
5. Market structural overpricing of rebounds overs

## Changes

### Phase 1: Config-Only Rebounds/Assists Tuning

| Parameter | Before | After | Rationale |
|-----------|--------|-------|-----------|
| MU_MARKET_SHRINKAGE_BY_STAT$rebounds | 0.35 | 0.45 | Match points level |
| MU_MARKET_SHRINKAGE_BY_STAT$assists | 0.35 | 0.40 | Moderate increase |
| THETA_FLOOR_MULT$rebounds | 1.5 | 1.0 | Match points (less overdispersion floor) |
| THETA_FLOOR_MULT$assists | 1.5 | 1.2 | Moderate reduction |
| MARKET_ANCHOR_THETA_MULT_REB | 3.0 | 1.5 | Was near-Poisson, now realistic NegBin |
| SHRINKAGE_STAT_OFFSET$rebounds | 0.05 | 0.0 | Mu shrinkage absorbs correction |

### Phase 2: Stat-Specific B2B Penalties + Extended Rest Bonus

**Before**: Flat 3% B2B penalty across all stats.

**After**: Per-stat B2B penalties and extended rest bonus:
- Points: 5% penalty (scoring most affected by fatigue)
- Rebounds: 2% penalty (positional, less fatigue-sensitive)
- Assists: 4% penalty (decision-making degrades)
- 3+ days rest: 2% bonus across all stats

Config: `B2B_RATE_MULTIPLIER_BY_STAT`, `REST_DAYS_BONUS_THRESHOLD=3`, `REST_DAYS_BONUS_MULTIPLIER=1.02`

### Phase 3: Home/Away Rate Splits

**Before**: Flat HOME_COURT_MULTIPLIER = 1.01 for all home players.

**After**: Compute home-specific and away-specific per-minute rates from game logs. Apply venue-appropriate rate blended 50/50 with overall rate (regularization). Safety clamp at [0.85, 1.15]. Fallback to flat multiplier for players with <5 home or away games.

Config: `USE_HOME_AWAY_RATE_SPLIT=TRUE`, `HOME_AWAY_MIN_GAMES_PER_SPLIT=5`, `HOME_AWAY_SHRINK_TOWARD_OVERALL=0.50`

Files: `calc_player_rates()` in NBAsimulation.R (computes splits), `apply_situational_adjustments()` in feature_engineering.R (applies them).

### Phase 4: Opponent Defense Shrinkage

**Before**: Raw opponent factors used at full weight regardless of sample size (only n_games >= 5 filter).

**After**: Shrink opponent factors toward 1.0 proportional to sample size. Team with 5 games gets 25% weight, 20+ games gets full weight.

Config: `OPP_ADJ_SHRINKAGE_N=20`

### Bug Fix: Live Path n_games Guard

Fixed `simulate_live_game_state()` mu market shrinkage crash when `n_games` column missing from test player_rates. Now checks column existence before access.

## Verification

### Test Suite
- All feature engineering tests pass (12 new tests)
- Full suite: pending final run

### Config Validation
- All new parameters validated in `.validate_config()`
- B2B multipliers: [0.80, 1.00] per stat
- Rest bonus: threshold >= 2, multiplier [1.0, 1.10]
- Home/away: min_games >= 3, shrink [0, 1]
- Opponent shrinkage: >= 5

## Governance Verification

- Skew governance gates: unchanged (Sprint 18)
- QA hard-fail rules: unchanged
- Publish policy A/B/C: unchanged
- No synthetic data: verified (all from game logs)
- Live/pregame parity: maintained (home/away splits flow through existing paths)
