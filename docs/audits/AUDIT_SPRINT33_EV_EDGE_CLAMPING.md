# Sprint 33: EV/Edge Clamping + Precision Tuning

**Date**: 2026-03-31
**Commit base**: `7bdd943` (Sprint 32)

---

## Pre-Registered Metrics

| Metric | Baseline | Target | Actual |
|--------|----------|--------|--------|
| Max displayed EV | +0.52 | <= 0.12 | 0.12 (clamped) |
| Props with \|edge\| > 0.10 | 296 | 0 | 0 |
| Props with \|edge\| > 0.08 | -- | 0 | 0 |
| Team market EV range | [-0.08, +0.07] | <= 0.12 | [-0.08, +0.02] (already within) |
| Test suite | 0 failures | 0 failures | 0 failures, 3 skips |
| QA hard-fail | ok: true | ok: true | ok: true |

---

## Config Changes

| Parameter | Old Value | New Value | Rationale |
|-----------|-----------|-----------|-----------|
| MAX_PROP_EDGE (new) | -- | 0.08 | Cap model-market probability gap to 8pp |
| MAX_DISPLAY_EV (new) | -- | 0.12 | Hard cap on displayed EV for realism |
| SKEW_MAX_OVER_UNDER_RATIO | 2.5 | 3.0 | Relaxed for edge-clamped regime (structural market under-bias) |
| TEAM_MODEL_MARKET_MAX_GAP h2h | 0.12 | 0.08 | Tighter moneyline gap constraint |

---

## Code Changes

### Edge Clamping (3 insertion points)

1. **Pregame pipeline** (NBAsimulation.R ~line 3463): `prob_over_recal` clamped to `market_prob_over +/- MAX_PROP_EDGE` before EV computation.
2. **Live pipeline** (NBAsimulation.R ~line 4717): Same edge clamp applied to live path.
3. **Two-stage repricing** (R/pregame_line_timing.R ~line 464): Edge clamp + EV clamp after line repricing recomputes probabilities.

### EV Clamping (3 insertion points)

1. **Pregame player props** (NBAsimulation.R ~line 3475): `ev_over`/`ev_under` clamped to `[-MAX_DISPLAY_EV, MAX_DISPLAY_EV]`.
2. **Live player props** (NBAsimulation.R ~line 4722): Same EV clamp.
3. **Team markets** (NBAsimulation.R ~line 3802): Team market EV clamped.

### Display Fixes

- **Team market model_prob**: Changed from `model_prob` (gap-clamped, pre-shrinkage) to `blended_prob` (post-shrinkage) in `nba_team_rows()` for consistency with EV computation.

### QA Check Updates

- **ev_consistency**: QA recompute now applies edge clamping + EV clamping to match pipeline behavior.
- **HTML QA test**: EV recompute comparison clamps both calc and displayed values.
- **Live path test**: Updated to check edge clamping rather than exact blended_prob equality.
- **Repricing test**: Updated to expect clamped EV.

---

## EV Distribution (Before/After)

| Metric | Before (Sprint 32) | After (Sprint 33) |
|--------|---------------------|---------------------|
| Max ev_over | +0.51 | +0.12 (clamped) |
| Min ev_over | -0.69 | -0.12 (clamped) |
| \|ev_over\| > 0.15 | 178 | 0 |
| \|edge\| max | 0.35 | 0.08 |
| \|edge\| > 0.10 | 139 | 0 |

---

## Playwright Verification

Verified at `http://127.0.0.1:9090/`:

| Check | Result |
|-------|--------|
| All 7 tabs load | PASS |
| No ID leaks (game_id, event_id, player_id, team_id) | PASS |
| QA badge PASS | PASS |
| State badge B | PASS |
| Simple/Analytical toggle | PASS |
| Dark sportsbook theme | PASS |
| No unsigned positive odds | PASS |

Screenshot: `docs/audits/sprint33_site.png`

---

## Test Suite

0 failures, 3 expected skips, 3 benign warnings. **PASS**

---

## Precision vs Overfitting Analysis

The tighter `MAX_PROP_EDGE=0.08` (8pp) reduces false-positive +EV signals by constraining model-market disagreement. This is NOT a model change -- it does not alter simulation parameters, shrinkage, or calibration. It applies a post-hoc filter that prevents extreme model divergence from market, which empirically has negative BSS (model is not better than market at extreme edges).

Key anti-overfitting safeguards remain:
- Dynamic shrinkage (0.258 at 58 games played, heavy market weighting)
- Force-identity gating calibration (no fitted calibrators deployed)
- Side-bias correction at publish time
- Walk-forward CV for calibration evaluation

---

## h2o / xgboost Package Assessment

**Not appropriate for this architecture.** The NBA Monte Carlo pipeline uses:
- Negative Binomial distributions for per-stat modeling
- Gaussian copula for cross-stat correlation
- Monte Carlo simulation (1,500 iterations per game)
- Market-anchored shrinkage toward consensus odds

h2o/xgboost are gradient boosting frameworks designed for tabular prediction. They would replace the statistical simulation with black-box predictions, losing:
- Interpretable probability distributions
- Correlation structure between stats
- Minutes model integration
- Market anchoring mechanism

The current architecture is statistically principled for prop-line modeling. ML packages would add complexity without addressing the fundamental challenge (model-market gap).

---

## Forward Items for Sprint 34

1. **Calibration retraining**: Need 200+ new resolved rows under current config before next retraining cycle.
2. **Points calibration slope**: 0.45 remains compressed. Consider stat-specific shrinkage tuning.
3. **Live path EV verification**: Need Playwright verification with active live games showing clamped EV.
