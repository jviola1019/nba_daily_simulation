#!/usr/bin/env Rscript
## =============================================================================
## Team Scoring Distribution vs Market Audit
## =============================================================================
## Iterates over every saved simulation snapshot in data/snapshots/, applies
## validate_all_team_distributions(), and writes:
##   output/audit_team_distribution_latest.csv
##   docs/audits/AUDIT_TEAM_DISTRIBUTION_<latest_date>.md
##
## Reuses R/team_distribution_validation.R; no synthetic data, no shortcuts.
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

options(nba_sim.show_config = FALSE)
source("config.R")
source(file.path("R", "nba_utils.R"))
source(file.path("R", "postgame_accuracy.R"))
source(file.path("R", "team_distribution_validation.R"))

snapshot_dir <- "data/snapshots"
out_dir <- "output"
audit_doc_dir <- "docs/audits"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(audit_doc_dir, recursive = TRUE, showWarnings = FALSE)

snap_files <- sort(list.files(
  snapshot_dir,
  pattern = "^simulation_results_\\d{4}-\\d{2}-\\d{2}\\.rds$",
  full.names = TRUE
))
if (length(snap_files) == 0L) {
  stop("No simulation_results_YYYY-MM-DD.rds files in ", snapshot_dir)
}

cat(sprintf("Auditing %d snapshot files...\n", length(snap_files)))

per_team_all <- bind_rows(lapply(snap_files, function(f) {
  date_str <- sub("^.*simulation_results_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", f)
  slate_date <- suppressWarnings(as.Date(date_str))
  snap <- tryCatch(readRDS(f), error = function(e) NULL)
  if (is.null(snap)) return(NULL)
  out <- tryCatch(
    validate_all_team_distributions(snap, slate_date = slate_date),
    error = function(e) {
      message(sprintf("  %s: error %s", date_str, conditionMessage(e)))
      NULL
    }
  )
  if (is.null(out) || nrow(out) == 0L) return(NULL)
  cat(sprintf("  %s: %d teams\n", date_str, nrow(out)))
  out
}))

if (is.null(per_team_all) || nrow(per_team_all) == 0L) {
  stop("No team-distribution rows produced.")
}

out_csv <- file.path(out_dir, "audit_team_distribution_latest.csv")
write.csv(per_team_all, out_csv, row.names = FALSE)
cat(sprintf("Wrote %s (%d rows)\n", out_csv, nrow(per_team_all)))

evaluable <- per_team_all %>% filter(status %in% c("ok", "warn", "fail"))

summary_by_status <- per_team_all %>%
  count(status) %>%
  mutate(pct = round(n / sum(n) * 100, 1))

worst_games <- per_team_all %>%
  filter(!is.na(ks_stat)) %>%
  arrange(desc(ks_stat)) %>%
  head(15) %>%
  dplyr::select(slate_date, matchup, team, n_sim, ks_stat,
                ks_p_value, mean_delta, sd_ratio, status)

ks_quantiles <- if (nrow(evaluable) > 0L) {
  qs <- stats::quantile(
    evaluable$ks_stat,
    probs = c(0.10, 0.25, 0.50, 0.75, 0.90),
    na.rm = TRUE
  )
  tibble(quantile = names(qs), ks_stat = round(unname(qs), 4))
} else {
  tibble(quantile = character(), ks_stat = numeric())
}

mean_delta_summary <- if (nrow(evaluable) > 0L) {
  tibble(
    median_abs_mean_delta = round(stats::median(abs(evaluable$mean_delta), na.rm = TRUE), 3),
    mean_mean_delta = round(mean(evaluable$mean_delta, na.rm = TRUE), 3),
    median_sd_ratio = round(stats::median(evaluable$sd_ratio, na.rm = TRUE), 3)
  )
} else {
  tibble()
}

latest_date <- max(per_team_all$slate_date, na.rm = TRUE)
md_path <- file.path(
  audit_doc_dir,
  sprintf("AUDIT_TEAM_DISTRIBUTION_%s.md", format(latest_date, "%Y-%m-%d"))
)

md <- c(
  sprintf("# Audit: Team Scoring Distribution vs Market — %s",
          format(latest_date, "%Y-%m-%d")),
  "",
  sprintf("Snapshots audited: **%d** (date span %s → %s).",
          length(snap_files),
          format(min(per_team_all$slate_date, na.rm = TRUE), "%Y-%m-%d"),
          format(latest_date, "%Y-%m-%d")),
  sprintf("Total (game, team) rows: **%d**; evaluable: **%d**.",
          nrow(per_team_all), nrow(evaluable)),
  "",
  "## Status distribution",
  "",
  "| status | n | pct |",
  "|---|---:|---:|",
  paste(sprintf("| %s | %d | %.1f%% |",
                summary_by_status$status,
                summary_by_status$n,
                summary_by_status$pct),
        collapse = "\n"),
  "",
  "## KS-statistic distribution (evaluable rows)",
  "",
  "| quantile | KS |",
  "|---|---:|",
  paste(sprintf("| %s | %.4f |", ks_quantiles$quantile, ks_quantiles$ks_stat),
        collapse = "\n"),
  "",
  "## Mean / SD diagnostics",
  "",
  if (nrow(mean_delta_summary) > 0L) {
    sprintf(
      "- Median |model_mean - market_mean|: **%.3f points**\n- Mean signed delta: **%.3f points** (positive = model > market)\n- Median sim_sd / market_sd: **%.3f**",
      mean_delta_summary$median_abs_mean_delta[1],
      mean_delta_summary$mean_mean_delta[1],
      mean_delta_summary$median_sd_ratio[1]
    )
  } else {
    "_no evaluable rows_"
  },
  "",
  "## 15 highest-divergence (game, team) rows",
  "",
  "| date | matchup | team | n_sim | KS | p | mean_delta | sd_ratio | status |",
  "|---|---|---|---:|---:|---:|---:|---:|---|",
  paste(
    apply(worst_games, 1, function(r) {
      sprintf(
        "| %s | %s | %s | %s | %.3f | %.3g | %+.2f | %.2f | %s |",
        r["slate_date"], r["matchup"], r["team"], r["n_sim"],
        as.numeric(r["ks_stat"]), as.numeric(r["ks_p_value"]),
        as.numeric(r["mean_delta"]), as.numeric(r["sd_ratio"]), r["status"]
      )
    }),
    collapse = "\n"
  ),
  "",
  "## Method",
  "",
  "- Model team-score draws: sum of simulated player points for players matched to the team via `prop_probs`.",
  "- Market implied CDF: normal with mean recovered from totals (over line) + spread, SD = league prior (`LEAGUE_TEAM_SCORE_PRIOR_SD = 13.0`).",
  "- Test: one-sample Kolmogorov-Smirnov of `model_draws` against the implied normal CDF.",
  sprintf("- Status thresholds: warn @ KS > %.2f, fail @ KS > %.2f.",
          TEAM_DIST_KS_THRESHOLDS_DEFAULT$warn_ks_stat,
          TEAM_DIST_KS_THRESHOLDS_DEFAULT$fail_ks_stat),
  "",
  "_Generated by `scripts/audit_team_distribution.R`._"
)

writeLines(md, md_path, useBytes = TRUE)
cat(sprintf("Wrote %s\n", md_path))

cat("\n---\nSummary\n")
print(summary_by_status)
cat("\nKS quantiles\n")
print(ks_quantiles)

invisible(per_team_all)
