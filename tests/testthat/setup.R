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

## Source config (suppress interactive output)
options(nba_sim.show_config = FALSE)
tryCatch(source(file.path(project_root, "config.R")), error = function(e) {
  message("Could not source config.R: ", conditionMessage(e))
})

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
  assign(".registry_players_path", file.path(project_root, "tests", "testthat", "data", "registry_players.csv"), envir = .GlobalEnv)
  assign(".registry_teams_path", file.path(project_root, "tests", "testthat", "data", "registry_teams.csv"), envir = .GlobalEnv)
  dir.create(dirname(get(".registry_players_path", envir = .GlobalEnv)), recursive = TRUE, showWarnings = FALSE)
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

## Source statistics/report helpers
tryCatch(source(file.path(project_root, "R", "statistics_report.R")), error = function(e) {
  message("Could not source statistics_report.R: ", conditionMessage(e))
})
tryCatch(source(file.path(project_root, "R", "publish_policy.R")), error = function(e) {
  message("Could not source publish_policy.R: ", conditionMessage(e))
})

## Source prop odds API module
tryCatch(source(file.path(project_root, "R", "prop_odds_api.R")), error = function(e) {
  message("Could not source prop_odds_api.R: ", conditionMessage(e))
})

## Source ESPN scoreboard module
tryCatch(source(file.path(project_root, "R", "espn_scoreboard.R")), error = function(e) {
  message("Could not source espn_scoreboard.R: ", conditionMessage(e))
})

## Source synthetic historical provider
tryCatch(source(file.path(project_root, "R", "providers", "provider_synthetic_history.R")), error = function(e) {
  message("Could not source provider_synthetic_history.R: ", conditionMessage(e))
})
