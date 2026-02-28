#!/usr/bin/env Rscript

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

source("config.R")

clamp_prob <- function(p, eps = 1e-6) {
  p <- suppressWarnings(as.numeric(p))
  p[!is.finite(p)] <- NA_real_
  pmin(pmax(p, eps), 1 - eps)
}

shrink_toward_market <- function(model_prob, market_prob, shrinkage) {
  model_prob <- clamp_prob(model_prob)
  market_prob <- clamp_prob(market_prob)
  s <- suppressWarnings(as.numeric(shrinkage))
  s[!is.finite(s)] <- 0.92
  s <- pmin(pmax(s, 0), 1)
  clamp_prob((1 - s) * model_prob + s * market_prob)
}

odds_to_prob <- function(odds) {
  o <- suppressWarnings(as.numeric(odds))
  out <- rep(NA_real_, length(o))
  neg <- !is.na(o) & o < 0
  pos <- !is.na(o) & o > 0
  out[neg] <- abs(o[neg]) / (abs(o[neg]) + 100)
  out[pos] <- 100 / (o[pos] + 100)
  out
}

brier <- function(p, y) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1)
  if (!any(ok)) return(NA_real_)
  mean((p[ok] - y[ok])^2)
}

logloss <- function(p, y) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1)
  if (!any(ok)) return(NA_real_)
  p <- p[ok]
  y <- y[ok]
  -mean(y * log(p) + (1 - y) * log(1 - p))
}

ece <- function(p, y, n_bins = 10L) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1)
  p <- p[ok]
  y <- y[ok]
  if (length(p) == 0L) return(NA_real_)
  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1L), include.lowest = TRUE, labels = FALSE)
  sum(vapply(seq_len(n_bins), function(b) {
    idx <- which(bins == b)
    if (length(idx) == 0L) return(0)
    (length(idx) / length(p)) * abs(mean(p[idx]) - mean(y[idx]))
  }, numeric(1)))
}

bootstrap_diff <- function(p_a, p_b, y, metric = c("brier", "logloss"), n_boot = 1000L, seed = 42L) {
  metric <- match.arg(metric)
  p_a <- clamp_prob(p_a)
  p_b <- clamp_prob(p_b)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p_a) & !is.na(p_b) & !is.na(y) & y %in% c(0, 1)
  p_a <- p_a[ok]
  p_b <- p_b[ok]
  y <- y[ok]
  n <- length(y)
  if (n < 20L) {
    return(tibble(metric = metric, mean_diff = NA_real_, ci_low = NA_real_, ci_high = NA_real_, n = n, n_boot = n_boot))
  }
  set.seed(as.integer(seed))
  diffs <- numeric(n_boot)
  for (i in seq_len(n_boot)) {
    idx <- sample.int(n, size = n, replace = TRUE)
    if (identical(metric, "brier")) {
      m_a <- mean((p_a[idx] - y[idx])^2)
      m_b <- mean((p_b[idx] - y[idx])^2)
    } else {
      m_a <- -mean(y[idx] * log(clamp_prob(p_a[idx])) + (1 - y[idx]) * log(1 - clamp_prob(p_a[idx])))
      m_b <- -mean(y[idx] * log(clamp_prob(p_b[idx])) + (1 - y[idx]) * log(1 - clamp_prob(p_b[idx])))
    }
    diffs[[i]] <- m_a - m_b
  }
  qs <- as.numeric(stats::quantile(diffs, probs = c(0.025, 0.975), na.rm = TRUE))
  tibble(metric = metric, mean_diff = mean(diffs, na.rm = TRUE), ci_low = qs[[1]], ci_high = qs[[2]], n = n, n_boot = n_boot)
}

pick_latest_backtest <- function(backtest_dir = file.path("backtest", "results")) {
  files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0L) return(NA_character_)
  info <- file.info(files)
  files[[which.max(info$mtime)]]
}

lookup_by_type <- function(types, map_vals, default_val, lo, hi) {
  out <- rep(default_val, length(types))
  if (length(map_vals) == 0L) return(out)
  mv <- suppressWarnings(as.numeric(map_vals))
  names(mv) <- tolower(trimws(names(map_vals)))
  keep <- !is.na(names(mv)) & nzchar(names(mv)) & is.finite(mv) & mv >= lo & mv <= hi
  mv <- mv[keep]
  if (length(mv) == 0L) return(out)
  idx <- match(tolower(as.character(types)), names(mv))
  hit <- !is.na(idx)
  out[hit] <- mv[idx[hit]]
  out
}

backtest_file <- pick_latest_backtest()
if (!nzchar(backtest_file) || !file.exists(backtest_file)) {
  stop("No walk_forward_*.csv file found in backtest/results")
}

bt <- tryCatch(utils::read.csv(backtest_file, stringsAsFactors = FALSE), error = function(e) NULL)
if (is.null(bt) || nrow(bt) == 0L) stop("Backtest file is empty/unreadable")

