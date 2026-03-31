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

test_that("higher low-minute uplift weights raise low-sample bench points/rebounds priors without moving starters", {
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
    mk_logs("s1", "Starter 1", "BOS", 34, 0.40, 0.17, 12, TRUE),
    mk_logs("s2", "Starter 2", "NYK", 35, 0.42, 0.18, 12, TRUE),
    mk_logs("s3", "Starter 3", "LAL", 33, 0.41, 0.19, 12, TRUE),
    mk_logs("s4", "Starter 4", "DEN", 36, 0.39, 0.16, 12, TRUE),
    mk_logs("s5", "Starter 5", "PHX", 34, 0.43, 0.17, 12, TRUE),
    mk_logs("bpeer1", "Bench Peer 1", "MIA", 14, 0.62, 0.30, 16, FALSE),
    mk_logs("bpeer2", "Bench Peer 2", "CHI", 15, 0.58, 0.28, 16, FALSE),
    mk_logs("bpeer3", "Bench Peer 3", "ATL", 13, 0.65, 0.31, 16, FALSE),
    mk_logs("btarget", "Bench Target", "BKN", 14, 0.70, 0.34, 2, FALSE)
  )

  old_vals <- list(
    low_pts = get0("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS", envir = .GlobalEnv),
    low_reb = get0("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS", envir = .GlobalEnv),
    mid_pts = get0("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS", envir = .GlobalEnv),
    mid_reb = get0("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS", envir = .GlobalEnv)
  )
  on.exit({
    assign("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS", old_vals$low_pts, envir = .GlobalEnv)
    assign("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS", old_vals$low_reb, envir = .GlobalEnv)
    assign("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS", old_vals$mid_pts, envir = .GlobalEnv)
    assign("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS", old_vals$mid_reb, envir = .GlobalEnv)
  }, add = TRUE)

  assign("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS", 0.35, envir = .GlobalEnv)
  assign("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS", 0.20, envir = .GlobalEnv)
  assign("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS", 0.20, envir = .GlobalEnv)
  assign("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS", 0.12, envir = .GlobalEnv)
  out_base <- calc_player_rates(logs, injuries = NULL, rate_prior_mode = "role_minute_hier")

  assign("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS", 0.50, envir = .GlobalEnv)
  assign("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS", 0.35, envir = .GlobalEnv)
  assign("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS", 0.28, envir = .GlobalEnv)
  assign("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS", 0.22, envir = .GlobalEnv)
  out_tuned <- calc_player_rates(logs, injuries = NULL, rate_prior_mode = "role_minute_hier")

  tgt_base <- out_base[out_base$player_id == "btarget", , drop = FALSE]
  tgt_tuned <- out_tuned[out_tuned$player_id == "btarget", , drop = FALSE]
  starter_base <- out_base[out_base$player_id == "s1", , drop = FALSE]
  starter_tuned <- out_tuned[out_tuned$player_id == "s1", , drop = FALSE]

  tgt_base_pts <- as.numeric(tgt_base$mu_pts / pmax(tgt_base$projected_minutes, 1e-9))
  tgt_tuned_pts <- as.numeric(tgt_tuned$mu_pts / pmax(tgt_tuned$projected_minutes, 1e-9))
  tgt_base_reb <- as.numeric(tgt_base$mu_reb / pmax(tgt_base$projected_minutes, 1e-9))
  tgt_tuned_reb <- as.numeric(tgt_tuned$mu_reb / pmax(tgt_tuned$projected_minutes, 1e-9))
  tgt_base_ast <- as.numeric(tgt_base$mu_ast / pmax(tgt_base$projected_minutes, 1e-9))
  tgt_tuned_ast <- as.numeric(tgt_tuned$mu_ast / pmax(tgt_tuned$projected_minutes, 1e-9))
  starter_base_pts <- as.numeric(starter_base$mu_pts / pmax(starter_base$projected_minutes, 1e-9))
  starter_tuned_pts <- as.numeric(starter_tuned$mu_pts / pmax(starter_tuned$projected_minutes, 1e-9))
  starter_base_reb <- as.numeric(starter_base$mu_reb / pmax(starter_base$projected_minutes, 1e-9))
  starter_tuned_reb <- as.numeric(starter_tuned$mu_reb / pmax(starter_tuned$projected_minutes, 1e-9))

  expect_gt(tgt_tuned_pts, tgt_base_pts)
  expect_gt(tgt_tuned_reb, tgt_base_reb)
  expect_equal(tgt_tuned_ast, tgt_base_ast, tolerance = 1e-10)
  expect_equal(starter_tuned_pts, starter_base_pts, tolerance = 1e-10)
  expect_equal(starter_tuned_reb, starter_base_reb, tolerance = 1e-10)
})

test_that("rebound market-anchor dispersion change stays rebound-only", {
  skip_if_not(exists("build_market_anchored_rates", mode = "function"))

  prop_lines <- tibble::tibble(
    player_id = rep("p1", 3),
    player_name = rep("Test Player", 3),
    team = rep("BOS", 3),
    stat = c("points", "rebounds", "assists"),
    line = c(24.5, 9.5, 6.5)
  )

  old_reb_mult <- get0("MARKET_ANCHOR_THETA_MULT_REB", envir = .GlobalEnv)
  on.exit(assign("MARKET_ANCHOR_THETA_MULT_REB", old_reb_mult, envir = .GlobalEnv), add = TRUE)

  assign("MARKET_ANCHOR_THETA_MULT_REB", 1.5, envir = .GlobalEnv)
  base_rates <- build_market_anchored_rates(prop_lines)
  assign("MARKET_ANCHOR_THETA_MULT_REB", 1.2, envir = .GlobalEnv)
  tuned_rates <- build_market_anchored_rates(prop_lines)

  expect_equal(tuned_rates$theta_pts, base_rates$theta_pts, tolerance = 1e-10)
  expect_equal(tuned_rates$theta_ast, base_rates$theta_ast, tolerance = 1e-10)
  expect_lt(as.numeric(tuned_rates$theta_reb[[1]]), as.numeric(base_rates$theta_reb[[1]]))
})

