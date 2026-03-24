#!/usr/bin/env Rscript
## =============================================================================
## Over/Under Side-Skew + Freshness Attribution Audit
## =============================================================================
## Real-data-only audit for player props (points/rebounds/assists):
## - side imbalance (over vs under +EV)
## - realized ROI by side
## - proper scoring by side (Brier/LogLoss/ECE)
## - freshness/source attribution (is_stale + line age to tip-off)
## - strict statistical tests for under-skew attribution
##
## Inputs:
##   latest backtest/results/walk_forward_*.csv (or --file=)
##
## Outputs:
##   output/audit_ou_side_balance_latest.csv
##   output/audit_ou_side_roi_latest.csv
##   output/audit_ou_scoring_latest.csv
##   output/audit_ou_freshness_source_latest.csv
##   output/audit_ou_line_age_latest.csv
##   output/audit_ou_minutes_bucket_latest.csv
##   output/audit_ou_n_games_bucket_latest.csv
##   output/audit_ou_tests_latest.csv
##   docs/audits/AUDIT_OVER_UNDER_SKEW_<YYYY-MM-DD>.md
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

.arg_value <- function(name, default = NULL) {
  args <- commandArgs(trailingOnly = TRUE)
  hit <- grep(paste0("^--", name, "="), args, value = TRUE)
  if (length(hit) == 0L) return(default)
  sub(paste0("^--", name, "="), "", hit[[1]])
}

.pick_resolved_walk_forward <- function(dir = file.path("backtest", "results")) {
  files <- sort(list.files(dir, pattern = "^walk_forward_\\d{4}-\\d{2}-\\d{2}_\\d{4}-\\d{2}-\\d{2}\\.csv$", full.names = TRUE))
  if (length(files) == 0L) stop("No walk_forward_*.csv found under ", dir)
  meta <- lapply(files, function(f) {
    dd <- tryCatch(
      read.csv(f, stringsAsFactors = FALSE),
      error = function(e) data.frame()
    )
    n_res <- 0L
    if (nrow(dd) > 0L && all(c("projection_domain", "stat", "actual_over") %in% names(dd))) {
      dom <- as.character(dd$projection_domain)
      st <- tolower(as.character(dd$stat))
      ao <- suppressWarnings(as.numeric(dd$actual_over))
      ap <- if ("actual_push" %in% names(dd)) as.logical(dd$actual_push) else rep(FALSE, nrow(dd))
      n_res <- sum(dom == "player_props" & st %in% c("points", "rebounds", "assists") & !is.na(ao) & !(ap %in% TRUE), na.rm = TRUE)
    }
    end_dt <- suppressWarnings(as.Date(sub("^.*walk_forward_\\d{4}-\\d{2}-\\d{2}_(\\d{4}-\\d{2}-\\d{2})\\.csv$", "\\1", f)))
    list(file = f, resolved = as.integer(n_res), end_date = end_dt)
  })
  mt <- bind_rows(meta)
  cand <- mt %>% filter(resolved > 0L) %>% arrange(desc(end_date), desc(resolved))
  if (nrow(cand) == 0L) {
    stop("No walk_forward file contains resolved non-push points/rebounds/assists rows.")
  }
  as.character(cand$file[[1]])
}

## Sprint 21: source shared metric functions instead of inline defs
source(file.path("R", "eval_utils.R"))
.clamp_prob <- clamp_prob
.metric_brier <- function(pred, actual) brier(pred, actual)
.metric_logloss <- function(pred, actual) logloss(pred, actual)
.metric_ece <- function(pred, actual, n_bins = 10L) ece(pred, actual, n_bins)

.american_profit_per_unit <- function(odds, win) {
  o <- suppressWarnings(as.numeric(odds))
  w <- suppressWarnings(as.numeric(win))
  out <- rep(NA_real_, length(o))
  ok <- is.finite(o) & is.finite(w)
  if (!any(ok)) return(out)
  payout <- ifelse(o[ok] > 0, o[ok] / 100, 100 / abs(o[ok]))
  out[ok] <- ifelse(w[ok] == 1, payout, -1)
  out
}

.safe_fisher_or <- function(side_vec, bucket_vec, stale_label = "stale", fresh_label = "fresh") {
  side_chr <- as.character(side_vec %||% "")
  bucket_chr <- as.character(bucket_vec %||% "")
  idx <- side_chr %in% c("over", "under") & bucket_chr %in% c(stale_label, fresh_label)
  side_chr <- side_chr[idx]
  bucket_chr <- bucket_chr[idx]
  if (length(side_chr) < 20L) {
    return(list(
      n = length(side_chr), under_share_stale = NA_real_, under_share_fresh = NA_real_,
      odds_ratio = NA_real_, p_value = NA_real_, method = "insufficient_n"
    ))
  }
  tab <- table(bucket_chr, side_chr)
  if (!all(c(stale_label, fresh_label) %in% rownames(tab)) || !all(c("under", "over") %in% colnames(tab))) {
    return(list(
      n = length(side_chr), under_share_stale = NA_real_, under_share_fresh = NA_real_,
      odds_ratio = NA_real_, p_value = NA_real_, method = "insufficient_levels"
    ))
  }
  under_share_stale <- as.numeric(tab[stale_label, "under"] / sum(tab[stale_label, ]))
  under_share_fresh <- as.numeric(tab[fresh_label, "under"] / sum(tab[fresh_label, ]))
  ft <- tryCatch(stats::fisher.test(tab), error = function(e) NULL)
  list(
    n = length(side_chr),
    under_share_stale = under_share_stale,
    under_share_fresh = under_share_fresh,
    odds_ratio = suppressWarnings(as.numeric(ft$estimate %||% NA_real_)),
    p_value = suppressWarnings(as.numeric(ft$p.value %||% NA_real_)),
    method = "fisher_exact"
  )
}

.fmt <- function(x, digits = 4L) {
  ifelse(is.na(x), "NA", formatC(as.numeric(x), format = "f", digits = digits))
}

.fmt_pct <- function(x, digits = 1L) {
  ifelse(is.na(x), "NA", paste0(formatC(100 * as.numeric(x), format = "f", digits = digits), "%"))
}

.write_atomic_csv <- function(df, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  tmp <- paste0(path, ".tmp")
  write.csv(df, tmp, row.names = FALSE)
  ok <- file.rename(tmp, path)
  if (!isTRUE(ok)) {
    file.copy(tmp, path, overwrite = TRUE)
    unlink(tmp, force = TRUE)
  }
  invisible(path)
}

