#!/usr/bin/env Rscript
## =============================================================================
## Sprint 18 — Full Mu-Shrinkage Sweep (offline-mode enabled)
## =============================================================================
##
## Purpose
## -------
## Runs the full mu-shrinkage grid sweep that Sprint 17 deferred due to the
## ~50s/date live BettingPros scrape cost. With NBA_OFFLINE_MODE=TRUE the
## source policy short-circuits to cache-only for historical dates, restoring
## the Sprint 14 wall-clock of ~5s/date.
##
## Scope
## -----
##   - Full 110-day cache window (all dates in data/cache/prop_lines_*.rds
##     that precede today's date)
##   - All 3 stats: points, rebounds, assists
##   - 3 candidate values per stat (current production is the middle value):
##       points:   {0.40, 0.50_baseline, 0.60}
##       rebounds: {0.50, 0.57_baseline, 0.65}
##       assists:  {0.55, 0.60_baseline, 0.70}
##   - Production n_sim = 5000 (BACKTEST_TRIALS)
##   - Scoring: metric_paired_comparison_block(block_mode="date", n_boot=1000)
##     vs closing-line market_prob_over
##   - Bet-ledger P&L with KELLY_FRACTION=0.125, MAX_STAKE=0.02
##
## Usage
## -----
##   # Smoke first (5 dates, n_sim=1500):
##   NBA_OFFLINE_MODE=true N_SIM_OVERRIDE=1500 N_DATES_OVERRIDE=5 Rscript scripts/sprint18_mu_resim.R
##
##   # Full sweep:
##   NBA_OFFLINE_MODE=true Rscript scripts/sprint18_mu_resim.R
##
## Bar (same as Sprint 16/17)
## ------
##   A cell promotes to a config.R change ONLY if ALL of:
##     1. aggregate Brier 95% CI fully below 0 (ci_hi < 0)
##     2. per-stat (points/rebounds/assists) Brier 95% CI each fully below 0
##     3. bet-ledger total P&L >= 0 (Kelly staking, KELLY_FRACTION=0.125)
##
## Output files (all gitignored)
## -----
##   data/snapshots_sprint18_<stat>_<value>/   shadow snapshot dirs
##   output/sprint18_mu_grid_results.csv
##   output/sprint18_mu_summary.json
##   output/sprint18_mu_bet_ledger.csv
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

## --------------------------------------------------------------------------
## Sweep definition
## --------------------------------------------------------------------------

PHASE_CELLS <- list(
  ## points
  list(stat = "points",   value = 0.40),
  list(stat = "points",   value = 0.50),   # production baseline
  list(stat = "points",   value = 0.60),
  ## rebounds
  list(stat = "rebounds", value = 0.50),
  list(stat = "rebounds", value = 0.57),   # production baseline
  list(stat = "rebounds", value = 0.65),
  ## assists
  list(stat = "assists",  value = 0.55),
  list(stat = "assists",  value = 0.60),   # production baseline
  list(stat = "assists",  value = 0.70)
)

## Allow environment overrides for smoke-test runs.
N_SIM_OVERRIDE <- suppressWarnings(as.integer(Sys.getenv("N_SIM_OVERRIDE", unset = "")))
N_DATES_OVERRIDE <- suppressWarnings(as.integer(Sys.getenv("N_DATES_OVERRIDE", unset = "")))
BOOT_REPS <- 1000L

## --------------------------------------------------------------------------
## Bring up config + simulation engine
## --------------------------------------------------------------------------

cat("[sprint18_mu] sourcing config + simulation engine...\n")
source("config.R")
source("R/eval_utils.R")
source("R/metrics_eval.R")
source("NBAsimulation.R")
source("NBAmarket.R")
if (file.exists(file.path("R", "backtest_archive.R"))) source(file.path("R", "backtest_archive.R"))

N_SIM <- if (!is.na(N_SIM_OVERRIDE) && N_SIM_OVERRIDE >= 100L) {
  cat(sprintf("[sprint18_mu] N_SIM_OVERRIDE=%d (env)\n", N_SIM_OVERRIDE))
  N_SIM_OVERRIDE
} else {
  as.integer(BACKTEST_TRIALS)
}

## Verify offline mode is active.
offline_on <- isTRUE(NBA_OFFLINE_MODE) ||
  tolower(trimws(Sys.getenv("NBA_OFFLINE_MODE", unset = ""))) %in% c("1", "true", "yes", "y")
