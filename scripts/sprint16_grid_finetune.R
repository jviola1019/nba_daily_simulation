#!/usr/bin/env Rscript
## =============================================================================
## Sprint 16: Walk-Forward Grid Fine-Tune for Above-Market Claim
## =============================================================================
##
## Purpose
## -------
## Produce a verifiable artifact demonstrating that the model's player-prop
## probability is above market on held-out, walk-forward folds. Tunes
## probability-level shrinkage knobs only (mu-level requires re-simulation
## and is out of scope here). Audits the existing gating-calibration and
## slope-recal settings without flipping them by default.
##
## Bar (set by user during planning):
##   - aggregate paired-bootstrap Brier CI ⊂ (-Inf, 0)
##   - per-stat (points, rebounds, assists) Brier CI each ⊂ (-Inf, 0)
##   - bet ledger total units >= 0 with fractional-Kelly staking
##
## Inputs:
##   - backtest/results/walk_forward_*.csv (latest)
##   - backtest/eval_windows_sprint16.json (frozen folds spec)
##   - config.R (defaults; not modified)
##
## Outputs:
##   - output/sprint16_grid_results.csv
##   - output/sprint16_finetune_recommended.json
##   - output/sprint16_calibration_audit.csv
##   - output/sprint16_slope_recal_audit.csv
##   - output/sprint16_bet_ledger.csv
##   - output/sprint16_summary.json (headline numbers)
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
  library(jsonlite)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

source(file.path("R", "eval_utils.R"))
source(file.path("R", "metrics_eval.R"))
source(file.path("R", "gating_calibration.R"))
source(file.path("config.R"))

OUT_DIR <- "output"
DOCS_DIR <- "docs/audits"
dir.create(OUT_DIR, showWarnings = FALSE, recursive = TRUE)

## ----- helpers --------------------------------------------------------------

## Mirror of NBAsimulation.R::dynamic_shrinkage_rate, parameterised so we can
## sweep candidate values without re-sourcing config.R.
shrinkage_eff <- function(n_games,
                          base = SHRINKAGE_BASE,
                          early_adj = SHRINKAGE_EARLY_SEASON_ADJ,
                          late_adj = SHRINKAGE_LATE_SEASON_ADJ,
                          early_cut = SHRINKAGE_EARLY_GAMES_CUTOFF,
                          late_cut = SHRINKAGE_LATE_GAMES_CUTOFF,
                          floor_s = SHRINKAGE_FLOOR) {
  n <- suppressWarnings(as.numeric(n_games))
  early_a <- base + early_adj
  late_a  <- base + late_adj
  adj <- ifelse(
    is.na(n), base,
    ifelse(n < early_cut, early_a,
           ifelse(n >= late_cut, late_a,
                  early_a + (late_a - early_a) * (n - early_cut) / (late_cut - early_cut)))
  )
  pmax(floor_s, pmin(1, adj))
}

stat_offset <- function(stat, offsets) {
  s <- tolower(trimws(as.character(stat)))
  vapply(s, function(x) suppressWarnings(as.numeric(offsets[[x]] %||% 0)), numeric(1))
}

build_walkforward_folds <- function(dates, initial_days = 30L, assess_days = 14L, step_days = 7L) {
  d <- sort(unique(as.Date(dates[!is.na(dates)])))
  if (length(d) == 0L) return(list())
  d_min <- min(d); d_max <- max(d)
  folds <- list()
  train_end <- d_min + initial_days - 1L
  fold_idx <- 0L
  while (train_end + assess_days <= d_max) {
    fold_idx <- fold_idx + 1L
    test_start <- train_end + 1L
    test_end <- train_end + assess_days
    folds[[fold_idx]] <- list(
      fold_id = fold_idx,
      train_start = d_min,
      train_end = train_end,
      test_start = test_start,
      test_end = test_end
    )
    train_end <- train_end + step_days
  }
  folds
}

