#!/usr/bin/env Rscript
## =============================================================================
## Lightweight NBA Live In-Game Loop
## =============================================================================
## Runs only live scoring + live HTML render.
## It intentionally does NOT rebuild backtests, postgame accuracy, or evaluations.
##
## Usage:
##   Rscript scripts/run_live_loop.R --once
##   Rscript scripts/run_live_loop.R --date=2026-02-24 --interval=60
##   Rscript scripts/run_live_loop.R --max_cycles=0
## =============================================================================

args <- commandArgs(trailingOnly = TRUE)
`%||%` <- function(x, y) if (!is.null(x)) x else y
.LIVE_LOOP_PROJECT_ROOT <- local({
  wd <- getwd()
  if (file.exists(file.path(wd, "config.R"))) {
    wd
  } else if (file.exists(file.path(wd, "..", "config.R"))) {
    normalizePath(file.path(wd, ".."), winslash = "/", mustWork = FALSE)
  } else {
    wd
  }
})

.flag_value <- function(flag, default = NULL) {
  hit <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^--", flag, "="), "", hit[1])
}
.has_flag <- function(flag) any(args == paste0("--", flag))

.invoke_scorer <- function(scorer_fn, base_args, optional_args = list()) {
  fmls <- tryCatch(names(formals(scorer_fn)), error = function(e) character())
  if (length(fmls) == 0L || "..." %in% fmls) {
    return(do.call(scorer_fn, c(base_args, optional_args)))
  }
  keep_opt <- optional_args[names(optional_args) %in% fmls]
  do.call(scorer_fn, c(base_args, keep_opt))
}

.write_live_loop_log <- function(output_dir, lines) {
  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)
  path <- file.path(output_dir, "live_loop_latest.log")
  tmp <- paste0(path, ".tmp")
  writeLines(lines, tmp, useBytes = TRUE)
  ok <- file.rename(tmp, path)
  if (!isTRUE(ok)) {
    file.copy(tmp, path, overwrite = TRUE)
    unlink(tmp, force = TRUE)
  }
  invisible(path)
}

.collect_runtime_context_cache_entries <- function(cache_env) {
  if (!is.environment(cache_env)) return(list())
  keys <- ls(envir = cache_env, all.names = FALSE)
  if (length(keys) == 0) return(list())
  out <- list()
  for (k in keys) {
    v <- get(k, envir = cache_env, inherits = FALSE)
    if (!is.list(v)) next
    req <- c("created_at", "schedule_date_used", "season", "logs", "injuries", "player_rates", "corr_matrix")
    if (!all(req %in% names(v))) next
    out[[k]] <- v
  }
  out
}

.load_runtime_context_cache <- function(cache_env, cache_file, ttl_sec = 900) {
  if (!is.environment(cache_env)) return(list(loaded = 0L, path = cache_file))
  if (is.null(cache_file) || !nzchar(as.character(cache_file)) || !file.exists(cache_file)) {
    return(list(loaded = 0L, path = cache_file))
  }
  payload <- tryCatch(readRDS(cache_file), error = function(e) NULL)
  entries <- payload$entries %||% payload
  if (!is.list(entries) || length(entries) == 0) return(list(loaded = 0L, path = cache_file))
  ttl_sec <- suppressWarnings(as.numeric(ttl_sec))
  if (!is.finite(ttl_sec) || ttl_sec < 0) ttl_sec <- 900

  now_ts <- Sys.time()
  loaded <- 0L
  for (nm in names(entries)) {
    ent <- entries[[nm]]
    if (!is.list(ent) || is.null(ent$created_at)) next
    age_sec <- suppressWarnings(as.numeric(difftime(now_ts, ent$created_at, units = "secs")))
    if (!is.finite(age_sec) || age_sec > ttl_sec) next
    assign(nm, ent, envir = cache_env)
    loaded <- loaded + 1L
  }
  list(loaded = as.integer(loaded), path = cache_file)
}