.bootstrap_side_mean_diff <- function(df_side,
                                      stat_value,
                                      n_boot = 5000L,
                                      seed = 42L) {
  sub <- as_tibble(df_side %||% tibble()) %>%
    filter(
      as.character(stat) == as.character(stat_value),
      is.finite(ev),
      is.finite(line_age_min),
      ev > 0,
      side %in% c("over", "under")
    )
  over_vals <- suppressWarnings(as.numeric(sub$ev[sub$side == "over"]))
  under_vals <- suppressWarnings(as.numeric(sub$ev[sub$side == "under"]))
  over_vals <- over_vals[is.finite(over_vals)]
  under_vals <- under_vals[is.finite(under_vals)]
  n_over <- length(over_vals)
  n_under <- length(under_vals)
  if (n_over < 10L || n_under < 10L) {
    return(tibble(
      stat = as.character(stat_value),
      n_over = as.integer(n_over),
      n_under = as.integer(n_under),
      mean_over = ifelse(n_over > 0, mean(over_vals), NA_real_),
      mean_under = ifelse(n_under > 0, mean(under_vals), NA_real_),
      diff_under_minus_over = NA_real_,
      ci_lo = NA_real_,
      ci_hi = NA_real_,
      p_two_sided = NA_real_,
      n_boot = as.integer(n_boot)
    ))
  }
  set.seed(as.integer(seed))
  diffs <- numeric(n_boot)
  for (i in seq_len(n_boot)) {
    o <- sample(over_vals, size = n_over, replace = TRUE)
    u <- sample(under_vals, size = n_under, replace = TRUE)
    diffs[[i]] <- mean(u) - mean(o)
  }
  ci <- suppressWarnings(as.numeric(stats::quantile(diffs, probs = c(0.025, 0.975), na.rm = TRUE)))
  p_val <- 2 * min(mean(diffs <= 0, na.rm = TRUE), mean(diffs >= 0, na.rm = TRUE))
  tibble(
    stat = as.character(stat_value),
    n_over = as.integer(n_over),
    n_under = as.integer(n_under),
    mean_over = mean(over_vals),
    mean_under = mean(under_vals),
    diff_under_minus_over = mean(diffs, na.rm = TRUE),
    ci_lo = ci[[1]],
    ci_hi = ci[[2]],
    p_two_sided = as.numeric(p_val),
    n_boot = as.integer(n_boot)
  )
}

.blocked_time_folds <- function(date_vec, k = 5L) {
  d <- suppressWarnings(as.Date(date_vec))
  ok <- !is.na(d)
  if (!any(ok)) return(rep(NA_integer_, length(date_vec)))
  u <- sort(unique(d[ok]))
  if (length(u) < 2L) return(rep(1L, length(date_vec)))
  k <- max(2L, min(as.integer(k), length(u)))
  fold_id <- rep(seq_len(k), length.out = length(u))
  map <- setNames(fold_id, as.character(u))
  out <- rep(NA_integer_, length(d))
  out[ok] <- as.integer(map[as.character(d[ok])])
  out
}

## -----------------------------------------------------------------------------
## Load and normalize
## -----------------------------------------------------------------------------
input_file <- .arg_value("file", default = .pick_resolved_walk_forward())
df <- read.csv(input_file, stringsAsFactors = FALSE)

required_cols <- c(
  "projection_domain", "stat", "actual_over", "actual_push",
  "prob_over", "prob_over_cal", "blended_prob_over", "prob_over_recal",
  "market_prob_over", "prob_under", "blended_prob_under", "prob_under_recal",
  "market_prob_under", "ev_over", "ev_under", "over_odds", "under_odds",
  "stake_units_over", "stake_units_under", "source", "bookmaker",
  "line_timestamp_utc", "commence_time_utc", "is_stale", "game_date"
)
miss <- setdiff(required_cols, names(df))
if (length(miss) > 0L) {
  stop("Missing required columns in walk-forward file: ", paste(miss, collapse = ", "))
}

props <- df %>%
  filter(as.character(projection_domain) == "player_props") %>%
  mutate(
    line = if ("line" %in% names(.)) suppressWarnings(as.numeric(line)) else NA_real_,
    projected_minutes = if ("projected_minutes" %in% names(.)) suppressWarnings(as.numeric(projected_minutes)) else NA_real_,
    context_minutes_recent_mean = if ("context_minutes_recent_mean" %in% names(.)) suppressWarnings(as.numeric(context_minutes_recent_mean)) else NA_real_
  ) %>%
  mutate(
    stat = tolower(as.character(stat)),
    actual_over = suppressWarnings(as.numeric(actual_over)),
    actual_push = as.logical(actual_push),
    source = as.character(source %||% "unknown"),
    bookmaker = as.character(bookmaker %||% "unknown"),
    is_stale = as.logical(is_stale),
    line_ts = suppressWarnings(as.POSIXct(line_timestamp_utc, tz = "UTC")),
    tip_ts = suppressWarnings(as.POSIXct(commence_time_utc, tz = "UTC")),
    line_age_min = suppressWarnings(as.numeric(difftime(tip_ts, line_ts, units = "mins"))),
    line_age_bucket = dplyr::case_when(
      !is.finite(line_age_min) ~ "missing",
      line_age_min <= 5 ~ "<=5m",
      line_age_min <= 30 ~ "5-30m",
      line_age_min <= 120 ~ "30-120m",
      TRUE ~ ">120m"
    ),
    minutes_value = dplyr::coalesce(projected_minutes, context_minutes_recent_mean),
    minutes_bucket = dplyr::case_when(
      !is.finite(minutes_value) ~ "missing",
      minutes_value < 18 ~ "<18",
      minutes_value < 26 ~ "18-26",
      minutes_value < 34 ~ "26-34",
      TRUE ~ "34+"
    ),
    n_games_value = if ("n_games" %in% names(.)) suppressWarnings(as.numeric(n_games)) else NA_real_,
    n_games_bucket = dplyr::case_when(
      !is.finite(n_games_value) ~ "missing",
      n_games_value < 5 ~ "<5",
      n_games_value < 10 ~ "5-9",
      n_games_value < 20 ~ "10-19",
      TRUE ~ "20+"
    ),
    model_prob_over = suppressWarnings(as.numeric(dplyr::coalesce(
      prob_over_recal, blended_prob_over, prob_over_cal, prob_over
    ))),
    model_prob_under = suppressWarnings(as.numeric(dplyr::coalesce(
      prob_under_recal, blended_prob_under, 1 - model_prob_over
    ))),
    market_prob_over = suppressWarnings(as.numeric(market_prob_over)),
    market_prob_under = suppressWarnings(as.numeric(dplyr::coalesce(
      market_prob_under, 1 - market_prob_over
    ))),
    ev_over = suppressWarnings(as.numeric(ev_over)),
    ev_under = suppressWarnings(as.numeric(ev_under)),
    over_odds = suppressWarnings(as.numeric(over_odds)),
    under_odds = suppressWarnings(as.numeric(under_odds)),
    stake_units_over = suppressWarnings(as.numeric(stake_units_over)),
    stake_units_under = suppressWarnings(as.numeric(stake_units_under))
  ) %>%
  filter(stat %in% c("points", "rebounds", "assists")) %>%
  filter(!is.na(actual_over) & actual_over %in% c(0, 1)) %>%
  filter(!(actual_push %in% TRUE))

