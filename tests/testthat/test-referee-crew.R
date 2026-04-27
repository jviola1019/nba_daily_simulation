test_that("referee priors parse and FT multiplier is scoped/clamped", {
  skip_if_not(exists("fetch_nbastuffer_crew_priors", mode = "function"))
  raw <- tibble::tibble(referee = "Fixture Ref", games = 80, ft_rate_multiplier = 0.12)
  priors <- fetch_nbastuffer_crew_priors(html_table = raw, csv_file = tempfile())
  expect_gt(nrow(priors), 0)
  expect_lte(abs(priors$ft_rate_multiplier[1]), 0.08)

  rates <- tibble::tibble(
    player_id = c("ft", "pg"),
    mu_pts = c(20, 20),
    fta_per_36 = c(8, 2),
    pts_per_36 = c(28, 28)
  )
  out <- apply_referee_ft_prior(rates, priors)
  expect_gt(out$mu_pts[out$player_id == "ft"], 20)
  expect_equal(out$mu_pts[out$player_id == "pg"], 20)
})

test_that("official NBA crew parser accepts fixture tables and ESPN fallback", {
  skip_if_not(exists("fetch_official_nba_crews", mode = "function"))
  crews <- fetch_official_nba_crews(
    date = as.Date("2026-04-24"),
    html_table = tibble::tibble(Game = "AAA at BBB", Officials = "Fixture Ref, Second Ref")
  )
  expect_gt(nrow(crews), 0)
  espn <- espn_crew_fallback("g1", summary = list(officials = list(list(displayName = "Fallback Ref"))))
  expect_equal(espn$source[1], "espn_summary")
})
