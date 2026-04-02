#!/usr/bin/env Rscript
## =============================================================================
## Backtest EV Balance + Calibration Audit
## =============================================================================
## Standalone script: no source() dependencies.
## Inputs:  backtest/results/walk_forward_*.csv (latest resolved rows)
## Outputs: output/audit_ev_side_split_latest.csv
##          output/audit_model_tiers_latest.csv
##          output/audit_team_markets_latest.csv
##          output/audit_calibration_slope_latest.csv
##          docs/audits/AUDIT_EV_BALANCE_{date}.md
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

.pick_resolved_walk_forward <- function(dir = "backtest/results") {
  files <- sort(list.files(dir, pattern = "^walk_forward_\\d{4}-\\d{2}-\\d{2}_\\d{4}-\\d{2}-\\d{2}\\.csv$", full.names = TRUE))
  if (length(files) == 0L) stop("No walk_forward_*.csv found in ", dir)
  meta <- lapply(files, function(f) {
    dd <- tryCatch(read.csv(f, stringsAsFactors = FALSE), error = function(e) data.frame())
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
  if (nrow(cand) == 0L) stop("No walk_forward file contains resolved non-push points/rebounds/assists rows.")
  as.character(cand$file[[1]])
}

## Sprint 21: source shared metric functions instead of inline defs
source(file.path("R", "eval_utils.R"))

bootstrap_delta <- function(p_a, p_b, y, n_boot = 500L, seed = 42L) {
  p_a <- clamp_p(p_a); p_b <- clamp_p(p_b); y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p_a) & !is.na(p_b) & !is.na(y)
  p_a <- p_a[ok]; p_b <- p_b[ok]; y <- y[ok]
  n <- length(y)
  if (n < 50L) return(list(brier_delta = NA_real_, brier_ci = c(NA_real_, NA_real_),
                            logloss_delta = NA_real_, logloss_ci = c(NA_real_, NA_real_), n = n))
  set.seed(as.integer(seed))
  bd <- numeric(n_boot); ld <- numeric(n_boot)
  for (i in seq_len(n_boot)) {
    idx <- sample.int(n, n, replace = TRUE)
    bd[[i]] <- mean((p_a[idx] - y[idx])^2) - mean((p_b[idx] - y[idx])^2)
    ll_a <- -mean(y[idx]*log(clamp_p(p_a[idx])) + (1-y[idx])*log(1-clamp_p(p_a[idx])))
    ll_b <- -mean(y[idx]*log(clamp_p(p_b[idx])) + (1-y[idx])*log(1-clamp_p(p_b[idx])))
    ld[[i]] <- ll_a - ll_b
  }
  bci <- stats::quantile(bd, c(0.025, 0.975), na.rm = TRUE, names = FALSE)
  lci <- stats::quantile(ld, c(0.025, 0.975), na.rm = TRUE, names = FALSE)
  list(brier_delta = mean(bd, na.rm = TRUE), brier_ci = bci,
       logloss_delta = mean(ld, na.rm = TRUE), logloss_ci = lci, n = n)
}

## ---- Load data ---------------------------------------------------------------
bt_dir <- "backtest/results"
bt_file <- .pick_resolved_walk_forward(bt_dir)
message("Loading: ", bt_file)
df <- read.csv(bt_file, stringsAsFactors = FALSE)
message(sprintf("Total rows: %d", nrow(df)))

## Resolved props
props <- df %>%
  filter(projection_domain == "player_props",
         stat %in% c("points", "rebounds", "assists"),
         !is.na(actual_over)) %>%
  mutate(
    actual_over = suppressWarnings(as.numeric(actual_over)),
    prob_over      = suppressWarnings(as.numeric(prob_over)),
    blended_prob_over = suppressWarnings(as.numeric(blended_prob_over)),
    prob_over_recal = suppressWarnings(as.numeric(prob_over_recal)),
    market_prob_over = suppressWarnings(as.numeric(market_prob_over)),
    ev_over  = suppressWarnings(as.numeric(ev_over)),
    ev_under = suppressWarnings(as.numeric(ev_under))
  ) %>%
  filter(actual_over %in% c(0, 1))

message(sprintf("Resolved prop rows: %d", nrow(props)))

## ---- 1. EV side split --------------------------------------------------------
ev_split <- props %>%
  group_by(stat) %>%
  summarise(
    n_total        = n(),
    actual_over_rate = mean(actual_over, na.rm = TRUE),
    mean_market_prob = mean(market_prob_over, na.rm = TRUE),
    mean_model_blend = mean(blended_prob_over, na.rm = TRUE),
    mean_model_recal = mean(prob_over_recal, na.rm = TRUE),
    pos_ev_over_n  = sum(!is.na(ev_over)  & ev_over  > 0, na.rm = TRUE),
    pos_ev_under_n = sum(!is.na(ev_under) & ev_under > 0, na.rm = TRUE),
    mean_ev_over   = mean(ev_over[ev_over > 0],   na.rm = TRUE),
    mean_ev_under  = mean(ev_under[ev_under > 0], na.rm = TRUE),
    ev_imbalance_ratio = round(
      sum(!is.na(ev_under) & ev_under > 0) /
      pmax(sum(!is.na(ev_over) & ev_over > 0), 1), 3),
    .groups = "drop"
  )

## ---- 2. Model tier metrics ---------------------------------------------------
tier_rows <- lapply(unique(props$stat), function(s) {
  sub <- props %>% filter(stat == s)
  y <- sub$actual_over
  tiers <- list(raw = sub$prob_over, blended = sub$blended_prob_over,
                recal = sub$prob_over_recal, market = sub$market_prob_over)
  base_rows <- lapply(names(tiers), function(nm) {
    p <- tiers[[nm]]
    ok <- !is.na(p) & !is.na(y)
    tibble(
      stat = s, tier = nm,
      n = sum(ok),
      brier   = brier(p[ok], y[ok]),
      logloss = logloss(p[ok], y[ok]),
      ece     = ece(p[ok], y[ok]),
      mean_pred = mean(p[ok], na.rm = TRUE)
    )
  })
  ## Bootstrap deltas vs market
  mk <- sub$market_prob_over; ok_m <- !is.na(mk) & !is.na(y)
  boot_blend <- bootstrap_delta(sub$blended_prob_over[ok_m], mk[ok_m], y[ok_m])
  boot_recal  <- bootstrap_delta(sub$prob_over_recal[ok_m],  mk[ok_m], y[ok_m])
  base_df <- bind_rows(base_rows) %>%
    mutate(
      brier_delta_vs_market   = NA_real_, brier_ci_low = NA_real_, brier_ci_high = NA_real_,
      logloss_delta_vs_market = NA_real_, logloss_ci_low = NA_real_, logloss_ci_high = NA_real_
    )
  ## Annotate blended and recal rows with bootstrap deltas
  base_df$brier_delta_vs_market[base_df$tier == "blended"]   <- boot_blend$brier_delta
  base_df$brier_ci_low[base_df$tier == "blended"]            <- boot_blend$brier_ci[[1]]
  base_df$brier_ci_high[base_df$tier == "blended"]           <- boot_blend$brier_ci[[2]]
  base_df$logloss_delta_vs_market[base_df$tier == "blended"] <- boot_blend$logloss_delta
  base_df$logloss_ci_low[base_df$tier == "blended"]          <- boot_blend$logloss_ci[[1]]
  base_df$logloss_ci_high[base_df$tier == "blended"]         <- boot_blend$logloss_ci[[2]]
  base_df$brier_delta_vs_market[base_df$tier == "recal"]     <- boot_recal$brier_delta
  base_df$brier_ci_low[base_df$tier == "recal"]              <- boot_recal$brier_ci[[1]]
  base_df$brier_ci_high[base_df$tier == "recal"]             <- boot_recal$brier_ci[[2]]
  base_df$logloss_delta_vs_market[base_df$tier == "recal"]   <- boot_recal$logloss_delta
  base_df$logloss_ci_low[base_df$tier == "recal"]            <- boot_recal$logloss_ci[[1]]
  base_df$logloss_ci_high[base_df$tier == "recal"]           <- boot_recal$logloss_ci[[2]]
  base_df
})
tier_df <- bind_rows(tier_rows)

## ---- 3. Calibration slope/intercept ------------------------------------------
cal_rows <- lapply(unique(props$stat), function(s) {
  sub <- props %>% filter(stat == s)
  y <- sub$actual_over
  tiers <- list(blended = sub$blended_prob_over, recal = sub$prob_over_recal,
                market = sub$market_prob_over)
  bind_rows(lapply(names(tiers), function(nm) {
    cf <- calibration_fit(tiers[[nm]], y)
    tibble(stat = s, tier = nm, slope = cf$slope, intercept = cf$intercept)
  }))
})
cal_df <- bind_rows(cal_rows)

## ---- 4. Team markets ---------------------------------------------------------
team_rows <- df %>%
  filter(projection_domain == "team_markets", !is.na(actual_over)) %>%
  mutate(
    actual_over  = suppressWarnings(as.numeric(actual_over)),
    blended_prob = suppressWarnings(as.numeric(blended_prob)),
    market_prob  = suppressWarnings(as.numeric(market_prob)),
    market_type  = as.character(market_type %||% "unknown")
  ) %>%
  filter(actual_over %in% c(0, 1))

team_df <- team_rows %>%
  group_by(market_type) %>%
  summarise(
    n              = n(),
    actual_rate    = mean(actual_over, na.rm = TRUE),
    brier_model    = brier(blended_prob, actual_over),
    brier_market   = brier(market_prob, actual_over),
    logloss_model  = logloss(blended_prob, actual_over),
    logloss_market = logloss(market_prob, actual_over),
    ece_model      = ece(blended_prob, actual_over),
    ece_market     = ece(market_prob, actual_over),
    mean_model     = mean(blended_prob, na.rm = TRUE),
    mean_market    = mean(market_prob, na.rm = TRUE),
    .groups = "drop"
  )

## ---- 5. Market symmetry test -------------------------------------------------
## Tests whether market implied probabilities are centred at 0.50 per stat.
## This distinguishes structural from model-side EV skew:
##   symmetry_gap < -0.02 → market prices overs as less likely (structural under-bias)
##   symmetry_gap ≈  0    → market is symmetric; model under-bias is calibration issue
##   symmetry_gap > +0.02 → market prices overs as more likely (structural over-bias)
mkt_sym <- props %>%
  group_by(stat) %>%
  summarise(
    n                   = n(),
    mean_market_prob_over = mean(market_prob_over, na.rm = TRUE),
    mean_actual_over    = mean(actual_over, na.rm = TRUE),
    symmetry_gap        = round(mean(market_prob_over, na.rm = TRUE) - 0.50, 4),
    interpretation      = dplyr::case_when(
      mean(market_prob_over, na.rm = TRUE) < 0.48 ~ "structural_under_bias",
      mean(market_prob_over, na.rm = TRUE) > 0.52 ~ "structural_over_bias",
      TRUE                                         ~ "market_symmetric"
    ),
    .groups = "drop"
  )
message("\nMarket Symmetry by Stat:")
for (i in seq_len(nrow(mkt_sym))) {
  r <- mkt_sym[i, ]
  message(sprintf("  %s: mean_mkt_prob_over=%.4f  symmetry_gap=%+.4f  -> %s",
                  r$stat, r$mean_market_prob_over, r$symmetry_gap, r$interpretation))
}

## ---- Write CSVs --------------------------------------------------------------
if (!dir.exists("output")) dir.create("output", recursive = TRUE)
write.csv(ev_split, "output/audit_ev_side_split_latest.csv", row.names = FALSE)
write.csv(tier_df,  "output/audit_model_tiers_latest.csv",   row.names = FALSE)
write.csv(cal_df,   "output/audit_calibration_slope_latest.csv", row.names = FALSE)
write.csv(team_df,  "output/audit_team_markets_latest.csv",   row.names = FALSE)
write.csv(mkt_sym,  "output/audit_market_symmetry_latest.csv", row.names = FALSE)
message("Audit CSVs written to output/")

## ---- Write audit doc ---------------------------------------------------------
audit_date <- format(Sys.Date(), "%Y-%m-%d")
doc_path <- file.path("docs", "audits", sprintf("AUDIT_EV_BALANCE_%s.md", audit_date))
if (!dir.exists(dirname(doc_path))) dir.create(dirname(doc_path), recursive = TRUE)

fmt_r <- function(x, d = 4) ifelse(is.na(x), "NA", formatC(round(x, d), format = "f", digits = d))
fmt_n <- function(x) formatC(as.integer(x), format = "d", big.mark = ",")

lines_out <- c(
  sprintf("# EV Balance + Calibration Audit (%s)", audit_date),
  "",
  "## Scope",
  sprintf("- Source: `%s`", bt_file),
  sprintf("- Resolved prop rows: %s  |  Team market rows: %s",
          fmt_n(nrow(props)), fmt_n(nrow(team_rows))),
  "",
  "## EV Side Split (resolved props)",
  "Source: `output/audit_ev_side_split_latest.csv`",
  "",
  paste(c(sprintf("| %-12s", "stat"), sprintf("%8s", c("n", "actual%", "market%", "blend%", "recal%",
                                                         "+EV over", "+EV under", "ratio"))),
        collapse = " ") |> trimws(),
  paste(c(sprintf("| %-12s", "---"), sprintf("%8s", rep("---", 8))), collapse = " ") |> trimws()
)
for (i in seq_len(nrow(ev_split))) {
  r <- ev_split[i, ]
  lines_out <- c(lines_out, sprintf(
    "| %-12s %8d %7.1f%% %7.1f%% %7.1f%% %7.1f%% %9d %9d %7.2f",
    r$stat, r$n_total,
    r$actual_over_rate*100, r$mean_market_prob*100,
    r$mean_model_blend*100, r$mean_model_recal*100,
    r$pos_ev_over_n, r$pos_ev_under_n, r$ev_imbalance_ratio))
}

lines_out <- c(lines_out, "",
  "## Model Tier Metrics (per stat, blended/recal vs market)",
  "Source: `output/audit_model_tiers_latest.csv`",
  "",
  "Bootstrap 95% CI on delta_brier and delta_logloss (model-vs-market), 500 resamples.",
  "Negative delta = model better than market.",
  "")
for (s in unique(tier_df$stat)) {
  lines_out <- c(lines_out, sprintf("### %s", s))
  sub <- tier_df %>% filter(stat == s)
  for (j in seq_len(nrow(sub))) {
    r <- sub[j, ]
    lines_out <- c(lines_out, sprintf(
      "- `%s` (n=%d): brier=%s  logloss=%s  ece=%s  delta_brier=%s [%s, %s]",
      r$tier, r$n, fmt_r(r$brier), fmt_r(r$logloss), fmt_r(r$ece),
      fmt_r(r$brier_delta_vs_market), fmt_r(r$brier_ci_low), fmt_r(r$brier_ci_high)))
  }
  lines_out <- c(lines_out, "")
}

lines_out <- c(lines_out,
  "## Team Markets by Type",
  "Source: `output/audit_team_markets_latest.csv`",
  "")
for (i in seq_len(nrow(team_df))) {
  r <- team_df[i, ]
  lines_out <- c(lines_out, sprintf(
    "- `%s` (n=%d): model brier=%s vs market=%s | model ll=%s vs market=%s",
    r$market_type, r$n, fmt_r(r$brier_model), fmt_r(r$brier_market),
    fmt_r(r$logloss_model), fmt_r(r$logloss_market)))
}

lines_out <- c(lines_out, "",
  "## Calibration Slope/Intercept",
  "Source: `output/audit_calibration_slope_latest.csv`",
  "Well-calibrated: slope=1.0, intercept=0.0",
  "")
for (i in seq_len(nrow(cal_df))) {
  r <- cal_df[i, ]
  lines_out <- c(lines_out, sprintf(
    "- `%s/%s`: slope=%s  intercept=%s",
    r$stat, r$tier, fmt_r(r$slope, 3), fmt_r(r$intercept, 3)))
}

lines_out <- c(lines_out, "",
  "## Market Symmetry by Stat",
  "Source: `output/audit_market_symmetry_latest.csv`",
  "Tests whether market implied P(over) is centred at 0.50.",
  "symmetry_gap < -0.02 = market prices overs as < 50-50 (validates model under-bias).",
  "symmetry_gap ≈ 0     = market symmetric; model under-bias is a calibration concern.",
  "")
for (i in seq_len(nrow(mkt_sym))) {
  r <- mkt_sym[i, ]
  lines_out <- c(lines_out, sprintf(
    "- `%s` (n=%d): mean_mkt_prob_over=%s  symmetry_gap=%s  -> %s",
    r$stat, r$n, fmt_r(r$mean_market_prob_over, 4), fmt_r(r$symmetry_gap, 4),
    r$interpretation))
}

writeLines(lines_out, doc_path)
message("Audit doc written to: ", doc_path)
message("Done.")
