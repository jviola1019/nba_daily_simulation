# Recommendation Freshness + Retest Audit (2026-02-28)

## Scope
- Objective: enforce stricter pregame recommendation freshness without relaxing governance, then retest accuracy/Brier and live behavior.
- Data policy: real sources only; no synthetic lines/outcomes; no threshold relaxations.
- Code scope: minimal diffs in `config.R`, `NBAmarket.R`, `tests/testthat/test-market.R`, and README documentation.

## Pre-Implementation Plan (Executed)
1. Baseline capture
   - Run `scripts/audit_over_under_skew.R`
   - Run `scripts/audit_ev_balance.R`
   - Run `scripts/evaluate_model.R` for `player_props`, `team_markets`, `overall`
   - Snapshot baseline outputs to `output/audit_snapshots_2026-02-28_pre_change/`
2. Deterministic fix
   - Add config-governed freshness guard for pregame recommendation rows only
   - Exclude stale/over-age recommendation rows before ranking
   - Keep live loop behavior unchanged (live path governed separately)
3. Regression tests
   - Add unit coverage for stale/old exclusion and disabled-guard behavior
4. Full validation
   - Full `testthat` suite
   - `run_day.R` for `2026-02-19`, `2026-02-20`, and `2026-02-28`
   - `run_live_loop.R --once` live smoke
   - Re-run evaluations and audits, compare before/after Brier/accuracy artifacts

## Defect → Fix → Test → Validation

### 1) Pregame recommendations could still include stale/over-age lines
- Defect
  - Recommendation ranking filtered on `ev > 0` but did not hard-exclude stale/aged pregame rows.
- Fix
  - Added config:
    - `RECOMMENDATION_REQUIRE_FRESH_LINES <- TRUE`
    - `RECOMMENDATION_MAX_AGE_MINUTES <- ODDS_STALENESS_TTL_MINUTES`
  - Added `.recommendation_freshness_guard_config()` and `.apply_recommendation_freshness_guard()` in `NBAmarket.R`.
  - Applied guard inside `.build_recommendation_table(...)` before final ranking.
  - Guard applies only to `scope` matching `pregame_*`; live scope is not filtered here.
- Tests
  - `tests/testthat/test-market.R`
    - `pregame recommendations exclude stale/over-age rows when freshness guard is enabled`
    - `recommendation freshness guard can be disabled and does not filter live scope`
- Validation
  - `test-market.R` PASS
  - Full test suite PASS

### 2) Documentation gap for recommendation freshness behavior
- Defect
  - README did not explicitly describe the recommendation freshness guard knobs and scope.
- Fix
  - Added README section in QA gates describing:
    - guard controls
    - pregame-only enforcement
    - live isolation
- Tests
  - Documentation-only change.
- Validation
  - Manual review in `README.md` PASS.

## Validation Runs (Executed)

### Test suite
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`: PASS
- `Rscript -e "testthat::test_file('tests/testthat/test-latest-html-institutional-qa.R', reporter='summary')"`: PASS

### Pipeline runs
- `Rscript run_day.R 2026-02-19`: PASS (strict historical mode; no active games; publish B expected)
- `Rscript run_day.R 2026-02-20`: PASS (strict historical mode; no active games; publish B expected)
- `Rscript run_day.R 2026-02-28`: PASS (active slate; publish A; execution/staking enabled)

### Live run
- `Rscript scripts/run_live_loop.R --date=2026-02-28 --once`: PASS
- Observed cycle: ~4.98s on no-live slate fast-exit path.

### Evaluation + audits
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=player_props`: PASS
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=team_markets`: PASS
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=overall`: PASS
- `Rscript scripts/audit_over_under_skew.R`: PASS
- `Rscript scripts/audit_ev_balance.R`: PASS

## Before/After Accuracy/Brier Deltas

Baseline snapshot:
- `output/audit_snapshots_2026-02-28_pre_change/`

Post-change comparison:
- `output/eval_latest/metrics_summary.csv`
- `output/audit_ou_scoring_latest.csv`
- `output/audit_ou_side_balance_latest.csv`

Result:
- `EVAL_NO_DIFF`
- `OU_SCORING_NO_DIFF`
- `OU_SIDE_NO_DIFF`

Interpretation:
- This change is a recommendation-layer execution-quality hardening step.
- Resolved-row model scoring (Brier/logloss/ECE) remains unchanged, as expected.

## Governance/Integrity Notes
- No publish threshold/gate changes.
- No synthetic rows or fabricated odds/outcomes introduced.
- Publish state remains policy-derived (`publish_policy.R`) per run context.
- Live and pregame remain isolated in recommendation handling.

## Files Changed In This Pass
- `config.R`
- `NBAmarket.R`
- `tests/testthat/test-market.R`
- `README.md`
- `docs/audits/AUDIT_RECOMMENDATION_FRESHNESS_2026-02-28.md`

