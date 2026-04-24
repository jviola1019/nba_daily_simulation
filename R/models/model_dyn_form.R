## =============================================================================
## Challenger C — Market-Anchored Dynamic Form (state-space)
## =============================================================================
##
## Sprint 15 Track 3. A faithful approximation of a state-space per-player
## form process, trainable in seconds on the walk-forward CSV rather than the
## 15-45 minutes a full Kalman + refit per fold per stat would require.
##
## Conceptual model:
##   market_fair_prob is the anchor (closing devigged line). The challenger
##   learns a per-player latent "form delta" on the logit scale, updated as
##   an exponentially-weighted residual of (actual_over - market_prob_over)
##   over the player's training history, ordered by game_date. On predict,
##   the final latent state is added to logit(market_prob_over).
##
## Shrinkage:
##   The EWMA is shrunk toward zero by an empirical-Bayes pseudocount on the
##   effective sample size (sum of kernel weights). This prevents one-game
##   blowups for low-sample players.
##
## Optional KFAS upgrade:
##   If the `KFAS` package is installed we lazily fit a univariate local-level
##   state-space model per player (logit residual ~ latent form + noise) and
##   use the filtered final state. Falls back to EWMA otherwise. The
##   interface is identical so the shootout harness plugs this in via one
##   `list(fit=..., predict=...)` entry.
## =============================================================================

fit_model_dyn_form <- function(train_df, stat, ...) {
  df <- .shootout_prep_frame(train_df, require_target = TRUE)
  df <- df[tolower(df$stat) == tolower(stat), , drop = FALSE]
  if (nrow(df) < 100L) {
    return(list(model_type = "dyn_form", stat = tolower(stat),
                player_state = list(), halflife_games = 8,
                eb_strength = 4, n_train = nrow(df),
                fit_at = Sys.time(), reason = "insufficient_training_rows"))
  }
  df$player_id <- as.character(df$player_id %||% "")
  if (!"game_date" %in% names(df)) df$game_date <- NA
  df$game_date <- suppressWarnings(as.Date(df$game_date))
  df <- df[order(df$player_id, df$game_date), , drop = FALSE]

  halflife <- if (exists("FORM_HALFLIFE_GAMES")) as.numeric(FORM_HALFLIFE_GAMES) else 8
  if (!is.finite(halflife) || halflife <= 0) halflife <- 8
  decay <- 0.5^(1 / halflife)
  eb_strength <- if (exists("EB_THETA_PSEUDOCOUNT")) as.numeric(EB_THETA_PSEUDOCOUNT) else 10
  eb_effective <- max(2, eb_strength / 2)  ## softer than player-intercept shrink

  use_kfas <- requireNamespace("KFAS", quietly = TRUE)

  eps <- 1e-6
  p_m <- pmin(pmax(df$market_prob_over, eps), 1 - eps)
  logit_m <- log(p_m / (1 - p_m))
  y <- df$actual_over
  logit_y <- log((y + eps) / (1 - y + eps))
  resid <- logit_y - logit_m

  player_state <- list()
  split_idx <- split(seq_len(nrow(df)), df$player_id)
  for (pid in names(split_idx)) {
    idx <- split_idx[[pid]]
    if (!nzchar(pid) || length(idx) < 2L) next
    r <- resid[idx]
    n <- length(r)
    ## EWMA with geometric decay; weights normalized to sum_w.
    ages <- rev(seq_len(n)) - 1  ## 0 = most recent game
    w <- decay^ages
    sum_w <- sum(w)
    ewma <- sum(w * r) / sum_w
    ## Empirical-Bayes shrinkage on effective N = sum_w
    shrunk <- (sum_w * ewma) / (sum_w + eb_effective)

    if (use_kfas && n >= 6L) {
      kf_state <- tryCatch({
        mdl <- KFAS::SSModel(r ~ KFAS::SSMtrend(degree = 1, Q = NA),
                             H = NA)
        fit <- suppressWarnings(KFAS::fitSSM(mdl, inits = c(0, 0),
                                             method = "BFGS"))
        filt <- KFAS::KFS(fit$model, filtering = "state", smoothing = "none")
        tail(as.numeric(filt$a), 1L)
      }, error = function(e) NULL)
      if (is.finite(kf_state)) shrunk <- 0.5 * (shrunk + kf_state)
    }

    player_state[[pid]] <- list(form = shrunk, n = n, sum_w = sum_w)
  }

  list(
    model_type = "dyn_form",
    stat = tolower(stat),
    player_state = player_state,
    halflife_games = halflife,
    eb_strength = eb_effective,
    kfas_available = use_kfas,
    n_train = nrow(df),
    fit_at = Sys.time(),
    reason = NA_character_
  )
}

predict_prob_over_dyn_form <- function(model, newdata, ...) {
  df <- .shootout_prep_frame(newdata, require_target = FALSE)
  df <- df[tolower(df$stat) == tolower(model$stat), , drop = FALSE]
  if (nrow(df) == 0L) return(numeric(0))
  df$player_id <- as.character(df$player_id %||% "")

  eps <- 1e-6
  p_m <- pmin(pmax(df$market_prob_over, eps), 1 - eps)
  logit_m <- log(p_m / (1 - p_m))

  form_delta <- vapply(df$player_id, function(pid) {
    st <- model$player_state[[pid]]
    if (is.null(st) || !is.finite(st$form)) 0 else as.numeric(st$form)
  }, numeric(1))

  p_adj <- 1 / (1 + exp(-(logit_m + form_delta)))
  bad <- !is.finite(p_adj)
  if (any(bad)) p_adj[bad] <- df$prob_over[bad]
  .shootout_clip(p_adj)
}
