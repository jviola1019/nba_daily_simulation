## -----------------------------------------------------------------------------
## NBA Model Evaluation Metrics
##
## This module provides functions for evaluating the quality of the NBA
## simulation’s probabilistic predictions and for computing expected value
## and betting metrics.  Many functions are adapted from the NFL project’s
## `NFLbrier_logloss.R` file but tailored to the context of player props.

### Dependencies
## The metrics use dplyr and purrr for vectorised operations.
suppressPackageStartupMessages({
  library(dplyr)
  library(purrr)
})

### Brier and log‑loss

## Compute the Brier score for binary outcomes.  Brier score measures the
## mean squared error between predicted probabilities and actual outcomes.
## Lower values indicate better calibration and discrimination.
##
## @param pred Numeric vector of predicted probabilities (0–1).
## @param actual Logical or binary numeric vector of actual outcomes (1 for
## event occurred, 0 otherwise).
## @return Scalar Brier score.
brier_score <- function(pred, actual) {
  pred <- clamp_probability(pred)
  actual <- as.numeric(actual)
  mean((pred - actual) ^ 2, na.rm = TRUE)
}

## Compute log‑loss (cross‑entropy) for binary outcomes.  Log‑loss penalises
## confident incorrect predictions heavily.  Lower values are better.
##
## @param pred Numeric vector of predicted probabilities (0–1).
## @param actual Logical or numeric vector of actual outcomes.
## @return Scalar log‑loss.
log_loss <- function(pred, actual) {
  pred <- clamp_probability(pred)
  actual <- as.numeric(actual)
  -mean(actual * log(pred) + (1 - actual) * log(1 - pred), na.rm = TRUE)
}

### Expected value and probability blending

## Shrink the model probability toward the market probability.  A shrinkage
## factor of 0.6 yields a final probability that is 60 % market and
## 40 % model.  Probabilities are clamped before blending to avoid
## degenerate values.
##
## @param model_prob Numeric vector of model probabilities.
## @param market_prob Numeric vector of market probabilities.
## @param shrinkage Decimal shrinkage factor between 0 and 1.
## @return Numeric vector of blended probabilities.
shrink_probability_toward_market <- function(model_prob, market_prob,
                                             shrinkage = 0.6) {
  model_prob <- clamp_probability(model_prob)
  market_prob <- clamp_probability(market_prob)
  shrinkage <- pmax(0, pmin(1, shrinkage))
  shrunk <- (1 - shrinkage) * model_prob + shrinkage * market_prob
  clamp_probability(shrunk)
}

## Compute the expected value (EV) in units given a probability and
## American odds.  Positive values indicate a positive EV bet.
##
## @param prob Numeric vector of probabilities (should already be shrunk
## toward market).
## @param odds Numeric vector of American odds.
## @return Numeric vector of expected value in units.  NA where invalid.
expected_value_units <- function(prob, odds) {
  prob <- clamp_probability(prob)
  dec <- american_to_decimal(odds)
  b <- dec - 1
  out <- prob * b - (1 - prob)
  invalid <- is.na(prob) | is.na(dec) | !is.finite(dec) | b <= 0 | abs(b) < 1e-6
  out[invalid] <- NA_real_
  out
}

## Classify the magnitude of an edge (expected value) for warning flags.
## Returns one of "negative", "realistic", "optimistic", "suspicious",
## or "implausible" based on the size of the edge.
##
## @param edge Numeric vector of edges (EV as decimal, e.g. 0.15 = 15 %).
## @return Character vector of classifications.
classify_edge_magnitude <- function(edge,
                                     tier_realistic = NULL,
                                     tier_optimistic = NULL,
                                     tier_suspicious = NULL) {
  t1 <- tier_realistic  %||% (if (exists("EDGE_TIER_REALISTIC"))  EDGE_TIER_REALISTIC  else 0.05)
  t2 <- tier_optimistic %||% (if (exists("EDGE_TIER_OPTIMISTIC")) EDGE_TIER_OPTIMISTIC else 0.10)
  t3 <- tier_suspicious %||% (if (exists("EDGE_TIER_SUSPICIOUS")) EDGE_TIER_SUSPICIOUS else 0.15)
  dplyr::case_when(
    is.na(edge) ~ NA_character_,
    edge <= 0  ~ "negative",
    edge <= t1 ~ "realistic",
    edge <= t2 ~ "optimistic",
    edge <= t3 ~ "suspicious",
    TRUE ~ "implausible"
  )
}