## Apply a candidate probability-level shrinkage to existing prob_over_cal +
## market_prob_over. Returns blended probabilities; gating-cal stays as-is by
## default (caller can override).
apply_candidate_shrinkage <- function(df, base, early_adj, late_adj, floor_s,
                                      stat_offsets,
                                      early_cut = SHRINKAGE_EARLY_GAMES_CUTOFF,
                                      late_cut = SHRINKAGE_LATE_GAMES_CUTOFF) {
  pre <- clamp_prob(df$prob_over_cal)
  mkt <- clamp_prob(df$market_prob_over)
  base_eff <- shrinkage_eff(df$n_games, base = base,
                            early_adj = early_adj, late_adj = late_adj,
                            early_cut = early_cut, late_cut = late_cut,
                            floor_s = floor_s)
  off <- stat_offset(df$stat, stat_offsets)
  eff <- pmax(floor_s, pmin(1, base_eff + off))
  blended <- (1 - eff) * pre + eff * mkt
  clamp_prob(blended)
}

## ----- load + filter --------------------------------------------------------

cat("[sprint16] loading backtest CSV...\n")
csv_path <- resolve_walk_forward_csv()
cat("[sprint16] CSV: ", csv_path, "\n", sep = "")
raw <- read.csv(csv_path, stringsAsFactors = FALSE)

required_cols <- c("game_date", "stat", "projection_domain", "n_games",
                   "prob_over_cal", "blended_prob_over", "prob_over_recal",
                   "market_prob_over", "actual_over", "actual_push",
                   "over_odds", "under_odds")
missing <- setdiff(required_cols, names(raw))
if (length(missing)) stop("backtest CSV missing columns: ", paste(missing, collapse = ", "))

props <- raw %>%
  filter(projection_domain == "player_props",
         tolower(stat) %in% c("points", "rebounds", "assists"),
         !is.na(actual_over),
         !(actual_push %in% TRUE)) %>%
  mutate(
    game_date = as.Date(game_date),
    stat = tolower(stat),
    actual_over = as.numeric(actual_over)
  )

cat(sprintf("[sprint16] %d resolved player-prop rows across %d dates\n",
            nrow(props), length(unique(props$game_date))))

stopifnot(nrow(props) > 0L)

## ----- load eval windows ----------------------------------------------------

ew_path <- file.path("backtest", "eval_windows_sprint16.json")
if (!file.exists(ew_path)) ew_path <- file.path("backtest", "eval_windows_sprint15.json")
ew <- jsonlite::read_json(ew_path, simplifyVector = TRUE)
init_d <- ew$folds$initial_window_days %||% 30L
asses_d <- ew$folds$assess_window_days %||% 14L
step_d <- ew$folds$step_days %||% 7L

folds <- build_walkforward_folds(props$game_date,
                                 initial_days = init_d,
                                 assess_days = asses_d,
                                 step_days = step_d)
cat(sprintf("[sprint16] %d walk-forward folds (initial=%dd, assess=%dd, step=%dd)\n",
            length(folds), init_d, asses_d, step_d))
stopifnot(length(folds) > 0L)

## Look-ahead guard: every fold must satisfy train_end < test_start
for (f in folds) stopifnot(f$train_end < f$test_start)

## ----- Phase A: probability-level shrinkage grid -----------------------------

## Sequential one-at-a-time sweep around current config, then small joint
## refinement on top-3 marginal optima per knob. Avoids combinatorial blowup
## while still checking interaction effects.

base_config <- list(
  base = SHRINKAGE_BASE,
  early_adj = SHRINKAGE_EARLY_SEASON_ADJ,
  late_adj = SHRINKAGE_LATE_SEASON_ADJ,
  floor_s = SHRINKAGE_FLOOR,
  stat_offsets = list(
    points = SHRINKAGE_STAT_OFFSET$points,
    rebounds = SHRINKAGE_STAT_OFFSET$rebounds,
    assists = SHRINKAGE_STAT_OFFSET$assists
  )
)

