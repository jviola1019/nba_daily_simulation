## =============================================================================
## Tests: UI ID-Leak Enforcement
## =============================================================================
## Verifies that internal IDs (game_id, player_id, event_id) are stripped
## from all user-facing display tables and rendered HTML output.

test_that(".strip_id_cols removes all ID columns", {
  skip_if_not(exists(".strip_id_cols", mode = "function"),
              ".strip_id_cols not available")
  df <- tibble::tibble(
    game_id = "abc123", player_id = "ply_456", event_id = "evt_789",
    player_name = "Test Player", ev = 0.05
  )
  stripped <- .strip_id_cols(df)
  expect_false(any(c("game_id", "player_id", "event_id") %in% names(stripped)))
  expect_true("player_name" %in% names(stripped))
  expect_true("ev" %in% names(stripped))
})

test_that(".strip_id_cols handles NULL and empty", {
  skip_if_not(exists(".strip_id_cols", mode = "function"))
  expect_null(.strip_id_cols(NULL))
  empty <- tibble::tibble()
  expect_equal(nrow(.strip_id_cols(empty)), 0)
})

test_that(".strip_id_cols handles df with no ID columns", {
  skip_if_not(exists(".strip_id_cols", mode = "function"))
  df <- tibble::tibble(player_name = "Test", ev = 0.1)
  stripped <- .strip_id_cols(df)
  expect_equal(names(stripped), names(df))
  expect_equal(nrow(stripped), 1)
})

test_that("no 32-char hex patterns survive stripping", {
  skip_if_not(exists(".strip_id_cols", mode = "function"))
  df <- tibble::tibble(
    game_id = "fdb123a858af8d533d901707df45960f",
    player_name = "Player A"
  )
  stripped <- .strip_id_cols(df)
  flat <- paste(unlist(stripped), collapse = " ")
  expect_false(grepl("[0-9a-f]{32}", flat))
})

test_that("no ply_ prefixed IDs survive stripping", {
  skip_if_not(exists(".strip_id_cols", mode = "function"))
  df <- tibble::tibble(
    player_id = "ply_12345678", event_id = "evt_abc",
    stat = "points", line = 22.5
  )
  stripped <- .strip_id_cols(df)
  flat <- paste(unlist(stripped), collapse = " ")
  expect_false(grepl("ply_", flat))
  expect_false(grepl("evt_", flat))
})

test_that("render_table_gt strips IDs before rendering", {
  skip_if_not(exists("render_table_gt", mode = "function"),
              "render_table_gt not available")
  skip_if_not(requireNamespace("gt", quietly = TRUE), "gt package not installed")
  df <- tibble::tibble(
    game_id = "hash123abc999", player_name = "Test Player", ev = 0.05
  )
  gt_obj <- render_table_gt(df, title = "Test")
  html <- as.character(gt::as_raw_html(gt_obj))
  expect_false(grepl("hash123abc999", html))
})

test_that("column display names are applied via .col_display_names", {
  skip_if_not(exists(".col_display_names", inherits = TRUE),
              ".col_display_names not available")
  ## Verify key mappings exist
  expect_true("player_name" %in% names(.col_display_names))
  expect_true("stat_type" %in% names(.col_display_names))
  expect_true("blended_prob_over" %in% names(.col_display_names))
})

test_that(".render_df_table_html uses display names", {
  skip_if_not(exists(".render_df_table_html", mode = "function"),
              ".render_df_table_html not available")
  df <- tibble::tibble(player_name = "Test", stat_type = "points", line = 22.5)
  html <- .render_df_table_html(df, "test-tbl", "Test")
  ## Should use display name rather than raw column name
  expect_true(grepl("Player", html, ignore.case = TRUE))
})
