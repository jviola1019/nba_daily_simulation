library(testthat)

test_that("main site non-live tables do not expose live-only columns", {
  skip_if_not_installed("xml2")

  html_path <- file.path(project_root, "output", "nba_latest.html")
  skip_if_not(file.exists(html_path), "output/nba_latest.html not found")

  doc <- xml2::read_html(html_path)

  forbidden_headers <- c(
    "live_type",
    "current_value",
    "period",
    "seconds_remaining",
    "score_state",
    "clock_state",
    "home_score_current",
    "away_score_current",
    "game_id",
    "event_id"
  )

  check_table <- function(table_id) {
    tbl <- xml2::xml_find_first(doc, sprintf("//table[@id='%s']", table_id))
    if (inherits(tbl, "xml_missing")) {
      skip(sprintf("Table %s not present in current artifact", table_id))
    }
    headers <- trimws(xml2::xml_text(xml2::xml_find_all(tbl, ".//thead//th")))
    headers_low <- tolower(headers)
    leaked <- intersect(headers_low, forbidden_headers)
    if (length(leaked) != 0L) {
      fail(paste("Leaked live-only/non-display headers in", table_id, ":", paste(leaked, collapse = ", ")))
    } else {
      succeed()
    }
  }

  check_table("player-props-table")
  check_table("team-markets-table")
})
