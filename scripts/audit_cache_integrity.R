#!/usr/bin/env Rscript
## =============================================================================
## NBA Cache Integrity Audit
## =============================================================================
## Walks every date in the backtest window and verifies that all required
## cache artefacts exist and are non-empty for each game day. ESPN scoreboard
## is the source of truth for "was this a game day" so the audit cannot be
## fooled by a missing snapshot. Emits a CSV report + a hard-fail if any
## game day on the schedule is missing data that cannot be backfilled.
##
## Usage:
##   Rscript scripts/audit_cache_integrity.R
##   Rscript scripts/audit_cache_integrity.R --start=2026-01-04 --end=2026-04-12
##   Rscript scripts/audit_cache_integrity.R --no-espn   # offline — infer game
##                                                       #   days from snapshots
##
## Output:
##   audit/cache_integrity_<today>.csv   (one row per date)
##   audit/cache_integrity_<today>.md    (summary)
##
## Exit codes:
##   0 — all green OR only non-game days missing
##   1 — at least one game day is missing artefacts
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(readr)
}))

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}
has_flag <- function(flag) paste0("--", flag) %in% args

## Locate project root
if (!file.exists("config.R")) {
  if (file.exists("../config.R")) setwd("..")
}
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

## Source minimal helpers — we only need espn_list_scores + nba_team_to_abbrev
suppressWarnings(source("config.R"))
suppressWarnings(source("R/prop_odds_api.R"))

cache_dir     <- "data/cache"
props_dir     <- "data/props"
snapshots_dir <- "data/snapshots"
audit_dir     <- "audit"
dir.create(audit_dir, showWarnings = FALSE, recursive = TRUE)

## Determine window. Default = earliest injury cache date .. yesterday.
existing_inj <- list.files(cache_dir, pattern = "^injuries_\\d{4}-\\d{2}-\\d{2}\\.rds$")
inj_dates    <- as.Date(sub("^injuries_|\\.rds$", "", existing_inj))
default_start <- if (length(inj_dates) > 0) min(inj_dates, na.rm = TRUE) else as.Date("2026-01-04")
default_end   <- Sys.Date() - 1L

start_date <- as.Date(parse_arg("start", format(default_start, "%Y-%m-%d")))
end_date   <- as.Date(parse_arg("end",   format(default_end,   "%Y-%m-%d")))
use_espn   <- !has_flag("no-espn")

if (is.na(start_date) || is.na(end_date)) stop("Invalid --start/--end (YYYY-MM-DD)")
if (end_date < start_date) stop("--end before --start")

cat(sprintf("[audit_cache_integrity] window = %s .. %s  (%d days)  espn=%s\n",
            start_date, end_date, as.integer(end_date - start_date) + 1L, use_espn))

## Per-date helpers ------------------------------------------------------------

.has_rds <- function(path) {
  if (!file.exists(path)) return(FALSE)
  info <- file.info(path)
  isTRUE(info$size > 0)
}

.nrow_rds <- function(path) {
  if (!.has_rds(path)) return(NA_integer_)
  obj <- tryCatch(readRDS(path), error = function(e) NULL)
  if (is.null(obj)) return(NA_integer_)
  if (is.data.frame(obj)) return(nrow(obj))
  if (is.list(obj)) {
    ## Snapshots may be lists; try common slots.
    for (k in c("props", "rows", "team_markets")) {
      v <- obj[[k]]
      if (is.data.frame(v)) return(nrow(v))
      if (is.list(v) && is.data.frame(v$rows)) return(nrow(v$rows))
    }
    return(length(obj))
  }
  NA_integer_
}

.nrow_csv <- function(path) {
  if (!file.exists(path)) return(NA_integer_)
  info <- file.info(path)
  if (!isTRUE(info$size > 0)) return(NA_integer_)
  df <- tryCatch(readr::read_csv(path, show_col_types = FALSE, progress = FALSE,
                                 n_max = Inf),
                 error = function(e) NULL)
  if (is.null(df)) return(NA_integer_)
  nrow(df)
}

.game_count_espn <- function(date) {
  if (!use_espn) return(NA_integer_)
  out <- tryCatch(espn_list_scores(date), error = function(e) NULL)
  if (is.null(out) || !is.data.frame(out)) return(NA_integer_)
  nrow(out)
}

## Walk the window -------------------------------------------------------------

all_dates <- seq.Date(start_date, end_date, by = "day")
rows <- vector("list", length(all_dates))

