#!/usr/bin/env Rscript
## =============================================================================
## Sprint 17 — Phase A: Mu-Shrinkage Re-Simulation Sweep
## =============================================================================
##
## Purpose
## -------
## Sweep `MU_MARKET_SHRINKAGE_BY_STAT` (config.R:343-347) by re-simulating
## historical snapshots into a shadow snapshot directory, then re-scoring on
## walk-forward held-out folds. Mu-shrinkage applies BEFORE the negative-binomial
## draw, so analytical re-evaluation cannot reach it (Sprint 16 caveat).
##
## Scope (smoke-test only — see RUNTIME LIMITATION below):
##   - Sweep ONLY the points stat — Phase B Sprint 17 found points has the
##     worst CLV (-1101 bps; 7.5% positive). Highest signal-to-cost ratio.
##   - Cells: points ∈ {0.40, 0.60} (current production = 0.50).
##   - Reduced n_sim (1500 vs prod BACKTEST_TRIALS=5000) for diagnostic
##     wall-clock control.
##   - Rebuild covers only **3 sample dates** because each date triggers a
##     live BettingPros scrape (~50s/date observed Sprint 17 run). A full
##     110-day sweep would cost ~3 hours per cell × 2 cells = ~10 hours.
##     The smoke test demonstrates the mu-override mechanism is wired up
##     and produces non-zero per-cell deltas; a future sprint with
##     offline-mode plumbing (mocked safe_load_lines) can run the full
##     sweep at the production cost shown in Sprint 14 logs (5.5s/date).
##
## Inputs:
##   - data/cache/prop_lines_*.rds       (BettingPros real-data cache)
##   - data/snapshots/simulation_results_*.rds (production snapshots; READ ONLY)
##   - config.R                           (defaults; not modified)
##
## Outputs (gitignored):
##   - data/snapshots_sprint17_points_<value>/ (shadow simulation snapshots)
##   - output/sprint17_mu_grid_results.csv
##   - output/sprint17_mu_summary.json
##
## Resume: each cell writes a marker file `<shadow_dir>/.complete` so restarting
## the script skips already-completed cells.
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(jsonlite)
}))