if (nrow(props) == 0L) {
  stop("No resolved non-push player-prop rows found for points/rebounds/assists.")
}

long <- bind_rows(
  props %>%
    transmute(
      game_date = as.character(game_date),
      line = suppressWarnings(as.numeric(line)),
      stat, source, bookmaker, is_stale, line_age_min, line_age_bucket,
      minutes_value, minutes_bucket, n_games_value, n_games_bucket,
      side = "over",
      side_outcome = actual_over,
      p_model_side = model_prob_over,
      p_market_side = market_prob_over,
      ev = ev_over,
      odds = over_odds,
      stake_units = stake_units_over
    ),
  props %>%
    transmute(
      game_date = as.character(game_date),
      line = suppressWarnings(as.numeric(line)),
      stat, source, bookmaker, is_stale, line_age_min, line_age_bucket,
      minutes_value, minutes_bucket, n_games_value, n_games_bucket,
      side = "under",
      side_outcome = 1 - actual_over,
      p_model_side = model_prob_under,
      p_market_side = market_prob_under,
      ev = ev_under,
      odds = under_odds,
      stake_units = stake_units_under
    )
) %>%
  mutate(
    side = as.character(side),
    ev = suppressWarnings(as.numeric(ev)),
    odds = suppressWarnings(as.numeric(odds)),
    stake_units = suppressWarnings(as.numeric(stake_units)),
    side_outcome = suppressWarnings(as.numeric(side_outcome)),
    p_model_side = suppressWarnings(as.numeric(p_model_side)),
    p_market_side = suppressWarnings(as.numeric(p_market_side))
  )

## -----------------------------------------------------------------------------
## 1) Side-balance and +EV density
## -----------------------------------------------------------------------------
side_balance <- long %>%
  group_by(stat) %>%
  summarise(
    resolved_rows = as.integer(n() / 2L),
    actual_over_rate = mean(side_outcome[side == "over"], na.rm = TRUE),
    pos_ev_over_n = sum(side == "over" & is.finite(ev) & ev > 0, na.rm = TRUE),
    pos_ev_under_n = sum(side == "under" & is.finite(ev) & ev > 0, na.rm = TRUE),
    pos_ev_under_over_ratio = ifelse(pos_ev_over_n > 0, pos_ev_under_n / pos_ev_over_n, NA_real_),
    mean_ev_over = ifelse(any(side == "over" & is.finite(ev)), mean(ev[side == "over"], na.rm = TRUE), NA_real_),
    mean_ev_under = ifelse(any(side == "under" & is.finite(ev)), mean(ev[side == "under"], na.rm = TRUE), NA_real_),
    mean_model_minus_market_over = mean(p_model_side[side == "over"] - p_market_side[side == "over"], na.rm = TRUE),
    mean_model_minus_market_under = mean(p_model_side[side == "under"] - p_market_side[side == "under"], na.rm = TRUE),
    .groups = "drop"
  ) %>%
  arrange(stat)

## -----------------------------------------------------------------------------
## 2) Realized ROI by side using +EV picks only
## -----------------------------------------------------------------------------
roi_side <- long %>%
  filter(is.finite(ev) & ev > 0) %>%
  mutate(
    stake_units = ifelse(is.finite(stake_units) & stake_units > 0, stake_units, 0),
    profit_per_unit = .american_profit_per_unit(odds, side_outcome),
    profit_units = stake_units * profit_per_unit
  ) %>%
  filter(is.finite(stake_units), stake_units > 0, is.finite(profit_units)) %>%
  group_by(stat, side) %>%
  summarise(
    n_bets = n(),
    total_stake_units = sum(stake_units, na.rm = TRUE),
    profit_units = sum(profit_units, na.rm = TRUE),
    roi_units = ifelse(total_stake_units > 0, profit_units / total_stake_units, NA_real_),
    .groups = "drop"
  ) %>%
  arrange(stat, side)

## -----------------------------------------------------------------------------
## 3) Proper scoring by side
## -----------------------------------------------------------------------------
scoring_side <- long %>%
  group_by(stat, side) %>%
  summarise(
    n = n(),
    brier_model = .metric_brier(p_model_side, side_outcome),
    logloss_model = .metric_logloss(p_model_side, side_outcome),
    ece_model = .metric_ece(p_model_side, side_outcome),
    brier_market = .metric_brier(p_market_side, side_outcome),
    logloss_market = .metric_logloss(p_market_side, side_outcome),
    ece_market = .metric_ece(p_market_side, side_outcome),
    delta_brier_model_minus_market = brier_model - brier_market,
    delta_logloss_model_minus_market = logloss_model - logloss_market,
    delta_ece_model_minus_market = ece_model - ece_market,
    .groups = "drop"
  ) %>%
  arrange(stat, side)

## -----------------------------------------------------------------------------
## 4) Freshness/source attribution
## -----------------------------------------------------------------------------
fresh_source <- long %>%
  group_by(stat, side, source, bookmaker, is_stale, line_age_bucket) %>%
  summarise(
    rows = n(),
    pos_ev_rows = sum(is.finite(ev) & ev > 0, na.rm = TRUE),
    pos_ev_share = ifelse(rows > 0, pos_ev_rows / rows, NA_real_),
    mean_ev = ifelse(any(is.finite(ev)), mean(ev, na.rm = TRUE), NA_real_),
    median_line_age_min = ifelse(any(is.finite(line_age_min)), stats::median(line_age_min, na.rm = TRUE), NA_real_),
    p90_line_age_min = ifelse(any(is.finite(line_age_min)), as.numeric(stats::quantile(line_age_min, probs = 0.9, names = FALSE, na.rm = TRUE)), NA_real_),
    .groups = "drop"
  ) %>%
  arrange(desc(rows), stat, side, source, bookmaker, line_age_bucket)

