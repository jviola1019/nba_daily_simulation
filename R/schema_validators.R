## =============================================================================
## Canonical Schema Validators (Sprint 15 — Track 4)
## =============================================================================
##
## Implements `validate_*` entry points referenced by docs/schemas/*.md.
## Each validator returns a list with:
##   $ok        : logical(1)
##   $failures  : character() — list of invariants that failed, each a short key
##   $detail    : tibble() or list with per-row / per-field diagnostics
##
## The validators are deliberately *non-throwing* by default. Call them from
## tests with `strict = TRUE` (below) to raise a hard error when any invariant
## fails.
##
## Fields listed in docs/schemas/*.md are the *minimum* contract; validators
## tolerate additional columns (preservation rule from the Sprint 15 plan —
## no existing logic deleted unless a regression proves it harmful).
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

.schema_require_cols <- function(df, cols) {
  missing_cols <- setdiff(cols, names(df))
  list(ok = length(missing_cols) == 0L, missing = missing_cols)
}

.schema_is_prob <- function(x) {
  x <- suppressWarnings(as.numeric(x))
  is.finite(x) & x >= 0 & x <= 1
}

.schema_is_parseable_utc <- function(x) {
  if (exists("nba_is_parseable_utc", mode = "function")) {
    vapply(as.character(x), function(v) isTRUE(nba_is_parseable_utc(v)),
           logical(1))
  } else {
    ## Fallback (tests can load this file standalone).
    !is.na(suppressWarnings(as.POSIXct(x, tz = "UTC",
                                       tryFormats = c("%Y-%m-%dT%H:%M:%SZ",
                                                      "%Y-%m-%dT%H:%M:%OSZ",
                                                      "%Y-%m-%d %H:%M:%S"))))
  }
}

.schema_result <- function(ok, failures = character(), detail = list()) {
  list(ok = isTRUE(ok), failures = as.character(failures), detail = detail)
}

validate_sgp_row <- function(row, strict = FALSE) {
  df <- as.data.frame(row %||% data.frame())
  failures <- character()
  required <- c("legs", "naive_independent_prob", "joint_prob", "book_implied_prob", "edge_vs_book")
  missing <- setdiff(required, names(df))
  if (length(missing) > 0L) failures <- c(failures, paste0("missing_col_", missing))
  for (nm in intersect(c("naive_independent_prob", "joint_prob", "book_implied_prob"), names(df))) {
    vals <- suppressWarnings(as.numeric(df[[nm]]))
    if (any(!is.na(vals) & (vals < 0 | vals > 1), na.rm = TRUE)) {
      failures <- c(failures, paste0(nm, "_out_of_bounds"))
    }
  }
  ok <- length(failures) == 0L
  res <- .schema_result(ok, failures, list())
  if (!ok && strict) stop(sprintf("validate_sgp_row: %s", paste(failures, collapse = ",")))
  res
}

validate_clv_row <- function(row, strict = FALSE) {
  df <- as.data.frame(row %||% data.frame())
  failures <- character()
  required <- c("cycle_id", "rec_id", "event_id", "stat", "side", "line",
                "model_prob", "closing_fair_prob", "clv_bps")
  missing <- setdiff(required, names(df))
  if (length(missing) > 0L) failures <- c(failures, paste0("missing_col_", missing))
  if ("model_prob" %in% names(df)) {
    p <- suppressWarnings(as.numeric(df$model_prob))
    if (any(!is.na(p) & (p < 0 | p > 1), na.rm = TRUE)) failures <- c(failures, "model_prob_out_of_bounds")
  }
  ok <- length(failures) == 0L
  res <- .schema_result(ok, failures, list())
  if (!ok && strict) stop(sprintf("validate_clv_row: %s", paste(failures, collapse = ",")))
  res
}

validate_late_news_meta <- function(meta, strict = FALSE) {
  meta <- meta %||% list()
  failures <- character()
  expected <- c("late_news_refresh_reason", "late_news_flip_events",
                "usage_reallocation_applied", "minutes_to_tipoff_utc")
  missing <- setdiff(expected, names(meta))
  if (length(missing) > 0L) failures <- c(failures, paste0("missing_meta_", missing))
  ok <- length(failures) == 0L
  res <- .schema_result(ok, failures, list())
  if (!ok && strict) stop(sprintf("validate_late_news_meta: %s", paste(failures, collapse = ",")))
  res
}

