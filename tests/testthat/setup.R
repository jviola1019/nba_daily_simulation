## =============================================================================
## Test Setup - Source all modules and create fixtures
## =============================================================================

library(testthat)

## Source modules from project root
project_root <- normalizePath(file.path(dirname(getwd()), ".."), winslash = "/")
if (!file.exists(file.path(project_root, "config.R"))) {
  ## Try alternative paths
  candidates <- c(
    normalizePath("../..", winslash = "/"),
    getwd(),
    Sys.getenv("NBA_PROJECT_ROOT", unset = "")
  )
  for (p in candidates) {
    if (nzchar(p) && file.exists(file.path(p, "config.R"))) {
      project_root <- p
      break
    }
  }
}

## Test run mode: set NBA_TEST_FAST_ONLY=true to skip slow integration tests
NBA_TEST_FAST_ONLY <- identical(
  tolower(trimws(Sys.getenv("NBA_TEST_FAST_ONLY", "false"))),
  "true"
)

## Source config (suppress interactive output)
options(nba_sim.show_config = FALSE)
tryCatch(source(file.path(project_root, "config.R")), error = function(e) {
  message("Could not source config.R: ", conditionMessage(e))
})

## Sandbox all mutable runtime paths to keep test runs idempotent.
test_runtime_dir <- file.path(tempdir(), "nba_test_runtime")
dir.create(file.path(test_runtime_dir, "output"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(test_runtime_dir, "backtest", "results"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(test_runtime_dir, "run_logs"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(test_runtime_dir, "calibration", "calibration_models"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(test_runtime_dir, "data", "cache"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(test_runtime_dir, "data", "props"), recursive = TRUE, showWarnings = FALSE)
assign("OUTPUT_DIR", file.path(test_runtime_dir, "output"), envir = .GlobalEnv)
assign("SEASON_BACKTEST_RESULTS_DIR", file.path(test_runtime_dir, "backtest", "results"), envir = .GlobalEnv)
assign("AUTO_RETRAIN_LOG_FILE", file.path(test_runtime_dir, "run_logs", "retraining_log.csv"), envir = .GlobalEnv)
assign("BACKTEST_BACKFILL_LOG_FILE", file.path(test_runtime_dir, "run_logs", "backfill_log.csv"), envir = .GlobalEnv)
assign("BACKTEST_INTEGRITY_LOG_FILE", file.path(test_runtime_dir, "run_logs", "integrity_audit_log.csv"), envir = .GlobalEnv)
assign("FEED_HEALTH_LOG_FILE", file.path(test_runtime_dir, "run_logs", "feed_health_log.csv"), envir = .GlobalEnv)
assign("CLV_LOG_FILE", file.path(test_runtime_dir, "run_logs", "clv_log.csv"), envir = .GlobalEnv)
assign("CLV_OPENING_LEDGER_FILE", file.path(test_runtime_dir, "output", "opening_lines_ledger.csv"), envir = .GlobalEnv)
assign("CLV_CLOSING_LEDGER_FILE", file.path(test_runtime_dir, "output", "closing_lines_ledger.csv"), envir = .GlobalEnv)
assign("REF_CREW_PRIOR_FILE", file.path(project_root, "data", "referee_crew_priors.csv"), envir = .GlobalEnv)
assign("AUTO_RETRAIN_MODEL_DIR", file.path(test_runtime_dir, "calibration", "calibration_models"), envir = .GlobalEnv)
assign("NBA_CACHE_DIR", file.path(test_runtime_dir, "data", "cache"), envir = .GlobalEnv)
assign("NBA_PROP_CSV_DIR", file.path(test_runtime_dir, "data", "props"), envir = .GlobalEnv)
assign("RUN_LOG_KEEP_HISTORY", FALSE, envir = .GlobalEnv)

## Shared date anchors for tests: always historical relative to current system date.
## Optional override: NBA_TEST_REF_DATE=YYYY-MM-DD (must be < Sys.Date()).
test_today <- as.Date(Sys.Date())
override_ref <- as.Date(Sys.getenv("NBA_TEST_REF_DATE", unset = ""))
test_run_date <- override_ref
if (is.na(test_run_date) || test_run_date >= test_today) {
  test_run_date <- as.Date(test_today - 1)
}
if (is.na(test_run_date) || test_run_date >= test_today) {
  test_run_date <- as.Date(test_today - 2)
}
assign("TEST_RUN_DATE", test_run_date, envir = .GlobalEnv)
assign("TEST_PREV_DATE", as.Date(test_run_date - 1), envir = .GlobalEnv)
assign(
  "TEST_RUN_LAST_UPDATE_UTC",
  sprintf("%sT20:00:00Z", format(test_run_date, "%Y-%m-%d")),
  envir = .GlobalEnv
)

## Source utils
tryCatch(source(file.path(project_root, "R", "nba_utils.R")), error = function(e) {
  message("Could not source nba_utils.R: ", conditionMessage(e))
})

## Source logging
tryCatch(source(file.path(project_root, "R", "logging.R")), error = function(e) {
  message("Could not source logging.R: ", conditionMessage(e))
})

## Source data validation
tryCatch(source(file.path(project_root, "R", "data_validation.R")), error = function(e) {
  message("Could not source data_validation.R: ", conditionMessage(e))
})

## Source feature engineering
tryCatch(source(file.path(project_root, "R", "feature_engineering.R")), error = function(e) {
  message("Could not source feature_engineering.R: ", conditionMessage(e))
})

## Source minutes model
tryCatch(source(file.path(project_root, "R", "minutes_model.R")), error = function(e) {
  message("Could not source minutes_model.R: ", conditionMessage(e))
})

for (.s16_file in c("clv_tracking.R", "sgp_engine.R", "blowout_model.R",
                    "late_news_detector.R", "usage_reallocation.R",
                    "referee_ingestion.R", "market_governance.R")) {
  tryCatch(source(file.path(project_root, "R", .s16_file)), error = function(e) {
    message("Could not source ", .s16_file, ": ", conditionMessage(e))
  })
}
rm(.s16_file)

## Source metrics
tryCatch(source(file.path(project_root, "NBAmetrics.R")), error = function(e) {
  message("Could not source NBAmetrics.R: ", conditionMessage(e))
})

## Source registry and calibration helpers
tryCatch(source(file.path(project_root, "R", "id_registry.R")), error = function(e) {
  message("Could not source id_registry.R: ", conditionMessage(e))
})
## Keep tests from mutating production registries.
if (exists(".registry_players_path", inherits = TRUE) && exists(".registry_teams_path", inherits = TRUE)) {
  registry_dir <- file.path(test_runtime_dir, "registry")
  dir.create(registry_dir, recursive = TRUE, showWarnings = FALSE)
  players_src <- file.path(project_root, "tests", "testthat", "data", "registry_players.csv")
  teams_src <- file.path(project_root, "tests", "testthat", "data", "registry_teams.csv")
  players_dst <- file.path(registry_dir, "registry_players.csv")
  teams_dst <- file.path(registry_dir, "registry_teams.csv")
  if (file.exists(players_src)) file.copy(players_src, players_dst, overwrite = TRUE)
  if (file.exists(teams_src)) file.copy(teams_src, teams_dst, overwrite = TRUE)
  assign(".registry_players_path", players_dst, envir = .GlobalEnv)
  assign(".registry_teams_path", teams_dst, envir = .GlobalEnv)
}
tryCatch(source(file.path(project_root, "R", "metrics_eval.R")), error = function(e) {
  message("Could not source metrics_eval.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "cv_walkforward.R")), error = function(e) {
  message("Could not source cv_walkforward.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "calibration_fit.R")), error = function(e) {
  message("Could not source calibration_fit.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "calibration_apply.R")), error = function(e) {
  message("Could not source calibration_apply.R: ", conditionMessage(e))
})

## Source simulation (without triggering data loads)
tryCatch(source(file.path(project_root, "NBAsimulation.R")), error = function(e) {
  message("Could not source NBAsimulation.R: ", conditionMessage(e))
})

## Source market module
tryCatch(source(file.path(project_root, "NBAmarket.R")), error = function(e) {
  message("Could not source NBAmarket.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "always_on_site.R")), error = function(e) {
  message("Could not source always_on_site.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "schema_validators.R")), error = function(e) {
  message("Could not source schema_validators.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "postgame_accuracy.R")), error = function(e) {
  message("Could not source postgame_accuracy.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "team_distribution_validation.R")), error = function(e) {
  message("Could not source team_distribution_validation.R: ", conditionMessage(e))
})

## Source statistics/report helpers
tryCatch(source(file.path(project_root, "R", "statistics_report.R")), error = function(e) {
  message("Could not source statistics_report.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "probability_contract.R")), error = function(e) {
  message("Could not source probability_contract.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "publish_policy.R")), error = function(e) {
  message("Could not source publish_policy.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "market_compatibility.R")), error = function(e) {
  message("Could not source market_compatibility.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "pregame_line_timing.R")), error = function(e) {
  message("Could not source pregame_line_timing.R: ", conditionMessage(e))
})

## Source playoffs helper (Sprint 13)
tryCatch(source(file.path(project_root, "R", "playoffs.R")), error = function(e) {
  message("Could not source playoffs.R: ", conditionMessage(e))
})

## Source prop odds API module
tryCatch(source(file.path(project_root, "R", "prop_odds_api.R")), error = function(e) {
  message("Could not source prop_odds_api.R: ", conditionMessage(e))
})

## Source ESPN scoreboard module
tryCatch(source(file.path(project_root, "R", "espn_scoreboard.R")), error = function(e) {
  message("Could not source espn_scoreboard.R: ", conditionMessage(e))
})

## Source provider adapter modules used by interface-level tests.
tryCatch(source(file.path(project_root, "R", "providers", "provider_interface.R")), error = function(e) {
  message("Could not source provider_interface.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "providers", "provider_nba_official.R")), error = function(e) {
  message("Could not source provider_nba_official.R: ", conditionMessage(e))
})

## Source modules previously only sourced per-test (Sprint 15 consolidation)
tryCatch(source(file.path(project_root, "R", "daily_eval_contract.R")), error = function(e) {
  message("Could not source daily_eval_contract.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "gating_calibration.R")), error = function(e) {
  message("Could not source gating_calibration.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "backtest_archive.R")), error = function(e) {
  message("Could not source backtest_archive.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "backtest_integrity.R")), error = function(e) {
  message("Could not source backtest_integrity.R: ", conditionMessage(e))
})
## Note: R/data_backfill.R is a CLI entry point that runs historical downloads
## on source (no reusable functions). Sourcing it in tests triggered ~10 minutes
## of hoopR downloading per test run and a transient bind_rows game_id type
## coercion error. No test uses any symbol from data_backfill.R — the
## `backfill_historical_prop_lines` tests reference a function defined in
## R/prop_odds_api.R, not data_backfill.R.

## Source shared evaluation utilities (Sprint 20 consolidation)
tryCatch(source(file.path(project_root, "R", "eval_utils.R")), error = function(e) {
  message("Could not source eval_utils.R: ", conditionMessage(e))
})

## Source model shootout wrappers (Sprint 24)
for (.mf in c("model_interface.R", "model_negbin_copula.R",
              "model_glm.R", "model_gbm.R", "model_xgboost.R",
              "model_hier_nb.R", "model_dyn_form.R",
              "model_team_decomp.R", "model_prod.R")) {
  tryCatch(
    source(file.path(project_root, "R", "models", .mf)),
    error = function(e) {
      message(sprintf("Could not source models/%s: %s", .mf, conditionMessage(e)))
    }
  )
}
rm(.mf)

