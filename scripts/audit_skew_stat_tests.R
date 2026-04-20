#!/usr/bin/env Rscript
## =============================================================================
## Skew Statistical Tests Audit
## =============================================================================
## SKIPPED BY run_all_audits.R (--skip default) because some of the Sprint 34
## tests depend on heavy optional packages (e.g. rstan via brms) that are not
## part of the CI image. Run locally with a full R environment:
##   Rscript scripts/audit_skew_stat_tests.R
## ==============================================================================
## Performs 15 statistical tests on the walk-forward backtest data to verify
## whether the model's EV under-skew is market-structural or a model defect.
##
## Tests 1-8: Original (chi-square, k-fold, ANOVA, bootstrap, decile, etc.)
## Tests 9-15 (Sprint 34): DM, AUC/ROC, KS, Shapiro-Wilk, Levene, McNemar,
##   Stratified K-fold CV
##
## Inputs:
##   backtest/results/walk_forward_2026-01-04_2026-03-01.csv
##   (or latest walk_forward_*.csv if that file is missing)
##
## Outputs:
##   docs/audits/AUDIT_SKEW_STAT_TESTS.md
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

## ---- Project root -----------------------------------------------------------
root <- tryCatch(

  rprojroot::find_root(rprojroot::has_file("config.R")),
  error = function(e) getwd()
)
root <- normalizePath(root, winslash = "/")
setwd(root)

## ---- Source modules ---------------------------------------------------------
options(nba_sim.show_config = FALSE)
source(file.path(root, "config.R"))
source(file.path(root, "NBAmetrics.R"))
source(file.path(root, "R", "nba_utils.R"))
source(file.path(root, "R", "metrics_eval.R"))
source(file.path(root, "R", "cv_walkforward.R"))

## ---- Helper: pick walk-forward CSV ------------------------------------------
.pick_wf_file <- function() {
  target <- file.path(root, "backtest", "results",
                      "walk_forward_2026-01-04_2026-03-01.csv")
  if (file.exists(target)) return(target)
  dir <- file.path(root, "backtest", "results")
  files <- sort(list.files(dir,
    pattern = "^walk_forward_\\d{4}-\\d{2}-\\d{2}_\\d{4}-\\d{2}-\\d{2}\\.csv$",
    full.names = TRUE))
  if (length(files) == 0L) stop("No walk_forward_*.csv found under ", dir)
  files[length(files)]
}

## ---- Helper: format p-value for markdown ------------------------------------
.fmt_p <- function(p) {
  if (is.na(p)) return("NA")
  if (p < 0.001) return("<0.001")
  formatC(p, digits = 4, format = "f")
}