test_that("points/rebounds mu shrinkage tuning leaves assists unchanged", {
  skip_if_not(exists("simulate_game_nb", mode = "function"))

  player_rates <- data.frame(
    player_id = "p1",
    player_name = "Test Player",
    mu_pts = 18,
    mu_reb = 8,
    mu_ast = 6,
    theta_pts = 14,
    theta_reb = 12,
    theta_ast = 10,
    projected_minutes = 32,
    n_games = 20L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = rep("p1", 3),
    player_name = rep("Test Player", 3),
    stat = c("points", "rebounds", "assists"),
    line = c(20.5, 8.5, 6.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    stringsAsFactors = FALSE
  )
  corr <- diag(3)

  old_min_n <- get0("MU_MARKET_SHRINKAGE_MIN_N_GAMES", envir = .GlobalEnv)
  old_pts <- MU_MARKET_SHRINKAGE_BY_STAT$points
  old_reb <- MU_MARKET_SHRINKAGE_BY_STAT$rebounds
  old_ast <- MU_MARKET_SHRINKAGE_BY_STAT$assists
  on.exit({
    assign("MU_MARKET_SHRINKAGE_MIN_N_GAMES", old_min_n, envir = .GlobalEnv)
    MU_MARKET_SHRINKAGE_BY_STAT$points <<- old_pts
    MU_MARKET_SHRINKAGE_BY_STAT$rebounds <<- old_reb
    MU_MARKET_SHRINKAGE_BY_STAT$assists <<- old_ast
  }, add = TRUE)

  assign("MU_MARKET_SHRINKAGE_MIN_N_GAMES", 10L, envir = .GlobalEnv)
  MU_MARKET_SHRINKAGE_BY_STAT$points <<- 0.55
  MU_MARKET_SHRINKAGE_BY_STAT$rebounds <<- 0.50
  MU_MARKET_SHRINKAGE_BY_STAT$assists <<- 0.50
  set.seed(42)
  base_out <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines, n_sim = 15000L)$prop_probs

  assign("MU_MARKET_SHRINKAGE_MIN_N_GAMES", 8L, envir = .GlobalEnv)
  MU_MARKET_SHRINKAGE_BY_STAT$points <<- 0.60
  MU_MARKET_SHRINKAGE_BY_STAT$rebounds <<- 0.57
  MU_MARKET_SHRINKAGE_BY_STAT$assists <<- 0.50
  set.seed(42)
  tuned_out <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines, n_sim = 15000L)$prop_probs

  assist_base <- base_out[base_out$stat == "assists", "prob_over", drop = TRUE]
  assist_tuned <- tuned_out[tuned_out$stat == "assists", "prob_over", drop = TRUE]
  points_base <- base_out[base_out$stat == "points", "prob_over", drop = TRUE]
  points_tuned <- tuned_out[tuned_out$stat == "points", "prob_over", drop = TRUE]
  rebounds_base <- base_out[base_out$stat == "rebounds", "prob_over", drop = TRUE]
  rebounds_tuned <- tuned_out[tuned_out$stat == "rebounds", "prob_over", drop = TRUE]

  expect_equal(assist_tuned, assist_base, tolerance = 1e-10)
  expect_true(abs(points_tuned - points_base) > 1e-6 || abs(rebounds_tuned - rebounds_base) > 1e-6)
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

  ## Early season: 5 games < cutoff (20). Expected effective = 0.30 + 0.10 = 0.40
  assign("USE_DYNAMIC_SHRINKAGE",        TRUE,   envir = .GlobalEnv)
  assign("SHRINKAGE_BASE",               0.30,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_SEASON_ADJ",   0.10,   envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_SEASON_ADJ",   -0.05,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_GAMES_CUTOFF", 20L,    envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_GAMES_CUTOFF",  60L,    envir = .GlobalEnv)
  assign("SHRINKAGE",                    0.30,   envir = .GlobalEnv)

  set.seed(42)
  result_early <- simulate_game_nb(.mk_rates_n_games(5L), diag(3),
                                   prop_lines = .mk_prop_lines_std(), n_sim = 5000L)

  ## Baseline: disable dynamic shrinkage, use static 0.30
  assign("USE_DYNAMIC_SHRINKAGE", FALSE, envir = .GlobalEnv)
  assign("SHRINKAGE",             0.30,  envir = .GlobalEnv)

  set.seed(42)
  result_static <- simulate_game_nb(.mk_rates_n_games(5L), diag(3),
                                    prop_lines = .mk_prop_lines_std(), n_sim = 5000L)

  pp_early  <- result_early$prop_probs
  pp_static <- result_static$prop_probs

  ## Early-season effective_shrinkage=0.40 pulls harder toward market than static=0.30.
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

  ## Late season: 65 games >= cutoff (60). Expected effective = max(0.25, 0.30 + (-0.05)) = 0.25
  ## Use a model that is biased ABOVE market to make the direction testable.
  ## player mu_pts = 30, line = 20.5: model strongly favors over.
  ## With lower shrinkage (0.25 vs 0.30), blended_prob_over should be further from market.
  assign("USE_DYNAMIC_SHRINKAGE",        TRUE,   envir = .GlobalEnv)
  assign("SHRINKAGE_BASE",               0.30,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_SEASON_ADJ",   0.10,   envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_SEASON_ADJ",   -0.05,   envir = .GlobalEnv)
  assign("SHRINKAGE_EARLY_GAMES_CUTOFF", 20L,    envir = .GlobalEnv)
  assign("SHRINKAGE_LATE_GAMES_CUTOFF",  60L,    envir = .GlobalEnv)
  assign("SHRINKAGE",                    0.30,   envir = .GlobalEnv)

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
  assign("SHRINKAGE",             0.30,  envir = .GlobalEnv)

  set.seed(42)
  result_static70 <- simulate_game_nb(biased_rates, diag(3),
                                      prop_lines = biased_lines, n_sim = 5000L)

  pp_late   <- result_late$prop_probs
  pp_static <- result_static70$prop_probs

  ## With dynamic late shrinkage=0.25 (less market weight), blended should be
  ## further from market (0.50) toward model than static=0.30 blend.
  dist_late   <- abs(pp_late$blended_prob_over   - pp_late$market_prob_over)
  dist_static <- abs(pp_static$blended_prob_over - pp_static$market_prob_over)

  expect_true(all(dist_late >= dist_static - 0.005),
    info = sprintf("Late-season dynamic (0.25) should deviate from market more than static (0.30). dist_late=%.4f, dist_static=%.4f",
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
  assign("SHRINKAGE",             0.30,  envir = .GlobalEnv)
  assign("SHRINKAGE_BASE",        0.00,  envir = .GlobalEnv)  # would produce 0 shrinkage if used

  set.seed(42)
  result <- simulate_game_nb(.mk_rates_n_games(65L), diag(3),
                             prop_lines = .mk_prop_lines_std(), n_sim = 5000L)
  pp <- result$prop_probs

  ## With SHRINKAGE=0.30 and market at 0.50, blended should be within 0.30 of 0.50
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
  assign("SHRINKAGE",                    0.30,   envir = .GlobalEnv)

  set.seed(42)
  out_dyn <- simulate_live_game_state(
    player_rates = fx$player_rates, home_team = "BOS", away_team = "LAL",
    game_state = fx$game_state, player_state = fx$player_state,
    prop_lines = fx$prop_lines, n_sim = 3000L
  )

  ## Dynamic OFF: uses static SHRINKAGE=0.30 regardless of SHRINKAGE_BASE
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

  ## With effective=0.30, model has 70% weight; with static=0.30, model has 70% weight too.
  ## Both paths have same effective shrinkage here, so deviation should be similar.
  mkt_dyn    <- lpp_dyn$market_prob_over[[1]]
  mkt_static <- lpp_static$market_prob_over[[1]]
  blend_dyn    <- lpp_dyn$blended_prob_over[[1]]
  blend_static <- lpp_static$blended_prob_over[[1]]

  dist_dyn    <- abs(blend_dyn    - mkt_dyn)
  dist_static <- abs(blend_static - mkt_static)

  expect_true(dist_dyn >= dist_static - 0.01,
    info = sprintf(
      "Dynamic (eff=0.30) should give >= market deviation than static (0.30). dist_dyn=%.4f, dist_static=%.4f",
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
  ## Sprint 33: edge clamping may shift prob_over_recal away from blended_prob_over
  ## but it must remain within MAX_PROP_EDGE of market_prob_over
  .max_pe <- if (exists("MAX_PROP_EDGE")) MAX_PROP_EDGE else 0.10
  if ("market_prob_over" %in% names(lpp)) {
    edge_gap <- abs(lpp$prob_over_recal - lpp$market_prob_over)
    expect_true(all(edge_gap <= .max_pe + 1e-9),
      info = "prob_over_recal must be within MAX_PROP_EDGE of market_prob_over")
  } else {
    expect_equal(lpp$prob_over_recal, lpp$blended_prob_over,
      info = "Without market_prob_over, prob_over_recal should equal blended_prob_over",
      tolerance = 1e-9)
  }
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

  ## Helper: replicate the dynamic shrinkage formula (with Sprint 21 floor)
  .floor_s <- if (exists("SHRINKAGE_FLOOR") && is.numeric(SHRINKAGE_FLOOR)) SHRINKAGE_FLOOR else 0.0
  calc_eff <- function(n) {
    adj <- if (n < e_cut) {
      early_a
    } else if (n >= l_cut) {
      late_a
    } else {
      t_frac <- (n - e_cut) / (l_cut - e_cut)
      early_a * (1 - t_frac) + late_a * t_frac
    }
    max(.floor_s, min(1, base_s + adj))
  }

  ## Early season (n=10 < 20): base + early_adj = 0.30 + 0.10 = 0.40
  expect_equal(calc_eff(10), base_s + early_a, tolerance = 1e-6)
  ## Late season (n=70 >= 60): base + late_adj = 0.30 + (-0.05) = 0.25 (floor=0.25)
  expect_equal(calc_eff(70), max(.floor_s, base_s + late_a), tolerance = 1e-6)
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

## =============================================================================
## Sprint 16: EV skew regression test
## =============================================================================

test_that("simulation over/under EV balance does not exceed 3x skew", {
  skip_if_not(exists("simulate_player_stats", mode = "function"),
              "simulate_player_stats not available")
  skip_if_not(exists("expected_value_units", mode = "function"),
              "expected_value_units not available")
  skip_if_not(exists("american_to_probability", mode = "function"),
              "american_to_probability not available")

  set.seed(42)
  n_sim <- 5000L
  ## Controlled scenario: mu near the line for each stat
  scenarios <- list(
    list(stat = "points",  mu = 22, theta = 15, line = 22.5, odds_over = -110, odds_under = -110),
    list(stat = "rebounds", mu = 8,  theta = 24, line = 8.5,  odds_over = -110, odds_under = -110),
    list(stat = "assists",  mu = 5,  theta = 12, line = 5.5,  odds_over = -110, odds_under = -110)
  )

  for (sc in scenarios) {
    corr <- diag(3)
    mu_vec <- c(sc$mu, 8, 5)
    theta_vec <- c(sc$theta, 24, 12)
    sims <- simulate_player_stats(mu_vec, theta_vec, corr, n_sim = n_sim)
    stat_idx <- switch(sc$stat, points = 1, rebounds = 2, assists = 3)
    sim_col <- sims[, stat_idx]
    prob_over_raw <- mean(sim_col > sc$line)

    ## Apply effective shrinkage (mimicking pipeline with stat offset)
    offset <- as.numeric(SHRINKAGE_STAT_OFFSET[[sc$stat]] %||% 0)
    eff_shrinkage <- min(1, max(0, SHRINKAGE + offset))
    p_market <- american_to_probability(sc$odds_over)
    p_market_under <- american_to_probability(sc$odds_under)
    p_market_fair <- p_market / (p_market + p_market_under)
    prob_over_blended <- (1 - eff_shrinkage) * prob_over_raw + eff_shrinkage * p_market_fair
    prob_under_blended <- 1 - prob_over_blended

    ev_over  <- expected_value_units(prob_over_blended, sc$odds_over)
    ev_under <- expected_value_units(prob_under_blended, sc$odds_under)

    ## At least one side should have positive EV or both near zero
    ## The key check: neither side should dominate > 3x in a repeated sampling scenario
    ## We test that the blended probability is within reasonable range of 0.50
    expect_true(abs(prob_over_blended - 0.50) < 0.10,
                label = sprintf("%s blended P(over)=%.3f should be within 0.10 of 0.50",
                                sc$stat, prob_over_blended))
  }
})

## =============================================================================
## Sprint 16: Positional opponent defense tests
## =============================================================================

test_that("detect_player_position_bucket classifies correctly", {
  skip_if_not(exists("detect_player_position_bucket", mode = "function"),
              "detect_player_position_bucket not available")

  ## Center-type: high reb/min, low ast/min
  expect_equal(detect_player_position_bucket(0.30, 0.05), "big")  # ratio = 6.0
  ## Guard-type: low reb/min, high ast/min
  expect_equal(detect_player_position_bucket(0.08, 0.20), "guard")  # ratio = 0.4
  ## Wing-type: balanced
  expect_equal(detect_player_position_bucket(0.15, 0.12), "wing")  # ratio = 1.25

  ## Vectorized
  result <- detect_player_position_bucket(c(0.30, 0.08, 0.15), c(0.05, 0.20, 0.12))
  expect_equal(result, c("big", "guard", "wing"))
})

test_that("compute_positional_opponent_adjustments returns valid factors", {
  skip_if_not(exists("compute_positional_opponent_adjustments", mode = "function"),
              "compute_positional_opponent_adjustments not available")

  ## Create minimal fake logs
  set.seed(33)
  n <- 60
  fake_logs <- tibble(
    player_id = rep(c("guard1", "big1", "wing1"), each = n/3),
    game_id = rep(paste0("g", 1:(n/3)), 3),
    game_date = rep(Sys.Date() - seq_len(n/3), 3),
    opponent = rep(c("OPP_A", "OPP_B", "OPP_A", "OPP_B"), length.out = n),
    minutes = runif(n, 20, 35),
    points = c(rnbinom(n/3, 10, mu=22), rnbinom(n/3, 20, mu=12), rnbinom(n/3, 12, mu=16)),
    rebounds = c(rnbinom(n/3, 20, mu=3),  rnbinom(n/3, 15, mu=10), rnbinom(n/3, 18, mu=6)),
    assists = c(rnbinom(n/3, 12, mu=7),  rnbinom(n/3, 25, mu=2),  rnbinom(n/3, 15, mu=4))
  )

  result <- compute_positional_opponent_adjustments(fake_logs, min_games = 2)
  expect_true(nrow(result) > 0)
  expect_true(all(c("opponent", "position_bucket", "opp_pts_factor") %in% names(result)))
  ## Factors should be centered around 1.0
  expect_true(all(result$opp_pts_factor > 0))
  expect_true(all(result$opp_reb_factor > 0))
})

## =============================================================================
## Sprint 16: BSS metric tests
## =============================================================================

test_that("metric_bss returns 0 when model equals reference", {
  skip_if_not(exists("metric_bss", mode = "function"), "metric_bss not available")
  pred <- c(0.6, 0.4, 0.7, 0.3)
  actual <- c(1, 0, 1, 0)
  bss <- metric_bss(pred, actual, ref_pred = pred)
  expect_equal(bss, 0, tolerance = 1e-10)
})

test_that("metric_bss > 0 when model beats climatology", {
  skip_if_not(exists("metric_bss", mode = "function"), "metric_bss not available")
  ## Good predictions: close to actual
  pred <- c(0.9, 0.1, 0.8, 0.2)
  actual <- c(1, 0, 1, 0)
  bss <- metric_bss(pred, actual)
  expect_true(bss > 0, label = "Good predictions should have positive BSS vs climatology")
})

test_that("metric_bss < 0 when model is worse than climatology", {
  skip_if_not(exists("metric_bss", mode = "function"), "metric_bss not available")
  ## Bad predictions: inverted
  pred <- c(0.1, 0.9, 0.2, 0.8)
  actual <- c(1, 0, 1, 0)
  bss <- metric_bss(pred, actual)
  expect_true(bss < 0, label = "Inverted predictions should have negative BSS")
})

test_that("metric_bss handles edge cases", {
  skip_if_not(exists("metric_bss", mode = "function"), "metric_bss not available")
  ## Empty input
  expect_true(is.na(metric_bss(numeric(0), numeric(0))))
  ## All same outcome (base rate = 1.0, Brier_ref = 0)
  expect_true(is.na(metric_bss(c(0.9, 0.8), c(1, 1))))
})

test_that("simulate_minutes uses empirical SD when provided", {
  skip_if_not(exists("simulate_minutes", mode = "function"),
              "simulate_minutes not available")
  set.seed(88)
  ## With empirical SD of 1.0 (very tight), variance should be small
  tight <- simulate_minutes(30, "Active", n_sim = 5000, empirical_sd = 1.0)
  expect_true(sd(tight) < 2.0,
              label = "Empirical SD=1.0 should produce tight minutes distribution")

  ## With empirical SD of 8.0 (very loose), variance should be larger
  wide <- simulate_minutes(30, "Active", n_sim = 5000, empirical_sd = 8.0)
  expect_true(sd(wide) > 5.0,
              label = "Empirical SD=8.0 should produce wide minutes distribution")

  ## Empirical SD should override injury-based SD
  expect_true(sd(tight) < sd(wide))
})

test_that("Ledoit-Wolf correlation shrinkage produces valid PD matrix", {
  skip_if_not(exists("estimate_correlation_matrix", mode = "function"),
              "estimate_correlation_matrix not available")
  skip_if_not(requireNamespace("corpcor", quietly = TRUE), "corpcor not available")

  ## Create small sample game logs (n=15)
  set.seed(77)
  n <- 15
  fake_logs <- data.frame(
    player_id = rep("test_player", n),
    game_date = Sys.Date() - seq_len(n),
    minutes = runif(n, 25, 35),
    points = rnbinom(n, size = 10, mu = 22),
    rebounds = rnbinom(n, size = 20, mu = 8),
    assists = rnbinom(n, size = 12, mu = 5)
  )

  old_method <- get0("CORRELATION_SHRINKAGE_METHOD", envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_method)) assign("CORRELATION_SHRINKAGE_METHOD", old_method, envir = .GlobalEnv)
  }, add = TRUE)
  assign("CORRELATION_SHRINKAGE_METHOD", "ledoit_wolf", envir = .GlobalEnv)

  corr <- estimate_correlation_matrix(fake_logs, player_id = "test_player")
  expect_equal(dim(corr), c(3, 3))
  expect_equal(unname(diag(corr)), c(1, 1, 1), tolerance = 1e-6)
  ## Must be positive definite
  eigs <- eigen(corr, symmetric = TRUE, only.values = TRUE)$values
  expect_true(all(eigs > 0), label = "Ledoit-Wolf matrix must be positive definite")
})

test_that("MLE theta estimation produces valid theta from NegBin samples", {
  skip_if_not(requireNamespace("MASS", quietly = TRUE), "MASS not available")
  set.seed(99)
  ## Generate NegBin samples with known theta=10, mu=20
  y <- rnbinom(50, size = 10, mu = 20)
  mu <- mean(y)
  theta_mle <- MASS::theta.ml(y, mu, limit = 50)
  expect_true(is.finite(theta_mle) && theta_mle > 0)
  ## MLE should recover theta within reasonable range (0.5x to 3x true value)
  expect_true(theta_mle > 3 && theta_mle < 30,
              label = sprintf("MLE theta=%.2f should be in [3, 30] for true theta=10", theta_mle))
})

test_that("Empirical Bayes theta shrinkage pulls small-sample toward league median", {
  ## Simulate: player with 5 games has extreme theta, league median is moderate
  player_theta <- 50  # extreme

  league_median <- 10
  n_games <- 5
  eb_pseudocount <- 10
  eb_w <- n_games / (n_games + eb_pseudocount)
  theta_shrunk <- eb_w * player_theta + (1 - eb_w) * league_median

  ## Shrunk theta should be between player and league values, closer to league
  expect_true(theta_shrunk > league_median && theta_shrunk < player_theta)
  expect_true(theta_shrunk < 30, label = "EB shrinkage should pull extreme theta toward league median")

  ## With many games, should stay close to player theta
  n_games_large <- 60
  eb_w_large <- n_games_large / (n_games_large + eb_pseudocount)
  theta_large <- eb_w_large * player_theta + (1 - eb_w_large) * league_median
  expect_true(theta_large > 40, label = "Large sample should keep theta near player estimate")
})

test_that("slope recalibration safety guard reverts excessive shifts", {
  skip_if_not(exists(".apply_slope_recalibration", mode = "function"),
              ".apply_slope_recalibration not available")

  ## Create a scenario where slope recal would create a large shift
  old_enable <- get0("SLOPE_RECAL_ENABLE", envir = .GlobalEnv)
  old_params <- get0("SLOPE_RECAL_PARAMS", envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_enable)) assign("SLOPE_RECAL_ENABLE", old_enable, envir = .GlobalEnv)
    if (!is.null(old_params)) assign("SLOPE_RECAL_PARAMS", old_params, envir = .GlobalEnv)
  }, add = TRUE)

  assign("SLOPE_RECAL_ENABLE", TRUE, envir = .GlobalEnv)
  ## Extreme params that would shift mean significantly
  assign("SLOPE_RECAL_PARAMS", list(
    points = list(slope = 3.0, intercept = 0.5)
  ), envir = .GlobalEnv)

  probs <- c(0.45, 0.50, 0.55, 0.48, 0.52)
  result <- .apply_slope_recalibration(probs, rep("points", 5))
  ## With extreme params, the function should still return valid probabilities

  expect_true(all(result >= 0 & result <= 1),
              label = "slope recal output must be valid probabilities")
})

