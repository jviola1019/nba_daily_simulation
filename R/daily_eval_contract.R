`%||%` <- function(x, y) if (!is.null(x)) x else y

.daily_eval_atomic_write <- function(path, lines) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  tmp <- paste0(path, ".tmp")
  writeLines(lines, tmp, useBytes = TRUE)
  ok <- file.rename(tmp, path)
  if (!isTRUE(ok)) {
    file.copy(tmp, path, overwrite = TRUE)
    unlink(tmp, force = TRUE)
  }
  invisible(path)
}

.daily_eval_atomic_write_json <- function(path, payload) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  if (requireNamespace("jsonlite", quietly = TRUE)) {
    tmp <- paste0(path, ".tmp")
    jsonlite::write_json(payload, tmp, auto_unbox = TRUE, pretty = TRUE, null = "null")
    ok <- file.rename(tmp, path)
    if (!isTRUE(ok)) {
      file.copy(tmp, path, overwrite = TRUE)
      unlink(tmp, force = TRUE)
    }
    return(invisible(path))
  }
  # Minimal fallback for machine-readability if jsonlite is unavailable.
  .daily_eval_atomic_write(path, c(
    "{",
    sprintf("  \"error\": \"%s\"", "jsonlite_missing"),
    "}"
  ))
}

.daily_eval_read_context <- function(path) {
  out <- list()
  if (is.null(path) || !nzchar(path) || !file.exists(path)) return(out)
  lines <- readLines(path, warn = FALSE)
  if (length(lines) == 0L) return(out)
  for (ln in lines) {
    sp <- strsplit(ln, "=", fixed = TRUE)[[1]]
    if (length(sp) >= 2L) {
      key <- sp[[1]]
      val <- paste(sp[-1], collapse = "=")
      out[[key]] <- val
    }
  }
  out
}

.daily_eval_latest_backtest_file <- function(backtest_dir = file.path("backtest", "results")) {
  if (is.null(backtest_dir) || !nzchar(as.character(backtest_dir)) || !dir.exists(backtest_dir)) {
    return(NA_character_)
  }
  files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0L) return(NA_character_)
  info <- file.info(files)
  files[order(info$mtime, decreasing = TRUE)][1]
}

.daily_eval_resolved_info <- function(backtest_file) {
  out <- list(
    backtest_file = as.character(backtest_file %||% NA_character_),
    total_rows = 0L,
    resolved_rows = 0L,
    first_resolved_date = NA_character_,
    latest_resolved_date = NA_character_,
    message = "backtest_missing"
  )
  if (is.null(backtest_file) || !nzchar(as.character(backtest_file)) || !file.exists(backtest_file)) return(out)
  bt <- tryCatch(utils::read.csv(backtest_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(bt) || !is.data.frame(bt) || nrow(bt) == 0L) {
    out$message <- "backtest_empty"
    return(out)
  }
  out$total_rows <- as.integer(nrow(bt))
  if (!"game_date" %in% names(bt) && "date" %in% names(bt)) bt$game_date <- bt$date
  if (!("game_date" %in% names(bt)) || !("actual_over" %in% names(bt))) {
    out$message <- "missing_required_columns"
    return(out)
  }
  d <- suppressWarnings(as.Date(bt$game_date))
  y <- suppressWarnings(as.numeric(bt$actual_over))
  keep <- !is.na(d) & !is.na(y) & y %in% c(0, 1)
  if ("actual_push" %in% names(bt)) {
    push <- suppressWarnings(as.integer(bt$actual_push))
    keep <- keep & (is.na(push) | push != 1L)
  }
  d <- d[keep]
  out$resolved_rows <- as.integer(length(d))
  if (length(d) > 0L) {
    out$first_resolved_date <- as.character(min(d, na.rm = TRUE))
    out$latest_resolved_date <- as.character(max(d, na.rm = TRUE))
    out$message <- "ok"
  } else {
    out$message <- "no_resolved_rows"
  }
  out
}

.daily_eval_source_functions <- function(script_path = file.path("scripts", "evaluate_model.R")) {
  if (exists("run_eval", mode = "function")) return(invisible(TRUE))
  old <- Sys.getenv("EVALUATE_MODEL_SOURCE_ONLY", unset = NA_character_)
  on.exit({
    if (is.na(old)) Sys.unsetenv("EVALUATE_MODEL_SOURCE_ONLY") else Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = old)
  }, add = TRUE)
  Sys.setenv(EVALUATE_MODEL_SOURCE_ONLY = "true")
  source(script_path, local = .GlobalEnv)
  invisible(exists("run_eval", mode = "function"))
}

