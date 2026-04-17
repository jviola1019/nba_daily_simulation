#!/usr/bin/env Rscript
## =============================================================================
## Scope 4a: Team & Player Realism Validation Harness
## =============================================================================
## Reads the latest snapshot and cross-checks model outputs against basketball
## reality.  Exits nonzero on any hard-fail (red grade).
##
## Usage:
##   Rscript scripts/validate_team_player_realism.R
##   Rscript scripts/validate_team_player_realism.R --date=2026-04-18
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(jsonlite)
})

args <- commandArgs(trailingOnly = TRUE)
target_date <- NULL
for (a in args) {
  if (grepl("^--date=", a)) target_date <- sub("^--date=", "", a)
}

source("config.R")
tryCatch(source("R/nba_utils.R"), error = function(e) NULL)
tryCatch(source("R/playoffs.R"), error = function(e) NULL)

## ---- Load snapshot ----------------------------------------------------------
snap_path <- file.path("output", "latest_snapshot.rds")
if (!file.exists(snap_path)) {
  cat("FAIL: No snapshot found at", snap_path, "\n")
  quit(status = 1)
}
snap <- readRDS(snap_path)
snap_date <- tryCatch(as.Date(snap$meta$active_slate_date %||% snap$meta$run_date), error = function(e) NA)
if (is.null(snap_date) || length(snap_date) == 0 || is.na(snap_date)) snap_date <- Sys.Date()
if (!is.null(target_date)) snap_date <- as.Date(target_date)

results <- list()
grade <- function(name, pass, detail = "") {
  color <- if (isTRUE(pass)) "GREEN" else "RED"
  results[[length(results) + 1L]] <<- list(name = name, grade = color, detail = detail)
  cat(sprintf("[%s] %s %s\n", color, name, if (nzchar(detail)) paste0("— ", detail) else ""))
}

## ---- 1. Team totals sanity --------------------------------------------------
team_mkts <- snap$teams$rows
if (!is.null(team_mkts) && is.data.frame(team_mkts) && nrow(team_mkts) > 0) {
  totals <- team_mkts %>%
    filter(tolower(market_type) == "totals")
  totals$check_total <- suppressWarnings(as.numeric(totals$line))
  bad_totals <- totals %>%
    filter(is.finite(check_total) & (check_total < 190 | check_total > 260))
  grade("Team totals [190-260]",
        nrow(bad_totals) == 0,
        sprintf("%d/%d lines checked, %d violations", nrow(totals), nrow(team_mkts), nrow(bad_totals)))
} else {
  grade("Team totals [190-260]", TRUE, "no team markets in snapshot")
}

## ---- 2. NaN / out-of-bounds scan -------------------------------------------
props <- snap$props$rows
cat(sprintf("Snapshot date: %s | Props: %d rows | Teams: %d rows\n",
    snap_date, if (!is.null(props)) nrow(props) else 0L,
    if (!is.null(team_mkts)) nrow(team_mkts) else 0L))
if (!is.null(props) && is.data.frame(props) && nrow(props) > 0) {
  prob_col <- if ("model_prob" %in% names(props)) "model_prob"
              else if ("prob_over_recal" %in% names(props)) "prob_over_recal"
              else if ("prob_over" %in% names(props)) "prob_over"
              else NULL
  if (!is.null(prob_col)) {
    p <- suppressWarnings(as.numeric(props[[prob_col]]))
    oob <- sum(!is.finite(p) | p < 0 | p > 1, na.rm = FALSE)
    grade("prob_over in [0,1]",
          oob == 0,
          sprintf("%d out-of-bounds / NaN in %d props", oob, length(p)))
  } else {
    grade("prob_over in [0,1]", TRUE, "no prob column found")
  }

  ## Positive odds must have '+'
  if ("over_odds" %in% names(props)) {
    odds_str <- as.character(props$over_odds)
    odds_num <- suppressWarnings(as.numeric(odds_str))
    positive_no_plus <- is.finite(odds_num) & odds_num > 0 & !grepl("^\\+", odds_str)
    n_bad_odds <- sum(positive_no_plus, na.rm = TRUE)
    grade("Positive odds have + sign",
          n_bad_odds == 0,
          sprintf("%d violations in %d rows", n_bad_odds, length(odds_str)))
  }

  ## EV finite
  if ("ev_over" %in% names(props)) {
    ev <- suppressWarnings(as.numeric(props$ev_over))
    n_inf <- sum(!is.finite(ev), na.rm = FALSE)
    grade("EV finite (no Inf/NaN)",
          n_inf == 0,
          sprintf("%d infinite EV in %d props", n_inf, length(ev)))
  }
} else {
  grade("prob_over in [0,1]", TRUE, "no props in snapshot")
}

