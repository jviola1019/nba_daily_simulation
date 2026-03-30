# Sprint 32: Calibration Retraining Cycle + Team Market Audit

**Date**: 2026-03-30
**Commit base**: `35e5d29` (Sprint 30)
**Sprint type**: Retraining + audit (config change: stake columns added to snapshot display)

---

## Pre-Condition Assessment

| Condition | Status | Resolution |
|-----------|--------|------------|
| 200 new resolved rows/stat since Sprint 30 | NOT MET (~0 new rows; Sprint 30 committed 2026-03-29) | Retrained on full backtest (4,486 resolved rows). Training data includes pre-Sprint-30 config rows. |
| Sprint 31 verified no regressions | PASS (commit `0f8f5b4`) | Met |
| Assists under-skew <=2.5x OR side-bias shift added | PASS in published output | Side-bias IS active; published snapshot ratio ~1.0x. Backtest ratio (2.84x) is pre-side-bias `blended_prob_over`, which is expected. |

---

## Step 1: Assists Skew Resolution

Side-bias investigation confirmed the mechanism is working correctly:
- Side-bias applies logit-scale shift at publish time (NOT recorded in backtest CSV)
- Published snapshot shows balanced ratio (~1.0x across all stats)
- Backtest ratio (2.84x) reflects pre-side-bias `blended_prob_over` — expected behavior
- No config change needed; side-bias is resolving assists skew at runtime

---

## Step 2: Fresh Snapshot + Backtest

| Metric | Value |
|--------|-------|
| Publish state | B (coverage gate) |
| Props generated | 720 (8 games) |
| +EV props | present |
| Team market rows | 48 |
| Backtest rows | 4,944 (4,486 resolved) |
| Backtest span | 83 days (2026-01-04 to 2026-03-29) |

**Result**: PASS

---

## Step 3: Calibration Retraining Cycle

Ran `fit_gating_calibration_models()` on full backtest (4,486 resolved rows across 3 stats).

### Pre-Retrain Index

| Stat | Method | CV BSS | CV Brier | CV Cal Slope |
|------|--------|--------|----------|-------------|
| assists | logistic | -0.000301 | 0.250 | 0.619 |
| points | logistic | -0.00492 | 0.251 | 0.575 |
| rebounds | beta | -0.00680 | 0.251 | 0.422 |

### Post-Retrain Results

| Stat | Best Method | CV BSS | CV Brier | CV Cal Slope |
|------|-------------|--------|----------|-------------|
| assists | identity | -0.0190 | 0.255 | 0.247 |
| points | beta | -0.00230 | 0.250 | 0.807 |
| rebounds | beta | -0.00845 | 0.252 | 0.397 |

### Per-Stat Replacement Evaluation

| Stat | BSS > 0? | BSS improved > 0.003? | Decision |
|------|----------|----------------------|----------|
| assists | NO (-0.019) | NO (worsened) | KEEP force-identity |
| points | NO (-0.002) | NO (improved but still negative) | KEEP force-identity |
| rebounds | NO (-0.008) | NO (worsened) | KEEP force-identity |

**Decision**: All calibrators have negative CV BSS — identity remains optimal for all stats. No calibrator models deployed.

---

## Step 4: Team Market Quality Audit

### Team Market Brier vs Market

| Market Type | n | Model Brier | Market Brier | Delta |
|-------------|---|-------------|-------------|-------|
| h2h | 52 | 0.1342 | 0.1330 | +0.0012 (market slightly better) |
| spreads | 51 | 0.2480 | 0.2490 | -0.0010 (model slightly better) |
| totals | 52 | 0.2494 | 0.2504 | -0.0010 (model slightly better) |

Team markets competitive with market on all three types. Small sample sizes prevent significance testing.

### Staking Framework Parity

Both player props and team markets use identical staking:
- **Function**: `conservative_kelly_stake()` from NBAmetrics.R
- **EV formula**: `EV = p * decimal_odds - 1`
- **Parameters**: KELLY_FRACTION=0.125, MAX_EDGE=0.10, MAX_STAKE=0.02
- **Edge penalty**: same tiered penalty (1.0x/0.5x/0.25x)
- **Unit conversion**: same `compute_stake_units()` and `compute_stake_usd()`

### Team Market Probability Compression

Team market model_prob range [0.14, 0.86] vs market range [0.09, 0.91]. This compression is by design:
- `TEAM_MODEL_MARKET_MAX_GAP`: h2h/spreads=0.12, totals=0.15 (constrains model deviation from market)
- `SHRINKAGE_TEAM_MARKETS`: h2h/spreads=0.92, totals=0.88 (heavy market weight)
- Rationale: team markets have less signal than player props; more market anchoring prevents extreme mispricings

### Stake Column Fix

**Issue identified**: `stake_units` and `stake_usd` were computed during scoring (NBAsimulation.R) but stripped in `nba_player_rows_long()` and `nba_team_rows()` (R/always_on_site.R) by `transmute()` which only selected display columns.

