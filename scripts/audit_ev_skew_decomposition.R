## =============================================================================
## EV Skew Decomposition Audit (Sprint 25)
## =============================================================================
## Identifies statistical drivers of EV over/under imbalance using ANOVA,
## Tukey HSD, Fisher exact tests, and Kruskal-Wallis non-parametric tests.
##
## Usage: Rscript scripts/audit_ev_skew_decomposition.R
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
})

cat("=== EV Skew Decomposition Audit ===\n\n")

## ---- 1. Load latest walk-forward backtest -----------------------------------

bt_files <- sort(list.files(
  file.path("backtest", "results"),
  pattern = "^walk_forward_.*\\.csv$",
  full.names = TRUE
))

if (length(bt_files) == 0) {
  stop("No walk-forward backtest CSV found in backtest/results/")
}

bt_path <- bt_files[length(bt_files)]
cat(sprintf("Loading: %s\n", bt_path))
bt <- read.csv(bt_path, stringsAsFactors = FALSE)
cat(sprintf("Total rows: %d\n", nrow(bt)))

## ---- 2. Prepare analysis dataframe ------------------------------------------

df <- bt %>%
  filter(!is.na(actual_over), actual_over %in% c(0, 1)) %>%
  mutate(
    stat = tolower(as.character(stat)),
    ev_over = suppressWarnings(as.numeric(ev_over)),
    ev_under = suppressWarnings(as.numeric(ev_under)),
    n_games = suppressWarnings(as.integer(n_games)),
    line_val = suppressWarnings(as.numeric(line)),
    is_home = tolower(as.character(team)) == tolower(as.character(home_team)),
    home_away = ifelse(is_home, "home", "away")
  ) %>%
  filter(!is.na(ev_over), !is.na(ev_under))

## EV side: which side has positive EV?
df <- df %>%
  mutate(
    ev_best = pmax(ev_over, ev_under, na.rm = TRUE),
    ev_side = ifelse(ev_over >= ev_under, "over", "under"),
    ev_delta = ev_over - ev_under
  )

## n_games buckets
df <- df %>%
  mutate(
    n_games_bucket = case_when(
      is.na(n_games) ~ "unknown",
      n_games < 20   ~ "early (<20)",
      n_games <= 50  ~ "mid (20-50)",
      TRUE           ~ "late (>50)"
    )
  )

## Line height terciles per stat
df <- df %>%
  group_by(stat) %>%
  mutate(
    line_tercile = ntile(line_val, 3),
    line_height_bucket = case_when(
      line_tercile == 1 ~ "low",
      line_tercile == 2 ~ "mid",
      line_tercile == 3 ~ "high",
      TRUE ~ "unknown"
    )
  ) %>%
  ungroup() %>%
  dplyr::select(-line_tercile)

cat(sprintf("Resolved rows for analysis: %d\n", nrow(df)))
cat(sprintf("Stats: %s\n", paste(sort(unique(df$stat)), collapse = ", ")))

## ---- 3. Descriptive: EV side balance by stat --------------------------------

cat("\n--- EV Side Balance by Stat ---\n")
side_summary <- df %>%
  group_by(stat) %>%
  summarise(
    n = n(),
    n_over_ev = sum(ev_side == "over"),
    n_under_ev = sum(ev_side == "under"),
    pct_under = round(100 * n_under_ev / n, 1),
    ratio_under_to_over = round(n_under_ev / pmax(n_over_ev, 1), 2),
    mean_ev_delta = round(mean(ev_delta, na.rm = TRUE), 4),
    .groups = "drop"
  )
print(as.data.frame(side_summary))

## ---- 4. ANOVA: ev_delta ~ stat + home_away + n_games_bucket + line_height ---

cat("\n--- ANOVA: ev_delta ~ stat + home_away + n_games_bucket + line_height_bucket ---\n")

df_anova <- df %>%
  filter(!is.na(ev_delta), !is.na(stat), !is.na(home_away),
         n_games_bucket != "unknown", line_height_bucket != "unknown") %>%
  mutate(
    stat = as.factor(stat),
    home_away = as.factor(home_away),
    n_games_bucket = as.factor(n_games_bucket),
    line_height_bucket = as.factor(line_height_bucket)
  )

if (nrow(df_anova) >= 50 && length(levels(df_anova$stat)) > 1) {
  fit_aov <- aov(ev_delta ~ stat + home_away + n_games_bucket + line_height_bucket, data = df_anova)
  aov_summary <- summary(fit_aov)
  print(aov_summary)

  ## ---- 5. Tukey HSD post-hoc on significant factors --------------------------

  cat("\n--- Tukey HSD Post-Hoc ---\n")
  aov_table <- aov_summary[[1]]
  sig_factors <- rownames(aov_table)[!is.na(aov_table[["Pr(>F)"]]) & aov_table[["Pr(>F)"]] < 0.05]
  sig_factors <- trimws(sig_factors)
  sig_factors <- sig_factors[sig_factors != "Residuals"]

  if (length(sig_factors) > 0) {
    tukey_res <- TukeyHSD(fit_aov, which = sig_factors)
    print(tukey_res)
  } else {
    cat("No significant factors at alpha=0.05; skipping Tukey HSD.\n")
  }
} else {
  cat("Insufficient data for ANOVA (n=%d, stat levels=%d)\n",
      nrow(df_anova), length(unique(df_anova$stat)))
  fit_aov <- NULL
}

## ---- 6. Fisher exact tests: EV side × stat (pairwise) ----------------------

cat("\n--- Fisher Exact Tests: EV Side x Stat (Pairwise) ---\n")

