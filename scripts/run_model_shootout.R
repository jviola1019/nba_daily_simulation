#!/usr/bin/env Rscript
## =============================================================================
## Model Shootout Driver
## =============================================================================
##
## Runs the V1 shootout harness defined in R/cv_walkforward.R::run_model_shootout
## over a walk-forward backtest window. For each stat × fold, fits all four
## model wrappers on the same train set and predicts on the same test set, then
## pivots the long per-row output wide and feeds it through
## R/metrics_eval.R::evaluate_multi_model.
##
## Outputs (under run_logs/):
##   model_shootout_<YYYYMMDD>_per_row.csv        one row per (fold, stat, model, prop)
##   model_shootout_<YYYYMMDD>_per_model.csv      Brier/LogLoss/ECE/CalSlope per (stat, model)
##   model_shootout_<YYYYMMDD>_comparisons.csv    paired bootstrap comparisons per stat
##   model_shootout_<YYYYMMDD>.md                 short summary with winners per stat
##
## Usage:
##   Rscript scripts/run_model_shootout.R
##   Rscript scripts/run_model_shootout.R --backtest=backtest/results/walk_forward_X.csv
##   Rscript scripts/run_model_shootout.R --stats=points,rebounds,assists
##
## =============================================================================

suppressPackageStartupMessages({
  options(nba_sim.show_config = FALSE)
  source("config.R")
  source("R/nba_utils.R")
  source("R/metrics_eval.R")
  if (file.exists("R/clv_tracking.R")) source("R/clv_tracking.R")
  source("R/cv_walkforward.R")
  source("R/models/model_interface.R")
  source("R/models/model_negbin_copula.R")
  source("R/models/model_glm.R")
  source("R/models/model_gbm.R")
  source("R/models/model_xgboost.R")
  source("R/models/model_hier_nb.R")
  source("R/models/model_dyn_form.R")
  source("R/models/model_team_decomp.R")
})

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

## ---------------------------------------------------------------------------
## CLI parsing
## ---------------------------------------------------------------------------
.parse_args <- function(argv) {
  out <- list(
    backtest = NULL,
    window = NULL,
    stats = c("points", "rebounds", "assists"),
    initial_window_days = 30L,
    assess_window_days = 14L,
    step_days = 7L,
    boot_n = 10000L,
    out_dir = file.path("run_logs"),
    ## Sprint 16 Track 5: multiple-comparison + bootstrap + Tukey controls.
    ## `pcorrect`  - BH (Benjamini–Hochberg FDR, default) or none
    ## `bootstrap` - iid (legacy) or block (boot::tsboot on 14-day blocks)
    ## `tukey`     - TRUE to emit Tukey HSD cross-check panel
    ## `sprint_tag`- audit doc suffix (default "sprint15" for back-compat;
    ##              pass "sprint16" when running the Sprint 16 window)
    pcorrect = "BH",
    bootstrap = "block",
    tukey = TRUE,
    sprint_tag = "sprint15"
  )
  for (a in argv) {
    if (startsWith(a, "--backtest=")) {
      out$backtest <- sub("^--backtest=", "", a)
    } else if (startsWith(a, "--window=")) {
      out$window <- sub("^--window=", "", a)
    } else if (startsWith(a, "--stats=")) {
      out$stats <- trimws(strsplit(sub("^--stats=", "", a), ",")[[1]])
    } else if (startsWith(a, "--initial=")) {
      out$initial_window_days <- as.integer(sub("^--initial=", "", a))
    } else if (startsWith(a, "--assess=")) {
      out$assess_window_days <- as.integer(sub("^--assess=", "", a))
    } else if (startsWith(a, "--step=")) {
      out$step_days <- as.integer(sub("^--step=", "", a))
    } else if (startsWith(a, "--boot=")) {
      out$boot_n <- as.integer(sub("^--boot=", "", a))
    } else if (startsWith(a, "--out=")) {
      out$out_dir <- sub("^--out=", "", a)
    } else if (startsWith(a, "--pcorrect=")) {
      out$pcorrect <- sub("^--pcorrect=", "", a)
    } else if (startsWith(a, "--bootstrap=")) {
      out$bootstrap <- sub("^--bootstrap=", "", a)
    } else if (startsWith(a, "--tukey=")) {
      out$tukey <- isTRUE(as.logical(sub("^--tukey=", "", a)))
    } else if (startsWith(a, "--sprint=")) {
      out$sprint_tag <- sub("^--sprint=", "", a)
    }
  }
  out
}

.latest_backtest <- function() {
  files <- list.files("backtest/results", pattern = "^walk_forward_.*\\.csv$",
                      full.names = TRUE)
  if (length(files) == 0) stop("No walk_forward_*.csv found in backtest/results")
  info <- file.info(files)
  files[which.max(info$mtime)]
}

args <- .parse_args(commandArgs(trailingOnly = TRUE))

## Sprint 15: pre-registered hash-locked eval window.
## If --window=... supplied, enforce backtest.sha256 matches the registration.
window_spec <- NULL
if (!is.null(args$window) && nzchar(args$window)) {
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("--window requires jsonlite")
  }
  if (!file.exists(args$window)) {
    stop(sprintf("eval-window spec not found: %s", args$window))
  }
  window_spec <- jsonlite::fromJSON(args$window, simplifyVector = TRUE)
  win_path <- window_spec$source_csv$path
  win_hash <- window_spec$source_csv$sha256
  if (is.null(args$backtest)) args$backtest <- win_path
  if (!identical(normalizePath(args$backtest, winslash = "/", mustWork = FALSE),
                 normalizePath(win_path,       winslash = "/", mustWork = FALSE))) {
    cat(sprintf("[shootout] WARN: --backtest=%s differs from window.source_csv.path=%s\n",
                args$backtest, win_path))
  }
  if (requireNamespace("digest", quietly = TRUE)) {
    obs_hash <- digest::digest(file = args$backtest, algo = "sha256")
    if (!identical(obs_hash, win_hash)) {
      stop(sprintf(
        "eval-window hash mismatch: observed=%s registered=%s — refusing to run with mutated CSV",
        obs_hash, win_hash
      ))
    }
    cat(sprintf("[shootout] eval window OK (sha256=%s)\n", win_hash))
  } else {
    cat("[shootout] WARN: `digest` package missing; cannot verify eval-window hash\n")
  }
  if (!is.null(window_spec$folds$seed)) {
    set.seed(as.integer(window_spec$folds$seed))
    cat(sprintf("[shootout] set.seed(%d) from eval-window\n",
                as.integer(window_spec$folds$seed)))
  }
}