line_age_summary <- props %>%
  group_by(stat, source, bookmaker) %>%
  summarise(
    rows = n(),
    parsed_line_age_rows = sum(is.finite(line_age_min), na.rm = TRUE),
    median_line_age_min = ifelse(any(is.finite(line_age_min)), stats::median(line_age_min, na.rm = TRUE), NA_real_),
    p90_line_age_min = ifelse(any(is.finite(line_age_min)), as.numeric(stats::quantile(line_age_min, probs = 0.9, names = FALSE, na.rm = TRUE)), NA_real_),
    age_gt_60m_share = ifelse(any(is.finite(line_age_min)), mean(line_age_min > 60, na.rm = TRUE), NA_real_),
    age_gt_240m_share = ifelse(any(is.finite(line_age_min)), mean(line_age_min > 240, na.rm = TRUE), NA_real_),
    stale_flag_share = mean(is_stale %in% TRUE, na.rm = TRUE),
    .groups = "drop"
  ) %>%
  arrange(desc(rows), stat, source, bookmaker)

minutes_bucket_summary <- long %>%
  filter(is.finite(ev) & ev > 0) %>%
  group_by(stat, minutes_bucket) %>%
  summarise(
    rows = n(),
    under_share = mean(side == "under", na.rm = TRUE),
    mean_ev = mean(ev, na.rm = TRUE),
    mean_model_minus_market = mean(p_model_side - p_market_side, na.rm = TRUE),
    stale_share = mean(is_stale %in% TRUE, na.rm = TRUE),
    age_gt_120_share = mean(is.finite(line_age_min) & line_age_min > 120, na.rm = TRUE),
    .groups = "drop"
  ) %>%
  arrange(stat, minutes_bucket)

n_games_bucket_summary <- long %>%
  filter(is.finite(ev) & ev > 0) %>%
  group_by(stat, n_games_bucket) %>%
  summarise(
    rows = n(),
    under_share = mean(side == "under", na.rm = TRUE),
    mean_ev = mean(ev, na.rm = TRUE),
    mean_model_minus_market = mean(p_model_side - p_market_side, na.rm = TRUE),
    stale_share = mean(is_stale %in% TRUE, na.rm = TRUE),
    age_gt_120_share = mean(is.finite(line_age_min) & line_age_min > 120, na.rm = TRUE),
    .groups = "drop"
  ) %>%
  arrange(stat, n_games_bucket)

## -----------------------------------------------------------------------------
## 5) Strict statistical tests (attribution, not tuning)
## -----------------------------------------------------------------------------
tests_rows <- lapply(unique(long$stat), function(st) {
  sub <- long %>% filter(stat == st)
  pos <- sub %>% filter(is.finite(ev) & ev > 0)
  pos_over <- sum(pos$side == "over", na.rm = TRUE)
  pos_under <- sum(pos$side == "under", na.rm = TRUE)
  n_pos <- pos_over + pos_under
  bt <- if (n_pos > 0) stats::binom.test(pos_under, n_pos, p = 0.5) else NULL

  stale_test <- .safe_fisher_or(
    side_vec = pos$side,
    bucket_vec = ifelse(pos$is_stale %in% TRUE, "stale", ifelse(pos$is_stale %in% FALSE, "fresh", "missing")),
    stale_label = "stale",
    fresh_label = "fresh"
  )

  age_bucket <- dplyr::case_when(
    !is.finite(pos$line_age_min) ~ "missing",
    pos$line_age_min > 120 ~ "stale_age",
    pos$line_age_min <= 30 ~ "fresh_age",
    TRUE ~ "mid_age"
  )
  age_idx <- age_bucket %in% c("fresh_age", "stale_age")
  age_test <- .safe_fisher_or(
    side_vec = pos$side[age_idx],
    bucket_vec = age_bucket[age_idx],
    stale_label = "stale_age",
    fresh_label = "fresh_age"
  )

  pos_fresh5 <- pos %>% filter(is.finite(line_age_min), line_age_min <= 5)
  pos_stale120 <- pos %>% filter(is.finite(line_age_min), line_age_min > 120)
  n_fresh5 <- nrow(pos_fresh5)
  n_stale120 <- nrow(pos_stale120)
  k_fresh5_under <- sum(pos_fresh5$side == "under", na.rm = TRUE)
  k_stale120_under <- sum(pos_stale120$side == "under", na.rm = TRUE)
  bt_fresh5 <- if (n_fresh5 > 0) stats::binom.test(k_fresh5_under, n_fresh5, p = 0.5) else NULL
  bt_stale120 <- if (n_stale120 > 0) stats::binom.test(k_stale120_under, n_stale120, p = 0.5) else NULL

  tibble(
    stat = st,
    n_rows = nrow(sub) / 2,
    n_pos_ev = n_pos,
    pos_ev_under_share = ifelse(n_pos > 0, pos_under / n_pos, NA_real_),
    pos_ev_under_binom_p = suppressWarnings(as.numeric(bt$p.value %||% NA_real_)),
    pos_ev_under_ci_lo = suppressWarnings(as.numeric((bt$conf.int %||% c(NA_real_, NA_real_))[[1]])),
    pos_ev_under_ci_hi = suppressWarnings(as.numeric((bt$conf.int %||% c(NA_real_, NA_real_))[[2]])),
    stale_flag_test_n = stale_test$n,
    stale_flag_under_share_stale = stale_test$under_share_stale,
    stale_flag_under_share_fresh = stale_test$under_share_fresh,
    stale_flag_odds_ratio = stale_test$odds_ratio,
    stale_flag_p_value = stale_test$p_value,
    line_age_test_n = age_test$n,
    line_age_under_share_stale = age_test$under_share_stale,
    line_age_under_share_fresh = age_test$under_share_fresh,
    line_age_odds_ratio = age_test$odds_ratio,
    line_age_p_value = age_test$p_value,
    fresh5_n_pos_ev = n_fresh5,
    fresh5_under_share = ifelse(n_fresh5 > 0, k_fresh5_under / n_fresh5, NA_real_),
    fresh5_under_p_value = suppressWarnings(as.numeric(bt_fresh5$p.value %||% NA_real_)),
    stale120_n_pos_ev = n_stale120,
    stale120_under_share = ifelse(n_stale120 > 0, k_stale120_under / n_stale120, NA_real_),
    stale120_under_p_value = suppressWarnings(as.numeric(bt_stale120$p.value %||% NA_real_))
  )
})
tests_df <- bind_rows(tests_rows) %>% arrange(stat)