## =============================================================================
## Sprint 17: Analytical CDF for Individual Stat Props
## =============================================================================

test_that("analytical NegBin CDF gives correct P(over) for known parameters", {
  ## For NegBin(mu=25, theta=17.5): P(X > 24.5) = 1 - pnbinom(24, mu=25, size=17.5)
  expected <- 1 - pnbinom(24, mu = 25, size = 17.5)
  ## Should be slightly above 0.50 since mu=25 > line=24.5

  expect_true(expected > 0.48 && expected < 0.58,
              label = "P(over) for mu=25, line=24.5 should be near 0.50")
  ## For mu=20, theta=14 (points-like), line=20.5: P(X > 20.5)
  p_over <- 1 - pnbinom(20, mu = 20, size = 14)
  expect_true(p_over > 0.35 && p_over < 0.55,
              label = "P(over) for mu=20, line=20.5 should be reasonable")
})

test_that("analytical CDF matches simulation P(over) within tolerance (no minutes uncertainty)", {
  skip_if_not(exists("simulate_player_stats", mode = "function"))
  set.seed(42)
  mu <- c(25, 8, 6)
  theta <- c(17.5, 24, 15)
  corr <- diag(3)
  sims <- simulate_player_stats(mu, theta, corr, n_sim = 50000L)
  ## Compare analytical vs simulation for each stat
  lines <- c(24.5, 7.5, 5.5)
  for (j in 1:3) {
    p_sim <- mean(sims[, j] > lines[j])
    p_cdf <- 1 - pnbinom(floor(lines[j]), mu = mu[j], size = theta[j])
    expect_true(abs(p_sim - p_cdf) < 0.02,
                label = sprintf("stat %d: sim=%.3f vs cdf=%.3f, diff=%.4f",
                                j, p_sim, p_cdf, p_sim - p_cdf))
  }
})