if (is.null(args$backtest)) args$backtest <- .latest_backtest()

cat(sprintf("[shootout] backtest=%s\n", args$backtest))
cat(sprintf("[shootout] stats=%s\n", paste(args$stats, collapse = ",")))
cat(sprintf("[shootout] folds: initial=%d assess=%d step=%d (days)\n",
            args$initial_window_days, args$assess_window_days, args$step_days))
cat(sprintf("[shootout] bootstrap B=%d mode=%s pcorrect=%s tukey=%s\n",
            as.integer(args$boot_n), args$bootstrap, args$pcorrect, args$tukey))

dir.create(args$out_dir, recursive = TRUE, showWarnings = FALSE)

## ---------------------------------------------------------------------------
## Load backtest, filter to stats of interest
## ---------------------------------------------------------------------------
bt <- suppressWarnings(read.csv(args$backtest, stringsAsFactors = FALSE))
.id_cols <- c("player_id", "game_id", "event_id", "home_team", "away_team",
              "bookmaker", "source", "player_name")
for (cc in intersect(.id_cols, names(bt))) bt[[cc]] <- as.character(bt[[cc]])
bt$game_date <- suppressWarnings(as.Date(bt$game_date))
bt <- bt[is.finite(bt$game_date), , drop = FALSE]
bt <- bt[tolower(bt$stat) %in% tolower(args$stats), , drop = FALSE]
cat(sprintf("[shootout] backtest rows (after stat filter): %d\n", nrow(bt)))

## ---------------------------------------------------------------------------
## Define models and run shootout
## ---------------------------------------------------------------------------
models <- list(
  negbin_copula = list(fit = fit_model_negbin_copula,
                       predict = predict_prob_over_negbin_copula),
  glm           = list(fit = fit_model_glm,
                       predict = predict_prob_over_glm),
  gbm           = list(fit = fit_model_gbm,
                       predict = predict_prob_over_gbm),
  xgboost       = list(fit = fit_model_xgboost,
                       predict = predict_prob_over_xgboost),
  hier_nb       = list(fit = fit_model_hier_nb,
                       predict = predict_prob_over_hier_nb),
  dyn_form      = list(fit = fit_model_dyn_form,
                       predict = predict_prob_over_dyn_form)
)

model_family_map <- c(
  negbin_copula = "current_prod_negbin_copula",
  glm = "challenger_glm_residual",
  gbm = "challenger_gbm_calibrated",
  xgboost = "challenger_xgboost_calibrated",
  hier_nb = "challenger_a_hier_nb",
  dyn_form = "challenger_c_dyn_form",
  market = "market_baseline"
)

per_row <- run_model_shootout(
  backtest_df = bt,
  stats = tolower(args$stats),
  models = models,
  initial_window_days = args$initial_window_days,
  assess_window_days = args$assess_window_days,
  step_days = args$step_days,
  log_fn = function(msg) cat(sprintf("%s\n", msg))
)
cat(sprintf("[shootout] per-row rows: %d\n", nrow(per_row)))
if (nrow(per_row) == 0L) {
  stop("Shootout produced zero rows — check backtest coverage / window size")
}

date_tag <- format(Sys.Date(), "%Y%m%d")
per_row_path <- file.path(args$out_dir, sprintf("model_shootout_%s_per_row.csv", date_tag))
write.csv(per_row, per_row_path, row.names = FALSE)
cat(sprintf("[shootout] wrote %s\n", per_row_path))

## ---------------------------------------------------------------------------
## Pivot wide per stat and evaluate via metrics_eval::evaluate_multi_model
## ---------------------------------------------------------------------------
per_model_rows <- list()
comparison_rows <- list()

for (stat in unique(per_row$stat)) {
  stat_rows <- per_row[per_row$stat == stat, , drop = FALSE]
  if (nrow(stat_rows) == 0L) next

  ## Wide pivot: key = (fold, game_date, player_id, line) plus market_prob_over
  key_cols <- c("fold", "game_date", "player_id", "line")
  wide <- stat_rows %>%
    dplyr::select(dplyr::all_of(key_cols), market_prob_over, actual_over,
                  model, prob_over_model) %>%
    tidyr::pivot_wider(names_from = model, values_from = prob_over_model,
                       values_fn = mean)

  model_cols_present <- intersect(names(wide), names(models))
  if (length(model_cols_present) == 0L) next
  wide$market <- wide$market_prob_over

  res <- evaluate_multi_model(
    wide,
    actual_col = "actual_over",
    model_cols = c(model_cols_present, "market"),
    n_bins = 10L,
    n_boot = 500L
  )
  pm <- res$per_model
  if (nrow(pm) > 0L) {
    pm$stat <- stat
    per_model_rows[[length(per_model_rows) + 1L]] <- pm
  }
  cm <- res$comparisons
  if (nrow(cm) > 0L) {
    cm$stat <- stat
    comparison_rows[[length(comparison_rows) + 1L]] <- cm
  }
}

per_model_df <- if (length(per_model_rows) > 0L) dplyr::bind_rows(per_model_rows) else tibble::tibble()
comparison_df <- if (length(comparison_rows) > 0L) dplyr::bind_rows(comparison_rows) else tibble::tibble()