## -----------------------------------------------------------------------------
## 6) Bootstrap CI for mean +EV edge difference (under minus over)
## -----------------------------------------------------------------------------
stats_vec <- sort(unique(as.character(long$stat)))
edge_bootstrap_df <- bind_rows(lapply(seq_along(stats_vec), function(i) {
  .bootstrap_side_mean_diff(long, stat_value = stats_vec[[i]], n_boot = 5000L, seed = 42L + i)
})) %>% arrange(stat)

## -----------------------------------------------------------------------------
## 7) Time-blocked fold stability for +EV under-share skew
## -----------------------------------------------------------------------------
pos_long <- long %>%
  filter(is.finite(ev), ev > 0, side %in% c("over", "under")) %>%
  mutate(fold = .blocked_time_folds(game_date, k = 5L)) %>%
  filter(!is.na(fold))

kfold_side <- pos_long %>%
  group_by(stat, fold) %>%
  summarise(
    n_pos = n(),
    n_under = sum(side == "under", na.rm = TRUE),
    n_over = sum(side == "over", na.rm = TRUE),
    under_share = ifelse(n_pos > 0, n_under / n_pos, NA_real_),
    under_over_ratio = ifelse(n_over > 0, n_under / n_over, NA_real_),
    p_binom_under_gt_0_5 = ifelse(
      n_pos > 0,
      suppressWarnings(as.numeric(stats::binom.test(n_under, n_pos, p = 0.5)$p.value)),
      NA_real_
    ),
    .groups = "drop"
  ) %>%
  arrange(stat, fold)

kfold_summary <- kfold_side %>%
  group_by(stat) %>%
  summarise(
    folds = n(),
    mean_under_share = mean(under_share, na.rm = TRUE),
    sd_under_share = sd(under_share, na.rm = TRUE),
    min_under_share = min(under_share, na.rm = TRUE),
    max_under_share = max(under_share, na.rm = TRUE),
    all_folds_under_gt_0_5 = all(under_share > 0.5, na.rm = TRUE),
    .groups = "drop"
  ) %>%
  arrange(stat)

## -----------------------------------------------------------------------------
## 8) Logistic regression: edge>0 ~ side + stat + source + book + feed_age + line_bucket
## -----------------------------------------------------------------------------
reg_df <- long %>%
  filter(is.finite(ev), side %in% c("over", "under")) %>%
  mutate(
    edge_pos = as.integer(ev > 0),
    side = tolower(trimws(as.character(side))),
    stat = tolower(trimws(as.character(stat))),
    source = tolower(trimws(as.character(source %||% "unknown"))),
    source = ifelse(is.na(source) | !nzchar(source), "unknown", source),
    book = tolower(trimws(as.character(bookmaker %||% "unknown"))),
    book = ifelse(is.na(book) | !nzchar(book), "unknown", book),
    feed_age_bucket = dplyr::case_when(
      !is.finite(line_age_min) ~ "missing",
      line_age_min <= 5 ~ "<=5m",
      line_age_min <= 30 ~ "5-30m",
      line_age_min <= 120 ~ "30-120m",
      TRUE ~ ">120m"
    )
  ) %>%
  group_by(stat) %>%
  mutate(
    line_bucket = ifelse(
      is.finite(line),
      paste0("q", dplyr::ntile(line, 4L)),
      "missing"
    )
  ) %>%
  ungroup()

if (nrow(reg_df) > 0) {
  top_src <- reg_df %>% count(source, sort = TRUE) %>% slice_head(n = 6) %>% pull(source)
  top_book <- reg_df %>% count(book, sort = TRUE) %>% slice_head(n = 8) %>% pull(book)
  reg_df <- reg_df %>%
    mutate(
      source = ifelse(source %in% top_src, source, "other"),
      book = ifelse(book %in% top_book, book, "other")
    )
}

logit_terms <- tibble(
  term = character(),
  estimate = numeric(),
  std_error = numeric(),
  z_value = numeric(),
  p_value = numeric(),
  odds_ratio = numeric(),
  ci_lo = numeric(),
  ci_hi = numeric()
)
logit_effect_tests <- tibble(
  effect = character(),
  df = numeric(),
  deviance = numeric(),
  aic = numeric(),
  p_value = numeric()
)
logit_meta <- tibble(
  n = as.integer(nrow(reg_df)),
  edge_pos_rate = ifelse(nrow(reg_df) > 0, mean(reg_df$edge_pos, na.rm = TRUE), NA_real_),
  converged = FALSE,
  null_deviance = NA_real_,
  residual_deviance = NA_real_,
  aic = NA_real_,
  terms_used = NA_character_,
  skipped_reason = NA_character_
)

logit_skip_reason <- NA_character_

if (nrow(reg_df) > 0) {
  reg_df <- reg_df %>%
    mutate(
      side = factor(side),
      stat = factor(stat),
      source = factor(source),
      book = factor(book),
      feed_age_bucket = factor(feed_age_bucket),
      line_bucket = factor(line_bucket)
    )
}

