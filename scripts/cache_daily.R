#!/usr/bin/env Rscript
## =============================================================================
## NBA Daily Data Cache
## =============================================================================
## Lightweight script that caches prop lines, player logs, and injury data for
## a given date WITHOUT running the full simulation or generating any HTML.
##
## Purpose: Guarantees backtest data is available for every game day, even on
## days when run_day.R or the always-on site was not running. Run this daily
## via cron/Task Scheduler so no game-day prop snapshots are lost.
##
## Usage:
##   Rscript scripts/cache_daily.R                   # today
##   Rscript scripts/cache_daily.R --date=2026-04-01 # specific date
##   Rscript scripts/cache_daily.R --force-refresh   # bypass cache TTL
##
## Scheduling (set up once — then runs automatically):
##
##   Linux / macOS cron (4:15 AM CT = 9:15 AM UTC, daily):
##     15 9 * * * cd /path/to/nba && Rscript scripts/cache_daily.R >> run_logs/cache_daily.log 2>&1
##
##   Linux systemd timer — create /etc/systemd/system/nba-cache-daily.service:
##     [Unit]
##     Description=NBA Daily Prop Cache
##     [Service]
##     Type=oneshot
##     User=ubuntu
##     WorkingDirectory=/home/ubuntu/nba
##     ExecStart=/usr/bin/Rscript scripts/cache_daily.R
##
##   And /etc/systemd/system/nba-cache-daily.timer:
##     [Unit]
##     Description=Run NBA daily cache at 4:15am CT
##     [Timer]
##     OnCalendar=*-*-* 09:15:00 UTC
##     Persistent=true
##     [Install]
##     WantedBy=timers.target
##
##   Windows Task Scheduler (run as administrator once):
##     schtasks /create /tn "NBA_CacheDaily" /sc daily /st 04:15 /rl highest ^
##       /tr "cmd /c cd /d C:\path\to\nba && Rscript scripts/cache_daily.R >> run_logs\cache_daily.log 2>&1"
## =============================================================================

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}
has_flag <- function(flag) paste0("--", flag) %in% args

run_date      <- as.Date(parse_arg("date", format(Sys.Date(), "%Y-%m-%d")))
force_refresh <- has_flag("force-refresh")

if (is.na(run_date)) stop("Invalid date. Use --date=YYYY-MM-DD")

## Set working directory to project root
if (!file.exists("config.R")) {
  if (file.exists("../config.R")) setwd("..")
}
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

t_start <- proc.time()[["elapsed"]]
cat(sprintf("[cache_daily] %s  date=%s  force_refresh=%s\n",
            format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
            run_date, force_refresh))

## Source only what is needed for data loading (no simulation, no HTML)
source("config.R")
source("NBAsimulation.R")

## Ensure log directory exists
dir.create("run_logs", showWarnings = FALSE, recursive = TRUE)

## ── 1. Player game logs ────────────────────────────────────────────────────
season      <- nba_season_from_date(run_date)
season_start <- as.Date(sprintf("%d-10-01", season - 1L))

logs <- tryCatch(
  safe_load_player_logs(season_start, run_date - 1L, force_refresh = force_refresh),
  error = function(e) {
    cat(sprintf("  [FAIL] logs: %s\n", conditionMessage(e)))
    tibble::tibble()
  }
)
cat(sprintf("  logs:     %d rows  (season %d, %s to %s)\n",
            nrow(logs), season, season_start, run_date - 1L))

## ── 2. Injuries ─────────────────────────────────────────────────────────────
injuries <- tryCatch(
  safe_load_injuries(run_date, force_refresh = force_refresh),
  error = function(e) {
    cat(sprintf("  [FAIL] injuries: %s\n", conditionMessage(e)))
    tibble::tibble()
  }
)
cat(sprintf("  injuries: %d rows\n", nrow(injuries)))

## ── 3. Prop lines ───────────────────────────────────────────────────────────
lines <- tryCatch(
  safe_load_lines(run_date, force_refresh = force_refresh),
  error = function(e) {
    cat(sprintf("  [FAIL] lines: %s\n", conditionMessage(e)))
    tibble::tibble()
  }
)
cat(sprintf("  lines:    %d rows\n", nrow(lines)))

## ── Summary ──────────────────────────────────────────────────────────────────
elapsed <- round(proc.time()[["elapsed"]] - t_start, 1)
status  <- if (nrow(lines) > 0) "OK" else if (nrow(logs) > 0) "PARTIAL" else "EMPTY"
cat(sprintf("[cache_daily] Done. status=%s  elapsed=%.1fs\n", status, elapsed))