stats_vec <- sort(unique(df$stat))
fisher_results <- list()
if (length(stats_vec) >= 2) {
  pairs <- combn(stats_vec, 2, simplify = FALSE)
  for (pr in pairs) {
    sub <- df %>% filter(stat %in% pr)
    tbl <- table(sub$stat, sub$ev_side)
    if (all(dim(tbl) == c(2, 2))) {
      ft <- fisher.test(tbl)
      fisher_results[[paste(pr, collapse = " vs ")]] <- list(
        stat1 = pr[1], stat2 = pr[2],
        odds_ratio = round(ft$estimate, 3),
        p_value = round(ft$p.value, 4),
        significant = ft$p.value < 0.05
      )
      cat(sprintf("  %s vs %s: OR=%.3f, p=%.4f %s\n",
                  pr[1], pr[2], ft$estimate, ft$p.value,
                  ifelse(ft$p.value < 0.05, "***", "")))
    }
  }
} else {
  cat("Not enough stat types for pairwise comparison.\n")
}

## ---- 7. Kruskal-Wallis non-parametric alternative ---------------------------

cat("\n--- Kruskal-Wallis Tests ---\n")

factors_to_test <- list(
  stat = "stat",
  home_away = "home_away",
  n_games_bucket = "n_games_bucket",
  line_height_bucket = "line_height_bucket"
)

kw_results <- list()
for (fname in names(factors_to_test)) {
  col <- factors_to_test[[fname]]
  sub <- df %>% filter(!is.na(.data[[col]]), !is.na(ev_delta))
  if (length(unique(sub[[col]])) >= 2 && nrow(sub) >= 20) {
    kt <- kruskal.test(ev_delta ~ as.factor(sub[[col]]), data = sub)
    kw_results[[fname]] <- list(
      statistic = round(kt$statistic, 3),
      p_value = round(kt$p.value, 4),
      df = kt$parameter
    )
    cat(sprintf("  %s: chi-sq=%.3f, df=%d, p=%.4f %s\n",
                fname, kt$statistic, kt$parameter, kt$p.value,
                ifelse(kt$p.value < 0.05, "***", "")))
  }
}

## ---- 8. Additional: EV skew by n_games bucket and stat ----------------------

cat("\n--- EV Side Balance by Stat x n_games_bucket ---\n")
cross_summary <- df %>%
  group_by(stat, n_games_bucket) %>%
  summarise(
    n = n(),
    pct_under = round(100 * sum(ev_side == "under") / n(), 1),
    mean_ev_delta = round(mean(ev_delta, na.rm = TRUE), 4),
    .groups = "drop"
  ) %>%
  arrange(stat, n_games_bucket)
print(as.data.frame(cross_summary))

## ---- 9. Write audit doc -----------------------------------------------------

out_path <- sprintf("docs/audits/AUDIT_EV_SKEW_DECOMPOSITION_%s.md", Sys.Date())
cat(sprintf("\nWriting audit doc: %s\n", out_path))

sink(out_path)
cat(sprintf("# EV Skew Decomposition Audit — %s\n\n", Sys.Date()))
cat(sprintf("**Backtest file:** `%s`\n", bt_path))
cat(sprintf("**Resolved rows:** %d\n\n", nrow(df)))

cat("## EV Side Balance by Stat\n\n")
cat("| Stat | N | Over EV | Under EV | %% Under | Ratio | Mean Delta |\n")
cat("|------|---|---------|----------|----------|-------|------------|\n")
for (i in seq_len(nrow(side_summary))) {
  r <- side_summary[i, ]
  cat(sprintf("| %s | %d | %d | %d | %.1f%% | %.2f | %.4f |\n",
              r$stat, r$n, r$n_over_ev, r$n_under_ev, r$pct_under, r$ratio_under_to_over, r$mean_ev_delta))
}

cat("\n## ANOVA Results\n\n")
if (!is.null(fit_aov)) {
  cat("```\n")
  print(summary(fit_aov))
  cat("```\n\n")

  if (length(sig_factors) > 0) {
    cat("### Tukey HSD (Significant Factors)\n\n")
    cat("```\n")
    print(TukeyHSD(fit_aov, which = sig_factors))
    cat("```\n\n")
  } else {
    cat("No factors significant at alpha=0.05.\n\n")
  }
} else {
  cat("Insufficient data for ANOVA.\n\n")
}

cat("## Fisher Exact Tests (Pairwise Stat × EV Side)\n\n")
cat("| Comparison | Odds Ratio | p-value | Significant |\n")
cat("|------------|-----------|---------|-------------|\n")
for (nm in names(fisher_results)) {
  r <- fisher_results[[nm]]
  cat(sprintf("| %s | %.3f | %.4f | %s |\n", nm, r$odds_ratio, r$p_value, ifelse(r$significant, "Yes", "No")))
}

cat("\n## Kruskal-Wallis Tests\n\n")
cat("| Factor | Chi-sq | df | p-value | Significant |\n")
cat("|--------|--------|----|---------|-----------|\n")
for (nm in names(kw_results)) {
  r <- kw_results[[nm]]
  cat(sprintf("| %s | %.3f | %d | %.4f | %s |\n", nm, r$statistic, r$df, r$p_value, ifelse(r$p_value < 0.05, "Yes", "No")))
}

cat("\n## Cross-Table: Stat × n_games_bucket\n\n")
cat("| Stat | n_games | N | %% Under EV | Mean Delta |\n")
cat("|------|---------|---|-------------|------------|\n")
for (i in seq_len(nrow(cross_summary))) {
  r <- cross_summary[i, ]
  cat(sprintf("| %s | %s | %d | %.1f%% | %.4f |\n",
              r$stat, r$n_games_bucket, r$n, r$pct_under, r$mean_ev_delta))
}

cat("\n---\n")
cat("*Generated by `scripts/audit_ev_skew_decomposition.R`*\n")
sink()

cat("Done. Audit written to: ", out_path, "\n")