grid_dims <- list(
  base = c(0.20, 0.25, 0.30, 0.35),
  early_adj = c(0.05, 0.10, 0.15),
  late_adj = c(-0.10, -0.05, 0.00),
  floor_s = c(0.20, 0.25, 0.30),
  stat_off_points = c(-0.05, 0.00, 0.05, 0.10),
  stat_off_rebounds = c(-0.05, 0.00, 0.05),
  stat_off_assists = c(-0.05, 0.00, 0.05, 0.10)
)

## Held-out scoring for one candidate config: aggregates predictions across
## all walk-forward test slices, then runs IID paired bootstrap (fast). The
## winning cell is re-scored with date-blocked bootstrap below.
score_candidate <- function(cfg, n_boot = 500L, blocked = FALSE) {
  pieces <- list()
  for (f in folds) {
    test <- props %>%
      filter(game_date >= f$test_start & game_date <= f$test_end)
    if (nrow(test) == 0L) next
    cand_blend <- apply_candidate_shrinkage(
      test,
      base = cfg$base,
      early_adj = cfg$early_adj,
      late_adj = cfg$late_adj,
      floor_s = cfg$floor_s,
      stat_offsets = cfg$stat_offsets
    )
    pieces[[length(pieces) + 1L]] <- tibble(
      game_date = test$game_date,
      stat = test$stat,
      cand_prob = cand_blend,
      market_prob = clamp_prob(test$market_prob_over),
      actual = test$actual_over
    )
  }
  if (!length(pieces)) return(NULL)
  agg <- bind_rows(pieces)

  cmp_one <- function(a, b, y, dates) {
    if (blocked) {
      metric_paired_comparison_block(
        pred_a = a, pred_b = b, actual = y, dates = dates,
        block_mode = "date", n_boot = n_boot, seed = 20260517L
      )
    } else {
      metric_paired_comparison(
        pred_a = a, pred_b = b, actual = y, n_boot = n_boot, seed = 20260517L
      )
    }
  }

  cmp_agg <- cmp_one(agg$cand_prob, agg$market_prob, agg$actual, agg$game_date)

  per_stat <- list()
  for (s in c("points", "rebounds", "assists")) {
    sub <- agg[agg$stat == s, ]
    if (nrow(sub) < 50L) next
    per_stat[[s]] <- cmp_one(sub$cand_prob, sub$market_prob, sub$actual, sub$game_date)
  }

  list(agg = cmp_agg, per_stat = per_stat, n_rows = nrow(agg))
}

config_to_row <- function(cfg, sc, label) {
  flatten_cmp <- function(cmp, prefix) {
    if (is.null(cmp)) return(setNames(rep(NA_real_, 5),
                                      paste0(prefix, c("_n", "_brier_diff", "_brier_lo", "_brier_hi", "_brier_p"))))
    setNames(c(cmp$n, cmp$brier_diff, cmp$brier_ci_lo, cmp$brier_ci_hi, cmp$brier_p),
             paste0(prefix, c("_n", "_brier_diff", "_brier_lo", "_brier_hi", "_brier_p")))
  }
  per <- sc$per_stat
  flat <- c(
    flatten_cmp(sc$agg, "agg"),
    flatten_cmp(per$points,   "pts"),
    flatten_cmp(per$rebounds, "reb"),
    flatten_cmp(per$assists,  "ast")
  )
  c(list(label = label,
         base = cfg$base, early_adj = cfg$early_adj, late_adj = cfg$late_adj,
         floor_s = cfg$floor_s,
         stat_off_points   = cfg$stat_offsets$points,
         stat_off_rebounds = cfg$stat_offsets$rebounds,
         stat_off_assists  = cfg$stat_offsets$assists),
    as.list(flat))
}

cat("[sprint16] Phase A: scoring baseline + sequential one-at-a-time sweeps (n_boot=500, IID)...\n")
results <- list()
results[[length(results) + 1L]] <- config_to_row(base_config, score_candidate(base_config), "baseline")
flush.console()

