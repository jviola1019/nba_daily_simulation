context("Institutional QA: latest HTML")

library(testthat)

if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

.latest_html_output_path <- function() {
  file.path(project_root, "output", "nba_latest.html")
}

.latest_results_rds_path <- function() {
  file.path(project_root, "output", "full_results_latest.rds")
}

.skip_if_missing_latest_html <- function() {
  skip_if_not_installed("xml2")
  html_path <- .latest_html_output_path()
  skip_if_not(file.exists(html_path), sprintf("Missing latest HTML artifact at %s", html_path))
  invisible(html_path)
}

.read_latest_html_fixture <- function() {
  html_path <- .skip_if_missing_latest_html()
  html_txt <- paste(readLines(html_path, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  doc <- xml2::read_html(html_txt)
  list(path = html_path, html = html_txt, doc = doc)
}

.skip_if_latest_html_older_than_sources <- function(source_paths = c("NBAmarket.R", "run_day.R", "R/postgame_accuracy.R")) {
  html_path <- .skip_if_missing_latest_html()
  html_info <- file.info(html_path)
  src_abs <- file.path(project_root, source_paths)
  src_abs <- src_abs[file.exists(src_abs)]
  if (length(src_abs) == 0) return(invisible(TRUE))
  src_info <- file.info(src_abs)
  if (all(is.na(src_info$mtime)) || is.na(html_info$mtime)) return(invisible(TRUE))
  if (html_info$mtime < max(src_info$mtime, na.rm = TRUE)) {
    skip("Latest HTML artifact is older than generator sources; rerun run_day.R before asserting post-change HTML QA")
  }
  invisible(TRUE)
}

.all_data_tables <- function(doc) {
  xml2::xml_find_all(doc, "//table[contains(concat(' ', normalize-space(@class), ' '), ' data-table ')]")
}

.table_by_id <- function(doc, table_id) {
  xml2::xml_find_first(doc, sprintf("//table[@id='%s']", table_id))
}

.table_headers <- function(table_node) {
  th <- xml2::xml_find_all(table_node, ".//thead/tr[1]/th")
  trimws(xml2::xml_text(th))
}

.table_rows <- function(table_node) {
  rows <- xml2::xml_find_all(table_node, ".//tbody/tr")
  lapply(rows, function(r) xml2::xml_find_all(r, "./td"))
}

.table_header_index <- function(table_node, header) {
  hdrs <- .table_headers(table_node)
  idx <- which(hdrs == header)
  if (length(idx) != 1L) return(NA_integer_)
  idx[[1]]
}

.table_col_text <- function(table_node, idx) {
  rows <- .table_rows(table_node)
  vapply(rows, function(cells) {
    if (length(cells) < idx) return(NA_character_)
    trimws(xml2::xml_text(cells[[idx]]))
  }, character(1))
}

.table_col_sort <- function(table_node, idx) {
  rows <- .table_rows(table_node)
  vapply(rows, function(cells) {
    if (length(cells) < idx) return(NA_character_)
    xml2::xml_attr(cells[[idx]], "data-sort") %||% NA_character_
  }, character(1))
}

.parse_num <- function(x) suppressWarnings(as.numeric(x))

.parse_bool_tf <- function(x) {
  y <- toupper(trimws(as.character(x)))
  out <- rep(NA, length(y))
  out[y == "TRUE"] <- TRUE
  out[y == "FALSE"] <- FALSE
  out
}

.ev_units_from_american <- function(prob, odds) {
  p <- .parse_num(prob)
  o <- .parse_num(odds)
  payout <- rep(NA_real_, length(p))
  payout[!is.na(o) & o > 0] <- o[!is.na(o) & o > 0] / 100
  payout[!is.na(o) & o < 0] <- 100 / abs(o[!is.na(o) & o < 0])
  p * payout - (1 - p)
}

.find_kpi_value <- function(doc, label) {
  kpi_nodes <- xml2::xml_find_all(doc, "//div[contains(concat(' ', normalize-space(@class), ' '), ' kpi ')]")
  labels <- vapply(kpi_nodes, function(node) {
    trimws(xml2::xml_text(xml2::xml_find_first(node, ".//div[contains(concat(' ', normalize-space(@class), ' '), ' k ')]")))
  }, character(1))
  vals <- vapply(kpi_nodes, function(node) {
    trimws(xml2::xml_text(xml2::xml_find_first(node, ".//div[contains(concat(' ', normalize-space(@class), ' '), ' v ')]")))
  }, character(1))
  hit <- which(labels == label)
  if (length(hit) != 1L) return(NA_character_)
  vals[[hit]]
}

.metadata_map <- function(doc) {
  table <- .table_by_id(doc, "metadata-table")
  if (inherits(table, "xml_missing")) return(list())
  hdrs <- .table_headers(table)
  metric_idx <- match("Metric", hdrs)
  value_idx <- match("Value", hdrs)
  if (is.na(metric_idx) || is.na(value_idx)) return(list())
  keys <- .table_col_text(table, metric_idx)
  vals <- .table_col_text(table, value_idx)
  stats::setNames(as.list(vals), keys)
}

.freshness_row_map <- function(doc) {
  table <- .table_by_id(doc, "freshness-table")
  if (inherits(table, "xml_missing")) return(list())
  hdrs <- .table_headers(table)
  source_idx <- match("Source", hdrs)
  if (is.na(source_idx)) return(list())
  rows <- .table_rows(table)
  out <- list()
  for (cells in rows) {
    src <- trimws(xml2::xml_text(cells[[source_idx]]))
    if (!nzchar(src)) next
    row_vals <- list()
    for (i in seq_along(hdrs)) {
      row_vals[[hdrs[[i]]]] <- list(
        text = trimws(xml2::xml_text(cells[[i]])),
        sort = xml2::xml_attr(cells[[i]], "data-sort") %||% NA_character_
      )
    }
    out[[src]] <- row_vals
  }
  out
}

test_that("DOM parser QA: no duplicate headers, no raw leaks, numeric sort attrs intact", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  tables <- .all_data_tables(fx$doc)
  expect_gt(length(tables), 0)

  interesting_ids <- c("player-props-table", "team-markets-table")
  allowed_snake_headers <- character(0)
  forbidden_pat <- "(prob_|_recal|\\b(?:tmp|debug|internal)\\b|raw_)"
  snake_pat <- "^[A-Za-z0-9]+(?:_[A-Za-z0-9]+)+$"

  for (tbl in tables) {
    table_id <- xml2::xml_attr(tbl, "id") %||% ""
    hdrs <- trimws(.table_headers(tbl))
    expect_true(length(hdrs) > 0, info = sprintf("table=%s has headers", table_id))

    dups_cs <- names(which(table(hdrs) > 1L))
    expect_true(length(dups_cs) == 0, info = sprintf("duplicate headers (case-sensitive) in %s: %s", table_id, paste(dups_cs, collapse = ", ")))

    hdrs_ci <- tolower(hdrs)
    dups_ci <- names(which(table(hdrs_ci) > 1L))
    expect_true(length(dups_ci) == 0, info = sprintf("duplicate headers (case-insensitive) in %s: %s", table_id, paste(dups_ci, collapse = ", ")))

    if (table_id %in% interesting_ids || grepl("(accuracy|eval|postgame|stats)", table_id, ignore.case = TRUE)) {
      bad_forbidden <- hdrs[grepl(forbidden_pat, hdrs, perl = TRUE, ignore.case = TRUE)]
      expect_true(length(bad_forbidden) == 0, info = sprintf("forbidden header labels in %s: %s", table_id, paste(unique(bad_forbidden), collapse = ", ")))

      bad_snake <- hdrs[grepl(snake_pat, hdrs, perl = TRUE) & !(hdrs %in% allowed_snake_headers)]
      expect_true(length(bad_snake) == 0, info = sprintf("snake_case header leak in %s: %s", table_id, paste(unique(bad_snake), collapse = ", ")))
    }

    th_nodes <- xml2::xml_find_all(tbl, ".//thead/tr[1]/th")
    num_idx <- which((xml2::xml_attr(th_nodes, "data-type") %||% "") == "num")
    rows <- .table_rows(tbl)
    if (length(num_idx) > 0 && length(rows) > 0) {
      for (r_i in seq_along(rows)) {
        cells <- rows[[r_i]]
        for (c_i in num_idx) {
          expect_true(length(cells) >= c_i, info = sprintf("table=%s row=%d missing numeric cell col=%d", table_id, r_i, c_i))
          if (length(cells) >= c_i) {
            expect_false(is.na(xml2::xml_attr(cells[[c_i]], "data-sort")), info = sprintf("table=%s row=%d col=%d missing data-sort", table_id, r_i, c_i))
            expect_false(identical(xml2::xml_attr(cells[[c_i]], "data-sort"), ""), info = sprintf("table=%s row=%d col=%d empty data-sort", table_id, r_i, c_i))
          }
        }
      }
    }
  }
})

test_that("CSS lint blocks known malformed embedded selector patterns", {
  fx <- .read_latest_html_fixture()
  style_node <- xml2::xml_find_first(fx$doc, "//style")
  expect_false(inherits(style_node, "xml_missing"))
  css <- xml2::xml_text(style_node)
  expect_false(grepl(",data-table", css, fixed = TRUE))
  expect_false(grepl(",method-block", css, fixed = TRUE))
  expect_false(grepl("\\.data-table[^\\{,]*,[[:space:]]*data-table", css, perl = TRUE))
  expect_false(grepl("\\.method-block[^\\{,]*,[[:space:]]*method-block", css, perl = TRUE))
})

test_that("JS numeric sort uses blank-to-bottom logic and simulated sort keeps blanks at bottom", {
  fx <- .read_latest_html_fixture()

  expect_false(grepl("if\\(isNaN\\(na\\)\\) na=-Infinity;if\\(isNaN\\(nb\\)\\) nb=-Infinity", fx$html, perl = TRUE))
  expect_true(
    grepl("var aB=isNaN\\(na\\),bB=isNaN\\(nb\\);if\\(aB&&bB\\) return 0;if\\(aB\\) return 1;if\\(bB\\) return -1;", fx$html, perl = TRUE),
    info = "latest HTML contains blank-to-bottom numeric sort comparator"
  )

  .simulate_js_numeric_order <- function(sort_vals, direction = c("asc", "desc")) {
    direction <- match.arg(direction)
    vals <- as.character(sort_vals %||% character())
    vals[is.na(vals)] <- ""
    num <- suppressWarnings(as.numeric(vals))
    blank <- is.na(num)
    non_blank_idx <- which(!blank)
    blank_idx <- which(blank)
    if (length(non_blank_idx) > 0) {
      ord_nb <- order(num[non_blank_idx], decreasing = identical(direction, "desc"))
      non_blank_idx <- non_blank_idx[ord_nb]
    }
    c(non_blank_idx, blank_idx)
  }

  tables <- .all_data_tables(fx$doc)
  candidate <- NULL
  for (tbl in tables) {
    th_nodes <- xml2::xml_find_all(tbl, ".//thead/tr[1]/th")
    types <- xml2::xml_attr(th_nodes, "data-type") %||% ""
    num_idx <- which(types == "num")
    if (length(num_idx) == 0) next
    for (idx in num_idx) {
      s <- .table_col_sort(tbl, idx)
      s_txt <- trimws(as.character(s))
      blank <- is.na(s_txt) | s_txt == "" | toupper(s_txt) == "NA"
      finite <- is.finite(suppressWarnings(as.numeric(s_txt)))
      if (any(blank) && any(finite)) {
        candidate <- list(table_id = xml2::xml_attr(tbl, "id") %||% "", col_idx = idx, sort_vals = s)
        break
      }
    }
    if (!is.null(candidate)) break
  }

  skip_if(is.null(candidate), "No numeric table column with mixed finite and blank sort values found in latest HTML")

  s <- candidate$sort_vals
  s_trim <- trimws(as.character(s))
  blank <- is.na(s_trim) | s_trim == "" | toupper(s_trim) == "NA" | is.na(suppressWarnings(as.numeric(s_trim)))

  for (dirn in c("asc", "desc")) {
    ord <- .simulate_js_numeric_order(s, dirn)
    blank_sorted <- blank[ord]
    if (any(blank_sorted)) {
      first_blank <- which(blank_sorted)[1]
      expect_true(all(blank_sorted[first_blank:length(blank_sorted)]),
                  info = sprintf("table=%s col=%d dir=%s blanks contiguous at bottom",
                                 candidate$table_id, candidate$col_idx, dirn))
      if (first_blank > 1) {
        expect_false(blank_sorted[1], info = sprintf("table=%s col=%d dir=%s first row is non-blank",
                                                     candidate$table_id, candidate$col_idx, dirn))
      }
    }
  }
})

test_that("Navigation tabs map to existing panels and Overall Accuracy panel is renderable", {
  fx <- .read_latest_html_fixture()
  doc <- fx$doc

  tab_nodes <- xml2::xml_find_all(doc, "//nav[contains(concat(' ', normalize-space(@class), ' '), ' tabs ')]//button[contains(concat(' ', normalize-space(@class), ' '), ' tab ')]")
  expect_gte(length(tab_nodes), 1L)

  panel_ids <- trimws(xml2::xml_attr(tab_nodes, "data-panel") %||% "")
  panel_ids <- panel_ids[nzchar(panel_ids)]
  expect_equal(length(panel_ids), length(unique(panel_ids)))

  for (pid in panel_ids) {
    panel_node <- xml2::xml_find_all(doc, sprintf("//section[@id='%s' and contains(concat(' ', normalize-space(@class), ' '), ' panel ')]", pid))
    expect_equal(length(panel_node), 1L, info = sprintf("tab data-panel=%s maps to one panel section", pid))
  }

  active_tabs <- xml2::xml_find_all(doc, "//button[contains(concat(' ', normalize-space(@class), ' '), ' tab ') and contains(concat(' ', normalize-space(@class), ' '), ' active ')]")
  active_panels <- xml2::xml_find_all(doc, "//section[contains(concat(' ', normalize-space(@class), ' '), ' panel ') and contains(concat(' ', normalize-space(@class), ' '), ' active ')]")
  expect_equal(length(active_tabs), 1L)
  expect_equal(length(active_panels), 1L)
  if (length(active_tabs) == 1L && length(active_panels) == 1L) {
    expect_equal(xml2::xml_attr(active_tabs[[1]], "data-panel"), xml2::xml_attr(active_panels[[1]], "id"))
  }

  postgame_panel <- xml2::xml_find_first(doc, "//section[@id='postgame-accuracy']")
  expect_false(inherits(postgame_panel, "xml_missing"))
  if (!inherits(postgame_panel, "xml_missing")) {
    postgame_tbl <- xml2::xml_find_first(postgame_panel, ".//table[@id='postgame-summary-table']")
    expect_false(inherits(postgame_tbl, "xml_missing"))
  }
})

test_that("EV consistency: displayed EV recomputes from displayed probabilities and odds", {
  fx <- .read_latest_html_fixture()
  doc <- fx$doc
  mm <- .metadata_map(doc)
  player_rows_meta <- suppressWarnings(as.integer(unlist(mm["Player props rows"]) %||% NA_character_))
  team_rows_meta <- suppressWarnings(as.integer(unlist(mm["Team markets rows"]) %||% NA_character_))
  player_table_required <- is.finite(player_rows_meta) && player_rows_meta > 0L
  team_table_required <- is.finite(team_rows_meta) && team_rows_meta > 0L

  check_ev_table <- function(table_id, prob_header, odds_header, ev_header, required = TRUE) {
    tbl <- .table_by_id(doc, table_id)
    if (inherits(tbl, "xml_missing")) {
      if (isTRUE(required)) {
        expect_false(TRUE, info = sprintf("%s table present", table_id))
      }
      return(invisible(NULL))
    }
    p_idx <- .table_header_index(tbl, prob_header)
    o_idx <- .table_header_index(tbl, odds_header)
    e_idx <- .table_header_index(tbl, ev_header)
    expect_false(is.na(p_idx), info = sprintf("%s missing %s", table_id, prob_header))
    expect_false(is.na(o_idx), info = sprintf("%s missing %s", table_id, odds_header))
    expect_false(is.na(e_idx), info = sprintf("%s missing %s", table_id, ev_header))
    if (is.na(p_idx) || is.na(o_idx) || is.na(e_idx)) return(invisible(NULL))

    p <- .parse_num(.table_col_sort(tbl, p_idx))
    o <- .parse_num(.table_col_sort(tbl, o_idx))
    ev <- .parse_num(.table_col_sort(tbl, e_idx))
    calc <- .ev_units_from_american(p, o)
    ok <- is.finite(p) & is.finite(o) & is.finite(ev) & is.finite(calc)
    expect_true(any(ok), info = sprintf("%s has recomputable EV rows for %s", table_id, ev_header))
    if (any(ok)) {
      ## Sprint 33: EV and edge are clamped, so recomputed values may differ.
      ## Clamp both calc and ev before comparing.
      .max_ev <- if (exists("MAX_DISPLAY_EV")) MAX_DISPLAY_EV else 0.12
      calc_clamped <- pmin(pmax(calc, -.max_ev), .max_ev)
      ev_clamped <- pmin(pmax(ev, -.max_ev), .max_ev)
      max_abs <- max(abs(calc_clamped[ok] - ev_clamped[ok]))
      expect_true(max_abs <= 1e-6, info = sprintf("%s %s max_abs_err=%.12f", table_id, ev_header, max_abs))
    }
  }

  check_ev_table("best-recs-table", "Model Prob", "Odds", "EV", required = FALSE)
  check_ev_table("team-markets-table", "Blended", "Odds", "EV", required = team_table_required)
  check_ev_table("player-props-table", "Model P(Over)", "Over Odds", "EV Over", required = player_table_required)
  check_ev_table("player-props-table", "Model P(Under)", "Under Odds", "EV Under", required = player_table_required)
})

test_that("Freshness summary matches row-level flags and missing timestamps imply stale", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  doc <- fx$doc
  freshness_rows <- .freshness_row_map(doc)
  expect_true(length(freshness_rows) >= 1)
  mm <- .metadata_map(doc)
  player_rows_meta <- suppressWarnings(as.integer(unlist(mm["Player props rows"]) %||% NA_character_))
  team_rows_meta <- suppressWarnings(as.integer(unlist(mm["Team markets rows"]) %||% NA_character_))

  check_domain <- function(source_label, table_id, required = TRUE) {
    tbl <- .table_by_id(doc, table_id)
    fr <- freshness_rows[[source_label]]
    if (inherits(tbl, "xml_missing") || is.null(fr)) {
      if (isTRUE(required)) {
        expect_false(inherits(tbl, "xml_missing"), info = sprintf("%s table present", table_id))
        expect_false(is.null(fr), info = sprintf("freshness row exists for %s", source_label))
      }
      return(invisible(NULL))
    }
    req_fresh_cols <- c(
      "Rows With Timestamp", "Rows Total", "Stale Rows", "Timestamp Missing Rows",
      "Min Age (Min)", "Median Age (Min)", "Max Age (Min)",
      "Mean Feed Age (Min)", "Median Feed Age (Min)", "P90 Feed Age (Min)",
      "Mean Pipeline Latency (Min)", "Median Pipeline Latency (Min)", "P90 Pipeline Latency (Min)"
    )
    expect_true(all(req_fresh_cols %in% names(fr)), info = sprintf("freshness row columns present for %s", source_label))
    if (!all(req_fresh_cols %in% names(fr))) return(invisible(NULL))

    updated_idx <- .table_header_index(tbl, "Updated (UTC)")
    stale_idx <- .table_header_index(tbl, "Stale?")
    missing_idx <- .table_header_index(tbl, "Timestamp Missing")
    age_idx <- .table_header_index(tbl, "Feed Age (Min)")
    lat_idx <- .table_header_index(tbl, "Pipeline Latency (Min)")
    expect_false(any(is.na(c(updated_idx, stale_idx, missing_idx, age_idx, lat_idx))), info = sprintf("%s has freshness split columns", table_id))
    if (any(is.na(c(updated_idx, stale_idx, missing_idx, age_idx, lat_idx)))) return(invisible(NULL))

    updated <- .table_col_text(tbl, updated_idx)
    stale <- .parse_bool_tf(.table_col_sort(tbl, stale_idx))
    ts_missing <- .parse_bool_tf(.table_col_sort(tbl, missing_idx))
    age <- .parse_num(.table_col_sort(tbl, age_idx))
    lat <- .parse_num(.table_col_sort(tbl, lat_idx))

    missing_from_updated <- is.na(updated) | updated == "" | tolower(updated) %in% c("missing", "na", "null")
    missing_combined <- (ts_missing %in% TRUE) | missing_from_updated
    expect_false(any(missing_combined & !(stale %in% TRUE)), info = sprintf("%s missing timestamp rows must be stale", table_id))

    rows_total <- length(updated)
    rows_with_ts <- sum(!missing_combined, na.rm = TRUE)
    stale_rows <- sum(stale %in% TRUE, na.rm = TRUE)
    ts_missing_rows <- sum(missing_combined, na.rm = TRUE)

    expect_equal(rows_total, as.integer(.parse_num(fr[["Rows Total"]]$sort)))
    expect_equal(rows_with_ts, as.integer(.parse_num(fr[["Rows With Timestamp"]]$sort)))
    expect_equal(stale_rows, as.integer(.parse_num(fr[["Stale Rows"]]$sort)))
    expect_equal(ts_missing_rows, as.integer(.parse_num(fr[["Timestamp Missing Rows"]]$sort)))

    age_valid <- age[!missing_combined & is.finite(age)]
    if (length(age_valid) > 0) {
      expect_equal(min(age_valid), .parse_num(fr[["Min Age (Min)"]]$sort), tolerance = 1e-6)
      expect_equal(stats::median(age_valid), .parse_num(fr[["Median Age (Min)"]]$sort), tolerance = 1e-6)
      expect_equal(max(age_valid), .parse_num(fr[["Max Age (Min)"]]$sort), tolerance = 1e-6)
      expect_equal(mean(age_valid), .parse_num(fr[["Mean Feed Age (Min)"]]$sort), tolerance = 1e-6)
      expect_equal(stats::median(age_valid), .parse_num(fr[["Median Feed Age (Min)"]]$sort), tolerance = 1e-6)
      expect_equal(as.numeric(stats::quantile(age_valid, probs = 0.9, names = FALSE, na.rm = TRUE)), .parse_num(fr[["P90 Feed Age (Min)"]]$sort), tolerance = 1e-6)
    }

    lat_valid <- lat[is.finite(lat)]
    if (length(lat_valid) > 0) {
      expect_equal(mean(lat_valid), .parse_num(fr[["Mean Pipeline Latency (Min)"]]$sort), tolerance = 1e-6)
      expect_equal(stats::median(lat_valid), .parse_num(fr[["Median Pipeline Latency (Min)"]]$sort), tolerance = 1e-6)
      expect_equal(as.numeric(stats::quantile(lat_valid, probs = 0.9, names = FALSE, na.rm = TRUE)), .parse_num(fr[["P90 Pipeline Latency (Min)"]]$sort), tolerance = 1e-6)
    }
  }

  check_domain("Player props", "player-props-table", required = is.finite(player_rows_meta) && player_rows_meta > 0L)
  check_domain("Team markets", "team-markets-table", required = is.finite(team_rows_meta) && team_rows_meta > 0L)
})