daily_stats_update <- function(run_date,
                               output_dir = if (exists("OUTPUT_DIR")) OUTPUT_DIR else "output",
                               eval_start_date = as.Date("2026-02-19"),
                               backtest_file = NULL,
                               backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
                               preloaded_backtest_df = NULL,
                               refresh_backtest = TRUE,
                               cv = "walk_forward",
                               seed = 42L,
                               perm_n = 2000L,
                               boot_n = 1000L,
                               keep_history = FALSE,
                               history_retention = 200L,
                               run_eval_fn = NULL,
                               mode = "run_day",
                               log_fn = message) {
  run_date <- suppressWarnings(as.Date(run_date))
  if (length(run_date) != 1L || is.na(run_date)) stop("daily_stats_update: invalid run_date")
  eval_start_date <- suppressWarnings(as.Date(eval_start_date))
  if (length(eval_start_date) != 1L || is.na(eval_start_date)) stop("daily_stats_update: invalid eval_start_date")

  output_dir <- as.character(output_dir %||% "output")
  eval_root <- file.path(output_dir, "eval_latest")
  dir.create(eval_root, recursive = TRUE, showWarnings = FALSE)

  bt_meta <- list(file = as.character(backtest_file %||% NA_character_), rows = NA_integer_)
  if (isTRUE(refresh_backtest) && exists("build_backtest_csv_from_snapshots", mode = "function")) {
    bt_meta <- tryCatch(
      build_backtest_csv_from_snapshots(
        snapshot_dir = file.path("data", "snapshots"),
        out_dir = as.character(backtest_dir),
        end_date = run_date
      ),
      error = function(e) {
        if (is.function(log_fn)) log_fn(sprintf("daily_stats_update: backtest refresh failed: %s", conditionMessage(e)))
        list(file = as.character(backtest_file %||% NA_character_))
      }
    )
  }

  bt_file <- as.character(backtest_file %||% bt_meta$file %||% .daily_eval_latest_backtest_file(as.character(backtest_dir)))
  bt_info <- .daily_eval_resolved_info(bt_file)
  latest_resolved <- suppressWarnings(as.Date(bt_info$latest_resolved_date))
  eval_end_date <- if (!is.na(latest_resolved)) {
    min(run_date, latest_resolved)
  } else {
    run_date
  }
  if (!is.na(eval_end_date) && eval_end_date < eval_start_date) {
    # Keep deterministic unevaluable outputs; run_eval handles empty ranges.
    eval_end_date <- eval_start_date
  }

  if (is.null(run_eval_fn)) {
    .daily_eval_source_functions()
    if (!exists("run_eval", mode = "function")) stop("daily_stats_update: run_eval() unavailable")
    run_eval_fn <- get("run_eval", mode = "function")
  }
  shared_backtest <- if (!is.null(preloaded_backtest_df) && is.data.frame(preloaded_backtest_df)) {
    tibble::as_tibble(preloaded_backtest_df)
  } else if (exists("load_backtest", mode = "function")) {
    tryCatch(
      tibble::as_tibble(load_backtest(as.character(backtest_dir), eval_start_date, eval_end_date)),
      error = function(e) tibble::tibble()
    )
  } else {
    tibble::tibble()
  }
  fn_formals <- tryCatch(names(formals(run_eval_fn)), error = function(e) character())
  supports_backtest_df <- "backtest_df" %in% fn_formals || "..." %in% fn_formals

  domains <- c("player_props", "team_markets", "overall")
  domain_results <- vector("list", length(domains))
  names(domain_results) <- domains

  for (domain in domains) {
    out_dir <- if (identical(domain, "overall")) eval_root else file.path(eval_root, domain)
    if (is.function(log_fn)) {
      log_fn(sprintf(
        "Daily evaluation refresh: domain=%s window=%s..%s out=%s",
        domain, as.character(eval_start_date), as.character(eval_end_date), out_dir
      ))
    }
    eval_args <- list(
      start_date = eval_start_date,
      end_date = eval_end_date,
      domain = domain,
      out_dir = out_dir,
      cv = cv,
      backtest_dir = as.character(backtest_dir),
      keep_history = isTRUE(keep_history),
      history_retention = as.integer(history_retention),
      seed = as.integer(seed),
      perm_n = as.integer(perm_n),
      boot_n = as.integer(boot_n)
    )
    if (isTRUE(supports_backtest_df) && nrow(shared_backtest) > 0) {
      eval_args$backtest_df <- shared_backtest
    }
    res <- do.call(run_eval_fn, eval_args)
    ctx <- .daily_eval_read_context(file.path(out_dir, "eval_context_latest.txt"))
    domain_results[[domain]] <- list(
      domain = domain,
      out_dir = out_dir,
      rows = as.integer(res$rows %||% suppressWarnings(as.integer(ctx$rows %||% 0L))),
      status = as.character(ctx$status %||% ifelse(as.integer(res$rows %||% 0L) > 0L, "ok", "unevaluable")),
      generated_utc = as.character(ctx$generated_utc %||% format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
      start = as.character(ctx$start %||% eval_start_date),
      end = as.character(ctx$end %||% eval_end_date),
      reason = as.character(ctx$reason %||% "")
    )
  }

  overall_ctx <- domain_results[["overall"]]
  generated_utc <- as.character(overall_ctx$generated_utc %||% format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
  latest_resolved_date <- as.character(bt_info$latest_resolved_date %||% NA_character_)
  eval_end_chr <- as.character(eval_end_date)
  lag_vs_latest_resolved_days <- if (!is.na(latest_resolved) && !is.na(eval_end_date)) {
    as.integer(latest_resolved - eval_end_date)
  } else {
    NA_integer_
  }
  lag_vs_run_date_days <- if (!is.na(run_date) && !is.na(eval_end_date)) {
    as.integer(run_date - eval_end_date)
  } else {
    NA_integer_
  }
  no_new_reason <- if (!is.na(lag_vs_run_date_days) && lag_vs_run_date_days > 0L && !is.na(lag_vs_latest_resolved_days) && lag_vs_latest_resolved_days <= 0L) {
    sprintf("No new resolved rows beyond %s as of run_date=%s.", eval_end_chr, as.character(run_date))
  } else {
    ""
  }

  stamp <- list(
    schema_version = 1L,
    generated_utc = generated_utc,
    run_date = as.character(run_date),
    mode = as.character(mode %||% "run_day"),
    eval_window_start = as.character(eval_start_date),
    eval_window_end = eval_end_chr,
    eval_window_resolved_only = TRUE,
    latest_resolved_archive_date = latest_resolved_date,
    lag_vs_latest_resolved_days = lag_vs_latest_resolved_days,
    lag_vs_run_date_days = lag_vs_run_date_days,
    no_new_resolved_rows_reason = no_new_reason,
    backtest_file = as.character(bt_file %||% NA_character_),
    backtest_total_rows = as.integer(bt_info$total_rows %||% 0L),
    backtest_resolved_rows = as.integer(bt_info$resolved_rows %||% 0L),
    domains = domain_results
  )

  .daily_eval_atomic_write_json(file.path(output_dir, "eval_latest.json"), stamp)
  invisible(stamp)
}

read_eval_latest_stamp <- function(output_dir = if (exists("OUTPUT_DIR")) OUTPUT_DIR else "output") {
  path <- file.path(output_dir, "eval_latest.json")
  if (!file.exists(path) || !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)
  tryCatch(jsonlite::fromJSON(path, simplifyVector = FALSE), error = function(e) NULL)
}

check_eval_freshness <- function(eval_stamp = NULL,
                                 backtest_file = NULL,
                                 max_lag_days = 1L) {
  if (is.null(eval_stamp)) {
    eval_stamp <- read_eval_latest_stamp()
  }
  if (is.null(eval_stamp) || !is.list(eval_stamp)) {
    return(list(ok = FALSE, reason = "missing_eval_stamp"))
  }
  latest_resolved <- suppressWarnings(as.Date(eval_stamp$latest_resolved_archive_date %||% NA_character_))
  eval_end <- suppressWarnings(as.Date(eval_stamp$eval_window_end %||% NA_character_))
  lag <- if (!is.na(latest_resolved) && !is.na(eval_end)) as.integer(latest_resolved - eval_end) else NA_integer_
  if (is.na(lag)) {
    return(list(ok = FALSE, reason = "missing_eval_or_resolved_date", lag_days = lag))
  }
  if (lag > as.integer(max_lag_days)) {
    reason <- as.character(eval_stamp$no_new_resolved_rows_reason %||% "")
    if (nzchar(reason)) {
      return(list(ok = TRUE, reason = sprintf("lag=%d but explained: %s", lag, reason), lag_days = lag))
    }
    return(list(ok = FALSE, reason = sprintf("eval stamp lags latest resolved archive date by %d day(s)", lag), lag_days = lag))
  }
  list(ok = TRUE, reason = "fresh", lag_days = lag)
}
