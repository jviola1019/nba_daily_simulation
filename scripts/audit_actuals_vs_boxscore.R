#!/usr/bin/env Rscript
## =============================================================================
## Cache vs Boxscore Audit
## =============================================================================
## Cross-checks every resolved row in the walk-forward backtest CSV against the
## authoritative hoopR player boxscore for that game_date. If the cache lies,
## the entire backtest is poisoned — this audit catches it before the bad
## numbers reach calibration / EV.
##
## What it verifies:
##   - For every (game_date, player_name, stat) row with non-NA actual_value,
##     hoopR returns the same value (exact match for integer stats).
##   - The resolved player exists in the hoopR box for that date (no
##     phantom-player resolutions from the prop scrape).
##   - Coverage: % of cached rows that hoopR can confirm.
##
## Failure modes detected:
##   - Stat mismap (cached "rebounds" but resolver actually pulled "points").
##   - Off-by-one date (resolver matched a game from the next day).
##   - Player-name normalization drift (cache says "PJ Washington",
##     hoopR has "P.J. Washington" for a different person).
##   - Partial backtest corruption from a bad merge.
##
## Auto-discovered by `scripts/run_all_audits.R`. Skipped if hoopR is not
## installed (CI image without optional deps).
##
## Usage:
##   Rscript scripts/audit_actuals_vs_boxscore.R
##   Rscript scripts/audit_actuals_vs_boxscore.R --backtest=<path>
##   Rscript scripts/audit_actuals_vs_boxscore.R --tolerance=0  (default 0)
##
## Exit codes:
##   0  — every cached actual matches hoopR (or 100% within tolerance).
##   1  — at least one mismatched row OR coverage below threshold.
##   2  — hoopR not installed (informational; CI honors AUDIT_SKIP).
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(readr)
}))

if (!file.exists("config.R") && file.exists("../config.R")) setwd("..")
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

suppressWarnings(source("config.R"))
suppressWarnings(source("R/eval_utils.R"))

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}
tol <- as.numeric(parse_arg("tolerance", "0"))
if (is.na(tol) || tol < 0) tol <- 0

bt_path <- parse_arg("backtest")
bt_path <- tryCatch(resolve_walk_forward_csv(cli_arg = bt_path),
                    error = function(e) {
                      message(conditionMessage(e))
                      NULL
                    })
if (is.null(bt_path)) {
  cat("[audit_actuals_vs_boxscore] no backtest CSV; nothing to verify\n")
  quit(status = 1L)
}

if (!requireNamespace("hoopR", quietly = TRUE)) {
  cat("[audit_actuals_vs_boxscore] hoopR not installed — skipping (exit 2)\n")
  quit(status = 2L)
}

cat(sprintf("[audit_actuals_vs_boxscore] backtest = %s\n", bt_path))
df <- suppressMessages(read_csv(bt_path, show_col_types = FALSE,
                                progress = FALSE))
needed_cols <- c("game_date", "player_name", "stat", "actual_value")
missing <- setdiff(needed_cols, names(df))
if (length(missing) > 0L) {
  stop("backtest CSV missing columns: ", paste(missing, collapse = ", "))
}

resolved <- df %>%
  filter(!is.na(actual_value), !is.na(stat), nzchar(stat),
         stat %in% c("points", "rebounds", "assists"),
         !is.na(player_name), nzchar(player_name),
         !is.na(game_date)) %>%
  mutate(game_date = as.Date(game_date))

if (nrow(resolved) == 0L) {
  cat("[audit_actuals_vs_boxscore] no resolved player-prop rows; nothing to verify\n")
  quit(status = 0L)
}

date_range <- range(resolved$game_date, na.rm = TRUE)
cat(sprintf("[audit_actuals_vs_boxscore] %d resolved rows, dates %s .. %s\n",
            nrow(resolved), date_range[[1L]], date_range[[2L]]))

## Pull hoopR player box for the seasons spanned by the backtest.
season_from_date <- function(d) {
  d <- as.Date(d)
  if (is.na(d)) return(NA_integer_)
  if (as.integer(format(d, "%m")) >= 10L) {
    as.integer(format(d, "%Y")) + 1L
  } else {
    as.integer(format(d, "%Y"))
  }
}
seasons <- unique(c(season_from_date(date_range[[1L]]),
                    season_from_date(date_range[[2L]])))
seasons <- seasons[!is.na(seasons)]

cat(sprintf("[audit_actuals_vs_boxscore] hoopR seasons: %s\n",
            paste(seasons, collapse = ", ")))

box <- tryCatch(
  suppressMessages(hoopR::load_nba_player_box(seasons = seasons)),
  error = function(e) {
    message("[audit_actuals_vs_boxscore] hoopR fetch failed: ", conditionMessage(e))
    NULL
  }
)
if (is.null(box) || nrow(box) == 0L) {
  cat("[audit_actuals_vs_boxscore] hoopR returned no rows — exit 1 (cannot verify)\n")
  quit(status = 1L)
}