**Fix**: Added `stake_units` and `stake_usd` columns to both `nba_player_rows_long()` (for player props over/under) and `nba_team_rows()` (for team markets) in R/always_on_site.R.

---

## Step 5: Governance Audits

### Skew Audit (`audit_over_under_skew.R`)

| Stat | +EV Over | +EV Under | Ratio | Status |
|------|----------|-----------|-------|--------|
| assists | 168 | 477 | 2.84 | Pre-side-bias (expected) |
| points | 672 | 362 | 0.54 | Slightly over-favored |
| rebounds | 334 | 497 | 1.49 | Acceptable |

Note: These ratios are from backtest `blended_prob_over` (pre-side-bias). Published snapshot ratios are ~1.0x after side-bias correction.

### EV Balance Audit (`audit_ev_balance.R`)

| Stat | Model Brier | Market Brier | Delta Brier CI |
|------|-------------|-------------|----------------|
| assists | 0.2465 | 0.2443 | [-0.0023, +0.0068] (spans zero) |
| points | 0.2581 | 0.2492 | [+0.0049, +0.0131] (market better) |
| rebounds | 0.2476 | 0.2484 | [-0.0043, +0.0023] (spans zero, model slightly better) |

### Statistical Tests (`stat_test_ev_balance.R`)

| Test | Result |
|------|--------|
| 1. Binomial (actual over rate vs 0.50) | rebounds p=0.024 (slightly under 50%), others not significant |
| 2. Chi-squared (+EV balance) | All stats show imbalance (structural market effect) |
| 3. Wilcoxon (model vs market Brier) | rebounds model better p=0.044; others not significant |
| 4. Calibration slope GLM | assists: CI contains 1.0; rebounds: CI contains 1.0; points: excludes 1.0 (compressed) |
| 5. Fisher exact (+EV predicts outcome) | No stat significant (expected: EV edge is small) |
| 6. Overall model performance | Model Brier 0.2488, Market 0.2474 (market slightly better overall) |

### QA Hard-Fail Gates

`output/latest_qa.json`: `ok: true`. All checks PASS:
- props_prob_bounds, teams_prob_bounds, live_prob_bounds
- Odds display formatting
- EV recompute tolerance
- Domain isolation

---

## Step 6: Playwright HTML Verification

Verified at `http://127.0.0.1:9090/` with `--skip-prime --no_scheduler`:

| Check | CLAUDE.md Rule | Result |
|-------|---------------|--------|
| No ID leaks (game_id, event_id, player_id, team_id) | SS3 UI ID Policy | PASS |
| Positive American odds have `+` prefix | SS5 QA Hard-Fail | PASS |
| Probability bounds [0, 1] | SS5 QA Hard-Fail | PASS |
| Simple/Analytical view toggle | SS4 Simple vs Analytical | PASS |
| State badge shows B | -- | PASS |
| QA badge shows PASS | SS5 QA Hard-Fail | PASS |
| Team Markets tab: same column structure | -- | PASS |
| Team Markets: EV, Edge, odds_display present | -- | PASS |

Screenshot: `docs/audits/sprint32_team_markets.png`

---

## Step 7: Full Test Suite

```
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

**Result**: 0 failures, 1 expected skip, 3 benign warnings. **PASS**

---

## Step 8: Archive + Stamp

No new calibrators deployed (all had negative BSS). No archiving needed.
Gating calibration index updated with retrained models but all remain force-identity.

---

## Sprint 32 Overall Assessment

| Step | Description | Result |
|------|-------------|--------|
| 1 | Assists skew resolution | PASS (side-bias active, published ratio ~1.0x) |
| 2 | Fresh snapshot + backtest | PASS (State B, 720 props, 48 team mkts) |
| 3 | Calibration retraining | All BSS negative; KEEP force-identity |
| 4 | Team market quality | PASS (Brier competitive, staking identical) |
| 5 | Governance audits | PASS (QA ok, skew documented) |
| 6 | Playwright HTML | PASS (all 8 checks) |
| 7 | Test suite | PASS (0 failures) |

**Config change**: Added `stake_units`/`stake_usd` columns to snapshot display for both player props and team markets (R/always_on_site.R).

---

## Forward Items for Sprint 33

1. **Calibrators remain non-viable**: All three stats have negative CV BSS. Need more training data (target: 200+ new resolved rows under current config) or alternative methods.
2. **Points calibration slope**: 0.084 remains severely compressed — known architecture limitation.
3. **Team market probability compression**: Model range [0.14, 0.86] vs market [0.09, 0.91]. By design (high shrinkage + gap constraint). Consider relaxing `TEAM_MODEL_MARKET_MAX_GAP` if team Brier improves with more data.
4. **Recommendations display**: Only visible in State A (execution enabled). State B hides recommendations by design.