## ---------------------------------------------------------------------------
## prop_line.md
## ---------------------------------------------------------------------------
validate_prop_line_rows <- function(df, strict = FALSE) {
  if (!is.data.frame(df)) {
    res <- .schema_result(FALSE, "not_a_data_frame")
    if (strict) stop("validate_prop_line_rows: df is not a data.frame")
    return(res)
  }

  ## Accept both `stat_type` and `stat` — the live pipeline uses `stat`,
  ## Sprint 15 canonicalizes to `stat_type`; either counts as present.
  required <- c("event_id", "player", "side", "line",
                "bookmaker", "source", "line_timestamp_utc")
  rc <- .schema_require_cols(df, required)
  stat_ok <- any(c("stat", "stat_type") %in% names(df))
  odds_ok <- any(c("odds_american", "odds") %in% names(df))
  failures <- character()
  if (!rc$ok) failures <- c(failures, paste0("missing_col_", rc$missing))
  if (!stat_ok) failures <- c(failures, "missing_col_stat_or_stat_type")
  if (!odds_ok) failures <- c(failures, "missing_col_odds_or_odds_american")

  if (length(failures) > 0) {
    res <- .schema_result(FALSE, failures, list(missing = c(rc$missing,
      if (!stat_ok) "stat/stat_type", if (!odds_ok) "odds/odds_american")))
    if (strict) stop(sprintf("validate_prop_line_rows: %s",
                             paste(failures, collapse = ",")))
    return(res)
  }

  stat_col <- if ("stat_type" %in% names(df)) "stat_type" else "stat"
  stats_vec <- tolower(as.character(df[[stat_col]]))
  canon_stats <- c("points", "rebounds", "assists", "pra")
  bad_stat <- !is.na(stats_vec) & !(stats_vec %in% canon_stats)
  bad_side <- !tolower(as.character(df$side)) %in% c("over", "under")
  bad_line <- !is.finite(suppressWarnings(as.numeric(df$line)))
  bad_ts <- !.schema_is_parseable_utc(df$line_timestamp_utc)

  per_row_failures <- tibble(
    row = seq_len(nrow(df)),
    bad_stat = bad_stat,
    bad_side = bad_side,
    bad_line = bad_line,
    bad_ts = bad_ts
  )
  per_row_failures <- per_row_failures[
    per_row_failures$bad_stat | per_row_failures$bad_side |
    per_row_failures$bad_line | per_row_failures$bad_ts, , drop = FALSE]

  ok <- nrow(per_row_failures) == 0L
  if (!ok) failures <- c(failures, "row_level_violations")
  res <- .schema_result(ok, failures, list(per_row_failures = per_row_failures))
  if (!ok && strict) stop(sprintf("validate_prop_line_rows: %d rows fail invariants",
                                  nrow(per_row_failures)))
  res
}

## ---------------------------------------------------------------------------
## pricing_output.md
## ---------------------------------------------------------------------------
validate_pricing_output_rows <- function(df, strict = FALSE) {
  if (!is.data.frame(df)) {
    res <- .schema_result(FALSE, "not_a_data_frame")
    if (strict) stop("validate_pricing_output_rows: df is not a data.frame")
    return(res)
  }
  ## Minimum required fields: the pricing block. Upstream prop_line fields
  ## are validated by the prop_line validator.
  required <- c("model_prob", "market_prob")
  rc <- .schema_require_cols(df, required)
  failures <- character()
  if (!rc$ok) failures <- c(failures, paste0("missing_col_", rc$missing))

  edge_col <- if ("clamped_edge" %in% names(df)) "clamped_edge" else "edge"
  if (!edge_col %in% names(df)) failures <- c(failures, "missing_col_edge_or_clamped_edge")

  bad_model <- !.schema_is_prob(df$model_prob)
  bad_market <- !.schema_is_prob(df$market_prob)
  clamped <- suppressWarnings(as.numeric(df[[edge_col]]))
  max_edge <- if (exists("MAX_PROP_EDGE")) as.numeric(MAX_PROP_EDGE) else 0.08
  bad_clamp <- is.finite(clamped) & abs(clamped) > (max_edge + 1e-9)

  if ("raw_edge" %in% names(df)) {
    raw <- suppressWarnings(as.numeric(df$raw_edge))
    bad_raw_clamp_sign <- is.finite(raw) & is.finite(clamped) & raw != 0 &
      clamped != 0 & sign(raw) != sign(clamped)
  } else {
    bad_raw_clamp_sign <- rep(FALSE, nrow(df))
  }

  per_row <- tibble(
    row = seq_len(nrow(df)),
    bad_model_prob = bad_model,
    bad_market_prob = bad_market,
    bad_clamp = bad_clamp,
    bad_raw_vs_clamp_sign = bad_raw_clamp_sign
  )
  per_row <- per_row[per_row$bad_model_prob | per_row$bad_market_prob |
                       per_row$bad_clamp | per_row$bad_raw_vs_clamp_sign,
                     , drop = FALSE]

  ok <- length(failures) == 0L && nrow(per_row) == 0L
  if (nrow(per_row) > 0L) failures <- c(failures, "row_level_violations")
  res <- .schema_result(ok, failures, list(per_row_failures = per_row))
  if (!ok && strict) stop(sprintf("validate_pricing_output_rows: failures=%s rows=%d",
                                  paste(failures, collapse = ","),
                                  nrow(per_row)))
  res
}

