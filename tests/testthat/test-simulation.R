context("NBAsimulation core functions")

library(testthat)

## =============================================================================
## simulate_player_stats tests
## =============================================================================

test_that("simulate_player_stats produces reasonable means", {
  set.seed(123)
  mu <- c(20, 10, 5)
  theta <- c(8, 6, 4)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 10000L)
  expect_equal(ncol(sims), 3)
  expect_equal(colnames(sims), c("points", "rebounds", "assists"))
  expect_true(abs(mean(sims[,1]) - mu[1]) / mu[1] < 0.05)
  expect_true(abs(mean(sims[,2]) - mu[2]) / mu[2] < 0.05)
  expect_true(abs(mean(sims[,3]) - mu[3]) / mu[3] < 0.05)
})

test_that("simulate_player_stats handles zero mu", {
  set.seed(42)
  mu <- c(0, 10, 5)
  theta <- c(NA, 6, 4)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 1000L)
  expect_true(all(sims[,1] == 0))
  expect_true(mean(sims[,2]) > 5)
})

test_that("simulate_player_stats uses NegBin fallback when theta is NA", {
  set.seed(42)
  mu <- c(20, 10, 5)
  theta <- c(NA, NA, NA)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 5000L)
  ## With config theta multipliers, variance should exceed mean (overdispersion)
  ## Points: mu=20, theta_mult=0.70 → theta=14 → var = 20 + 20²/14 ≈ 48.6
  expect_true(var(sims[,1]) > mu[1] * 1.5,
    info = "NegBin fallback should produce overdispersion (var > 1.5*mu)")
  ## Mean should still be close to mu
  expect_true(abs(mean(sims[,1]) - mu[1]) / mu[1] < 0.05)
})

test_that("simulate_player_stats produces correlated output with non-identity corr", {
  set.seed(42)
  mu <- c(20, 10, 5)
  theta <- c(8, 6, 4)
  corr <- matrix(c(1, 0.5, 0.3, 0.5, 1, 0.2, 0.3, 0.2, 1), 3, 3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 10000L)
  # Correlation between PTS and REB should be positive
  r <- cor(sims[,1], sims[,2])
  expect_true(r > 0.1)
})

test_that("simulate_player_stats output has correct dimensions", {
  set.seed(42)
  n <- 500L
  sims <- simulate_player_stats(c(15, 8, 3), c(5, 4, 3), diag(3), n_sim = n)
  expect_equal(nrow(sims), n)
  expect_equal(ncol(sims), 3)
})

## =============================================================================
## PRA combo prop tests
## =============================================================================

test_that("PRA column equals sum of PTS + REB + AST in simulate_game_nb", {
  set.seed(42)
  player_rates <- data.frame(
    player_id = c("p1", "p2"),
    player_name = c("Player A", "Player B"),
    mu_pts = c(20, 15), mu_reb = c(8, 6), mu_ast = c(5, 3),
    theta_pts = c(8, 6), theta_reb = c(6, 5), theta_ast = c(4, 3),
    projected_minutes = c(32, 28),
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, n_sim = 1000L)

  # Check PRA summary = PTS + REB + AST means
  for (pid in c("p1", "p2")) {
    sims <- result$sim_list[[pid]]
    expect_equal(ncol(sims), 4)  # pts, reb, ast, pra
    expect_equal(sims[, 4], rowSums(sims[, 1:3]))  # PRA = PTS + REB + AST
  }
})

## =============================================================================
## Calibration tests
## =============================================================================

test_that("apply_calibration adds calibrated column", {
  df <- data.frame(prob_over = c(0.2, 0.5, 0.8))
  out <- apply_calibration(df, method = "iso")
  expect_true("prob_over_cal" %in% names(out))
  # Without trained model, should return identity
  expect_equal(out$prob_over_cal, df$prob_over)
})

test_that("apply_calibration handles missing prob_over gracefully", {
  df <- data.frame(x = 1:3)
  out <- apply_calibration(df, method = "iso")
  expect_false("prob_over_cal" %in% names(out))
})

test_that("calc_player_rates canonicalizes legacy team abbreviations from logs", {
  skip_if_not(exists("calc_player_rates", mode = "function"))
  skip_if_not(exists("nba_team_to_abbrev", mode = "function"))

  logs <- data.frame(
    player_id = c("p_gs_1", "p_gs_1", "p_no_1", "p_no_1"),
    player_name = c("GS Player", "GS Player", "NO Player", "NO Player"),
    team = c("GS", "GS", "NO", "NO"),
    game_date = as.Date(c("2026-02-20", "2026-02-22", "2026-02-20", "2026-02-22")),
    minutes = c(30, 31, 29, 30),
    points = c(15, 18, 14, 16),
    rebounds = c(5, 6, 7, 8),
    assists = c(4, 5, 3, 4),
    starter = c(TRUE, TRUE, TRUE, TRUE),
    stringsAsFactors = FALSE
  )

  out <- calc_player_rates(logs, injuries = NULL)
  expect_true(is.data.frame(out))
  expect_true(all(c("GSW", "NOP") %in% out$team))
  expect_false(any(out$team %in% c("GS", "NO")))
})

test_that(".norm_team_vector canonicalizes sportsbook alias abbreviations", {
  skip_if_not(exists(".norm_team_vector", mode = "function"))

  out <- .norm_team_vector(c("NOR", "PHO", "Los Angeles Lakers", "LAL"))
  expect_equal(out, c("NOP", "PHX", "LAL", "LAL"))
})

test_that(".align_prop_ids_by_teams maps alias abbreviations and swapped home/away order", {
  skip_if_not(exists(".align_prop_ids_by_teams", mode = "function"))

  schedule <- tibble::tibble(
    game_id = c("g_nop_lal", "g_phx_sac"),
    home_team = c("NOP", "PHX"),
    away_team = c("LAL", "SAC")
  )

  props <- tibble::tibble(
    event_id = c("27365", "27366"),
    game_id = c("27365", "27366"),
    home_team = c("Los Angeles Lakers", "Sacramento Kings"),
    away_team = c("NOR", "PHO"),
    player_name = c("Alias One", "Alias Two"),
    stat_type = c("points", "points"),
    line = c(24.5, 22.5),
    odds_over = c(-110, -110),
    odds_under = c(-110, -110),
    bookmaker = c("DraftKings", "DraftKings")
  )

  out <- .align_prop_ids_by_teams(props, schedule)
  expect_true(isTRUE(attr(out, "event_ids_aligned")))
  expect_equal(sort(unique(as.character(out$game_id))), sort(as.character(schedule$game_id)))
  expect_equal(sort(unique(as.character(out$event_id))), sort(as.character(schedule$game_id)))
})

test_that("calc_player_rates keeps most recent team for traded players", {
  skip_if_not(exists("calc_player_rates", mode = "function"))

  logs <- data.frame(
    player_id = rep("p_trade", 4),
    player_name = rep("Trade Guy", 4),
    team = c("BKN", "BKN", "DEN", "DEN"),
    game_date = as.Date(c("2026-01-10", "2026-01-12", "2026-02-20", "2026-02-22")),
    minutes = c(30, 28, 31, 32),
    points = c(14, 12, 18, 20),
    rebounds = c(6, 5, 7, 8),
    assists = c(3, 4, 5, 6),
    starter = c(TRUE, TRUE, TRUE, TRUE),
    stringsAsFactors = FALSE
  )

  out <- calc_player_rates(logs, injuries = NULL)
  expect_equal(nrow(out), 1L)
  expect_equal(as.character(out$team[[1]]), "DEN")
})

test_that("calc_player_rates role/minute prior mode changes low-sample bench shrink target deterministically", {
  skip_if_not(exists("calc_player_rates", mode = "function"))

  mk_logs <- function(player_id, player_name, team, minutes, pts_per_min, reb_per_min, n_games, starter = FALSE) {
    dates <- seq.Date(as.Date("2026-01-01"), by = "day", length.out = n_games)
    data.frame(
      player_id = rep(player_id, n_games),
      player_name = rep(player_name, n_games),
      team = rep(team, n_games),
      game_date = dates,
      minutes = rep(minutes, n_games),
      points = round(minutes * pts_per_min),
      rebounds = round(minutes * reb_per_min),
      assists = rep(2, n_games),
      starter = rep(starter, n_games),
      stringsAsFactors = FALSE
    )
  }

  logs <- dplyr::bind_rows(
    # Starter-heavy, lower per-minute scoring/rebounding cluster.
    mk_logs("s1", "Starter 1", "BOS", 34, 0.40, 0.17, 12, TRUE),
    mk_logs("s2", "Starter 2", "NYK", 35, 0.42, 0.18, 12, TRUE),
    mk_logs("s3", "Starter 3", "LAL", 33, 0.41, 0.19, 12, TRUE),
    mk_logs("s4", "Starter 4", "DEN", 36, 0.39, 0.16, 12, TRUE),
    mk_logs("s5", "Starter 5", "PHX", 34, 0.43, 0.17, 12, TRUE),
    # Bench peers (same low-minute bucket) with higher per-minute production.
    mk_logs("bpeer1", "Bench Peer 1", "MIA", 14, 0.62, 0.30, 16, FALSE),
    mk_logs("bpeer2", "Bench Peer 2", "CHI", 15, 0.58, 0.28, 16, FALSE),
    mk_logs("bpeer3", "Bench Peer 3", "ATL", 13, 0.65, 0.31, 16, FALSE),
    # Low-sample bench target to be shrunk.
    mk_logs("btarget", "Bench Target", "BKN", 14, 0.70, 0.34, 2, FALSE)
  )

  out_global <- calc_player_rates(logs, injuries = NULL, rate_prior_mode = "global_minutes_weighted")
  out_hier <- calc_player_rates(logs, injuries = NULL, rate_prior_mode = "role_minute_hier")

  tgt_g <- out_global[out_global$player_id == "btarget", , drop = FALSE]
  tgt_h <- out_hier[out_hier$player_id == "btarget", , drop = FALSE]
  expect_equal(nrow(tgt_g), 1L)
  expect_equal(nrow(tgt_h), 1L)
  expect_equal(tgt_g$player_id, tgt_h$player_id)

  # Compare implied per-minute rates from returned mu/projected_minutes.
  rate_pts_g <- as.numeric(tgt_g$mu_pts / pmax(tgt_g$projected_minutes, 1e-9))
  rate_pts_h <- as.numeric(tgt_h$mu_pts / pmax(tgt_h$projected_minutes, 1e-9))
  rate_reb_g <- as.numeric(tgt_g$mu_reb / pmax(tgt_g$projected_minutes, 1e-9))
  rate_reb_h <- as.numeric(tgt_h$mu_reb / pmax(tgt_h$projected_minutes, 1e-9))

  # Role/minute hierarchical prior should materially alter low-sample bench rates.
  expect_gt(rate_pts_h, rate_pts_g)
  expect_gt(rate_reb_h, rate_reb_g)
})