## Compute the conservative Kelly stake for a given probability and odds.
## This stake is the fraction of the bankroll to wager and includes
## safeguards such as edge caps and maximum stake limits.  If the edge is
## negative or invalid, returns NA.
##
## @param prob Numeric vector of estimated win probabilities (should be
## shrunk toward market).
## @param odds Numeric vector of American odds.
## @param kelly_fraction Fraction of Kelly criterion to apply (e.g. 0.125).
## @param max_edge Maximum believable edge (e.g. 0.10 = 10 %).
## @param max_stake Maximum stake as a fraction of bankroll (e.g. 0.02).
## @return Numeric vector of stake fractions.
conservative_kelly_stake <- function(prob, odds,
                                     kelly_fraction = 0.125,
                                     max_edge = 0.10,
                                     max_stake = 0.02) {
  prob <- clamp_probability(prob)
  dec <- american_to_decimal(odds)
  b <- dec - 1
  kelly <- rep(NA_real_, length(prob))
  valid_b <- !is.na(b) & is.finite(b) & b > 1e-6
  if (any(valid_b)) {
    kelly[valid_b] <- (prob[valid_b] * b[valid_b] - (1 - prob[valid_b])) / b[valid_b]
  }
  # Edge scepticism
  edge_penalty <- dplyr::case_when(
    is.na(kelly) ~ NA_real_,
    kelly <= max_edge ~ 1.0,
    kelly <= 2 * max_edge ~ 0.5,
    TRUE ~ 0.25
  )
  stake <- kelly_fraction * kelly * edge_penalty
  stake <- pmin(pmax(stake, 0), max_stake)
  stake[stake <= 0] <- NA_real_
  stake
}

### Unit-based staking

## Convert a bankroll-fraction stake to units.
## @param stake_frac Numeric vector of stakes as bankroll fractions.
## @param unit_size  Size of 1 unit as bankroll percentage (default 1%).
## @return Numeric vector of stakes in units.
compute_stake_units <- function(stake_frac, unit_size = 1.0) {
  ifelse(is.na(stake_frac), NA_real_, round(stake_frac / (unit_size / 100), 2))
}

## Convert stake units to dollar value.
## @param stake_units Numeric vector of stakes in units.
## @param unit_value  Dollar value per unit.
## @return Numeric vector of dollar stakes.
compute_stake_usd <- function(stake_units, unit_value = 10) {
  ifelse(is.na(stake_units), NA_real_, round(stake_units * unit_value, 2))
}

### Aggregated evaluation

## Evaluate a set of prop predictions against observed outcomes using
## Brier and log‑loss metrics.  Accepts data frames with columns:
## `pred` – predicted probability, `market` – market implied probability,
## `actual` – actual outcome (0/1).  Returns a list of metrics.
##
## @param df Data frame with columns `pred`, `market`, `actual`.
## @return Named list with overall brier and logloss for model, market and
## blended predictions.
evaluate_prop_predictions <- function(df, shrinkage = SHRINKAGE) {
  if (!all(c("pred", "market", "actual") %in% names(df))) {
    stop("Data frame must contain columns 'pred', 'market', 'actual'")
  }
  df <- df %>% mutate(
    pred = clamp_probability(pred),
    market = clamp_probability(market),
    blended = shrink_probability_toward_market(pred, market, shrinkage)
  )
  list(
    brier_model = brier_score(df$pred, df$actual),
    brier_market = brier_score(df$market, df$actual),
    brier_blended = brier_score(df$blended, df$actual),
    logloss_model = log_loss(df$pred, df$actual),
    logloss_market = log_loss(df$market, df$actual),
    logloss_blended = log_loss(df$blended, df$actual)
  )
}

### Per-stat evaluation (B7)

## Evaluate predictions broken out by stat type. Requires a 'stat'
## column in addition to pred, market, actual.
evaluate_prop_predictions_by_stat <- function(df, shrinkage = SHRINKAGE) {
  required <- c("pred", "market", "actual", "stat")
  if (!all(required %in% names(df))) {
    stop("Data frame must contain columns: ",
         paste(required, collapse = ", "))
  }
  df <- df %>% mutate(
    pred = clamp_probability(pred),
    market = clamp_probability(market),
    blended = shrink_probability_toward_market(pred, market, shrinkage)
  )
  stats <- unique(df$stat)
  result <- list()
  for (s in stats) {
    sub <- df %>% filter(stat == s)
    if (nrow(sub) < 2) next
    result[[s]] <- list(
      stat = s,
      n = nrow(sub),
      brier_model   = brier_score(sub$pred, sub$actual),
      brier_market  = brier_score(sub$market, sub$actual),
      brier_blended = brier_score(sub$blended, sub$actual),
      logloss_model   = log_loss(sub$pred, sub$actual),
      logloss_market  = log_loss(sub$market, sub$actual),
      logloss_blended = log_loss(sub$blended, sub$actual)
    )
  }
  result
}

### Bootstrap confidence interval on Brier score (B7)

## Compute a bootstrap confidence interval for the Brier score.
## Returns a named list with estimate, lower, upper.
bootstrap_brier_ci <- function(pred, actual, n_boot = 2000L,
                               alpha = 0.05) {
  pred   <- clamp_probability(pred)
  actual <- as.numeric(actual)
  n <- length(pred)
  if (n < 2) {
    bs <- mean((pred - actual)^2, na.rm = TRUE)
    return(list(estimate = bs, lower = NA_real_, upper = NA_real_))
  }

  observed_brier <- mean((pred - actual)^2, na.rm = TRUE)
  boot_briers <- numeric(n_boot)
  for (b in seq_len(n_boot)) {
    idx <- sample.int(n, n, replace = TRUE)
    boot_briers[b] <- mean((pred[idx] - actual[idx])^2, na.rm = TRUE)
  }

  list(
    estimate = observed_brier,
    lower    = unname(quantile(boot_briers, alpha / 2)),
    upper    = unname(quantile(boot_briers, 1 - alpha / 2))
  )
}