## ---------------------------------------------------------------------------
## recommendation.md
## ---------------------------------------------------------------------------
validate_recommendation_rows <- function(df, strict = FALSE,
                                         require_curated_limits = FALSE) {
  if (!is.data.frame(df)) {
    res <- .schema_result(FALSE, "not_a_data_frame")
    if (strict) stop("validate_recommendation_rows: df is not a data.frame")
    return(res)
  }
  failures <- character()
  nice_cols <- c("rank_score", "rank_reason", "display_edge_pct",
                 "display_ev_pct")
  missing_nice <- setdiff(nice_cols, names(df))
  if (length(missing_nice) > 0L) {
    failures <- c(failures, paste0("missing_col_", missing_nice))
  }

  if (require_curated_limits && nrow(df) > 12L) {
    failures <- c(failures, "curated_exceeds_12_rows")
  }

  if ("display_edge_pct" %in% names(df) && nrow(df) > 0L) {
    disp <- as.character(df$display_edge_pct)
    bad_pct <- !grepl("%\\s*$", disp)
    if (any(bad_pct, na.rm = TRUE)) failures <- c(failures, "display_edge_pct_missing_percent")
  }

  ok <- length(failures) == 0L
  res <- .schema_result(ok, failures, list())
  if (!ok && strict) stop(sprintf("validate_recommendation_rows: %s",
                                  paste(failures, collapse = ",")))
  res
}

## ---------------------------------------------------------------------------
## snapshot.md — validates the full top-level snapshot list
## ---------------------------------------------------------------------------
validate_snapshot_schema <- function(snapshot, strict = FALSE) {
  failures <- character()
  if (!is.list(snapshot)) {
    res <- .schema_result(FALSE, "not_a_list")
    if (strict) stop("validate_snapshot_schema: snapshot is not a list")
    return(res)
  }
  meta <- snapshot$meta %||% list()
  required_meta <- c("generated_utc", "run_date", "cycle_id", "audit_cycle_id",
                     "source_cycle_utc", "snapshot_age_seconds")
  missing_meta <- setdiff(required_meta, names(meta))
  if (length(missing_meta) > 0L) {
    failures <- c(failures, paste0("missing_meta_", missing_meta))
  }
  sprint16_meta <- c("late_news_refresh_reason", "late_news_flip_events",
                     "referee_crews", "blowout_discount_applied",
                     "sgp_engine_enabled", "clv_logging_enabled")
  missing_sprint16 <- setdiff(sprint16_meta, names(meta))
  if (isTRUE(strict) && length(missing_sprint16) > 0L) {
    failures <- c(failures, paste0("missing_sprint16_meta_", missing_sprint16))
  }
  cycle_id <- as.character(meta$cycle_id %||% "")
  audit_cycle_id <- as.character(meta$audit_cycle_id %||% "")
  if (nzchar(cycle_id) && nzchar(audit_cycle_id) && !identical(cycle_id, audit_cycle_id)) {
    failures <- c(failures, "cycle_id_mismatch_with_audit_cycle_id")
  }

  recs <- snapshot$recommendations %||% list()
  raw_rows <- recs$raw_rows %||% recs$rows %||% data.frame()
  best_rows <- recs$best_rows %||% data.frame()
  sgp_rows <- recs$rows_sgp %||% data.frame()
  if (is.data.frame(sgp_rows) && nrow(sgp_rows) > 0L) {
    sgp_bad <- vapply(seq_len(nrow(sgp_rows)), function(i) {
      !isTRUE(validate_sgp_row(sgp_rows[i, , drop = FALSE])$ok)
    }, logical(1))
    if (any(sgp_bad)) failures <- c(failures, "invalid_sgp_rows")
  }
  if (is.data.frame(best_rows) && nrow(best_rows) > 12L) {
    failures <- c(failures, "best_rows_exceeds_12")
  }
  if (is.data.frame(raw_rows) && is.data.frame(best_rows) &&
      nrow(best_rows) > 0L && nrow(raw_rows) > 0L) {
    ## Every best_rows row should be representable in raw_rows by a shared
    ## key if present. Use (player_name, stat, side, line) tolerant match.
    key_cols <- c("player_name", "stat", "side", "line")
    if (all(key_cols %in% names(raw_rows)) && all(key_cols %in% names(best_rows))) {
      k_raw <- do.call(paste, c(lapply(key_cols, function(c) as.character(raw_rows[[c]])), sep = "|"))
      k_best <- do.call(paste, c(lapply(key_cols, function(c) as.character(best_rows[[c]])), sep = "|"))
      if (!all(k_best %in% k_raw)) {
        failures <- c(failures, "best_rows_not_subset_of_raw_rows")
      }
    }
  }

  tm <- snapshot$providers$team_markets %||% list()
  team_rows <- snapshot$teams$rows %||% data.frame()
  selected <- as.character(tm$selected_source %||% "")
  if (isTRUE(tm$available) && nzchar(selected) && is.data.frame(team_rows) &&
      nrow(team_rows) == 0L) {
    failures <- c(failures, "team_market_recovery_without_rows")
  }

  ok <- length(failures) == 0L
  res <- .schema_result(ok, failures, list(meta = meta,
                                           team_markets = tm,
                                           recs_counts = list(
                                             raw = if (is.data.frame(raw_rows)) nrow(raw_rows) else 0L,
                                             best = if (is.data.frame(best_rows)) nrow(best_rows) else 0L
                                           )))
  if (!ok && strict) stop(sprintf("validate_snapshot_schema: %s",
                                  paste(failures, collapse = ",")))
  res
}