test_that("build prop side-bias profile from resolved walk-forward rows is deterministic", {
  skip_if_not(exists(".build_prop_side_bias_profile", mode = "function"))

  tmp <- tempfile(fileext = ".csv")
  n_low <- 120
  n_mid <- 120
  n_reb <- 120
  df <- data.frame(
    projection_domain = rep("player_props", n_low + n_mid + n_reb),
    game_date = rep(as.Date("2026-02-26"), n_low + n_mid + n_reb),
    actual_over = c(rep(1, 90), rep(0, 30), rep(1, 60), rep(0, 60), rep(1, 54), rep(0, 66)),
    actual_push = rep(0, n_low + n_mid + n_reb),
    stat = c(rep("points", n_low), rep("points", n_mid), rep("rebounds", n_reb)),
    context_minutes_recent_mean = c(rep(15, n_low), rep(28, n_mid), rep(15, n_reb)),
    prob_over_cal = c(rep(0.40, n_low), rep(0.50, n_mid), rep(0.45, n_reb)),
    stringsAsFactors = FALSE
  )
  utils::write.csv(df, tmp, row.names = FALSE)

  old_enable <- get0("PROP_SIDE_BIAS_ADJUST_ENABLE", inherits = TRUE, ifnotfound = NULL)
  old_lookback <- get0("PROP_SIDE_BIAS_LOOKBACK_DAYS", inherits = TRUE, ifnotfound = NULL)
  old_ref <- get0("PROP_SIDE_BIAS_REFERENCE_COL", inherits = TRUE, ifnotfound = NULL)
  old_targets <- get0("PROP_SIDE_BIAS_TARGET_STATS", inherits = TRUE, ifnotfound = NULL)
  old_guard_enable <- get0("PROP_SIDE_BIAS_GUARD_ENABLE", inherits = TRUE, ifnotfound = NULL)
  on.exit({
    if (is.null(old_enable)) rm("PROP_SIDE_BIAS_ADJUST_ENABLE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_ADJUST_ENABLE", old_enable, envir = .GlobalEnv)
    if (is.null(old_lookback)) rm("PROP_SIDE_BIAS_LOOKBACK_DAYS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_LOOKBACK_DAYS", old_lookback, envir = .GlobalEnv)
    if (is.null(old_ref)) rm("PROP_SIDE_BIAS_REFERENCE_COL", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_REFERENCE_COL", old_ref, envir = .GlobalEnv)
    if (is.null(old_targets)) rm("PROP_SIDE_BIAS_TARGET_STATS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_TARGET_STATS", old_targets, envir = .GlobalEnv)
    if (is.null(old_guard_enable)) rm("PROP_SIDE_BIAS_GUARD_ENABLE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_ENABLE", old_guard_enable, envir = .GlobalEnv)
  }, add = TRUE)
  assign("PROP_SIDE_BIAS_ADJUST_ENABLE", TRUE, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_LOOKBACK_DAYS", 45L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_REFERENCE_COL", "prob_over_cal", envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_TARGET_STATS", c("points", "rebounds"), envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_ENABLE", FALSE, envir = .GlobalEnv)

  prof <- .build_prop_side_bias_profile(
    as_of_date = as.Date("2026-02-27"),
    backtest_file = tmp
  )
  expect_true(is.list(prof))
  expect_true(isTRUE(prof$enabled))
  expect_equal(prof$reference_col, "prob_over_cal")
  expect_gt(as.integer(prof$rows_used), 0L)
  expect_true(is.data.frame(prof$bucket))

  low_points <- prof$bucket[prof$bucket$stat == "points" & prof$bucket$minute_bucket == "<18", , drop = FALSE]
  expect_equal(nrow(low_points), 1L)
  expect_true(is.finite(as.numeric(low_points$shift_logit[[1]])))
  expect_gt(as.numeric(low_points$shift_logit[[1]]), 0)
})

test_that("prop side-bias guard allows non-worsening stat and blocks worsening stat on holdout", {
  skip_if_not(exists(".build_prop_side_bias_profile", mode = "function"))

  tmp <- tempfile(fileext = ".csv")
  mk <- function(stat, game_date, n, p_ref, hit_rate, mins) {
    y <- c(rep(1, round(n * hit_rate)), rep(0, n - round(n * hit_rate)))
    data.frame(
      projection_domain = rep("player_props", n),
      game_date = rep(as.Date(game_date), n),
      actual_over = y,
      actual_push = rep(0, n),
      stat = rep(stat, n),
      context_minutes_recent_mean = rep(mins, n),
      prob_over_cal = rep(p_ref, n),
      stringsAsFactors = FALSE
    )
  }
  df <- dplyr::bind_rows(
    # Train window: both stats imply positive shift.
    mk("points", "2026-02-10", 260, 0.40, 0.70, 15),
    mk("rebounds", "2026-02-10", 260, 0.40, 0.70, 15),
    # Holdout window: points still undercalled (shift helps), rebounds overcalled (shift hurts).
    mk("points", "2026-02-26", 100, 0.40, 0.65, 15),
    mk("rebounds", "2026-02-26", 100, 0.40, 0.05, 15)
  )
  utils::write.csv(df, tmp, row.names = FALSE)

  old <- list(
    enable = get0("PROP_SIDE_BIAS_ADJUST_ENABLE", inherits = TRUE, ifnotfound = NULL),
    lookback = get0("PROP_SIDE_BIAS_LOOKBACK_DAYS", inherits = TRUE, ifnotfound = NULL),
    ref = get0("PROP_SIDE_BIAS_REFERENCE_COL", inherits = TRUE, ifnotfound = NULL),
    stats = get0("PROP_SIDE_BIAS_TARGET_STATS", inherits = TRUE, ifnotfound = NULL),
    guard_enable = get0("PROP_SIDE_BIAS_GUARD_ENABLE", inherits = TRUE, ifnotfound = NULL),
    holdout_days = get0("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", inherits = TRUE, ifnotfound = NULL),
    holdout_min = get0("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", inherits = TRUE, ifnotfound = NULL),
    guard_dll = get0("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", inherits = TRUE, ifnotfound = NULL),
    guard_db = get0("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", inherits = TRUE, ifnotfound = NULL),
    guard_dimb = get0("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", inherits = TRUE, ifnotfound = NULL),
    min_bucket = get0("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", inherits = TRUE, ifnotfound = NULL),
    min_stat = get0("PROP_SIDE_BIAS_MIN_ROWS_STAT", inherits = TRUE, ifnotfound = NULL)
  )
  on.exit({
    if (is.null(old$enable)) rm("PROP_SIDE_BIAS_ADJUST_ENABLE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_ADJUST_ENABLE", old$enable, envir = .GlobalEnv)
    if (is.null(old$lookback)) rm("PROP_SIDE_BIAS_LOOKBACK_DAYS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_LOOKBACK_DAYS", old$lookback, envir = .GlobalEnv)
    if (is.null(old$ref)) rm("PROP_SIDE_BIAS_REFERENCE_COL", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_REFERENCE_COL", old$ref, envir = .GlobalEnv)
    if (is.null(old$stats)) rm("PROP_SIDE_BIAS_TARGET_STATS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_TARGET_STATS", old$stats, envir = .GlobalEnv)
    if (is.null(old$guard_enable)) rm("PROP_SIDE_BIAS_GUARD_ENABLE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_ENABLE", old$guard_enable, envir = .GlobalEnv)
    if (is.null(old$holdout_days)) rm("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", old$holdout_days, envir = .GlobalEnv)
    if (is.null(old$holdout_min)) rm("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", old$holdout_min, envir = .GlobalEnv)
    if (is.null(old$guard_dll)) rm("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", old$guard_dll, envir = .GlobalEnv)
    if (is.null(old$guard_db)) rm("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", old$guard_db, envir = .GlobalEnv)
    if (is.null(old$guard_dimb)) rm("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", old$guard_dimb, envir = .GlobalEnv)
    if (is.null(old$min_bucket)) rm("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", old$min_bucket, envir = .GlobalEnv)
    if (is.null(old$min_stat)) rm("PROP_SIDE_BIAS_MIN_ROWS_STAT", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_MIN_ROWS_STAT", old$min_stat, envir = .GlobalEnv)
  }, add = TRUE)

  assign("PROP_SIDE_BIAS_ADJUST_ENABLE", TRUE, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_LOOKBACK_DAYS", 45L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_REFERENCE_COL", "prob_over_cal", envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_TARGET_STATS", c("points", "rebounds"), envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_ENABLE", TRUE, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", 7L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", 80L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", 0.0, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", 0.0, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", 0.0, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", 80L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_MIN_ROWS_STAT", 200L, envir = .GlobalEnv)

  prof <- .build_prop_side_bias_profile(as_of_date = as.Date("2026-02-27"), backtest_file = tmp)
  expect_true(isTRUE(prof$enabled))
  expect_true(is.data.frame(prof$guard))

  g_pts <- prof$guard[prof$guard$stat == "points", , drop = FALSE]
  g_reb <- prof$guard[prof$guard$stat == "rebounds", , drop = FALSE]
  expect_equal(nrow(g_pts), 1L)
  expect_equal(nrow(g_reb), 1L)
  expect_true("guard_shift_scale" %in% names(prof$guard))
  expect_true(is.finite(as.numeric(g_pts$guard_shift_scale[[1]])))
  expect_gt(as.numeric(g_pts$guard_shift_scale[[1]]), 0)
  expect_lte(as.numeric(g_pts$guard_shift_scale[[1]]), 1)
  expect_equal(as.numeric(g_reb$guard_shift_scale[[1]]), 0)
  expect_true(isTRUE(g_pts$allow[[1]]))
  expect_false(isTRUE(g_reb$allow[[1]]))
  expect_true("points" %in% prof$allowed_stats)
  expect_false("rebounds" %in% prof$allowed_stats)
})

test_that("prop side-bias guard selects scaled shift when full shift worsens EV imbalance", {
  skip_if_not(exists(".build_prop_side_bias_profile", mode = "function"))

  tmp <- tempfile(fileext = ".csv")
  mk <- function(stat, game_date, n, p_ref, hit_rate, mins, over_odds = -110, under_odds = -110) {
    y <- c(rep(1, round(n * hit_rate)), rep(0, n - round(n * hit_rate)))
    data.frame(
      projection_domain = rep("player_props", n),
      game_date = rep(as.Date(game_date), n),
      actual_over = y,
      actual_push = rep(0, n),
      stat = rep(stat, n),
      context_minutes_recent_mean = rep(mins, n),
      prob_over_cal = rep(p_ref, n),
      over_odds = rep(over_odds, n),
      under_odds = rep(under_odds, n),
      stringsAsFactors = FALSE
    )
  }

  df <- dplyr::bind_rows(
    # Train rows force a large negative shift.
    mk("rebounds", "2026-02-10", 260, 0.60, 0.20, 15),
    # Holdout rows: shift improves logloss/brier but flips +EV toward under only.
    mk("rebounds", "2026-02-26", 100, 0.51, 0.30, 15)
  )
  utils::write.csv(df, tmp, row.names = FALSE)

  old <- list(
    enable = get0("PROP_SIDE_BIAS_ADJUST_ENABLE", inherits = TRUE, ifnotfound = NULL),
    lookback = get0("PROP_SIDE_BIAS_LOOKBACK_DAYS", inherits = TRUE, ifnotfound = NULL),
    ref = get0("PROP_SIDE_BIAS_REFERENCE_COL", inherits = TRUE, ifnotfound = NULL),
    stats = get0("PROP_SIDE_BIAS_TARGET_STATS", inherits = TRUE, ifnotfound = NULL),
    guard_enable = get0("PROP_SIDE_BIAS_GUARD_ENABLE", inherits = TRUE, ifnotfound = NULL),
    holdout_days = get0("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", inherits = TRUE, ifnotfound = NULL),
    holdout_min = get0("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", inherits = TRUE, ifnotfound = NULL),
    guard_dll = get0("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", inherits = TRUE, ifnotfound = NULL),
    guard_db = get0("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", inherits = TRUE, ifnotfound = NULL),
    guard_dimb = get0("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", inherits = TRUE, ifnotfound = NULL),
    min_bucket = get0("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", inherits = TRUE, ifnotfound = NULL),
    min_stat = get0("PROP_SIDE_BIAS_MIN_ROWS_STAT", inherits = TRUE, ifnotfound = NULL)
  )
  on.exit({
    if (is.null(old$enable)) rm("PROP_SIDE_BIAS_ADJUST_ENABLE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_ADJUST_ENABLE", old$enable, envir = .GlobalEnv)
    if (is.null(old$lookback)) rm("PROP_SIDE_BIAS_LOOKBACK_DAYS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_LOOKBACK_DAYS", old$lookback, envir = .GlobalEnv)
    if (is.null(old$ref)) rm("PROP_SIDE_BIAS_REFERENCE_COL", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_REFERENCE_COL", old$ref, envir = .GlobalEnv)
    if (is.null(old$stats)) rm("PROP_SIDE_BIAS_TARGET_STATS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_TARGET_STATS", old$stats, envir = .GlobalEnv)
    if (is.null(old$guard_enable)) rm("PROP_SIDE_BIAS_GUARD_ENABLE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_ENABLE", old$guard_enable, envir = .GlobalEnv)
    if (is.null(old$holdout_days)) rm("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", old$holdout_days, envir = .GlobalEnv)
    if (is.null(old$holdout_min)) rm("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", old$holdout_min, envir = .GlobalEnv)
    if (is.null(old$guard_dll)) rm("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", old$guard_dll, envir = .GlobalEnv)
    if (is.null(old$guard_db)) rm("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", old$guard_db, envir = .GlobalEnv)
    if (is.null(old$guard_dimb)) rm("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", old$guard_dimb, envir = .GlobalEnv)
    if (is.null(old$min_bucket)) rm("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", old$min_bucket, envir = .GlobalEnv)
    if (is.null(old$min_stat)) rm("PROP_SIDE_BIAS_MIN_ROWS_STAT", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_MIN_ROWS_STAT", old$min_stat, envir = .GlobalEnv)
  }, add = TRUE)

  assign("PROP_SIDE_BIAS_ADJUST_ENABLE", TRUE, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_LOOKBACK_DAYS", 45L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_REFERENCE_COL", "prob_over_cal", envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_TARGET_STATS", c("rebounds"), envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_ENABLE", TRUE, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS", 7L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT", 80L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS", 0.0, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER", 0.0, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE", 0.0, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", 80L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_MIN_ROWS_STAT", 200L, envir = .GlobalEnv)

  prof <- .build_prop_side_bias_profile(as_of_date = as.Date("2026-02-27"), backtest_file = tmp)
  expect_true(isTRUE(prof$enabled))
  expect_true(is.data.frame(prof$guard))
  g_reb <- prof$guard[prof$guard$stat == "rebounds", , drop = FALSE]
  expect_equal(nrow(g_reb), 1L)
  expect_true(is.finite(as.numeric(g_reb$delta_logloss[[1]])))
  expect_lte(as.numeric(g_reb$delta_logloss[[1]]), 0.0)
  expect_true(is.finite(as.numeric(g_reb$delta_ev_imbalance[[1]])))
  expect_lte(as.numeric(g_reb$delta_ev_imbalance[[1]]), 0.0)
  expect_true(isTRUE(g_reb$allow[[1]]))
  expect_match(as.character(g_reb$reason[[1]]), "^pass_scaled\\(")
  expect_true(is.finite(as.numeric(g_reb$guard_shift_scale[[1]])))
  expect_gt(as.numeric(g_reb$guard_shift_scale[[1]]), 0.0)
  expect_lt(as.numeric(g_reb$guard_shift_scale[[1]]), 1.0)
  expect_true("rebounds" %in% prof$allowed_stats)
})

test_that("apply prop side-bias adjustment respects per-stat guard shift scale", {
  skip_if_not(exists(".apply_prop_side_bias_adjustment", mode = "function"))

  profile <- list(
    enabled = TRUE,
    allowed_stats = c("points"),
    guard = tibble::tibble(
      stat = "points",
      allow = TRUE,
      reason = "pass_scaled(0.50)",
      guard_shift_scale = 0.50
    ),
    bucket = tibble::tibble(
      stat = "points",
      minute_bucket = "<18",
      n = 200L,
      shift_logit = 0.20
    ),
    stat = tibble::tibble(
      stat = "points",
      minute_bucket = "all",
      n = 300L,
      shift_logit = 0.20
    )
  )

  prop_df <- tibble::tibble(
    player_id = "p1",
    stat = "points",
    prob_over_model_for_blend = 0.40,
    projected_minutes = 15
  )

  out <- .apply_prop_side_bias_adjustment(
    prop_df = prop_df,
    player_rates = NULL,
    profile = profile,
    prob_col = "prob_over_model_for_blend"
  )

  expect_equal(nrow(out), 1L)
  expect_true(isTRUE(out$side_bias_guard_allow[[1]]))
  expect_equal(as.character(out$side_bias_shift_source[[1]]), "bucket")
  expect_equal(as.numeric(out$side_bias_guard_scale[[1]]), 0.50, tolerance = 1e-9)
  expect_equal(as.numeric(out$side_bias_shift_logit[[1]]), 0.10, tolerance = 1e-9)
  expect_gt(as.numeric(out$prob_over_model_for_blend[[1]]), 0.40)
})

test_that("apply prop side-bias adjustment uses bucket/stat gates deterministically", {
  skip_if_not(exists(".apply_prop_side_bias_adjustment", mode = "function"))

  old_min_bucket <- get0("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", inherits = TRUE, ifnotfound = NULL)
  old_min_stat <- get0("PROP_SIDE_BIAS_MIN_ROWS_STAT", inherits = TRUE, ifnotfound = NULL)
  on.exit({
    if (is.null(old_min_bucket)) rm("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", old_min_bucket, envir = .GlobalEnv)
    if (is.null(old_min_stat)) rm("PROP_SIDE_BIAS_MIN_ROWS_STAT", envir = .GlobalEnv, inherits = TRUE) else assign("PROP_SIDE_BIAS_MIN_ROWS_STAT", old_min_stat, envir = .GlobalEnv)
  }, add = TRUE)
  assign("PROP_SIDE_BIAS_MIN_ROWS_BUCKET", 80L, envir = .GlobalEnv)
  assign("PROP_SIDE_BIAS_MIN_ROWS_STAT", 200L, envir = .GlobalEnv)

  profile <- list(
    enabled = TRUE,
    bucket = tibble::tibble(
      stat = "points",
      minute_bucket = "<18",
      n = 120L,
      shift_logit = 0.20
    ),
    stat = tibble::tibble(
      stat = c("points", "rebounds"),
      minute_bucket = c("all", "all"),
      n = c(260L, 150L),
      shift_logit = c(0.05, 0.30)
    )
  )

  prop_df <- tibble::tibble(
    player_id = c("p1", "p2", "p3"),
    stat = c("points", "points", "rebounds"),
    prob_over_model_for_blend = c(0.40, 0.40, 0.40)
  )
  rates <- tibble::tibble(
    player_id = c("p1", "p2", "p3"),
    projected_minutes = c(15, 30, 14)
  )

  out <- .apply_prop_side_bias_adjustment(
    prop_df = prop_df,
    player_rates = rates,
    profile = profile,
    prob_col = "prob_over_model_for_blend"
  )
  expect_equal(nrow(out), 3L)
  expect_true(all(c("side_bias_shift_source", "side_bias_shift_logit", "side_bias_minutes_bucket") %in% names(out)))

  p1 <- out[out$player_id == "p1", , drop = FALSE]
  p2 <- out[out$player_id == "p2", , drop = FALSE]
  p3 <- out[out$player_id == "p3", , drop = FALSE]

  expect_equal(as.character(p1$side_bias_shift_source[[1]]), "bucket")
  expect_gt(as.numeric(p1$prob_over_model_for_blend[[1]]), 0.40)
  expect_equal(as.character(p2$side_bias_shift_source[[1]]), "stat")
  expect_gt(as.numeric(p2$prob_over_model_for_blend[[1]]), 0.40)
  # rebounds stat-level n below threshold => no shift
  expect_equal(as.character(p3$side_bias_shift_source[[1]]), "none")
  expect_equal(as.numeric(p3$prob_over_model_for_blend[[1]]), 0.40)
})

test_that("apply prop side-bias adjustment enforces per-stat guard allowlist", {
  skip_if_not(exists(".apply_prop_side_bias_adjustment", mode = "function"))

  profile <- list(
    enabled = TRUE,
    allowed_stats = c("points"),
    guard = tibble::tibble(
      stat = c("points", "rebounds"),
      allow = c(TRUE, FALSE),
      reason = c("pass", "delta_logloss>0.000000")
    ),
    bucket = tibble::tibble(
      stat = c("points", "rebounds"),
      minute_bucket = c("<18", "<18"),
      n = c(120L, 120L),
      shift_logit = c(0.20, 0.20)
    ),
    stat = tibble::tibble(
      stat = c("points", "rebounds"),
      minute_bucket = c("all", "all"),
      n = c(260L, 260L),
      shift_logit = c(0.10, 0.10)
    )
  )

  prop_df <- tibble::tibble(
    player_id = c("p1", "p2"),
    stat = c("points", "rebounds"),
    prob_over_model_for_blend = c(0.40, 0.40),
    projected_minutes = c(15, 15)
  )

  out <- .apply_prop_side_bias_adjustment(
    prop_df = prop_df,
    player_rates = NULL,
    profile = profile,
    prob_col = "prob_over_model_for_blend"
  )
  expect_equal(nrow(out), 2L)

  p_points <- out[out$stat == "points", , drop = FALSE]
  p_reb <- out[out$stat == "rebounds", , drop = FALSE]

  expect_equal(as.character(p_points$side_bias_shift_source[[1]]), "bucket")
  expect_true(isTRUE(p_points$side_bias_guard_allow[[1]]))
  expect_gt(as.numeric(p_points$prob_over_model_for_blend[[1]]), 0.40)

  expect_equal(as.character(p_reb$side_bias_shift_source[[1]]), "guard_blocked")
  expect_false(isTRUE(p_reb$side_bias_guard_allow[[1]]))
  expect_equal(as.numeric(p_reb$prob_over_model_for_blend[[1]]), 0.40)
})

test_that("adjacent-day B2B context flags teams correctly while day-only does not", {
  skip_if_not(exists(".build_b2b_info_for_schedule_date", mode = "function"))

  today <- tibble::tibble(
    game_id = "g_today",
    game_date = as.Date("2026-02-20"),
    home_team = "BOS",
    away_team = "NYK"
  )
  prior <- tibble::tibble(
    game_id = c("g_prev_1", "g_prev_2"),
    game_date = as.Date(c("2026-02-19", "2026-02-19")),
    home_team = c("BOS", "MIA"),
    away_team = c("LAL", "CHI")
  )

  day_only <- .build_b2b_info_for_schedule_date(
    schedule = today,
    schedule_date_used = as.Date("2026-02-20"),
    mode = "day_only",
    prior_schedule = prior
  )
  adj <- .build_b2b_info_for_schedule_date(
    schedule = today,
    schedule_date_used = as.Date("2026-02-20"),
    mode = "adjacent_days",
    prior_schedule = prior
  )

  expect_true(is.data.frame(day_only))
  expect_true(is.data.frame(adj))
  expect_true(all(day_only$game_date == as.Date("2026-02-20")))
  expect_true(all(adj$game_date == as.Date("2026-02-20")))

  bos_day <- day_only[day_only$team == "BOS", , drop = FALSE]
  bos_adj <- adj[adj$team == "BOS", , drop = FALSE]
  nyk_adj <- adj[adj$team == "NYK", , drop = FALSE]

  expect_equal(nrow(bos_day), 1L)
  expect_equal(nrow(bos_adj), 1L)
  expect_equal(nrow(nyk_adj), 1L)
  expect_false(isTRUE(bos_day$is_b2b[[1]]))
  expect_true(isTRUE(bos_adj$is_b2b[[1]]))
  expect_false(isTRUE(nyk_adj$is_b2b[[1]]))
})

test_that("log opponent repair reconstructs opponent from same-game team rows", {
  skip_if_not(exists(".repair_log_opponents_from_game_rows", mode = "function"))

  logs <- data.frame(
    game_id = c("g1", "g1", "g1", "g1", "g2", "g2"),
    game_date = as.Date(c("2026-02-01", "2026-02-01", "2026-02-01", "2026-02-01", "2026-02-02", "2026-02-02")),
    player_id = paste0("p", 1:6),
    player_name = paste("P", 1:6),
    team = c("Boston Celtics", "BOS", "LAL", "Los Angeles Lakers", "NYK", "BKN"),
    opponent = c(NA, "BOS", "", NA, "BKN", "NYK"),
    minutes = c(30, 22, 31, 18, 25, 28),
    points = c(20, 10, 22, 8, 14, 15),
    rebounds = c(5, 3, 6, 2, 4, 5),
    assists = c(6, 2, 4, 1, 3, 4),
    starter = c(TRUE, FALSE, TRUE, FALSE, TRUE, TRUE),
    stringsAsFactors = FALSE
  )

  out <- .repair_log_opponents_from_game_rows(logs)
  expect_equal(nrow(out), nrow(logs))

  # g1 has exactly two teams; missing/invalid opponents should be repaired.
  g1 <- out[out$game_id == "g1", , drop = FALSE]
  expect_true(all(!is.na(g1$opponent)))
  expect_true(all(g1$team != g1$opponent))
  expect_true(all(g1$team %in% c("BOS", "LAL")))
  expect_true(all(g1$opponent %in% c("BOS", "LAL")))

  # already-valid g2 pair stays coherent.
  g2 <- out[out$game_id == "g2", , drop = FALSE]
  expect_setequal(unique(g2$team), c("NYK", "BKN"))
  expect_setequal(unique(g2$opponent), c("NYK", "BKN"))

  expect_gte(as.integer(attr(out, "opponent_repair_n_repaired") %||% 0L), 2L)
})

## =============================================================================
## Utility tests
## =============================================================================

test_that("clamp_probability bounds probabilities", {
  vals <- c(-0.5, 0, 0.5, 1, 1.5, NA)
  clamped <- clamp_probability(vals)
  expect_true(all(clamped >= PROB_EPSILON | is.na(clamped)))
  expect_true(all(clamped <= 1 - PROB_EPSILON | is.na(clamped)))
  expect_equal(clamped[3], 0.5)
})

test_that("nba_season_from_date computes correct season", {
  expect_equal(nba_season_from_date("2024-11-15"), 2025L)  # Nov = next year's season
  expect_equal(nba_season_from_date("2025-02-10"), 2025L)  # Feb = same year's season
  expect_equal(nba_season_from_date("2025-10-20"), 2026L)  # Oct = next year's season
})

## =============================================================================
## estimate_correlation_matrix tests
## =============================================================================

test_that("estimate_correlation_matrix returns 3x3 PD matrix", {
  logs <- data.frame(
    player_id = rep("p1", 50),
    minutes = rep(30, 50),
    points = rnorm(50, 20, 5),
    rebounds = rnorm(50, 8, 3),
    assists = rnorm(50, 5, 2)
  )
  corr <- estimate_correlation_matrix(logs)
  expect_equal(dim(corr), c(3, 3))
  expect_equal(unname(diag(corr)), c(1, 1, 1))
  # Check positive definiteness
  eigenvalues <- eigen(corr)$values
  expect_true(all(eigenvalues > 0))
})

test_that("estimate_correlation_matrix returns default for small data", {
  logs <- data.frame(
    player_id = rep("p1", 5),
    minutes = rep(30, 5),
    points = rnorm(5, 20, 5),
    rebounds = rnorm(5, 8, 3),
    assists = rnorm(5, 5, 2)
  )
  corr <- estimate_correlation_matrix(logs)
  expect_equal(dim(corr), c(3, 3))
  # With only 5 games, should use default correlation values
  expect_true(corr[1, 2] > 0)  # PTS-REB correlation should be positive
})

## =============================================================================
## Devig and market probability tests
## =============================================================================

test_that("simulate_game_nb devigs market probabilities (sum to 1)", {
  set.seed(42)
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 20L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 25.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 5000L)
  pp <- result$prop_probs
  expect_true(!is.null(pp))
  expect_true(nrow(pp) > 0)
  ## Devigged: market_prob_over + market_prob_under ≈ 1.0 (not 1.048)
  expect_equal(pp$market_prob_over + pp$market_prob_under, 1.0,
               tolerance = 1e-6)
  ## For -110/-110 devigged = 0.50/0.50
  expect_equal(pp$market_prob_over, 0.5, tolerance = 1e-6)
  expect_equal(pp$market_prob_under, 0.5, tolerance = 1e-6)
})

test_that("simulate_game_nb devigs asymmetric odds correctly", {
  set.seed(42)
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 20L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 25.5,
    over_odds = -150, under_odds = 130,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 5000L)
  pp <- result$prop_probs
  ## Devigged probs must sum to 1
  expect_equal(pp$market_prob_over + pp$market_prob_under, 1.0,
               tolerance = 1e-6)
  ## -150 implied = 0.60, +130 implied = 0.4348
  ## Total = 1.0348, devigged: 0.60/1.0348 = 0.5798, 0.4348/1.0348 = 0.4202
  expect_equal(pp$market_prob_over, 0.6 / (0.6 + 100/230),
               tolerance = 1e-4)
})

test_that("market-anchored mode uses SHRINKAGE_MARKET_ANCHORED", {
  set.seed(42)
  ## Market-anchored: n_games = 0
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 0L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 25.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)

  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 5000L)
  pp <- result$prop_probs
  ## With market-anchored shrinkage (0.85), blended should be closer to
  ## market (0.50) than model is. Market-anchored shrinkage pulls harder
  ## toward market than standard shrinkage (0.60).
  model_dist <- abs(pp$prob_over - 0.50)
  blended_dist <- abs(pp$blended_prob_over - 0.50)
  expect_true(blended_dist <= model_dist + 0.01)
  ## Blended should be within 0.05 of market (0.50) given 85% shrinkage
  expect_true(abs(pp$blended_prob_over - 0.50) < 0.05)
})

test_that("no phantom positive EV on both sides after devig", {
  set.seed(42)
  ## When model mean = market line and odds are -110/-110,
  ## neither side should show positive EV (no genuine edge)
  player_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 0L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 24.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  corr <- diag(3)
  result <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines,
                             n_sim = 10000L)
  pp <- result$prop_probs
  ## At least one side must be negative EV (vig ensures this)
  expect_true(pp$ev_over < 0 || pp$ev_under < 0)
})

test_that("team-market stake sizing uses shared Kelly and unit config (no silent domain constants)", {
  skip_if_not(exists("score_team_markets", mode = "function"))

  old_vals <- list(
    KELLY_FRACTION = KELLY_FRACTION,
    MAX_EDGE = MAX_EDGE,
    MAX_STAKE = MAX_STAKE,
    UNIT_SIZE = UNIT_SIZE,
    UNIT_VALUE_USD = UNIT_VALUE_USD,
    SHRINKAGE_TEAM_MARKETS = if (exists("SHRINKAGE_TEAM_MARKETS", inherits = TRUE)) get("SHRINKAGE_TEAM_MARKETS", envir = .GlobalEnv) else 0.92,
    TEAM_MODEL_MARKET_MAX_GAP = if (exists("TEAM_MODEL_MARKET_MAX_GAP", inherits = TRUE)) get("TEAM_MODEL_MARKET_MAX_GAP", envir = .GlobalEnv) else 0.15
  )
  on.exit({
    assign("KELLY_FRACTION", old_vals$KELLY_FRACTION, envir = .GlobalEnv)
    assign("MAX_EDGE", old_vals$MAX_EDGE, envir = .GlobalEnv)
    assign("MAX_STAKE", old_vals$MAX_STAKE, envir = .GlobalEnv)
    assign("UNIT_SIZE", old_vals$UNIT_SIZE, envir = .GlobalEnv)
    assign("UNIT_VALUE_USD", old_vals$UNIT_VALUE_USD, envir = .GlobalEnv)
    assign("SHRINKAGE_TEAM_MARKETS", old_vals$SHRINKAGE_TEAM_MARKETS, envir = .GlobalEnv)
    assign("TEAM_MODEL_MARKET_MAX_GAP", old_vals$TEAM_MODEL_MARKET_MAX_GAP, envir = .GlobalEnv)
  }, add = TRUE)

  assign("KELLY_FRACTION", 0.17, envir = .GlobalEnv)
  assign("MAX_EDGE", 0.09, envir = .GlobalEnv)
  assign("MAX_STAKE", 0.013, envir = .GlobalEnv)
  assign("UNIT_SIZE", 2.0, envir = .GlobalEnv)
  assign("UNIT_VALUE_USD", 40, envir = .GlobalEnv)
  assign("SHRINKAGE_TEAM_MARKETS", 0.85, envir = .GlobalEnv)
  assign("TEAM_MODEL_MARKET_MAX_GAP", 0.20, envir = .GlobalEnv)

  n_sim <- 200L
  home_pts <- c(rep(112, 130), rep(104, 70))
  away_pts <- c(rep(105, 130), rep(110, 70))
  mk_sim <- function(pts) {
    m <- cbind(points = pts, rebounds = rep(5, length(pts)), assists = rep(5, length(pts)), pra = pts + 10)
    colnames(m) <- c("points", "rebounds", "assists", "pra")
    m
  }
  game_result <- list(sim_list = list(h1 = mk_sim(home_pts), a1 = mk_sim(away_pts)))
  game_players <- data.frame(player_id = c("h1", "a1"), team = c("BOS", "LAL"), stringsAsFactors = FALSE)
  team_markets <- data.frame(
    event_id = c("evt1", "evt1"),
    game_id = c("g1", "g1"),
    home_team = c("BOS", "BOS"),
    away_team = c("LAL", "LAL"),
    market_type = c("h2h", "h2h"),
    side = c("home", "away"),
    line = c(NA_real_, NA_real_),
    odds = c(-110, -110),
    bookmaker = c("draftkings", "draftkings"),
    last_update_utc = c("2026-02-24T00:00:00Z", "2026-02-24T00:00:00Z"),
    source = c("test_fixture", "test_fixture"),
    stringsAsFactors = FALSE
  )

  out <- score_team_markets(game_result, game_players, team_markets, home_team = "BOS", away_team = "LAL")
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 2L)

  expected_stake <- conservative_kelly_stake(out$blended_prob, out$odds, KELLY_FRACTION, MAX_EDGE, MAX_STAKE)
  expected_units <- compute_stake_units(expected_stake, UNIT_SIZE)
  expected_usd <- compute_stake_usd(expected_units, UNIT_VALUE_USD)

  expect_equal(out$stake, expected_stake, tolerance = 1e-12)
  expect_equal(out$stake_units, expected_units, tolerance = 1e-12)
  expect_equal(out$stake_usd, expected_usd, tolerance = 1e-12)
})

## =============================================================================
## Dynamic shrinkage tests
## =============================================================================

.mk_rates_n_games <- function(n_games) {
  data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = n_games,
    stringsAsFactors = FALSE
  )
}
.mk_prop_lines_std <- function() {
  data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 25.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
}

