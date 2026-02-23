context("Site shell and UI safety")

library(testthat)

test_that("always-on shell includes Simple/Analytical toggles and QA banner", {
  html_path <- file.path(project_root, "reporting", "always_on_site.html")
  skip_if_not(file.exists(html_path))

  html <- paste(readLines(html_path, warn = FALSE), collapse = "\n")
  expect_true(grepl("data-view=\"simple\"", html, fixed = TRUE))
  expect_true(grepl("data-view=\"analytical\"", html, fixed = TRUE))
  expect_true(grepl("id=\"qaBanner\"", html, fixed = TRUE))
  expect_true(grepl("localStorage.getItem(\"nba_view_mode\")", html, fixed = TRUE))
  expect_true(grepl("data-panel=\"pAccuracy\"", html, fixed = TRUE))
})

test_that("always-on shell is offline-friendly (no external CDN assets)", {
  html_path <- file.path(project_root, "reporting", "always_on_site.html")
  skip_if_not(file.exists(html_path))

  html <- paste(readLines(html_path, warn = FALSE), collapse = "\n")
  # Block external script/link assets; local endpoint fetches like /meta are allowed.
  expect_false(grepl("<script[^>]+src\\s*=\\s*['\"]https?://", html, perl = TRUE))
  expect_false(grepl("<link[^>]+href\\s*=\\s*['\"]https?://", html, perl = TRUE))
})

test_that("display sanitization drops id columns from site-facing tables", {
  skip_if_not(exists("nba_sanitize_display_df", mode = "function"))

  df <- tibble::tibble(
    game_id = "abc123",
    event_id = "evt_987",
    player_id = "p_111",
    matchup = "LAL @ BOS",
    player_name = "Sample Player",
    note = "event_id evt_111111111111111111111111 should not leak"
  )
  out <- nba_sanitize_display_df(df)
  expect_false(any(grepl("(^|_)id$", names(out), ignore.case = TRUE)))
  expect_true("matchup" %in% names(out))
  expect_true("player_name" %in% names(out))
  expect_false(grepl("evt_111111111111111111111111", out$note[[1]], fixed = TRUE))
})

test_that("HTML table renderer does not emit NA column headers", {
  skip_if_not(exists(".render_df_table_html", mode = "function"))

  df <- tibble::tibble(
    matchup = "BKN @ CLE",
    value = 1
  )
  names(df)[[2]] <- "NA"
  html <- .render_df_table_html(df, "na-header-test", "NA Header Check")
  expect_false(grepl(">NA<", html, fixed = TRUE))
})