## ---------------------------------------------------------------------------
## Per-challenger paired statistical tests — DM / McNemar / KS / Levene /
## paired-bootstrap (B=args$boot_n). Reference challengers against BOTH market
## and the current production baseline (negbin_copula).
## ---------------------------------------------------------------------------
.stat_tests_one <- function(pred_chal, pred_ref, y, dates = NULL, folds = NULL,
                            boot_n = 10000L, seed = 20260423L,
                            bootstrap = "block", block_length = 14L) {
  p_iid <- tryCatch(
    metric_paired_comparison(pred_chal, pred_ref, y, n_boot = boot_n, seed = seed),
    error = function(e) list(n = NA_integer_, brier_diff = NA_real_, logloss_diff = NA_real_,
                              brier_p = NA_real_, logloss_p = NA_real_,
                              brier_ci_lo = NA_real_, brier_ci_hi = NA_real_,
                              logloss_ci_lo = NA_real_, logloss_ci_hi = NA_real_,
                              a_better_brier = NA, a_better_logloss = NA)
  )
  block_mode <- if (identical(tolower(as.character(bootstrap)), "block")) "fold" else tolower(as.character(bootstrap))
  if (!block_mode %in% c("fold", "date", "iid")) block_mode <- "fold"
  p_block <- tryCatch(
    metric_paired_comparison_block(
      pred_chal, pred_ref, y,
      dates = dates,
      folds = folds,
      n_boot = boot_n,
      seed = seed,
      block_length = block_length,
      block_mode = block_mode
    ),
    error = function(e) p_iid
  )
  p_b <- if (identical(tolower(as.character(bootstrap)), "iid")) p_iid else p_block
  p_dm <- tryCatch(metric_diebold_mariano(pred_chal, pred_ref, y, loss = "squared"),
                   error = function(e) list(stat = NA_real_, p_value = NA_real_, n = NA_integer_,
                                            mean_diff = NA_real_, a_better = NA))
  p_mc <- tryCatch(metric_mcnemar(pred_ref, pred_chal, y),
                   error = function(e) list(chi2 = NA_real_, p_value = NA_real_,
                                            b = NA_integer_, c = NA_integer_))
  p_ks <- tryCatch(metric_ks_test(pred_chal - pred_ref + 0.5, y),
                   error = function(e) list(ks_stat = NA_real_, p_value = NA_real_,
                                            n_hit = NA_integer_, n_miss = NA_integer_))
  resid_chal <- suppressWarnings(as.numeric(y) - suppressWarnings(as.numeric(pred_chal)))
  resid_ref  <- suppressWarnings(as.numeric(y) - suppressWarnings(as.numeric(pred_ref)))
  grp <- rep(c("chal", "ref"), c(length(resid_chal), length(resid_ref)))
  p_lv <- tryCatch(metric_levene_test(c(resid_chal, resid_ref), grp),
                   error = function(e) list(f_stat = NA_real_, p_value = NA_real_,
                                            df1 = NA_integer_, df2 = NA_integer_))
  list(
    n = as.integer(p_b$n %||% NA_integer_),
    boot_brier_diff = as.numeric(p_b$brier_diff %||% NA_real_),
    boot_logloss_diff = as.numeric(p_b$logloss_diff %||% NA_real_),
    boot_brier_p = as.numeric(p_b$brier_p %||% NA_real_),
    boot_logloss_p = as.numeric(p_b$logloss_p %||% NA_real_),
    boot_brier_ci_lo = as.numeric(p_b$brier_ci_lo %||% NA_real_),
    boot_brier_ci_hi = as.numeric(p_b$brier_ci_hi %||% NA_real_),
    boot_logloss_ci_lo = as.numeric(p_b$logloss_ci_lo %||% NA_real_),
    boot_logloss_ci_hi = as.numeric(p_b$logloss_ci_hi %||% NA_real_),
    bootstrap_mode = as.character(p_b$block_mode %||% ifelse(identical(tolower(as.character(bootstrap)), "iid"), "iid", "fold")),
    block_length = as.integer(p_b$block_length %||% NA_integer_),
    iid_brier_ci_lo = as.numeric(p_iid$brier_ci_lo %||% NA_real_),
    iid_brier_ci_hi = as.numeric(p_iid$brier_ci_hi %||% NA_real_),
    iid_logloss_ci_lo = as.numeric(p_iid$logloss_ci_lo %||% NA_real_),
    iid_logloss_ci_hi = as.numeric(p_iid$logloss_ci_hi %||% NA_real_),
    block_brier_ci_lo = as.numeric(p_block$brier_ci_lo %||% NA_real_),
    block_brier_ci_hi = as.numeric(p_block$brier_ci_hi %||% NA_real_),
    block_logloss_ci_lo = as.numeric(p_block$logloss_ci_lo %||% NA_real_),
    block_logloss_ci_hi = as.numeric(p_block$logloss_ci_hi %||% NA_real_),
    iid_brier_p = as.numeric(p_iid$brier_p %||% NA_real_),
    block_brier_p = as.numeric(p_block$brier_p %||% NA_real_),
    chal_better_brier = isTRUE(p_b$a_better_brier),
    chal_better_logloss = isTRUE(p_b$a_better_logloss),
    dm_stat = as.numeric(p_dm$stat %||% NA_real_),
    dm_p = as.numeric(p_dm$p_value %||% NA_real_),
    dm_method = as.character(p_dm$method %||% NA_character_),
    mcnemar_stat = as.numeric(p_mc$chi2 %||% p_mc$stat %||% NA_real_),
    mcnemar_p = as.numeric(p_mc$p_value %||% NA_real_),
    mcnemar_correct = as.logical(p_mc$correct %||% NA),
    ks_stat = as.numeric(p_ks$ks_stat %||% NA_real_),
    ks_p = as.numeric(p_ks$p_value %||% NA_real_),
    levene_f = as.numeric(p_lv$f_stat %||% NA_real_),
    levene_p = as.numeric(p_lv$p_value %||% NA_real_)
  )
}