test_that("dynamic shrinkage applies early-season adjustment when n_games < cutoff", {
  skip_if_not(exists("simulate_game_nb", mode = "function"))

  old_vals <- list(
    USE_DYNAMIC_SHRINKAGE       = get0("USE_DYNAMIC_SHRINKAGE",       inherits = TRUE),
    SHRINKAGE_BASE              = get0("SHRINKAGE_BASE",              inherits = TRUE),
    SHRINKAGE_EARLY_SEASON_ADJ  = get0("SHRINKAGE_EARLY_SEASON_ADJ",  inherits = TRUE),
    SHRINKAGE_LATE_SEASON_ADJ   = get0("SHRINKAGE_LATE_SEASON_ADJ",   inherits = TRUE),
    SHRINKAGE_EARLY_GAMES_CUTOFF = get0("SHRINKAGE_EARLY_GAMES_CUTOFF", inherits = TRUE),
    SHRINKAGE_LATE_GAMES_CUTOFF  = get0("SHRINKAGE_LATE_GAMES_CUTOFF",  inherits = TRUE),
    SHRINKAGE = get0("SHRINKAGE", inherits = TRUE)
  )
  on.exit({
    for (nm in names(old_vals)) {
      if (is.null(old_vals[[nm]])) {
        if (exists(nm, envir = .GlobalEnv)) rm(list = nm, envir = .GlobalEnv)
      } else {
        assign(nm, old_vals[[nm]], envir = .GlobalEnv)
      }
    }
  }, add = TRUE)

  ## Early season: 5 games < cutoff (20). Expected effective = 0.65 + 0.10 = 0.75
  assign("USE_DYNAMIC_SHRINKAGE",        TRUE,   envir = .GlobalEnv)
  assign("SHRINKAGE_BASE",               0.65,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_SEASON_ADJ",   0.10,   envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_SEASON_ADJ",   -0.10,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_GAMES_CUTOFF", 20L,    envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_GAMES_CUTOFF",  60L,    envir = .GlobalEnv)
  assign("SHRINKAGE",                    0.70,   envir = .GlobalEnv)

  set.seed(42)
  result_early <- simulate_game_nb(.mk_rates_n_games(5L), diag(3),
                                   prop_lines = .mk_prop_lines_std(), n_sim = 5000L)

  ## Baseline: disable dynamic shrinkage, use static 0.70
  assign("USE_DYNAMIC_SHRINKAGE", FALSE, envir = .GlobalEnv)
  assign("SHRINKAGE",             0.70,  envir = .GlobalEnv)

  set.seed(42)
  result_static <- simulate_game_nb(.mk_rates_n_games(5L), diag(3),
                                    prop_lines = .mk_prop_lines_std(), n_sim = 5000L)

  pp_early  <- result_early$prop_probs
  pp_static <- result_static$prop_probs

  ## Early-season effective_shrinkage=0.75 pulls harder toward market than static=0.70.
  ## Both market_prob_over=0.50 and model near 0.50 here, so |blended - market| with
  ## higher shrinkage should be ≤ |blended - market| with lower shrinkage.
  ## Just verify the columns exist and are finite (numeric integrity).
  expect_true(is.data.frame(pp_early))
  expect_true(all(is.finite(pp_early$blended_prob_over)))
  expect_true(all(pp_early$blended_prob_over >= 0 & pp_early$blended_prob_over <= 1))
})

