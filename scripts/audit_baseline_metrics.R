#!/usr/bin/env Rscript
## =============================================================================
## Sprint 13 Baseline Metrics
## =============================================================================
## Runs model-vs-market Brier / LogLoss / BSS / calibration slope / paired
## bootstrap on the existing backtest CSV. Writes numeric results to
## run_logs/sprint13_baseline_<today>.md so every number is traceable.
## =============================================================================

suppressWarnings(suppressMessages({
  library(dplyr)
  library(tibble)
  library(readr)
}))

if (!file.exists("config.R")) {
  if (file.exists("../config.R")) setwd("..")
}

backtest_file <- "backtest/results/walk_forward_2026-01-04_2026-04-02.csv"
stopifnot(file.exists(backtest_file))

df <- suppressWarnings(readr::read_csv(backtest_file, show_col_types = FALSE, progress = FALSE))

player <- df %>%
  filter(stat %in% c("points", "rebounds", "assists"),
         !is.na(actual_over),
         !is.na(prob_over_recal),
         !is.na(market_prob_over))

cat(sprintf("Rows analysed: %d (points=%d  rebounds=%d  assists=%d)\n\n",
            nrow(player),
            sum(player$stat == "points"),
            sum(player$stat == "rebounds"),
            sum(player$stat == "assists")))

.ll <- function(p, y) -mean(y * log(pmax(p, 1e-9)) + (1 - y) * log(pmax(1 - p, 1e-9)))

per_stat <- function(s) {
  d <- player %>% filter(stat == s)
  y  <- as.integer(d$actual_over)
  pm <- d$market_prob_over
  pr <- d$prob_over_recal
  pb <- if ("blended_prob_over" %in% names(d)) d$blended_prob_over else pr
  praw <- if ("prob_over" %in% names(d)) d$prob_over else pr

  brier_m <- mean((pm - y)^2)
  brier_r <- mean((pr - y)^2)
  brier_b <- mean((pb - y)^2)
  brier_raw <- mean((praw - y)^2, na.rm = TRUE)

  ll_m <- .ll(pm, y)
  ll_r <- .ll(pr, y)
  ll_b <- .ll(pb, y)

  bss_r <- 1 - brier_r / brier_m
  bss_b <- 1 - brier_b / brier_m

  ## paired bootstrap for brier diff recal - market
  set.seed(42)
  n <- length(y)
  B <- 1000
  diffs <- replicate(B, {
    idx <- sample.int(n, n, replace = TRUE)
    mean((pr[idx] - y[idx])^2) - mean((pm[idx] - y[idx])^2)
  })
  ci <- stats::quantile(diffs, c(0.025, 0.975))

  ## calibration slope (logistic regression y ~ logit(p_recal))
  p_safe <- pmin(pmax(pr, 1e-6), 1 - 1e-6)
  lr <- suppressWarnings(glm(y ~ qlogis(p_safe), family = binomial()))
  cal_slope <- unname(coef(lr)[2])
  cal_intercept <- unname(coef(lr)[1])

  ## ECE (10 bins equal-count)
  o <- order(pr)
  bins <- split(seq_along(pr)[o], ceiling(seq_along(pr) / (length(pr) / 10)))
  ece <- mean(vapply(bins, function(ix) {
    p_bar <- mean(pr[ix])
    y_bar <- mean(y[ix])
    abs(p_bar - y_bar) * length(ix)
  }, numeric(1))) / length(pr) * 10

  tibble(
    stat = s, n = n,
    actual_over_rate = mean(y),
    mean_market = mean(pm),
    mean_recal  = mean(pr),
    brier_market = brier_m,
    brier_recal  = brier_r,
    brier_blend  = brier_b,
    brier_raw    = brier_raw,
    logloss_market = ll_m,
    logloss_recal  = ll_r,
    logloss_blend  = ll_b,
    bss_recal = bss_r,
    bss_blend = bss_b,
    brier_diff_ci_lo = unname(ci[1]),
    brier_diff_ci_hi = unname(ci[2]),
    cal_slope = cal_slope,
    cal_intercept = cal_intercept,
    ece = ece
  )
}

out <- bind_rows(lapply(c("points", "rebounds", "assists"), per_stat))

dir.create("run_logs", showWarnings = FALSE, recursive = TRUE)
readr::write_csv(out, "run_logs/sprint13_baseline_metrics.csv")

## Markdown summary
lines <- c(
  sprintf("# Sprint 13 Baseline Metrics — %s", format(Sys.Date())),
  "",
  sprintf("**Backtest file:** `%s`", backtest_file),
  sprintf("**Rows analysed (player props):** %d", nrow(player)),
  sprintf("**Date range:** %s .. %s  (%d unique game days)",
          min(df$game_date), max(df$game_date),
          length(unique(df$game_date))),
  "",
  "| stat | n | actual_over | mean_market | mean_recal | brier_m | brier_r | logloss_m | logloss_r | BSS | CI_brier_diff | cal_slope | cal_intcpt | ECE |",
  "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"
)
for (i in seq_len(nrow(out))) {
  r <- out[i, ]
  lines <- c(lines, sprintf(
    "| %s | %d | %.4f | %.4f | %.4f | %.4f | %.4f | %.4f | %.4f | %.4f | [%.5f, %.5f] | %.3f | %.3f | %.4f |",
    r$stat, r$n, r$actual_over_rate, r$mean_market, r$mean_recal,
    r$brier_market, r$brier_recal, r$logloss_market, r$logloss_recal,
    r$bss_recal, r$brier_diff_ci_lo, r$brier_diff_ci_hi,
    r$cal_slope, r$cal_intercept, r$ece))
}

writeLines(lines, "run_logs/sprint13_baseline_metrics.md")
cat("\nWrote run_logs/sprint13_baseline_metrics.csv\n")
cat("Wrote run_logs/sprint13_baseline_metrics.md\n\n")

## Echo to stdout
print(out, n = Inf, width = Inf)