if ("projection_domain" %in% names(bt)) {
  bt <- bt[tolower(as.character(bt$projection_domain)) == "team_markets", , drop = FALSE]
}
if (nrow(bt) == 0L) stop("No team_markets rows in backtest file")

bt <- as_tibble(bt) %>%
  mutate(
    actual_over = suppressWarnings(as.numeric(actual_over)),
    actual_push = if ("actual_push" %in% names(.)) suppressWarnings(as.integer(actual_push)) else 0L
  ) %>%
  filter(!is.na(actual_over), actual_over %in% c(0, 1), is.na(actual_push) | actual_push != 1L)

if (nrow(bt) == 0L) stop("No resolved non-push team_markets rows")

if (!"market_type" %in% names(bt)) bt$market_type <- "unknown"
market_type <- tolower(as.character(bt$market_type))

p_market <- if ("market_prob_over" %in% names(bt)) suppressWarnings(as.numeric(bt$market_prob_over)) else NA_real_
if (all(!is.finite(p_market)) && "market_prob" %in% names(bt)) p_market <- suppressWarnings(as.numeric(bt$market_prob))
if (all(!is.finite(p_market))) {
  over_p <- if ("over_odds" %in% names(bt)) odds_to_prob(bt$over_odds) else if ("odds" %in% names(bt)) odds_to_prob(bt$odds) else rep(NA_real_, nrow(bt))
  under_p <- if ("under_odds" %in% names(bt)) odds_to_prob(bt$under_odds) else rep(NA_real_, nrow(bt))
  p_market <- ifelse(is.finite(over_p) & is.finite(under_p) & (over_p + under_p) > 0, over_p / (over_p + under_p), over_p)
}

p_base <- if ("blended_prob_over" %in% names(bt)) suppressWarnings(as.numeric(bt$blended_prob_over)) else NA_real_
if (all(!is.finite(p_base)) && "blended_prob" %in% names(bt)) p_base <- suppressWarnings(as.numeric(bt$blended_prob))

p_model <- if ("model_prob" %in% names(bt)) suppressWarnings(as.numeric(bt$model_prob)) else NA_real_
if (all(!is.finite(p_model)) && "prob_over_cal" %in% names(bt)) p_model <- suppressWarnings(as.numeric(bt$prob_over_cal))
if (all(!is.finite(p_model))) p_model <- p_base

y <- suppressWarnings(as.numeric(bt$actual_over))

gap_default <- suppressWarnings(as.numeric(TEAM_MODEL_MARKET_MAX_GAP %||% 0.15))
if (!is.finite(gap_default) || gap_default <= 0 || gap_default >= 1) gap_default <- 0.15
shrink_default <- suppressWarnings(as.numeric(SHRINKAGE_TEAM_MARKETS %||% 0.92))
if (!is.finite(shrink_default) || shrink_default < 0 || shrink_default > 1) shrink_default <- 0.92

gap_vec <- lookup_by_type(market_type, TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE %||% numeric(0), gap_default, lo = 1e-6, hi = 0.999999)
shrink_vec <- lookup_by_type(market_type, SHRINKAGE_TEAM_MARKETS_BY_TYPE %||% numeric(0), shrink_default, lo = 0, hi = 1)

p_model_cap <- pmin(
  pmax(clamp_prob(p_model), pmax(1e-6, clamp_prob(p_market) - gap_vec)),
  pmin(1 - 1e-6, clamp_prob(p_market) + gap_vec)
)
p_cand <- shrink_toward_market(p_model_cap, p_market, shrink_vec)

eval_df <- tibble(
  market_type = market_type,
  y = y,
  p_market = clamp_prob(p_market),
  p_base = clamp_prob(p_base),
  p_cand = clamp_prob(p_cand)
) %>%
  filter(!is.na(y), !is.na(p_market), !is.na(p_base), !is.na(p_cand))

if (nrow(eval_df) == 0L) stop("No evaluable team rows after probability sanity checks")

metric_row <- function(df, label) {
  tibble(
    slice = label,
    n = nrow(df),
    brier_base = brier(df$p_base, df$y),
    brier_cand = brier(df$p_cand, df$y),
    brier_market = brier(df$p_market, df$y),
    logloss_base = logloss(df$p_base, df$y),
    logloss_cand = logloss(df$p_cand, df$y),
    logloss_market = logloss(df$p_market, df$y),
    ece_base = ece(df$p_base, df$y),
    ece_cand = ece(df$p_cand, df$y),
    ece_market = ece(df$p_market, df$y),
    delta_brier_cand_minus_base = brier(df$p_cand, df$y) - brier(df$p_base, df$y),
    delta_logloss_cand_minus_base = logloss(df$p_cand, df$y) - logloss(df$p_base, df$y),
    delta_brier_cand_minus_market = brier(df$p_cand, df$y) - brier(df$p_market, df$y),
    delta_logloss_cand_minus_market = logloss(df$p_cand, df$y) - logloss(df$p_market, df$y)
  )
}