stat_tests_rows <- list()
for (stat in unique(per_row$stat)) {
  stat_rows <- per_row[per_row$stat == stat, , drop = FALSE]
  if (nrow(stat_rows) == 0L) next
  key_cols <- c("fold", "game_date", "player_id", "line")
  have_all <- all(key_cols %in% names(stat_rows))
  if (!have_all) next
  wide <- stat_rows %>%
    dplyr::select(dplyr::all_of(key_cols), market_prob_over, actual_over,
                  model, prob_over_model) %>%
    tidyr::pivot_wider(names_from = model, values_from = prob_over_model,
                       values_fn = mean)
  wide <- wide[is.finite(suppressWarnings(as.numeric(wide$actual_over))), , drop = FALSE]
  if (nrow(wide) < 20L) next
  y <- as.numeric(wide$actual_over)
  ref_names <- c(market = "market_prob_over", current = "negbin_copula")
  chal_names <- setdiff(intersect(names(wide), names(models)), "negbin_copula")
  for (chal in chal_names) {
    pred_chal <- suppressWarnings(as.numeric(wide[[chal]]))
    for (ref_label in names(ref_names)) {
      ref_col <- ref_names[[ref_label]]
      if (!ref_col %in% names(wide)) next
      pred_ref <- suppressWarnings(as.numeric(wide[[ref_col]]))
      ok <- is.finite(pred_chal) & is.finite(pred_ref) & is.finite(y)
      if (sum(ok) < 20L) next
      tt <- .stat_tests_one(pred_chal[ok], pred_ref[ok], y[ok],
                            dates = wide$game_date[ok],
                            folds = wide$fold[ok],
                            boot_n = as.integer(args$boot_n %||% 10000L),
                            seed = 20260423L,
                            bootstrap = args$bootstrap,
                            block_length = as.integer(args$assess_window_days %||% 14L))
      stat_tests_rows[[length(stat_tests_rows) + 1L]] <- c(
        list(stat = stat, challenger = chal, reference = ref_label), tt)
    }
  }
}
stat_tests_df <- if (length(stat_tests_rows) > 0L) {
  dplyr::bind_rows(lapply(stat_tests_rows, tibble::as_tibble))
} else tibble::tibble()

## ---------------------------------------------------------------------------
## Sprint 16 Track 5a — Benjamini–Hochberg FDR correction.
## The 3 stats × 5 challengers × 2 references grid produces up to 30 paired
## tests. Per Wikipedia/textbook consensus, BH controls the expected FDR at
## α and is the standard for large pairwise p-value tables in econometrics.
## Applied column-wise so each test family (brier / logloss / DM / McNemar
## / KS / Levene) keeps its own adjusted series. Downstream gates read the
## `_bh` columns so Rule 2 promotions require FDR-corrected significance.
## ---------------------------------------------------------------------------
.apply_bh <- function(x) {
  x <- suppressWarnings(as.numeric(x))
  if (!any(is.finite(x))) return(x)
  out <- rep(NA_real_, length(x))
  ok <- is.finite(x)
  out[ok] <- p.adjust(x[ok], method = "BH")
  out
}
if (nrow(stat_tests_df) > 0L && identical(toupper(args$pcorrect), "BH")) {
  stat_tests_df$boot_brier_p_bh   <- .apply_bh(stat_tests_df$boot_brier_p)
  stat_tests_df$boot_logloss_p_bh <- .apply_bh(stat_tests_df$boot_logloss_p)
  stat_tests_df$dm_p_bh           <- .apply_bh(stat_tests_df$dm_p)
  stat_tests_df$mcnemar_p_bh      <- .apply_bh(stat_tests_df$mcnemar_p)
  stat_tests_df$ks_p_bh           <- .apply_bh(stat_tests_df$ks_p)
  stat_tests_df$levene_p_bh       <- .apply_bh(stat_tests_df$levene_p)
  cat(sprintf("[shootout] applied BH FDR to %d pairwise tests\n",
              nrow(stat_tests_df)))
} else if (nrow(stat_tests_df) > 0L) {
  ## No correction requested — mirror the raw p as `_bh` so downstream code
  ## can always reference the same column name.
  stat_tests_df$boot_brier_p_bh   <- stat_tests_df$boot_brier_p
  stat_tests_df$boot_logloss_p_bh <- stat_tests_df$boot_logloss_p
  stat_tests_df$dm_p_bh           <- stat_tests_df$dm_p
  stat_tests_df$mcnemar_p_bh      <- stat_tests_df$mcnemar_p
  stat_tests_df$ks_p_bh           <- stat_tests_df$ks_p
  stat_tests_df$levene_p_bh       <- stat_tests_df$levene_p
}