if (!offline_on) {
  cat("[sprint18_mu] WARNING: NBA_OFFLINE_MODE is NOT set. Re-simulation will use live\n")
  cat("  BettingPros scrapes (~50s/date). Set NBA_OFFLINE_MODE=true to use cache only.\n")
  cat("  Continuing anyway (live scrapes still work; just slow).\n")
} else {
  ## Ensure global is set so safe_load_lines can read it.
  assign("NBA_OFFLINE_MODE", TRUE, envir = .GlobalEnv)
  cat("[sprint18_mu] NBA_OFFLINE_MODE=TRUE confirmed — cache-only for historical dates.\n")
}

## --------------------------------------------------------------------------
## Helpers
## --------------------------------------------------------------------------

sweep_label <- function(stat, value) {
  sprintf("%s_%s", stat, sub("\\.", "p", format(round(value, 2L), nsmall = 2L)))
}

shadow_dir_for <- function(stat, value) {
  file.path("data", paste0("snapshots_sprint18_", sweep_label(stat, value)))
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
  tmp_out <- tempfile(pattern = "sprint18_wf_", fileext = "")
  dir.create(tmp_out, recursive = TRUE, showWarnings = FALSE)
  tryCatch(
    build_backtest_csv_from_snapshots(
      snapshot_dir = snapshot_dir,
      out_dir = tmp_out,
      start_date = NA, end_date = NA,
      min_rows = 1L,
      allow_stats_fallback = FALSE
    ),
    error = function(e) {
      cat(sprintf("  WARN: build_backtest_csv_from_snapshots error: %s\n", conditionMessage(e)))
    }
  )
  csvs <- list.files(tmp_out, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(csvs) == 0L) return(tibble())
  read.csv(csvs[[1L]], stringsAsFactors = FALSE)
}

## Override mu-shrinkage for one stat in global env.
override_mu <- function(stat, value) {
  cur <- get("MU_MARKET_SHRINKAGE_BY_STAT", envir = .GlobalEnv)
  cur[[stat]] <- as.numeric(value)
  assign("MU_MARKET_SHRINKAGE_BY_STAT", cur, envir = .GlobalEnv)
  invisible(cur)
}

restore_mu <- function() {
  defaults <- list(points = 0.50, rebounds = 0.57, assists = 0.60)
  assign("MU_MARKET_SHRINKAGE_BY_STAT", defaults, envir = .GlobalEnv)
}

## --------------------------------------------------------------------------
## Per-cell snapshot rebuild
## --------------------------------------------------------------------------

rebuild_snapshots_for_cell <- function(stat, value, cache_dates, snapshot_dir, n_sim) {
  dir.create(snapshot_dir, recursive = TRUE, showWarnings = FALSE)
  marker <- file.path(snapshot_dir, ".complete")
  if (file.exists(marker)) {
    cat(sprintf("[sprint18_mu] cell %s=%s: marker present, skipping rebuild\n",
                stat, format(round(value, 2L), nsmall = 2L)))
    return(invisible(TRUE))
  }
  override_mu(stat, value)
  cat(sprintf("[sprint18_mu] cell %s=%s: rebuilding %d dates -> %s (n_sim=%d)\n",
              stat, format(round(value, 2L), nsmall = 2L),
              length(cache_dates), snapshot_dir, n_sim))
  flush.console()

  prod_snapshot_dir <- file.path("data", "snapshots")
  t_start <- Sys.time()
  ok <- 0L; fail <- 0L

  for (i in seq_along(cache_dates)) {
    d <- cache_dates[[i]]
    prod_path <- file.path(prod_snapshot_dir,
                           sprintf("simulation_results_%s.rds", format(d, "%Y-%m-%d")))
    backup_path <- if (file.exists(prod_path)) paste0(prod_path, ".sprint18.bak") else NA_character_
    if (!is.na(backup_path) && !file.exists(backup_path)) file.rename(prod_path, backup_path)

    res <- tryCatch(
      score_games_today(date = d, n_sim = n_sim,
                        force_refresh = FALSE, live_mode = FALSE,
                        hide_finished = FALSE),
      error = function(e) {
        cat(sprintf("  [%d/%d] %s: ERROR %s\n", i, length(cache_dates), d, conditionMessage(e)))
        NULL
      }
    )

    if (!is.null(res) && file.exists(prod_path)) {
      file.rename(prod_path, file.path(snapshot_dir, basename(prod_path)))
      ok <- ok + 1L
    } else {
      fail <- fail + 1L
    }

    if (!is.na(backup_path) && file.exists(backup_path)) file.rename(backup_path, prod_path)

    if (i %% 10L == 0L || i == length(cache_dates)) {
      el <- as.numeric(Sys.time() - t_start, units = "secs")
      cat(sprintf("  [%d/%d] elapsed=%.0fs (%.1fs/date)\n",
                  i, length(cache_dates), el, el / max(i, 1L)))
      flush.console()
    }
  }
  el <- as.numeric(Sys.time() - t_start, units = "secs")
  cat(sprintf("[sprint18_mu] cell %s=%s done: %d ok, %d fail in %.0fs (%.1fs/date)\n",
              stat, format(round(value, 2L), nsmall = 2L), ok, fail, el,
              el / max(length(cache_dates), 1L)))

  meta <- list(stat = stat, value = value, n_sim = n_sim,
               n_dates = length(cache_dates), n_ok = ok, n_fail = fail,
               elapsed_sec = el, sec_per_date = el / max(length(cache_dates), 1L),
               finished_at = format(Sys.time(), tz = "UTC"))
  jsonlite::write_json(meta, marker, pretty = TRUE, auto_unbox = TRUE)

  restore_mu()
  invisible(TRUE)
}