test_that("Data Quality exposes line timing and runtime telemetry", {
  .skip_if_latest_html_older_than_sources(source_paths = c("NBAmarket.R", "run_day.R", "R/pregame_line_timing.R"))
  fx <- .read_latest_html_fixture()
  doc <- fx$doc
  mm <- .metadata_map(doc)

  expect_true("Line timing mode" %in% names(mm))
  expect_true("Line repricer rows (updated/attempted)" %in% names(mm))
  expect_true("Lines fetched UTC" %in% names(mm))
  expect_true("Lines refetched UTC" %in% names(mm))

  expect_true(grepl("Line Movement Summary", fx$html, fixed = TRUE))
  expect_true(grepl("Runtime Stage Timings", fx$html, fixed = TRUE))
})

test_that("Run metadata has a single Run timestamp row and no duplicate metric labels", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  tbl <- .table_by_id(fx$doc, "metadata-table")
  expect_false(inherits(tbl, "xml_missing"))
  hdrs <- .table_headers(tbl)
  metric_idx <- match("Metric", hdrs)
  expect_false(is.na(metric_idx))
  metrics <- .table_col_text(tbl, metric_idx)
  expect_equal(sum(metrics == "Run timestamp", na.rm = TRUE), 1L)
  dup_metrics <- names(which(table(metrics) > 1L))
  expect_true(length(dup_metrics) == 0L, info = paste(dup_metrics, collapse = ", "))
})

