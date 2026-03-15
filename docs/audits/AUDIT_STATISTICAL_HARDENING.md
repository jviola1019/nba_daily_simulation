# Sprint 15: Statistical Hardening Audit

**Date**: 2026-03-15
**Scope**: Full repository audit — statistical rigor, config validation, documentation consistency

## Changes

### 1. Simulation Parameter Promotion

| Parameter | Before | After |
|-----------|--------|-------|
| `pace_sd` | Hardcoded 0.03 in NBAsimulation.R:2768 | Config `GAME_PACE_SD = 0.03`, validated [0.005, 0.10] |
| Default correlations | Hardcoded in `estimate_correlation_matrix()` | Config `DEFAULT_CORR_PTS_REB/PTS_AST/REB_AST`, validated [-1, 1] |
| Theta comment | Stale (said 0.56 for PTS) | Updated to match actual value 0.70 |

### 2. Theta Poisson Fallback Fix

**Before**: When theta is NA/Inf/non-positive, simulation fell back to Poisson (`qpois`), silently removing overdispersion modeling.

**After**: Fallback uses config theta multipliers (`MARKET_ANCHOR_THETA_MULT_*`) to produce NegBin draws that preserve overdispersion. True Poisson is only used as a last-resort when even the config fallback produces an invalid theta.

**Locations fixed**: `NBAsimulation.R` — `simulate_player_stats()`, `simulate_game_nb()`, and live remainder simulation.

### 3. Config Validation Additions

New validations in `.validate_config()`:
- `TEAM_TOTAL_SD` — numeric, [3.0, 25.0]
- `TEAM_TOTAL_DISCREPANCY_THRESHOLD` — numeric, > 0
- `MARKET_ANCHOR_DEFAULT_MINUTES` — numeric, [20, 42]
- `MARKET_ANCHOR_THETA_MULT_PTS/REB/AST` — numeric, > 0
- `GAME_PACE_SD` — numeric, [0.005, 0.10]
- `DEFAULT_CORR_PTS_REB/PTS_AST/REB_AST` — numeric, [-1, 1]

### 4. SHRINKAGE_STAT_OFFSET Documentation

Added explicit warning comment: positive offset = trusts market MORE (counterintuitive naming preserved for backward compatibility).

### 5. Calibrator Compression Root Cause

Beta calibrator for points compresses p=0.55 → 0.503 because training data reflects the three-way EV gap (actual 47.4% < model 48.7% < market 49.9%). The calibrator faithfully "corrects" the bias by compressing, destroying edge. `GATING_CALIBRATION_FORCE_IDENTITY_STATS=c("points")` bypasses this — correct production fix. Existing `.gcal_guard_shift()` provides additional runtime protection.

### 6. Documentation Consistency

- `FORM_HALFLIFE_GAMES`: Fixed 8 → 12 in README.md and AUDIT_DOCS_AND_GOVERNANCE.md (config.R authoritative value = 12)
- Added new config vars to CLAUDE.md and README.md

### 7. Test Coverage

New tests in `test-simulation.R`:
- NegBin fallback produces overdispersion (var > 1.5*mu) when theta=NA
- `GAME_PACE_SD` config existence and default value
- Dynamic shrinkage boundary values (early/mid/late season + market-anchored)
- Correlation matrix shrinkage toward default for < 30 samples
- Correlation matrix returns pure default for < 10 samples
- Config validation catches bad `GAME_PACE_SD`, `MARKET_ANCHOR_THETA_MULT_PTS`, `TEAM_TOTAL_SD`, `DEFAULT_CORR_PTS_REB`

### 8. Setup.R Module Sourcing

Added 5 missing modules to `tests/testthat/setup.R`:
- `R/daily_eval_contract.R`
- `R/gating_calibration.R`
- `R/backtest_archive.R`
- `R/backtest_integrity.R`
- `R/data_backfill.R`

### 9. Audit Doc Triage

Archived 25 superseded/sprint-dated docs from `docs/audits/` to `legacy/docs/audits/`. Active docs reduced from 45 to 21.

## Governance Verification

- A/B/C publish state machine: unchanged
- QA hard-fail rules: unchanged
- Domain isolation: unchanged
- No synthetic data: verified
- Identity gating for points calibration: unchanged
- Dynamic shrinkage: unchanged
- Over/under skew balance: preserved
