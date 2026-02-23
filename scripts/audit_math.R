#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(tibble)
  library(dplyr)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

.arg_value <- function(name, default = NULL) {
  prefix <- paste0("--", name, "=")
  hit <- grep(paste0("^", prefix), commandArgs(trailingOnly = TRUE), value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^", prefix), "", hit[[1]])
}

.load_if_exists <- function(path) {
  if (file.exists(path)) {
    tryCatch(source(path), error = function(e) NULL)
  }
  invisible(NULL)
}

project_root <- normalizePath(getwd(), winslash = "/", mustWork = FALSE)
if (!file.exists(file.path(project_root, "config.R"))) {
  parent <- normalizePath(file.path(project_root, ".."), winslash = "/", mustWork = FALSE)
  if (file.exists(file.path(parent, "config.R"))) {
    project_root <- parent
  }
}
.load_if_exists(file.path(project_root, "config.R"))
.load_if_exists(file.path(project_root, "R", "nba_utils.R"))

html_path <- .arg_value("html", file.path("output", "nba_latest.html"))
snapshot_path_arg <- .arg_value("snapshot", NULL)
snapshot_candidates <- unique(c(
  snapshot_path_arg,
  file.path(dirname(html_path), "latest_snapshot.rds"),
  file.path("output", "latest_snapshot.rds")
))
snapshot_path <- snapshot_candidates[file.exists(snapshot_candidates)][1] %||% NA_character_

checks <- tibble(check = character(), status = character(), severity = character(), detail = character())
.add_check <- function(name, pass, detail = "", severity = "critical") {
  checks <<- bind_rows(
    checks,
    tibble(
      check = as.character(name),
      status = if (isTRUE(pass)) "PASS" else "FAIL",
      severity = as.character(severity),
      detail = as.character(detail %||% "")
    )
  )
}

.odds_to_prob <- function(x) {
  if (exists("odds_to_implied_probability", mode = "function")) {
    return(suppressWarnings(as.numeric(odds_to_implied_probability(x))))
  }
  v <- suppressWarnings(as.numeric(x))
  out <- rep(NA_real_, length(v))
  pos <- !is.na(v) & v > 0
  neg <- !is.na(v) & v < 0
  out[pos] <- 100 / (v[pos] + 100)
  out[neg] <- abs(v[neg]) / (abs(v[neg]) + 100)
  out
}

.check_market_prob_vs_odds <- function(df, group_cols, label) {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) {
    .add_check(paste0(label, "_market_prob_vs_odds"), TRUE, "no rows")
    return(invisible(NULL))
  }
  if (!all(c("odds", "market_prob") %in% names(df))) {
    .add_check(paste0(label, "_market_prob_vs_odds"), TRUE, "missing odds/market_prob")
    return(invisible(NULL))
  }

  work <- as_tibble(df) %>%
    mutate(
      odds = suppressWarnings(as.numeric(odds)),
      market_prob = suppressWarnings(as.numeric(market_prob)),
      .imp = .odds_to_prob(odds)
    )

  bad_sign <- sum(!is.na(work$odds) & work$odds >= 100 & !is.na(work$market_prob) & work$market_prob > 0.5, na.rm = TRUE)
  pair_bad <- 0L
  gcols <- intersect(group_cols, names(work))
  if ("side" %in% names(work) && length(gcols) > 0) {
    pair <- work %>%
      mutate(side = tolower(as.character(side))) %>%
      group_by(across(all_of(gcols))) %>%
      mutate(
        .n_side = dplyr::n_distinct(side[!is.na(side)]),
        .sum_imp = sum(.imp, na.rm = TRUE),
        .exp_mkt = ifelse(.sum_imp > 0, .imp / .sum_imp, NA_real_)
      ) %>%
      ungroup()
    pair_bad <- sum(
      pair$.n_side >= 2 &
        !is.na(pair$.exp_mkt) &
        !is.na(pair$market_prob) &
        abs(pair$market_prob - pair$.exp_mkt) > 0.03,
      na.rm = TRUE
    )
  }

  total_bad <- as.integer(bad_sign + pair_bad)
  .add_check(
    paste0(label, "_market_prob_vs_odds"),
    total_bad == 0L,
    sprintf("bad_sign=%d pair_bad=%d", as.integer(bad_sign), as.integer(pair_bad))
  )
}

