#!/usr/bin/env Rscript
## =============================================================================
## Sprint 22: Strict Historical Replay + Backtest Rebuild
## =============================================================================
## Rebuilds simulation snapshots from cached prop lines under strict historical
## semantics, regenerates the walk-forward backtest cumulatively after each
## rebuilt date so side-bias state is available only from prior resolved rows,
## records a replay manifest, optionally retrains gating calibration, and runs
## the Sprint 22 follow-up audit sequence.
##
## Usage:
##   Rscript scripts/rebuild_backtest_sprint21.R
##   Rscript scripts/rebuild_backtest_sprint21.R --n_sim=5000
##   Rscript scripts/rebuild_backtest_sprint21.R --start_date=2026-01-04 --end_date=2026-01-04
##   Rscript scripts/rebuild_backtest_sprint21.R --dry-run
##   Rscript scripts/rebuild_backtest_sprint21.R --allow_rollover --no_retrain --no_audits
## =============================================================================

`%||%` <- function(x, y) if (!is.null(x)) x else y

rebuild_backtest_sprint21_script_path <- local({
  ofile <- NULL
  for (i in rev(seq_len(sys.nframe()))) {
    fr <- sys.frame(i)
    if (!is.null(fr$ofile) && nzchar(fr$ofile)) {
      ofile <- fr$ofile
      break
    }
  }
  if (is.null(ofile)) {
    file_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
    if (length(file_arg) > 0L) ofile <- sub("^--file=", "", file_arg[[1L]])
  }
  if (is.null(ofile) || !nzchar(ofile)) {
    return(NA_character_)
  }
  normalizePath(ofile, winslash = "/", mustWork = FALSE)
})

rebuild_backtest_sprint21_project_root <- local({
  if (!is.na(rebuild_backtest_sprint21_script_path) &&
      nzchar(rebuild_backtest_sprint21_script_path)) {
    return(normalizePath(
      file.path(dirname(rebuild_backtest_sprint21_script_path), ".."),
      winslash = "/",
      mustWork = FALSE
    ))
  }
  normalizePath(getwd(), winslash = "/", mustWork = FALSE)
})

rebuild_backtest_sprint21_path <- function(...) {
  file.path(rebuild_backtest_sprint21_project_root, ...)
}

rebuild_backtest_sprint21_parse_args <- function(args = commandArgs(trailingOnly = TRUE)) {
  out <- list(
    n_sim = 5000L,
    dry_run = FALSE,
    allow_rollover = FALSE,
    run_retrain = TRUE,
    run_audits = TRUE,
    start_date = as.Date(NA),
    end_date = as.Date(NA)
  )

  for (a in args) {
    if (grepl("^--n_sim=", a)) {
      out$n_sim <- suppressWarnings(as.integer(sub("^--n_sim=", "", a)))
    } else if (grepl("^--start_date=", a)) {
      out$start_date <- suppressWarnings(as.Date(sub("^--start_date=", "", a)))
    } else if (grepl("^--end_date=", a)) {
      out$end_date <- suppressWarnings(as.Date(sub("^--end_date=", "", a)))
    } else if (identical(a, "--dry-run")) {
      out$dry_run <- TRUE
    } else if (identical(a, "--allow_rollover")) {
      out$allow_rollover <- TRUE
    } else if (identical(a, "--no_retrain")) {
      out$run_retrain <- FALSE
    } else if (identical(a, "--no_audits")) {
      out$run_audits <- FALSE
    }
  }

  if (is.na(out$n_sim) || out$n_sim < 1L) {
    stop("--n_sim must be a positive integer.")
  }
  if (!is.na(out$start_date) && !is.na(out$end_date) && out$end_date < out$start_date) {
    stop("--end_date must be on or after --start_date.")
  }

  out
}

