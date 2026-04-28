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

.latest_walk_forward_file <- function(backtest_dir = NULL) {
  bt_dir <- as.character(backtest_dir %||% get0("SEASON_BACKTEST_RESULTS_DIR", ifnotfound = file.path("backtest", "results")))
  if (!nzchar(bt_dir) || !dir.exists(bt_dir)) return(NA_character_)
  files <- list.files(bt_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0) return(NA_character_)
  info <- file.info(files)
  mt <- suppressWarnings(as.numeric(info[["mtime"]]))
  idx <- which.max(mt)
  if (length(idx) != 1L || !is.finite(mt[[idx]])) return(NA_character_)
  as.character(files[[idx]])
}

.live_latest_backtest_meta <- function(schedule_date_used = Sys.Date()) {
  out <- list(
    file = NA_character_,
    rows = 0L,
    resolved_rows = 0L,
    resolved_non_push = 0L,
    push_rows = 0L,
    push_rate = NA_real_,
    resolved_span_days = 0L,
    source = "none",
    message = "No walk_forward file available."
  )
  if (!isTRUE(get0("LIVE_POLICY_USE_LATEST_BACKTEST_META", ifnotfound = TRUE))) {
    out$source <- "disabled"
    out$message <- "LIVE_POLICY_USE_LATEST_BACKTEST_META=FALSE"
    return(out)
  }
  f <- .latest_walk_forward_file()
  if (is.na(f) || !nzchar(f) || !file.exists(f)) return(out)

  df <- tryCatch(utils::read.csv(f, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(df) || !is.data.frame(df)) {
    out$file <- f
    out$source <- "file_error"
    out$message <- "Failed to read walk_forward file."
    return(out)
  }
  work <- df
  if (!("actual_over" %in% names(work)) && ("actual_value" %in% names(work))) {
    work$actual_over <- suppressWarnings(as.integer(work$actual_value))
  }
  resolved_mask <- if ("actual_over" %in% names(work)) {
    suppressWarnings(as.integer(work$actual_over) %in% c(0L, 1L))
  } else {
    rep(FALSE, nrow(work))
  }
  push_mask <- if ("actual_push" %in% names(work)) {
    as.logical(work$actual_push)
  } else {
    rep(FALSE, nrow(work))
  }
  resolved_non_push_mask <- resolved_mask & !push_mask

  date_col <- if ("resolved_game_date" %in% names(work)) "resolved_game_date" else if ("game_date" %in% names(work)) "game_date" else NA_character_
  resolved_dates <- if (!is.na(date_col)) suppressWarnings(as.Date(work[[date_col]])) else as.Date(character())
  resolved_dates <- resolved_dates[resolved_non_push_mask & !is.na(resolved_dates)]
  span_days <- if (length(resolved_dates) > 0) {
    as.integer(max(resolved_dates) - min(resolved_dates)) + 1L
  } else {
    0L
  }

  out$file <- as.character(f)
  out$rows <- as.integer(nrow(work))
  out$resolved_rows <- as.integer(sum(resolved_mask, na.rm = TRUE))
  out$resolved_non_push <- as.integer(sum(resolved_non_push_mask, na.rm = TRUE))
  out$push_rows <- as.integer(sum(push_mask & resolved_mask, na.rm = TRUE))
  out$push_rate <- if (out$resolved_rows > 0L) out$push_rows / out$resolved_rows else NA_real_
  out$resolved_span_days <- as.integer(span_days)
  out$source <- "latest_walk_forward"
  out$message <- sprintf(
    "Using latest walk_forward metadata (%d rows, %d resolved_non_push).",
    as.integer(out$rows),
    as.integer(out$resolved_non_push)
  )
  out
}

.invoke_scorer <- function(scorer_fn, base_args, optional_args = list()) {
  fmls <- tryCatch(names(formals(scorer_fn)), error = function(e) character())
  if (length(fmls) == 0L || "..." %in% fmls) {
    return(do.call(scorer_fn, c(base_args, optional_args)))
  }
  keep_opt <- optional_args[names(optional_args) %in% fmls]
  do.call(scorer_fn, c(base_args, keep_opt))
}

.apply_live_publish_policy <- function(results, run_date) {
  if (is.null(results) || !is.list(results)) return(results)
  if (!exists("evaluate_publish_policy", mode = "function")) return(results)

  schedule_date_used <- as.Date(results$schedule_date_used %||% run_date)
  if (is.na(schedule_date_used)) schedule_date_used <- as.Date(run_date)
  live_backtest_meta <- .live_latest_backtest_meta(schedule_date_used = schedule_date_used)

  policy <- tryCatch(
    evaluate_publish_policy(
      results = results,
      run_date = as.Date(run_date),
      schedule_date_used = schedule_date_used,
      user_supplied_date = TRUE,
      backtest_meta = live_backtest_meta,
      policy_scope = "live"
    ),
    error = function(e) {
      list(
        state = "C",
        execution_enabled = FALSE,
        execution_enabled_player_props = FALSE,
        execution_enabled_team_markets = FALSE,
        staking_enabled = FALSE,
        recommendations_enabled = FALSE,
        domain_states = list(player_props = "C", team_markets = "C", overall = "C"),
        domain_execution_gate_reasons_player_props = as.character(conditionMessage(e)),
        domain_execution_gate_reasons_team_markets = as.character(conditionMessage(e)),
        structural_failures = conditionMessage(e),
        structural_reasons = conditionMessage(e),
        execution_gate_reasons = conditionMessage(e),
        advisory = character(),
        advisory_reasons = character(),
        governance_rows = tibble::tibble(metric = "Live policy error", value = as.character(conditionMessage(e))),
        dq_rows = tibble::tibble(severity = "critical", category = "publish_policy", message = as.character(conditionMessage(e))),
        coverage_by_game = tibble::tibble(),
        compatibility_rows = tibble::tibble(),
        compatibility_summary = list(enabled = TRUE, scope = "live", message = as.character(conditionMessage(e))),
        compatibility_report = list(game_metrics = tibble::tibble(), side_mix_metrics = tibble::tibble(), baseline_stats = tibble::tibble())
      )
    }
  )

  if (exists("append_prop_coverage_telemetry", mode = "function")) {
    policy <- tryCatch(append_prop_coverage_telemetry(policy, results = results), error = function(e) policy)
  }
  if (exists("append_runtime_feed_health", mode = "function")) {
    policy <- tryCatch(append_runtime_feed_health(policy), error = function(e) policy)
  }

  results$publish_policy <- policy
  results$compatibility_report <- policy$compatibility_report %||% list(
    game_metrics = tibble::tibble(),
    side_mix_metrics = tibble::tibble(),
    baseline_stats = tibble::tibble()
  )
  results$publish_state <- as.character(policy$state %||% "C")
  results$execution_enabled <- isTRUE(policy$execution_enabled)
  results$execution_enabled_player_props <- isTRUE(policy$execution_enabled_player_props %||% results$execution_enabled)
  results$execution_enabled_team_markets <- isTRUE(policy$execution_enabled_team_markets %||% results$execution_enabled)
  results$staking_enabled <- isTRUE(policy$staking_enabled)
  results$recommendations_enabled <- isTRUE(policy$recommendations_enabled %||% results$execution_enabled)
  if (is.null(results$meta) || !is.list(results$meta)) results$meta <- list()
  results$meta$publish_state <- as.character(results$publish_state)
  results$meta$execution_enabled <- isTRUE(results$execution_enabled)
  results$meta$execution_enabled_player_props <- isTRUE(results$execution_enabled_player_props)
  results$meta$execution_enabled_team_markets <- isTRUE(results$execution_enabled_team_markets)
  results$meta$domain_states <- policy$domain_states %||% list(
    player_props = ifelse(isTRUE(results$execution_enabled_player_props), "A", "B"),
    team_markets = ifelse(isTRUE(results$execution_enabled_team_markets), "A", "B"),
    overall = as.character(results$publish_state)
  )
  results$meta$compatibility_summary <- policy$compatibility_summary %||% list()
  results$meta$staking_enabled <- isTRUE(results$staking_enabled)
  results$meta$recommendations_enabled <- isTRUE(results$recommendations_enabled)
  results$meta$team_market_domain_disabled <- isTRUE(policy$team_market_domain_disabled %||% FALSE)
  results$meta$backtest_file <- as.character(live_backtest_meta$file %||% NA_character_)
  results$meta$backtest_rows <- as.integer(live_backtest_meta$rows %||% 0L)
  results$meta$backtest_resolved_rows <- as.integer(live_backtest_meta$resolved_rows %||% 0L)
  results$meta$backtest_resolved_non_push <- as.integer(live_backtest_meta$resolved_non_push %||% live_backtest_meta$resolved_rows %||% 0L)
  results$meta$backtest_span_days <- as.integer(live_backtest_meta$resolved_span_days %||% 0L)
  results$meta$live_backtest_meta_source <- as.character(live_backtest_meta$source %||% "none")
  results$meta$live_backtest_meta_message <- as.character(live_backtest_meta$message %||% "")
  results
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

.classify_live_error <- function(e) {
  msg <- conditionMessage(e)
  if (grepl("timeout|timed out|elapsed time limit|429|503|connection|resolve|reset|refused", msg, ignore.case = TRUE)) return("transient")
  if (grepl("config|schema|missing.*function|not found|could not find|undefined", msg, ignore.case = TRUE)) return("fatal")
  "unknown"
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
  publish_policy <- file.path(root, "R", "publish_policy.R")
  prob_contract <- file.path(root, "R", "probability_contract.R")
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
  if (file.exists(publish_policy)) tryCatch(source(publish_policy), error = function(e) invisible(NULL))
  if (file.exists(prob_contract)) tryCatch(source(prob_contract), error = function(e) invisible(NULL))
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
  .heavy_timeout <- if (exists("LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC")) LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC else 90L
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
      runtime_context_cache_ttl_sec = runtime_context_cache_ttl_sec,
      heavy_context_timeout_sec = .heavy_timeout
    )
  )
  contract_summary <- list(total_rows = 0L, fallback_rows = 0L, fallback_rate = NA_real_, by_frame = data.frame())
  if (exists("apply_results_probability_contract", mode = "function")) {
    results <- apply_results_probability_contract(results = results, context = "run_live_loop")
  }
  if (exists("probability_contract_fallback_summary", mode = "function")) {
    contract_summary <- probability_contract_fallback_summary(results)
  }
  results <- .apply_live_publish_policy(results, run_date = run_date)
  t_score <- as.numeric((proc.time() - t0)[["elapsed"]])

  score_completed_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  if (is.null(results$meta) || !is.list(results$meta)) results$meta <- list()
  results$meta$run_timestamp_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  results$meta$score_completed_utc <- score_completed_utc
  results$meta$league_date <- as.character(run_date)
  results$meta$input_snapshot_hash <- as.character(
    if (exists("compute_results_snapshot_hash", mode = "function")) compute_results_snapshot_hash(results) else NA_character_
  )
  results$meta$calibration_artifact_hash <- as.character(
    if (exists("compute_calibration_artifact_hash", mode = "function")) compute_calibration_artifact_hash() else NA_character_
  )
  results$meta$backtest_file_hash <- as.character(
    if (exists("compute_backtest_file_hash", mode = "function")) compute_backtest_file_hash((results$meta %||% list())$backtest_file %||% NA_character_) else NA_character_
  )
  results$meta$pipeline_version_hash <- as.character(
    if (exists("compute_pipeline_version_hash", mode = "function")) compute_pipeline_version_hash() else NA_character_
  )
  results$meta$cache_provenance <- as.character({
    rc <- results$runtime_context_cache %||% list()
    if (length(rc) == 0) {
      "live:no_runtime_context_cache"
    } else {
      sprintf(
        "live:hit=%s;age_sec=%s;ttl_sec=%s",
        as.character(isTRUE(rc$hit)),
        as.character(suppressWarnings(as.numeric(rc$age_sec %||% NA_real_))),
        as.character(suppressWarnings(as.numeric(rc$ttl_sec %||% NA_real_)))
      )
    }
  })
  results$meta$published_probability_contract <- list(
    player_props_primary = "prob_over_recal",
    team_markets_primary = "blended_prob_over",
    fallback_rows = as.integer(contract_summary$fallback_rows %||% 0L),
    total_rows = as.integer(contract_summary$total_rows %||% 0L),
    fallback_rate = suppressWarnings(as.numeric(contract_summary$fallback_rate %||% NA_real_))
  )

  if (exists("assert_publish_policy_immutable", mode = "function")) {
    assert_publish_policy_immutable(results = results, context = "live_loop_pre_render")
  }

  live_table_rows <- tryCatch(nrow(as.data.frame(results$live_market_table %||% data.frame())), error = function(e) 0L)

  ## Build timing + meta BEFORE the single render call so the HTML includes timing data.
  t_pre_render <- as.numeric((proc.time() - t_cycle0)[["elapsed"]])
  results$live_loop_timing <- tibble::tibble(
    step = c("score_live", "render_live_html", "cycle_total"),
    elapsed_sec = c(t_score, NA_real_, t_pre_render)
  )
  results$live_loop_meta <- list(
    mode = "lightweight_live_loop",
    refresh_seconds = as.integer(refresh_seconds),
    heavy_steps_skipped = "backtest_csv,evaluate_model,postgame_accuracy",
    live_rows = as.integer(live_table_rows),
    heavy_context_cache = results$runtime_context_cache %||% list()
  )
  results$meta$active_slate_date <- as.character(run_date)
  results$meta$requested_date <- as.character(run_date)
  results$meta$n_live <- as.integer(live_table_rows)
  results$meta$model_verdict <- as.character((results$publish_policy %||% list())$model_verdict %||%
    ifelse(identical(as.character(results$publish_state %||% "C"), "A"), "TRADE",
      ifelse(identical(as.character(results$publish_state %||% "C"), "C"), "BLOCK", "WATCH")))
  results$meta$staking_block_reasons <- as.character(paste(unique((results$publish_policy %||% list())$staking_block_reasons %||%
    (results$publish_policy %||% list())$execution_gate_reasons %||% character()), collapse = " | "))
  results$meta$raw_probability_defect_count <- as.integer((results$publish_policy %||% list())$raw_probability_defect_count %||% 0L)
  results$meta$blocked_segment_count <- as.integer((results$publish_policy %||% list())$blocked_segment_count %||% 0L)

  t1 <- proc.time()
  renderer_fn(
    results = results,
    run_date = run_date,
    output_path = output_path,
    refresh_seconds = refresh_seconds
  )
  t_render <- as.numeric((proc.time() - t1)[["elapsed"]])
  t_total <- as.numeric((proc.time() - t_cycle0)[["elapsed"]])
  if (exists("assert_publish_policy_immutable", mode = "function")) {
    assert_publish_policy_immutable(results = results, context = "live_loop_post_render")
  }
  ## Update timing with actual render duration (for logging; HTML already written).
  results$live_loop_timing$elapsed_sec <- c(t_score, t_render, t_total)

  log_lines <- c(
    sprintf("timestamp_utc=%s", format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
    sprintf("run_date=%s", as.character(run_date)),
    sprintf("output_path=%s", as.character(output_path)),
    sprintf("refresh_seconds=%d", as.integer(refresh_seconds)),
    sprintf("n_sim=%d", as.integer(live_n_sim)),
    sprintf("force_refresh=%s", as.character(isTRUE(force_refresh))),
    sprintf("live_rows=%d", as.integer(live_table_rows)),
    sprintf("publish_state=%s", as.character(results$publish_state %||% "C")),
    sprintf("execution_enabled=%s", as.character(isTRUE(results$execution_enabled))),
    sprintf("execution_enabled_player_props=%s", as.character(isTRUE(results$execution_enabled_player_props %||% FALSE))),
    sprintf("execution_enabled_team_markets=%s", as.character(isTRUE(results$execution_enabled_team_markets %||% FALSE))),
    sprintf("staking_enabled=%s", as.character(isTRUE(results$staking_enabled))),
    sprintf("recommendations_enabled=%s", as.character(isTRUE(results$recommendations_enabled))),
    sprintf("active_slate_date=%s", as.character((results$meta %||% list())$active_slate_date %||% NA_character_)),
    sprintf("requested_date=%s", as.character((results$meta %||% list())$requested_date %||% NA_character_)),
    sprintf("model_verdict=%s", as.character((results$meta %||% list())$model_verdict %||% NA_character_)),
    sprintf("staking_block_reasons=%s", as.character((results$meta %||% list())$staking_block_reasons %||% "")),
    sprintf("raw_probability_defect_count=%s", as.character((results$meta %||% list())$raw_probability_defect_count %||% 0L)),
    sprintf("blocked_segment_count=%s", as.character((results$meta %||% list())$blocked_segment_count %||% 0L)),
    sprintf("domain_state_player_props=%s", as.character(((results$publish_policy %||% list())$domain_states %||% list())$player_props %||% NA_character_)),
    sprintf("domain_state_team_markets=%s", as.character(((results$publish_policy %||% list())$domain_states %||% list())$team_markets %||% NA_character_)),
    sprintf("live_backtest_meta_source=%s", as.character((results$meta %||% list())$live_backtest_meta_source %||% "none")),
    sprintf("live_backtest_meta_message=%s", as.character((results$meta %||% list())$live_backtest_meta_message %||% "")),
    sprintf("input_snapshot_hash=%s", as.character((results$meta %||% list())$input_snapshot_hash %||% NA_character_)),
    sprintf("calibration_artifact_hash=%s", as.character((results$meta %||% list())$calibration_artifact_hash %||% NA_character_)),
    sprintf("backtest_file_hash=%s", as.character((results$meta %||% list())$backtest_file_hash %||% NA_character_)),
    sprintf("pipeline_version_hash=%s", as.character((results$meta %||% list())$pipeline_version_hash %||% NA_character_)),
    sprintf("cache_provenance=%s", as.character((results$meta %||% list())$cache_provenance %||% "")),
    sprintf("published_prob_contract_fallback_rows=%s", as.character(((results$meta %||% list())$published_probability_contract %||% list())$fallback_rows %||% 0L)),
    sprintf("team_market_domain_disabled=%s", as.character(isTRUE((results$publish_policy %||% list())$team_market_domain_disabled))),
    sprintf("execution_gate_reasons=%s", paste(as.character((results$publish_policy %||% list())$execution_gate_reasons %||% character()), collapse = " | ")),
    sprintf("structural_failures=%s", paste(as.character((results$publish_policy %||% list())$structural_failures %||% character()), collapse = " | ")),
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

run_live_loop <- function(run_date = NULL,
                          once = FALSE,
                          interval_seconds = NULL,
                          max_cycles = NULL,
                          output_path = NULL,
                          quiet = FALSE) {
  .load_live_loop_dependencies()
  ## Resolve date using active-slate logic (don't skip while prior slate has live games)
  .auto_date <- is.null(run_date)
  if (.auto_date) {
    run_date <- if (exists("get_active_slate_date_et", mode = "function")) {
      tryCatch(get_active_slate_date_et(), error = function(e) Sys.Date())
    } else {
      Sys.Date()
    }
  }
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
  transient_retries <- 0L
  max_transient <- if (exists("LIVE_LOOP_MAX_TRANSIENT_RETRIES")) LIVE_LOOP_MAX_TRANSIENT_RETRIES else 5L
  fatal_exit <- if (exists("LIVE_LOOP_FATAL_EXIT")) isTRUE(LIVE_LOOP_FATAL_EXIT) else TRUE
  repeat {
    cyc <- cyc + 1L
    ## Re-resolve date each cycle so the loop advances when prior slate finishes
    if (.auto_date && exists("get_active_slate_date_et", mode = "function")) {
      run_date <- tryCatch(get_active_slate_date_et(), error = function(e) run_date)
    }
    cycle_ok <- tryCatch({
      run_live_loop_once(
        run_date = run_date,
        output_path = output_path,
        refresh_seconds = interval_seconds,
        force_refresh = NULL,
        quiet = quiet,
        runtime_context_cache = runtime_context_cache,
        runtime_context_cache_ttl_sec = cache_ttl_sec
      )
      transient_retries <- 0L
      TRUE
    }, error = function(e) {
      err_class <- .classify_live_error(e)
      if (err_class == "fatal") {
        log_error("[LIVE_LOOP] Fatal error (cycle %d): %s", cyc, conditionMessage(e))
        if (fatal_exit) return("FATAL")
      } else if (err_class == "transient") {
        log_warn("[LIVE_LOOP] Transient error (cycle %d, retry %d/%d): %s", cyc, transient_retries + 1L, max_transient, conditionMessage(e))
      } else {
        log_warn("[LIVE_LOOP] Unknown error (cycle %d, retry %d/%d): %s", cyc, transient_retries + 1L, max_transient, conditionMessage(e))
      }
      err_class
    })
    if (identical(cycle_ok, "FATAL")) break
    if (is.character(cycle_ok) && cycle_ok %in% c("transient", "unknown")) {
      transient_retries <- transient_retries + 1L
      if (transient_retries >= max_transient) {
        log_error("[LIVE_LOOP] Max transient retries (%d) exceeded. Escalating.", max_transient)
        break
      }
    }
    .save_runtime_context_cache(runtime_context_cache, cache_file = cache_file)
    if (isTRUE(once)) break
    if (max_cycles > 0L && cyc >= max_cycles) break
    Sys.sleep(interval_seconds)
  }
  invisible(TRUE)
}

if (!tolower(Sys.getenv("RUN_LIVE_LOOP_SOURCE_ONLY", unset = "false")) %in% c("1", "true", "yes")) {
  .cli_date_raw <- .flag_value("date", "")
  if (nzchar(.cli_date_raw)) {
    run_date <- suppressWarnings(as.Date(.cli_date_raw))
    if (is.na(run_date)) stop("Invalid --date. Use YYYY-MM-DD.")
  } else {
    ## No explicit date: pass NULL so run_live_loop() auto-resolves via
    ## get_active_slate_date_et() each cycle (won't skip to next day while games live)
    run_date <- NULL
  }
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
