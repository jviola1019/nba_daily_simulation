## Verify team market minute normalization fix
## Source everything via run_day.R pattern
suppressPackageStartupMessages({
  options(nba_sim.show_config = FALSE)
  source("config.R")
  source("R/nba_utils.R")
  source("R/prop_odds_api.R")
  for (f in list.files("R", pattern = "\\.R$", full.names = TRUE)) {
    tryCatch(source(f), error = function(e) NULL)
  }
  source("NBAmetrics.R")
  source("NBAmarket.R")
  source("NBAsimulation.R")
})

## Run the pipeline
cat("=== Running pipeline ===\n")
out <- tryCatch(
  score_games_today(
    date = Sys.Date(),
    n_sim = 5000L,
    force_refresh = FALSE,
    live_mode = FALSE,
    hide_finished = TRUE
  ),
  error = function(e) { cat("Error:", conditionMessage(e), "\n"); NULL }
)

if (!is.null(out) && length(out$results) > 0) {
  for (gid in names(out$results)) {
    g <- out$results[[gid]]
    cat(sprintf("\n=== Game: %s (%s @ %s) ===\n", gid, g$away_team, g$home_team))

    ## Check game_players_post_alloc minutes
    gp <- g$game_players_post_alloc
    if (!is.null(gp) && nrow(gp) > 0 && "projected_minutes" %in% names(gp)) {
      for (tm in c(g$home_team, g$away_team)) {
        tp <- gp[gp$team == tm, ]
        cat(sprintf("  %s: %d players, total projected_minutes=%.1f (post-alloc)\n",
          tm, nrow(tp), sum(tp$projected_minutes, na.rm=TRUE)))
      }
    }

    ## Check team market probabilities
    tm <- g$team_market_probs
    if (!is.null(tm) && nrow(tm) > 0) {
      cat("\n  Team Market Probabilities:\n")
      for (i in seq_len(nrow(tm))) {
        r <- tm[i, ]
        cat(sprintf("    %s %s (line=%.1f): raw_model=%.4f model=%.4f blended=%.4f market=%.4f | h_scale=%.3f a_scale=%.3f norm=%s\n",
          r$market_type, r$side, r$line %||% NA_real_,
          r$raw_model_prob, r$model_prob, r$blended_prob, r$market_prob,
          r$home_team_points_scale, r$away_team_points_scale,
          r$team_minutes_norm_applied))
      }

      ## Check moneyline realism
      h2h <- tm[tm$market_type == "h2h", ]
      if (nrow(h2h) > 0) {
        cat(sprintf("\n  Moneyline check: home_win_raw=%.1f%% away_win_raw=%.1f%%\n",
          h2h$raw_model_prob[h2h$side == "home"] * 100,
          h2h$raw_model_prob[h2h$side == "away"] * 100))
      }
      totals <- tm[tm$market_type == "totals", ]
      if (nrow(totals) > 0) {
        cat(sprintf("  Totals check: line=%.1f over_raw=%.1f%% under_raw=%.1f%%\n",
          totals$line[1],
          totals$raw_model_prob[grepl("over", totals$side)] * 100,
          totals$raw_model_prob[grepl("under", totals$side)] * 100))
      }
    }
  }
} else {
  cat("No results or pipeline error\n")
}