rebuild_backtest_sprint21_source_project <- function() {
  suppressPackageStartupMessages({
    source(rebuild_backtest_sprint21_path("config.R"))
    for (.src in c(
      "R/espn_scoreboard.R",
      "R/nba_utils.R",
      "R/data_validation.R",
      "R/backtest_archive.R",
      "R/publish_policy.R",
      "R/gating_calibration.R",
      "R/backtest_integrity.R",
      "R/pregame_line_timing.R",
      "R/probability_contract.R",
      "R/eval_utils.R",
      "R/statistics_report.R",
      "NBAmetrics.R"
    )) {
      tryCatch(
        source(rebuild_backtest_sprint21_path(.src)),
        error = function(e) {
          message(sprintf("Note: Could not source %s: %s", basename(.src), conditionMessage(e)))
        }
      )
    }
    source(rebuild_backtest_sprint21_path("NBAsimulation.R"))
    source(rebuild_backtest_sprint21_path("NBAmarket.R"))
  })
  invisible(TRUE)
}

rebuild_backtest_sprint21_source_run_day <- function() {
  old_source_only <- Sys.getenv("RUN_DAY_SOURCE_ONLY", unset = NA_character_)
  on.exit({
    if (is.na(old_source_only)) {
      Sys.unsetenv("RUN_DAY_SOURCE_ONLY")
    } else {
      Sys.setenv(RUN_DAY_SOURCE_ONLY = old_source_only)
    }
  }, add = TRUE)
  Sys.setenv(RUN_DAY_SOURCE_ONLY = "true")
  source(rebuild_backtest_sprint21_path("run_day.R"), local = .GlobalEnv, chdir = FALSE)
  invisible(TRUE)
}

rebuild_backtest_sprint21_collect_cached_dates <- function(cache_dir,
                                                           start_date = as.Date(NA),
                                                           end_date = as.Date(NA)) {
  files <- list.files(
    cache_dir,
    pattern = "^prop_lines_\\d{4}-\\d{2}-\\d{2}\\.rds$",
    full.names = TRUE
  )
  if (length(files) == 0L) {
    stop("No cached prop line files found in ", cache_dir)
  }
  dates <- as.Date(sub("^.*prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", files))
  keep <- !is.na(dates)
  if (!is.na(start_date)) keep <- keep & (dates >= as.Date(start_date))
  if (!is.na(end_date)) keep <- keep & (dates <= as.Date(end_date))
  dates <- sort(unique(as.Date(dates[keep])))
  if (length(dates) == 0L) {
    stop("No cached dates remain after applying the requested date filters.")
  }
  dates
}

rebuild_backtest_sprint21_clear_replay_artifacts <- function(snapshot_dir, bt_dir) {
  snapshot_files <- list.files(
    snapshot_dir,
    pattern = "^simulation_results_\\d{4}-\\d{2}-\\d{2}\\.rds$",
    full.names = TRUE
  )
  bt_files <- list.files(
    bt_dir,
    pattern = "^(walk_forward_|context_backtest_|replay_manifest_).*\\.(csv|rds)$",
    full.names = TRUE
  )
  if (length(snapshot_files) > 0L) unlink(snapshot_files, force = TRUE)
  if (length(bt_files) > 0L) unlink(bt_files, force = TRUE)
  invisible(list(snapshot_files = snapshot_files, bt_files = bt_files))
}

rebuild_backtest_sprint21_clear_backtest_outputs <- function(bt_dir) {
  bt_files <- list.files(
    bt_dir,
    pattern = "^(walk_forward_|context_backtest_).*\\.csv$",
    full.names = TRUE
  )
  if (length(bt_files) > 0L) unlink(bt_files, force = TRUE)
  invisible(bt_files)
}