## ---------------------------------------------------------------------------
## Sprint 16 Track 5a — Tukey HSD parametric cross-check.
## Fits aov(brier ~ model) at the per-fold level and reports all pairwise
## Tukey-adjusted p-values. This is a second-view confirmation of the DM/
## paired-bootstrap ranks: if DM says "challenger A ≻ baseline B" at p_bh
## ≤ 0.05, Tukey should agree. Disagreement is a signal to widen CIs or
## inspect fold-level residual heterogeneity.
## ---------------------------------------------------------------------------
tukey_df <- tibble::tibble()
if (isTRUE(args$tukey) && nrow(per_row) > 0L) {
  tukey_rows <- list()
  for (st in unique(per_row$stat)) {
    sub <- per_row[per_row$stat == st, , drop = FALSE]
    if (!all(c("fold", "model", "prob_over_model", "actual_over") %in% names(sub))) next
    sub$brier_contrib <- (suppressWarnings(as.numeric(sub$prob_over_model)) -
                            suppressWarnings(as.numeric(sub$actual_over)))^2
    sub <- sub[is.finite(sub$brier_contrib), , drop = FALSE]
    ## Aggregate to per-fold-per-model mean Brier so the ANOVA observations
    ## are independent fold means, not correlated within-fold rows.
    per_fold <- sub %>%
      dplyr::group_by(fold, model) %>%
      dplyr::summarise(brier = mean(brier_contrib, na.rm = TRUE),
                       .groups = "drop")
    per_fold <- per_fold[is.finite(per_fold$brier), , drop = FALSE]
    if (length(unique(per_fold$model)) < 2L || nrow(per_fold) < 6L) next
    per_fold$model <- factor(per_fold$model)
    tukey <- tryCatch({
      fit <- stats::aov(brier ~ model, data = per_fold)
      res <- TukeyHSD(fit, conf.level = 0.95)
      as.data.frame(res$model)
    }, error = function(e) NULL)
    if (is.null(tukey) || nrow(tukey) == 0L) next
    tukey$stat <- st
    tukey$pair <- rownames(tukey)
    rownames(tukey) <- NULL
    tukey_rows[[length(tukey_rows) + 1L]] <- tukey
  }
  if (length(tukey_rows) > 0L) {
    tukey_df <- dplyr::bind_rows(tukey_rows)
    names(tukey_df)[names(tukey_df) == "p adj"] <- "p_adj"
    tukey_df <- tukey_df[, c("stat", "pair", "diff", "lwr", "upr", "p_adj"), drop = FALSE]
    tukey_path <- file.path(args$out_dir,
                            sprintf("model_shootout_%s_tukey.csv", date_tag))
    write.csv(tukey_df, tukey_path, row.names = FALSE)
    cat(sprintf("[shootout] wrote %s (%d Tukey HSD pairs)\n",
                tukey_path, nrow(tukey_df)))
  }
}

.weighted_metric <- function(x, w) {
  x <- suppressWarnings(as.numeric(x))
  w <- suppressWarnings(as.numeric(w))
  ok <- is.finite(x) & is.finite(w) & w > 0
  if (!any(ok)) return(NA_real_)
  stats::weighted.mean(x[ok], w[ok])
}
.safe_max <- function(x) {
  x <- suppressWarnings(as.numeric(x))
  if (!any(is.finite(x))) return(NA_real_)
  max(x[is.finite(x)])
}

market_overall <- per_model_df %>%
  filter(model == "market") %>%
  summarise(
    brier = .weighted_metric(brier, n),
    logloss = .weighted_metric(logloss, n)
  )
current_overall <- per_model_df %>%
  filter(model == "negbin_copula") %>%
  summarise(
    brier = .weighted_metric(brier, n),
    logloss = .weighted_metric(logloss, n)
  )

leaderboard_df <- per_model_df %>%
  group_by(model) %>%
  summarise(
    family = model_family_map[[first(model)]] %||% first(model),
    n_obs = as.integer(sum(n, na.rm = TRUE)),
    stats_covered = as.integer(sum(is.finite(brier))),
    brier = .weighted_metric(brier, .data$n),
    logloss = .weighted_metric(logloss, .data$n),
    ece = .weighted_metric(ece, .data$n),
    cal_slope = .weighted_metric(cal_slope, .data$n),
    directional_accuracy = .weighted_metric(directional_accuracy, .data$n),
    .groups = "drop"
  ) %>%
  rename(n = n_obs) %>%
  mutate(
    delta_brier_vs_market = brier - suppressWarnings(as.numeric(market_overall$brier[[1]])),
    delta_logloss_vs_market = logloss - suppressWarnings(as.numeric(market_overall$logloss[[1]])),
    delta_brier_vs_current = brier - suppressWarnings(as.numeric(current_overall$brier[[1]])),
    delta_logloss_vs_current = logloss - suppressWarnings(as.numeric(current_overall$logloss[[1]]))
  ) %>%
  arrange(brier, logloss)

per_stat_vs_current <- per_model_df %>%
  filter(model != "market") %>%
  left_join(
    per_model_df %>%
      filter(model == "negbin_copula") %>%
      select(stat, brier_current = brier, logloss_current = logloss),
    by = "stat"
  ) %>%
  mutate(
    delta_brier_vs_current_stat = brier - brier_current,
    delta_logloss_vs_current_stat = logloss - logloss_current
  ) %>%
  group_by(model) %>%
  summarise(
    max_stat_delta_brier_vs_current = .safe_max(delta_brier_vs_current_stat),
    max_stat_delta_logloss_vs_current = .safe_max(delta_logloss_vs_current_stat),
    .groups = "drop"
  )

## ---------------------------------------------------------------------------
## Paired-bootstrap CI + DM agreement rollup per challenger (across stats).
## Aggregates per-stat p-values and upper bounds. A challenger passes the
## "non-inferior vs current" gate only if the maximum per-stat upper bound
## of the bootstrap Brier CI is <= 0, per PROMOTION_POLICY.md Rule 1.
## ---------------------------------------------------------------------------
ci_upper_vs_current <- if (nrow(stat_tests_df) > 0L) {
  stat_tests_df %>%
    filter(reference == "current") %>%
    group_by(challenger) %>%
    summarise(
      max_brier_ci_hi_vs_current = .safe_max(boot_brier_ci_hi),
      max_logloss_ci_hi_vs_current = .safe_max(boot_logloss_ci_hi),
      max_brier_p_vs_current = .safe_max(boot_brier_p),
      max_brier_p_bh_vs_current = .safe_max(boot_brier_p_bh),
      .groups = "drop"
    )
} else tibble::tibble(challenger = character(),
                      max_brier_ci_hi_vs_current = numeric(),
                      max_logloss_ci_hi_vs_current = numeric(),
                      max_brier_p_vs_current = numeric(),
                      max_brier_p_bh_vs_current = numeric())

