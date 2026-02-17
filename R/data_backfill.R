#!/usr/bin/env Rscript
## =============================================================================
## Historical Data Backfill
## =============================================================================
## Downloads/stores historical player game logs and schedules using the
## provider interface with date-keyed cache outputs.
##
## Usage:
##   Rscript R/data_backfill.R --start=2025-10-01 --end=2026-02-11
##   Rscript R/data_backfill.R --provider=hoopr
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(lubridate)
  library(tibble)
})

args <- commandArgs(trailingOnly = TRUE)

.arg_value <- function(name, default = NULL) {
  hit <- grep(paste0("^--", name, "="), args, value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^--", name, "="), "", hit[1])
}

start_date <- as.Date(.arg_value("start", format(Sys.Date() - 120, "%Y-%m-%d")))
end_date <- as.Date(.arg_value("end", format(Sys.Date() - 1, "%Y-%m-%d")))
provider_override <- .arg_value("provider", "")

if (is.na(start_date) || is.na(end_date) || end_date < start_date) {
  stop("Invalid date range. Use --start=YYYY-MM-DD --end=YYYY-MM-DD")
}

if (file.exists("config.R")) source("config.R")
source(file.path("R", "providers", "provider_interface.R"))
source(file.path("R", "providers", "provider_hoopr.R"))
if (file.exists(file.path("R", "providers", "provider_nba_official.R"))) {
  source(file.path("R", "providers", "provider_nba_official.R"))
}
source(file.path("R", "providers", "provider_balldontlie.R"))

preferred <- c("hoopr", "nba_official", "balldontlie", "cache")
if (nzchar(provider_override)) preferred <- c(tolower(provider_override), preferred)
preferred <- unique(preferred)

cat("\n============================================================\n")
cat(" NBA Historical Backfill\n")
cat("============================================================\n")
cat(sprintf("Range:     %s to %s\n", start_date, end_date))
cat(sprintf("Preferred: %s\n", paste(preferred, collapse = " -> ")))
cat("============================================================\n\n")

res <- provider_fetch_player_logs(start_date, end_date, preferred = preferred)
logs <- res$data
provider_used <- res$provider

if (is.null(logs) || nrow(logs) == 0) {
  stop(
    "Backfill failed: no historical logs returned. ",
    "Run R/install_deps.R, verify internet/API access, or provide cached data."
  )
}

cat(sprintf("Provider used: %s\n", provider_used))
cat(sprintf("Rows fetched:  %d\n", nrow(logs)))
cat(sprintf("Players:       %d\n", length(unique(logs$player_id))))
cat(sprintf("Games:         %d\n", length(unique(logs$game_id))))

cache_dir <- file.path("data", "cache")
bf_dir <- file.path(cache_dir, "backfill")
dir.create(bf_dir, showWarnings = FALSE, recursive = TRUE)

## Save range file
range_file <- file.path(
  bf_dir,
  sprintf(
    "player_logs_%s_%s_%s.rds",
    format(start_date, "%Y-%m-%d"),
    format(end_date, "%Y-%m-%d"),
    provider_used
  )
)
saveRDS(logs, range_file)
cat(sprintf("Saved range cache: %s\n", range_file))

## Save date-keyed files
by_date <- split(logs, logs$game_date)
for (d in names(by_date)) {
  out <- by_date[[d]]
  out_file <- file.path(bf_dir, sprintf("player_logs_%s.rds", d))
  saveRDS(out, out_file)
}
cat(sprintf("Saved date-keyed files: %d\n", length(by_date)))

## Update season cache files used by the runtime loader.
if (!all(is.na(logs$season))) {
  seasons <- sort(unique(na.omit(as.integer(logs$season))))
  for (s in seasons) {
    season_rows <- logs %>% filter(as.integer(season) == s)
    if (nrow(season_rows) == 0) next
    season_file <- file.path(cache_dir, sprintf("player_box_%d.rds", s))
    existing_rows <- if (file.exists(season_file)) {
      tryCatch(readRDS(season_file), error = function(e) NULL)
    } else {
      NULL
    }
    merged_rows <- bind_rows(existing_rows, season_rows) %>%
      mutate(game_date = as.Date(game_date)) %>%
      distinct(game_id, player_id, .keep_all = TRUE) %>%
      arrange(game_date, game_id, player_id)
    saveRDS(merged_rows, season_file)
  }
  cat(sprintf("Updated season cache files: %s\n", paste(seasons, collapse = ", ")))
}

## Schedule backfill by date (best effort)
dates <- seq.Date(start_date, end_date, by = "day")
sched_rows <- list()
saved_date_schedules <- 0L
for (d in dates) {
  sres <- tryCatch(
    provider_fetch_schedule(d, preferred = preferred),
    error = function(e) list(provider = NA_character_, data = tibble())
  )
  if (!is.null(sres$data) && nrow(sres$data) > 0) {
    date_sched <- sres$data %>% mutate(game_date = as.Date(game_date))
    sched_rows[[length(sched_rows) + 1]] <- date_sched
    date_file <- file.path(bf_dir, sprintf("schedule_%s.rds", format(as.Date(d), "%Y-%m-%d")))
    saveRDS(date_sched, date_file)
    saved_date_schedules <- saved_date_schedules + 1L
  }
}

if (saved_date_schedules > 0) {
  cat(sprintf("Saved date-keyed schedules: %d\n", saved_date_schedules))
}

if (length(sched_rows) > 0) {
  sched <- bind_rows(sched_rows) %>%
    mutate(game_date = as.Date(game_date)) %>%
    filter(!is.na(game_date)) %>%
    distinct(game_id, .keep_all = TRUE)
  sched_file <- file.path(bf_dir, sprintf("schedule_%s_%s.rds", start_date, end_date))
  saveRDS(sched, sched_file)
  cat(sprintf("Saved schedule cache: %s (%d games)\n", sched_file, nrow(sched)))

  season_from_date <- function(x) {
    x <- as.Date(x)
    ifelse(month(x) >= 10, year(x) + 1L, year(x))
  }
  sched <- sched %>% mutate(.season = season_from_date(game_date))
  season_ids <- sort(unique(na.omit(as.integer(sched$.season))))
  for (s in season_ids) {
    season_rows <- sched %>% filter(.season == s) %>% dplyr::select(-.season)
    if (nrow(season_rows) == 0) next
    season_file <- file.path(cache_dir, sprintf("schedule_%d.rds", s))
    existing_sched <- if (file.exists(season_file)) {
      tryCatch(readRDS(season_file), error = function(e) NULL)
    } else {
      NULL
    }
    merged_sched <- bind_rows(existing_sched, season_rows) %>%
      mutate(game_date = as.Date(game_date)) %>%
      filter(!is.na(game_date)) %>%
      distinct(game_id, .keep_all = TRUE) %>%
      arrange(game_date, game_id)
    saveRDS(merged_sched, season_file)
  }
  if (length(season_ids) > 0) {
    cat(sprintf("Updated season schedule cache files: %s\n", paste(season_ids, collapse = ", ")))
  }
}

cat("\nBackfill complete.\n")