rebuild_backtest_sprint21_probe_date <- function(date,
                                                 force_refresh = FALSE,
                                                 hide_finished = FALSE) {
  req_date <- as.Date(date)
  schedule_date_used <- req_date
  schedule_all <- tryCatch(
    safe_load_schedule(schedule_date_used, force_refresh = force_refresh),
    error = function(e) NULL
  )
  if ((is.null(schedule_all) || nrow(schedule_all) == 0L) &&
      exists(".should_use_prior_day_carryover", mode = "function") &&
      isTRUE(.should_use_prior_day_carryover(req_date))) {
    schedule_date_used <- req_date - 1L
    schedule_all <- tryCatch(
      safe_load_schedule(schedule_date_used, force_refresh = force_refresh),
      error = function(e) NULL
    )
  }
  if (is.null(schedule_all) || nrow(schedule_all) == 0L) {
    return(list(
      candidate_status = "no_games_candidate",
      executed_date = as.Date(NA),
      warning = sprintf(
        "No schedule events found for requested=%s in strict historical mode.",
        as.character(req_date)
      )
    ))
  }
  schedule_all <- tryCatch(
    attach_schedule_status(schedule_all, date = schedule_date_used),
    error = function(e) schedule_all
  )
  schedule <- tryCatch(
    filter_active_schedule(schedule_all, hide_finished = hide_finished),
    error = function(e) schedule_all
  )
  if (is.null(schedule) || nrow(schedule) == 0L) {
    return(list(
      candidate_status = "no_games_candidate",
      executed_date = schedule_date_used,
      warning = sprintf(
        "No playable historical slate remained for requested=%s after status filtering.",
        as.character(req_date)
      )
    ))
  }
  list(
    candidate_status = "eligible",
    executed_date = schedule_date_used,
    warning = ""
  )
}

rebuild_backtest_sprint21_preview_dates <- function(cached_dates,
                                                    probe_date_fn = rebuild_backtest_sprint21_probe_date) {
  rows <- lapply(cached_dates, function(d) {
    probe <- tryCatch(
      probe_date_fn(as.Date(d)),
      error = function(e) list(
        candidate_status = "probe_error",
        executed_date = as.Date(NA),
        warning = conditionMessage(e)
      )
    )
    data.frame(
      requested_date = as.character(as.Date(d)),
      executed_date = as.character(as.Date(probe$executed_date %||% as.Date(NA))),
      candidate_status = as.character(probe$candidate_status %||% "unknown"),
      warning = as.character(probe$warning %||% ""),
      stringsAsFactors = FALSE
    )
  })
  out <- dplyr::bind_rows(rows)
  out$executed_date[out$executed_date == "NA"] <- NA_character_
  out
}

rebuild_backtest_sprint21_count_props <- function(result) {
  res_list <- result$results %||% list()
  if (!is.list(res_list) || length(res_list) == 0L) return(0L)
  sum(vapply(res_list, function(g) {
    if (is.list(g) && is.data.frame(g$prop_probs)) nrow(g$prop_probs) else 0L
  }, integer(1)))
}

rebuild_backtest_sprint21_is_skip_reason <- function(reason) {
  msg <- trimws(as.character(reason %||% ""))
  if (!nzchar(msg)) return(FALSE)
  any(vapply(c(
    "No games available",
    "No active games remain",
    "No game lines available",
    "Pregame run has nothing to simulate"
  ), function(pat) grepl(pat, msg, fixed = TRUE), logical(1)))
}

rebuild_backtest_sprint21_rebuild_cumulative_backtest <- function(snapshot_dir,
                                                                  bt_dir,
                                                                  end_date,
                                                                  build_backtest_fn = build_backtest_csv_from_snapshots) {
  rebuild_backtest_sprint21_clear_backtest_outputs(bt_dir)
  build_backtest_fn(
    snapshot_dir = snapshot_dir,
    out_dir = bt_dir,
    end_date = as.Date(end_date)
  )
}