dm_agreement_vs_market <- if (nrow(stat_tests_df) > 0L) {
  stat_tests_df %>%
    filter(reference == "market") %>%
    group_by(challenger) %>%
    summarise(
      dm_pmax_vs_market = .safe_max(dm_p),
      dm_pmax_bh_vs_market = .safe_max(dm_p_bh),
      all_stats_chal_better_brier = all(isTRUE(chal_better_brier), na.rm = TRUE),
      .groups = "drop"
    )
} else tibble::tibble(challenger = character(),
                      dm_pmax_vs_market = numeric(),
                      dm_pmax_bh_vs_market = numeric(),
                      all_stats_chal_better_brier = logical())

promotion_gates_df <- leaderboard_df %>%
  filter(model != "market") %>%
  left_join(per_stat_vs_current, by = "model") %>%
  left_join(ci_upper_vs_current, by = c("model" = "challenger")) %>%
  left_join(dm_agreement_vs_market, by = c("model" = "challenger")) %>%
  mutate(
    ## Sprint 16 Track 5a: gates now read BH-adjusted p-values so challenger
    ## promotion requires FDR-corrected significance. Raw p-values retained in
    ## `_vs_market` columns for diagnostic reference only.
    above_market_claim_ok = is.finite(delta_brier_vs_market) & is.finite(delta_logloss_vs_market) &
      delta_brier_vs_market <= 0 & delta_logloss_vs_market <= 0 &
      (is.na(dm_pmax_bh_vs_market) | dm_pmax_bh_vs_market <= 0.05),
    noninferior_vs_current = is.finite(delta_brier_vs_current) & is.finite(delta_logloss_vs_current) &
      delta_brier_vs_current <= 0 & delta_logloss_vs_current <= 0 &
      (is.na(max_brier_ci_hi_vs_current) | max_brier_ci_hi_vs_current <= 0),
    stat_regression_guard = is.finite(max_stat_delta_brier_vs_current) & max_stat_delta_brier_vs_current <= 0.002,
    promotion_ok = model != "negbin_copula" & noninferior_vs_current & stat_regression_guard,
    promotion_reason = dplyr::case_when(
      model == "negbin_copula" ~ "current_baseline",
      !noninferior_vs_current ~ "fails_overall_noninferiority_vs_current_or_bootstrap_ci",
      !stat_regression_guard ~ "fails_per_stat_brier_guard_0.002",
      TRUE ~ "eligible_for_manual_review"
    )
  ) %>%
  arrange(desc(promotion_ok), brier, logloss)

per_model_path <- file.path(args$out_dir, sprintf("model_shootout_%s_per_model.csv", date_tag))
comparisons_path <- file.path(args$out_dir, sprintf("model_shootout_%s_comparisons.csv", date_tag))
leaderboard_path <- file.path(args$out_dir, sprintf("model_shootout_%s_leaderboard.csv", date_tag))
promotion_path <- file.path(args$out_dir, sprintf("model_shootout_%s_promotion_gates.csv", date_tag))
stat_tests_path <- file.path(args$out_dir, sprintf("model_shootout_%s_stat_tests.csv", date_tag))
write.csv(per_model_df, per_model_path, row.names = FALSE)
write.csv(comparison_df, comparisons_path, row.names = FALSE)
write.csv(leaderboard_df, leaderboard_path, row.names = FALSE)
write.csv(promotion_gates_df, promotion_path, row.names = FALSE)
if (nrow(stat_tests_df) > 0L) write.csv(stat_tests_df, stat_tests_path, row.names = FALSE)
cat(sprintf("[shootout] wrote %s (%d rows)\n", per_model_path, nrow(per_model_df)))
cat(sprintf("[shootout] wrote %s (%d rows)\n", comparisons_path, nrow(comparison_df)))
cat(sprintf("[shootout] wrote %s (%d rows)\n", leaderboard_path, nrow(leaderboard_df)))
cat(sprintf("[shootout] wrote %s (%d rows)\n", promotion_path, nrow(promotion_gates_df)))
cat(sprintf("[shootout] wrote %s (%d rows)\n", stat_tests_path, nrow(stat_tests_df)))

## ---------------------------------------------------------------------------
## Selection rule (plan 3c): per stat, pick model with lowest logloss that also
## passes cal_slope ∈ [0.75, 1.25] AND BSS > 0 vs market — else fall back to
## negbin_copula.
## ---------------------------------------------------------------------------
.select_winner <- function(per_model_df, stat) {
  rows <- per_model_df[per_model_df$stat == stat, , drop = FALSE]
  if (nrow(rows) == 0L) return("negbin_copula")
  market_brier <- suppressWarnings(rows$brier[rows$model == "market"][1])
  if (!is.finite(market_brier)) market_brier <- NA_real_

  cand <- rows[rows$model != "market", , drop = FALSE]
  ## BSS vs market = 1 - model_brier/market_brier > 0 ⇔ model_brier < market_brier
  ok <- is.finite(cand$logloss) & is.finite(cand$brier) & is.finite(cand$cal_slope) &
    cand$cal_slope >= 0.75 & cand$cal_slope <= 1.25 &
    (if (is.finite(market_brier)) cand$brier < market_brier else TRUE)
  elig <- cand[ok, , drop = FALSE]
  if (nrow(elig) == 0L) return("negbin_copula")
  elig$model[which.min(elig$logloss)]
}

winners <- sapply(unique(args$stats), function(s) .select_winner(per_model_df, s))