if (nrow(reg_df) < 500L) {
  logit_skip_reason <- sprintf("insufficient_rows:%d", nrow(reg_df))
} else if (length(unique(reg_df$edge_pos)) != 2L) {
  logit_skip_reason <- "single_edge_class"
} else {
  candidate_terms <- c("side", "stat", "source", "book", "feed_age_bucket", "line_bucket")
  varying_terms <- candidate_terms[vapply(candidate_terms, function(col) {
    nlevels(base::droplevels(reg_df[[col]])) >= 2L
  }, logical(1))]

  if (length(varying_terms) == 0L) {
    logit_skip_reason <- "no_varying_predictors"
  } else {
    fit_formula <- stats::reformulate(varying_terms, response = "edge_pos")
    fit <- tryCatch(
      stats::glm(
        fit_formula,
        data = reg_df,
        family = stats::binomial(link = "logit")
      ),
      error = function(e) {
        logit_skip_reason <<- paste0("glm_error: ", conditionMessage(e))
        NULL
      }
    )
    if (!is.null(fit)) {
      sm <- summary(fit)
      cf <- sm$coefficients
      if (is.matrix(cf) && nrow(cf) > 0) {
        logit_terms <- as_tibble(cf, rownames = "term") %>%
          rename(
            estimate = Estimate,
            std_error = `Std. Error`,
            z_value = `z value`,
            p_value = `Pr(>|z|)`
          ) %>%
          mutate(
            odds_ratio = exp(estimate),
            ci_lo = exp(estimate - 1.96 * std_error),
            ci_hi = exp(estimate + 1.96 * std_error)
          ) %>%
          arrange(p_value)
      }
      drop_tbl <- tryCatch(stats::drop1(fit, test = "Chisq"), error = function(e) NULL)
      if (is.matrix(drop_tbl) || is.data.frame(drop_tbl)) {
        dt <- as.data.frame(drop_tbl, stringsAsFactors = FALSE)
        dt$effect <- rownames(dt)
        rownames(dt) <- NULL
        if (all(c("effect", "Df", "Deviance", "AIC", "Pr(>Chi)") %in% names(dt))) {
          logit_effect_tests <- dt %>%
            transmute(
              effect = as.character(effect),
              df = suppressWarnings(as.numeric(Df)),
              deviance = suppressWarnings(as.numeric(Deviance)),
              aic = suppressWarnings(as.numeric(AIC)),
              p_value = suppressWarnings(as.numeric(`Pr(>Chi)`))
            ) %>%
            filter(effect != "<none>")
        }
      }
      logit_meta <- tibble(
        n = as.integer(nrow(reg_df)),
        edge_pos_rate = mean(reg_df$edge_pos, na.rm = TRUE),
        converged = isTRUE(fit$converged),
        null_deviance = suppressWarnings(as.numeric(fit$null.deviance %||% NA_real_)),
        residual_deviance = suppressWarnings(as.numeric(fit$deviance %||% NA_real_)),
        aic = suppressWarnings(as.numeric(stats::AIC(fit))),
        terms_used = paste(varying_terms, collapse = " + "),
        skipped_reason = if (isTRUE(fit$converged)) NA_character_ else "glm_not_converged"
      )
    }
  }
}

if (is.na(logit_meta$skipped_reason[[1]]) && isTRUE(nzchar(logit_skip_reason %||% ""))) {
  logit_meta$skipped_reason[[1]] <- logit_skip_reason
}
if (is.na(logit_meta$terms_used[[1]]) && exists("varying_terms") && length(varying_terms) > 0L) {
  logit_meta$terms_used[[1]] <- paste(varying_terms, collapse = " + ")
}

## -----------------------------------------------------------------------------
## Write CSV outputs
## -----------------------------------------------------------------------------
dir.create("output", recursive = TRUE, showWarnings = FALSE)
.write_atomic_csv(side_balance, file.path("output", "audit_ou_side_balance_latest.csv"))
.write_atomic_csv(roi_side, file.path("output", "audit_ou_side_roi_latest.csv"))
.write_atomic_csv(scoring_side, file.path("output", "audit_ou_scoring_latest.csv"))
.write_atomic_csv(fresh_source, file.path("output", "audit_ou_freshness_source_latest.csv"))
.write_atomic_csv(line_age_summary, file.path("output", "audit_ou_line_age_latest.csv"))
.write_atomic_csv(minutes_bucket_summary, file.path("output", "audit_ou_minutes_bucket_latest.csv"))
.write_atomic_csv(n_games_bucket_summary, file.path("output", "audit_ou_n_games_bucket_latest.csv"))
.write_atomic_csv(tests_df, file.path("output", "audit_ou_tests_latest.csv"))
.write_atomic_csv(edge_bootstrap_df, file.path("output", "audit_ou_edge_bootstrap_latest.csv"))
.write_atomic_csv(kfold_side, file.path("output", "audit_ou_skew_kfold_latest.csv"))
.write_atomic_csv(kfold_summary, file.path("output", "audit_ou_skew_kfold_summary_latest.csv"))
.write_atomic_csv(logit_terms, file.path("output", "audit_ou_logit_terms_latest.csv"))
.write_atomic_csv(logit_effect_tests, file.path("output", "audit_ou_logit_effects_latest.csv"))
.write_atomic_csv(logit_meta, file.path("output", "audit_ou_logit_meta_latest.csv"))

## -----------------------------------------------------------------------------
## Write audit markdown
## -----------------------------------------------------------------------------
audit_date <- format(Sys.Date(), "%Y-%m-%d")
doc_path <- file.path("docs", "audits", sprintf("AUDIT_OVER_UNDER_SKEW_%s.md", audit_date))
dir.create(dirname(doc_path), recursive = TRUE, showWarnings = FALSE)

line_ts_parse <- sum(!is.na(props$line_ts))
tip_ts_parse <- sum(!is.na(props$tip_ts))
line_age_valid <- sum(is.finite(props$line_age_min))
minutes_valid <- sum(is.finite(props$minutes_value))
n_games_valid <- sum(is.finite(props$n_games_value))

under_signal <- tests_df %>%
  mutate(
    significant_under = is.finite(pos_ev_under_binom_p) &
      (pos_ev_under_binom_p < 0.05) &
      (pos_ev_under_ci_lo > 0.5)
  )

stale_signal <- tests_df %>%
  mutate(
    stale_flag_assoc = is.finite(stale_flag_p_value) & stale_flag_p_value < 0.05,
    line_age_assoc = is.finite(line_age_p_value) & line_age_p_value < 0.05
  )

fresh5_signal <- tests_df %>%
  mutate(
    fresh_under_significant = is.finite(fresh5_under_p_value) &
      fresh5_under_p_value < 0.05 &
      fresh5_under_share > 0.5
  )

global_note <- if (any(under_signal$significant_under %in% TRUE, na.rm = TRUE)) {
  "Under-heavy +EV signal is statistically present in at least one stat."
} else {
  "Under-heavy +EV signal is not statistically established at p<0.05 in this window."
}