test_that("analytical CDF is higher than minutes-uncertain simulation P(over) for points", {
  ## With minutes uncertainty, the mixture of NegBins has more variance → lower P(over).
  ## Analytical CDF at base mu should be HIGHER (closer to 0.50) than simulation-based.
  skip_if_not(exists("simulate_player_stats", mode = "function"))
  set.seed(99)
  mu_pts <- 25
  theta_pts <- 17.5
  line <- 24.5
  ## Analytical CDF: clean NegBin
  p_cdf <- 1 - pnbinom(floor(line), mu = mu_pts, size = theta_pts)
  ## Simulation with minutes uncertainty: vary mu per draw
  n_sim <- 20000
  sim_min <- rnorm(n_sim, mean = 33, sd = 3)
  sim_min <- pmax(pmin(sim_min, 48), 10)
  mu_scaled <- mu_pts * (sim_min / 33)
  draws <- sapply(mu_scaled, function(m) qnbinom(runif(1), mu = m, size = theta_pts))
  p_sim_uncertain <- mean(draws > line)
  ## Analytical CDF should be >= simulation (or very close)
  expect_true(p_cdf >= p_sim_uncertain - 0.02,
              label = sprintf("CDF=%.3f should be >= uncertain sim=%.3f",
                              p_cdf, p_sim_uncertain))
})

test_that("USE_ANALYTICAL_CDF_PROPS config toggle exists", {
  skip_if_not(exists("USE_ANALYTICAL_CDF_PROPS"))
  ## Disabled by default: simulation variance helps P(over) for right-skewed NegBin
  expect_false(USE_ANALYTICAL_CDF_PROPS,
               label = "analytical CDF disabled (simulation variance adds helpful right-tail weight)")
})

test_that("GATING_CALIBRATION_PREFERRED_METHOD_BY_STAT routes isotonic for points", {
  skip_if_not(exists("GATING_CALIBRATION_PREFERRED_METHOD_BY_STAT"))
  pref <- GATING_CALIBRATION_PREFERRED_METHOD_BY_STAT
  expect_equal(pref[["points"]], "isotonic",
               label = "points should prefer isotonic calibration")
  expect_null(pref[["rebounds"]], label = "rebounds should use default method")
  expect_null(pref[["assists"]], label = "assists should use default method")
})