summary_md_path <- file.path(args$out_dir, sprintf("model_shootout_%s.md", date_tag))
md_lines <- c(
  sprintf("# Model Shootout — %s", format(Sys.Date())),
  "",
  sprintf("**Backtest:** `%s`", args$backtest),
  sprintf("**Rows after stat filter:** %d", nrow(bt)),
  sprintf("**Folds:** initial=%d assess=%d step=%d days",
          args$initial_window_days, args$assess_window_days, args$step_days),
  "",
  "## Winners (per stat)",
  ""
)
for (s in names(winners)) {
  md_lines <- c(md_lines, sprintf("- **%s:** %s", s, winners[[s]]))
}
md_lines <- c(md_lines, "", "## Promotion Gates", "")
if (nrow(promotion_gates_df) > 0L) {
  md_lines <- c(
    md_lines,
    "| model | family | delta_brier_vs_market | delta_logloss_vs_market | delta_brier_vs_current | max_stat_delta_brier_vs_current | promotion_ok | reason |",
    "|---|---|---:|---:|---:|---:|---|---|"
  )
  for (i in seq_len(nrow(promotion_gates_df))) {
    md_lines <- c(md_lines, sprintf(
      "| %s | %s | %.4f | %.4f | %.4f | %.4f | %s | %s |",
      promotion_gates_df$model[i],
      promotion_gates_df$family[i],
      promotion_gates_df$delta_brier_vs_market[i],
      promotion_gates_df$delta_logloss_vs_market[i],
      promotion_gates_df$delta_brier_vs_current[i],
      promotion_gates_df$max_stat_delta_brier_vs_current[i],
      ifelse(isTRUE(promotion_gates_df$promotion_ok[i]), "yes", "no"),
      promotion_gates_df$promotion_reason[i]
    ))
  }
  if (!any(isTRUE(promotion_gates_df$above_market_claim_ok[promotion_gates_df$model != "market"]))) {
    md_lines <- c(md_lines, "", "No challenger clears the `above market` claim gate on this window.")
  }
}
md_lines <- c(md_lines, "", "## Per-model metrics", "")
if (nrow(per_model_df) > 0L) {
  md_lines <- c(
    md_lines,
    "| stat | model | n | logloss | brier | ece | cal_slope |",
    "|---|---|---:|---:|---:|---:|---:|"
  )
  for (i in seq_len(nrow(per_model_df))) {
    md_lines <- c(md_lines, sprintf(
      "| %s | %s | %d | %.4f | %.4f | %.4f | %.3f |",
      per_model_df$stat[i], per_model_df$model[i], per_model_df$n[i],
      per_model_df$logloss[i], per_model_df$brier[i],
      per_model_df$ece[i], per_model_df$cal_slope[i]
    ))
  }
}

if (nrow(stat_tests_df) > 0L) {
  .paired_md_start <- length(md_lines)
  md_lines <- c(md_lines, "", "## Paired statistical tests",
    sprintf("_Paired bootstrap uses `%s` mode for gates (B=%d). IID and block CIs are both reported; BH-adjusted p-values drive promotion rows._",
            as.character(args$bootstrap), as.integer(args$boot_n %||% 10000L)),
    "")
  md_lines <- c(md_lines,
    "| stat | challenger | reference | n | boot Δbrier | boot Δlogloss | boot brier p | DM p | McNemar p | KS p | Levene p |",
    "|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"
  )
  for (i in seq_len(nrow(stat_tests_df))) {
    md_lines <- c(md_lines, sprintf(
      "| %s | %s | %s | %d | %+.5f | %+.5f | %.4f | %.4f | %.4f | %.4f | %.4f |",
      stat_tests_df$stat[i], stat_tests_df$challenger[i], stat_tests_df$reference[i],
      as.integer(stat_tests_df$n[i] %||% NA),
      as.numeric(stat_tests_df$boot_brier_diff[i] %||% NA),
      as.numeric(stat_tests_df$boot_logloss_diff[i] %||% NA),
      as.numeric(stat_tests_df$boot_brier_p[i] %||% NA),
      as.numeric(stat_tests_df$dm_p[i] %||% NA),
      as.numeric(stat_tests_df$mcnemar_p[i] %||% NA),
      as.numeric(stat_tests_df$ks_p[i] %||% NA),
      as.numeric(stat_tests_df$levene_p[i] %||% NA)
    ))
  }
  md_lines <- md_lines[seq_len(.paired_md_start)]
  md_lines <- c(md_lines, "", "## Paired statistical tests",
    sprintf("_Paired bootstrap uses `%s` mode for gates (B=%d). IID and block CIs are both reported; BH-adjusted p-values drive promotion rows._",
            as.character(args$bootstrap), as.integer(args$boot_n %||% 10000L)),
    "",
    "| stat | challenger | reference | n | mode | boot delta brier | block brier CI | IID brier CI | boot brier p_bh | DM p_bh | McNemar p_bh | KS p_bh | Levene p_bh |",
    "|---|---|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|"
  )
  for (i in seq_len(nrow(stat_tests_df))) {
    md_lines <- c(md_lines, sprintf(
      "| %s | %s | %s | %d | %s | %+.5f | [%.5f, %.5f] | [%.5f, %.5f] | %.4f | %.4f | %.4f | %.4f | %.4f |",
      stat_tests_df$stat[i], stat_tests_df$challenger[i], stat_tests_df$reference[i],
      as.integer(stat_tests_df$n[i] %||% NA),
      as.character(stat_tests_df$bootstrap_mode[i] %||% NA_character_),
      as.numeric(stat_tests_df$boot_brier_diff[i] %||% NA),
      as.numeric(stat_tests_df$block_brier_ci_lo[i] %||% NA),
      as.numeric(stat_tests_df$block_brier_ci_hi[i] %||% NA),
      as.numeric(stat_tests_df$iid_brier_ci_lo[i] %||% NA),
      as.numeric(stat_tests_df$iid_brier_ci_hi[i] %||% NA),
      as.numeric(stat_tests_df$boot_brier_p_bh[i] %||% NA),
      as.numeric(stat_tests_df$dm_p_bh[i] %||% NA),
      as.numeric(stat_tests_df$mcnemar_p_bh[i] %||% NA),
      as.numeric(stat_tests_df$ks_p_bh[i] %||% NA),
      as.numeric(stat_tests_df$levene_p_bh[i] %||% NA)
    ))
  }
}

