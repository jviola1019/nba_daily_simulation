## Statistical Testing: EV Balance & Calibration
## Tests: chi-squared for EV side balance, binomial test for over/under rates,
## Wilcoxon for model-vs-market Brier, calibration slope significance

cat("=== Statistical Testing: EV Balance & Calibration ===\n\n")

bt <- read.csv("backtest/results/walk_forward_2026-01-04_2026-03-24.csv",
               stringsAsFactors = FALSE)
## Filter to resolved player props with actual_over available
bt <- bt[!is.na(bt$actual_over) & bt$projection_domain == "player_props", ]
cat("Resolved player prop rows:", nrow(bt), "\n\n")

## ---- 1. Over/Under Actual Rate per Stat (Binomial test vs 0.50) ----
cat("--- 1. Binomial Test: Actual Over Rate vs 0.50 ---\n")
for (s in c("points", "assists", "rebounds")) {
  sub <- bt[bt$stat == s, ]
  n <- nrow(sub)
  if (n == 0) next
  n_over <- sum(sub$actual_over == 1, na.rm = TRUE)
  bt_res <- binom.test(n_over, n, p = 0.50)
  cat(sprintf("  %s: actual_over=%d/%d (%.1f%%) p=%.4f [%.3f, %.3f]\n",
    s, n_over, n, 100 * n_over / n,
    bt_res$p.value, bt_res$conf.int[1], bt_res$conf.int[2]))
}

## ---- 2. EV Side Balance Chi-Squared per Stat ----
cat("\n--- 2. Chi-Squared: +EV Over vs +EV Under Balance ---\n")
for (s in c("points", "assists", "rebounds")) {
  sub <- bt[bt$stat == s, ]
  ev_over <- sub$ev_over
  ev_under <- sub$ev_under
  n_pos_over <- sum(!is.na(ev_over) & ev_over > 0)
  n_pos_under <- sum(!is.na(ev_under) & ev_under > 0)
  total <- n_pos_over + n_pos_under
  if (total < 5) { cat(sprintf("  %s: too few +EV props (%d)\n", s, total)); next }
  chi <- chisq.test(c(n_pos_over, n_pos_under))
  ratio <- n_pos_under / max(n_pos_over, 1)
  cat(sprintf("  %s: +EV over=%d, under=%d, ratio=%.2f, chi2=%.2f, p=%.4f %s\n",
    s, n_pos_over, n_pos_under, ratio, chi$statistic, chi$p.value,
    if (chi$p.value < 0.05) "SIGNIFICANT IMBALANCE" else "balanced"))
}

## ---- 3. Model vs Market Brier (Wilcoxon signed-rank) ----
cat("\n--- 3. Wilcoxon: Model Brier vs Market Brier ---\n")
for (s in c("points", "assists", "rebounds")) {
  sub <- bt[bt$stat == s, ]
  mp <- as.numeric(sub$blended_prob_over)
  mkt <- as.numeric(sub$market_prob_over)
  actual <- as.numeric(sub$actual_over)
  valid <- !is.na(mp) & !is.na(mkt) & !is.na(actual)
  mp <- mp[valid]; mkt <- mkt[valid]; actual <- actual[valid]
  if (length(mp) < 10) next
  brier_model <- (mp - actual)^2
  brier_market <- (mkt - actual)^2
  delta <- brier_model - brier_market
  wt <- suppressWarnings(wilcox.test(delta, mu = 0, conf.int = TRUE, exact = FALSE))
  cat(sprintf("  %s (n=%d): mean_delta=%.5f, median_delta=%.5f, p=%.4f\n",
    s, length(mp), mean(delta), median(delta), wt$p.value))
  cat(sprintf("    model_brier=%.4f market_brier=%.4f %s\n",
    mean(brier_model), mean(brier_market),
    if (mean(delta) < 0) "MODEL BETTER" else "MARKET BETTER"))
}

## ---- 4. Calibration Slope per Stat (Logistic GLM) ----
cat("\n--- 4. Calibration Slope (Logistic GLM) ---\n")
for (s in c("points", "assists", "rebounds")) {
  sub <- bt[bt$stat == s, ]
  actual <- as.numeric(sub$actual_over)
  mp <- as.numeric(sub$blended_prob_over)
  valid <- !is.na(mp) & !is.na(actual) & mp > 0.01 & mp < 0.99
  mp <- mp[valid]; actual <- actual[valid]
  if (length(mp) < 20) next
  logit_p <- log(mp / (1 - mp))
  fit <- glm(actual ~ logit_p, family = binomial())
  ci <- confint.default(fit)
  slope <- coef(fit)[2]
  cat(sprintf("  %s (n=%d): slope=%.3f [%.3f, %.3f] intercept=%.3f\n",
    s, length(mp), slope, ci[2, 1], ci[2, 2], coef(fit)[1]))
  cat(sprintf("    slope=1.0 test: %s\n",
    if (ci[2, 1] <= 1.0 && ci[2, 2] >= 1.0) "CONTAINS 1.0 (well-calibrated)" else "EXCLUDES 1.0"))
}

## ---- 5. Fisher Exact: Does +EV predict outcome? ----
cat("\n--- 5. Fisher Exact: Does +EV predict outcome? ---\n")
for (s in c("points", "assists", "rebounds")) {
  sub <- bt[bt$stat == s, ]
  ## For each prop, determine if we bet (any +EV) and if it won
  has_ev_over <- !is.na(sub$ev_over) & sub$ev_over > 0
  has_ev_under <- !is.na(sub$ev_under) & sub$ev_under > 0
  bet_over <- has_ev_over & !has_ev_under
  bet_under <- has_ev_under & !has_ev_over
  bet_any <- bet_over | bet_under
  won <- ifelse(bet_over, sub$actual_over == 1, ifelse(bet_under, sub$actual_over == 0, NA))
  valid <- bet_any & !is.na(won)
  if (sum(valid) < 10) next
  n_bet <- sum(valid)
  n_won <- sum(won[valid])
  bt_res <- binom.test(n_won, n_bet, p = 0.50)
  cat(sprintf("  %s: bets=%d, wins=%d (%.1f%%), p=%.4f %s\n",
    s, n_bet, n_won, 100 * n_won / n_bet, bt_res$p.value,
    if (bt_res$p.value < 0.05) "SIGNIFICANT" else "not significant"))
}

## ---- 6. Overall Model Performance Summary ----
cat("\n--- 6. Overall Model Performance ---\n")
mp <- as.numeric(bt$blended_prob_over)
mkt <- as.numeric(bt$market_prob_over)
actual <- as.numeric(bt$actual_over)
valid <- !is.na(mp) & !is.na(mkt) & !is.na(actual)
mp <- mp[valid]; mkt <- mkt[valid]; actual <- actual[valid]
brier_model <- mean((mp - actual)^2)
brier_market <- mean((mkt - actual)^2)
brier_naive <- mean((0.5 - actual)^2)
bss_model <- 1 - brier_model / brier_naive
bss_market <- 1 - brier_market / brier_naive
cat(sprintf("  Overall (n=%d):\n", length(mp)))
cat(sprintf("    Model Brier:  %.4f (BSS=%.4f)\n", brier_model, bss_model))
cat(sprintf("    Market Brier: %.4f (BSS=%.4f)\n", brier_market, bss_market))
cat(sprintf("    Delta:        %.5f (%s)\n", brier_model - brier_market,
  if (brier_model < brier_market) "MODEL BETTER" else "MARKET BETTER"))

cat("\n=== Done ===\n")