rebuild_backtest_sprint21_replay_dates <- function(cached_dates,
                                                   n_sim,
                                                   snapshot_dir,
                                                   bt_dir,
                                                   allow_rollover = FALSE,
                                                   force_refresh = FALSE,
                                                   live_mode = FALSE,
                                                   hide_finished = FALSE,
                                                   score_fn = score_games_today,
                                                   build_backtest_fn = build_backtest_csv_from_snapshots) {
  manifest_rows <- vector("list", length(cached_dates))
  succeeded <- 0L
  skipped <- 0L
  failed <- 0L
  latest_bt_meta <- NULL
  aborted <- FALSE
  abort_message <- NA_character_

  for (i in seq_along(cached_dates)) {
    d <- as.Date(cached_dates[[i]])
    cat(sprintf("[%d/%d] %s ... ", i, length(cached_dates), as.character(d)))
    flush.console()

    result <- tryCatch(
      score_fn(
        date = d,
        n_sim = as.integer(n_sim),
        force_refresh = isTRUE(force_refresh),
        live_mode = isTRUE(live_mode),
        hide_finished = isTRUE(hide_finished),
        allow_rollover = isTRUE(allow_rollover),
        snapshot_dir = snapshot_dir
      ),
      error = function(e) structure(list(error_message = conditionMessage(e)), class = "rebuild_backtest_sprint21_error")
    )

    if (inherits(result, "rebuild_backtest_sprint21_error")) {
      failed <- failed + 1L
      manifest_rows[[i]] <- data.frame(
        requested_date = as.character(d),
        executed_date = as.character(d),
        status = "failed",
        snapshot_file = NA_character_,
        n_games = 0L,
        n_props = 0L,
        availability_reason = as.character(result$error_message %||% ""),
        side_bias_profile_enabled = NA,
        side_bias_profile_reason = NA_character_,
        side_bias_rows_used = NA_integer_,
        side_bias_profile_file = NA_character_,
        backtest_file_after_date = if (!is.null(latest_bt_meta$file)) as.character(latest_bt_meta$file) else NA_character_,
        backtest_rows_after_date = if (!is.null(latest_bt_meta$rows)) as.integer(latest_bt_meta$rows) else NA_integer_,
        backtest_resolved_rows_after_date = if (!is.null(latest_bt_meta$resolved_rows)) as.integer(latest_bt_meta$resolved_rows) else NA_integer_,
        replay_warning = as.character(result$error_message %||% ""),
        stringsAsFactors = FALSE
      )
      cat(sprintf("ERROR: %s\n", result$error_message %||% "unknown error"))
      next
    }

    executed_date <- as.Date(result$schedule_date_used %||% d)
    if (is.na(executed_date)) executed_date <- as.Date(d)
    snapshot_file <- file.path(
      snapshot_dir,
      sprintf("simulation_results_%s.rds", format(executed_date, "%Y-%m-%d"))
    )
    availability_reason <- as.character(result$availability_reason %||% "")
    n_games <- length(result$results %||% list())
    n_props <- rebuild_backtest_sprint21_count_props(result)
    side_bias_meta <- result$prop_side_bias_profile_meta %||% list()
    status <- if (file.exists(snapshot_file) && n_games > 0L) {
      "rebuilt"
    } else if (rebuild_backtest_sprint21_is_skip_reason(availability_reason)) {
      "skipped_no_games"
    } else if (n_games == 0L && !file.exists(snapshot_file)) {
      "failed"
    } else {
      "rebuilt"
    }

    replay_warning <- availability_reason
    current_bt_meta <- latest_bt_meta
    if (identical(status, "rebuilt")) {
      current_bt_meta <- tryCatch(
        rebuild_backtest_sprint21_rebuild_cumulative_backtest(
          snapshot_dir = snapshot_dir,
          bt_dir = bt_dir,
          end_date = executed_date,
          build_backtest_fn = build_backtest_fn
        ),
        error = function(e) structure(list(error_message = conditionMessage(e)), class = "rebuild_backtest_sprint21_error")
      )
      if (inherits(current_bt_meta, "rebuild_backtest_sprint21_error")) {
        failed <- failed + 1L
        status <- "failed"
        replay_warning <- paste(
          c(replay_warning, sprintf("Backtest rebuild failed: %s", current_bt_meta$error_message %||% "")),
          collapse = " | "
        )
        aborted <- TRUE
        abort_message <- replay_warning
        cat(sprintf("ERROR: %s\n", replay_warning))
      } else {
        latest_bt_meta <- current_bt_meta
        succeeded <- succeeded + 1L
        cat(sprintf("OK (%d games, %d props)\n", n_games, n_props))
      }
    } else if (identical(status, "skipped_no_games")) {
      skipped <- skipped + 1L
      cat(sprintf("SKIP (%s)\n", availability_reason %||% "no playable historical slate"))
    } else {
      failed <- failed + 1L
      cat(sprintf("FAILED (%s)\n", availability_reason %||% "no snapshot produced"))
    }

    manifest_rows[[i]] <- data.frame(
      requested_date = as.character(d),
      executed_date = as.character(executed_date),
      status = as.character(status),
      snapshot_file = if (identical(status, "rebuilt") && file.exists(snapshot_file)) snapshot_file else NA_character_,
      n_games = as.integer(n_games),
      n_props = as.integer(n_props),
      availability_reason = availability_reason,
      side_bias_profile_enabled = if (!is.null(side_bias_meta$enabled)) isTRUE(side_bias_meta$enabled) else NA,
      side_bias_profile_reason = as.character(side_bias_meta$reason %||% NA_character_),
      side_bias_rows_used = suppressWarnings(as.integer(side_bias_meta$rows_used %||% NA_integer_)),
      side_bias_profile_file = as.character(side_bias_meta$file %||% NA_character_),
      backtest_file_after_date = if (!is.null(latest_bt_meta$file)) as.character(latest_bt_meta$file) else NA_character_,
      backtest_rows_after_date = if (!is.null(latest_bt_meta$rows)) as.integer(latest_bt_meta$rows) else NA_integer_,
      backtest_resolved_rows_after_date = if (!is.null(latest_bt_meta$resolved_rows)) as.integer(latest_bt_meta$resolved_rows) else NA_integer_,
      replay_warning = as.character(replay_warning %||% ""),
      stringsAsFactors = FALSE
    )

    if (isTRUE(aborted)) {
      if (i < length(cached_dates)) {
        for (j in seq.int(i + 1L, length(cached_dates))) {
          rem_date <- as.Date(cached_dates[[j]])
          manifest_rows[[j]] <- data.frame(
            requested_date = as.character(rem_date),
            executed_date = as.character(rem_date),
            status = "failed",
            snapshot_file = NA_character_,
            n_games = 0L,
            n_props = 0L,
            availability_reason = "Replay aborted after prior backtest rebuild failure.",
            side_bias_profile_enabled = NA,
            side_bias_profile_reason = NA_character_,
            side_bias_rows_used = NA_integer_,
            side_bias_profile_file = NA_character_,
            backtest_file_after_date = if (!is.null(latest_bt_meta$file)) as.character(latest_bt_meta$file) else NA_character_,
            backtest_rows_after_date = if (!is.null(latest_bt_meta$rows)) as.integer(latest_bt_meta$rows) else NA_integer_,
            backtest_resolved_rows_after_date = if (!is.null(latest_bt_meta$resolved_rows)) as.integer(latest_bt_meta$resolved_rows) else NA_integer_,
            replay_warning = as.character(abort_message %||% ""),
            stringsAsFactors = FALSE
          )
          failed <- failed + 1L
        }
      }
      break
    }
  }

  list(
    manifest = dplyr::bind_rows(manifest_rows),
    succeeded = as.integer(succeeded),
    skipped = as.integer(skipped),
    failed = as.integer(failed),
    aborted = isTRUE(aborted),
    abort_message = as.character(abort_message %||% NA_character_),
    latest_bt_meta = latest_bt_meta
  )
}

