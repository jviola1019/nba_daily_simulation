## Test full schedule+status attachment
suppressPackageStartupMessages({
  options(nba_sim.show_config = FALSE)
  source("config.R")
  source("R/nba_utils.R")
  source("R/prop_odds_api.R")
  source("NBAsimulation.R")
})

cat("=== Building schedule ===\n")
schedule <- tryCatch(
  safe_load_schedule(Sys.Date(), force_refresh = TRUE),
  error = function(e) { cat("Schedule error:", conditionMessage(e), "\n"); tibble() }
)
if (nrow(schedule) == 0) {
  cat("No schedule\n")
  q(save = "no")
}
cat("Schedule rows:", nrow(schedule), "\n")
for (i in seq_len(nrow(schedule))) {
  r <- schedule[i, ]
  cat(sprintf("  %s @ %s (game_id=%s)\n", r$away_team, r$home_team, r$game_id))
}

cat("\n=== Attaching status ===\n")
sch <- attach_schedule_status(schedule, date = Sys.Date())
for (i in seq_len(nrow(sch))) {
  r <- sch[i, ]
  cat(sprintf("  %s @ %s: status=%s live=%s finished=%s source=%s\n",
    r$away_team, r$home_team,
    r$game_status,
    if ("is_live" %in% names(r)) r$is_live else "?",
    if ("is_finished" %in% names(r)) r$is_finished else "?",
    if ("status_source" %in% names(r)) as.character(r$status_source) else "?"))
}

cat("\n=== Pregame filter ===\n")
active <- filter_active_schedule(sch, hide_finished = TRUE)
cat("After removing finished:", nrow(active), "games\n")

# Simulate the pregame live exclusion
if (nrow(active) > 0) {
  sv <- tolower(as.character(active$game_status))
  live_flag <- !is.na(active$is_live) & as.logical(active$is_live)
  ct <- if ("commence_time_utc" %in% names(active)) {
    .parse_utc_time_safe(active$commence_time_utc)
  } else rep(as.POSIXct(NA), nrow(active))
  now_utc <- as.POSIXct(format(Sys.time(), "%Y-%m-%d %H:%M:%OS", tz = "UTC"), tz = "UTC")
  started <- !is.na(ct) & (ct <= now_utc) & !live_flag
  exclude <- live_flag | started
  cat(sprintf("Live: %d, Started: %d, Exclude: %d\n", sum(live_flag), sum(started), sum(exclude)))
  pregame <- active[!exclude, , drop = FALSE]
  cat(sprintf("Remaining for pregame: %d games\n", nrow(pregame)))
  if (nrow(pregame) > 0) {
    for (i in seq_len(nrow(pregame))) {
      r <- pregame[i, ]
      cat(sprintf("  %s @ %s: status=%s\n", r$away_team, r$home_team, r$game_status))
    }
  }
}