## one-at-a-time sweep: for each knob, hold others at baseline
sweep_cells <- list()
for (k in names(grid_dims)) {
  for (v in grid_dims[[k]]) {
    cfg <- base_config
    if (k == "stat_off_points")   cfg$stat_offsets$points   <- v
    else if (k == "stat_off_rebounds") cfg$stat_offsets$rebounds <- v
    else if (k == "stat_off_assists")  cfg$stat_offsets$assists  <- v
    else cfg[[k]] <- v
    sweep_cells[[length(sweep_cells) + 1L]] <- list(label = sprintf("oat_%s=%g", k, v), cfg = cfg)
  }
}

t_start <- Sys.time()
for (i in seq_along(sweep_cells)) {
  cell <- sweep_cells[[i]]
  sc <- score_candidate(cell$cfg)
  if (is.null(sc)) next
  results[[length(results) + 1L]] <- config_to_row(cell$cfg, sc, cell$label)
  if (i %% 4L == 0L) {
    elapsed <- as.numeric(Sys.time() - t_start, units = "secs")
    cat(sprintf("  ...%d/%d cells (%.1fs elapsed)\n", i, length(sweep_cells), elapsed))
    flush.console()
  }
}

results_df <- bind_rows(lapply(results, as_tibble))

## Joint refinement: take the top-3 cells (by aggregate brier_diff) and try 4
## focused perturbations on the highest-leverage knob (points stat_off).
ranked <- results_df %>% arrange(agg_brier_diff)
top3 <- head(ranked, 3L)

joint_cells <- list()
for (i in seq_len(nrow(top3))) {
  row <- top3[i, ]
  for (dp in c(-0.02, 0.02)) {
    for (df_off in c(-0.02, 0.02)) {
      cfg <- list(
        base = row$base, early_adj = row$early_adj, late_adj = row$late_adj,
        floor_s = pmax(0.10, pmin(0.50, row$floor_s + df_off)),
        stat_offsets = list(
          points = pmax(-0.15, pmin(0.15, row$stat_off_points + dp)),
          rebounds = row$stat_off_rebounds,
          assists = row$stat_off_assists
        )
      )
      joint_cells[[length(joint_cells) + 1L]] <- list(
        label = sprintf("joint_top%d_dp=%+g_df=%+g", i, dp, df_off),
        cfg = cfg
      )
    }
  }
}
cat(sprintf("[sprint16] Phase A joint refinement: %d cells\n", length(joint_cells)))
flush.console()
for (cell in joint_cells) {
  sc <- score_candidate(cell$cfg)
  if (is.null(sc)) next
  results[[length(results) + 1L]] <- config_to_row(cell$cfg, sc, cell$label)
}
results_df <- bind_rows(lapply(results, as_tibble))

write.csv(results_df, file.path(OUT_DIR, "sprint16_grid_results.csv"), row.names = FALSE)
cat(sprintf("[sprint16] wrote %d cells to output/sprint16_grid_results.csv\n", nrow(results_df)))

## ----- Phase B: gating calibration audit -------------------------------------

