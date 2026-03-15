context("Published probability contract and lineage")

library(testthat)

test_that("published probability contract resolves player and team semantics deterministically", {
  skip_if_not(exists("resolve_published_probability_contract", mode = "function"))

  df <- tibble::tibble(
    projection_domain = c("player_props", "team_markets", "player_props", "team_markets"),
    prob_over_recal = c(0.61, 0.91, NA_real_, 0.49),
    blended_prob_over = c(0.58, 0.57, 0.54, NA_real_),
    prob_over_cal = c(0.56, 0.55, 0.53, 0.48),
    prob_over = c(0.55, 0.54, 0.52, 0.47)
  )

  out <- resolve_published_probability_contract(df, domain = df$projection_domain, context = "test")
  expect_equal(length(out$prob), nrow(df))
  expect_equal(round(out$prob[[1]], 6), 0.61) # player -> prob_over_recal
  expect_equal(round(out$prob[[2]], 6), 0.57) # team -> blended_prob_over
  expect_equal(round(out$prob[[3]], 6), 0.54) # player fallback to blended_prob_over
  expect_equal(round(out$prob[[4]], 6), 0.49) # team fallback to prob_over_recal
  expect_true(isTRUE(out$fallback_used[[3]]))
  expect_true(isTRUE(out$fallback_used[[4]]))
})

test_that("lineage stamp adds required columns and deterministic row hashes", {
  skip_if_not(exists("apply_probability_lineage_stamp", mode = "function"))

  df <- tibble::tibble(
    event_id = c("e1", "e1"),
    game_id = c("g1", "g1"),
    player_id = c("p1", "p2"),
    player_name = c("A", "B"),
    team = c("BOS", "LAL"),
    stat_type = c("points", "rebounds"),
    line = c(22.5, 8.5),
    prob_over = c(0.52, 0.48),
    prob_over_cal = c(0.54, 0.47),
    prob_over_model_for_blend = c(0.55, 0.46),
    blended_prob_over = c(0.57, 0.44),
    prob_over_recal = c(0.58, 0.43),
    final_market_prob_over = c(0.51, 0.49),
    ev_over = c(0.02, -0.01),
    ev_under = c(-0.01, 0.02)
  )

  out1 <- apply_probability_lineage_stamp(df, domain = "player_props", context = "test")
  out2 <- apply_probability_lineage_stamp(df, domain = "player_props", context = "test")

  req <- c(
    "published_prob_over", "published_prob_source_col", "published_prob_fallback_used",
    "p_raw_model", "p_post_cal", "p_post_side_bias", "p_post_shrink", "p_published",
    "market_prob", "ev_over", "ev_under", "lineage_hash"
  )
  expect_true(all(req %in% names(out1)))
  expect_equal(out1$lineage_hash, out2$lineage_hash)
  expect_true(all(nzchar(as.character(out1$lineage_hash))))
})