## --------------------------------------------------------------------------
## Scoring helpers
## --------------------------------------------------------------------------

clamp_prob <- function(x) pmax(0.001, pmin(0.999, as.numeric(x)))

kelly_stake <- function(prob, market_prob, kelly_fraction = 0.125, max_stake = 0.02) {
  ## Simple fractional Kelly on binary over/under.
  ## Edge = blended_prob - market_prob; we bet over if edge > 0, under otherwise.
  edge <- prob - market_prob
  b <- ifelse(edge > 0, market_prob / (1 - market_prob), (1 - market_prob) / market_prob)
  p <- ifelse(edge > 0, prob, 1 - prob)
  raw_kelly <- (b * p - (1 - p)) / b
  stake <- pmin(max_stake, pmax(0, raw_kelly * kelly_fraction))
  list(stake = stake, bet_over = edge > 0)
}

compute_pnl <- function(props,
                        kelly_fraction = 0.125,
                        max_stake = 0.02) {
  if (is.null(props) || nrow(props) == 0L) return(list(n_bets = 0L, total_pnl = NA_real_))
  props <- props %>%
    filter(!is.na(blended_prob_over), !is.na(market_prob_over),
           !is.na(actual_over), !(actual_push %in% TRUE))
  if (nrow(props) == 0L) return(list(n_bets = 0L, total_pnl = NA_real_))

  ks <- kelly_stake(clamp_prob(props$blended_prob_over),
                    clamp_prob(props$market_prob_over),
                    kelly_fraction = kelly_fraction,
                    max_stake = max_stake)
  stake <- ks$stake
  bet_over <- ks$bet_over
  outcome_over <- as.numeric(props$actual_over)

  ## P&L in units where 1 unit = 1 bankroll share.
  ## Win = stake (we gain stake), loss = -stake.
  win  <- ifelse(bet_over, outcome_over, 1 - outcome_over)
  pnl_row <- ifelse(win > 0.5, stake, -stake)

  list(
    n_bets    = sum(stake > 0),
    total_pnl = sum(pnl_row),
    mean_pnl  = mean(pnl_row)
  )
}

score_cell <- function(wf, n_boot = BOOT_REPS) {
  if (is.null(wf) || nrow(wf) == 0L) return(NULL)
  required <- c("game_date", "stat", "projection_domain", "actual_over",
                "blended_prob_over", "market_prob_over")
  missing_cols <- setdiff(required, names(wf))
  if (length(missing_cols)) {
    cat("  WARN: walk-forward missing cols:", paste(missing_cols, collapse = ","), "\n")
    return(NULL)
  }
  ## Include actual_push if present.
  if (!"actual_push" %in% names(wf)) wf$actual_push <- FALSE

  props <- wf %>%
    filter(projection_domain == "player_props",
           tolower(stat) %in% c("points", "rebounds", "assists"),
           !is.na(actual_over),
           !(actual_push %in% TRUE)) %>%
    mutate(stat      = tolower(stat),
           actual_over = as.numeric(actual_over),
           blended   = clamp_prob(blended_prob_over),
           market    = clamp_prob(market_prob_over),
           game_date = as.Date(game_date))
  if (nrow(props) == 0L) return(NULL)

  cmp_one <- function(df, stat_label = "all") {
    if (nrow(df) < 50L) {
      return(list(n = nrow(df), brier_diff = NA_real_,
                  brier_ci_lo = NA_real_, brier_ci_hi = NA_real_,
                  block_mode = "date"))
    }
    out <- tryCatch(
      metric_paired_comparison_block(
        pred_a = df$blended, pred_b = df$market, actual = df$actual_over,
        dates = df$game_date,
        block_mode = "date",
        n_boot = n_boot, seed = 20260701L
      ),
      error = function(e) {
        cat(sprintf("  WARN: metric_paired_comparison_block error [%s]: %s\n",
                    stat_label, conditionMessage(e)))
        NULL
      }
    )
    if (is.null(out)) return(list(n = nrow(df), brier_diff = NA_real_,
                                   brier_ci_lo = NA_real_, brier_ci_hi = NA_real_))
    out
  }

  agg  <- cmp_one(props, "all")
  pnl  <- compute_pnl(props)
  per  <- list()
  for (s in c("points", "rebounds", "assists")) {
    sub <- props[props$stat == s, ]
    per[[s]] <- cmp_one(sub, s)
  }
  list(agg = agg, per_stat = per, pnl = pnl, n = nrow(props))
}