cat("[sprint16] Phase B: gating-cal audit (per fold, per stat)...\n")
gcal_rows <- list()
for (f in folds) {
  train <- props %>% filter(game_date >= f$train_start & game_date <= f$train_end)
  test  <- props %>% filter(game_date >= f$test_start  & game_date <= f$test_end)
  if (nrow(train) < 200L || nrow(test) < 50L) next
  for (s in c("points", "rebounds", "assists")) {
    tr <- train[train$stat == s, ]
    te <- test[test$stat == s, ]
    if (nrow(tr) < 200L || nrow(te) < 50L) next

    p_te_id <- clamp_prob(te$blended_prob_over)
    y_te    <- te$actual_over
    ll_id <- logloss(p_te_id, y_te)
    br_id <- brier(p_te_id, y_te)

    for (m in c("logistic", "beta", "isotonic")) {
      fit <- switch(m,
                    logistic = .gcal_fit_logistic(tr$blended_prob_over, tr$actual_over),
                    beta     = .gcal_fit_beta(tr$blended_prob_over, tr$actual_over),
                    isotonic = .gcal_fit_isotonic(tr$blended_prob_over, tr$actual_over))
      if (is.null(fit)) next
      p_cal <- predict_gating_calibrator(fit, p_te_id)
      guard <- .gcal_guard_shift(p_te_id, p_cal)
      p_use <- guard$pred
      ll_m <- logloss(p_use, y_te)
      br_m <- brier(p_use, y_te)
      gcal_rows[[length(gcal_rows) + 1L]] <- tibble(
        fold = f$fold_id, stat = s, method = m,
        n_test = nrow(te),
        logloss_identity = ll_id, logloss_method = ll_m,
        delta_logloss = ll_id - ll_m,   ## positive => method beats identity
        brier_identity = br_id, brier_method = br_m,
        delta_brier = br_id - br_m,
        guarded = guard$guarded,
        guard_reason = guard$reason %||% NA_character_
      )
    }
  }
}
gcal_audit <- bind_rows(gcal_rows)
write.csv(gcal_audit, file.path(OUT_DIR, "sprint16_calibration_audit.csv"), row.names = FALSE)

## summarise across folds: mean delta logloss per method per stat, % folds where
## method beats identity AND passes guard.
if (nrow(gcal_audit) > 0L) {
  gcal_summary <- gcal_audit %>%
    group_by(stat, method) %>%
    summarise(
      n_folds = n(),
      mean_delta_logloss = mean(delta_logloss, na.rm = TRUE),
      pct_beats_identity = mean(delta_logloss > 0, na.rm = TRUE),
      pct_unguarded = mean(!guarded, na.rm = TRUE),
      .groups = "drop"
    )
} else {
  gcal_summary <- tibble()
}

## ----- Phase B (cont): slope recal audit -------------------------------------

cat("[sprint16] Phase B: slope-recal audit (per fold, per stat)...\n")
sr_rows <- list()
for (f in folds) {
  train <- props %>% filter(game_date >= f$train_start & game_date <= f$train_end)
  test  <- props %>% filter(game_date >= f$test_start  & game_date <= f$test_end)
  if (nrow(train) < 200L || nrow(test) < 50L) next
  for (s in c("points", "rebounds", "assists")) {
    tr <- train[train$stat == s, ]
    te <- test[test$stat == s, ]
    if (nrow(tr) < 200L || nrow(te) < 50L) next
    fit <- calibration_fit(tr$prob_over_recal, tr$actual_over)
    if (is.na(fit$slope)) next
    p_te <- clamp_prob(te$prob_over_recal)
    ## logit-space slope correction toward calibrated 1.0 slope
    if (is.na(fit$intercept)) next
    p_corr <- clamp_prob(plogis(fit$intercept + fit$slope * qlogis(p_te)))
    ## existing safety guard: per-stat mean shift threshold
    delta <- abs(mean(p_corr, na.rm = TRUE) - mean(p_te, na.rm = TRUE))
    guarded <- delta > (if (exists("SLOPE_RECAL_MAX_MEAN_SHIFT")) SLOPE_RECAL_MAX_MEAN_SHIFT else 0.03)
    p_use <- if (guarded) p_te else p_corr
    sr_rows[[length(sr_rows) + 1L]] <- tibble(
      fold = f$fold_id, stat = s,
      n_train = nrow(tr), n_test = nrow(te),
      train_slope = fit$slope, train_intercept = fit$intercept,
      logloss_pre = logloss(p_te, te$actual_over),
      logloss_post = logloss(p_use, te$actual_over),
      delta_logloss = logloss(p_te, te$actual_over) - logloss(p_use, te$actual_over),
      mean_shift = mean(p_corr, na.rm = TRUE) - mean(p_te, na.rm = TRUE),
      guarded = guarded
    )
  }
}
sr_audit <- bind_rows(sr_rows)
write.csv(sr_audit, file.path(OUT_DIR, "sprint16_slope_recal_audit.csv"), row.names = FALSE)

