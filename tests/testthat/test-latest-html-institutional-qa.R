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
      max_abs <- max(abs(calc[ok] - ev[ok]))
      expect_true(max_abs <= 1e-6, info = sprintf("%s %s max_abs_err=%.12f", table_id, ev_header, max_abs))
    }
  }

  check_ev_table("best-recs-table", "Model Prob", "Odds", "EV", required = FALSE)
  check_ev_table("team-markets-table", "Blended", "Odds", "EV", required = FALSE)
  check_ev_table("player-props-table", "Model P(Over)", "Over Odds", "EV Over")
  check_ev_table("player-props-table", "Model P(Under)", "Under Odds", "EV Under")
})

test_that("Freshness summary matches row-level flags and missing timestamps imply stale", {
  fx <- .read_latest_html_fixture()
  doc <- fx$doc
  freshness_rows <- .freshness_row_map(doc)
  expect_true(length(freshness_rows) >= 1)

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
    req_fresh_cols <- c("Rows With Timestamp", "Rows Total", "Stale Rows", "Timestamp Missing Rows", "Min Age (Min)", "Median Age (Min)", "Max Age (Min)")
    expect_true(all(req_fresh_cols %in% names(fr)), info = sprintf("freshness row columns present for %s", source_label))
    if (!all(req_fresh_cols %in% names(fr))) return(invisible(NULL))

    updated_idx <- .table_header_index(tbl, "Updated (UTC)")
    stale_idx <- .table_header_index(tbl, "Stale?")
    missing_idx <- .table_header_index(tbl, "Timestamp Missing")
    age_idx <- .table_header_index(tbl, "Age (Min)")
    expect_false(any(is.na(c(updated_idx, stale_idx, missing_idx, age_idx))), info = sprintf("%s has freshness columns", table_id))
    if (any(is.na(c(updated_idx, stale_idx, missing_idx, age_idx)))) return(invisible(NULL))

    updated <- .table_col_text(tbl, updated_idx)
    stale <- .parse_bool_tf(.table_col_sort(tbl, stale_idx))
    ts_missing <- .parse_bool_tf(.table_col_sort(tbl, missing_idx))
    age <- .parse_num(.table_col_sort(tbl, age_idx))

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
    }
  }

  check_domain("Player props", "player-props-table")
  check_domain("Team markets", "team-markets-table", required = FALSE)
})

test_that("Publish state and execution indicator match pipeline publish_policy output", {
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

  expect_equal(.find_kpi_value(fx$doc, "Publish"), expected_state)
  expect_equal(.find_kpi_value(fx$doc, "Execution"), expected_exec_kpi)

  if (isTRUE(expected_exec)) {
    expect_equal(expected_state, "A")
    gate_reasons <- as.character(pp$execution_gate_reasons %||% character())
    expect_length(gate_reasons, 0)
  }
})