## =============================================================================
## MAIN
## =============================================================================
tryCatch({

  cat("=== Skew Statistical Tests Audit ===\n")
  cat("Date:", format(Sys.Date(), "%Y-%m-%d"), "\n\n")

  ## ---- Load data ------------------------------------------------------------
  wf_file <- .pick_wf_file()
  cat("Loading:", wf_file, "\n")
  raw <- read.csv(wf_file, stringsAsFactors = FALSE)
  cat("  Total rows:", nrow(raw), "\n")

  ## ---- Filter to resolved player prop rows ----------------------------------
  df <- raw %>%
    filter(!is.na(actual_over)) %>%
    mutate(
      stat = tolower(stat),
      actual_over = as.numeric(actual_over),
      prob_over_recal = as.numeric(prob_over_recal),
      blended_prob_over = as.numeric(blended_prob_over),
      market_prob_over = as.numeric(market_prob_over),
      ev_over = as.numeric(ev_over),
      ev_under = as.numeric(ev_under),
      over_odds = as.numeric(over_odds),
      under_odds = as.numeric(under_odds)
    ) %>%
    filter(stat %in% c("points", "rebounds", "assists"))

  cat("  Resolved player props:", nrow(df), "\n")
  cat("  Stats:", paste(sort(unique(df$stat)), collapse = ", "), "\n")

  date_col <- intersect(c("game_date", "date", "projection_date"), names(df))[1]
  if (!is.na(date_col)) {
    dates <- as.Date(df[[date_col]])
    cat("  Date range:", format(min(dates, na.rm = TRUE)), "to",
        format(max(dates, na.rm = TRUE)), "\n")
  } else {
    dates <- NULL
  }

  stat_counts <- df %>% count(stat, name = "n")
  cat("\n  Stat breakdown:\n")
  for (i in seq_len(nrow(stat_counts))) {
    cat("    ", stat_counts$stat[i], ":", stat_counts$n[i], "\n")
  }
  cat("\n")

  ## ---- Collectors for audit doc ---------------------------------------------
  audit_lines <- character()
  al <- function(...) audit_lines <<- c(audit_lines, paste0(...))

  al("# Skew Statistical Tests Audit")
  al("")
  al("**Generated:** ", format(Sys.Date(), "%Y-%m-%d"))
  al("")
  al("## Data Summary")
  al("")
  al("| Metric | Value |")
  al("|--------|-------|")
  al("| Source file | `", basename(wf_file), "` |")
  al("| Total rows | ", nrow(raw), " |")
  al("| Resolved player props | ", nrow(df), " |")
  if (!is.null(dates)) {
    al("| Date range | ", format(min(dates, na.rm = TRUE)), " to ",
       format(max(dates, na.rm = TRUE)), " |")
  }
  for (i in seq_len(nrow(stat_counts))) {
    al("| ", stat_counts$stat[i], " | ", stat_counts$n[i], " |")
  }
  al("")

  pass_fail <- list()

  ## ==========================================================================
  ## TEST 1: Chi-square / Fisher exact (per stat)
  ## ==========================================================================
  cat("--- Test 1: Chi-square / Fisher exact (per stat) ---\n")
  al("## Test 1: Chi-square / Fisher Exact (Per Stat)")
  al("")
  al("**Null hypothesis:** Actual over rate = 50% (fair market)")
  al("")
  al("| Stat | N | Observed Over Rate | Expected | Chi2 / Fisher | p-value | Significant? |")
  al("|------|---|-------------------|----------|---------------|---------|-------------|")

  test1_sig <- FALSE
  for (st in c("points", "rebounds", "assists")) {
    sub <- df %>% filter(stat == st)
    n_total <- nrow(sub)
    n_over <- sum(sub$actual_over == 1, na.rm = TRUE)
    n_under <- n_total - n_over
    obs_rate <- n_over / n_total
    expected_rate <- 0.50

    if (n_total < 5) {
      # Too few — use Fisher
      mat <- matrix(c(n_over, n_under, round(n_total / 2), round(n_total / 2)), nrow = 2)
      ft <- fisher.test(mat)
      test_name <- "Fisher"
      stat_val <- NA_real_
      p_val <- ft$p.value
    } else {
      # Chi-square goodness of fit
      ct <- chisq.test(c(n_over, n_under), p = c(0.5, 0.5))
      test_name <- "Chi2"
      stat_val <- ct$statistic
      p_val <- ct$p.value
    }

    sig <- ifelse(p_val < 0.05, "YES", "no")
    if (p_val < 0.05) test1_sig <- TRUE

    stat_str <- ifelse(is.na(stat_val), "—", formatC(stat_val, digits = 2, format = "f"))
    cat("  ", st, ": n=", n_total, " over_rate=", round(obs_rate, 4),
        " ", test_name, "=", stat_str, " p=", .fmt_p(p_val), " ", sig, "\n")

    al("| ", st, " | ", n_total, " | ", formatC(obs_rate, digits = 4, format = "f"),
       " | ", formatC(expected_rate, digits = 2, format = "f"),
       " | ", test_name, "=", stat_str,
       " | ", .fmt_p(p_val), " | ", sig, " |")
  }

  al("")
  if (test1_sig) {
    al("**Result:** At least one stat shows significant deviation from 50%. ")
    al("This indicates the over-rate skew is statistically real, not sampling noise.")
    pass_fail[["Test 1"]] <- "SIGNIFICANT — over-rate deviates from 50%"
  } else {
    al("**Result:** No stat shows significant deviation from 50% at alpha=0.05. ")
    al("The observed under-skew is within sampling noise.")
    pass_fail[["Test 1"]] <- "NOT SIGNIFICANT — consistent with market structural"
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## TEST 2: Time-aware blocked k-fold CV (5-fold)
  ## ==========================================================================
  cat("--- Test 2: Blocked 5-fold CV (model vs market Brier) ---\n")
  al("## Test 2: Time-Aware Blocked 5-Fold CV")
  al("")
  al("Compares model (prob_over_recal) vs market (market_prob_over) Brier score")
  al("across 5 time-blocked folds.")
  al("")
  al("| Fold | N_test | Model Brier | Market Brier | Delta (M-Mkt) | Cal Slope |")
  al("|------|--------|-------------|-------------|---------------|-----------|")

  fold_dates <- if (!is.null(dates)) dates else as.Date("2026-01-04") + seq_len(nrow(df)) - 1L
  folds <- create_blocked_folds(fold_dates, k = 5L)

  fold_results <- list()
  for (fi in seq_along(folds)) {
    tidx <- folds[[fi]]$test_idx
    test_set <- df[tidx, ]

    # Remove rows with NA in key columns
    ok <- complete.cases(test_set[, c("prob_over_recal", "market_prob_over", "actual_over")])
    test_set <- test_set[ok, ]
    n_test <- nrow(test_set)

    model_brier <- metric_brier(test_set$prob_over_recal, test_set$actual_over)
    market_brier <- metric_brier(test_set$market_prob_over, test_set$actual_over)
    delta <- model_brier - market_brier

    cal_slope <- tryCatch({
      fit <- lm(actual_over ~ prob_over_recal, data = test_set)
      coef(fit)[2]
    }, error = function(e) NA_real_)

    fold_results[[fi]] <- tibble(
      fold = fi, n_test = n_test,
      model_brier = model_brier, market_brier = market_brier,
      delta = delta, cal_slope = cal_slope
    )

    cat("  Fold", fi, ": n=", n_test, " model=", round(model_brier, 5),
        " market=", round(market_brier, 5), " delta=", round(delta, 5),
        " slope=", round(cal_slope, 3), "\n")

    al("| ", fi, " | ", n_test, " | ",
       formatC(model_brier, digits = 5, format = "f"), " | ",
       formatC(market_brier, digits = 5, format = "f"), " | ",
       formatC(delta, digits = 5, format = "f"), " | ",
       formatC(cal_slope, digits = 3, format = "f"), " |")
  }

  fold_df <- bind_rows(fold_results)
  mean_delta <- mean(fold_df$delta, na.rm = TRUE)
  se_delta <- sd(fold_df$delta, na.rm = TRUE) / sqrt(nrow(fold_df))
  mean_slope <- mean(fold_df$cal_slope, na.rm = TRUE)

  al("")
  al("**Summary:** Mean delta = ", formatC(mean_delta, digits = 5, format = "f"),
     " +/- ", formatC(se_delta, digits = 5, format = "f"),
     " (SE); Mean cal slope = ", formatC(mean_slope, digits = 3, format = "f"))
  al("")

  if (abs(mean_delta) < 2 * se_delta) {
    al("**Result:** Delta spans zero within 2SE — model and market Brier are ")
    al("not significantly different across time folds.")
    pass_fail[["Test 2"]] <- "NOT SIGNIFICANT — model ~ market Brier"
  } else {
    direction <- ifelse(mean_delta > 0, "worse", "better")
    al("**Result:** Model is systematically ", direction, " than market ")
    al("across time folds (delta outside 2SE).")
    pass_fail[["Test 2"]] <- paste0("SIGNIFICANT — model ", direction, " than market")
  }
  al("")
  cat("  Mean delta:", round(mean_delta, 5), "+/-", round(se_delta, 5), "\n\n")

  ## ==========================================================================
  ## TEST 3: Per-stat one-way ANOVA on Brier residuals
  ## ==========================================================================
  cat("--- Test 3: ANOVA on Brier residuals by stat ---\n")
  al("## Test 3: Per-Stat One-Way ANOVA on Brier Residuals")
  al("")
  al("Tests whether any stat type is systematically worse (model vs market) ")
  al("using per-row Brier residual = model_brier_i - market_brier_i.")
  al("")

  df_anova <- df %>%
    filter(!is.na(prob_over_recal), !is.na(market_prob_over), !is.na(actual_over)) %>%
    mutate(
      brier_model_i = (prob_over_recal - actual_over)^2,
      brier_market_i = (market_prob_over - actual_over)^2,
      brier_residual = brier_model_i - brier_market_i
    )

  aov_fit <- aov(brier_residual ~ stat, data = df_anova)
  aov_summary <- summary(aov_fit)
  f_stat <- aov_summary[[1]]$`F value`[1]
  p_aov <- aov_summary[[1]]$`Pr(>F)`[1]

  cat("  F-statistic:", round(f_stat, 4), "  p-value:", .fmt_p(p_aov), "\n")

  # Per-stat means
  stat_means <- df_anova %>%
    group_by(stat) %>%
    summarise(
      n = n(),
      mean_residual = mean(brier_residual, na.rm = TRUE),
      sd_residual = sd(brier_residual, na.rm = TRUE),
      .groups = "drop"
    )

  al("| Stat | N | Mean Residual | SD |")
  al("|------|---|--------------|-----|")
  for (i in seq_len(nrow(stat_means))) {
    al("| ", stat_means$stat[i], " | ", stat_means$n[i], " | ",
       formatC(stat_means$mean_residual[i], digits = 5, format = "f"), " | ",
       formatC(stat_means$sd_residual[i], digits = 5, format = "f"), " |")
    cat("  ", stat_means$stat[i], ": mean_residual=", round(stat_means$mean_residual[i], 5),
        " sd=", round(stat_means$sd_residual[i], 5), "\n")
  }

  al("")
  al("**F-statistic:** ", formatC(f_stat, digits = 4, format = "f"),
     "  **p-value:** ", .fmt_p(p_aov))
  al("")

  if (p_aov > 0.05) {
    al("**Result:** p > 0.05 — no stat type is systematically worse than others. ")
    al("Brier residuals are comparable across points/rebounds/assists.")
    pass_fail[["Test 3"]] <- "NOT SIGNIFICANT — no stat systematically worse"
  } else {
    al("**Result:** p < 0.05 — at least one stat type has significantly different ")
    al("Brier residuals. Investigate per-stat calibration.")
    pass_fail[["Test 3"]] <- "SIGNIFICANT — stat-level Brier differences exist"
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## TEST 4: A/B bootstrap (10,000 resamples)
  ## ==========================================================================
  cat("--- Test 4: A/B Bootstrap (10,000 resamples) ---\n")
  al("## Test 4: A/B Bootstrap (10,000 Resamples)")
  al("")
  al("Bootstrapped comparison of model vs market Brier. ")
  al("delta = model_brier - market_brier per resample.")
  al("")

  set.seed(42)
  n_boot <- 10000L
  n_rows <- nrow(df_anova)

  boot_deltas <- numeric(n_boot)
  for (b in seq_len(n_boot)) {
    idx <- sample.int(n_rows, replace = TRUE)
    boot_model <- mean(df_anova$brier_model_i[idx], na.rm = TRUE)
    boot_market <- mean(df_anova$brier_market_i[idx], na.rm = TRUE)
    boot_deltas[b] <- boot_model - boot_market
  }

  mean_boot <- mean(boot_deltas)
  ci_lo <- quantile(boot_deltas, 0.025)
  ci_hi <- quantile(boot_deltas, 0.975)
  p_boot <- mean(boot_deltas > 0)

  cat("  Mean delta:", round(mean_boot, 6), "\n")
  cat("  95% CI: [", round(ci_lo, 6), ",", round(ci_hi, 6), "]\n")
  cat("  p(delta > 0):", round(p_boot, 4), "\n")

  al("| Metric | Value |")
  al("|--------|-------|")
  al("| Mean delta | ", formatC(mean_boot, digits = 6, format = "f"), " |")
  al("| 95% CI lower | ", formatC(ci_lo, digits = 6, format = "f"), " |")
  al("| 95% CI upper | ", formatC(ci_hi, digits = 6, format = "f"), " |")
  al("| p(delta > 0) | ", formatC(p_boot, digits = 4, format = "f"), " |")
  al("")

  ci_spans_zero <- (ci_lo <= 0 & ci_hi >= 0)
  if (ci_spans_zero) {
    al("**Result:** 95% CI spans zero — no significant difference between model and ")
    al("market Brier scores. Under-skew is market-structural, not model defect.")
    pass_fail[["Test 4"]] <- "NOT SIGNIFICANT — CI spans zero"
  } else if (mean_boot < 0) {
    al("**Result:** 95% CI entirely below zero — model is significantly BETTER than market.")
    pass_fail[["Test 4"]] <- "SIGNIFICANT — model better than market"
  } else {
    al("**Result:** 95% CI entirely above zero — model is significantly WORSE than market.")
    pass_fail[["Test 4"]] <- "SIGNIFICANT — model worse than market"
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## TEST 5: EV-weighted skew decomposition
  ## ==========================================================================
  cat("--- Test 5: EV-weighted skew decomposition ---\n")
  al("## Test 5: EV-Weighted Skew Decomposition")
  al("")
  al("For positive-EV props, decompose over vs under recommendation counts ")
  al("by EV magnitude decile. Tests whether skew concentrates in low-EV (noise) ")
  al("or high-EV (signal).")
  al("")

  df_ev <- df %>%
    mutate(
      ev_over = ifelse(is.na(ev_over), -Inf, ev_over),
      ev_under = ifelse(is.na(ev_under), -Inf, ev_under),
      has_pos_ev = (ev_over > 0 | ev_under > 0)
    ) %>%
    filter(has_pos_ev) %>%
    mutate(
      max_ev = pmax(ev_over, ev_under, na.rm = TRUE),
      ev_side = ifelse(ev_over >= ev_under, "over", "under"),
      abs_max_ev = abs(max_ev)
    )

  cat("  Positive EV props:", nrow(df_ev), "\n")

  if (nrow(df_ev) >= 10) {
    df_ev <- df_ev %>%
      mutate(ev_decile = ntile(abs_max_ev, 10))

    decile_summary <- df_ev %>%
      group_by(ev_decile) %>%
      summarise(
        n = n(),
        n_over = sum(ev_side == "over", na.rm = TRUE),
        n_under = sum(ev_side == "under", na.rm = TRUE),
        over_pct = n_over / n,
        ev_min = min(abs_max_ev, na.rm = TRUE),
        ev_max = max(abs_max_ev, na.rm = TRUE),
        .groups = "drop"
      ) %>%
      mutate(ratio = n_under / pmax(n_over, 1L))

    al("| Decile | N | Over | Under | Over% | Under/Over Ratio | EV Range |")
    al("|--------|---|------|-------|-------|------------------|----------|")
    for (i in seq_len(nrow(decile_summary))) {
      r <- decile_summary[i, ]
      cat("  D", r$ev_decile, ": n=", r$n, " over=", r$n_over, " under=", r$n_under,
          " ratio=", round(r$ratio, 2), " ev=[", round(r$ev_min, 4), ",", round(r$ev_max, 4), "]\n")
      al("| ", r$ev_decile, " | ", r$n, " | ", r$n_over, " | ", r$n_under,
         " | ", formatC(r$over_pct, digits = 2, format = "f"),
         " | ", formatC(r$ratio, digits = 2, format = "f"),
         " | [", formatC(r$ev_min, digits = 4, format = "f"), ", ",
         formatC(r$ev_max, digits = 4, format = "f"), "] |")
    }

    # Assess concentration
    low_deciles <- decile_summary %>% filter(ev_decile <= 3)
    high_deciles <- decile_summary %>% filter(ev_decile >= 8)
    low_ratio <- sum(low_deciles$n_under) / max(sum(low_deciles$n_over), 1L)
    high_ratio <- sum(high_deciles$n_under) / max(sum(high_deciles$n_over), 1L)

    al("")
    al("**Low-EV deciles (1-3) under/over ratio:** ", formatC(low_ratio, digits = 2, format = "f"))
    al("**High-EV deciles (8-10) under/over ratio:** ", formatC(high_ratio, digits = 2, format = "f"))
    al("")

    if (high_ratio > low_ratio * 1.5) {
      al("**Result:** Skew is concentrated in HIGH-EV props — suggests model defect in ")
      al("high-confidence predictions.")
      pass_fail[["Test 5"]] <- "CONCERN — skew concentrates in high-EV"
    } else if (low_ratio > high_ratio * 1.5) {
      al("**Result:** Skew is concentrated in LOW-EV props — consistent with noise ")
      al("(marginal props near breakeven disproportionately land under-EV).")
      pass_fail[["Test 5"]] <- "CONSISTENT — skew concentrates in low-EV (noise)"
    } else {
      al("**Result:** Skew is uniformly distributed across EV magnitude — consistent ")
      al("with market-structural skew (not concentrated in model edge zone).")
      pass_fail[["Test 5"]] <- "UNIFORM — market-structural skew"
    }
  } else {
    al("*Insufficient positive-EV props (n=", nrow(df_ev), ") for decile analysis.*")
    pass_fail[["Test 5"]] <- "SKIPPED — insufficient data"
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## TEST 6: Tukey HSD Post-Hoc + Compact Letter Display
  ## ==========================================================================
  cat("--- Test 6: Tukey HSD Post-Hoc ---\n")
  al("## Test 6: Tukey HSD Post-Hoc (Pairwise Stat Differences)")
  al("")

  if (p_aov < 0.05 && length(unique(df_anova$stat)) >= 2) {
    tukey_fit <- TukeyHSD(aov_fit, which = "stat")
    tukey_tbl <- as.data.frame(tukey_fit$stat)
    tukey_tbl$pair <- rownames(tukey_tbl)

    al("| Pair | Diff | Lower 95% CI | Upper 95% CI | p adj |")
    al("|------|------|-------------|-------------|-------|")
    for (i in seq_len(nrow(tukey_tbl))) {
      r <- tukey_tbl[i, ]
      cat("  ", r$pair, ": diff=", round(r$diff, 6), " CI=[", round(r$lwr, 6),
          ",", round(r$upr, 6), "] p=", .fmt_p(r[["p adj"]]), "\n")
      al("| ", r$pair, " | ", formatC(r$diff, digits = 6, format = "f"),
         " | ", formatC(r$lwr, digits = 6, format = "f"),
         " | ", formatC(r$upr, digits = 6, format = "f"),
         " | ", .fmt_p(r[["p adj"]]), " |")
    }

    ## CLD: simple connected-component letter assignment
    al("")
    stats_unique <- sort(unique(df_anova$stat))
    n_stats <- length(stats_unique)
    ## Build adjacency: two stats are "same" if p adj > 0.05
    same_group <- matrix(TRUE, n_stats, n_stats,
                         dimnames = list(stats_unique, stats_unique))
    for (i in seq_len(nrow(tukey_tbl))) {
      pair_parts <- strsplit(tukey_tbl$pair[i], "-")[[1]]
      if (length(pair_parts) == 2 && tukey_tbl[["p adj"]][i] < 0.05) {
        same_group[pair_parts[1], pair_parts[2]] <- FALSE
        same_group[pair_parts[2], pair_parts[1]] <- FALSE
      }
    }
    ## Greedy letter assignment
    letters_used <- character(n_stats)
    names(letters_used) <- stats_unique
    current_letter <- 1L
    assigned <- rep(FALSE, n_stats)
    for (s in seq_len(n_stats)) {
      if (!assigned[s]) {
        group <- stats_unique[s]
        for (t in seq(s, n_stats)) {
          if (all(same_group[group, stats_unique[t]])) {
            group <- c(group, stats_unique[t])
          }
        }
        group <- unique(group)
        ltr <- letters[current_letter]
        for (g in group) {
          letters_used[g] <- paste0(letters_used[g], ltr)
          assigned[match(g, stats_unique)] <- TRUE
        }
        current_letter <- current_letter + 1L
      }
    }

    al("### Compact Letter Display (CLD)")
    al("")
    al("| Stat | Group |")
    al("|------|-------|")
    for (s in stats_unique) {
      al("| ", s, " | ", letters_used[s], " |")
      cat("  CLD: ", s, " = ", letters_used[s], "\n")
    }
    al("")
    al("Stats sharing a letter are not significantly different (p adj > 0.05).")
    pass_fail[["Test 6"]] <- "Tukey HSD completed — see CLD table"
  } else {
    al("ANOVA was not significant (p > 0.05) — Tukey HSD post-hoc not applicable.")
    al("All stat types have comparable Brier residuals.")
    pass_fail[["Test 6"]] <- "SKIPPED — ANOVA not significant"
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## TEST 7: Wilcoxon Signed-Rank (per-row Brier deltas)
  ## ==========================================================================
  cat("--- Test 7: Wilcoxon Signed-Rank ---\n")
  al("## Test 7: Wilcoxon Signed-Rank (Model vs Market Brier Delta)")
  al("")
  al("Non-parametric test on per-row Brier delta (model - market). ")
  al("More robust than bootstrap for non-normal residuals.")
  al("")

  al("| Scope | N | V statistic | p-value | Significant? |")
  al("|-------|---|-------------|---------|-------------|")

  wt_overall <- wilcox.test(df_anova$brier_residual, mu = 0,
                             alternative = "two.sided", exact = FALSE)
  sig_overall <- ifelse(wt_overall$p.value < 0.05, "YES", "no")
  cat("  Overall: V=", wt_overall$statistic, " p=", .fmt_p(wt_overall$p.value),
      " ", sig_overall, "\n")
  al("| Overall | ", nrow(df_anova), " | ",
     format(wt_overall$statistic, big.mark = ","), " | ",
     .fmt_p(wt_overall$p.value), " | ", sig_overall, " |")

  for (st in c("points", "rebounds", "assists")) {
    sub <- df_anova %>% filter(stat == st)
    if (nrow(sub) < 5) next
    wt <- wilcox.test(sub$brier_residual, mu = 0,
                       alternative = "two.sided", exact = FALSE)
    sig <- ifelse(wt$p.value < 0.05, "YES", "no")
    cat("  ", st, ": V=", wt$statistic, " p=", .fmt_p(wt$p.value), " ", sig, "\n")
    al("| ", st, " | ", nrow(sub), " | ",
       format(wt$statistic, big.mark = ","), " | ",
       .fmt_p(wt$p.value), " | ", sig, " |")
  }

  al("")
  if (wt_overall$p.value > 0.05) {
    al("**Result:** Overall Wilcoxon is not significant — median Brier delta is ")
    al("indistinguishable from zero. Model and market are comparable.")
    pass_fail[["Test 7"]] <- "NOT SIGNIFICANT — median delta ~ 0"
  } else {
    direction <- ifelse(median(df_anova$brier_residual, na.rm = TRUE) > 0,
                        "worse", "better")
    al("**Result:** Wilcoxon is significant — model is systematically ", direction,
       " than market by median Brier delta.")
    pass_fail[["Test 7"]] <- paste0("SIGNIFICANT — model ", direction, " than market")
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## TEST 8: GLM on Error Drivers
  ## ==========================================================================
  cat("--- Test 8: GLM on Error Drivers ---\n")
  al("## Test 8: GLM on Brier Residual Drivers")
  al("")
  al("Linear model of per-row Brier delta ~ stat + bookmaker + line_bucket. ")
  al("Identifies which covariates significantly predict model-vs-market difference.")
  al("")

  df_glm <- df_anova
  ## Add bookmaker if available
  if ("bookmaker" %in% names(df_glm)) {
    bk_lower <- tolower(trimws(df_glm$bookmaker))
    bk_tab <- sort(table(bk_lower), decreasing = TRUE)
    top_bk <- names(bk_tab)[seq_len(min(6L, length(bk_tab)))]
    df_glm$bookmaker_top <- ifelse(bk_lower %in% top_bk, bk_lower, "other")
  } else {
    df_glm$bookmaker_top <- "unknown"
  }
  ## Add line bucket
  if ("line" %in% names(df_glm) && any(!is.na(df_glm$line))) {
    df_glm$line_bucket <- cut(as.numeric(df_glm$line),
                               breaks = c(-Inf, 10, 20, 30, 50, Inf),
                               labels = c("0-10", "10-20", "20-30", "30-50", "50+"),
                               right = FALSE)
  } else {
    df_glm$line_bucket <- "unknown"
  }

  ## Build formula based on available covariates
  covariates <- "stat"
  if (length(unique(df_glm$bookmaker_top)) > 1) covariates <- c(covariates, "bookmaker_top")
  if (length(unique(df_glm$line_bucket)) > 1) covariates <- c(covariates, "line_bucket")

  glm_formula <- as.formula(paste("brier_residual ~", paste(covariates, collapse = " + ")))
  fit_glm <- tryCatch(lm(glm_formula, data = df_glm), error = function(e) NULL)

  if (!is.null(fit_glm)) {
    glm_summary <- summary(fit_glm)
    glm_anova <- anova(fit_glm)

    al("### ANOVA Table (Type I SS)")
    al("")
    al("| Source | Df | Sum Sq | F value | p-value | Significant? |")
    al("|--------|-----|--------|---------|---------|-------------|")

    for (i in seq_len(nrow(glm_anova))) {
      src <- rownames(glm_anova)[i]
      df_val <- glm_anova$Df[i]
      ss <- glm_anova[["Sum Sq"]][i]
      f_val <- glm_anova[["F value"]][i]
      p_val <- glm_anova[["Pr(>F)"]][i]
      sig <- if (is.na(p_val)) "—" else ifelse(p_val < 0.05, "YES", "no")
      f_str <- if (is.na(f_val)) "—" else formatC(f_val, digits = 3, format = "f")
      p_str <- if (is.na(p_val)) "—" else .fmt_p(p_val)

      cat("  ", src, ": F=", f_str, " p=", p_str, " ", sig, "\n")
      al("| ", src, " | ", df_val, " | ", formatC(ss, digits = 6, format = "f"),
         " | ", f_str, " | ", p_str, " | ", sig, " |")
    }

    r2 <- glm_summary$r.squared
    adj_r2 <- glm_summary$adj.r.squared
    al("")
    al("**R-squared:** ", formatC(r2, digits = 4, format = "f"),
       "  **Adjusted R-squared:** ", formatC(adj_r2, digits = 4, format = "f"))
    al("")
    cat("  R-squared:", round(r2, 4), " Adj R-squared:", round(adj_r2, 4), "\n")

    if (r2 < 0.05) {
      al("**Result:** R-squared < 0.05 — covariates explain very little of the Brier ")
      al("residual variance. No single driver dominates model-vs-market differences.")
      pass_fail[["Test 8"]] <- "LOW R2 — no dominant error driver"
    } else {
      al("**Result:** R-squared = ", formatC(r2, digits = 4, format = "f"),
         " — covariates explain a non-trivial portion of error variance. ")
      al("Review significant coefficients for tuning opportunities.")
      pass_fail[["Test 8"]] <- paste0("R2=", formatC(r2, digits = 4, format = "f"),
                                       " — investigate drivers")
    }
  } else {
    al("*GLM fit failed. Insufficient covariate variation.*")
    pass_fail[["Test 8"]] <- "SKIPPED — GLM fit failed"
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## Sprint 34: Extended Statistical Tests (Tests 9-15)
  ## ==========================================================================

  cat("\n--- Test 9: Diebold-Mariano (model vs market) ---\n")
  al("### Test 9: Diebold-Mariano Forecast Comparison")
  al("")
  if (exists("metric_diebold_mariano", mode = "function") && nrow(df) >= 50) {
    dm <- metric_diebold_mariano(df$prob_over_recal, df$market_prob_over, df$actual_over)
    al("- DM statistic: ", formatC(dm$stat, digits = 4, format = "f"))
    al("- p-value: ", formatC(dm$p_value, digits = 6, format = "f"))
    al("- Mean loss diff: ", formatC(dm$mean_diff, digits = 6, format = "f"))
    al("- Model better: ", dm$a_better)
    pass_fail[["Test 9 DM"]] <- if (dm$p_value < 0.05 && dm$a_better) {
      "SIGNIFICANT — model beats market"
    } else if (dm$p_value < 0.05) {
      "SIGNIFICANT — market beats model"
    } else {
      paste0("NOT SIGNIFICANT (p=", formatC(dm$p_value, digits = 4, format = "f"), ")")
    }
  } else {
    al("*Skipped: metric_diebold_mariano not available or n < 50*")
    pass_fail[["Test 9 DM"]] <- "SKIPPED"
  }
  al("")

  cat("\n--- Test 10: AUC/ROC ---\n")
  al("### Test 10: AUC/ROC Discrimination")
  al("")
  if (exists("metric_auc_roc", mode = "function") && nrow(df) >= 50) {
    roc <- metric_auc_roc(df$prob_over_recal, df$actual_over)
    al("- AUC: ", formatC(roc$auc, digits = 4, format = "f"))
    al("- SE: ", formatC(roc$se_auc, digits = 4, format = "f"))
    al("- 95% CI: [", formatC(roc$ci_lower, digits = 4, format = "f"), ", ",
       formatC(roc$ci_upper, digits = 4, format = "f"), "]")
    roc_mkt <- metric_auc_roc(df$market_prob_over, df$actual_over)
    al("- Market AUC: ", formatC(roc_mkt$auc, digits = 4, format = "f"))
    pass_fail[["Test 10 AUC"]] <- paste0("Model=", formatC(roc$auc, digits = 4, format = "f"),
                                          " Market=", formatC(roc_mkt$auc, digits = 4, format = "f"))
  } else {
    al("*Skipped*")
    pass_fail[["Test 10 AUC"]] <- "SKIPPED"
  }
  al("")

  cat("\n--- Test 11: Kolmogorov-Smirnov ---\n")
  al("### Test 11: Kolmogorov-Smirnov Discrimination Test")
  al("")
  if (exists("metric_ks_test", mode = "function") && nrow(df) >= 50) {
    ks <- metric_ks_test(df$prob_over_recal, df$actual_over)
    al("- KS statistic: ", formatC(ks$ks_stat, digits = 4, format = "f"))
    al("- p-value: ", formatC(ks$p_value, digits = 6, format = "f"))
    al("- n_hit=", ks$n_hit, " n_miss=", ks$n_miss)
    pass_fail[["Test 11 KS"]] <- if (ks$p_value < 0.05) {
      paste0("SIGNIFICANT (D=", formatC(ks$ks_stat, digits = 4, format = "f"), ") — model discriminates")
    } else {
      paste0("NOT SIGNIFICANT (p=", formatC(ks$p_value, digits = 4, format = "f"), ")")
    }
  } else {
    al("*Skipped*")
    pass_fail[["Test 11 KS"]] <- "SKIPPED"
  }
  al("")

  cat("\n--- Test 12: Shapiro-Wilk Residuals ---\n")
  al("### Test 12: Shapiro-Wilk Residual Normality")
  al("")
  if (exists("metric_shapiro_residuals", mode = "function") && nrow(df) >= 50) {
    sw <- metric_shapiro_residuals(df$prob_over_recal, df$actual_over)
    al("- W statistic: ", formatC(sw$w_stat, digits = 4, format = "f"))
    al("- p-value: ", formatC(sw$p_value, digits = 6, format = "f"))
    al("- n=", sw$n, " sample_used=", sw$sample_used)
    pass_fail[["Test 12 Shapiro"]] <- paste0("W=", formatC(sw$w_stat, digits = 4, format = "f"),
                                              " p=", formatC(sw$p_value, digits = 4, format = "f"))
  } else {
    al("*Skipped*")
    pass_fail[["Test 12 Shapiro"]] <- "SKIPPED"
  }
  al("")

  cat("\n--- Test 13: Levene's Test ---\n")
  al("### Test 13: Levene's Test (Variance Homogeneity Across Stats)")
  al("")
  if (exists("metric_levene_test", mode = "function") && nrow(df) >= 50 &&
      "stat" %in% names(df)) {
    resid <- df$prob_over_recal - df$actual_over
    lev <- metric_levene_test(resid, df$stat)
    al("- F statistic: ", formatC(lev$f_stat, digits = 4, format = "f"))
    al("- p-value: ", formatC(lev$p_value, digits = 6, format = "f"))
    al("- df1=", lev$df1, " df2=", lev$df2)
    for (gn in names(lev$group_variances)) {
      al("  - ", gn, " variance: ", formatC(lev$group_variances[[gn]], digits = 6, format = "f"))
    }
    pass_fail[["Test 13 Levene"]] <- if (lev$p_value < 0.05) {
      "SIGNIFICANT — heterogeneous variance"
    } else {
      "NOT SIGNIFICANT — homogeneous variance"
    }
  } else {
    al("*Skipped*")
    pass_fail[["Test 13 Levene"]] <- "SKIPPED"
  }
  al("")

  cat("\n--- Test 14: McNemar (raw vs calibrated) ---\n")
  al("### Test 14: McNemar Test (Raw vs Calibrated Model)")
  al("")
  if (exists("metric_mcnemar", mode = "function") && nrow(df) >= 50 &&
      all(c("prob_over", "prob_over_recal") %in% names(df))) {
    mc <- metric_mcnemar(df$prob_over, df$prob_over_recal, df$actual_over)
    al("- Chi-squared: ", formatC(mc$chi2, digits = 4, format = "f"))
    al("- p-value: ", formatC(mc$p_value, digits = 6, format = "f"))
    al("- Before accuracy: ", formatC(mc$before_accuracy, digits = 4, format = "f"))
    al("- After accuracy: ", formatC(mc$after_accuracy, digits = 4, format = "f"))
    pass_fail[["Test 14 McNemar"]] <- if (mc$p_value < 0.05) {
      paste0("SIGNIFICANT (after=", formatC(mc$after_accuracy, digits = 3, format = "f"), ")")
    } else {
      "NOT SIGNIFICANT — calibration neutral"
    }
  } else {
    al("*Skipped: columns prob_over/prob_over_recal not available*")
    pass_fail[["Test 14 McNemar"]] <- "SKIPPED"
  }
  al("")

  cat("\n--- Test 15: Stratified K-fold CV ---\n")
  al("### Test 15: Stratified 5-Fold CV (Model vs Market Brier)")
  al("")
  if (exists("create_stratified_stat_folds", mode = "function") && nrow(df) >= 100) {
    folds <- create_stratified_stat_folds(df, stat_col = "stat",
                                           date_col = "game_date", k = 5L)
    fold_results <- numeric(length(folds))
    for (fi in seq_along(folds)) {
      test_idx <- folds[[fi]]$test_idx
      test_bt <- df[test_idx, ]
      model_brier <- mean((test_bt$prob_over_recal - test_bt$actual_over)^2, na.rm = TRUE)
      market_brier <- mean((test_bt$market_prob_over - test_bt$actual_over)^2, na.rm = TRUE)
      fold_results[fi] <- model_brier - market_brier
      al("- Fold ", fi, ": model-market Brier diff = ",
         formatC(fold_results[fi], digits = 6, format = "f"),
         " (n=", length(test_idx), ")")
    }
    avg_diff <- mean(fold_results)
    al("- **Average diff**: ", formatC(avg_diff, digits = 6, format = "f"))
    al("- Model better in ", sum(fold_results < 0), "/", length(folds), " folds")
    pass_fail[["Test 15 Strat-CV"]] <- paste0("Avg diff=", formatC(avg_diff, digits = 6, format = "f"),
                                               " (", sum(fold_results < 0), "/", length(folds), " folds model wins)")
  } else {
    al("*Skipped*")
    pass_fail[["Test 15 Strat-CV"]] <- "SKIPPED"
  }
  al("")
  cat("\n")

  ## ==========================================================================
  ## PASS/FAIL SUMMARY
  ## ==========================================================================
  al("## Summary")
  al("")
  al("| Test | Result |")
  al("|------|--------|")
  for (nm in names(pass_fail)) {
    al("| ", nm, " | ", pass_fail[[nm]], " |")
  }
  al("")

  # Overall interpretation
  n_sig <- sum(grepl("^SIGNIFICANT", unlist(pass_fail)))
  n_total_tests <- length(pass_fail)
  al("### Interpretation")
  al("")
  if (n_sig == 0) {
    al("All ", n_total_tests, " tests are consistent with **market-structural skew**. ")
    al("The EV under-skew is driven by the market over-pricing overs, not a model defect. ")
    al("No corrective action needed on the model side.")
  } else if (n_sig <= 2) {
    al("Mixed results: ", n_sig, "/", n_total_tests, " tests show significance. ")
    al("Investigate the flagged tests for potential model improvements, but the majority ")
    al("of evidence points to market-structural skew.")
  } else {
    al("**Warning:** ", n_sig, "/", n_total_tests, " tests show significance. ")
    al("Strong evidence of a model defect contributing to under-skew. ")
    al("Prioritize calibration and shrinkage tuning.")
  }
  al("")

  ## ---- Write audit doc ------------------------------------------------------
  audit_dir <- file.path(root, "docs", "audits")
  if (!dir.exists(audit_dir)) dir.create(audit_dir, recursive = TRUE)
  audit_file <- file.path(audit_dir, "AUDIT_SKEW_STAT_TESTS.md")
  writeLines(audit_lines, audit_file)
  cat("=== Audit doc written to:", audit_file, "===\n")

}, error = function(e) {
  cat("ERROR in skew stat tests audit:\n", conditionMessage(e), "\n")
  traceback()
})