test_that("Numeric columns never emit empty data-sort and use NA sentinel instead", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  tables <- .all_data_tables(fx$doc)
  for (tbl in tables) {
    table_id <- xml2::xml_attr(tbl, "id") %||% ""
    th_nodes <- xml2::xml_find_all(tbl, ".//thead/tr[1]/th")
    types <- xml2::xml_attr(th_nodes, "data-type") %||% ""
    num_idx <- which(types == "num")
    if (length(num_idx) == 0) next
    rows <- .table_rows(tbl)
    for (r_i in seq_along(rows)) {
      cells <- rows[[r_i]]
      for (c_i in num_idx) {
        if (length(cells) < c_i) next
        ds <- xml2::xml_attr(cells[[c_i]], "data-sort")
        expect_false(identical(ds, ""), info = sprintf("table=%s row=%d col=%d empty numeric data-sort", table_id, r_i, c_i))
      }
    }
  }
})

test_that("P-values are displayed professionally (not literal 0 for tiny values)", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  p_tables <- c("stats-anova-table", "stats-ttest-table", "postgame-paired-table")
  for (tid in p_tables) {
    tbl <- .table_by_id(fx$doc, tid)
    if (inherits(tbl, "xml_missing")) next
    hdrs <- .table_headers(tbl)
    p_idx <- which(grepl("p", hdrs, ignore.case = TRUE) & grepl("(val|p$)", hdrs, ignore.case = TRUE))
    for (idx in p_idx) {
      rows <- .table_rows(tbl)
      for (cells in rows) {
        if (length(cells) < idx) next
        ds <- xml2::xml_attr(cells[[idx]], "data-sort") %||% NA_character_
        txt <- trimws(xml2::xml_text(cells[[idx]]))
        num <- suppressWarnings(as.numeric(ds))
        if (is.finite(num) && num > 0 && num < 1e-8) {
          expect_false(identical(txt, "0"), info = sprintf("table=%s p-value display should not be literal 0", tid))
        }
      }
    }
  }
})

