## =============================================================================
## NBA Minutes Uncertainty Model
## =============================================================================
## Simulates minutes played with uncertainty that depends on injury status.
## Integrates with simulate_game_nb() to propagate minutes uncertainty
## into stat distributions.
## =============================================================================

## Ensure logging functions exist
if (!exists("log_info", mode = "function")) {
  log_info  <- function(msg, ...) message(sprintf(paste0("[INFO] ", msg), ...))
  log_debug <- function(msg, ...) invisible(NULL)
}

## =============================================================================
## MINUTES SIMULATION
## =============================================================================

## Map injury status to minutes standard deviation.
## Uses config values MINUTES_SD_HEALTHY, etc. if they exist.
get_minutes_sd <- function(injury_status) {
  sd_map <- list(
    Active       = if (exists("MINUTES_SD_HEALTHY")) MINUTES_SD_HEALTHY else 3.0,
    Healthy      = if (exists("MINUTES_SD_HEALTHY")) MINUTES_SD_HEALTHY else 3.0,
    Probable     = if (exists("MINUTES_SD_PROBABLE")) MINUTES_SD_PROBABLE else 4.0,
    Questionable = if (exists("MINUTES_SD_QUESTIONABLE")) MINUTES_SD_QUESTIONABLE else 6.0,
    Doubtful     = if (exists("MINUTES_SD_DOUBTFUL")) MINUTES_SD_DOUBTFUL else 8.0,
    Out          = 0.0,
    IR           = 0.0,
    Suspended    = 0.0
  )

  vapply(injury_status, function(s) {
    sd_map[[s]] %||% sd_map[["Active"]]
  }, numeric(1), USE.NAMES = FALSE)
}

## Simulate minutes played for a player.
## Returns a numeric vector of length n_sim with simulated minutes,
## floored at 0 and capped at 48.
## empirical_sd: optional per-player SD from game logs (Sprint 16).
##   When provided and finite, overrides the injury-status lookup.
simulate_minutes <- function(projected_min, injury_status = "Active",
                             n_sim = 10000L, empirical_sd = NA_real_,
                             blowout_discount_pct = 0) {
  ## Use empirical SD if available and valid (Sprint 16)
  if (is.finite(empirical_sd) && empirical_sd > 0) {
    sd <- empirical_sd
  } else {
    sd <- get_minutes_sd(injury_status)
  }

  discount <- suppressWarnings(as.numeric(blowout_discount_pct))
  if (!is.finite(discount)) discount <- 0
  discount <- pmax(pmin(discount, 0.95), 0)
  if (sd <= 0 || projected_min <= 0) {
    return(rep(pmax(projected_min * (1 - discount), 0), n_sim))
  }

  ## Draw from truncated normal: floor at 0, cap at 48
  sims <- rnorm(n_sim, mean = projected_min, sd = sd)
  if (discount > 0) {
    sims <- sims * (1 - discount)
  }
  pmax(pmin(sims, 48), 0)
}

## Simulate minutes for all players in a rates data frame.
## Returns a matrix (n_sim x n_players) of simulated minutes.
simulate_all_minutes <- function(player_rates, n_sim = 10000L) {
  n_players <- nrow(player_rates)
  min_matrix <- matrix(NA_real_, nrow = n_sim, ncol = n_players)

  injury_col <- if ("injury_status" %in% names(player_rates)) {
    player_rates$injury_status
  } else {
    rep("Active", n_players)
  }

  for (i in seq_len(n_players)) {
    min_matrix[, i] <- simulate_minutes(
      projected_min = player_rates$projected_minutes[i],
      injury_status = injury_col[i],
      n_sim = n_sim,
      blowout_discount_pct = if ("blowout_damp" %in% names(player_rates)) {
        suppressWarnings(as.numeric(player_rates$blowout_damp[i]))
      } else {
        0
      }
    )
  }

  colnames(min_matrix) <- player_rates$player_id
  min_matrix
}

## Null-coalescing operator (in case not yet defined)
if (!exists("%||%")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}
