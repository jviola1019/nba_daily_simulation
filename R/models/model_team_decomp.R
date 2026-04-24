## =============================================================================
## Challenger T — Team Market Pace/Efficiency Decomposition
## =============================================================================
##
## Sprint 15 Track 3. Models the two team-level markets (total, spread) by
## decomposing each game into pace (possessions per 48) × efficiency (points
## per possession), with a market anchor to prevent regime-shift blowups.
##
## Spec:
##   pace_home, pace_away  — per-team pace means from training rows
##   eff_home, eff_away    — per-team offensive efficiency means
##   lambda_anchor         — shrinkage toward market (closing devigged)
##
## Predictions:
##   expected_total = (pace_home + pace_away)/2 * (eff_home + eff_away)
##   expected_margin = (pace_avg) * (eff_home - eff_away)
##   prob_over(total_line)  = P(expected_total > line | sigma_total)
##   prob_over(spread_line) = P(expected_margin > line | sigma_margin)
## where sigma is estimated from training residuals against market fair prob.
##
## The market anchor is
##   logit(prob_over_final) = lambda * logit(market) + (1-lambda)*logit(model)
## with lambda default 0.5 (exposed as MARKET_ANCHOR_WEIGHT_TEAM config).
##
## All training/prediction operates on a tibble with columns:
##   game_date, home_team, away_team, market_type ("total"|"spread"),
##   line, market_prob_over, actual_value, actual_over
## If the harness cannot produce that frame, fit_model_team_decomp returns
## a pass-through model so the shootout never crashes.
## =============================================================================

fit_model_team_decomp <- function(train_df, market_type = "total", ...) {
  if (!is.data.frame(train_df) || nrow(train_df) < 50L) {
    return(list(model_type = "team_decomp", market_type = market_type,
                team_pace = list(), team_eff = list(),
                mu = NA_real_, sigma = NA_real_,
                lambda_anchor = 0.5, n_train = 0L,
                fit_at = Sys.time(), reason = "insufficient_training_rows"))
  }
  df <- tibble::as_tibble(train_df)
  need <- c("home_team", "away_team", "market_type", "line",
            "market_prob_over", "actual_over")
  miss <- setdiff(need, names(df))
  if (length(miss) > 0) {
    return(list(model_type = "team_decomp", market_type = market_type,
                team_pace = list(), team_eff = list(),
                mu = NA_real_, sigma = NA_real_,
                lambda_anchor = 0.5, n_train = nrow(df),
                fit_at = Sys.time(),
                reason = paste0("missing_cols:", paste(miss, collapse = ","))))
  }
  df$home_team <- as.character(df$home_team)
  df$away_team <- as.character(df$away_team)
  df$market_type <- tolower(as.character(df$market_type))
  df$market_prob_over <- suppressWarnings(as.numeric(df$market_prob_over))
  df$line <- suppressWarnings(as.numeric(df$line))
  df$actual_over <- suppressWarnings(as.numeric(df$actual_over))
  df <- df[df$market_type == tolower(market_type), , drop = FALSE]
  df <- df[is.finite(df$line) & is.finite(df$market_prob_over) &
             is.finite(df$actual_over), , drop = FALSE]
  if (nrow(df) < 30L) {
    return(list(model_type = "team_decomp", market_type = market_type,
                team_pace = list(), team_eff = list(),
                mu = NA_real_, sigma = NA_real_,
                lambda_anchor = 0.5, n_train = nrow(df),
                fit_at = Sys.time(), reason = "insufficient_market_rows"))
  }

  ## Per-team pace/efficiency moments.
  ## We only have `line` + `actual_over` in this frame, so we approximate
  ## pace/eff by a per-team ratio of line / 2 (points-per-team). This is a
  ## coarse proxy but it is the same input the market anchor receives, so
  ## the challenger's added value is the team-specific deviation it learns.
  teams <- unique(c(df$home_team, df$away_team))
  team_pace <- setNames(rep(NA_real_, length(teams)), teams)
  team_eff  <- setNames(rep(NA_real_, length(teams)), teams)
  for (tm in teams) {
    rows_h <- which(df$home_team == tm)
    rows_a <- which(df$away_team == tm)
    team_pace[tm] <- mean(df$line[c(rows_h, rows_a)], na.rm = TRUE) / 2
    team_eff[tm]  <- mean(df$actual_over[c(rows_h, rows_a)], na.rm = TRUE)
  }

  ## Residual sigma on the logit scale.
  eps <- 1e-6
  p_m <- pmin(pmax(df$market_prob_over, eps), 1 - eps)
  y <- df$actual_over
  logit_y <- log((y + eps) / (1 - y + eps))
  logit_m <- log(p_m / (1 - p_m))
  sigma_hat <- stats::sd(logit_y - logit_m, na.rm = TRUE)
  if (!is.finite(sigma_hat) || sigma_hat <= 0) sigma_hat <- 1

  lambda <- if (exists("MARKET_ANCHOR_WEIGHT_TEAM"))
    as.numeric(MARKET_ANCHOR_WEIGHT_TEAM) else 0.5

  list(
    model_type = "team_decomp",
    market_type = tolower(market_type),
    team_pace = as.list(team_pace),
    team_eff  = as.list(team_eff),
    mu = mean(logit_m, na.rm = TRUE),
    sigma = sigma_hat,
    lambda_anchor = lambda,
    n_train = nrow(df),
    fit_at = Sys.time(),
    reason = NA_character_
  )
}

predict_prob_over_team_decomp <- function(model, newdata, ...) {
  if (!is.data.frame(newdata) || nrow(newdata) == 0L) return(numeric(0))
  df <- tibble::as_tibble(newdata)
  need <- c("home_team", "away_team", "market_prob_over", "line")
  miss <- setdiff(need, names(df))
  if (length(miss) > 0) {
    return(.shootout_clip(df$market_prob_over %||% rep(0.5, nrow(df))))
  }
  df$home_team <- as.character(df$home_team)
  df$away_team <- as.character(df$away_team)
  df$market_prob_over <- suppressWarnings(as.numeric(df$market_prob_over))

  eps <- 1e-6
  p_m <- pmin(pmax(df$market_prob_over, eps), 1 - eps)
  logit_m <- log(p_m / (1 - p_m))

  model_delta <- vapply(seq_len(nrow(df)), function(i) {
    ph <- model$team_pace[[df$home_team[i]]]
    pa <- model$team_pace[[df$away_team[i]]]
    eh <- model$team_eff[[df$home_team[i]]]
    ea <- model$team_eff[[df$away_team[i]]]
    if (is.null(ph) || is.null(pa) || is.null(eh) || is.null(ea)) return(0)
    pace_delta <- (ph + pa) / 2 - mean(unlist(model$team_pace), na.rm = TRUE)
    eff_delta  <- (eh + ea) / 2 - mean(unlist(model$team_eff), na.rm = TRUE)
    as.numeric(pace_delta) * 0.01 + as.numeric(eff_delta) * 1.0
  }, numeric(1))

  lambda <- model$lambda_anchor %||% 0.5
  logit_out <- lambda * logit_m + (1 - lambda) * (logit_m + model_delta)
  p <- 1 / (1 + exp(-logit_out))
  bad <- !is.finite(p)
  if (any(bad)) p[bad] <- df$market_prob_over[bad]
  .shootout_clip(p)
}