freshness_note <- if (any(stale_signal$stale_flag_assoc %in% TRUE | stale_signal$line_age_assoc %in% TRUE, na.rm = TRUE)) {
  "At least one freshness test is significant; stale/age effects should be treated as a plausible contributor."
} else {
  "Freshness attribution tests are not significant in this window; skew is more consistent with market/pricing structure than stale-line concentration."
}

fresh_only_note <- if (any(fresh5_signal$fresh_under_significant %in% TRUE, na.rm = TRUE)) {
  "Under-skew remains significant even on fresh (<=5m age) lines for at least one stat, so stale lines are not the sole driver."
} else {
  "Fresh-only (<=5m age) lines do not show significant under-skew in this window."
}

out <- c(
  sprintf("# Over/Under Skew Audit (%s)", audit_date),
  "",
  "## Pre-Registered Strict Plan",
  "1. Use latest real resolved walk-forward archive only (no synthetic rows, no fabricated outcomes).",
  "2. Restrict to player props: points/rebounds/assists; exclude pushes.",
  "3. Compute side-skew metrics (+EV over vs under, realized ROI, model-vs-market scoring by side).",
  "4. Attribute skew versus freshness/source using `is_stale`, line age to tip-off, source and bookmaker slices.",
  "5. Run strict significance checks (binomial under-share and Fisher exact stale/fresh contrasts).",
  "6. Estimate bootstrap CI for mean +EV edge difference (under - over) by stat.",
  "7. Check time-blocked fold stability for +EV under-share skew.",
  "8. Fit logistic model: edge>0 ~ side + stat + source + book + feed_age_bucket + line_bucket.",
  "9. If no pipeline defect is proven, report blocker-grade diagnosis without threshold/model gate relaxation.",
  "",
  "## Scope",
  sprintf("- Source file: `%s`", input_file),
  sprintf("- Resolved non-push rows (points/rebounds/assists): %d", nrow(props)),
  sprintf("- Line timestamp parse: %d/%d", line_ts_parse, nrow(props)),
  sprintf("- Commence timestamp parse: %d/%d", tip_ts_parse, nrow(props)),
  sprintf("- Valid line-age rows: %d/%d", line_age_valid, nrow(props)),
  sprintf("- Valid minutes-context rows: %d/%d", minutes_valid, nrow(props)),
  "",
  "## Side Balance (resolved, +EV counts)",
  "Source: `output/audit_ou_side_balance_latest.csv`",
  ""
)

for (i in seq_len(nrow(side_balance))) {
  r <- side_balance[i, ]
  out <- c(out, sprintf(
    "- `%s`: rows=%d | actual_over=%s | +EV over=%d under=%d (ratio=%s) | model-market over=%s under=%s",
    as.character(r$stat), as.integer(r$resolved_rows), .fmt_pct(r$actual_over_rate),
    as.integer(r$pos_ev_over_n), as.integer(r$pos_ev_under_n), .fmt(r$pos_ev_under_over_ratio, 3),
    .fmt(r$mean_model_minus_market_over, 4), .fmt(r$mean_model_minus_market_under, 4)
  ))
}

out <- c(out, "", "## Realized ROI By Side (+EV picks only)", "Source: `output/audit_ou_side_roi_latest.csv`", "")
for (i in seq_len(nrow(roi_side))) {
  r <- roi_side[i, ]
  out <- c(out, sprintf(
    "- `%s/%s`: bets=%d | stake_u=%s | profit_u=%s | ROI=%s",
    as.character(r$stat), as.character(r$side), as.integer(r$n_bets),
    .fmt(r$total_stake_units, 2), .fmt(r$profit_units, 2), .fmt_pct(r$roi_units, 2)
  ))
}

out <- c(out, "", "## Model vs Market Proper Scoring By Side", "Source: `output/audit_ou_scoring_latest.csv`", "")
for (i in seq_len(nrow(scoring_side))) {
  r <- scoring_side[i, ]
  out <- c(out, sprintf(
    "- `%s/%s` (n=%d): model ll=%s brier=%s ece=%s | delta ll(model-market)=%s delta brier=%s delta ece=%s",
    as.character(r$stat), as.character(r$side), as.integer(r$n),
    .fmt(r$logloss_model, 4), .fmt(r$brier_model, 4), .fmt(r$ece_model, 4),
    .fmt(r$delta_logloss_model_minus_market, 4),
    .fmt(r$delta_brier_model_minus_market, 4),
    .fmt(r$delta_ece_model_minus_market, 4)
  ))
}

out <- c(out, "", "## Freshness / Source Attribution", "Sources:", "- `output/audit_ou_line_age_latest.csv`", "- `output/audit_ou_freshness_source_latest.csv`", "")
top_age <- line_age_summary %>% arrange(desc(rows)) %>% head(10)
for (i in seq_len(nrow(top_age))) {
  r <- top_age[i, ]
  out <- c(out, sprintf(
    "- `%s | %s | %s`: rows=%d | median_age=%s min | p90_age=%s min | age>60m=%s | stale_flag=%s",
    as.character(r$stat), as.character(r$source), as.character(r$bookmaker), as.integer(r$rows),
    .fmt(r$median_line_age_min, 1), .fmt(r$p90_line_age_min, 1),
    .fmt_pct(r$age_gt_60m_share, 1), .fmt_pct(r$stale_flag_share, 1)
  ))
}

out <- c(out, "", "## Minutes-Bucket Slice (+EV picks only)", "Source: `output/audit_ou_minutes_bucket_latest.csv`", "")
for (i in seq_len(nrow(minutes_bucket_summary))) {
  r <- minutes_bucket_summary[i, ]
  out <- c(out, sprintf(
    "- `%s | %s`: rows=%d | under_share=%s | mean_ev=%s | model-market=%s | stale=%s | age>120m=%s",
    as.character(r$stat), as.character(r$minutes_bucket), as.integer(r$rows),
    .fmt_pct(r$under_share, 2), .fmt(r$mean_ev, 4), .fmt(r$mean_model_minus_market, 4),
    .fmt_pct(r$stale_share, 1), .fmt_pct(r$age_gt_120_share, 1)
  ))
}