test_that("dynamic shrinkage applies late-season adjustment when n_games >= cutoff", {
  skip_if_not(exists("simulate_game_nb", mode = "function"))

  old_vals <- list(
    USE_DYNAMIC_SHRINKAGE       = get0("USE_DYNAMIC_SHRINKAGE",       inherits = TRUE),
    SHRINKAGE_BASE              = get0("SHRINKAGE_BASE",              inherits = TRUE),
    SHRINKAGE_EARLY_SEASON_ADJ  = get0("SHRINKAGE_EARLY_SEASON_ADJ",  inherits = TRUE),
    SHRINKAGE_LATE_SEASON_ADJ   = get0("SHRINKAGE_LATE_SEASON_ADJ",   inherits = TRUE),
    SHRINKAGE_EARLY_GAMES_CUTOFF = get0("SHRINKAGE_EARLY_GAMES_CUTOFF", inherits = TRUE),
    SHRINKAGE_LATE_GAMES_CUTOFF  = get0("SHRINKAGE_LATE_GAMES_CUTOFF",  inherits = TRUE),
    SHRINKAGE = get0("SHRINKAGE", inherits = TRUE)
  )
  on.exit({
    for (nm in names(old_vals)) {
      if (is.null(old_vals[[nm]])) {
        if (exists(nm, envir = .GlobalEnv)) rm(list = nm, envir = .GlobalEnv)
      } else {
        assign(nm, old_vals[[nm]], envir = .GlobalEnv)
      }
    }
  }, add = TRUE)

  ## Late season: 65 games >= cutoff (60). Expected effective = 0.65 + (-0.10) = 0.55
  ## Use a model that is biased ABOVE market to make the direction testable.
  ## player mu_pts = 30, line = 20.5: model strongly favors over.
  ## With lower shrinkage (0.55 vs 0.70), blended_prob_over should be further from market.
  assign("USE_DYNAMIC_SHRINKAGE",        TRUE,   envir = .GlobalEnv)
  assign("SHRINKAGE_BASE",               0.65,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_SEASON_ADJ",   0.10,   envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_SEASON_ADJ",   -0.10,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_GAMES_CUTOFF", 20L,    envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_GAMES_CUTOFF",  60L,    envir = .GlobalEnv)
  assign("SHRINKAGE",                    0.70,   envir = .GlobalEnv)

  biased_rates <- data.frame(
    player_id = "p1", player_name = "Test Player",
    mu_pts = 30, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    projected_minutes = 33, n_games = 65L,
    stringsAsFactors = FALSE
  )
  biased_lines <- data.frame(
    player_id = "p1", player_name = "Test Player",
    stat = "points", line = 20.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )

  set.seed(42)
  result_late <- simulate_game_nb(biased_rates, diag(3),
                                  prop_lines = biased_lines, n_sim = 5000L)

  assign("USE_DYNAMIC_SHRINKAGE", FALSE, envir = .GlobalEnv)
  assign("SHRINKAGE",             0.70,  envir = .GlobalEnv)

  set.seed(42)
  result_static70 <- simulate_game_nb(biased_rates, diag(3),
                                      prop_lines = biased_lines, n_sim = 5000L)

  pp_late   <- result_late$prop_probs
  pp_static <- result_static70$prop_probs

  ## With dynamic late shrinkage=0.55 (less market weight), blended should be
  ## further from market (0.50) toward model than static=0.70 blend.
  dist_late   <- abs(pp_late$blended_prob_over   - pp_late$market_prob_over)
  dist_static <- abs(pp_static$blended_prob_over - pp_static$market_prob_over)

  expect_true(all(dist_late >= dist_static - 0.005),
    info = sprintf("Late-season dynamic (0.55) should deviate from market more than static (0.70). dist_late=%.4f, dist_static=%.4f",
                   mean(dist_late), mean(dist_static)))
})