test_that("Overall Accuracy daily trend includes profit/loss columns with cumulative consistency", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  tbl <- .table_by_id(fx$doc, "cum-trend-table")
  skip_if(inherits(tbl, "xml_missing"), "Cumulative trend table not present in latest HTML")

  req <- c("Total Units Wagered", "Profit (U)", "Profit $", "Cumulative Profit $", "Cumulative ROI")
  hdrs <- .table_headers(tbl)
  expect_true(all(req %in% hdrs), info = paste(setdiff(req, hdrs), collapse = ", "))
  if (!all(req %in% hdrs)) return(invisible(NULL))

  profit_idx <- .table_header_index(tbl, "Profit $")
  cum_profit_idx <- .table_header_index(tbl, "Cumulative Profit $")
  profit <- .parse_num(.table_col_sort(tbl, profit_idx))
  cum_profit <- .parse_num(.table_col_sort(tbl, cum_profit_idx))
  ok <- is.finite(cum_profit)
  if (sum(ok) >= 1L) {
    expect_equal(tail(cum_profit[ok], 1L), sum(profit[is.finite(profit)], na.rm = TRUE), tolerance = 1e-6)
  }
})

test_that("Overall Accuracy exposes evaluation freshness stamp and metadata rows", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  postgame_panel <- xml2::xml_find_first(fx$doc, "//section[@id='postgame-accuracy']")
  expect_false(inherits(postgame_panel, "xml_missing"))
  if (!inherits(postgame_panel, "xml_missing")) {
    panel_html <- as.character(postgame_panel)
    expect_true(grepl("Evaluation refresh:", panel_html, fixed = TRUE))
  }

  mm <- .metadata_map(fx$doc)
  expect_true("Evaluation refreshed UTC" %in% names(mm))
  expect_true("Evaluation window" %in% names(mm))
  expect_true("Evaluation latest resolved archive date" %in% names(mm))
})

