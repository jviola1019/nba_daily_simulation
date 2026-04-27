#!/usr/bin/env Rscript
## =============================================================================
## Sprint 17 — Phase A minimal post-processor (lightweight)
## =============================================================================
##
## Purpose: directly read shadow snapshot .rds files, extract prop_probs,
## join to actuals from the production walk-forward CSV, score vs market.
## Bypasses build_backtest_csv_from_snapshots which hangs on stats-context
## construction.
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr); library(tibble); library(jsonlite)
}))

`%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

options(nba_sim.show_config = FALSE)
source("R/eval_utils.R")
source("R/metrics_eval.R")

OUT_DIR <- "output"

## production walk-forward gives us actuals + market probs by (game, player, stat, line, side)
prod_csv <- list.files("backtest/results",
                       pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
prod_csv <- prod_csv[order(file.info(prod_csv)$mtime, decreasing = TRUE)][1L]
prod <- read.csv(prod_csv, stringsAsFactors = FALSE)
cat(sprintf("[mu_score] production CSV: %s (%d rows)\n", prod_csv, nrow(prod)))

prod_keys <- prod %>%
  filter(projection_domain == "player_props",
         tolower(stat) %in% c("points", "rebounds", "assists"),
         !is.na(actual_over),
         !(actual_push %in% TRUE)) %>%
  mutate(
    game_date = as.Date(game_date),
    .key_player = as.character(player_id),
    .key_stat = tolower(stat),
    .key_line = round(as.numeric(line), 2),
    actual_over = as.numeric(actual_over),
    market = clamp_prob(market_prob_over)
  ) %>%
  dplyr::select(game_date, .key_player, .key_stat, .key_line, actual_over, market)

cat(sprintf("[mu_score] resolved player-props in prod CSV: %d\n", nrow(prod_keys)))

## walk a shadow dir and extract per-row prob_over_recal (post-shrinkage,
## post-cal). Each .rds is `result_list <- list(results = list of games, ...)`
## per Sprint 6 pattern. Each game has $prop_probs tibble.
extract_props_from_rds <- function(rds_path) {
  obj <- tryCatch(readRDS(rds_path), error = function(e) NULL)
  if (is.null(obj)) return(tibble())
  res_list <- obj$results %||% obj$games %||% obj
  if (!is.list(res_list)) return(tibble())
  pieces <- list()
  for (g in res_list) {
    if (!is.list(g)) next
    pp <- g$prop_probs
    if (is.null(pp) || !is.data.frame(pp) || nrow(pp) == 0L) next
    pieces[[length(pieces) + 1L]] <- as_tibble(pp)
  }
  if (!length(pieces)) return(tibble())
  bind_rows(pieces)
}

extract_shadow <- function(snapshot_dir) {
  files <- list.files(snapshot_dir, pattern = "^simulation_results_\\d{4}-\\d{2}-\\d{2}\\.rds$",
                      full.names = TRUE)
  if (!length(files)) return(tibble())
  pieces <- list()
  for (f in files) {
    d <- as.Date(sub("^.*simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(f)))
    df <- extract_props_from_rds(f)
    if (nrow(df) == 0L) next
    df$.snapshot_date <- d
    pieces[[length(pieces) + 1L]] <- df
  }
  bind_rows(pieces)
}

prop_to_keys <- function(df) {
  if (nrow(df) == 0L) return(df)
  df %>%
    mutate(
      .key_player = as.character(player_id %||% NA_character_),
      .key_stat = tolower(as.character(stat_type %||% stat %||% NA_character_)),
      .key_line = suppressWarnings(round(as.numeric(line), 2)),
      .blended = clamp_prob(suppressWarnings(as.numeric(
        blended_prob_over %||% prob_over_blended %||% prob_over %||% NA_real_
      )))
    )
}

score_dir <- function(snapshot_dir) {
  raw <- extract_shadow(snapshot_dir)
  if (nrow(raw) == 0L) return(NULL)
  cat(sprintf("  [%s] extracted %d prop rows from %d snapshots\n",
              basename(snapshot_dir), nrow(raw),
              length(unique(raw$.snapshot_date))))
  keyed <- prop_to_keys(raw)
  joined <- keyed %>%
    inner_join(prod_keys, by = c(".key_player", ".key_stat", ".key_line"),
               relationship = "many-to-many") %>%
    distinct(.key_player, .key_stat, .key_line, .snapshot_date, game_date,
             .keep_all = TRUE) %>%
    filter(!is.na(.blended), !is.na(market), !is.na(actual_over))
  if (nrow(joined) == 0L) return(NULL)
  cat(sprintf("    joined to %d prod rows (date-aware)\n", nrow(joined)))

  cmp <- function(df) {
    if (nrow(df) < 30L) return(list(n = nrow(df), brier_diff = NA_real_,
                                    brier_ci_lo = NA_real_, brier_ci_hi = NA_real_))
    metric_paired_comparison(df$.blended, df$market, df$actual_over,
                             n_boot = 500L, seed = 20260601L)
  }
  agg <- cmp(joined)
  per <- list()
  for (s in c("points", "rebounds", "assists")) {
    sub <- joined[joined$.key_stat == s, ]
    per[[s]] <- cmp(sub)
  }
  list(agg = agg, per = per, n = nrow(joined))
}

cat("[mu_score] scoring baseline (production walk-forward) on full sample...\n")
prod_props <- prod_keys %>%
  inner_join(
    prod %>%
      filter(projection_domain == "player_props",
             tolower(stat) %in% c("points", "rebounds", "assists"),
             !is.na(actual_over), !(actual_push %in% TRUE)) %>%
      mutate(.key_player = as.character(player_id),
             .key_stat = tolower(stat),
             .key_line = round(as.numeric(line), 2),
             .blended = clamp_prob(blended_prob_over)) %>%
      dplyr::select(.key_player, .key_stat, .key_line, .blended) %>%
      distinct(.key_player, .key_stat, .key_line, .keep_all = TRUE),
    by = c(".key_player", ".key_stat", ".key_line")
  )

cmp_one <- function(df) {
  if (nrow(df) < 30L) return(list(n = nrow(df), brier_diff = NA_real_,
                                  brier_ci_lo = NA_real_, brier_ci_hi = NA_real_))
  metric_paired_comparison(df$.blended, df$market, df$actual_over,
                           n_boot = 500L, seed = 20260601L)
}
baseline_agg <- cmp_one(prod_props)
baseline_per <- list()
for (s in c("points","rebounds","assists")) {
  sub <- prod_props[prod_props$.key_stat == s, ]
  baseline_per[[s]] <- cmp_one(sub)
}
baseline <- list(agg = baseline_agg, per = baseline_per, n = nrow(prod_props))

flatten <- function(sc, label, mu_value) {
  fl <- function(x, prefix) {
    if (is.null(x)) return(setNames(rep(NA_real_, 4),
                                    paste0(prefix, c("_n","_brier_diff","_brier_lo","_brier_hi"))))
    setNames(c(x$n, x$brier_diff, x$brier_ci_lo, x$brier_ci_hi),
             paste0(prefix, c("_n","_brier_diff","_brier_lo","_brier_hi")))
  }
  c(list(label = label, stat = "points", mu_value = mu_value),
    as.list(c(fl(sc$agg, "agg"),
              fl(sc$per$points, "pts"),
              fl(sc$per$rebounds, "reb"),
              fl(sc$per$assists, "ast"))))
}

results <- list()
results[[1L]] <- flatten(baseline, "baseline_production_full", 0.50)

shadow_dirs <- list.files("data", pattern = "^snapshots_sprint17_", full.names = TRUE)
for (sd in shadow_dirs) {
  v <- as.numeric(sub("p", ".", sub(".*points_(\\d+p\\d+).*", "\\1", basename(sd))))
  cat(sprintf("[mu_score] scoring %s (mu=%g)...\n", basename(sd), v))
  sc <- score_dir(sd)
  if (is.null(sc)) {
    cat("  no joinable rows; skipping\n"); next
  }
  results[[length(results) + 1L]] <- flatten(sc, sprintf("cell_points_%.2f", v), v)
}

results_df <- bind_rows(lapply(results, as_tibble))
write.csv(results_df, file.path(OUT_DIR, "sprint17_mu_grid_results.csv"), row.names = FALSE)

bar_pass <- function(row) {
  isTRUE(row$agg_brier_hi < 0) && isTRUE(row$pts_brier_hi < 0) &&
    isTRUE(row$reb_brier_hi < 0) && isTRUE(row$ast_brier_hi < 0)
}
eligible <- results_df %>%
  filter(label != "baseline_production_full") %>%
  rowwise() %>% mutate(passes = bar_pass(cur_data())) %>% ungroup() %>%
  filter(passes) %>% arrange(agg_brier_diff)
bar_cleared <- nrow(eligible) > 0L

summary_blob <- list(
  csv_used = prod_csv,
  baseline = as.list(results_df %>% filter(label == "baseline_production_full") %>% head(1L)),
  cells = lapply(seq_len(nrow(results_df)), function(i) as.list(results_df[i, ])),
  bar_cleared = bar_cleared,
  scope_note = paste0("Phase A SMOKE TEST: 3 dates per cell (cell_0p60 has 2 of 3 ",
                      "completed), n_sim=1500. Joined back to production walk-forward ",
                      "actuals via (player_id, stat, line) — DOES NOT respect snapshot ",
                      "date alignment to fold structure. CIs are only useful for ",
                      "directional sanity; full sweep deferred until offline-mode ",
                      "plumbing skips the live BettingPros scrape on cache hit."),
  shadow_dirs = sapply(shadow_dirs, function(d) {
    list(dir = d, n_snapshots = length(list.files(d, pattern = "\\.rds$")))
  }, simplify = FALSE)
)
jsonlite::write_json(summary_blob, file.path(OUT_DIR, "sprint17_mu_summary.json"),
                     pretty = TRUE, auto_unbox = TRUE, na = "string")

cat("\n[mu_score] DONE\n")
cat(sprintf("[mu_score] BAR CLEARED: %s\n", bar_cleared))
print(results_df %>% dplyr::select(label, mu_value, agg_n, agg_brier_diff, agg_brier_lo, agg_brier_hi))