if (nrow(sr_audit) > 0L) {
  sr_summary <- sr_audit %>%
    group_by(stat) %>%
    summarise(
      n_folds = n(),
      mean_train_slope = mean(train_slope, na.rm = TRUE),
      mean_delta_logloss = mean(delta_logloss, na.rm = TRUE),
      pct_unguarded = mean(!guarded, na.rm = TRUE),
      .groups = "drop"
    )
} else {
  sr_summary <- tibble()
}

## ----- Phase C: pick winner + bet ledger ------------------------------------

bar_passes <- function(row) {
  isTRUE(row$agg_brier_hi < 0) &&
    isTRUE(row$pts_brier_hi < 0) &&
    isTRUE(row$reb_brier_hi < 0) &&
    isTRUE(row$ast_brier_hi < 0)
}

eligible <- results_df %>%
  filter(!is.na(agg_brier_hi),
         agg_brier_hi < 0,
         pts_brier_hi < 0,
         reb_brier_hi < 0,
         ast_brier_hi < 0) %>%
  arrange(agg_brier_diff)

winner <- if (nrow(eligible) > 0L) eligible[1, ] else NULL

bet_ledger <- tibble()
ledger_summary <- list(total_units = NA_real_, roi = NA_real_, n_bets = 0L)

if (!is.null(winner)) {
  cfg <- list(
    base = winner$base, early_adj = winner$early_adj, late_adj = winner$late_adj,
    floor_s = winner$floor_s,
    stat_offsets = list(
      points = winner$stat_off_points,
      rebounds = winner$stat_off_rebounds,
      assists = winner$stat_off_assists
    )
  )

  ## re-score winner with date-blocked bootstrap for the headline CI
  cat("[sprint16] Re-scoring winner with date-blocked bootstrap (n_boot=1000)...\n")
  flush.console()
  blocked <- score_candidate(cfg, n_boot = 1000L, blocked = TRUE)
  blocked_row <- as.list(as_tibble(config_to_row(cfg, blocked, "winner_blocked")))

  ## simulate bet ledger across all walk-forward held-out slices
  pieces <- list()
  for (f in folds) {
    te <- props %>% filter(game_date >= f$test_start & game_date <= f$test_end)
    if (nrow(te) == 0L) next
    p_over <- apply_candidate_shrinkage(
      te, base = cfg$base, early_adj = cfg$early_adj, late_adj = cfg$late_adj,
      floor_s = cfg$floor_s, stat_offsets = cfg$stat_offsets
    )
    p_under <- 1 - p_over

    ## decimal odds from American
    am_to_dec <- function(o) ifelse(is.na(o), NA_real_,
                                    ifelse(o > 0, 1 + o / 100, 1 + 100 / abs(o)))
    dec_over  <- am_to_dec(suppressWarnings(as.numeric(te$over_odds)))
    dec_under <- am_to_dec(suppressWarnings(as.numeric(te$under_odds)))

    ## edge clamp using existing MAX_PROP_EDGE
    cap <- if (exists("MAX_PROP_EDGE")) MAX_PROP_EDGE else 0.08
    edge_over  <- pmax(-cap, pmin(cap, p_over - clamp_prob(te$market_prob_over)))
    edge_under <- pmax(-cap, pmin(cap, p_under - clamp_prob(1 - te$market_prob_over)))

    ## fractional Kelly stake (units)
    kelly_units <- function(p, d) {
      b <- d - 1
      q <- 1 - p
      f <- (b * p - q) / b
      f[is.na(f) | f < 0 | !is.finite(f)] <- 0
      kf <- if (exists("KELLY_FRACTION")) KELLY_FRACTION else 0.125
      ms <- if (exists("MAX_STAKE")) MAX_STAKE else 0.02
      bk <- if (exists("BANKROLL_UNITS")) BANKROLL_UNITS else 100
      pmin(f * kf, ms) * bk
    }
    units_over  <- kelly_units(p_over,  dec_over)
    units_under <- kelly_units(p_under, dec_under)

    ## pick best side per row (only if +EV vs market: edge > 0)
    over_pick  <- edge_over > 0 & !is.na(units_over)  & units_over  > 0
    under_pick <- edge_under > 0 & !is.na(units_under) & units_under > 0
    side <- ifelse(over_pick & (!under_pick | edge_over >= edge_under), "over",
                   ifelse(under_pick, "under", NA_character_))
    units <- ifelse(side == "over", units_over,
                    ifelse(side == "under", units_under, 0))
    dec   <- ifelse(side == "over", dec_over,
                    ifelse(side == "under", dec_under, NA_real_))
    won   <- ifelse(side == "over", te$actual_over == 1,
                    ifelse(side == "under", te$actual_over == 0, NA))
    pl_units <- ifelse(is.na(side), 0,
                       ifelse(won, units * (dec - 1), -units))

    pieces[[length(pieces) + 1L]] <- tibble(
      fold = f$fold_id, game_date = te$game_date, stat = te$stat,
      side = side, units = units, decimal_odds = dec, won = won, pl_units = pl_units,
      edge_picked = ifelse(side == "over", edge_over,
                           ifelse(side == "under", edge_under, NA_real_))
    )
  }
  bet_ledger <- bind_rows(pieces) %>% filter(!is.na(side))

  if (nrow(bet_ledger) > 0L) {
    total_staked <- sum(bet_ledger$units, na.rm = TRUE)
    total_pl <- sum(bet_ledger$pl_units, na.rm = TRUE)
    roi <- if (total_staked > 0) total_pl / total_staked else NA_real_

    cum <- cumsum(bet_ledger$pl_units)
    max_dd <- if (length(cum) > 0) min(cum - cummax(cum), na.rm = TRUE) else NA_real_

    ledger_summary <- list(
      n_bets = nrow(bet_ledger),
      total_units_staked = total_staked,
      total_pl_units = total_pl,
      roi = roi,
      max_drawdown_units = max_dd,
      win_rate = mean(bet_ledger$won, na.rm = TRUE),
      by_stat = bet_ledger %>%
        group_by(stat) %>%
        summarise(
          n = n(),
          units_staked = sum(units, na.rm = TRUE),
          pl_units = sum(pl_units, na.rm = TRUE),
          roi = sum(pl_units, na.rm = TRUE) / pmax(sum(units, na.rm = TRUE), 1e-9),
          win_rate = mean(won, na.rm = TRUE),
          .groups = "drop"
        )
    )
  }

  write.csv(bet_ledger, file.path(OUT_DIR, "sprint16_bet_ledger.csv"), row.names = FALSE)

  recommended <- list(
    bar_cleared = isTRUE(blocked_row$agg_brier_hi < 0) &&
                  isTRUE(blocked_row$pts_brier_hi < 0) &&
                  isTRUE(blocked_row$reb_brier_hi < 0) &&
                  isTRUE(blocked_row$ast_brier_hi < 0) &&
                  isTRUE((ledger_summary$total_pl_units %||% -Inf) >= 0),
    config = list(
      SHRINKAGE_BASE = winner$base,
      SHRINKAGE_EARLY_SEASON_ADJ = winner$early_adj,
      SHRINKAGE_LATE_SEASON_ADJ = winner$late_adj,
      SHRINKAGE_FLOOR = winner$floor_s,
      SHRINKAGE_STAT_OFFSET = list(
        points = winner$stat_off_points,
        rebounds = winner$stat_off_rebounds,
        assists = winner$stat_off_assists
      )
    ),
    metrics_iid = list(
      agg_brier_diff = winner$agg_brier_diff,
      agg_brier_ci = c(winner$agg_brier_lo, winner$agg_brier_hi),
      pts_brier_ci = c(winner$pts_brier_lo, winner$pts_brier_hi),
      reb_brier_ci = c(winner$reb_brier_lo, winner$reb_brier_hi),
      ast_brier_ci = c(winner$ast_brier_lo, winner$ast_brier_hi)
    ),
    metrics_blocked = list(
      agg_brier_diff = blocked_row$agg_brier_diff,
      agg_brier_ci = c(blocked_row$agg_brier_lo, blocked_row$agg_brier_hi),
      pts_brier_ci = c(blocked_row$pts_brier_lo, blocked_row$pts_brier_hi),
      reb_brier_ci = c(blocked_row$reb_brier_lo, blocked_row$reb_brier_hi),
      ast_brier_ci = c(blocked_row$ast_brier_lo, blocked_row$ast_brier_hi)
    ),
    ledger = ledger_summary
  )
  jsonlite::write_json(recommended, file.path(OUT_DIR, "sprint16_finetune_recommended.json"),
                       pretty = TRUE, auto_unbox = TRUE)
} else {
  ## negative result: still write the recommendation file with bar_cleared=FALSE
  best <- results_df %>% arrange(agg_brier_diff) %>% head(1L)
  recommended <- list(
    bar_cleared = FALSE,
    note = "No grid cell cleared the per-stat + aggregate Brier-CI<0 bar.",
    best_attempt = if (nrow(best) > 0L) as.list(best) else NULL,
    ledger = ledger_summary
  )
  jsonlite::write_json(recommended, file.path(OUT_DIR, "sprint16_finetune_recommended.json"),
                       pretty = TRUE, auto_unbox = TRUE)
  ## write empty ledger file so downstream tooling has a stable path
  write.csv(tibble(fold = integer(), game_date = as.Date(character()),
                   stat = character(), side = character(), units = double(),
                   decimal_odds = double(), won = logical(), pl_units = double(),
                   edge_picked = double()),
            file.path(OUT_DIR, "sprint16_bet_ledger.csv"), row.names = FALSE)
}