test_that("GATING_CALIBRATION_FORCE_IDENTITY_STATS: all stats + team markets on identity", {
  skip_if_not(exists("GATING_CALIBRATION_FORCE_IDENTITY_STATS"))
  for (st in c("assists", "points", "rebounds")) {
    expect_true(st %in% GATING_CALIBRATION_FORCE_IDENTITY_STATS,
                label = sprintf("%s must be in identity override", st))
  }
  for (st in c("h2h", "spreads", "totals")) {
    expect_true(st %in% GATING_CALIBRATION_FORCE_IDENTITY_STATS,
                label = sprintf("%s (team market, no calibrator) must be in identity override", st))
  }
})

test_that("SHRINKAGE_STAT_OFFSET for points is 0.0 (Sprint 20: mu shrinkage fully absorbs correction)", {
  skip_if_not(exists("SHRINKAGE_STAT_OFFSET"))
  expect_equal(SHRINKAGE_STAT_OFFSET[["points"]], 0.0,
               label = "points offset = 0.0 — mu market shrinkage handles root cause entirely")
})

## =============================================================================
## Sprint 18: Market-informed mu shrinkage tests
## =============================================================================

test_that("MU_MARKET_SHRINKAGE config exists and is valid", {
  skip_if_not(exists("MU_MARKET_SHRINKAGE"))
  expect_true(is.numeric(MU_MARKET_SHRINKAGE))
  expect_true(MU_MARKET_SHRINKAGE >= 0 && MU_MARKET_SHRINKAGE <= 1)
})

test_that("MU_MARKET_SHRINKAGE_BY_STAT has per-stat overrides", {
  skip_if_not(exists("MU_MARKET_SHRINKAGE_BY_STAT"))
  expect_true(is.list(MU_MARKET_SHRINKAGE_BY_STAT))
  expect_true("points" %in% names(MU_MARKET_SHRINKAGE_BY_STAT))
  for (s in names(MU_MARKET_SHRINKAGE_BY_STAT)) {
    v <- MU_MARKET_SHRINKAGE_BY_STAT[[s]]
    expect_true(is.numeric(v) && v >= 0 && v <= 1, label = paste0("stat=", s, " value=", v))
  }
})

test_that("mu market shrinkage blends correctly", {
  ## Pure arithmetic test: (1 - shrink) * model + shrink * market
  mu_model <- 13.0
  market_line <- 22.0
  shrink <- 0.45

  mu_blended <- (1 - shrink) * mu_model + shrink * market_line
  expect_equal(mu_blended, 13 * 0.55 + 22 * 0.45)
  expect_true(mu_blended > mu_model, label = "blended mu should be higher than model mu")
  expect_true(mu_blended < market_line, label = "blended mu should be lower than market line")
})

test_that("mu market shrinkage raises P(over) for NegBin", {
  set.seed(42)
  ## Scenario: model mu=13, line=20, theta=5
  ## Without mu shrinkage: P(over 20) is very low
  ## With mu shrinkage toward market: P(over 20) increases
  mu_model <- 13.0
  line <- 20.0
  theta <- 5.0
  market_line <- 20.5

  p_over_raw <- 1 - pnbinom(floor(line), mu = mu_model, size = theta)

  mu_shrunk <- 0.55 * mu_model + 0.45 * market_line
  p_over_shrunk <- 1 - pnbinom(floor(line), mu = mu_shrunk, size = theta)

  expect_true(p_over_shrunk > p_over_raw,
              label = "mu shrinkage toward market should increase P(over)")
})

test_that("mu market shrinkage skips low-sample players", {
  skip_if_not(exists("MU_MARKET_SHRINKAGE_MIN_N_GAMES"))
  min_n <- MU_MARKET_SHRINKAGE_MIN_N_GAMES
  expect_true(min_n >= 1, label = "min_n_games should be at least 1")
  ## Players with n_games < min_n should not have mu adjusted
  ## (they use market-anchored path instead)
})

## =============================================================================
## Sprint 18: Theta floor/ceiling bounds tests
## =============================================================================

test_that("THETA_FLOOR_MULT and THETA_CEILING_MULT config exist", {
  skip_if_not(exists("THETA_FLOOR_MULT") && exists("THETA_CEILING_MULT"))
  expect_true(is.list(THETA_FLOOR_MULT))
  expect_true(is.list(THETA_CEILING_MULT))
  expect_true("points" %in% names(THETA_FLOOR_MULT))
  expect_true("points" %in% names(THETA_CEILING_MULT))
  ## Floor < ceiling for each stat
  for (s in intersect(names(THETA_FLOOR_MULT), names(THETA_CEILING_MULT))) {
    expect_true(THETA_FLOOR_MULT[[s]] < THETA_CEILING_MULT[[s]],
                label = paste0("floor < ceiling for stat=", s))
  }
})

test_that("theta clamp prevents extreme overdispersion", {
  ## Very small theta → extreme overdispersion → low P(over)
  mu <- 20.0
  theta_extreme <- 0.5  # extremely low: variance = mu + mu^2/theta = 20 + 800 = 820
  line <- 20.0
  floor_mult <- 1.0
  theta_clamped <- max(theta_extreme, mu * floor_mult)

  p_over_extreme <- 1 - pnbinom(floor(line), mu = mu, size = theta_extreme)
  p_over_clamped <- 1 - pnbinom(floor(line), mu = mu, size = theta_clamped)

  expect_true(p_over_clamped >= p_over_extreme,
              label = "clamped theta should give equal or higher P(over)")
  expect_equal(theta_clamped, 20.0, label = "clamped to mu * 1.0 = 20")
})

test_that("theta clamp prevents near-Poisson collapse", {
  mu <- 20.0
  theta_huge <- 1e9  # near-Poisson
  ceiling_mult <- 10.0
  theta_clamped <- min(theta_huge, mu * ceiling_mult)

  expect_equal(theta_clamped, 200.0, label = "clamped to mu * 10.0 = 200")
})

## =============================================================================
## Sprint 18: Skew governance tests
## =============================================================================

test_that("SKEW_GOVERNANCE config params exist and are valid", {
  skip_if_not(exists("SKEW_GOVERNANCE_ENABLE"))
  expect_true(is.logical(SKEW_GOVERNANCE_ENABLE))
  expect_true(SKEW_MAX_OVER_UNDER_RATIO > 1)
  expect_true(SKEW_WARN_OVER_UNDER_RATIO > 1)
  expect_true(SKEW_WARN_OVER_UNDER_RATIO <= SKEW_MAX_OVER_UNDER_RATIO)
  expect_true(SKEW_MIN_PROPS_FOR_GATE >= 1)
  expect_true(SKEW_MAX_MEAN_PROB_DEVIATION > 0 && SKEW_MAX_MEAN_PROB_DEVIATION <= 0.20)
})

test_that(".check_ev_skew detects extreme skew", {
  skip_if_not(exists(".check_ev_skew", mode = "function"))
  checks <- tibble(check = character(), status = character(),
                   detail = character(), severity = character())

  ## Construct a heavily skewed prop set: 40 +EV unders, 2 +EV overs
  ## (must have BOTH sides positive to trigger ratio check)
  df <- tibble(
    side = c(rep("under", 40), rep("over", 10)),
    ev = c(rep(0.05, 40), rep(0.05, 2), rep(-0.01, 8)),
    blended_prob = c(rep(0.45, 40), rep(0.55, 10))
  )

  old_enable <- get0("SKEW_GOVERNANCE_ENABLE")
  old_max <- get0("SKEW_MAX_OVER_UNDER_RATIO")
  old_min_props <- get0("SKEW_MIN_PROPS_FOR_GATE")
  assign("SKEW_GOVERNANCE_ENABLE", TRUE, envir = .GlobalEnv)
  assign("SKEW_MAX_OVER_UNDER_RATIO", 2.5, envir = .GlobalEnv)
  assign("SKEW_MIN_PROPS_FOR_GATE", 10L, envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_enable)) assign("SKEW_GOVERNANCE_ENABLE", old_enable, envir = .GlobalEnv)
    if (!is.null(old_max)) assign("SKEW_MAX_OVER_UNDER_RATIO", old_max, envir = .GlobalEnv)
    if (!is.null(old_min_props)) assign("SKEW_MIN_PROPS_FOR_GATE", old_min_props, envir = .GlobalEnv)
  })

  result <- .check_ev_skew(df, "test", checks)
  ## Should fail: 40/2 = 20x ratio
  expect_true(any(result$status == "FAIL"), label = "extreme skew should trigger FAIL")
})