rebuild_backtest_sprint21_manifest_path <- function(bt_dir, cached_dates) {
  start_date <- min(as.Date(cached_dates), na.rm = TRUE)
  end_date <- max(as.Date(cached_dates), na.rm = TRUE)
  file.path(
    bt_dir,
    sprintf(
      "replay_manifest_%s_%s.csv",
      format(start_date, "%Y-%m-%d"),
      format(end_date, "%Y-%m-%d")
    )
  )
}

rebuild_backtest_sprint21_print_metrics <- function(bt_file) {
  cat("\n=============================================================================\n")
  cat("  Verification Metrics\n")
  cat("=============================================================================\n\n")

  bt <- tryCatch(readr::read_csv(bt_file, show_col_types = FALSE), error = function(e) NULL)
  if (is.null(bt) || nrow(bt) == 0L) {
    cat("Cannot read backtest file for verification.\n")
    return(invisible(NULL))
  }

  bt_resolved <- bt[!is.na(bt$actual_over), , drop = FALSE]
  if (nrow(bt_resolved) == 0L) {
    cat("Backtest has no resolved rows yet.\n")
    return(invisible(NULL))
  }

  source(rebuild_backtest_sprint21_path("R", "eval_utils.R"))

  prob_cols <- intersect(
    names(bt_resolved),
    c("prob_over", "prob_over_cal", "blended_prob_over", "prob_over_recal")
  )
  for (pc in prob_cols) {
    m <- mean(bt_resolved[[pc]], na.rm = TRUE)
    status <- if (m >= 0.46 && m <= 0.54) "PASS" else "CHECK"
    cat(sprintf("  [%s] mean(%s) = %.4f  (target: [0.46, 0.54])\n", status, pc, m))
  }

  if ("market_prob_over" %in% names(bt_resolved)) {
    cat(sprintf(
      "  [REF]  mean(market_prob_over) = %.4f\n",
      mean(bt_resolved$market_prob_over, na.rm = TRUE)
    ))
  }

  best_prob <- intersect(names(bt_resolved), c("prob_over_recal", "blended_prob_over", "prob_over"))[1]
  if (!is.na(best_prob) && "market_prob_over" %in% names(bt_resolved)) {
    model_brier <- brier(bt_resolved[[best_prob]], bt_resolved$actual_over)
    market_brier <- brier(bt_resolved$market_prob_over, bt_resolved$actual_over)
    delta <- model_brier - market_brier
    status <- if (delta <= 0) "PASS" else "CHECK"
    cat(sprintf(
      "\n  [%s] Model Brier: %.4f  vs  Market Brier: %.4f  (delta=%.4f)\n",
      status, model_brier, market_brier, delta
    ))
  }

  if ("ev_over" %in% names(bt_resolved) && "ev_under" %in% names(bt_resolved)) {
    stat_col <- intersect(names(bt_resolved), c("stat_type", "stat", "market_stat"))[1]
    if (!is.na(stat_col)) {
      cat("\n  EV balance by stat:\n")
      for (st in unique(bt_resolved[[stat_col]])) {
        sub <- bt_resolved[bt_resolved[[stat_col]] == st, , drop = FALSE]
        n_over <- sum(sub$ev_over > 0, na.rm = TRUE)
        n_under <- sum(sub$ev_under > 0, na.rm = TRUE)
        ratio <- if (n_over > 0) n_under / n_over else Inf
        status <- if (is.finite(ratio) && ratio < 1.5) "PASS" else "CHECK"
        cat(sprintf(
          "    [%s] %s: +EV over=%d, +EV under=%d, ratio=%.2f  (target: <1.5)\n",
          status, st, n_over, n_under, ratio
        ))
      }
    }
  }

  if ("game_date" %in% names(bt_resolved) && !is.na(best_prob)) {
    bt_resolved$month <- format(as.Date(bt_resolved$game_date), "%Y-%m")
    cat("\n  Monthly P(over) mean:\n")
    for (mo in sort(unique(bt_resolved$month))) {
      sub <- bt_resolved[bt_resolved$month == mo, , drop = FALSE]
      m <- mean(sub[[best_prob]], na.rm = TRUE)
      status <- if (m >= 0.44 && m <= 0.56) "PASS" else "CHECK"
      cat(sprintf(
        "    [%s] %s: mean(%s) = %.4f  (n=%d)\n",
        status, mo, best_prob, m, nrow(sub)
      ))
    }
  }

  invisible(TRUE)
}

