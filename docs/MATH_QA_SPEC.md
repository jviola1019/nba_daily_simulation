# Math QA Specification

**Date**: 2026-02-16
**Owner**: `R/always_on_site.R` → `nba_snapshot_qa()`

---

## Purpose

Every snapshot published to the always-on site must pass a battery of mathematical consistency checks. If any critical check fails, the snapshot is rejected and the site serves last-known-good (LKG) data. Recommendations are hidden until QA passes.

---

## Check Inventory

### 1. Probability Bounds (`props_prob_bounds`, `teams_prob_bounds`, `live_prob_bounds`)

**Rule**: All `market_prob` and `model_prob` values must be in [0, 1].

**Implementation** (`always_on_site.R:581-591`):
```r
v <- suppressWarnings(as.numeric(df[[nm]]))
bad <- sum(!is.na(v) & (v < 0 | v > 1), na.rm = TRUE)
```

**Severity**: critical
**Trigger**: Any probability < 0 or > 1.

### 2. Odds Sign Display (`odds_sign_display`)

**Rule**: Positive American odds must display with `+` prefix.

**Implementation** (`always_on_site.R:597-604`):
```r
odds_bad <- sum(!is.na(odds_num) & odds_num > 0 & !grepl("^\\+", disp), na.rm = TRUE)
```

**Severity**: critical
**Trigger**: Any positive odds missing `+` prefix in display string.

### 3. EV Consistency (`ev_consistency`)

**Rule**: Reported EV must match recalculated EV within tolerance.

**Formula**: `ev = prob * (decimal_odds - 1) - (1 - prob) * 1`
- Where `decimal_odds = american_to_decimal(odds)`

**Implementation** (`always_on_site.R:606-613`):
```r
calc <- nba_expected_value_units(df$model_prob, df$odds)
ev_bad <- sum(!is.na(calc) & !is.na(ev) & abs(calc - ev) > ev_tol, na.rm = TRUE)
```

**Tolerance**: `ev_tol = 1e-3` (default)

**Severity**: critical
**Trigger**: Any row where |reported_ev - calculated_ev| > 0.001.

### 4. Freshness Coherence (`freshness_coherence`)

**Rule**: Non-stale rows must have parseable UTC timestamps.

**Implementation** (`always_on_site.R:615-622`):
```r
fresh_bad <- sum((!is.na(st) & !st) & !nba_is_parseable_utc(lu), na.rm = TRUE)
```

**Severity**: critical
**Trigger**: Any row marked `is_stale=FALSE` with unparseable `last_update_utc`.

### 5. Domain Isolation (`domain_isolation`)

**Rule**: If team markets are degraded AND player props are healthy AND publish state is C, something is structurally wrong.

**Implementation** (`always_on_site.R:624-634`):
```r
isolation_pass <- !(team_degraded && props_healthy && identical(state, "C"))
```

**Severity**: critical
**Trigger**: Team domain disabled + props available + hard-fail state.

---

## QA Flow

```
nba_build_snapshot(results_payload)
  -> snapshot (without QA)

nba_snapshot_qa(snapshot)
  -> { ok: bool, checks: tibble, failures: character[] }

nba_write_snapshot_files(snapshot)
  -> if qa.ok: write latest + update LKG
  -> if !qa.ok: keep LKG, log failure
```

---

## Client-Side Enforcement

### Current
- Recommendations tab: hidden when `!qa.ok || !execution_enabled` (`always_on_site.html:367-369`)
- KPI badge: shows PASS/FAIL for QA status (`always_on_site.html:504`)
- Data Quality tab: shows check details table (`always_on_site.html:540-551`)

### Planned (upgrade)
- **Hard-fail banner**: Persistent red bar below header when QA fails
- **Per-check badges**: Each check in Data Quality tab gets PASS (green) / FAIL (red) badge
- **Failure detail**: Banner shows which specific checks failed

---

## Upstream Math Verification (Audit Results)

All upstream formulas verified correct during Sprint 4 audit:

| Formula | Location | Status |
|---------|----------|--------|
| `american_to_probability()` | nba_utils.R | Correct. Includes vig. |
| `american_to_decimal()` | nba_utils.R | Correct. +odds: 1+o/100, -odds: 1+100/|o| |
| Devig normalization | NBAsimulation.R:1022-1033 | Correct. p_fair = p_raw / (p_over + p_under) |
| EV = p*payout - (1-p)*1 | nba_utils.R / NBAmetrics.R | Correct |
| Kelly: f = (bp - q) / b | nba_utils.R | Correct. Capped by KELLY_FRACTION, MAX_EDGE, MAX_STAKE |
| Shrinkage blend | NBAsimulation.R | Correct. final = (1-s)*model + s*market |
| Calibration (isotonic) | calibration_fit.R / calibration_apply.R | Correct. Monotonic. No double-application. |
| NegBin simulation | NBAsimulation.R | Correct. Uses MASS::rnegbin with estimated theta |
| Gaussian copula | NBAsimulation.R | Correct. mvtnorm::rmvnorm → pnorm → qnbinom |

---

## Test Coverage

Tests in `test-always-on-site.R` (planned):
1. Valid snapshot passes all QA checks
2. Out-of-bounds probability triggers FAIL
3. Inconsistent EV triggers FAIL
4. Missing odds sign triggers FAIL
5. Unparseable timestamp on fresh row triggers FAIL
6. Domain isolation violation triggers FAIL