summary_tbl <- bind_rows(
  metric_row(eval_df, "overall"),
  bind_rows(lapply(sort(unique(eval_df$market_type)), function(mt) metric_row(eval_df %>% filter(market_type == mt), mt)))
)

boot_tbl <- bind_rows(
  bootstrap_diff(eval_df$p_cand, eval_df$p_base, eval_df$y, metric = "brier", n_boot = 1000L, seed = 42L),
  bootstrap_diff(eval_df$p_cand, eval_df$p_base, eval_df$y, metric = "logloss", n_boot = 1000L, seed = 43L)
) %>% mutate(comparison = "candidate_minus_base")

overall <- summary_tbl %>% filter(slice == "overall")
ci_brier <- boot_tbl %>% filter(metric == "brier") %>% slice(1)
ci_logloss <- boot_tbl %>% filter(metric == "logloss") %>% slice(1)

gate_pass <- isTRUE(
  is.finite(overall$delta_brier_cand_minus_base[[1]]) &&
    is.finite(overall$delta_logloss_cand_minus_base[[1]]) &&
    overall$delta_brier_cand_minus_base[[1]] <= 0 &&
    overall$delta_logloss_cand_minus_base[[1]] <= 0 &&
    is.finite(ci_brier$ci_high[[1]]) &&
    is.finite(ci_logloss$ci_high[[1]]) &&
    ci_brier$ci_high[[1]] <= 0 &&
    ci_logloss$ci_high[[1]] <= 0
)

dir.create("output", recursive = TRUE, showWarnings = FALSE)
utils::write.csv(summary_tbl, "output/audit_team_markets_ab_latest.csv", row.names = FALSE)
utils::write.csv(boot_tbl, "output/audit_team_markets_ab_bootstrap_latest.csv", row.names = FALSE)

today_chr <- format(Sys.Date(), "%Y-%m-%d")
doc_file <- file.path("docs", "audits", sprintf("AUDIT_TEAM_MARKETS_AB_%s.md", today_chr))
dir.create(file.path("docs", "audits"), recursive = TRUE, showWarnings = FALSE)

lines <- c(
  sprintf("# Team-Market Fixed-Row A/B Audit (%s)", today_chr),
  "",
  "## Scope",
  sprintf("- Source file: `%s`", backtest_file),
  sprintf("- Evaluable resolved rows: %d", nrow(eval_df)),
  "- Same exact row set for baseline and candidate.",
  "",
  "## Candidate Definition",
  "- Recompute team probabilities from historical `model_prob` with:",
  sprintf("  - `TEAM_MODEL_MARKET_MAX_GAP` by market type: `%s`", paste(sprintf("%s=%.3f", names(TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE), as.numeric(TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE)), collapse = ", ")),
  sprintf("  - `SHRINKAGE_TEAM_MARKETS` by market type: `%s`", paste(sprintf("%s=%.3f", names(SHRINKAGE_TEAM_MARKETS_BY_TYPE), as.numeric(SHRINKAGE_TEAM_MARKETS_BY_TYPE)), collapse = ", ")),
  "",
  "## Overall Result",
  sprintf("- ΔBrier (candidate-base): %.6f", overall$delta_brier_cand_minus_base[[1]]),
  sprintf("- ΔLogLoss (candidate-base): %.6f", overall$delta_logloss_cand_minus_base[[1]]),
  sprintf("- Bootstrap 95%% CI ΔBrier: [%.6f, %.6f]", ci_brier$ci_low[[1]], ci_brier$ci_high[[1]]),
  sprintf("- Bootstrap 95%% CI ΔLogLoss: [%.6f, %.6f]", ci_logloss$ci_low[[1]], ci_logloss$ci_high[[1]]),
  sprintf("- CI gate pass (non-worsening with upper CI <= 0): %s", ifelse(gate_pass, "YES", "NO")),
  "",
  "## By Market Type",
  sprintf("| %s |", paste(names(summary_tbl), collapse = " | ")),
  sprintf("| %s |", paste(rep("---", ncol(summary_tbl)), collapse = " | "))
)
for (i in seq_len(nrow(summary_tbl))) {
  row <- summary_tbl[i, , drop = FALSE]
  vals <- vapply(names(row), function(nm) {
    v <- row[[nm]][[1]]
    if (is.numeric(v)) {
      if (is.na(v)) return("NA")
      return(format(round(v, 6), trim = TRUE, scientific = FALSE))
    }
    as.character(v)
  }, character(1))
  lines <- c(lines, sprintf("| %s |", paste(vals, collapse = " | ")))
}

writeLines(lines, con = doc_file)

cat(sprintf("Wrote: %s\n", "output/audit_team_markets_ab_latest.csv"))
cat(sprintf("Wrote: %s\n", "output/audit_team_markets_ab_bootstrap_latest.csv"))
cat(sprintf("Wrote: %s\n", doc_file))