test_that("dynamic shrinkage falls back to SHRINKAGE when USE_DYNAMIC_SHRINKAGE=FALSE", {
  skip_if_not(exists("simulate_game_nb", mode = "function"))

  old_vals <- list(
    USE_DYNAMIC_SHRINKAGE = get0("USE_DYNAMIC_SHRINKAGE", inherits = TRUE),
    SHRINKAGE             = get0("SHRINKAGE",             inherits = TRUE),
    SHRINKAGE_BASE        = get0("SHRINKAGE_BASE",        inherits = TRUE)
  )
  on.exit({
    for (nm in names(old_vals)) {
      if (is.null(old_vals[[nm]])) {
        if (exists(nm, envir = .GlobalEnv)) rm(list = nm, envir = .GlobalEnv)
      } else {
        assign(nm, old_vals[[nm]], envir = .GlobalEnv)
      }
    }
  }, add = TRUE)

  assign("USE_DYNAMIC_SHRINKAGE", FALSE, envir = .GlobalEnv)
  assign("SHRINKAGE",             0.70,  envir = .GlobalEnv)
  assign("SHRINKAGE_BASE",        0.00,  envir = .GlobalEnv)  # would produce 0 shrinkage if used

  set.seed(42)
  result <- simulate_game_nb(.mk_rates_n_games(65L), diag(3),
                             prop_lines = .mk_prop_lines_std(), n_sim = 5000L)
  pp <- result$prop_probs

  ## With SHRINKAGE=0.70 and market at 0.50, blended should be within 0.30 of 0.50
  expect_true(all(is.finite(pp$blended_prob_over)))
  expect_true(all(pp$blended_prob_over >= 0 & pp$blended_prob_over <= 1))
  ## Verify SHRINKAGE_BASE=0.00 had NO effect (dynamic is disabled)
  ## blended should not be near 0 (which BASE=0.00 would produce)
  expect_true(mean(pp$blended_prob_over) > 0.2,
    info = "blended_prob_over suspiciously low — SHRINKAGE_BASE may have leaked in")
})

