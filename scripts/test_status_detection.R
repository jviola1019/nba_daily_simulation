## Test game status detection pipeline
suppressPackageStartupMessages({
  options(nba_sim.show_config = FALSE)
  source("config.R")
  source("R/nba_utils.R")
  source("R/prop_odds_api.R")
})

## Also need NBAsimulation functions
tryCatch({
  source("NBAsimulation.R")
}, error = function(e) {
  cat("Warning: NBAsimulation.R partial load:", conditionMessage(e), "\n")
})

cat("=== Testing load_official_game_status ===\n")
statuses <- tryCatch(
  load_official_game_status(date = Sys.Date(), force_refresh = TRUE),
  error = function(e) { cat("Error:", conditionMessage(e), "\n"); tibble() }
)
cat("Rows returned:", nrow(statuses), "\n")
if (nrow(statuses) > 0) {
  cat("\nStatus summary:\n")
  for (i in seq_len(nrow(statuses))) {
    r <- statuses[i, ]
    cat(sprintf("  %s @ %s: status=%s live=%s final=%s source=%s\n",
      r$away_team_abbrev, r$home_team_abbrev,
      r$game_status, r$is_live, r$is_final, r$status_source))
  }
}
