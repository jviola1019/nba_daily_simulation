context("Market-relative governance")

library(testthat)

test_that("market governance blocks market-inferior models and raw active probability defects", {
  skip_if_not(exists("write_market_governance_artifacts", mode = "function"))
  skip_if_not(exists("market_governance_gate", mode = "function"))

  td <- tempfile("market_gov_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  bt <- tibble::tibble(
    game_date = as.Date("2026-04-20") + rep(0:9, each = 20),
    game_id = paste0("g", seq_len(200)),
    player_id = paste0("p", seq_len(200)),
    stat = rep("points", 200),
    line = 20.5,
    over_odds = -110,
    under_odds = -110,
    market_prob_over = 0.5,
    blended_prob_over = rep(0.60, 200),
    actual_over = rep(c(1, 0), 100)
  )
  props <- tibble::tibble(
    game_id = "g1",
    player_id = "p1",
    player_name = "Active Player",
    stat_type = "points",
    line = 20.5,
    market_prob_over = 0.5,
    market_prob_under = 0.5,
    prob_over = 1.0,
    over_odds = -110,
    under_odds = -110,
    player_status = "active",
    projected_minutes = 32
  )
  clv_path <- file.path(td, "clv_log.csv")
  utils::write.csv(
    tibble::tibble(recommendation_tier = rep("top", 80), clv_bps = rep(150, 80), roi = rep(0.04, 80)),
    clv_path,
    row.names = FALSE
  )

  art <- write_market_governance_artifacts(bt, props, output_dir = td, clv_log_file = clv_path, seed = 1L)
  gate <- market_governance_gate(art)

  expect_false(isTRUE(gate$ok))
  expect_true("MARKET_BRIER_FAIL" %in% gate$codes)
  expect_true("RAW_PROB_DEFECT" %in% gate$codes)
  expect_gt(gate$raw_probability_defect_count, 0)
  expect_true(file.exists(file.path(td, "market_edge_validation_latest.csv")))
  expect_true(file.exists(file.path(td, "segment_brier_audit_latest.csv")))
  expect_true(file.exists(file.path(td, "raw_probability_defects_latest.csv")))
})

test_that("market-anchored blend defaults to market and caps deviations", {
  skip_if_not(exists("apply_market_governance_blend_to_results", mode = "function"))

  props <- tibble::tibble(
    game_id = "g1",
    player_id = "p1",
    player_name = "Player",
    stat_type = "rebounds",
    line = 7.5,
    market_prob_over = 0.50,
    market_prob_under = 0.50,
    prob_over = 0.90,
    prob_over_recal = 0.90,
    over_odds = -110,
    under_odds = -110
  )
  res <- list(results = list(g1 = list(game_id = "g1", prop_probs = props)))
  out <- apply_market_governance_blend_to_results(
    res,
    governance = list(artifacts = list(weights = tibble::tibble(stat = "overall", selected_w = 1))),
    max_deviation = 0.015
  )
  p <- out$results$g1$prop_probs$prob_over_recal[[1]]
  expect_equal(p, 0.515, tolerance = 1e-12)
  expect_true(isTRUE(out$results$g1$prop_probs$market_governance_deviation_cap_applied[[1]]))
})

test_that("professional readiness candidate search is out-of-sample and market-relative", {
  skip_if_not(exists("market_governance_normalize_backtest", mode = "function"))
  skip_if_not(exists("market_governance_candidate_search", mode = "function"))
  skip_if_not(exists("market_governance_professional_readiness", mode = "function"))

  n <- 900L
  actual <- rep(c(1, 0, 1, 0, 1, 0), length.out = n)
  bt <- tibble::tibble(
    game_date = as.Date("2026-01-01") + seq_len(n),
    stat = rep(c("rebounds", "assists"), length.out = n),
    line = 7.5,
    over_odds = -110,
    under_odds = -110,
    market_prob_over = 0.50,
    prob_over_recal = ifelse(actual == 1, 0.56, 0.44),
    actual_over = actual
  )
  norm <- market_governance_normalize_backtest(bt)
  cand <- market_governance_candidate_search(norm, min_train = 300L, min_test = 100L)
  expect_true(all(c(
    "market_only",
    "blend_overall_capped",
    "blend_overall_cap_010",
    "blend_overall_cap_015",
    "blend_overall_cap_025",
    "residual_glm_capped",
    "residual_glm_spline_capped",
    "residual_glm_interactions_capped",
    "residual_glm_stat_models_capped",
    "gbm_capped",
    "xgboost_capped"
  ) %in% cand$candidate))
  expect_true(all(
    cand$selected_by[cand$candidate %in% c("gbm_capped", "xgboost_capped")] %in%
      c("package_missing", "time_split_gbm_fixed_grid", "time_split_xgboost_fixed_grid",
        "gbm_fit_failed", "gbm_predict_failed", "xgboost_fit_failed", "xgboost_predict_failed",
        "xgboost_matrix_failed")
  ))
  expect_true(any(as.logical(cand$professional_ready), na.rm = TRUE))

  core <- market_governance_core_metrics(norm)
  seg <- market_governance_segment_audit(norm, min_n = 20L)
  tier <- tibble::tibble(tier = "all", n = 100L, verdict = "PASS", reason = "tier_clv_roi_pass")
  ready <- market_governance_professional_readiness(core, seg, tier, cand)
  expect_true("professional_readiness" %in% ready$metric)
  expect_true(ready$value[ready$metric == "professional_readiness"] %in% c("YES", "NO"))
})

