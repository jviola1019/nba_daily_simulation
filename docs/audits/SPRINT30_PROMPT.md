# Sprint 30 Verification + Issue Investigation

## Context

The following changes were made in this session and are uncommitted:

### `config.R` — Two calibration changes
1. `GATING_CALIBRATION_FORCE_IDENTITY_STATS` expanded from `c("assists", "points")` to `c("assists", "points", "rebounds", "h2h", "spreads", "totals")` — disables calibration gating for all stats including team markets
2. `MU_MARKET_SHRINKAGE` for points reduced `0.60 → 0.50`; for assists increased `0.50 → 0.60`

### `R/always_on_site.R` — NULL-date crash fix
- `as.Date(NULL)` returns `Date(0)` which caused `is.na()` to crash in `nba_update_once()`. Fixed with proper NULL/length guard.

### Tests modified
- `tests/testthat/test-simulation.R`
- `tests/testthat/test-skew-statistical.R`
- `tests/testthat/test-always-on-robustness.R`

---

## Issues Found — Investigate in Order

### Issue 1: `is_stale` Saturated at ~99% TRUE (Blocker-Grade)

From `docs/audits/AUDIT_OVER_UNDER_SKEW_2026-03-26.md`:
- `points | stale_flag=99.1%`
- `rebounds | stale_flag=99.0%`
- `assists | stale_flag=98.9%`

The audit notes: *"`is_stale` is a runtime freshness flag and may be saturated in historical replays."*

**Task:** Determine whether this is expected behavior in backtest replay or a real runtime defect.

1. Read `R/prop_odds_api.R` and locate the `is_stale` assignment logic. What condition sets it TRUE?
2. Read `backtest/results/walk_forward_2026-01-04_2026-03-26.csv` (header only) and check whether `is_stale` is populated from snapshot data or recomputed at resolution time.
3. Run: check a sample of rows — are `line_timestamp_utc` and `commence_time_utc` parseable and producing valid line ages?
4. If `is_stale` is a replay artifact (snapshot-time flag preserved, not recomputed), document that in a note. If it is being incorrectly set at runtime, identify the root cause.
5. Check `output/latest_snapshot.json` — what is the `is_stale` distribution in the live snapshot?

---

### Issue 2: Points Calibration Slope Severely Compressed (slope=0.084)

From `docs/audits/AUDIT_EV_BALANCE_2026-03-26.md`:
- `points/blended`: slope=0.084, intercept=-0.096 — severely under-dispersed (well-calibrated = 1.0)
- `assists/blended`: slope=0.855 — moderate compression
- `rebounds/blended`: slope=0.772 — moderate compression

The Sprint 30 config change reduces `MU_MARKET_SHRINKAGE` for points from 0.60 → 0.50 and expands force-identity to include rebounds.

**Task:** Verify these changes address the root cause.

1. Run `/run-day` for today's date to generate a fresh snapshot with the Sprint 30 config.
2. After completion, run `/audit ev-balance` to generate updated calibration slope metrics.
3. Compare new `points/blended` slope to the baseline of 0.084. Has dispersion improved?
4. Run `/audit skew` to check whether the assists +EV under-share (was 78.81%) has shifted.
5. If slope is still <0.5 for points, investigate whether `MU_MARKET_SHRINKAGE=0.50` is still over-compressing or whether the gating force-identity change is the more effective lever.

---

### Issue 3: Assists Under-Skew Statistically Confirmed — Model Fix Verification

From `docs/audits/AUDIT_OVER_UNDER_SKEW_2026-03-26.md`:
- Assists +EV ratio: 3.72× (107 over vs 398 under) — statistically significant (p=0.000000)
- Assists/over ROI: -10.43% | Assists/under ROI: +3.58%
- Bootstrap CI on under-over edge diff: [0.0698, 0.1045] (excludes zero)
- K-fold stability: all 5 folds show under_share >0.5

The Sprint 30 config increases assists `MU_MARKET_SHRINKAGE` from 0.50 → 0.60 (more pull toward market).

**Task:** Verify the fix is directionally correct.

1. After running `/run-day` (from Issue 2 above), check today's snapshot: what is the assists `prob_over` distribution vs `market_prob_over`?
2. The audit shows assists raw model under-predicts overs (raw 42.7% vs actual 48.1%). Does the increased shrinkage toward market (49.8%) pull `blended_prob_over` closer to 48–49%?
3. Check the sign of `ev_over` vs `ev_under` in today's assists picks. Are overs now appearing more often as +EV?
4. If under-skew persists, check whether a `SIDE_BIAS_SHIFT` for assists is needed in addition to shrinkage.

---

### Issue 4: `GATING_CALIBRATION_FORCE_IDENTITY_STATS` Expansion — Regression Check

This is the most significant config change: calibration gating now forced to identity for ALL stats including team markets.

**Task:** Confirm no regressions from this change.

1. Run full test suite: `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
2. Check for any test that previously tested calibrator application (non-identity) on rebounds — the gating for rebounds was RE-ENABLED in Sprint 23 and this change reverts it.
3. Read `calibration/calibration_models/gating/gating_calibration_index.rds` — what does the gating index show for rebounds? Was the isotonic calibrator (BSS 0.017, Brier -0.0021) genuinely being applied before this change?
4. Review `tests/testthat/test-skew-statistical.R` changes — confirm new test expectations are consistent with Sprint 30 identity gating.
5. If tests pass and rebounds calibrator was providing genuine improvement (BSS 0.017), document the trade-off: identity chosen for Sprint 30 to allow clean skew diagnosis, with calibration re-evaluation deferred.

---

### Issue 5: Uncommitted Changes — Commit on Pass

After all above issues are verified and tests pass:

1. Run full test suite one final time.
2. If 0 failures: commit all 9 modified files with message following sprint convention:
   - `Sprint 30: expand force-identity gating, adjust MU shrinkage, fix NULL-date crash`
3. Do NOT commit if any test failures remain — report blockers instead.

---

## Pre-Registered Analysis Rules

1. Do not relax any QA hard-fail gates to achieve a passing pipeline state.
2. Do not modify calibration thresholds or model parameters beyond what is already changed in this session.
3. If Issue 1 reveals `is_stale` is a runtime defect (not a replay artifact), treat it as a blocker and do not proceed to commit until resolved.
4. Report all results regardless of outcome — no cherry-picking.
5. Run audits on the fresh snapshot only (today's date), not synthetic or backdated data.