flatten_score <- function(sc) {
  fl <- function(x, prefix) {
    if (is.null(x)) {
      return(setNames(rep(NA_real_, 4L),
                      paste0(prefix, c("_n", "_brier_diff", "_brier_lo", "_brier_hi"))))
    }
    setNames(c(x$n %||% NA_real_, x$brier_diff %||% NA_real_,
               x$brier_ci_lo %||% NA_real_, x$brier_ci_hi %||% NA_real_),
             paste0(prefix, c("_n", "_brier_diff", "_brier_lo", "_brier_hi")))
  }
  pnl_vec <- if (!is.null(sc$pnl)) {
    setNames(c(sc$pnl$n_bets %||% NA_real_, sc$pnl$total_pnl %||% NA_real_,
               sc$pnl$mean_pnl %||% NA_real_),
             c("pnl_n_bets", "pnl_total", "pnl_mean"))
  } else {
    setNames(rep(NA_real_, 3L), c("pnl_n_bets", "pnl_total", "pnl_mean"))
  }
  c(fl(sc$agg, "agg"),
    fl(sc$per_stat$points,   "pts"),
    fl(sc$per_stat$rebounds, "reb"),
    fl(sc$per_stat$assists,  "ast"),
    pnl_vec)
}

bar_pass <- function(row) {
  isTRUE(row$agg_brier_hi < 0) &&
    isTRUE(row$pts_brier_hi < 0) &&
    isTRUE(row$reb_brier_hi < 0) &&
    isTRUE(row$ast_brier_hi < 0) &&
    isTRUE(!is.na(row$pnl_total) && row$pnl_total >= 0)
}

## --------------------------------------------------------------------------
## Main
## --------------------------------------------------------------------------

all_cache_dates <- list_cache_dates()

if (!is.na(N_DATES_OVERRIDE) && N_DATES_OVERRIDE >= 1L) {
  ## Smoke mode: evenly-spaced sample.
  n_use <- min(N_DATES_OVERRIDE, length(all_cache_dates))
  idx <- round(seq(1L, length(all_cache_dates), length.out = n_use))
  cache_dates <- all_cache_dates[idx]
  cat(sprintf("[sprint18_mu] SMOKE MODE: %d/%d dates, n_sim=%d\n",
              length(cache_dates), length(all_cache_dates), N_SIM))
} else {
  cache_dates <- all_cache_dates
  cat(sprintf("[sprint18_mu] FULL SWEEP: %d dates, n_sim=%d\n",
              length(cache_dates), N_SIM))
}

cat(sprintf("  Date range: %s .. %s\n",
            format(min(cache_dates)), format(max(cache_dates))))
flush.console()

## Baseline: score production walk-forward CSV.
cat("[sprint18_mu] scoring baseline (production walk-forward CSV)...\n")
baseline_csv <- tryCatch(resolve_walk_forward_csv(), error = function(e) NULL)
if (is.null(baseline_csv) || !file.exists(baseline_csv)) {
  cat("  WARN: no production walk-forward CSV found; baseline will be NA\n")
  baseline_score <- NULL
} else {
  baseline_wf    <- read.csv(baseline_csv, stringsAsFactors = FALSE)
  baseline_score <- score_cell(baseline_wf)
}

results <- list()
results[[1L]] <- as.list(c(
  list(label = "baseline_production", stat = "all",
       mu_points = 0.50, mu_rebounds = 0.57, mu_assists = 0.60),
  flatten_score(baseline_score %||% list(agg = NULL, per_stat = list(), pnl = NULL, n = 0L))
))

bet_ledger_rows <- list()