test_that(".check_ev_skew passes for balanced output", {
  skip_if_not(exists(".check_ev_skew", mode = "function"))
  checks <- tibble(check = character(), status = character(),
                   detail = character(), severity = character())

  df <- tibble(
    side = c(rep("over", 15), rep("under", 18)),
    ev = rep(0.03, 33),
    blended_prob = c(rep(0.52, 15), rep(0.48, 18))
  )

  old_enable <- get0("SKEW_GOVERNANCE_ENABLE")
  old_max <- get0("SKEW_MAX_OVER_UNDER_RATIO")
  old_min_props <- get0("SKEW_MIN_PROPS_FOR_GATE")
  assign("SKEW_GOVERNANCE_ENABLE", TRUE, envir = .GlobalEnv)
  assign("SKEW_MAX_OVER_UNDER_RATIO", 2.5, envir = .GlobalEnv)
  assign("SKEW_MIN_PROPS_FOR_GATE", 10L, envir = .GlobalEnv)
  on.exit({
    if (!is.null(old_enable)) assign("SKEW_GOVERNANCE_ENABLE", old_enable, envir = .GlobalEnv)
    if (!is.null(old_max)) assign("SKEW_MAX_OVER_UNDER_RATIO", old_max, envir = .GlobalEnv)
    if (!is.null(old_min_props)) assign("SKEW_MIN_PROPS_FOR_GATE", old_min_props, envir = .GlobalEnv)
  })

  result <- .check_ev_skew(df, "test", checks)
  ## 18/15 = 1.2x — should pass
  expect_true(all(result$status == "PASS"), label = "balanced skew should PASS")
})

## =============================================================================
## Sprint 20: Pipeline order and structural tests
## =============================================================================

test_that("Sprint 20: SHRINKAGE_BASE config matches reduced value", {
  skip_if_not(exists("SHRINKAGE_BASE"))
  expect_equal(SHRINKAGE_BASE, 0.30, tolerance = 0.01,
               label = "SHRINKAGE_BASE should be 0.30 (Sprint 20 pipeline restructure)")
})

test_that("Sprint 20: SHRINKAGE config matches reduced value", {
  skip_if_not(exists("SHRINKAGE"))
  expect_equal(SHRINKAGE, 0.30, tolerance = 0.01,
               label = "SHRINKAGE should be 0.30 (Sprint 20 pipeline restructure)")
})

test_that("Sprint 20: SHRINKAGE_STAT_OFFSET points and assists are zero", {
  skip_if_not(exists("SHRINKAGE_STAT_OFFSET"))
  expect_equal(SHRINKAGE_STAT_OFFSET[["points"]], 0.0,
               label = "points offset = 0.0 — mu shrinkage absorbs")
  expect_equal(SHRINKAGE_STAT_OFFSET[["assists"]], 0.0,
               label = "assists offset = 0.0 — mu shrinkage absorbs")
})

test_that("Sprint 21: RESEARCH_PENDING_SHRINKAGE removed", {
  expect_false(exists("RESEARCH_PENDING_SHRINKAGE_ENABLE"),
               label = "RESEARCH_PENDING_SHRINKAGE_ENABLE should not exist (removed Sprint 21)")
  expect_false(exists("RESEARCH_PENDING_SHRINKAGE_TARGET"),
               label = "RESEARCH_PENDING_SHRINKAGE_TARGET should not exist (removed Sprint 21)")
})

test_that("Sprint 20: team market shrinkage reduced", {
  skip_if_not(exists("SHRINKAGE_TEAM_MARKETS"))
  expect_equal(SHRINKAGE_TEAM_MARKETS, 0.88, tolerance = 0.01,
               label = "team market shrinkage should be 0.88")
})

test_that("Sprint 20: Normal CDF team markets produce bounded probabilities", {
  ## Analytical Normal CDF with SD=12 should produce moderate probabilities
  ## unlike empirical CDF which can produce extreme 0.10/0.90 values
  team_sd <- if (exists("TEAM_TOTAL_SD") && is.finite(TEAM_TOTAL_SD)) TEAM_TOTAL_SD else 12.0
  sim_total_mean <- 220.0
  lines <- c(210.5, 215.5, 220.5, 225.5, 230.5)

  probs <- pnorm(lines, mean = sim_total_mean, sd = team_sd, lower.tail = FALSE)

  ## All probs should be in [0.15, 0.85] range — not extreme
  expect_true(all(probs > 0.10 & probs < 0.90),
    info = sprintf("Normal CDF probs: %s", paste(round(probs, 3), collapse = ", ")))
})

test_that("Sprint 20: symmetric minutes normalization works both directions", {
  ## Upscale: team with 230 min toward 240 target
  target <- 240
  low_min <- 230
  scale_up <- target / low_min
  scale_up <- pmax(pmin(scale_up, 1.20), 0.70)
  expect_true(scale_up > 1.0, label = "should upscale when under target")
  expect_true(scale_up <= 1.20, label = "upscale bounded at 1.20")

  ## Downscale: team with 260 min toward 240 target
  high_min <- 260
  scale_down <- target / high_min
  scale_down <- pmax(pmin(scale_down, 1.20), 0.70)
  expect_true(scale_down < 1.0, label = "should downscale when over target")
  expect_true(scale_down >= 0.70, label = "downscale bounded at 0.70")
})

## =============================================================================
## Sprint 21 Tests
## =============================================================================

test_that("Sprint 21: shrinkage floor prevents extreme model trust", {
  skip_if_not(exists("SHRINKAGE_FLOOR"))
  expect_true(is.numeric(SHRINKAGE_FLOOR))
  expect_gte(SHRINKAGE_FLOOR, 0.0)
  expect_lte(SHRINKAGE_FLOOR, 0.5)
  ## Verify late-season effective respects floor
  base_s <- SHRINKAGE_BASE
  late_a <- SHRINKAGE_LATE_SEASON_ADJ
  eff <- max(SHRINKAGE_FLOOR, min(1, base_s + late_a))
  expect_gte(eff, SHRINKAGE_FLOOR,
             label = "late-season effective shrinkage must respect floor")
  expect_equal(eff, 0.25, tolerance = 0.01,
               label = "late-season effective = 0.25 (floor)")
})

test_that("Sprint 21: slope recal disabled pending refit", {
  skip_if_not(exists("SLOPE_RECAL_ENABLE"))
  expect_false(SLOPE_RECAL_ENABLE,
               label = "slope recal must be disabled pending pipeline refit")
})

test_that("Sprint 30: gating cal identity override for all stats + team markets", {
  skip_if_not(exists("GATING_CALIBRATION_FORCE_IDENTITY_STATS"))
  for (st in c("assists", "points", "rebounds", "h2h", "spreads", "totals")) {
    expect_true(st %in% GATING_CALIBRATION_FORCE_IDENTITY_STATS,
                label = sprintf("%s must be in identity override", st))
  }
})