for (i in seq_along(all_dates)) {
  d <- all_dates[[i]]
  ds <- format(d, "%Y-%m-%d")

  inj_path   <- file.path(cache_dir, sprintf("injuries_%s.rds", ds))
  prop_rds   <- file.path(cache_dir, sprintf("prop_lines_%s.rds", ds))
  prop_csv   <- file.path(props_dir, sprintf("prop_lines_%s.csv", ds))
  snap_path  <- file.path(snapshots_dir, sprintf("simulation_results_%s.rds", ds))

  inj_n  <- .nrow_rds(inj_path)
  pr_n   <- .nrow_rds(prop_rds)
  pc_n   <- .nrow_csv(prop_csv)
  sn_n   <- .nrow_rds(snap_path)

  games_espn <- .game_count_espn(d)

  ## Fall back to snapshot existence if ESPN offline / rate-limited
  is_game_day <- if (is.na(games_espn)) {
    .has_rds(snap_path) || (!is.na(pc_n) && pc_n > 0) || (!is.na(pr_n) && pr_n > 0)
  } else {
    games_espn > 0
  }

  ok_injuries <- !is.na(inj_n) && inj_n >= 0    ## zero-row OK (no flagged injuries)
  ok_props    <- (!is.na(pr_n) && pr_n > 0) || (!is.na(pc_n) && pc_n > 0)
  ok_snapshot <- !is.na(sn_n) && sn_n > 0

  rows[[i]] <- tibble(
    date           = ds,
    is_game_day    = is_game_day,
    games_espn     = games_espn,
    injuries_rows  = inj_n,
    prop_rds_rows  = pr_n,
    prop_csv_rows  = pc_n,
    snapshot_rows  = sn_n,
    ok_injuries    = ok_injuries,
    ok_props       = ok_props,
    ok_snapshot    = ok_snapshot,
    needs_backfill = is_game_day && (!ok_injuries || !ok_props || !ok_snapshot)
  )

  status <- if (!is_game_day) "rest"
            else if (rows[[i]]$needs_backfill) "BACKFILL"
            else "ok"
  cat(sprintf("  %s  games=%s  inj=%s  props_rds=%s  props_csv=%s  snap=%s  [%s]\n",
              ds,
              ifelse(is.na(games_espn), "?", as.character(games_espn)),
              ifelse(is.na(inj_n), "-", as.character(inj_n)),
              ifelse(is.na(pr_n), "-", as.character(pr_n)),
              ifelse(is.na(pc_n), "-", as.character(pc_n)),
              ifelse(is.na(sn_n), "-", as.character(sn_n)),
              status))
}

report <- bind_rows(rows)

today_tag    <- format(Sys.Date(), "%Y-%m-%d")
csv_out      <- file.path(audit_dir, sprintf("cache_integrity_%s.csv", today_tag))
md_out       <- file.path(audit_dir, sprintf("cache_integrity_%s.md",  today_tag))

## Write CSV after recoverable_gap computed (below).

## Summary
total_days   <- nrow(report)
game_days    <- sum(report$is_game_day, na.rm = TRUE)
backfill_n   <- sum(report$needs_backfill, na.rm = TRUE)
miss_inj     <- sum(report$is_game_day & !report$ok_injuries, na.rm = TRUE)
miss_props   <- sum(report$is_game_day & !report$ok_props, na.rm = TRUE)
miss_snap    <- sum(report$is_game_day & !report$ok_snapshot, na.rm = TRUE)

## Documented unrecoverable gaps (warn, do not fail).
## Format: date,artifact,reason — artifact ∈ {injuries, props, snapshot}.
## Sprint 13b accepts these because Sleeper is point-in-time only and
## BettingPros historical has known date gaps that cannot be synthesized.
unrec_path <- file.path("run_logs", "sprint13_audits",
                        "unrecoverable_backfill.csv")
unrec <- tryCatch(
  if (file.exists(unrec_path)) {
    readr::read_csv(unrec_path, show_col_types = FALSE)
  } else tibble::tibble(date = as.Date(character()),
                       artifact = character(),
                       reason = character()),
  error = function(e) tibble::tibble(date = as.Date(character()),
                                     artifact = character(),
                                     reason = character())
)
if (nrow(unrec) > 0L) {
  unrec$date <- as.Date(unrec$date)
  is_documented <- function(d, art) {
    any(unrec$date == d & unrec$artifact == art)
  }
  report$recoverable_gap <- vapply(seq_len(nrow(report)), function(i) {
    if (!isTRUE(report$is_game_day[i]) || !isTRUE(report$needs_backfill[i])) {
      return(FALSE)
    }
    d <- as.Date(report$date[i])
    gaps <- c(
      if (!isTRUE(report$ok_injuries[i]) && !is_documented(d, "injuries")) "inj",
      if (!isTRUE(report$ok_props[i])    && !is_documented(d, "props"))    "props",
      if (!isTRUE(report$ok_snapshot[i]) && !is_documented(d, "snapshot")) "snap"
    )
    length(gaps) > 0L
  }, logical(1L))
} else {
  report$recoverable_gap <- report$needs_backfill
}
recoverable_n <- sum(report$recoverable_gap, na.rm = TRUE)
unrecoverable_n <- backfill_n - recoverable_n

readr::write_csv(report, csv_out)

md_lines <- c(
  sprintf("# Cache Integrity Audit — %s", today_tag),
  "",
  sprintf("**Window:** %s .. %s (%d days)", start_date, end_date, total_days),
  sprintf("**Game days:** %d", game_days),
  sprintf("**Days needing backfill:** %d", backfill_n),
  "",
  "| Metric | Game days missing |",
  "|---|---|",
  sprintf("| Injuries | %d |", miss_inj),
  sprintf("| Prop lines | %d |", miss_props),
  sprintf("| Snapshot  | %d |", miss_snap),
  "",
  "## Backfill list",
  ""
)
if (backfill_n > 0) {
  bf <- report %>% filter(needs_backfill)
  md_lines <- c(md_lines,
                sprintf("- %s", bf$date))
} else {
  md_lines <- c(md_lines, "_None — all game days have full cache coverage._")
}
writeLines(md_lines, md_out)

cat("\n[audit_cache_integrity] report written:\n")
cat("  ", csv_out, "\n")
cat("  ", md_out,  "\n")
cat(sprintf("\nSUMMARY: %d/%d game days need backfill (inj=%d props=%d snap=%d)\n",
            backfill_n, game_days, miss_inj, miss_props, miss_snap))
cat(sprintf("         recoverable=%d unrecoverable=%d (see %s)\n",
            recoverable_n, unrecoverable_n, unrec_path))

if (recoverable_n > 0) quit(status = 1)
quit(status = 0)