.save_runtime_context_cache <- function(cache_env, cache_file) {
  if (!is.environment(cache_env)) return(invisible(FALSE))
  if (is.null(cache_file) || !nzchar(as.character(cache_file))) return(invisible(FALSE))
  entries <- .collect_runtime_context_cache_entries(cache_env)
  if (length(entries) == 0L) return(invisible(FALSE))
  dir.create(dirname(cache_file), recursive = TRUE, showWarnings = FALSE)
  tmp <- paste0(cache_file, ".tmp")
  saveRDS(list(saved_at_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"), entries = entries), tmp)
  ok <- file.rename(tmp, cache_file)
  if (!isTRUE(ok)) {
    file.copy(tmp, cache_file, overwrite = TRUE)
    unlink(tmp, force = TRUE)
  }
  invisible(TRUE)
}

.load_live_loop_dependencies <- function() {
  root <- .LIVE_LOOP_PROJECT_ROOT %||% getwd()
  cfg <- file.path(root, "config.R")
  util <- file.path(root, "R", "nba_utils.R")
  data_validation <- file.path(root, "R", "data_validation.R")
  id_registry <- file.path(root, "R", "id_registry.R")
  espn <- file.path(root, "R", "espn_scoreboard.R")
  metrics <- file.path(root, "NBAmetrics.R")
  logging <- file.path(root, "R", "logging.R")
  prop_api <- file.path(root, "R", "prop_odds_api.R")
  sim <- file.path(root, "NBAsimulation.R")
  mkt <- file.path(root, "NBAmarket.R")
  if (!file.exists(cfg)) stop(sprintf("config.R not found under %s", root))
  source(cfg)
  if (file.exists(espn)) tryCatch(source(espn), error = function(e) invisible(NULL))
  if (file.exists(util)) tryCatch(source(util), error = function(e) invisible(NULL))
  if (file.exists(data_validation)) tryCatch(source(data_validation), error = function(e) invisible(NULL))
  if (file.exists(id_registry)) tryCatch(source(id_registry), error = function(e) invisible(NULL))
  if (file.exists(logging)) tryCatch(source(logging), error = function(e) invisible(NULL))
  if (file.exists(metrics)) tryCatch(source(metrics), error = function(e) invisible(NULL))
  if (file.exists(prop_api)) tryCatch(source(prop_api), error = function(e) invisible(NULL))
  if (!exists("score_games_today", mode = "function")) source(sim)
  if (!exists("render_live_latest_html", mode = "function")) source(mkt)
  invisible(TRUE)
}

run_live_loop_once <- function(run_date = Sys.Date(),
                               output_path = NULL,
                               refresh_seconds = NULL,
                               force_refresh = NULL,
                               scorer_fn = NULL,
                               renderer_fn = NULL,
                               quiet = FALSE,
                               runtime_context_cache = NULL,
                               runtime_context_cache_ttl_sec = NULL) {
  run_date <- as.Date(run_date)
  .load_live_loop_dependencies()

  output_dir <- OUTPUT_DIR %||% "output"
  if (is.null(output_path) || !nzchar(as.character(output_path))) {
    output_path <- file.path(output_dir, "live_latest.html")
  }
  if (is.null(refresh_seconds) || is.na(suppressWarnings(as.integer(refresh_seconds)))) {
    refresh_seconds <- as.integer(LIVE_REFRESH_SECONDS %||% 60L)
  }
  if (is.null(force_refresh)) {
    force_refresh <- isTRUE(get0("LIVE_LOOP_FORCE_REFRESH", ifnotfound = FALSE))
  }
  refresh_seconds <- max(15L, as.integer(refresh_seconds))
  live_n_sim <- suppressWarnings(as.integer(get0("LIVE_SIMULATION_COUNT", ifnotfound = SIMULATION_COUNT)))
  if (!is.finite(live_n_sim) || live_n_sim < 1000L) live_n_sim <- suppressWarnings(as.integer(SIMULATION_COUNT))
  if (!is.finite(live_n_sim) || live_n_sim < 1000L) live_n_sim <- 4000L
  if (is.null(runtime_context_cache_ttl_sec) || !is.finite(suppressWarnings(as.numeric(runtime_context_cache_ttl_sec)))) {
    runtime_context_cache_ttl_sec <- suppressWarnings(as.numeric(LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS %||% 900))
  }
  if (!is.finite(runtime_context_cache_ttl_sec) || runtime_context_cache_ttl_sec < 0) runtime_context_cache_ttl_sec <- 900

  scorer_fn <- scorer_fn %||% get("score_games_today", mode = "function")
  renderer_fn <- renderer_fn %||% get("render_live_latest_html", mode = "function")

  t_cycle0 <- proc.time()
  t0 <- proc.time()
  results <- .invoke_scorer(
    scorer_fn = scorer_fn,
    base_args = list(
      date = run_date,
      n_sim = live_n_sim,
      force_refresh = isTRUE(force_refresh),
      live_mode = TRUE,
      hide_finished = LIVE_HIDE_FINISHED_GAMES
    ),
    optional_args = list(
      only_live_games = TRUE,
      allow_rollover = FALSE,
      runtime_context_cache = runtime_context_cache,
      runtime_context_cache_ttl_sec = runtime_context_cache_ttl_sec
    )
  )
  t_score <- as.numeric((proc.time() - t0)[["elapsed"]])

  score_completed_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  if (is.null(results$meta) || !is.list(results$meta)) results$meta <- list()
  results$meta$run_timestamp_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  results$meta$score_completed_utc <- score_completed_utc
  results$meta$league_date <- as.character(run_date)

  live_table_rows <- tryCatch(nrow(as.data.frame(results$live_market_table %||% data.frame())), error = function(e) 0L)
  t1 <- proc.time()
  renderer_fn(
    results = results,
    run_date = run_date,
    output_path = output_path,
    refresh_seconds = refresh_seconds
  )
  t_render <- as.numeric((proc.time() - t1)[["elapsed"]])
  t_total <- as.numeric((proc.time() - t_cycle0)[["elapsed"]])

  results$live_loop_timing <- tibble::tibble(
    step = c("score_live", "render_live_html", "cycle_total"),
    elapsed_sec = c(t_score, t_render, t_total)
  )
  results$live_loop_meta <- list(
    mode = "lightweight_live_loop",
    refresh_seconds = as.integer(refresh_seconds),
    heavy_steps_skipped = "backtest_csv,evaluate_model,postgame_accuracy",
    live_rows = as.integer(live_table_rows),
    heavy_context_cache = results$runtime_context_cache %||% list()
  )

  # Re-render with timing attached (keeps output deterministic per completed cycle).
  renderer_fn(
    results = results,
    run_date = run_date,
    output_path = output_path,
    refresh_seconds = refresh_seconds
  )

  log_lines <- c(
    sprintf("timestamp_utc=%s", format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
    sprintf("run_date=%s", as.character(run_date)),
    sprintf("output_path=%s", as.character(output_path)),
    sprintf("refresh_seconds=%d", as.integer(refresh_seconds)),
    sprintf("n_sim=%d", as.integer(live_n_sim)),
    sprintf("force_refresh=%s", as.character(isTRUE(force_refresh))),
    sprintf("live_rows=%d", as.integer(live_table_rows)),
    "scoring_scope=only_live_games",
    sprintf(
      "fast_exit_no_live=%s",
      as.character(
        isTRUE(as.integer(live_table_rows) == 0L) &&
          grepl("No in-progress games", as.character(results$availability_reason %||% ""), fixed = TRUE)
      )
    ),
    sprintf(
      "heavy_context_cache_hit=%s",
      as.character(isTRUE((results$runtime_context_cache %||% list())$hit))
    ),
    sprintf(
      "heavy_context_cache_age_sec=%s",
      as.character(formatC(
        suppressWarnings(as.numeric((results$runtime_context_cache %||% list())$age_sec %||% NA_real_)),
        digits = 6, format = "f"
      ))
    ),
    sprintf(
      "heavy_context_cache_ttl_sec=%s",
      as.character(formatC(
        suppressWarnings(as.numeric((results$runtime_context_cache %||% list())$ttl_sec %||% runtime_context_cache_ttl_sec)),
        digits = 6, format = "f"
      ))
    ),
    sprintf("score_live_elapsed_sec=%.6f", t_score),
    sprintf("render_elapsed_sec=%.6f", t_render),
    sprintf("cycle_total_elapsed_sec=%.6f", t_total),
    "heavy_steps_skipped=backtest_csv,evaluate_model,postgame_accuracy"
  )
  .write_live_loop_log(dirname(output_path), log_lines)

  if (!isTRUE(quiet)) {
    cat(sprintf(
      "Live loop cycle complete: date=%s live_rows=%d score=%.2fs render=%.2fs total=%.2fs cache_hit=%s output=%s\n",
      as.character(run_date), as.integer(live_table_rows), t_score, t_render, t_total,
      as.character(isTRUE((results$runtime_context_cache %||% list())$hit)),
      output_path
    ))
    if (grepl("No in-progress games", as.character(results$availability_reason %||% ""), fixed = TRUE)) {
      cat("Live loop note: no in-progress games; fast-exit path skipped heavy context and simulation.\n")
    }
  }

  invisible(list(
    results = results,
    output_path = output_path,
    live_rows = as.integer(live_table_rows),
    timing = results$live_loop_timing,
    cycle_elapsed_sec = t_total
  ))
}

run_live_loop <- function(run_date = Sys.Date(),
                          once = FALSE,
                          interval_seconds = NULL,
                          max_cycles = NULL,
                          output_path = NULL,
                          quiet = FALSE) {
  .load_live_loop_dependencies()
  if (is.null(interval_seconds) || is.na(suppressWarnings(as.integer(interval_seconds)))) {
    interval_seconds <- as.integer(LIVE_REFRESH_SECONDS %||% 60L)
  }
  if (is.null(max_cycles) || is.na(suppressWarnings(as.integer(max_cycles)))) {
    max_cycles <- as.integer(LIVE_LOOP_MAX_CYCLES_DEFAULT %||% 0L)
  }
  interval_seconds <- max(15L, as.integer(interval_seconds))
  max_cycles <- max(0L, as.integer(max_cycles))
  runtime_context_cache <- new.env(parent = emptyenv())
  cache_ttl_sec <- suppressWarnings(as.numeric(LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS %||% 900))
  if (!is.finite(cache_ttl_sec) || cache_ttl_sec < 0) cache_ttl_sec <- 900
  cache_file <- as.character(LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE %||% file.path("output", "live_heavy_context_cache.rds"))
  cache_load <- .load_runtime_context_cache(runtime_context_cache, cache_file = cache_file, ttl_sec = cache_ttl_sec)
  if (!isTRUE(quiet) && as.integer(cache_load$loaded %||% 0L) > 0L) {
    cat(sprintf("Loaded %d live heavy-context cache entr%s from %s\n",
                as.integer(cache_load$loaded), ifelse(as.integer(cache_load$loaded) == 1L, "y", "ies"), as.character(cache_file)))
  }

  cyc <- 0L
  repeat {
    cyc <- cyc + 1L
    run_live_loop_once(
      run_date = run_date,
      output_path = output_path,
      refresh_seconds = interval_seconds,
      force_refresh = NULL,
      quiet = quiet,
      runtime_context_cache = runtime_context_cache,
      runtime_context_cache_ttl_sec = cache_ttl_sec
    )
    .save_runtime_context_cache(runtime_context_cache, cache_file = cache_file)
    if (isTRUE(once)) break
    if (max_cycles > 0L && cyc >= max_cycles) break
    Sys.sleep(interval_seconds)
  }
  invisible(TRUE)
}

if (!tolower(Sys.getenv("RUN_LIVE_LOOP_SOURCE_ONLY", unset = "false")) %in% c("1", "true", "yes")) {
  run_date <- suppressWarnings(as.Date(.flag_value("date", format(Sys.Date(), "%Y-%m-%d"))))
  if (is.na(run_date)) stop("Invalid --date. Use YYYY-MM-DD.")
  once <- .has_flag("once")
  interval_seconds <- suppressWarnings(as.integer(.flag_value("interval", Sys.getenv("LIVE_REFRESH_SECONDS", unset = ""))))
  max_cycles <- suppressWarnings(as.integer(.flag_value("max_cycles", Sys.getenv("LIVE_LOOP_MAX_CYCLES_DEFAULT", unset = ""))))
  output_path <- .flag_value("output", file.path("output", "live_latest.html"))
  quiet <- .has_flag("quiet")

  run_live_loop(
    run_date = run_date,
    once = once,
    interval_seconds = interval_seconds,
    max_cycles = max_cycles,
    output_path = output_path,
    quiet = quiet
  )
}