test_that("dashboard gate cards fail closed from latest market governance artifacts", {
  skip_if_not(exists("render_nba_latest_html", mode = "function"))

  td <- tempfile("market_gov_html_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  utils::write.csv(
    tibble::tibble(
      scope = "overall",
      n = 200L,
      model_brier = 0.252,
      market_brier = 0.247,
      delta = 0.005,
      model_logloss = 0.697,
      market_logloss = 0.686,
      logloss_delta = 0.011,
      ece = 0.036,
      mce = 0.20,
      calibration_slope = 0.35,
      calibration_intercept = 0,
      brier_reliability = 0.003,
      brier_resolution = 0.001,
      brier_uncertainty = 0.25,
      brier_skill_vs_market = -0.02
    ),
    file.path(td, "market_edge_validation_latest.csv"),
    row.names = FALSE
  )
  utils::write.csv(
    tibble::tibble(
      Segment = c("overall", "stat=points"),
      n = c(200L, 100L),
      `Model Brier` = c(0.252, 0.260),
      `Market Brier` = c(0.247, 0.248),
      Delta = c(0.005, 0.012),
      `Model LogLoss` = c(0.697, 0.713),
      `Market LogLoss` = c(0.686, 0.689),
      `LogLoss Delta` = c(0.011, 0.024),
      ECE = c(0.036, 0.04),
      `Calibration Slope` = c(0.35, -0.1),
      Action = c("BLOCK", "BLOCK"),
      check.names = FALSE
    ),
    file.path(td, "segment_brier_audit_latest.csv"),
    row.names = FALSE
  )
  utils::write.csv(tibble::tibble(stat = "overall", selected_w = 0, selected_by = "market_only_wins"), file.path(td, "residual_blend_weights_latest.csv"), row.names = FALSE)
  utils::write.csv(tibble::tibble(defect_code = character(), defect_reason = character(), raw_probability = numeric()), file.path(td, "raw_probability_defects_latest.csv"), row.names = FALSE)
  utils::write.csv(tibble::tibble(tier = "top", n = 20L, verdict = "BLOCK", reason = "insufficient_tier_sample"), file.path(td, "tier_roi_clv_latest.csv"), row.names = FALSE)
  utils::write.csv(tibble::tibble(metric = "top_tier_clv_roi_gate", value = "FALSE"), file.path(td, "risk_staking_latest.csv"), row.names = FALSE)

  out_path <- file.path(td, "nba_latest.html")
  render_nba_latest_html(
    list(
      results = list(),
      shared_player_logs = tibble::tibble(
        game_date = as.Date("2000-01-01"),
        game_id = "fixture",
        player_id = "fixture",
        player_name = "Fixture Player",
        team = "FIX",
        points = 0,
        rebounds = 0,
        assists = 0
      ),
      team_market_table = tibble::tibble(),
      live_market_table = tibble::tibble(),
      publish_policy = list(
        state = "B",
        execution_enabled = FALSE,
        staking_enabled = FALSE,
        recommendations_enabled = FALSE,
        disabled_markets = tibble::tibble(),
        dq_rows = tibble::tibble(),
        governance_rows = tibble::tibble()
      ),
      meta = list(
        publish_state = "B",
        execution_enabled = FALSE,
        staking_enabled = FALSE,
        run_timestamp_local = "2026-04-27 12:00:00 EDT",
        run_timestamp_utc = "2026-04-27T16:00:00Z"
      )
    ),
    run_date = as.Date("2026-04-26"),
    output_path = out_path
  )
  html <- paste(readLines(out_path, warn = FALSE), collapse = "\n")
  expect_match(html, "<div class=\"k\">Model Verdict</div><div class=\"v\">WATCH</div>", fixed = TRUE)
  expect_match(html, "<div class=\"k\">Market Edge</div><div class=\"v\">FAIL</div>", fixed = TRUE)
  expect_match(html, "<div class=\"k\">Calibration</div><div class=\"v\">FAIL</div>", fixed = TRUE)
  expect_match(html, "<div class=\"k\">CLV</div><div class=\"v\">FAIL</div>", fixed = TRUE)
  expect_match(html, "<div class=\"k\">ROI</div><div class=\"v\">FAIL</div>", fixed = TRUE)
  expect_match(html, "MARKET_BRIER_FAIL", fixed = TRUE)
})
