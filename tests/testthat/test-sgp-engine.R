test_that("SGP engine prices correlated legs from retained draws", {
  skip_if_not(exists("price_sgp", mode = "function"))
  set.seed(16)
  z <- rnorm(10000)
  sim_list <- list(
    p1 = cbind(points = z + rnorm(10000, sd = 0.35), assists = z + rnorm(10000, sd = 0.35), rebounds = rnorm(10000), pra = 0),
    p2 = cbind(points = z + rnorm(10000, sd = 0.35), assists = rnorm(10000), rebounds = rnorm(10000), pra = 0)
  )
  sim_list$p1 <- round(20 + 4 * sim_list$p1)
  sim_list$p2 <- round(20 + 4 * sim_list$p2)
  sim_list$p1[, "pra"] <- rowSums(sim_list$p1[, c("points", "rebounds", "assists")])
  sim_list$p2[, "pra"] <- rowSums(sim_list$p2[, c("points", "rebounds", "assists")])

  legs <- tibble::tibble(
    game_id = "g1",
    player_id = c("p1", "p1"),
    stat = c("points", "assists"),
    side = "over",
    line = c(20.5, 20.5),
    model_prob = c(mean(sim_list$p1[, "points"] > 20.5), mean(sim_list$p1[, "assists"] > 20.5)),
    market_prob = c(0.5, 0.5)
  )
  expect_gt(joint_prob_from_draws(legs, sim_list), naive_independence_prob(legs))
  priced <- price_sgp(legs, sim_list)
  expect_gt(priced$joint_prob, priced$naive_independent_prob)
  expect_equal(price_sgp(legs, sim_list)$joint_prob, priced$joint_prob)

  cross <- tibble::tibble(
    game_id = "g1",
    player_id = c("p1", "p2"),
    stat = "points",
    side = "over",
    line = c(20.5, 20.5),
    model_prob = c(mean(sim_list$p1[, "points"] > 20.5), mean(sim_list$p2[, "points"] > 20.5)),
    market_prob = c(0.5, 0.5)
  )
  expect_gt(joint_prob_from_draws(cross, sim_list), naive_independence_prob(cross))
  cross$side[2] <- "under"
  cross$model_prob[2] <- mean(sim_list$p2[, "points"] < 20.5)
  expect_lt(joint_prob_from_draws(cross, sim_list), naive_independence_prob(cross))
})

test_that("SGP recommendation builder emits one ticket per game above edge gate", {
  skip_if_not(exists("build_sgp_recommendations_from_results", mode = "function"))
  set.seed(17)
  z <- rnorm(2000)
  sim_list <- list(
    p1 = cbind(points = round(20 + 5 * z), rebounds = round(6 + rnorm(2000)), assists = round(5 + 5 * z), pra = 0),
    p2 = cbind(points = round(15 + 5 * z), rebounds = round(5 + rnorm(2000)), assists = round(4 + rnorm(2000)), pra = 0)
  )
  sim_list$p1[, "pra"] <- rowSums(sim_list$p1[, c("points", "rebounds", "assists")])
  sim_list$p2[, "pra"] <- rowSums(sim_list$p2[, c("points", "rebounds", "assists")])
  props <- tibble::tibble(
    game_id = "g1", event_id = "g1", player_id = c("p1", "p1", "p2"),
    player_name = c("A", "A", "B"), stat = c("points", "assists", "points"),
    line = c(20.5, 5.5, 15.5),
    prob_over_recal = c(0.55, 0.55, 0.55), prob_under_recal = c(0.45, 0.45, 0.45),
    market_prob_over = c(0.40, 0.40, 0.40), market_prob_under = c(0.60, 0.60, 0.60),
    ev_over = c(0.10, 0.10, 0.10), ev_under = c(-0.02, -0.02, -0.02),
    odds_over = -110, odds_under = -110
  )
  out <- build_sgp_recommendations_from_results(list(g1 = list(prop_probs = props, sim_list = sim_list)), min_edge = 0.001)
  expect_lte(nrow(out), 1)
  expect_true(nrow(out) == 0 || out$edge_vs_book[1] > 0.001)
})