for (cell in PHASE_CELLS) {
  shadow <- shadow_dir_for(cell$stat, cell$value)
  rebuild_snapshots_for_cell(cell$stat, cell$value, cache_dates, shadow, n_sim = N_SIM)

  cat(sprintf("[sprint18_mu] extracting walk-forward from %s...\n", shadow))
  wf <- extract_walk_forward_from_dir(shadow)
  if (is.null(wf) || nrow(wf) == 0L) {
    cat("  WARN: no rows extracted; skipping score\n")
    next
  }
  sc <- score_cell(wf)
  lbl <- sprintf("cell_%s_%s", cell$stat, format(round(cell$value, 2L), nsmall = 2L))

  mu_pt <- if (cell$stat == "points")   cell$value else 0.50
  mu_rb <- if (cell$stat == "rebounds") cell$value else 0.57
  mu_as <- if (cell$stat == "assists")  cell$value else 0.60

  results[[length(results) + 1L]] <- as.list(c(
    list(label = lbl, stat = cell$stat,
         mu_points = mu_pt, mu_rebounds = mu_rb, mu_assists = mu_as),
    flatten_score(sc %||% list(agg = NULL, per_stat = list(), pnl = NULL, n = 0L))
  ))

  ## Accumulate bet-ledger detail row.
  bet_ledger_rows[[length(bet_ledger_rows) + 1L]] <- tibble(
    label       = lbl,
    stat        = cell$stat,
    mu_value    = cell$value,
    n_bets      = sc$pnl$n_bets %||% NA_integer_,
    total_pnl   = sc$pnl$total_pnl %||% NA_real_,
    mean_pnl    = sc$pnl$mean_pnl %||% NA_real_
  )
}

## Write outputs.
results_df <- bind_rows(lapply(results, as_tibble))
write.csv(results_df, file.path(OUT_DIR, "sprint18_mu_grid_results.csv"), row.names = FALSE)

if (length(bet_ledger_rows) > 0L) {
  ledger_df <- bind_rows(bet_ledger_rows)
  write.csv(ledger_df, file.path(OUT_DIR, "sprint18_mu_bet_ledger.csv"), row.names = FALSE)
}

## Bar evaluation.
eligible <- results_df %>%
  filter(label != "baseline_production") %>%
  rowwise() %>%
  mutate(passes = bar_pass(cur_data())) %>%
  ungroup() %>%
  filter(passes) %>%
  arrange(agg_brier_diff)

bar_cleared <- nrow(eligible) > 0L
winner      <- if (bar_cleared) eligible[1L, ] else NULL

summary_blob <- list(
  n_sim          = N_SIM,
  n_dates        = length(cache_dates),
  date_range     = list(start = format(min(cache_dates)), end = format(max(cache_dates))),
  n_boot         = BOOT_REPS,
  offline_mode   = offline_on,
  n_cells_tested = length(PHASE_CELLS),
  baseline       = as.list(results_df %>% filter(label == "baseline_production") %>% head(1L)),
  cells          = lapply(seq_len(nrow(results_df)), function(i) as.list(results_df[i, ])),
  bar_cleared    = bar_cleared,
  winner         = if (!is.null(winner)) as.list(winner) else NULL,
  bar_rules      = list(
    agg_brier_ci_hi_lt_0    = TRUE,
    per_stat_brier_ci_hi_lt_0 = TRUE,
    pnl_gte_0               = TRUE
  )
)
jsonlite::write_json(summary_blob, file.path(OUT_DIR, "sprint18_mu_summary.json"),
                     pretty = TRUE, auto_unbox = TRUE, na = "string")

cat("\n[sprint18_mu] DONE\n")
cat(sprintf("[sprint18_mu] BAR CLEARED: %s\n", bar_cleared))
if (bar_cleared) {
  cat(sprintf("  WINNER: stat=%s mu=%.2f | agg_brier_diff=%.5f [%.5f, %.5f] | pnl=%.4f\n",
              winner$stat, winner$mu_value,
              winner$agg_brier_diff, winner$agg_brier_lo, winner$agg_brier_hi,
              winner$pnl_total))
  cat("  ACTION: update MU_MARKET_SHRINKAGE_BY_STAT in config.R per bar verdict.\n")
} else {
  cat("  No cell cleared all gates (agg+per-stat Brier CI<0 AND pnl>=0).\n")
  cat("  No config.R change ships — production knob unchanged.\n")
}
cat(sprintf("[sprint18_mu] Results: %s\n",     file.path(OUT_DIR, "sprint18_mu_grid_results.csv")))
cat(sprintf("[sprint18_mu] Summary:  %s\n",    file.path(OUT_DIR, "sprint18_mu_summary.json")))
cat(sprintf("[sprint18_mu] Bet ledger: %s\n",  file.path(OUT_DIR, "sprint18_mu_bet_ledger.csv")))
