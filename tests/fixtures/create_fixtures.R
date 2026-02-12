## =============================================================================
## Create test fixtures for NBA simulation tests
## =============================================================================
## Run this script once to generate .rds fixture files used by the test suite.
## Usage: Rscript tests/fixtures/create_fixtures.R
## =============================================================================

set.seed(42)
fixture_dir <- "tests/fixtures"

cat("Creating test fixtures in:", fixture_dir, "\n")

## =============================================================================
## mock_player_logs.rds
## =============================================================================
n_games <- 50
players <- data.frame(
  player_id   = c("101", "102", "103", "104"),
  player_name = c("Alpha Star", "Beta Guard", "Gamma Forward", "Delta Center"),
  team        = c("BOS", "BOS", "LAL", "LAL"),
  stringsAsFactors = FALSE
)

mock_player_logs <- do.call(rbind, lapply(seq_len(nrow(players)), function(i) {
  p <- players[i, ]
  dates <- seq.Date(as.Date("2025-10-20"), by = "2 days", length.out = n_games)
  data.frame(
    game_id     = sprintf("g%03d", seq_len(n_games) + (i - 1) * 100),
    game_date   = dates,
    season      = 2026L,
    player_id   = rep(p$player_id, n_games),
    player_name = rep(p$player_name, n_games),
    team        = rep(p$team, n_games),
    opponent    = rep(ifelse(p$team == "BOS", "LAL", "BOS"), n_games),
    is_home     = rep(c(TRUE, FALSE), length.out = n_games),
    starter     = rep(TRUE, n_games),
    minutes     = round(rnorm(n_games, 32, 4), 1),
    points      = as.integer(rpois(n_games, 20 + i * 2)),
    rebounds    = as.integer(rpois(n_games, 6 + i)),
    assists     = as.integer(rpois(n_games, 4 + i)),
    steals      = as.integer(rpois(n_games, 1)),
    blocks      = as.integer(rpois(n_games, 0.5)),
    turnovers   = as.integer(rpois(n_games, 2)),
    fg_made     = as.integer(rpois(n_games, 8)),
    fg_attempted = as.integer(rpois(n_games, 18)),
    ft_made     = as.integer(rpois(n_games, 4)),
    fg3_made    = as.integer(rpois(n_games, 2)),
    stringsAsFactors = FALSE
  )
}))
mock_player_logs$minutes <- pmax(mock_player_logs$minutes, 8)
saveRDS(mock_player_logs, file.path(fixture_dir, "mock_player_logs.rds"))
cat("  Created mock_player_logs.rds:", nrow(mock_player_logs), "rows\n")

## =============================================================================
## mock_injuries.rds
## =============================================================================
mock_injuries <- data.frame(
  player_id    = c("101", "102", "103", "104", "105"),
  player_name  = c("Alpha Star", "Beta Guard", "Gamma Forward", "Delta Center", "Epsilon Bench"),
  team         = c("BOS", "BOS", "LAL", "LAL", "MIA"),
  position     = c("SG", "PG", "SF", "C", "PF"),
  injury_status = c("Active", "Questionable", "Probable", "Out", "Active"),
  availability  = c(1.00, 0.65, 0.90, 0.00, 1.00),
  stringsAsFactors = FALSE
)
saveRDS(mock_injuries, file.path(fixture_dir, "mock_injuries.rds"))
cat("  Created mock_injuries.rds:", nrow(mock_injuries), "rows\n")

## =============================================================================
## mock_prop_lines.rds
## =============================================================================
mock_prop_lines <- data.frame(
  player_id   = rep(c("101", "102", "103"), each = 4),
  player_name = rep(c("Alpha Star", "Beta Guard", "Gamma Forward"), each = 4),
  team        = rep(c("BOS", "BOS", "LAL"), each = 4),
  stat        = rep(c("points", "rebounds", "assists", "pra"), 3),
  line        = c(22.5, 7.5, 5.5, 35.5,   # Player 101
                  24.5, 8.5, 6.5, 39.5,   # Player 102
                  26.5, 9.5, 7.5, 43.5),  # Player 103
  over_odds   = rep(c(-110, -115, -105, -110), 3),
  under_odds  = rep(c(-110, -105, -115, -110), 3),
  sportsbook  = rep("DraftKings", 12),
  stringsAsFactors = FALSE
)
saveRDS(mock_prop_lines, file.path(fixture_dir, "mock_prop_lines.rds"))
cat("  Created mock_prop_lines.rds:", nrow(mock_prop_lines), "rows\n")

## =============================================================================
## mock_schedule.rds
## =============================================================================
mock_schedule <- data.frame(
  game_id   = c("game001", "game002", "game003"),
  game_date = rep(as.Date("2026-02-11"), 3),
  home_team = c("BOS", "LAL", "MIA"),
  away_team = c("NYK", "GSW", "CHI"),
  stringsAsFactors = FALSE
)
saveRDS(mock_schedule, file.path(fixture_dir, "mock_schedule.rds"))
cat("  Created mock_schedule.rds:", nrow(mock_schedule), "rows\n")

cat("Done! All fixtures created.\n")
