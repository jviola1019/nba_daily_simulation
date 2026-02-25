# Repo File Inventory

Date: 2026-02-25

## Scope

- Inventory generated from current repo tree (`rg --files`).
- Production entry points retained and documented.
- Unreferenced ad hoc diagnostics quarantined to `legacy/scripts/diagnostics/`.

## Production Entry Points

- `run_day.R` (daily governed main-site pipeline; now includes daily evaluation contract)
- `scripts/run_live_loop.R` (lightweight live-only loop; writes `output/live_latest.html`)
- `scripts/run_always_on_site.R` (existing HTTP server/scheduler path)
- `scripts/evaluate_model.R` (explicit evaluation CLI)
- `scripts/postgame_accuracy.R` (postgame accuracy CLI)

## Quarantine / Pruning Actions (This Pass)

- Moved unreferenced ad hoc diagnostic scripts from `scripts/` to `legacy/scripts/diagnostics/`:
  - `check_*` and `debug_retrain*.R`
- No active runtime entry point, module, or test file was removed.

## Full Manifest (generated)

```text
backtest\walk_forward.R
calibration\calibration_models\cal_isotonic_assists_20260211_20260212.rds
calibration\calibration_models\cal_isotonic_points_20260211_20260212.rds
calibration\calibration_models\cal_spline_rebounds_20260211_20260212.rds
calibration\calibration_models\calibration_index.rds
calibration\calibration_models\gating\gating_calibration_index.rds
calibration\calibration_models\gating\gcal_beta_assists_20260104_20260222.rds
calibration\calibration_models\gating\gcal_beta_assists_20260104_20260223.rds
calibration\calibration_models\gating\gcal_beta_points_20260104_20260222.rds
calibration\calibration_models\gating\gcal_identity_assists_20260104_20260222.rds
calibration\calibration_models\gating\gcal_identity_points_20260104_20260222.rds
calibration\calibration_models\gating\gcal_identity_rebounds_20260104_20260222.rds
calibration\calibration_models\gating\gcal_logistic_points_20260104_20260222.rds
calibration\calibration_models\gating\gcal_logistic_points_20260104_20260223.rds
calibration\calibration_models\gating\gcal_logistic_rebounds_20260104_20260222.rds
calibration\calibration_models\gating\gcal_logistic_rebounds_20260104_20260223.rds
calibration\evaluate_calibration.R
calibration\train_calibration.R
CHANGELOG.md
CLAUDE.md
config.R
data\registry_players.csv
data\registry_teams.csv
docs\ARCHITECTURE_ALWAYS_ON.md
docs\AUDIT.md
docs\AUDIT_FULL.md
docs\AUDIT_NBA_LIVE.md
docs\AUDIT_REPORT.md
docs\AUDIT_SITE.md
docs\AUDIT_UNBLOCK_RETRAINING.md
docs\audits\AUDIT_A_BLOCKERS.md
docs\audits\AUDIT_BLEND_CALIBRATION.md
docs\audits\AUDIT_CLOSED_LOOP_ACCURACY.md
docs\audits\AUDIT_DAILY_EVAL_CONTRACT.md
docs\audits\AUDIT_EV_SIDE_BALANCE.md
docs\audits\AUDIT_FINAL_AUTOMATION_READINESS.md
docs\audits\AUDIT_LATEST_HTML.md
docs\audits\AUDIT_LIVE_LOOP.md
docs\audits\audit_math_and_freshness.md
docs\audits\AUDIT_POST_PATCH.md
docs\audits\AUDIT_TEAM_MARKETS_PROB_SEMANTICS.md
docs\audits\COMMIT_VERIFICATION.md
docs\DATA_INTEGRITY_SPEC.md
docs\DATA_SOURCES.md
docs\DEPLOYMENT.md
docs\EVALUATION_METHODS.md
docs\MATH_QA_SPEC.md
docs\OPS_REPRO_SPEC.md
docs\POSTGAME_ACCURACY.md
docs\RETRAINING_ENABLEMENT_PLAN.md
docs\RUNBOOK.md
docs\RUNBOOK_ALWAYS_ON.md
docs\RUNBOOK_NBA_LIVE.md
docs\RUNBOOK_SITE.md
docs\RUNBOOK_UNBLOCK.md
docs\SITE_AUDIT.md
docs\UI_OUTPUT_STANDARDS.md
docs\UI_UX_SPEC.md
docs\UPGRADE_PLAN.md
docs\UPGRADE_PLAN_SITE.md
evaluate_model.R
legacy\scripts\diagnostics\check_blend.R
legacy\scripts\diagnostics\check_cache_sources.R
legacy\scripts\diagnostics\check_cal.R
legacy\scripts\diagnostics\check_data.R
legacy\scripts\diagnostics\check_html_players.R
legacy\scripts\diagnostics\check_snapshot_deep.R
legacy\scripts\diagnostics\check_snapshot_sources.R
legacy\scripts\diagnostics\check_snapshot_structure.R
legacy\scripts\diagnostics\check_sources.R
legacy\scripts\diagnostics\debug_retrain.R
legacy\scripts\diagnostics\debug_retrain2.R
NBAmarket.R
NBAmetrics.R
NBAsimulation.R
R\always_on_site.R
R\backtest_archive.R
R\backtest_integrity.R
R\calibration_apply.R
R\calibration_fit.R
R\cv_walkforward.R
R\daily_eval_contract.R
R\data_backfill.R
R\data_validation.R
R\espn_scoreboard.R
R\feature_engineering.R
R\gating_calibration.R
R\id_registry.R
R\install_deps.R
R\logging.R
R\metrics_eval.R
R\minutes_model.R
R\nba_utils.R
R\postgame_accuracy.R
R\prop_odds_api.R
R\providers\provider_balldontlie.R
R\providers\provider_hoopr.R
R\providers\provider_interface.R
R\providers\provider_nba_official.R
R\providers\provider_synthetic_history.R
R\publish_policy.R
R\statistics_report.R
README.md
reporting\always_on_site.html
run_day.R
scripts\audit_math.R
scripts\backfill_real.R
scripts\demo_calibration.R
scripts\evaluate_model.R
scripts\postgame_accuracy.R
scripts\purge_synthetic.R
scripts\rebuild_real_snapshots.R
scripts\rebuild_snapshots_only.R
scripts\run_always_on_site.R
scripts\run_live_loop.R
scripts\run_nightly.R
scripts\test_historical_sources.R
scripts\validate_html.R
scripts\verify_real_backtest.R
tests\fixtures\create_fixtures.R
tests\fixtures\mock_injuries.rds
tests\fixtures\mock_player_logs.rds
tests\fixtures\mock_prop_lines.rds
tests\fixtures\mock_schedule.rds
tests\fixtures\odds_api_event_props.json
tests\fixtures\odds_api_events.json
tests\fixtures\odds_api_team_markets.json
tests\testthat\data\registry_players.csv
tests\testthat\data\registry_teams.csv
tests\testthat\data\snapshots\simulation_results_2026-02-19.rds
tests\testthat\setup.R
tests\testthat\test-always-on-site.R
tests\testthat\test-backtest-archive.R
tests\testthat\test-backtest-integrity.R
tests\testthat\test-calibration.R
tests\testthat\test-cumulative-accuracy.R
tests\testthat\test-daily-eval-contract.R
tests\testthat\test-data-validation.R
tests\testthat\test-eval-freshness.R
tests\testthat\test-evaluate-model.R
tests\testthat\test-feature-engineering.R
tests\testthat\test-integration.R
tests\testthat\test-latest-html-institutional-qa.R
tests\testthat\test-live-loop.R
tests\testthat\test-live-math-renderer.R
tests\testthat\test-live-status-watch.R
tests\testthat\test-market.R
tests\testthat\test-math-qc.R
tests\testthat\test-metrics-eval-extended.R
tests\testthat\test-minutes-model.R
tests\testthat\test-no-file-growth.R
tests\testthat\test-postgame-accuracy.R
tests\testthat\test-proactive-recal.R
tests\testthat\test-professional-audit.R
tests\testthat\test-prop-csv-refresh.R
tests\testthat\test-prop-odds.R
tests\testthat\test-provider-interface.R
tests\testthat\test-publish-policy.R
tests\testthat\test-registry-calibration-teams.R
tests\testthat\test-rollover.R
tests\testthat\test-run-day-governance.R
tests\testthat\test-simulation.R
tests\testthat\test-site-qc.R
tests\testthat\test-statistics-report.R
tests\testthat\test-synthetic-history.R
tests\testthat\test-team-constraint.R
tests\testthat\test-ui-id-enforcement.R
tests\testthat\test-utils.R
```
