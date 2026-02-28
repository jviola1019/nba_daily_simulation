# Sprint Plan + Audit (2026-02-28)

## Scope and Constraints (Locked)
- Real data only (no synthetic lines/outcomes).
- No governance threshold relaxation.
- Publish state and execution/staking remain governed by `publish_policy.R`.
- Deterministic overwrite-oriented outputs.

## What Was Verified in This Pass

### 1) Pregame vs Live Separation (P0)
Issue verified:
- In-progress/started games can leak into pregame tables when ID alignment is imperfect or status feed lags.

Fix implemented:
- `NBAmarket.R`
  - Added schedule exclusion helper using:
    - live status flags
    - status text (`in_progress/live`)
    - started-time check (`commence_time_utc <= render_ref_time`, excluding finished games)
  - Added matchup-key fallback exclusion (normalized `home_team/away_team`) in addition to ID exclusion.
  - Applied to both player and team pregame tables before recommendations.

Validation:
- `tests/testthat/test-live-math-renderer.R` updated and PASS.
- Rendered `output/nba_latest.html` after patch: pregame matchups exclude the in-progress matchup (`HOU @ MIA`) and show only non-live matchups.

### 2) Under/Over Audit Selection Robustness (P1)
Issue verified:
- Audit scripts selected the latest walk-forward file by filename, which can be unresolved-only after strict historical runs, causing false failures/empty audits.

Fix implemented:
- `scripts/audit_over_under_skew.R`
- `scripts/audit_ev_balance.R`
  - Added resolved-file picker that selects the latest file with resolved non-push points/rebounds/assists rows.

Validation:
- Both scripts now load `walk_forward_2026-01-04_2026-02-27.csv` (resolved rows present) and complete successfully.

### 3) Under-Skew Diagnostics Data Completeness (P1)
Issue verified:
- Historical under-skew attribution was blocked by missing minute/side-bias context in resolved archives.

Fix implemented:
- `R/backtest_archive.R`
  - Persisted side-bias and minute diagnostics from snapshots into walk-forward rows:
    - `projected_minutes`
    - `side_bias_minutes_bucket`
    - `side_bias_shift_source`
    - `side_bias_shift_logit`
    - `side_bias_n`
    - `side_bias_guard_allow`
    - `side_bias_guard_reason`
    - `prob_over_model_for_blend_pre_side_bias`
  - Mapped `context_minutes_recent_mean` from `projected_minutes` when available for compatibility.

Validation:
- Archive extraction sanity run confirmed these fields populate for current snapshots.

### 4) Live Statistical Guideline Parity (Pregame vs Live)
Verified from code path (`NBAsimulation.R`):
- Live path uses market anchoring/shrinkage (`shrink_probability_toward_market`).
- Live path applies post-shrinkage calibration (`apply_gating_calibration_vector`) before EV/stake.
- Live path computes stake units/USD using same stake functions.
- Devig and odds/probability integrity checks remain active.

### 5) Player/Team Data Sanity
Checks performed:
- No `Chris Paul` rows in current pregame table.
- No rows with player `team` outside the game matchup teams (`team_not_in_matchup_rows = 0`).

Note:
- Registry-vs-current-team mismatches can appear due legitimate roster movement and registry lag; runtime roster reconciliation remains active and logs changes each run.

## Current Under/Over Skew Status (Resolved Real Rows)
Source: latest resolved audit outputs (`output/audit_ou_*.csv`).
- Under-heavy +EV remains statistically significant in points/rebounds/assists.
- Stale line age contributes materially, but skew persists in fresh-line subsets.
- This indicates a mixed cause: market structure + model-side conservatism in some stat slices.

## Solutions Plan (Next Controlled Steps)

### A) Controlled Points/Rebounds Bias Reduction (No Gate Relaxation)
- Keep per-stat holdout guard active.
- Run exact-row A/B only on points/rebounds raw-rate components (usage/pace/opponent/minute-bucket priors).
- Promote only if holdout deltas are non-worsening and EV-imbalance delta is non-worsening.

### B) Stale-Line Attenuation Discipline
- Keep stale attenuation as weighting/guard input only.
- Do not fabricate probability shifts for stale rows.
- Continue reporting fresh vs stale skew separately.

### C) Live/Pregame Integrity Enforcement
- Keep pregame tables/recommendations excluding live/started games by ID + matchup key.
- Keep live rows isolated to Live In-Game.

### D) Roster Integrity Hardening
- Add deterministic registry-refresh + mismatch reporting gate in run logs.
- Fail closed only on impossible team assignment (team not in matchup), not on registry lag.

## Validation Runs Completed
- `Rscript run_day.R 2026-02-28` PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-live-math-renderer.R')"` PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-live-loop.R')"` PASS
- `Rscript scripts/audit_over_under_skew.R` PASS
- `Rscript scripts/audit_ev_balance.R` PASS

## Open Items (Tracked)
- Provider ID mismatch warnings still occur; name/team fallback is working but should be reduced by stronger source-to-schedule key reconciliation.
- Under-skew remains a quantitative gap to improve via guarded A/B feature updates.
