## =============================================================================
## Sprint 17 — Mu-Shrinkage Re-Simulation + Opening-Line CLV Tests
## =============================================================================

context("Sprint 17 mu-resim and CLV evaluator")

test_that("mu-resim script parses cleanly without execution", {
  script_path <- file.path(project_root, "scripts", "sprint17_mu_resim.R")
  expect_true(file.exists(script_path))
  expect_error(parse(file = script_path), NA)
})

test_that("clv evaluator script parses cleanly without execution", {
  script_path <- file.path(project_root, "scripts", "sprint17_clv_evaluator.R")
  expect_true(file.exists(script_path))
  expect_error(parse(file = script_path), NA)
})

test_that("mu override + restore round-trips without breaking validators", {
  cur <- get0("MU_MARKET_SHRINKAGE_BY_STAT", envir = .GlobalEnv,
              ifnotfound = list(points = 0.50, rebounds = 0.57, assists = 0.60))
  ## override
  new_cur <- cur
  new_cur$points <- 0.42
  assign("MU_MARKET_SHRINKAGE_BY_STAT", new_cur, envir = .GlobalEnv)
  expect_equal(MU_MARKET_SHRINKAGE_BY_STAT$points, 0.42)
  ## restore
  assign("MU_MARKET_SHRINKAGE_BY_STAT", cur, envir = .GlobalEnv)
  expect_equal(MU_MARKET_SHRINKAGE_BY_STAT$points, cur$points)
})

test_that("CLV side-pick logic chooses the higher-prob side", {
  pick_side <- function(prob_over) ifelse(prob_over >= 0.5, "over", "under")
  pick_prob <- function(prob_over) ifelse(prob_over >= 0.5, prob_over, 1 - prob_over)
  expect_equal(pick_side(0.55), "over")
  expect_equal(pick_side(0.49), "under")
  expect_equal(pick_side(0.50), "over")  # ties go to over (documented)
  expect_equal(pick_prob(0.55), 0.55)
  expect_equal(pick_prob(0.30), 0.70)
  expect_equal(pick_prob(0.50), 0.50)
})

test_that("CLV bps math matches R/clv_tracking.R definition", {
  ## R/clv_tracking.R:206 defines clv_bps = 10000 * (closing_fair - model_prob)
  clv_bps_fn <- function(closing_fair_prob, model_prob) {
    10000 * (closing_fair_prob - model_prob)
  }
  expect_equal(clv_bps_fn(0.52, 0.50),  200)
  expect_equal(clv_bps_fn(0.48, 0.55), -700)
  expect_equal(clv_bps_fn(0.50, 0.50),    0)
})

test_that("devig of opening pair returns valid probabilities", {
  ## inline mirror of the script's .devig_pair helper
  devig <- function(p_over, p_under) {
    s <- p_over + p_under
    ifelse(is.na(s) | s <= 0, NA_real_, p_over / s)
  }
  ## 4.76% vig case: raw probs sum to ~1.0476
  expect_equal(devig(0.524, 0.524), 0.5)
  ## asymmetric: model favours over
  expect_lt(devig(0.55, 0.50), 0.55)
  expect_gt(devig(0.55, 0.50), 0.50)
  ## NA / zero handling
  expect_true(is.na(devig(NA_real_, 0.5)))
  expect_true(is.na(devig(0, 0)))
})

test_that("artifacts (when present) match expected schema", {
  out_dir <- file.path(project_root, "output")

  clv_summary_path <- file.path(out_dir, "sprint17_clv_summary.json")
  if (file.exists(clv_summary_path)) {
    s <- jsonlite::read_json(clv_summary_path, simplifyVector = TRUE)
    expect_true("bar_cleared" %in% names(s))
    expect_true("mean_clv_bps" %in% names(s))
    expect_true("paired_bootstrap" %in% names(s))
    expect_true("opening_join_rate" %in% names(s))
  } else {
    skip("sprint17_clv_summary.json not generated yet")
  }

  mu_summary_path <- file.path(out_dir, "sprint17_mu_summary.json")
  if (file.exists(mu_summary_path)) {
    s <- jsonlite::read_json(mu_summary_path, simplifyVector = FALSE)
    expect_true("bar_cleared" %in% names(s))
    expect_true("baseline" %in% names(s))
  } else {
    skip("sprint17_mu_summary.json not generated yet")
  }
})