rebuild_backtest_sprint21_run_retraining <- function(backtest_file) {
  rebuild_backtest_sprint21_source_run_day()
  run_retraining_pipeline(backtest_file)
}

rebuild_backtest_sprint21_run_audits <- function() {
  audit_paths <- c(
    rebuild_backtest_sprint21_path("scripts", "audit_rate_prior_ab.R"),
    rebuild_backtest_sprint21_path("scripts", "audit_ev_balance.R"),
    rebuild_backtest_sprint21_path("scripts", "audit_probability_buckets.R"),
    rebuild_backtest_sprint21_path("scripts", "audit_over_under_skew.R")
  )
  audit_rows <- vector("list", length(audit_paths) + 1L)

  for (i in seq_along(audit_paths)) {
    script_path <- audit_paths[[i]]
    env <- new.env(parent = .GlobalEnv)
    cat(sprintf("\nRunning audit: %s\n", basename(script_path)))
    out <- tryCatch({
      source(script_path, local = env, chdir = FALSE)
      list(status = "ok", message = "")
    }, error = function(e) {
      list(status = "failed", message = conditionMessage(e))
    })
    if (identical(out$status, "failed")) {
      cat(sprintf("  FAILED: %s\n", out$message))
    } else {
      cat("  OK\n")
    }
    audit_rows[[i]] <- data.frame(
      step = basename(script_path),
      status = out$status,
      message = out$message,
      stringsAsFactors = FALSE
    )
  }

  cat("\nRunning statistical gate: tests/testthat/test-skew-statistical.R\n")
  test_out <- tryCatch({
    old_wd <- getwd()
    on.exit(setwd(old_wd), add = TRUE)
    setwd(rebuild_backtest_sprint21_path("tests", "testthat"))
    testthat::test_file("test-skew-statistical.R", stop_on_failure = TRUE)
    list(status = "ok", message = "")
  }, error = function(e) {
    list(status = "failed", message = conditionMessage(e))
  })
  if (identical(test_out$status, "failed")) {
    cat(sprintf("  FAILED: %s\n", test_out$message))
  } else {
    cat("  OK\n")
  }
  audit_rows[[length(audit_rows)]] <- data.frame(
    step = "test-skew-statistical.R",
    status = test_out$status,
    message = test_out$message,
    stringsAsFactors = FALSE
  )

  dplyr::bind_rows(audit_rows)
}