## ---- 3. Minutes conservation ------------------------------------------------
if (!is.null(props) && is.data.frame(props) && nrow(props) > 0 &&
    "projected_minutes" %in% names(props) && "team" %in% names(props)) {
  team_mins <- props %>%
    mutate(projected_minutes = suppressWarnings(as.numeric(projected_minutes))) %>%
    filter(is.finite(projected_minutes), projected_minutes > 0) %>%
    distinct(player_id, team, .keep_all = TRUE) %>%
    group_by(team) %>%
    summarise(total_min = sum(projected_minutes, na.rm = TRUE), n_players = n(), .groups = "drop")

  is_playoff <- tryCatch(
    is_playoff_rotation_tight(snap_date),
    error = function(e) FALSE
  )

  if (is_playoff && nrow(team_mins) > 0) {
    bad_mins <- team_mins %>% filter(abs(total_min - 240) > 5)
    grade("Minutes conservation (240 +/- 5)",
          nrow(bad_mins) == 0,
          sprintf("%d teams, %d violations: %s",
                  nrow(team_mins), nrow(bad_mins),
                  paste(sprintf("%s=%.0f", bad_mins$team, bad_mins$total_min), collapse = ", ")))
  } else {
    grade("Minutes conservation", TRUE, "regular season or no team data")
  }
}

## ---- 4. Rotation sanity (playoff dates) ------------------------------------
if (!is.null(props) && is.data.frame(props) && nrow(props) > 0 &&
    "team" %in% names(props)) {
  is_playoff <- tryCatch(
    is_playoff_rotation_tight(snap_date),
    error = function(e) FALSE
  )
  if (is_playoff && "projected_minutes" %in% names(props)) {
    pm_vec <- suppressWarnings(as.numeric(props$projected_minutes))
    active_per_team <- props %>%
      mutate(.pm = pm_vec) %>%
      filter(is.finite(.pm), .pm > 0) %>%
      distinct(player_id, team) %>%
      count(team, name = "n_active")
    bad_rotation <- active_per_team %>% filter(n_active <= 6 | n_active >= 11)
    grade("Rotation sanity (7-10 active on playoff dates)",
          nrow(bad_rotation) == 0,
          sprintf("%d teams checked, %d violations", nrow(active_per_team), nrow(bad_rotation)))
  } else {
    grade("Rotation sanity", TRUE,
          if (!is_playoff) "not a playoff/play-in date" else "no projected_minutes column")
  }
}

## ---- 5. Market coverage ratio -----------------------------------------------
if (!is.null(props) && is.data.frame(props) && nrow(props) > 0 &&
    any(c("market_prob", "market_prob_over") %in% names(props))) {
  mp_col <- if ("market_prob" %in% names(props)) "market_prob" else "market_prob_over"
  mpo <- suppressWarnings(as.numeric(props[[mp_col]]))
  in_range <- sum(mpo >= 0.35 & mpo <= 0.65, na.rm = TRUE)
  total <- sum(is.finite(mpo))
  ratio <- if (total > 0) in_range / total else 1
  grade("Market coverage ratio >= 0.60",
        ratio >= 0.60,
        sprintf("%.1f%% of %d props have market_prob_over in [0.35, 0.65]",
                ratio * 100, total))
}

## ---- Write report -----------------------------------------------------------
dir.create("run_logs", showWarnings = FALSE, recursive = TRUE)
report_file <- file.path("run_logs", sprintf("realism_%s.md",
  if (!is.na(snap_date)) format(snap_date, "%Y%m%d") else format(Sys.Date(), "%Y%m%d")))
lines <- c(
  sprintf("# Realism Validation — %s", snap_date),
  "",
  sprintf("**Snapshot:** `%s`", snap_path),
  sprintf("**Generated:** %s", snap$meta$generated_utc %||% "unknown"),
  "",
  "| Check | Grade | Detail |",
  "|-------|-------|--------|"
)
for (r in results) {
  lines <- c(lines, sprintf("| %s | %s | %s |", r$name, r$grade, r$detail))
}
writeLines(lines, report_file)
cat(sprintf("\nReport written to %s\n", report_file))

## Exit nonzero on any RED
any_red <- any(vapply(results, function(r) r$grade == "RED", logical(1)))
if (any_red) {
  cat("\nFAIL: one or more realism checks failed.\n")
  quit(status = 1)
} else {
  cat("\nPASS: all realism checks green.\n")
  quit(status = 0)
}