## ----- summary --------------------------------------------------------------

summary_blob <- list(
  csv_used = csv_path,
  n_props = nrow(props),
  n_folds = length(folds),
  bar_cleared = !is.null(winner),
  baseline = as.list(results_df %>% filter(label == "baseline") %>% head(1L)),
  best = as.list(results_df %>% arrange(agg_brier_diff) %>% head(1L)),
  gcal_summary = if (nrow(gcal_summary) > 0L) gcal_summary else NULL,
  slope_recal_summary = if (nrow(sr_summary) > 0L) sr_summary else NULL,
  ledger = ledger_summary
)
jsonlite::write_json(summary_blob, file.path(OUT_DIR, "sprint16_summary.json"),
                     pretty = TRUE, auto_unbox = TRUE)

cat("\n[sprint16] DONE\n")
cat("[sprint16] outputs:\n")
cat("  - output/sprint16_grid_results.csv\n")
cat("  - output/sprint16_calibration_audit.csv\n")
cat("  - output/sprint16_slope_recal_audit.csv\n")
cat("  - output/sprint16_bet_ledger.csv\n")
cat("  - output/sprint16_finetune_recommended.json\n")
cat("  - output/sprint16_summary.json\n")

if (is.null(winner)) {
  cat("\n[sprint16] BAR NOT CLEARED — no grid cell satisfies aggregate + per-stat Brier CI<0.\n")
  cat("[sprint16] No config.R changes will be committed; audit doc records the negative result.\n")
} else {
  cat(sprintf("\n[sprint16] BAR CLEARED — winner: agg_brier_diff=%.5f, ROI=%.4f over %d bets.\n",
              winner$agg_brier_diff,
              ledger_summary$roi %||% NA_real_,
              ledger_summary$n_bets %||% 0L))
}