if (is.na(snapshot_path)) {
  .add_check("snapshot_present", FALSE, "Could not locate latest_snapshot.rds")
} else {
  snap <- tryCatch(readRDS(snapshot_path), error = function(e) NULL)
  if (is.null(snap)) {
    .add_check("snapshot_load", FALSE, sprintf("Failed to read snapshot: %s", snapshot_path))
  } else {
    props <- as_tibble(snap$props$rows %||% tibble())
    teams <- as_tibble(snap$teams$rows %||% tibble())
    live <- as_tibble(snap$live$rows %||% tibble())

    .check_market_prob_vs_odds(
      props,
      c("matchup", "player_name", "stat_type", "line", "bookmaker"),
      "props"
    )
    .check_market_prob_vs_odds(
      teams,
      c("matchup", "market_type", "line", "bookmaker"),
      "teams"
    )
    .check_market_prob_vs_odds(
      live,
      c("matchup", "market_type", "player_name", "stat_type", "line", "bookmaker"),
      "live"
    )

    for (nm in c("props", "teams", "live")) {
      df <- switch(
        nm,
        props = props,
        teams = teams,
        live = live,
        tibble()
      )
      if (!all(c("market_prob", "model_prob") %in% names(df)) || nrow(df) == 0) {
        .add_check(paste0(nm, "_prob_bounds"), TRUE, "no rows or missing probability columns")
      } else {
        mkt <- suppressWarnings(as.numeric(df$market_prob))
        mdl <- suppressWarnings(as.numeric(df$model_prob))
        bad <- sum(!is.na(mkt) & (mkt < 0 | mkt > 1), na.rm = TRUE) +
          sum(!is.na(mdl) & (mdl < 0 | mdl > 1), na.rm = TRUE)
        .add_check(paste0(nm, "_prob_bounds"), bad == 0L, sprintf("bad_cells=%d", bad))
      }
    }

    for (nm in c("props", "teams", "live")) {
      df <- switch(
        nm,
        props = props,
        teams = teams,
        live = live,
        tibble()
      )
      if (!all(c("last_update_utc", "is_stale") %in% names(df)) || nrow(df) == 0) {
        .add_check(paste0(nm, "_freshness_coherence"), TRUE, "no rows or missing freshness columns")
      } else {
        lu <- as.character(df$last_update_utc %||% "")
        st <- as.logical(df$is_stale)
        parseable <- !is.na(suppressWarnings(as.POSIXct(
          lu,
          tz = "UTC",
          tryFormats = c("%Y-%m-%dT%H:%M:%OSZ", "%Y-%m-%dT%H:%M:%S%z", "%Y-%m-%d %H:%M:%S")
        )))
        bad <- sum((!is.na(st) & !st) & !parseable, na.rm = TRUE)
        .add_check(paste0(nm, "_freshness_coherence"), bad == 0L, sprintf("bad_rows=%d", bad))
      }
    }
  }
}

if (!file.exists(html_path)) {
  .add_check("html_present", FALSE, sprintf("Missing HTML file: %s", html_path))
} else {
  html <- paste(readLines(html_path, warn = FALSE), collapse = "\n")
  na_headers <- grepl("<th[^>]*>\\s*NA\\s*</th>", html, perl = TRUE) || grepl(">NA</th>", html, fixed = TRUE)
  .add_check("html_no_na_headers", !isTRUE(na_headers), "NA column header detected in rendered HTML")
}

cat("\n=== Math Audit ===\n")
print(checks, n = nrow(checks))

critical_fail <- checks %>% filter(severity == "critical", status == "FAIL")
if (nrow(critical_fail) > 0) {
  cat(sprintf("\nCRITICAL FAILURES: %d\n", nrow(critical_fail)))
  quit(status = 1L)
}

cat("\nMath audit passed (no critical failures).\n")
quit(status = 0L)