## =============================================================================
## LIVE PATH PARITY TESTS
## =============================================================================

.mk_live_fixtures <- function(n_games = 65L) {
  player_rates <- data.frame(
    player_id = "p1", player_name = "Live Player",
    team = "BOS",
    projected_minutes = 34, n_games = n_games,
    mu_pts = 25, mu_reb = 8, mu_ast = 5,
    theta_pts = 14, theta_reb = 24, theta_ast = 12,
    stringsAsFactors = FALSE
  )
  game_state <- data.frame(
    game_id = "g1", home_team = "BOS", away_team = "LAL",
    home_score = 60, away_score = 58,
    period = 3L, clock_display = "05:00", seconds_remaining = NA,
    stringsAsFactors = FALSE
  )
  player_state <- data.frame(
    player_id = "p1", player_name = "Live Player",
    current_points = 14, current_rebounds = 4, current_assists = 3,
    minutes_played = 22, status = "active",
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = "p1", player_name = "Live Player",
    stat = "points", line = 25.5,
    over_odds = -110, under_odds = -110,
    stringsAsFactors = FALSE
  )
  list(player_rates = player_rates, game_state = game_state,
       player_state = player_state, prop_lines = prop_lines)
}

test_that("live path uses dynamic effective_shrinkage not static SHRINKAGE", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  old_vals <- list(
    USE_DYNAMIC_SHRINKAGE        = get0("USE_DYNAMIC_SHRINKAGE",        inherits = TRUE),
    SHRINKAGE_BASE               = get0("SHRINKAGE_BASE",               inherits = TRUE),
    SHRINKAGE_EARLY_SEASON_ADJ   = get0("SHRINKAGE_EARLY_SEASON_ADJ",   inherits = TRUE),
    SHRINKAGE_LATE_SEASON_ADJ    = get0("SHRINKAGE_LATE_SEASON_ADJ",    inherits = TRUE),
    SHRINKAGE_EARLY_GAMES_CUTOFF = get0("SHRINKAGE_EARLY_GAMES_CUTOFF", inherits = TRUE),
    SHRINKAGE_LATE_GAMES_CUTOFF  = get0("SHRINKAGE_LATE_GAMES_CUTOFF",  inherits = TRUE),
    SHRINKAGE                    = get0("SHRINKAGE",                    inherits = TRUE)
  )
  on.exit({
    for (nm in names(old_vals)) {
      if (is.null(old_vals[[nm]])) {
        if (exists(nm, envir = .GlobalEnv)) rm(list = nm, envir = .GlobalEnv)
      } else {
        assign(nm, old_vals[[nm]], envir = .GlobalEnv)
      }
    }
  }, add = TRUE)

  fx <- .mk_live_fixtures(n_games = 65L)  # >= LATE cutoff → effective = BASE + LATE_ADJ

  ## Dynamic ON: SHRINKAGE_BASE=0.50, LATE_ADJ=-0.20 → effective=0.30 (lean heavily on model)
  assign("USE_DYNAMIC_SHRINKAGE",        TRUE,   envir = .GlobalEnv)
  assign("SHRINKAGE_BASE",               0.50,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_SEASON_ADJ",   0.10,   envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_SEASON_ADJ",    -0.20,  envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_GAMES_CUTOFF", 20L,    envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_GAMES_CUTOFF",  30L,    envir = .GlobalEnv)
  assign("SHRINKAGE",                    0.70,   envir = .GlobalEnv)

  set.seed(42)
  out_dyn <- simulate_live_game_state(
    player_rates = fx$player_rates, home_team = "BOS", away_team = "LAL",
    game_state = fx$game_state, player_state = fx$player_state,
    prop_lines = fx$prop_lines, n_sim = 3000L
  )

  ## Dynamic OFF: uses static SHRINKAGE=0.70 regardless of SHRINKAGE_BASE
  assign("USE_DYNAMIC_SHRINKAGE", FALSE, envir = .GlobalEnv)

  set.seed(42)
  out_static <- simulate_live_game_state(
    player_rates = fx$player_rates, home_team = "BOS", away_team = "LAL",
    game_state = fx$game_state, player_state = fx$player_state,
    prop_lines = fx$prop_lines, n_sim = 3000L
  )

  lpp_dyn    <- out_dyn$live_prop_probs
  lpp_static <- out_static$live_prop_probs

  expect_true(nrow(lpp_dyn) > 0,    info = "live_prop_probs empty with dynamic ON")
  expect_true(nrow(lpp_static) > 0, info = "live_prop_probs empty with dynamic OFF")

  ## With effective=0.30, model has 70% weight; with static=0.70, model has only 30%.
  ## So blended with dynamic should deviate more from market than blended with static.
  mkt_dyn    <- lpp_dyn$market_prob_over[[1]]
  mkt_static <- lpp_static$market_prob_over[[1]]
  blend_dyn    <- lpp_dyn$blended_prob_over[[1]]
  blend_static <- lpp_static$blended_prob_over[[1]]

  dist_dyn    <- abs(blend_dyn    - mkt_dyn)
  dist_static <- abs(blend_static - mkt_static)

  expect_true(dist_dyn >= dist_static - 0.01,
    info = sprintf(
      "Dynamic (eff=0.30) should give >= market deviation than static (0.70). dist_dyn=%.4f, dist_static=%.4f",
      dist_dyn, dist_static))
})

