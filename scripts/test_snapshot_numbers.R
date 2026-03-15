## Inspect latest snapshot for realistic numbers
snap <- readRDS("output/latest_snapshot.rds")
cat("=== Snapshot Structure ===\n")
cat("Names:", paste(names(snap), collapse=", "), "\n")

## Team markets
tm <- snap[["team_markets"]]
if (is.list(tm) && !is.data.frame(tm)) tm <- tm[["rows"]]
if (!is.null(tm) && is.data.frame(tm) && nrow(tm) > 0) {
  cat("\n=== Team Markets:", nrow(tm), "rows ===\n")
  cat("Columns:", paste(names(tm), collapse=", "), "\n\n")
  cols <- intersect(c("market_type", "side", "line", "model_prob", "market_prob", "ev_pct", "american_odds"), names(tm))
  print(tm[, cols])
} else {
  cat("\nNo team markets found\n")
}

## Player props
pp <- snap[["props"]]
if (is.list(pp) && !is.data.frame(pp)) pp <- pp[["rows"]]
if (!is.null(pp) && is.data.frame(pp) && nrow(pp) > 0) {
  cat("\n=== Player Props:", nrow(pp), "rows ===\n")
  cat("Stat types:", paste(unique(pp[["stat_type"]]), collapse=", "), "\n")

  for (st in unique(pp[["stat_type"]])) {
    sub <- pp[pp[["stat_type"]] == st, ]
    cat(sprintf("\n--- %s (%d props) ---\n", toupper(st), nrow(sub)))
    cols <- intersect(c("player_name", "team", "line", "model_prob_over", "market_prob_over",
                        "ev_pct_over", "ev_pct_under", "american_odds_over", "american_odds_under",
                        "sim_mean", "sim_median"), names(sub))
    print(head(sub[, cols], 8))
  }
} else {
  cat("\nNo player props found\n")
}

## Summary stats
if (!is.null(pp) && nrow(pp) > 0) {
  cat("\n=== Quick Diagnostics ===\n")
  if ("model_prob_over" %in% names(pp)) {
    cat(sprintf("Model prob range: [%.3f, %.3f] mean=%.3f\n",
      min(pp$model_prob_over, na.rm=TRUE), max(pp$model_prob_over, na.rm=TRUE),
      mean(pp$model_prob_over, na.rm=TRUE)))
  }
  if ("ev_pct_over" %in% names(pp)) {
    ev_pos <- sum(pp$ev_pct_over > 0, na.rm=TRUE)
    ev_neg <- sum(pp$ev_pct_over <= 0, na.rm=TRUE)
    cat(sprintf("+EV overs: %d, -EV overs: %d (ratio=%.2f)\n", ev_pos, ev_neg,
      if (ev_neg > 0) ev_pos/ev_neg else Inf))
  }
  if ("ev_pct_under" %in% names(pp)) {
    ev_pos_u <- sum(pp$ev_pct_under > 0, na.rm=TRUE)
    ev_neg_u <- sum(pp$ev_pct_under <= 0, na.rm=TRUE)
    cat(sprintf("+EV unders: %d, -EV unders: %d (ratio=%.2f)\n", ev_pos_u, ev_neg_u,
      if (ev_neg_u > 0) ev_pos_u/ev_neg_u else Inf))
  }
  if ("sim_mean" %in% names(pp)) {
    pts <- pp[pp$stat_type == "points", ]
    if (nrow(pts) > 0) {
      teams <- unique(pts$team)
      for (t in teams) {
        tp <- pts[pts$team == t, ]
        cat(sprintf("Team %s total sim_mean points: %.1f (n=%d players)\n",
          t, sum(tp$sim_mean, na.rm=TRUE), nrow(tp)))
      }
    }
  }
}