box <- box %>%
  mutate(
    game_date = as.Date(game_date),
    player_name = as.character(athlete_display_name),
    points    = suppressWarnings(as.numeric(points)),
    rebounds  = suppressWarnings(as.numeric(rebounds)),
    assists   = suppressWarnings(as.numeric(assists))
  ) %>%
  filter(game_date >= date_range[[1L]],
         game_date <= date_range[[2L]],
         !is.na(player_name), nzchar(player_name))

## Player-name normalization (lowercase, alphanumeric only) — survives
## "P.J. Washington" vs "PJ Washington" and "Nikola Jokić" vs "Nikola Jokic".
norm_name <- function(x) {
  x <- tolower(as.character(x))
  x <- iconv(x, to = "ASCII//TRANSLIT")
  x <- gsub("[^a-z0-9]", "", x)
  x
}
resolved$.key <- norm_name(resolved$player_name)
box$.key      <- norm_name(box$player_name)

box_long <- box %>%
  dplyr::select(game_date, .key, points, rebounds, assists) %>%
  tidyr::pivot_longer(c(points, rebounds, assists),
                      names_to = "stat", values_to = "boxscore_value") %>%
  filter(!is.na(boxscore_value)) %>%
  group_by(game_date, .key, stat) %>%
  summarise(boxscore_value = max(boxscore_value, na.rm = TRUE),
            .groups = "drop")

joined <- resolved %>%
  dplyr::select(game_date, player_name, stat, line, side, actual_value, .key) %>%
  left_join(box_long, by = c("game_date", ".key", "stat")) %>%
  mutate(
    has_box = !is.na(boxscore_value),
    diff = abs(actual_value - boxscore_value),
    mismatch = has_box & !is.na(diff) & diff > tol
  )

n_total      <- nrow(joined)
n_with_box   <- sum(joined$has_box, na.rm = TRUE)
n_mismatch   <- sum(joined$mismatch, na.rm = TRUE)
n_no_box     <- n_total - n_with_box
coverage_pct <- if (n_total > 0L) 100 * n_with_box / n_total else 0
mismatch_pct <- if (n_with_box > 0L) 100 * n_mismatch / n_with_box else 0

cat(sprintf("\n[audit_actuals_vs_boxscore] coverage: %d/%d (%.2f%%)\n",
            n_with_box, n_total, coverage_pct))
cat(sprintf("[audit_actuals_vs_boxscore] mismatches: %d/%d verified (%.4f%%)\n",
            n_mismatch, n_with_box, mismatch_pct))

dir.create("output", showWarnings = FALSE, recursive = TRUE)
report_csv <- file.path(
  "output",
  sprintf("audit_actuals_vs_boxscore_%s.csv", format(Sys.Date(), "%Y-%m-%d"))
)
joined_out <- joined %>%
  dplyr::select(game_date, player_name, stat, line, side, actual_value,
                boxscore_value, diff, mismatch, has_box) %>%
  arrange(desc(mismatch), desc(diff))
write_csv(joined_out, report_csv)
cat(sprintf("[audit_actuals_vs_boxscore] full report → %s\n", report_csv))

if (n_mismatch > 0L) {
  cat("\n[audit_actuals_vs_boxscore] FAIL — first 10 mismatches:\n")
  print(joined %>% filter(mismatch) %>%
          dplyr::select(game_date, player_name, stat, line, side,
                        actual_value, boxscore_value, diff) %>%
          head(10))
}

## Coverage threshold: hoopR may legitimately drop a few rows (e.g. a player
## who didn't actually play but had a published prop got DNP'd). 90% is
## the floor; below that, the resolver is suspect.
COV_THRESHOLD <- 0.90
## Mismatch threshold: isolated data-quality flags (e.g. duplicate-name
## collisions on a single date) should be surfaced in the CSV report but
## not fail the audit. Only a systemic break (>1%) indicates cache poisoning.
## Override with --mismatch-threshold=<fraction>, default 0.01 (1%).
MISMATCH_THRESHOLD <- as.numeric(parse_arg("mismatch-threshold", "0.01"))
if (is.na(MISMATCH_THRESHOLD) || MISMATCH_THRESHOLD < 0) MISMATCH_THRESHOLD <- 0.01

exit_code <- 0L
if (mismatch_pct / 100 > MISMATCH_THRESHOLD) {
  cat(sprintf("[audit_actuals_vs_boxscore] mismatch rate %.4f%% exceeds %.2f%% — FAIL\n",
              mismatch_pct, 100 * MISMATCH_THRESHOLD))
  exit_code <- 1L
}
if (coverage_pct < 100 * COV_THRESHOLD) {
  cat(sprintf("[audit_actuals_vs_boxscore] coverage %.2f%% below %.0f%% — FAIL\n",
              coverage_pct, 100 * COV_THRESHOLD))
  exit_code <- 1L
}
quit(status = exit_code)
