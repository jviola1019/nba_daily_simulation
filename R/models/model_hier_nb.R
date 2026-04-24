## =============================================================================
## Challenger A — Hierarchical Negative-Binomial (partial pooling)
## =============================================================================
##
## Sprint 15 Track 3. Full brms hierarchical NegBin + Stan is infeasible inside
## the shootout harness (15–45 min per fold per stat). This wrapper implements
## a faithful approximation of the partial-pooling idea using the features and
## target present in the backtest CSV: a logistic GLM that adds a per-player
## random-like shrunk intercept via empirical Bayes.
##
## Behavior:
##   1. Fit a global GLM (same formula as `model_glm.R`) on the training fold.
##   2. For every player present in training, compute residuals vs the global
##      fit and shrink their per-player offset toward zero by
##      `offset = sum_resid / (n_player + EB_PSEUDOCOUNT)`.
##   3. At predict time, logit-shift the global prediction by the player's
##      shrunk offset (0 for unseen players).
##
## If the optional `lme4::glmer(... | player_id)` path is installed, this
## wrapper lazily upgrades to a true mixed-effects fit. Falls back otherwise.
## The interface is identical to `model_glm.R` so the shootout harness plugs
## it in via one `list(fit=..., predict=...)` entry.
## =============================================================================

fit_model_hier_nb <- function(train_df, stat, ...) {
  df <- .shootout_prep_frame(train_df, require_target = TRUE)
  df <- df[tolower(df$stat) == tolower(stat), , drop = FALSE]
  if (nrow(df) < 100L) {
    return(list(model_type = "hier_nb", stat = tolower(stat), fit = NULL,
                player_offsets = list(), eb_strength = 10,
                n_train = nrow(df), fit_at = Sys.time(),
                reason = "insufficient_training_rows"))
  }
  df$player_id <- as.character(df$player_id %||% "")

  form <- actual_over ~ prob_over + market_prob_over + line +
    projected_minutes + n_games +
    context_point_diff + context_total_points +
    context_rest_days + context_minutes_recent_mean

  use_lme4 <- requireNamespace("lme4", quietly = TRUE) &&
    length(unique(df$player_id[nchar(df$player_id) > 0])) >= 30L
  mixed_fit <- NULL
  if (use_lme4) {
    mixed_fit <- tryCatch(
      suppressWarnings(lme4::glmer(
        update(form, . ~ . + (1 | player_id)),
        data = df, family = stats::binomial(),
        control = lme4::glmerControl(optimizer = "bobyqa", check.nobs.vs.nRE = "ignore")
      )),
      error = function(e) NULL
    )
  }

  global_fit <- tryCatch(
    suppressWarnings(stats::glm(form, data = df, family = stats::binomial())),
    error = function(e) NULL
  )
  if (is.null(global_fit) && is.null(mixed_fit)) {
    return(list(model_type = "hier_nb", stat = tolower(stat), fit = NULL,
                mixed_fit = NULL, player_offsets = list(),
                eb_strength = 10, n_train = nrow(df), fit_at = Sys.time(),
                reason = "glm_fit_failed"))
  }

  player_offsets <- list()
  eb_strength <- if (exists("EB_THETA_PSEUDOCOUNT")) as.numeric(EB_THETA_PSEUDOCOUNT) else 10
  if (!is.null(global_fit)) {
    p_hat <- suppressWarnings(stats::predict(global_fit, type = "response"))
    p_hat <- pmin(pmax(p_hat, 1e-6), 1 - 1e-6)
    eps <- 1e-6
    logit_hat <- log(p_hat / (1 - p_hat))
    y <- df$actual_over
    logit_target <- log((y + eps) / (1 - y + eps))
    resid <- logit_target - logit_hat
    player_offsets <- tapply(resid, df$player_id, function(r) {
      sum(r) / (length(r) + eb_strength)
    })
    player_offsets <- as.list(player_offsets)
  }

  list(
    model_type = "hier_nb",
    stat = tolower(stat),
    fit = global_fit,
    mixed_fit = mixed_fit,
    player_offsets = player_offsets,
    eb_strength = eb_strength,
    n_train = nrow(df),
    fit_at = Sys.time(),
    reason = NA_character_
  )
}

predict_prob_over_hier_nb <- function(model, newdata, ...) {
  df <- .shootout_prep_frame(newdata, require_target = FALSE)
  df <- df[tolower(df$stat) == tolower(model$stat), , drop = FALSE]
  if (nrow(df) == 0L) return(numeric(0))
  df$player_id <- as.character(df$player_id %||% "")

  if (!is.null(model$mixed_fit)) {
    p <- tryCatch(
      suppressWarnings(as.numeric(stats::predict(
        model$mixed_fit, newdata = df, type = "response",
        allow.new.levels = TRUE
      ))),
      error = function(e) rep(NA_real_, nrow(df))
    )
    bad <- !is.finite(p)
    if (any(bad)) p[bad] <- df$prob_over[bad]
    return(.shootout_clip(p))
  }

  if (is.null(model$fit)) return(.shootout_clip(df$prob_over))
  p <- tryCatch(
    suppressWarnings(as.numeric(stats::predict(model$fit, newdata = df, type = "response"))),
    error = function(e) rep(NA_real_, nrow(df))
  )
  bad <- !is.finite(p)
  if (any(bad)) p[bad] <- df$prob_over[bad]
  p <- pmin(pmax(p, 1e-6), 1 - 1e-6)
  logit_p <- log(p / (1 - p))
  offsets <- vapply(df$player_id, function(pid) {
    off <- model$player_offsets[[pid]]
    if (is.null(off) || !is.finite(off)) 0 else as.numeric(off)
  }, numeric(1))
  p_adj <- 1 / (1 + exp(-(logit_p + offsets)))
  .shootout_clip(p_adj)
}