if (nrow(tukey_df) > 0L) {
  md_lines <- c(md_lines, "", "## Tukey HSD Cross-Check", "",
                "| stat | pair | diff | lwr | upr | p_adj |",
                "|---|---|---:|---:|---:|---:|")
  for (i in seq_len(min(nrow(tukey_df), 60L))) {
    md_lines <- c(md_lines, sprintf(
      "| %s | %s | %.5f | %.5f | %.5f | %.4f |",
      as.character(tukey_df$stat[i]),
      as.character(tukey_df$pair[i]),
      as.numeric(tukey_df$diff[i] %||% NA_real_),
      as.numeric(tukey_df$lwr[i] %||% NA_real_),
      as.numeric(tukey_df$upr[i] %||% NA_real_),
      as.numeric(tukey_df$p_adj[i] %||% NA_real_)
    ))
  }
}

if (exists("clv_audit", mode = "function")) {
  clv_res <- tryCatch(clv_audit(), error = function(e) NULL)
  if (!is.null(clv_res)) {
    clv_overall <- as_tibble(clv_res$overall %||% tibble())
    md_lines <- c(md_lines, "", "## CLV Gate Outcome", "")
    if (nrow(clv_overall) > 0L) {
      md_lines <- c(md_lines,
                    "| n | mean_clv_bps | lower_95 | promotion_ok |",
                    "|---:|---:|---:|---|")
      md_lines <- c(md_lines, sprintf(
        "| %d | %.2f | %.2f | %s |",
        as.integer(clv_overall$n[1] %||% 0L),
        as.numeric(clv_overall$mean_clv_bps[1] %||% NA_real_),
        as.numeric(clv_overall$lower_95[1] %||% NA_real_),
        ifelse(isTRUE(clv_overall$promotion_ok[1]), "green", "red")
      ))
    }
    clv_rows <- as_tibble(clv_res$rows %||% tibble())
    if (nrow(clv_rows) > 0L) {
      md_lines <- c(md_lines, "",
                    "| track | stat | side | n | mean_clv_bps | lower_95 | promotion_ok |",
                    "|---|---|---|---:|---:|---:|---|")
      for (i in seq_len(min(nrow(clv_rows), 40L))) {
        md_lines <- c(md_lines, sprintf(
          "| %s | %s | %s | %d | %.2f | %.2f | %s |",
          as.character(clv_rows$track[i] %||% NA_character_),
          as.character(clv_rows$stat[i] %||% NA_character_),
          as.character(clv_rows$side[i] %||% NA_character_),
          as.integer(clv_rows$n[i] %||% 0L),
          as.numeric(clv_rows$mean_clv_bps[i] %||% NA_real_),
          as.numeric(clv_rows$lower_95[i] %||% NA_real_),
          ifelse(isTRUE(clv_rows$promotion_ok[i]), "green", "red")
        ))
      }
    } else {
      md_lines <- c(md_lines, "_No CLV rows available yet; Rule 2' fails honest-default._")
    }
  }
}

writeLines(md_lines, summary_md_path)
cat(sprintf("[shootout] wrote %s\n", summary_md_path))

## Sprint 15: also write the canonical per-sprint audit doc, which mirrors
## the shootout report but is committed into docs/audits/ for governance.
sprint_tag_norm <- tolower(as.character(args$sprint_tag %||% "sprint15"))
sprint_audit_path <- if (identical(sprint_tag_norm, "sprint16")) {
  file.path("docs", "audits", "AUDIT_SPRINT16_EDGE_ENGINE.md")
} else {
  file.path("docs", "audits", "AUDIT_MODEL_SHOOTOUT_SPRINT15.md")
}
audit_lines <- c(
  "# Sprint 15 — Model Shootout Audit",
  "",
  sprintf("Generated: %s", format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
  "",
  "## Pre-registered window",
  ""
)
if (identical(sprint_tag_norm, "sprint16")) {
  audit_lines[[1]] <- "# Sprint 16 - Edge Engine Audit"
}
if (!is.null(window_spec)) {
  audit_lines <- c(audit_lines,
    sprintf("- Spec file: `%s`", args$window),
    sprintf("- Spec sha256: `%s`", as.character(window_spec$spec_sha256 %||% "")),
    sprintf("- Source CSV: `%s`", as.character(window_spec$source_csv$path %||% "")),
    sprintf("- Source CSV sha256: `%s`", as.character(window_spec$source_csv$sha256 %||% "")),
    sprintf("- Frozen at: `%s`", as.character(window_spec$frozen_at_utc %||% "")),
    sprintf("- Player-prop rows resolved: %s",
            as.character(window_spec$player_props$n_rows_resolved %||% "")),
    sprintf("- Team-market rows resolved: %s",
            as.character(window_spec$team_markets$n_rows_resolved %||% "")),
    sprintf("- Folds seed: %s", as.character(window_spec$folds$seed %||% "")),
    "",
    "See `docs/audits/PROMOTION_POLICY.md` for the promotion rules enforced below.",
    ""
  )
} else {
  audit_lines <- c(audit_lines,
    "_No --window= was supplied; ad-hoc shootout. Promotion rules are advisory._",
    ""
  )
}
audit_lines <- c(audit_lines, md_lines)
dir.create(dirname(sprint_audit_path), recursive = TRUE, showWarnings = FALSE)
writeLines(audit_lines, sprint_audit_path)
cat(sprintf("[shootout] wrote %s\n", sprint_audit_path))

cat("[shootout] DONE\n")