## ---------------------------------------------------------------------------
## qa.md — validates the qa payload (either $qa sub-list or a standalone list)
## ---------------------------------------------------------------------------
validate_qa_payload <- function(qa, snapshot_cycle_id = NA_character_, strict = FALSE) {
  failures <- character()
  if (!is.list(qa)) {
    res <- .schema_result(FALSE, "not_a_list")
    if (strict) stop("validate_qa_payload: qa is not a list")
    return(res)
  }
  if (is.null(qa$ok)) failures <- c(failures, "missing_field_ok")
  if (is.null(qa$checks)) failures <- c(failures, "missing_field_checks")
  qa_cycle <- as.character(qa$cycle_id %||% qa$audit_cycle_id %||% "")
  snap_cycle <- as.character(snapshot_cycle_id %||% "")
  if (nzchar(qa_cycle) && nzchar(snap_cycle) && !identical(qa_cycle, snap_cycle)) {
    failures <- c(failures, "cycle_id_divergence_from_snapshot")
  }
  ok <- length(failures) == 0L
  res <- .schema_result(ok, failures, list(qa_cycle = qa_cycle, snap_cycle = snap_cycle))
  if (!ok && strict) stop(sprintf("validate_qa_payload: %s",
                                  paste(failures, collapse = ",")))
  res
}

## ---------------------------------------------------------------------------
## Convenience — validate everything a published cycle produces
## ---------------------------------------------------------------------------
validate_all <- function(snapshot, qa = NULL, strict = FALSE) {
  snap_res <- validate_snapshot_schema(snapshot, strict = strict)
  qa_payload <- qa %||% snapshot$qa %||% list()
  qa_res <- validate_qa_payload(qa_payload,
                                snapshot_cycle_id = snapshot$meta$cycle_id,
                                strict = strict)
  props <- snapshot$props$rows %||% data.frame()
  prop_res <- if (is.data.frame(props) && nrow(props) > 0L) {
    validate_prop_line_rows(props, strict = strict)
  } else .schema_result(TRUE)
  pricing_res <- if (is.data.frame(props) && nrow(props) > 0L) {
    validate_pricing_output_rows(props, strict = strict)
  } else .schema_result(TRUE)
  recs <- snapshot$recommendations %||% list()
  raw_rows <- recs$raw_rows %||% recs$rows %||% data.frame()
  rec_res <- if (is.data.frame(raw_rows) && nrow(raw_rows) > 0L) {
    validate_recommendation_rows(raw_rows, strict = strict)
  } else .schema_result(TRUE)
  list(
    snapshot = snap_res,
    qa = qa_res,
    prop_line = prop_res,
    pricing_output = pricing_res,
    recommendation = rec_res,
    ok = snap_res$ok && qa_res$ok && prop_res$ok && pricing_res$ok && rec_res$ok
  )
}

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0L) b else a
