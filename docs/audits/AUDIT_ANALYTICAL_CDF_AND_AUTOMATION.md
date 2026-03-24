# Sprint 17: Analytical CDF + Efficiency + Automation

**Date**: 2026-03-15
**Scope**: Over/under skew fix via analytical NegBin CDF, efficiency optimizations, 24/7 automation hardening

## Changes

### Phase 1: Over/Under EV Skew Fix

#### 1A. Analytical NegBin CDF — Investigated and Disabled

**Hypothesis**: `1 - pnbinom(floor(line), mu=base_mu, size=theta)` would eliminate minutes-uncertainty-induced variance inflation and give cleaner P(over).

**Finding**: The simulation's minutes/pace variance actually HELPS — the mixture of per-draw NegBins has a heavier right tail than the base NegBin, increasing P(over) from ~0.187 (analytical) to ~0.406 (simulation). This is because:
- Raw model mu_pts is significantly below market lines (model rate × projected_minutes << market line)
- The additional variance from minutes uncertainty widens the distribution, pushing more mass above the line
- Stripping that variance makes the skew worse, not better

**Decision**: Code implemented and tested but disabled (`USE_ANALYTICAL_CDF_PROPS = FALSE`). Retained as a diagnostic tool and potential future option if the model's mu estimates improve.

#### 1B. Shrinkage Offset — Kept at 0.15

Points offset remains at +0.15 (effective shrinkage 0.70 = 70% market trust). With simulation-based P(over) at ~0.406 and market at ~0.499, strong market trust is necessary to bring blended prob close to actual (~0.474).

#### 1C. Isotonic Calibration for Points

**Before**: `GATING_CALIBRATION_FORCE_IDENTITY_STATS = c("points")` — all calibration bypassed for points because Beta calibrator compressed 0.55 → 0.503.

**After**: Force-identity removed. `GATING_CALIBRATION_PREFERRED_METHOD_BY_STAT = list(points = "isotonic")` routes points through isotonic (nonparametric, monotonic) calibration. Per-stat preferred method routing added to `apply_gating_calibration_vector`. Existing guards (MAX_MEAN_SHIFT, MIN_SPREAD_RATIO) protect against over-compression.

#### 1D. Skew Diagnostic Logging

Per-stat mean P(over) and % over-favored logged after every simulation. Enables monitoring skew balance without manual audit.

#### 1E. Live Path Parity

Analytical CDF applied in `simulate_live_game_state()` for individual stats: `P(over) = 1 - pnbinom(floor(line - current_value), mu = mu_rem, size = theta_adj)`. Falls back to simulation for PRA and when mu/theta unavailable.

### Phase 2: Efficiency

- `LIVE_SIMULATION_COUNT`: 2000 → 1500 (individual stat P(over) independent of simulation count)
- Vectorized prop probability computation for individual stats (pnbinom accepts vectors)

### Phase 3: 24/7 Automation Hardening

- **Graceful shutdown**: `/shutdown` endpoint writes sentinel file; tick function checks before each cycle. `stop_site.bat` tries `curl /shutdown` first, waits 5s, then falls back to `taskkill /f`.
- **Auto-recovery**: After 10 consecutive failures, clears heavy context cache and resets failure counter.
- **Log rotation**: `start_site.bat` renames existing `site.log` with timestamp before starting.
- **Enhanced health endpoint**: `/health` now includes `uptime_sec`, `memory_mb`, `cycle_count`, `consecutive_failures`.

## Governance Verification

- A/B/C publish state machine: unchanged
- QA hard-fail rules: unchanged
- Domain isolation: unchanged
- No synthetic data: verified
- Dynamic shrinkage: unchanged
- Side-bias guards: unchanged