test_that("Latest HTML includes pregame side-balance and team normalization diagnostics when tables are present", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  html <- fx$html
  prop_rows_val <- .find_kpi_value(fx$doc, "Player Props")
  prop_rows_n <- suppressWarnings(as.integer(prop_rows_val))
  if (is.finite(prop_rows_n) && prop_rows_n > 0) {
    expect_true(grepl("Pregame Side Balance Monitor", html, fixed = TRUE))
  }

  has_team_rows <- .find_kpi_value(fx$doc, "Team Markets")
  team_rows_n <- suppressWarnings(as.integer(has_team_rows))
  if (is.finite(team_rows_n) && team_rows_n > 0) {
    expect_true(grepl("Team Minutes Normalization Diagnostic", html, fixed = TRUE))
  }

  md <- .metadata_map(fx$doc)
  expect_true("Late Active-Slate Prop Refresh" %in% names(md))
})

test_that("Latest HTML contains no warning-classified quality notes or embedded error markers", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  expect_false(grepl("\\[WARNING\\]", fx$html, fixed = FALSE))
  expect_false(grepl("Report generation failed:", fx$html, fixed = TRUE))
  expect_false(grepl("render_nba_latest_html: results payload is NULL", fx$html, fixed = TRUE))
})

test_that("Publish state and execution indicator match pipeline publish_policy output", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  skip_if_not(file.exists(.latest_results_rds_path()), sprintf("Missing pipeline state output at %s", .latest_results_rds_path()))
  results_payload <- readRDS(.latest_results_rds_path())
  pp <- results_payload$publish_policy
  expect_true(is.list(pp))
  expect_true(!is.null(pp$state))
  expect_true(!is.null(pp$execution_enabled))

  expected_state <- as.character(pp$state)
  expected_exec <- isTRUE(pp$execution_enabled)
  expected_exec_txt <- if (expected_exec) "yes" else "no"
  expected_exec_kpi <- if (expected_exec) "ON" else "OFF"

  md <- .metadata_map(fx$doc)
  expect_true("Publish state" %in% names(md))
  expect_true("Execution enabled" %in% names(md))
  expect_match(as.character(md[["Publish state"]]), paste0("^State\\s+", expected_state, "\\b"))
  expect_equal(as.character(md[["Execution enabled"]]), expected_exec_txt)

  publish_kpi <- .find_kpi_value(fx$doc, "Publish")
  publish_kpi_norm <- gsub("^State\\s+", "", as.character(publish_kpi), ignore.case = TRUE)
  expect_equal(publish_kpi_norm, expected_state)
  expect_equal(.find_kpi_value(fx$doc, "Execution"), expected_exec_kpi)

  if (isTRUE(expected_exec)) {
    expect_equal(expected_state, "A")
    gate_reasons <- as.character(pp$execution_gate_reasons %||% character())
    expect_length(gate_reasons, 0)
  }
})