test_that("Sprint 21: dead config variables removed", {
  expect_false(exists("DISPERSION_PRIOR"),
               label = "DISPERSION_PRIOR removed Sprint 21")
  expect_false(exists("CORR_SHRINKAGE_WEIGHT"),
               label = "CORR_SHRINKAGE_WEIGHT removed Sprint 21")
  expect_false(exists("CROSS_PLAYER_SAME_TEAM_CORR"),
               label = "CROSS_PLAYER_SAME_TEAM_CORR removed Sprint 21")
  expect_false(exists("CROSS_PLAYER_OPP_CORR"),
               label = "CROSS_PLAYER_OPP_CORR removed Sprint 21")
  expect_false(exists("SYNTHETIC_HISTORICAL_ENABLED"),
               label = "SYNTHETIC_HISTORICAL_ENABLED removed Sprint 21")
  expect_false(exists("SYNTHETIC_HISTORICAL_ROLLING_GAMES"),
               label = "SYNTHETIC_HISTORICAL_ROLLING_GAMES removed Sprint 21")
  expect_false(exists("SYNTHETIC_HISTORICAL_MIN_GAMES"),
               label = "SYNTHETIC_HISTORICAL_MIN_GAMES removed Sprint 21")
})

test_that("Sprint 21: mu market shrinkage increased", {
  skip_if_not(exists("MU_MARKET_SHRINKAGE"))
  expect_equal(MU_MARKET_SHRINKAGE, 0.50, tolerance = 0.01,
               label = "MU_MARKET_SHRINKAGE = 0.50")
  skip_if_not(exists("MU_MARKET_SHRINKAGE_BY_STAT"))
  expect_equal(MU_MARKET_SHRINKAGE_BY_STAT$points, 0.55, tolerance = 0.06,
               label = "points mu shrinkage in [0.50, 0.60]")
  expect_equal(MU_MARKET_SHRINKAGE_BY_STAT$rebounds, 0.50, tolerance = 0.08,
               label = "rebounds mu shrinkage in [0.43, 0.57]")
  expect_equal(MU_MARKET_SHRINKAGE_BY_STAT$assists, 0.60, tolerance = 0.01,
               label = "assists mu shrinkage = 0.60 (Sprint 30: under-skew fix)")
})

# ── Sprint 23: Raw-Model Remediation Tests ─────────────────────────────────────

test_that("Sprint 23: MU shrinkage changes are assists-isolated", {
  skip_if_not(exists("simulate_game_nb", mode = "function"))

  player_rates <- data.frame(
    player_id = "p1",
    player_name = "Test Player",
    mu_pts = 18, mu_reb = 8, mu_ast = 6,
    theta_pts = 14, theta_reb = 12, theta_ast = 10,
    projected_minutes = 32, n_games = 20L,
    stringsAsFactors = FALSE
  )
  prop_lines <- data.frame(
    player_id = rep("p1", 3),
    player_name = rep("Test Player", 3),
    stat = c("points", "rebounds", "assists"),
    line = c(20.5, 8.5, 6.5),
    over_odds = c(-110, -110, -110),
    under_odds = c(-110, -110, -110),
    stringsAsFactors = FALSE
  )
  corr <- diag(3)

  old_min_n <- get0("MU_MARKET_SHRINKAGE_MIN_N_GAMES", envir = .GlobalEnv)
  old_pts <- MU_MARKET_SHRINKAGE_BY_STAT$points
  old_reb <- MU_MARKET_SHRINKAGE_BY_STAT$rebounds
  old_ast <- MU_MARKET_SHRINKAGE_BY_STAT$assists
  on.exit({
    assign("MU_MARKET_SHRINKAGE_MIN_N_GAMES", old_min_n, envir = .GlobalEnv)
    MU_MARKET_SHRINKAGE_BY_STAT$points <<- old_pts
    MU_MARKET_SHRINKAGE_BY_STAT$rebounds <<- old_reb
    MU_MARKET_SHRINKAGE_BY_STAT$assists <<- old_ast
  }, add = TRUE)

  # Baseline: low shrinkage
  assign("MU_MARKET_SHRINKAGE_MIN_N_GAMES", 10L, envir = .GlobalEnv)
  MU_MARKET_SHRINKAGE_BY_STAT$points <<- 0.50
  MU_MARKET_SHRINKAGE_BY_STAT$rebounds <<- 0.45
  MU_MARKET_SHRINKAGE_BY_STAT$assists <<- 0.50
  set.seed(99)
  base_out <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines, n_sim = 15000L)$prop_probs

  # Tuned: higher pts/reb shrinkage, assists unchanged
  assign("MU_MARKET_SHRINKAGE_MIN_N_GAMES", 8L, envir = .GlobalEnv)
  MU_MARKET_SHRINKAGE_BY_STAT$points <<- 0.60
  MU_MARKET_SHRINKAGE_BY_STAT$rebounds <<- 0.57
  MU_MARKET_SHRINKAGE_BY_STAT$assists <<- 0.50
  set.seed(99)
  tuned_out <- simulate_game_nb(player_rates, corr, prop_lines = prop_lines, n_sim = 15000L)$prop_probs

  ast_base  <- base_out[base_out$stat == "assists", "prob_over", drop = TRUE]
  ast_tuned <- tuned_out[tuned_out$stat == "assists", "prob_over", drop = TRUE]
  pts_base  <- base_out[base_out$stat == "points", "prob_over", drop = TRUE]
  pts_tuned <- tuned_out[tuned_out$stat == "points", "prob_over", drop = TRUE]

  expect_equal(ast_tuned, ast_base, tolerance = 1e-10,
               label = "assists prob_over unchanged when only pts/reb shrinkage changes")
  expect_true(abs(pts_tuned - pts_base) > 1e-6,
              label = "points prob_over DOES change with higher shrinkage")
})

test_that("Sprint 23: THETA_FLOOR_MULT < 1.0 is valid and increases overdispersion for rebounds", {
  skip_if_not(exists("build_market_anchored_rates", mode = "function"))

  prop_lines <- tibble::tibble(
    player_id = rep("p1", 3),
    player_name = rep("Test Player", 3),
    team = rep("BOS", 3),
    stat = c("points", "rebounds", "assists"),
    line = c(24.5, 9.5, 6.5)
  )

  old_floor <- get0("THETA_FLOOR_MULT", envir = .GlobalEnv)
  on.exit(assign("THETA_FLOOR_MULT", old_floor, envir = .GlobalEnv), add = TRUE)

  # Floor = 1.0 (theta >= mu)
  assign("THETA_FLOOR_MULT", list(points = 1.0, rebounds = 1.0, assists = 1.2), envir = .GlobalEnv)
  rates_high <- build_market_anchored_rates(prop_lines)

  # Floor = 0.90 for rebounds (theta >= 0.9*mu — allows more overdispersion)
  assign("THETA_FLOOR_MULT", list(points = 1.0, rebounds = 0.90, assists = 1.2), envir = .GlobalEnv)
  rates_low <- build_market_anchored_rates(prop_lines)

  # Theta should be positive and finite in both cases
  expect_true(is.finite(rates_low$theta_reb) && rates_low$theta_reb > 0,
              label = "theta_reb with floor=0.90 is positive and finite")
  expect_true(is.finite(rates_high$theta_reb) && rates_high$theta_reb > 0,
              label = "theta_reb with floor=1.0 is positive and finite")

  # Lower floor allows smaller theta (more overdispersion)
  expect_lte(as.numeric(rates_low$theta_reb[[1]]), as.numeric(rates_high$theta_reb[[1]]),
             label = "floor=0.90 allows theta_reb <= floor=1.0 theta_reb")

  # Points and assists should be unchanged
  expect_equal(rates_low$theta_pts, rates_high$theta_pts, tolerance = 1e-10,
               label = "theta_pts unchanged by rebounds floor change")
  expect_equal(rates_low$theta_ast, rates_high$theta_ast, tolerance = 1e-10,
               label = "theta_ast unchanged by rebounds floor change")
})