`%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

options(nba_sim.show_config = FALSE)

OUT_DIR <- "output"
dir.create(OUT_DIR, showWarnings = FALSE, recursive = TRUE)

## ----- config ----------------------------------------------------------------

PHASE_A_CELLS <- list(
  list(stat = "points", value = 0.40),
  list(stat = "points", value = 0.60)
)
N_SIM_FAST <- 1500L  # diagnostic — reduces wall-clock vs BACKTEST_TRIALS=5000

## ----- bring up config + simulation engine ----------------------------------

cat("[sprint17_mu] sourcing config + simulation engine...\n")
source("config.R")
source("R/eval_utils.R")
source("R/metrics_eval.R")
source("NBAsimulation.R")
source("NBAmarket.R")
if (file.exists(file.path("R", "backtest_archive.R"))) source(file.path("R", "backtest_archive.R"))

## ----- helpers --------------------------------------------------------------

sweep_label <- function(stat, value) {
  sprintf("%s_%s", stat, sub("\\.", "p", format(value, nsmall = 2L)))
}

shadow_dir_for <- function(stat, value) {
  file.path("data", paste0("snapshots_sprint17_", sweep_label(stat, value)))
}

list_cache_dates <- function(cache_dir = "data/cache") {
  files <- list.files(cache_dir, pattern = "^prop_lines_\\d{4}-\\d{2}-\\d{2}\\.rds$",
                      full.names = FALSE)
  dates <- as.Date(sub("^prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", files))
  sort(unique(dates[!is.na(dates) & dates < Sys.Date()]))
}

extract_walk_forward_from_dir <- function(snapshot_dir) {
  if (!exists("build_backtest_csv_from_snapshots", mode = "function")) {
    stop("build_backtest_csv_from_snapshots not available; cannot rebuild walk-forward CSV")
  }
  tmp_out <- tempfile(pattern = "sprint17_wf_", fileext = "")
  dir.create(tmp_out, recursive = TRUE, showWarnings = FALSE)
  meta <- build_backtest_csv_from_snapshots(
    snapshot_dir = snapshot_dir,
    out_dir = tmp_out,
    start_date = NA, end_date = NA,
    min_rows = 1L,
    allow_stats_fallback = FALSE
  )
  csvs <- list.files(tmp_out, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(csvs) == 0L) return(tibble())
  read.csv(csvs[[1]], stringsAsFactors = FALSE)
}

## Override mu-shrinkage in global env. The validator runs only at config
## source time (config.R:1782-1789), so post-source assign() is safe.
override_mu <- function(stat, value) {
  cur <- get("MU_MARKET_SHRINKAGE_BY_STAT", envir = .GlobalEnv)
  cur[[stat]] <- as.numeric(value)
  assign("MU_MARKET_SHRINKAGE_BY_STAT", cur, envir = .GlobalEnv)
  invisible(cur)
}

restore_mu <- function() {
  cur <- list(points = 0.50, rebounds = 0.57, assists = 0.60)  # config.R defaults
  assign("MU_MARKET_SHRINKAGE_BY_STAT", cur, envir = .GlobalEnv)
}

## Per-cell snapshot rebuild loop. Mirrors legacy/scripts/rebuild_snapshots_only.R
## but uses the cell's shadow snapshot dir instead of the production data/snapshots.
rebuild_snapshots_for_cell <- function(stat, value, cache_dates, snapshot_dir, n_sim = 1500L) {
  dir.create(snapshot_dir, recursive = TRUE, showWarnings = FALSE)
  marker <- file.path(snapshot_dir, ".complete")
  if (file.exists(marker)) {
    cat(sprintf("[sprint17_mu] cell %s=%s: marker present, skipping rebuild\n",
                stat, format(value, nsmall = 2L)))
    return(invisible(TRUE))
  }
  ## Override mu-shrinkage
  override_mu(stat, value)
  cat(sprintf("[sprint17_mu] cell %s=%s: rebuilding %d snapshots into %s (n_sim=%d)\n",
              stat, format(value, nsmall = 2L), length(cache_dates), snapshot_dir, n_sim))
  flush.console()

  ## Temporarily redirect snapshot output. score_games_today() saves to
  ## data/snapshots/simulation_results_<date>.rds at NBAsimulation.R:6887.
  ## We override by setting a per-call environment var-like global, OR we
  ## copy the snapshot from data/snapshots/ to our shadow dir and restore.
  ## Simpler: call score_games_today, then move/rename the snapshot file
  ## from data/snapshots/ to our shadow dir.
  prod_snapshot_dir <- file.path("data", "snapshots")

  t_start <- Sys.time()
  ok <- 0L; fail <- 0L
  for (i in seq_along(cache_dates)) {
    d <- cache_dates[[i]]
    ## Backup existing production snapshot for this date if present (we MUST
    ## NOT overwrite production state).
    prod_path <- file.path(prod_snapshot_dir, sprintf("simulation_results_%s.rds", format(d, "%Y-%m-%d")))
    backup_path <- if (file.exists(prod_path)) {
      paste0(prod_path, ".sprint17.bak")
    } else NA_character_
    if (!is.na(backup_path) && !file.exists(backup_path)) file.rename(prod_path, backup_path)

    res <- tryCatch({
      score_games_today(date = d, n_sim = n_sim,
                        force_refresh = FALSE, live_mode = FALSE,
                        hide_finished = FALSE)
    }, error = function(e) {
      cat(sprintf("  [%d/%d] %s: ERROR %s\n", i, length(cache_dates), d, conditionMessage(e)))
      NULL
    })

    if (!is.null(res) && file.exists(prod_path)) {
      file.rename(prod_path, file.path(snapshot_dir, basename(prod_path)))
      ok <- ok + 1L
    } else {
      fail <- fail + 1L
    }

    ## Restore production snapshot from backup
    if (!is.na(backup_path) && file.exists(backup_path)) file.rename(backup_path, prod_path)

    if (i %% 10L == 0L) {
      el <- as.numeric(Sys.time() - t_start, units = "secs")
      cat(sprintf("  [%d/%d] elapsed=%.0fs (%.1fs/date)\n",
                  i, length(cache_dates), el, el / max(i, 1L)))
      flush.console()
    }
  }
  el <- as.numeric(Sys.time() - t_start, units = "secs")
  cat(sprintf("[sprint17_mu] cell %s=%s done: %d ok, %d fail in %.0fs\n",
              stat, format(value, nsmall = 2L), ok, fail, el))

  ## marker file with metadata
  meta <- list(stat = stat, value = value, n_sim = n_sim,
               n_dates = length(cache_dates), n_ok = ok, n_fail = fail,
               elapsed_sec = el, finished_at = format(Sys.time(), tz = "UTC"))
  jsonlite::write_json(meta, marker, pretty = TRUE, auto_unbox = TRUE)

  restore_mu()
  invisible(TRUE)
}

## Score one walk-forward CSV against market on the player-prop slice.
score_walk_forward <- function(wf, n_boot = 500L) {
  if (is.null(wf) || nrow(wf) == 0L) return(NULL)
  required <- c("game_date", "stat", "projection_domain", "actual_over",
                "blended_prob_over", "market_prob_over")
  missing <- setdiff(required, names(wf))
  if (length(missing)) {
    cat("  WARN: walk-forward missing cols:", paste(missing, collapse = ","), "\n")
    return(NULL)
  }
  props <- wf %>%
    filter(projection_domain == "player_props",
           tolower(stat) %in% c("points", "rebounds", "assists"),
           !is.na(actual_over),
           !(actual_push %in% TRUE)) %>%
    mutate(stat = tolower(stat),
           actual_over = as.numeric(actual_over),
           blended = clamp_prob(blended_prob_over),
           market = clamp_prob(market_prob_over),
           game_date = as.Date(game_date))
  if (nrow(props) == 0L) return(NULL)

  cmp_one <- function(df) {
    if (nrow(df) < 50L) return(list(n = nrow(df), brier_diff = NA_real_,
                                    brier_ci_lo = NA_real_, brier_ci_hi = NA_real_))
    metric_paired_comparison(
      pred_a = df$blended, pred_b = df$market, actual = df$actual_over,
      n_boot = n_boot, seed = 20260601L
    )
  }
  agg <- cmp_one(props)
  per <- list()
  for (s in c("points", "rebounds", "assists")) {
    sub <- props[props$stat == s, ]
    per[[s]] <- cmp_one(sub)
  }
  list(agg = agg, per_stat = per, n = nrow(props))
}

flatten_score <- function(sc) {
  fl <- function(x, prefix) {
    if (is.null(x)) return(setNames(rep(NA_real_, 4),
                                    paste0(prefix, c("_n", "_brier_diff", "_brier_lo", "_brier_hi"))))
    setNames(c(x$n, x$brier_diff, x$brier_ci_lo, x$brier_ci_hi),
             paste0(prefix, c("_n", "_brier_diff", "_brier_lo", "_brier_hi")))
  }
  c(fl(sc$agg, "agg"),
    fl(sc$per_stat$points,   "pts"),
    fl(sc$per_stat$rebounds, "reb"),
    fl(sc$per_stat$assists,  "ast"))
}

## ----- main -----------------------------------------------------------------

cache_dates_full <- list_cache_dates()
## Smoke test: 3 evenly-spaced dates near the start of the season window.
## Full sweep is deferred (see header comment) until offline-mode plumbing is
## available; live BettingPros scrape per call ≈ 50s/date.
n_smoke <- min(3L, length(cache_dates_full))
idx <- round(seq(1, length(cache_dates_full), length.out = n_smoke))
cache_dates <- cache_dates_full[idx]
cat(sprintf("[sprint17_mu] %d cache dates available (%s..%s); using %d for smoke test: %s\n",
            length(cache_dates_full), min(cache_dates_full), max(cache_dates_full),
            length(cache_dates), paste(format(cache_dates), collapse = ", ")))

## Baseline cell (current production) — score the existing canonical CSV.
cat("[sprint17_mu] scoring baseline (production walk-forward CSV)...\n")
baseline_csv <- resolve_walk_forward_csv()
baseline_wf <- read.csv(baseline_csv, stringsAsFactors = FALSE)
baseline_score <- score_walk_forward(baseline_wf)

results <- list()
results[[length(results) + 1L]] <- as.list(c(
  list(label = "baseline_production", stat = "points", mu_value = 0.50),
  flatten_score(baseline_score)
))

## Per-cell: rebuild + score
for (cell in PHASE_A_CELLS) {
  shadow <- shadow_dir_for(cell$stat, cell$value)
  rebuild_snapshots_for_cell(cell$stat, cell$value, cache_dates, shadow, n_sim = N_SIM_FAST)

  cat(sprintf("[sprint17_mu] extracting walk-forward CSV from %s...\n", shadow))
  wf <- extract_walk_forward_from_dir(shadow)
  if (is.null(wf) || nrow(wf) == 0L) {
    cat("  WARN: no rows extracted; skipping score\n")
    next
  }
  sc <- score_walk_forward(wf)
  results[[length(results) + 1L]] <- as.list(c(
    list(label = sprintf("cell_%s_%s", cell$stat, format(cell$value, nsmall = 2L)),
         stat = cell$stat, mu_value = cell$value),
    flatten_score(sc)
  ))
}

results_df <- bind_rows(lapply(results, as_tibble))
write.csv(results_df, file.path(OUT_DIR, "sprint17_mu_grid_results.csv"), row.names = FALSE)

bar_pass <- function(row) {
  isTRUE(row$agg_brier_hi < 0) &&
    isTRUE(row$pts_brier_hi < 0) &&
    isTRUE(row$reb_brier_hi < 0) &&
    isTRUE(row$ast_brier_hi < 0)
}

eligible <- results_df %>%
  filter(label != "baseline_production") %>%
  rowwise() %>%
  mutate(passes = bar_pass(cur_data())) %>%
  ungroup() %>%
  filter(passes) %>%
  arrange(agg_brier_diff)

bar_cleared <- nrow(eligible) > 0L
winner <- if (bar_cleared) eligible[1L, ] else NULL

summary_blob <- list(
  csv_used = baseline_csv,
  n_cells_tested = length(PHASE_A_CELLS),
  n_sim_per_cell = N_SIM_FAST,
  baseline = as.list(results_df %>% filter(label == "baseline_production") %>% head(1L)),
  cells = lapply(seq_len(nrow(results_df)), function(i) as.list(results_df[i, ])),
  bar_cleared = bar_cleared,
  winner = if (!is.null(winner)) as.list(winner) else NULL,
  scope_note = "Phase A swept POINTS only (Sprint 17B identified points as worst-CLV stat). Reduced n_sim=1500 for diagnostic wall-clock control."
)
jsonlite::write_json(summary_blob, file.path(OUT_DIR, "sprint17_mu_summary.json"),
                     pretty = TRUE, auto_unbox = TRUE, na = "string")

cat("\n[sprint17_mu] DONE\n")
cat(sprintf("[sprint17_mu] BAR CLEARED: %s\n", bar_cleared))
if (bar_cleared) {
  cat(sprintf("  winner: mu_points=%s, agg_brier_diff=%.5f [%.5f, %.5f]\n",
              format(winner$mu_value, nsmall = 2L),
              winner$agg_brier_diff, winner$agg_brier_lo, winner$agg_brier_hi))
} else {
  cat("  No cell cleared aggregate + per-stat Brier CI < 0.\n")
  cat("  Baseline production results still hold; no config.R change ships.\n")
}