rebuild_backtest_sprint21_main <- function(args = commandArgs(trailingOnly = TRUE)) {
  opts <- rebuild_backtest_sprint21_parse_args(args)

  cat("=============================================================================\n")
  cat("  Sprint 22: Strict Historical Replay + Backtest Rebuild\n")
  cat("=============================================================================\n\n")
  cat(sprintf(
    paste0(
      "Configuration: n_sim=%d, dry_run=%s, allow_rollover=%s, ",
      "run_retrain=%s, run_audits=%s\n\n"
    ),
    opts$n_sim,
    opts$dry_run,
    opts$allow_rollover,
    opts$run_retrain,
    opts$run_audits
  ))

  old_wd <- getwd()
  setwd(rebuild_backtest_sprint21_project_root)
  on.exit(setwd(old_wd), add = TRUE)

  rebuild_backtest_sprint21_source_project()

  cache_dir <- rebuild_backtest_sprint21_path("data", "cache")
  snapshot_dir <- rebuild_backtest_sprint21_path("data", "snapshots")
  bt_dir <- rebuild_backtest_sprint21_path("backtest", "results")
  dir.create(snapshot_dir, recursive = TRUE, showWarnings = FALSE)
  dir.create(bt_dir, recursive = TRUE, showWarnings = FALSE)

  cached_dates <- rebuild_backtest_sprint21_collect_cached_dates(
    cache_dir = cache_dir,
    start_date = opts$start_date,
    end_date = opts$end_date
  )
  cat(sprintf(
    "Found %d cached prop line dates: %s to %s\n",
    length(cached_dates),
    min(cached_dates),
    max(cached_dates)
  ))

  if (isTRUE(opts$dry_run)) {
    preview <- rebuild_backtest_sprint21_preview_dates(cached_dates)
    cat("\n[DRY RUN] Requested replay dates:\n")
    for (i in seq_len(nrow(preview))) {
      row <- preview[i, , drop = FALSE]
      extra <- if (nzchar(row$warning[[1]] %||% "")) sprintf(" | %s", row$warning[[1]]) else ""
      cat(sprintf(
        "  %s -> %s [%s]%s\n",
        row$requested_date[[1]],
        row$executed_date[[1]] %||% "NA",
        row$candidate_status[[1]],
        extra
      ))
    }
    cat("\nExiting (dry run).\n")
    return(invisible(list(preview = preview, cached_dates = cached_dates)))
  }

  cleared <- rebuild_backtest_sprint21_clear_replay_artifacts(snapshot_dir, bt_dir)
  cat(sprintf(
    "\nCleared %d snapshot(s) and %d replay artifact(s) before replay.\n",
    length(cleared$snapshot_files),
    length(cleared$bt_files)
  ))

  t_start <- Sys.time()
  replay_out <- rebuild_backtest_sprint21_replay_dates(
    cached_dates = cached_dates,
    n_sim = opts$n_sim,
    snapshot_dir = snapshot_dir,
    bt_dir = bt_dir,
    allow_rollover = opts$allow_rollover,
    force_refresh = FALSE,
    live_mode = FALSE,
    hide_finished = FALSE
  )
  elapsed <- as.numeric(difftime(Sys.time(), t_start, units = "mins"))
  manifest_file <- rebuild_backtest_sprint21_manifest_path(bt_dir, cached_dates)
  utils::write.csv(replay_out$manifest, manifest_file, row.names = FALSE)

  cat(sprintf(
    "\nReplay summary: %d rebuilt, %d skipped_no_games, %d failed in %.1f minutes\n",
    replay_out$succeeded,
    replay_out$skipped,
    replay_out$failed,
    elapsed
  ))
  cat(sprintf("Replay manifest: %s\n", manifest_file))

  final_bt_meta <- replay_out$latest_bt_meta
  if (!is.null(final_bt_meta) &&
      !is.null(final_bt_meta$file) &&
      nzchar(as.character(final_bt_meta$file)) &&
      file.exists(final_bt_meta$file)) {
    cat(sprintf("\nBacktest rebuilt: %s\n", final_bt_meta$file))
    cat(sprintf("  Total rows:    %d\n", final_bt_meta$rows %||% 0L))
    cat(sprintf("  Resolved rows: %d\n", final_bt_meta$resolved_rows %||% 0L))
    cat(sprintf("  Span days:     %d\n", final_bt_meta$resolved_span_days %||% 0L))
    rebuild_backtest_sprint21_print_metrics(final_bt_meta$file)
  } else {
    cat("\nNo walk-forward CSV was produced by the replay.\n")
  }

  retrain_out <- list(
    attempted = FALSE,
    success = FALSE,
    message = "Retraining skipped by configuration."
  )
  if (isTRUE(opts$run_retrain) &&
      !is.null(final_bt_meta) &&
      !is.null(final_bt_meta$file) &&
      nzchar(as.character(final_bt_meta$file)) &&
      file.exists(final_bt_meta$file)) {
    cat("\n=============================================================================\n")
    cat("  Gating Retraining\n")
    cat("=============================================================================\n")
    retrain_out <- rebuild_backtest_sprint21_run_retraining(final_bt_meta$file)
    cat(sprintf("  attempted=%s\n", retrain_out$attempted %||% NA))
    cat(sprintf("  success=%s\n", retrain_out$success %||% NA))
    cat(sprintf("  message=%s\n", retrain_out$message %||% ""))
    cat(sprintf("  models=%s\n", retrain_out$models %||% NA))
    cat(sprintf("  resolved_rows=%s\n", retrain_out$resolved_rows %||% NA))
  }

  audit_out <- data.frame(
    step = character(),
    status = character(),
    message = character(),
    stringsAsFactors = FALSE
  )
  if (isTRUE(opts$run_audits) &&
      !is.null(final_bt_meta) &&
      !is.null(final_bt_meta$file) &&
      nzchar(as.character(final_bt_meta$file)) &&
      file.exists(final_bt_meta$file)) {
    cat("\n=============================================================================\n")
    cat("  Sprint 22 Audit Sequence\n")
    cat("=============================================================================\n")
    audit_out <- rebuild_backtest_sprint21_run_audits()
    print(audit_out)
  }

  cat("\n=============================================================================\n")
  cat("  Replay complete.\n")
  cat("=============================================================================\n")

  invisible(list(
    options = opts,
    cached_dates = cached_dates,
    manifest = replay_out$manifest,
    manifest_file = manifest_file,
    replay = replay_out,
    backtest_meta = final_bt_meta,
    retraining = retrain_out,
    audits = audit_out
  ))
}

if (sys.nframe() == 0L) {
  rebuild_backtest_sprint21_main()
}