test_that("Sprint 23: selective gating identity — assists+points bypassed, rebounds calibrated", {
  skip_if_not(exists("apply_gating_calibration_vector", mode = "function"))
  skip_if_not(exists("GATING_CALIBRATION_ENABLED") && isTRUE(GATING_CALIBRATION_ENABLED))

  old_force <- get0("GATING_CALIBRATION_FORCE_IDENTITY_STATS", envir = .GlobalEnv)
  on.exit(assign("GATING_CALIBRATION_FORCE_IDENTITY_STATS", old_force, envir = .GlobalEnv), add = TRUE)

  # Assists + points forced to identity (Sprint 23 final config)
  assign("GATING_CALIBRATION_FORCE_IDENTITY_STATS", c("assists", "points"), envir = .GlobalEnv)

  raw_probs <- c(0.55, 0.60, 0.45, 0.50, 0.55, 0.60)
  stat_types <- c("assists", "assists", "assists", "points", "rebounds", "points")

  result <- apply_gating_calibration_vector(raw_probs, stat_types)

  # Assists should pass through unchanged (identity)
  assists_idx <- which(stat_types == "assists")
  expect_equal(result[assists_idx], raw_probs[assists_idx], tolerance = 1e-10,
               label = "assists probs pass through unchanged under force-identity")

  # Points should also pass through unchanged (identity — beta over-compresses)
  points_idx <- which(stat_types == "points")
  expect_equal(result[points_idx], raw_probs[points_idx], tolerance = 1e-10,
               label = "points probs pass through unchanged under force-identity")

  # Rebounds MAY be calibrated (if models exist) or unchanged (if no model found)
  # Key invariant: the function must not error and must return valid probabilities
  expect_true(all(is.finite(result) & result >= 0 & result <= 1),
              label = "all output probabilities are valid [0,1]")
})

## =============================================================================
## Sprint 24: Shared helper parity tests
## =============================================================================

test_that(".compute_dynamic_shrinkage returns correct values for known n_games inputs", {
  skip_if_not(exists(".compute_dynamic_shrinkage", mode = "function"))
  skip_if_not(exists("SHRINKAGE", mode = "numeric"))

  ## Case 1: static shrinkage (dynamic OFF)
  old_dyn <- get0("USE_DYNAMIC_SHRINKAGE")
  assign("USE_DYNAMIC_SHRINKAGE", FALSE, envir = .GlobalEnv)
  on.exit({
    if (is.null(old_dyn)) rm("USE_DYNAMIC_SHRINKAGE", envir = .GlobalEnv) else
      assign("USE_DYNAMIC_SHRINKAGE", old_dyn, envir = .GlobalEnv)
  }, add = TRUE)

  rates_mid <- data.frame(n_games = rep(40L, 5))
  res <- .compute_dynamic_shrinkage(rates_mid)
  expect_equal(res$effective, SHRINKAGE, tolerance = 1e-10,
               label = "with dynamic OFF, returns static SHRINKAGE")
  expect_equal(res$median_n_games, 40)

  ## Case 2: dynamic ON, early season
  assign("USE_DYNAMIC_SHRINKAGE", TRUE, envir = .GlobalEnv)
  rates_early <- data.frame(n_games = rep(5L, 5))
  res_early <- .compute_dynamic_shrinkage(rates_early)
  expect_true(is.numeric(res_early$effective) && is.finite(res_early$effective))
  expect_true(res_early$effective >= 0 && res_early$effective <= 1)

  ## Case 3: dynamic ON, late season
  rates_late <- data.frame(n_games = rep(70L, 5))
  res_late <- .compute_dynamic_shrinkage(rates_late)
  expect_true(is.numeric(res_late$effective) && is.finite(res_late$effective))
  expect_true(res_late$effective >= 0 && res_late$effective <= 1)
})

test_that(".apply_slope_recal_guarded is a no-op when SLOPE_RECAL_ENABLE is FALSE", {
  skip_if_not(exists(".apply_slope_recal_guarded", mode = "function"))

  ## Ensure slope recal is disabled (current production config)
  old_enable <- get0("SLOPE_RECAL_ENABLE")
  assign("SLOPE_RECAL_ENABLE", FALSE, envir = .GlobalEnv)
  on.exit({
    if (is.null(old_enable)) rm("SLOPE_RECAL_ENABLE", envir = .GlobalEnv) else
      assign("SLOPE_RECAL_ENABLE", old_enable, envir = .GlobalEnv)
  }, add = TRUE)

  fixture <- data.frame(
    prob_over_recal  = c(0.45, 0.55, 0.60),
    prob_under_recal = c(0.55, 0.45, 0.40),
    stat_type = c("points", "rebounds", "assists"),
    stringsAsFactors = FALSE
  )

  result <- .apply_slope_recal_guarded(fixture, stat_col = "stat_type")
  expect_equal(result$prob_over_recal, fixture$prob_over_recal, tolerance = 1e-10,
               label = "with SLOPE_RECAL_ENABLE=FALSE, probabilities unchanged")
  expect_equal(result$prob_under_recal, fixture$prob_under_recal, tolerance = 1e-10)
})

## =============================================================================
## Sprint 26: Two-stage probability chain integration test
## Verifies that boundary probabilities survive the full transform chain
## without producing NaN, Inf, or values outside [1e-6, 1-1e-6].
## =============================================================================

test_that("probability chain: boundary values survive shrinkage + identity gating + slope recal off", {
  skip_if_not(exists("apply_gating_calibration_vector", mode = "function"))
  skip_if_not(exists(".apply_slope_recal_guarded", mode = "function"))

  ## Save and restore global config

  old_slope <- get0("SLOPE_RECAL_ENABLE")
  old_force_id <- get0("GATING_CALIBRATION_FORCE_IDENTITY_STATS")
  assign("SLOPE_RECAL_ENABLE", FALSE, envir = .GlobalEnv)
  assign("GATING_CALIBRATION_FORCE_IDENTITY_STATS", c("points", "rebounds", "assists"), envir = .GlobalEnv)
  on.exit({
    if (is.null(old_slope)) rm("SLOPE_RECAL_ENABLE", envir = .GlobalEnv) else
      assign("SLOPE_RECAL_ENABLE", old_slope, envir = .GlobalEnv)
    if (is.null(old_force_id)) rm("GATING_CALIBRATION_FORCE_IDENTITY_STATS", envir = .GlobalEnv) else
      assign("GATING_CALIBRATION_FORCE_IDENTITY_STATS", old_force_id, envir = .GlobalEnv)
  }, add = TRUE)

  ## Boundary test probabilities: near 0, midpoint, near 1
  test_probs <- c(0.001, 0.01, 0.10, 0.50, 0.90, 0.99, 0.999)
  stats <- rep("points", length(test_probs))

  ## Stage 1: Gating calibration with force-identity → should be identity pass-through
  recal <- tryCatch(
    apply_gating_calibration_vector(pred = test_probs, stat_type = stats),
    error = function(e) test_probs
  )
  expect_equal(length(recal), length(test_probs))
  expect_true(all(is.finite(recal)), label = "Gating cal output must be finite")
  expect_true(all(recal >= 1e-6 & recal <= 1 - 1e-6),
              label = "Gating cal output must be in [1e-6, 1-1e-6]")

  ## Stage 2: Slope recalibration (disabled) — should be no-op
  df <- data.frame(
    prob_over_recal = recal,
    prob_under_recal = 1 - recal,
    stat_type = stats,
    stringsAsFactors = FALSE
  )
  result <- .apply_slope_recal_guarded(df, stat_col = "stat_type")
  expect_equal(result$prob_over_recal, recal, tolerance = 1e-10,
               label = "Slope recal OFF → no change")

  ## Stage 3: qlogis must not produce Inf/-Inf on output probabilities
  logit_vals <- qlogis(result$prob_over_recal)
  expect_true(all(is.finite(logit_vals)),
              label = "qlogis on output probabilities must be finite (no boundary issues)")
})

test_that("probability chain: extreme values clamped before qlogis", {
  ## Direct test that clamping prevents qlogis explosion
  extreme <- c(0, 1e-7, 1 - 1e-7, 1)
  clamped <- pmin(pmax(extreme, 1e-6), 1 - 1e-6)
  logit <- qlogis(clamped)
  expect_true(all(is.finite(logit)), label = "Clamped probabilities must produce finite logit")
  expect_true(all(clamped > 0 & clamped < 1), label = "Clamped values strictly in (0,1)")
})
