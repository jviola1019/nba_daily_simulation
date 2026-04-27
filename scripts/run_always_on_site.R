## =============================================================================
## Always-On NBA Site Runner
## =============================================================================
## Starts:
## - continuous snapshot updater loop
## - lightweight HTTP server with JSON endpoints + HTML shell
##
## Usage:
##   Rscript scripts/run_always_on_site.R
##   Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080
## =============================================================================

args <- commandArgs(trailingOnly = TRUE)
`%||%` <- function(x, y) if (!is.null(x)) x else y

.flag_value <- function(flag, default = NULL) {
  hit <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^--", flag, "="), "", hit[1])
}
.has_flag <- function(flag) any(args == paste0("--", flag))

source("config.R")
source(file.path("R", "espn_scoreboard.R"))
source(file.path("R", "nba_utils.R"))
tryCatch(source(file.path("R", "playoffs.R")), error = function(e) {
  message("Note: Could not source R/playoffs.R: ", conditionMessage(e))
})
for (.s16_file in c("clv_tracking.R", "sgp_engine.R", "blowout_model.R",
                    "late_news_detector.R", "usage_reallocation.R",
                    "referee_ingestion.R")) {
  tryCatch(source(file.path("R", .s16_file)), error = function(e) {
    message("Note: Could not source R/", .s16_file, ": ", conditionMessage(e))
  })
}
source("NBAsimulation.R")
tryCatch(source(file.path("R", "models", "model_prod.R")), error = function(e) {
  message("Note: Could not source R/models/model_prod.R: ", conditionMessage(e))
})
source("NBAmarket.R")
source(file.path("R", "always_on_site.R"))
tryCatch(source(file.path("R", "postgame_accuracy.R")), error = function(e) {
  message("Note: Could not source postgame_accuracy.R: ", conditionMessage(e))
})
tryCatch(source(file.path("R", "team_distribution_validation.R")), error = function(e) {
  message("Note: Could not source team_distribution_validation.R: ", conditionMessage(e))
})

## Startup validation (Sprint 23): verify critical functions loaded
.required_fns <- c("score_games_today", "nba_write_snapshot_files",
                    "nba_load_snapshot_bundle", "nba_update_once",
                    "nba_schedule_updates", "render_nba_latest_html")
.missing_fns <- .required_fns[!sapply(.required_fns, exists, mode = "function")]
if (length(.missing_fns) > 0) {
  stop("Startup validation failed — missing required functions: ",
       paste(.missing_fns, collapse = ", "),
       "\nCheck that all source() calls above completed without error.")
}
rm(.required_fns, .missing_fns)

if (!requireNamespace("httpuv", quietly = TRUE)) {
  stop("Package 'httpuv' is required to run the always-on site.")
}
if (!requireNamespace("later", quietly = TRUE)) {
  stop("Package 'later' is required to run the update scheduler.")
}

host <- .flag_value("host", Sys.getenv("ALWAYS_ON_HOST", unset = "127.0.0.1"))
## Railway (and other PaaS) injects PORT dynamically — read it first, then
## ALWAYS_ON_PORT for self-hosted, then fall back to 8080.
port <- suppressWarnings(as.integer(.flag_value("port",
  Sys.getenv("PORT", Sys.getenv("ALWAYS_ON_PORT", unset = "8080")))))
if (is.na(port) || port < 1 || port > 65535) stop("Invalid --port value.")

run_day_script <- .flag_value("run_day_script", Sys.getenv("RUN_DAY_SCRIPT", unset = "run_day.R"))
tz <- Sys.getenv("TZ", unset = TIMEZONE %||% "America/Chicago")
if (!nzchar(tz)) tz <- "America/Chicago"
output_dir <- OUTPUT_DIR %||% "output"

keep_history <- nba_bool_env("KEEP_HISTORY", FALSE)
history_retention <- nba_int_env("HISTORY_RETENTION", 200L, min_value = 1L)

## Startup cache hygiene (Sprint 23)
tryCatch({
  pruned <- nba_prune_cache_files()
  if (pruned > 0L) message(sprintf("Cache hygiene: pruned %d stale files", pruned))
}, error = function(e) message("Cache hygiene skipped: ", conditionMessage(e)))
run_scheduler <- !.has_flag("no_scheduler")
skip_prime <- .has_flag("skip-prime")

cat("\n=================================================================\n")
cat("  NBA ALWAYS-ON WEBSITE\n")
cat("=================================================================\n")
cat(sprintf("  Host:                 %s\n", host))
cat(sprintf("  Port:                 %d\n", as.integer(port)))
cat(sprintf("  Output dir:           %s\n", output_dir))
cat(sprintf("  Timezone:             %s\n", tz))
cat(sprintf("  run_day script:       %s\n", run_day_script))
cat(sprintf("  KEEP_HISTORY:         %s\n", ifelse(keep_history, "TRUE", "FALSE")))
cat(sprintf("  HISTORY_RETENTION:    %d\n", as.integer(history_retention)))
cat(sprintf("  Scheduler:            %s\n", ifelse(run_scheduler, "ON", "OFF")))
cat(sprintf("  Skip prime:           %s\n", ifelse(skip_prime, "YES", "NO")))
cat("=================================================================\n\n")

refresh_once <- function() {
  nba_update_once(
    output_dir = output_dir,
    run_day_script = run_day_script,
    tz = tz,
    keep_history = keep_history,
    history_retention = history_retention
  )
}

## Defer prime so the HTTP server starts first.
## httpuv::runServer() drives the later event loop — the callback runs
## after the server is already accepting connections.  This lets Railway's
## health check receive a 200 immediately rather than timing out waiting
## for a full simulation to finish before the port is open.
if (!skip_prime && !run_scheduler) {
  later::later(function() {
    cat("Priming initial snapshot (deferred)...\n")
    prime <- tryCatch(refresh_once(), error = function(e) {
      list(ok = FALSE, qa_ok = FALSE, published = FALSE,
           message = conditionMessage(e))
    })
    cat(sprintf("  Prime result: ok=%s qa_ok=%s published=%s message=%s\n",
                as.character(isTRUE(prime$ok)),
                as.character(isTRUE(prime$qa_ok)),
                as.character(isTRUE(prime$published)),
                as.character(prime$message %||% "")))
  }, delay = 0.5)
  cat("Initial prime deferred — server will accept connections immediately.\n")
} else if (run_scheduler) {
  cat("Scheduler active — first tick handles initial prime.\n")
} else {
  cat("Skipping initial prime; serving current latest snapshot files.\n")
}

update_state <- NULL
if (run_scheduler) {
  update_state <- nba_schedule_updates(
    output_dir = output_dir,
    run_day_script = run_day_script,
    tz = tz,
    keep_history = keep_history,
    history_retention = history_retention
  )
}

app <- nba_build_http_app(
  output_dir = output_dir,
  html_path = file.path("reporting", "always_on_site.html"),
  update_state = update_state,
  refresh_fn = refresh_once
)

cat(sprintf("Server listening on http://%s:%d\n", host, as.integer(port)))
httpuv::runServer(host, as.integer(port), app)
