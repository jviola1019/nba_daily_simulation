# Verification of 2026-02-28 Audit + State-Gate Root Cause

## Scope
- Verified the latest full script end-to-end against existing audit findings (`under-skew`, `team markets`, governance gates).
- Real data only; no threshold changes; no publish-policy bypass.

## Root Cause: Why Execution/Staking Were Disabled
- Observed pre-fix state in `output/nba_latest.html`: `Publish=B`, `Execution=OFF`, `Staking=OFF`.
- Exact gate trigger from `output/full_results_latest.rds` / `output/latest_snapshot.json`:
  - `Required market coverage 80.0% is below 95.0%.`
  - Coverage table showed one missing game had `game_status=in_progress` and no team markets, producing 4/5 coverage.
- Defect:
  - Coverage denominator included in-progress/live games even though live games are intentionally excluded from pregame recommendations/tables.

## Fix Applied
- File: `R/publish_policy.R`
  - Added `.pp_schedule_is_live()` to classify live/in-progress schedule rows.
  - Updated `.pp_calc_game_market_coverage()` to exclude live/in-progress games from coverage denominator.
- File: `tests/testthat/test-publish-policy.R`
  - Added regression test: `evaluate_publish_policy excludes in-progress games from coverage denominator`.

## Validation Runs
1. `Rscript -e "testthat::test_file('tests/testthat/test-publish-policy.R', reporter='summary')"`
   - Result: PASS
2. `Rscript run_day.R 2026-02-28`
   - Result: PASS
   - Final state: `Publish=A`, `Execution=ENABLED`, `Staking=ENABLED`
3. `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
   - Result: PASS (full suite)
4. `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=player_props --out=output/eval_latest/player_props`
   - Result: PASS (`n=1302`)
5. `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=team_markets --out=output/eval_latest/team_markets`
   - Result: PASS (`n=102`)
6. `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=overall --out=output/eval_latest`
   - Result: PASS (`n=1404`)
7. `Rscript scripts/audit_ev_balance.R`
   - Result: PASS, updated `docs/audits/AUDIT_EV_BALANCE_2026-02-28.md`
8. `Rscript scripts/audit_over_under_skew.R`
   - Result: PASS, updated `docs/audits/AUDIT_OVER_UNDER_SKEW_2026-02-28.md`

## Current Metrics Snapshot (Post-Fix)
- Player props (`output/eval_latest/player_props/metrics_summary.csv`):
  - blended vs market deltas: Brier `-0.00311`, LogLoss `-0.00633`, ECE `-0.02149`
- Team markets (`output/eval_latest/team_markets/metrics_summary.csv`):
  - model/blended vs market deltas: Brier `+0.01004`, LogLoss `+0.02436`, ECE `+0.03260`
- Over/under skew (`output/audit_ev_side_split_latest.csv`):
  - assists under/over +EV ratio `1.49`
  - points under/over +EV ratio `2.07`
  - rebounds under/over +EV ratio `1.44`

## Status
- Governance gate defect that disabled execution/staking is fixed and regression-covered.
- Execution/staking now correctly reflect policy outcome.
- Remaining quantitative gaps (team-market underperformance, persistent under-heavy +EV mix) remain active and are tracked in the remediation plan.
