test_that("blowout discount is populated and stronger for bench players", {
  skip_if_not(exists("apply_blowout_discounts", mode = "function"))
  rates <- read.csv(file.path(project_root, "tests", "fixtures", "sprint16", "blowout_spreads.csv"))
  out <- apply_blowout_discounts(rates, spread = 20)
  expect_true(all(!is.na(out$blowout_damp)))
  expect_gt(out$blowout_damp[out$player_name == "Bench"], out$blowout_damp[out$player_name == "Starter"])
  expect_true(all(apply_blowout_discounts(rates, spread = 0)$blowout_damp == 0))
})

test_that("simulate_minutes applies blowout discount after draw", {
  skip_if_not(exists("simulate_minutes", mode = "function"))
  set.seed(16)
  base <- mean(simulate_minutes(30, "Active", n_sim = 5000, empirical_sd = 1, blowout_discount_pct = 0))
  set.seed(16)
  damp <- mean(simulate_minutes(30, "Active", n_sim = 5000, empirical_sd = 1, blowout_discount_pct = 0.20))
  expect_lt(damp, base * 0.85)
})