## =============================================================================
## HTML Single-Artifact Structural Invariants
## =============================================================================

test_that("HTML is a single-document artifact (no multi-run concatenation)", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  html <- fx$html

  doctype_count <- length(gregexpr("<!DOCTYPE", html, ignore.case = TRUE)[[1]])
  expect_equal(doctype_count, 1L, info = "Exactly one <!DOCTYPE> declaration")

  html_open_count <- length(gregexpr("<html[^>]*>", html, ignore.case = TRUE)[[1]])
  expect_equal(html_open_count, 1L, info = "Exactly one <html> open tag")

  body_open_count <- length(gregexpr("<body[^>]*>", html, ignore.case = TRUE)[[1]])
  expect_equal(body_open_count, 1L, info = "Exactly one <body> open tag")
})

test_that("Tab navigation has no duplicate panels", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()

  nav_nodes <- xml2::xml_find_all(fx$doc, "//nav[contains(@class, 'tabs')]")
  expect_true(length(nav_nodes) <= 1L,
              info = "At most one <nav class='tabs'> element")

  tab_buttons <- xml2::xml_find_all(fx$doc, "//button[contains(@class, 'tab')][@data-panel]")
  panel_ids <- xml2::xml_attr(tab_buttons, "data-panel")
  panel_ids <- panel_ids[!is.na(panel_ids) & nzchar(panel_ids)]
  expect_equal(length(panel_ids), length(unique(panel_ids)),
               info = sprintf("Duplicate tab data-panel values: %s",
                              paste(panel_ids[duplicated(panel_ids)], collapse = ", ")))

  for (pid in unique(panel_ids)) {
    section <- xml2::xml_find_first(fx$doc, sprintf("//section[@id='%s']", pid))
    expect_false(inherits(section, "xml_missing"),
                 info = sprintf("Tab data-panel='%s' has no matching <section id='%s'>", pid, pid))
  }
})

## =============================================================================
## UX Modernization CSS checks (Workstream C)
## =============================================================================

test_that("Publish state badge has colored CSS class in rendered HTML", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  expect_true(
    grepl("state-badge", fx$html, fixed = TRUE),
    info = "Expected 'state-badge' CSS class in latest HTML"
  )
  has_state <- grepl("state-A", fx$html, fixed = TRUE) ||
    grepl("state-B", fx$html, fixed = TRUE) ||
    grepl("state-C", fx$html, fixed = TRUE)
  expect_true(has_state,
    info = "Expected at least one of state-A/B/C class in latest HTML")
})

test_that("Tables have zebra-striping CSS rule", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  expect_true(grepl("nth-child", fx$html, fixed = TRUE),
    info = "Expected zebra-striping nth-child CSS in latest HTML")
})

test_that("CSS includes ev-pos highlight rule", {
  .skip_if_latest_html_older_than_sources()
  fx <- .read_latest_html_fixture()
  expect_true(grepl("ev-pos", fx$html, fixed = TRUE),
    info = "Expected ev-pos CSS class in latest HTML for positive EV row highlights")
})