out <- c(out, "", "## N-Games Slice (+EV picks only)", "Source: `output/audit_ou_n_games_bucket_latest.csv`", "")
for (i in seq_len(nrow(n_games_bucket_summary))) {
  r <- n_games_bucket_summary[i, ]
  out <- c(out, sprintf(
    "- `%s | %s`: rows=%d | under_share=%s | mean_ev=%s | model-market=%s | stale=%s | age>120m=%s",
    as.character(r$stat), as.character(r$n_games_bucket), as.integer(r$rows),
    .fmt_pct(r$under_share, 2), .fmt(r$mean_ev, 4), .fmt(r$mean_model_minus_market, 4),
    .fmt_pct(r$stale_share, 1), .fmt_pct(r$age_gt_120_share, 1)
  ))
}

out <- c(out, "", "## Statistical Tests (Strict Attribution)", "Source: `output/audit_ou_tests_latest.csv`", "")
for (i in seq_len(nrow(tests_df))) {
  r <- tests_df[i, ]
  out <- c(out, sprintf(
    "- `%s`: +EV under share=%s (95%% CI [%s, %s], p=%s) | stale_flag OR=%s (p=%s) | line_age OR=%s (p=%s) | fresh<=5m under=%s (n=%d, p=%s) | age>120m under=%s (n=%d, p=%s)",
    as.character(r$stat), .fmt_pct(r$pos_ev_under_share, 2),
    .fmt(r$pos_ev_under_ci_lo, 4), .fmt(r$pos_ev_under_ci_hi, 4), .fmt(r$pos_ev_under_binom_p, 6),
    .fmt(r$stale_flag_odds_ratio, 3), .fmt(r$stale_flag_p_value, 6),
    .fmt(r$line_age_odds_ratio, 3), .fmt(r$line_age_p_value, 6),
    .fmt_pct(r$fresh5_under_share, 2), as.integer(r$fresh5_n_pos_ev), .fmt(r$fresh5_under_p_value, 6),
    .fmt_pct(r$stale120_under_share, 2), as.integer(r$stale120_n_pos_ev), .fmt(r$stale120_under_p_value, 6)
  ))
}

out <- c(out, "", "## Bootstrap Edge Difference (+EV only)", "Source: `output/audit_ou_edge_bootstrap_latest.csv`", "")
for (i in seq_len(nrow(edge_bootstrap_df))) {
  r <- edge_bootstrap_df[i, ]
  out <- c(out, sprintf(
    "- `%s`: mean_under=%s mean_over=%s diff(under-over)=%s 95%% CI [%s, %s] p=%s (n_under=%d n_over=%d)",
    as.character(r$stat),
    .fmt(r$mean_under, 5), .fmt(r$mean_over, 5), .fmt(r$diff_under_minus_over, 5),
    .fmt(r$ci_lo, 5), .fmt(r$ci_hi, 5), .fmt(r$p_two_sided, 6),
    as.integer(r$n_under), as.integer(r$n_over)
  ))
}

out <- c(out, "", "## Time-Blocked K-Fold Skew Stability", "Sources:", "- `output/audit_ou_skew_kfold_latest.csv`", "- `output/audit_ou_skew_kfold_summary_latest.csv`", "")
for (i in seq_len(nrow(kfold_summary))) {
  r <- kfold_summary[i, ]
  out <- c(out, sprintf(
    "- `%s`: folds=%d mean_under_share=%s sd=%s min=%s max=%s all_folds_under_gt_0.5=%s",
    as.character(r$stat), as.integer(r$folds),
    .fmt_pct(r$mean_under_share, 2), .fmt(r$sd_under_share, 4),
    .fmt_pct(r$min_under_share, 2), .fmt_pct(r$max_under_share, 2),
    ifelse(isTRUE(r$all_folds_under_gt_0_5), "yes", "no")
  ))
}

out <- c(out, "", "## Logistic Regression (edge>0)", "Sources:", "- `output/audit_ou_logit_meta_latest.csv`", "- `output/audit_ou_logit_effects_latest.csv`", "- `output/audit_ou_logit_terms_latest.csv`", "")
if (nrow(logit_meta) > 0) {
  r <- logit_meta[1, ]
  out <- c(out, sprintf(
    "- model_n=%d edge_pos_rate=%s converged=%s null_dev=%s resid_dev=%s AIC=%s | terms=%s | skipped_reason=%s",
    as.integer(r$n), .fmt_pct(r$edge_pos_rate, 2), ifelse(isTRUE(r$converged), "yes", "no"),
    .fmt(r$null_deviance, 3), .fmt(r$residual_deviance, 3), .fmt(r$aic, 3),
    as.character(r$terms_used %||% "NA"), as.character(r$skipped_reason %||% "NA")
  ))
}
if (nrow(logit_effect_tests) > 0) {
  eff_top <- logit_effect_tests %>% filter(effect != "<none>") %>% arrange(p_value) %>% head(8)
  out <- c(out, "- Effect tests (Chi-square drop1):")
  for (i in seq_len(nrow(eff_top))) {
    r <- eff_top[i, ]
    out <- c(out, sprintf("  - `%s`: p=%s dev=%s df=%s", as.character(r$effect), .fmt(r$p_value, 6), .fmt(r$deviance, 3), .fmt(r$df, 0)))
  }
}

out <- c(
  out,
  "",
  "## Interpretation",
  paste0("- ", global_note),
  paste0("- ", freshness_note),
  paste0("- ", fresh_only_note),
  sprintf("- Parsed `minutes_value` rows: %d | parsed `n_games_value` rows: %d.", minutes_valid, n_games_valid),
  "- `is_stale` is a runtime freshness flag and may be saturated in historical replays; line-age-to-tip is used as the primary stale-proxy for this audit.",
  "- No calibration/coverage thresholds were changed in this audit pass.",
  "",
  "## Determinism",
  "- All outputs overwrite fixed `*_latest.csv` paths.",
  "- No temp artifact retention and no synthetic data paths used."
)

tmp_doc <- paste0(doc_path, ".tmp")
writeLines(out, tmp_doc)
ok <- file.rename(tmp_doc, doc_path)
if (!isTRUE(ok)) {
  file.copy(tmp_doc, doc_path, overwrite = TRUE)
  unlink(tmp_doc, force = TRUE)
}

message("Wrote: ", file.path("output", "audit_ou_side_balance_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_side_roi_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_scoring_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_freshness_source_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_line_age_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_minutes_bucket_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_n_games_bucket_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_tests_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_edge_bootstrap_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_skew_kfold_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_skew_kfold_summary_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_logit_terms_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_logit_effects_latest.csv"))
message("Wrote: ", file.path("output", "audit_ou_logit_meta_latest.csv"))
message("Wrote: ", doc_path)