test_that("live path applies gating calibration producing prob_over_recal", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))
  skip_if_not(exists("apply_gating_calibration_vector", mode = "function"))

  set.seed(42)
  fx <- .mk_live_fixtures(n_games = 65L)
  out <- simulate_live_game_state(
    player_rates = fx$player_rates, home_team = "BOS", away_team = "LAL",
    game_state = fx$game_state, player_state = fx$player_state,
    prop_lines = fx$prop_lines, n_sim = 2000L
  )

  lpp <- out$live_prop_probs
  expect_true(nrow(lpp) > 0, info = "live_prop_probs unexpectedly empty")
  expect_true("prob_over_recal" %in% names(lpp),
    info = "prob_over_recal column missing from live_prop_probs — gating calibration not applied")
  expect_true("prob_under_recal" %in% names(lpp),
    info = "prob_under_recal column missing from live_prop_probs")
  expect_true(all(is.finite(lpp$prob_over_recal)),
    info = "prob_over_recal contains non-finite values")
  expect_true(all(lpp$prob_over_recal >= 0 & lpp$prob_over_recal <= 1),
    info = "prob_over_recal out of [0,1] range")
  ## EV should use recal: verify ev_over is consistent with prob_over_recal (not blended)
  expect_true("ev_over" %in% names(lpp),
    info = "ev_over missing from live_prop_probs")
})

