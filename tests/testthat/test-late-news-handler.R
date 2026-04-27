test_that("late-news detector gates severe flips inside window", {
  skip_if_not(exists("detect_late_news_flips", mode = "function"))
  prev <- tibble::tibble(player_id = "p1", player_name = "Starter", team = "AAA", active_status = "Questionable")
  cur <- tibble::tibble(player_id = "p1", player_name = "Starter", team = "AAA", active_status = "Out")
  flips <- detect_late_news_flips(prev, cur, now_utc = as.POSIXct("2026-04-24 23:00:00", tz = "UTC"))
  expect_equal(flips$severity[1], "Q_to_Out")
  expect_true(should_trigger_late_news_refresh(flips, minutes_to_tipoff = 45))
  expect_false(should_trigger_late_news_refresh(flips, minutes_to_tipoff = 120))

  cur2 <- tibble::tibble(player_id = "p1", player_name = "Starter", team = "AAA", active_status = "Active")
  expect_equal(nrow(detect_late_news_flips(prev, cur2)), 0)
})

test_that("usage reallocation distributes at least 80 percent of scratched usage", {
  skip_if_not(exists("reallocate_usage", mode = "function"))
  logs <- tibble::tibble(
    player_id = c("out", "a", "b", "c"),
    player_name = c("Out", "A", "B", "C"),
    team = "AAA",
    position = c("G", "G", "G", "F"),
    minutes = c(32, 28, 20, 18),
    usage_rate = c(0.30, 0.24, 0.18, 0.12)
  )
  realloc <- reallocate_usage(logs, "out", team_id = "AAA")
  expect_gte(sum(realloc$recipients$usage_delta), 0.30 * 0.80 - 1e-9)
})