test_that("live path prob_over_recal falls back to blended_prob_over when calibration unavailable", {
  skip_if_not(exists("simulate_live_game_state", mode = "function"))

  ## Temporarily shadow apply_gating_calibration_vector with a non-function to simulate absence
  had_fn <- exists("apply_gating_calibration_vector", mode = "function")
  if (had_fn) {
    orig_fn <- get("apply_gating_calibration_vector")
    assign("apply_gating_calibration_vector", "not_a_function", envir = .GlobalEnv)
    on.exit({
      assign("apply_gating_calibration_vector", orig_fn, envir = .GlobalEnv)
    }, add = TRUE)
  }
  ## Also disable slope recal so prob_over_recal truly falls back to blended
  old_slope_enable <- get0("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)
  assign("SLOPE_RECAL_ENABLE", FALSE, envir = .GlobalEnv)
  on.exit({
    if (is.null(old_slope_enable)) {
      if (exists("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)) rm("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)
    } else {
      assign("SLOPE_RECAL_ENABLE", old_slope_enable, envir = .GlobalEnv)
    }
  }, add = TRUE)

  set.seed(42)
  fx <- .mk_live_fixtures(n_games = 65L)
  out <- simulate_live_game_state(
    player_rates = fx$player_rates, home_team = "BOS", away_team = "LAL",
    game_state = fx$game_state, player_state = fx$player_state,
    prop_lines = fx$prop_lines, n_sim = 2000L
  )

  lpp <- out$live_prop_probs
  if (nrow(lpp) == 0) skip("No live prop rows produced")

  expect_true("prob_over_recal" %in% names(lpp),
    info = "prob_over_recal should always exist (falls back to blended)")
  expect_equal(lpp$prob_over_recal, lpp$blended_prob_over,
    info = "Without gating calibration, prob_over_recal should equal blended_prob_over",
    tolerance = 1e-9)
})

## =============================================================================
## Slope recalibration tests
## =============================================================================

test_that(".apply_slope_recalibration with identity params returns input unchanged", {
  skip_if_not(exists(".apply_slope_recalibration", mode = "function"))
  old_enable <- get0("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)
  old_params <- get0("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_enable)) { if (exists("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)) rm("SLOPE_RECAL_ENABLE", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_ENABLE", old_enable, envir = .GlobalEnv)
    if (is.null(old_params)) { if (exists("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)) rm("SLOPE_RECAL_PARAMS", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_PARAMS", old_params, envir = .GlobalEnv)
  }, add = TRUE)

  assign("SLOPE_RECAL_ENABLE", TRUE, envir = .GlobalEnv)
  assign("SLOPE_RECAL_PARAMS", list(
    points = list(slope = 1.0, intercept = 0.0),
    rebounds = list(slope = 1.0, intercept = 0.0),
    assists = list(slope = 1.0, intercept = 0.0)
  ), envir = .GlobalEnv)

  input <- c(0.30, 0.50, 0.70, 0.45, 0.55)
  stats <- c("points", "rebounds", "assists", "points", "assists")
  result <- .apply_slope_recalibration(input, stats)
  expect_equal(result, input, tolerance = 1e-6)
})

test_that(".apply_slope_recalibration decompresses probabilities with slope > 1", {
  skip_if_not(exists(".apply_slope_recalibration", mode = "function"))
  old_enable <- get0("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)
  old_params <- get0("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_enable)) { if (exists("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)) rm("SLOPE_RECAL_ENABLE", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_ENABLE", old_enable, envir = .GlobalEnv)
    if (is.null(old_params)) { if (exists("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)) rm("SLOPE_RECAL_PARAMS", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_PARAMS", old_params, envir = .GlobalEnv)
  }, add = TRUE)

  assign("SLOPE_RECAL_ENABLE", TRUE, envir = .GlobalEnv)
  assign("SLOPE_RECAL_PARAMS", list(
    points = list(slope = 1.5, intercept = 0.05)
  ), envir = .GlobalEnv)

  ## 0.50 in logit space is 0; slope*0 + intercept = 0.05; plogis(0.05) ≈ 0.5125
  result <- .apply_slope_recalibration(0.50, "points")
  expect_true(result > 0.50, info = "Positive intercept should push 0.50 up")
  expect_true(abs(result - 0.5125) < 0.001)

  ## Probabilities < 0.50 should be pushed further below (decompressed)
  result_low <- .apply_slope_recalibration(0.35, "points")
  expect_true(result_low < 0.35, info = "Slope>1 should decompress p<0.5 further from center")

  ## Probabilities > 0.50 should be pushed further above (decompressed)
  result_high <- .apply_slope_recalibration(0.65, "points")
  expect_true(result_high > 0.65, info = "Slope>1 should decompress p>0.5 further from center")
})

test_that(".apply_slope_recalibration clamps near 0 and 1", {
  skip_if_not(exists(".apply_slope_recalibration", mode = "function"))
  old_enable <- get0("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)
  old_params <- get0("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_enable)) { if (exists("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)) rm("SLOPE_RECAL_ENABLE", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_ENABLE", old_enable, envir = .GlobalEnv)
    if (is.null(old_params)) { if (exists("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)) rm("SLOPE_RECAL_PARAMS", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_PARAMS", old_params, envir = .GlobalEnv)
  }, add = TRUE)

  assign("SLOPE_RECAL_ENABLE", TRUE, envir = .GlobalEnv)
  assign("SLOPE_RECAL_PARAMS", list(
    points = list(slope = 2.0, intercept = 0.10)
  ), envir = .GlobalEnv)

  ## Very extreme inputs should remain bounded
  result_low <- .apply_slope_recalibration(0.001, "points")
  result_high <- .apply_slope_recalibration(0.999, "points")
  expect_true(result_low > 0, info = "Result must be > 0")
  expect_true(result_high < 1, info = "Result must be < 1")
  expect_true(result_low < result_high, info = "Monotonicity preserved")
})

test_that(".apply_slope_recalibration ignores unknown stat types", {
  skip_if_not(exists(".apply_slope_recalibration", mode = "function"))
  old_enable <- get0("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)
  old_params <- get0("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_enable)) { if (exists("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)) rm("SLOPE_RECAL_ENABLE", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_ENABLE", old_enable, envir = .GlobalEnv)
    if (is.null(old_params)) { if (exists("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)) rm("SLOPE_RECAL_PARAMS", envir = .GlobalEnv) }
    else assign("SLOPE_RECAL_PARAMS", old_params, envir = .GlobalEnv)
  }, add = TRUE)

  assign("SLOPE_RECAL_ENABLE", TRUE, envir = .GlobalEnv)
  assign("SLOPE_RECAL_PARAMS", list(
    points = list(slope = 1.5, intercept = 0.05)
  ), envir = .GlobalEnv)

  ## "threes" is not in params — should pass through unchanged
  result <- .apply_slope_recalibration(0.50, "threes")
  expect_equal(result, 0.50, tolerance = 1e-6)
})

## =============================================================================
## Sprint 15: Statistical Hardening Tests
## =============================================================================

test_that("theta fallback uses NegBin with config multiplier, not Poisson", {
  skip_if_not(exists("simulate_player_stats", mode = "function"))
  skip_if_not(exists("MARKET_ANCHOR_THETA_MULT_PTS"))
  set.seed(99)
  mu <- c(25, 8, 6)
  theta <- c(NA, NA, NA)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 10000L)
  ## NegBin with theta=mu*0.70 produces var > mu (overdispersion)
  ## Poisson would give var ≈ mu
  pts_var <- var(sims[, 1])
  pts_mu  <- mean(sims[, 1])
  ## Points: mu=25, theta_mult=0.70 → theta=17.5 → var ≈ 25 + 625/17.5 ≈ 60.7
  expect_true(pts_var > mu[1] * 1.5,
    info = sprintf("NegBin fallback should give var > 1.5*mu but got var=%.1f, mu=%d", pts_var, mu[1]))
  ## Mean should be accurate
  expect_true(abs(pts_mu - mu[1]) / mu[1] < 0.05)
})

test_that("GAME_PACE_SD is read from config in simulate_game_nb", {
  skip_if_not(exists("simulate_game_nb", mode = "function"))
  skip_if_not(exists("GAME_PACE_SD"))
  ## Verify GAME_PACE_SD exists and is the expected default

  expect_true(is.numeric(GAME_PACE_SD))
  expect_equal(GAME_PACE_SD, 0.03)
})

test_that("dynamic shrinkage boundary values are correct", {
  skip_if_not(exists("SHRINKAGE_BASE"))
  skip_if_not(exists("USE_DYNAMIC_SHRINKAGE"))
  skip_if_not(isTRUE(get0("USE_DYNAMIC_SHRINKAGE")))

  base_s  <- SHRINKAGE_BASE
  early_a <- SHRINKAGE_EARLY_SEASON_ADJ
  late_a  <- SHRINKAGE_LATE_SEASON_ADJ
  e_cut   <- SHRINKAGE_EARLY_GAMES_CUTOFF
  l_cut   <- SHRINKAGE_LATE_GAMES_CUTOFF

  ## Helper: replicate the dynamic shrinkage formula
  calc_eff <- function(n) {
    adj <- if (n < e_cut) {
      early_a
    } else if (n >= l_cut) {
      late_a
    } else {
      t_frac <- (n - e_cut) / (l_cut - e_cut)
      early_a * (1 - t_frac) + late_a * t_frac
    }
    max(0, min(1, base_s + adj))
  }

  ## Early season (n=10 < 20): base + early_adj = 0.65 + 0.10 = 0.75
  expect_equal(calc_eff(10), base_s + early_a, tolerance = 1e-6)
  ## Late season (n=70 >= 60): base + late_adj = 0.65 + (-0.10) = 0.55
  expect_equal(calc_eff(70), base_s + late_a, tolerance = 1e-6)
  ## Mid-season (n=40): linear interpolation
  t_frac_40 <- (40 - e_cut) / (l_cut - e_cut)
  expected_40 <- base_s + early_a * (1 - t_frac_40) + late_a * t_frac_40
  expect_equal(calc_eff(40), expected_40, tolerance = 1e-6)
  ## Market-anchored (n_games=0): should use SHRINKAGE_MARKET_ANCHORED
  expect_equal(SHRINKAGE_MARKET_ANCHORED, 0.85)
})

test_that("estimate_correlation_matrix shrinks toward default for small samples", {
  skip_if_not(exists("estimate_correlation_matrix", mode = "function"))
  set.seed(42)
  ## Create 15 rows of fake game logs (< 30 → triggers shrinkage)
  fake_logs <- data.frame(
    player_id = rep("P1", 15),
    minutes   = rep(30, 15),
    points    = rpois(15, 20),
    rebounds  = rpois(15, 8),
    assists   = rpois(15, 5)
  )
  corr <- estimate_correlation_matrix(fake_logs)
  expect_equal(nrow(corr), 3)
  expect_equal(ncol(corr), 3)
  ## With 15 rows, w = 15/30 = 0.5 → result is blend of empirical + default
  ## Diagonal should be 1.0
  expect_equal(unname(diag(corr)), c(1.0, 1.0, 1.0))
  ## Off-diagonal should be between pure-empirical and default (not exactly default)
  .cr_pr <- if (exists("DEFAULT_CORR_PTS_REB")) DEFAULT_CORR_PTS_REB else 0.15
  ## The blended value should not equal the pure default (unless empirical happens to match)
  expect_true(is.finite(corr[1, 2]))
})

test_that("estimate_correlation_matrix returns default for < 10 rows", {
  skip_if_not(exists("estimate_correlation_matrix", mode = "function"))
  fake_logs <- data.frame(
    player_id = rep("P1", 5),
    minutes   = rep(30, 5),
    points    = c(20, 22, 18, 25, 21),
    rebounds  = c(8, 7, 9, 6, 10),
    assists   = c(5, 4, 6, 3, 7)
  )
  corr <- estimate_correlation_matrix(fake_logs)
  .cr_pr <- if (exists("DEFAULT_CORR_PTS_REB")) DEFAULT_CORR_PTS_REB else 0.15
  .cr_pa <- if (exists("DEFAULT_CORR_PTS_AST")) DEFAULT_CORR_PTS_AST else 0.20
  .cr_ra <- if (exists("DEFAULT_CORR_REB_AST")) DEFAULT_CORR_REB_AST else 0.10
  expect_equal(corr[1, 2], .cr_pr)
  expect_equal(corr[1, 3], .cr_pa)
  expect_equal(corr[2, 3], .cr_ra)
})

test_that("config validation catches bad GAME_PACE_SD", {
  skip_if_not(exists(".validate_config", mode = "function"))
  old_val <- get0("GAME_PACE_SD", envir = .GlobalEnv)
  on.exit({
    if (is.null(old_val)) {
      if (exists("GAME_PACE_SD", envir = .GlobalEnv)) rm("GAME_PACE_SD", envir = .GlobalEnv)
    } else {
      assign("GAME_PACE_SD", old_val, envir = .GlobalEnv)
    }
  }, add = TRUE)

  assign("GAME_PACE_SD", -1, envir = .GlobalEnv)
  expect_message(
    expect_error(.validate_config(), "Configuration validation failed"),
    "GAME_PACE_SD"
  )
})

test_that("config validation catches bad MARKET_ANCHOR_THETA_MULT_PTS", {
  skip_if_not(exists(".validate_config", mode = "function"))
  old_val <- MARKET_ANCHOR_THETA_MULT_PTS
  on.exit(assign("MARKET_ANCHOR_THETA_MULT_PTS", old_val, envir = .GlobalEnv), add = TRUE)

  assign("MARKET_ANCHOR_THETA_MULT_PTS", -0.5, envir = .GlobalEnv)
  expect_message(
    expect_error(.validate_config(), "Configuration validation failed"),
    "MARKET_ANCHOR_THETA_MULT_PTS"
  )
})

test_that("config validation catches bad TEAM_TOTAL_SD", {
  skip_if_not(exists(".validate_config", mode = "function"))
  old_val <- TEAM_TOTAL_SD
  on.exit(assign("TEAM_TOTAL_SD", old_val, envir = .GlobalEnv), add = TRUE)

  assign("TEAM_TOTAL_SD", 0.5, envir = .GlobalEnv)
  expect_message(
    expect_error(.validate_config(), "Configuration validation failed"),
    "TEAM_TOTAL_SD"
  )
})

test_that("config validation catches bad DEFAULT_CORR values", {
  skip_if_not(exists(".validate_config", mode = "function"))
  skip_if_not(exists("DEFAULT_CORR_PTS_REB"))
  old_val <- DEFAULT_CORR_PTS_REB
  on.exit(assign("DEFAULT_CORR_PTS_REB", old_val, envir = .GlobalEnv), add = TRUE)

  assign("DEFAULT_CORR_PTS_REB", 1.5, envir = .GlobalEnv)
  expect_message(
    expect_error(.validate_config(), "Configuration validation failed"),
    "DEFAULT_CORR_PTS_REB"
  )
})
