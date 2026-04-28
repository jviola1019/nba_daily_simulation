#!/usr/bin/env Rscript
## =============================================================================
## Sprint 14 - Always-on site smoke test
## =============================================================================
## Starts `scripts/run_always_on_site.R` in the background on a chosen port,
## waits for /health to return 200, then probes every JSON endpoint the HTTP
## app exposes ([R/always_on_site.R] nba_build_http_app). Optionally runs the
## Playwright suite against the running server if PLAYWRIGHT=1. Emits a check-
## list to `run_logs/verify_always_on.md` and exits 0/1.
##
## Usage:
##   Rscript scripts/verify_always_on_smoke.R
##   Rscript scripts/verify_always_on_smoke.R --port=8181 --skip-prime
##   PLAYWRIGHT=1 Rscript scripts/verify_always_on_smoke.R
##
## The server is started with --skip-prime --no_scheduler by default so it
## serves whatever `output/latest_snapshot.*` contains -- fast and deterministic.
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(jsonlite)
}))

`%||%` <- function(x, y) {
  if (is.null(x) || length(x) == 0L) return(y)
  first <- tryCatch(x[[1L]], error = function(e) NA)
  missing <- tryCatch(length(first) == 0L || (length(first) == 1L && is.na(first)), error = function(e) FALSE)
  if (isTRUE(missing)) y else x
}

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}
has_flag <- function(flag) paste0("--", flag) %in% args

if (!file.exists("config.R") && file.exists("../config.R")) setwd("..")
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

port <- suppressWarnings(as.integer(parse_arg("port", "8181")))
if (is.na(port) || port < 1024L || port > 65535L) port <- 8181L
skip_prime <- !has_flag("no-skip-prime")
want_playwright <- has_flag("playwright") ||
  tolower(Sys.getenv("PLAYWRIGHT", unset = "0")) %in% c("1", "true", "yes")

dir.create("run_logs", showWarnings = FALSE, recursive = TRUE)
log_md   <- file.path("run_logs", "verify_always_on.md")
log_out  <- file.path("run_logs", "verify_always_on.server.log")
log_resp <- file.path("run_logs", "verify_always_on.responses.log")
pid_file <- file.path("run_logs", ".verify_always_on.pid")

checks <- list()
add_check <- function(name, ok, detail = "") {
  checks[[length(checks) + 1L]] <<- list(name = name, ok = isTRUE(ok), detail = detail)
}

cat(sprintf("[verify_always_on] port=%d skip_prime=%s playwright=%s\n",
            port, skip_prime, want_playwright))

## --- Launch server -----------------------------------------------------------
use_processx <- requireNamespace("processx", quietly = TRUE)
server_args <- c("scripts/run_always_on_site.R",
                 paste0("--port=", port),
                 "--no_scheduler")
if (skip_prime) server_args <- c(server_args, "--skip-prime")

proc_handle <- NULL
unlink(pid_file)

if (use_processx) {
  proc_handle <- tryCatch(
    processx::process$new("Rscript", server_args,
                          stdout = log_out, stderr = log_out),
    error = function(e) {
      message("[verify_always_on] processx failed: ", conditionMessage(e)); NULL
    })
  if (!is.null(proc_handle)) {
    writeLines(as.character(proc_handle$get_pid()), pid_file)
  }
} else {
  message("[verify_always_on] processx not available; using system2(wait=FALSE)")
  system2("Rscript", server_args, stdout = log_out, stderr = log_out, wait = FALSE)
}

stop_server <- function() {
  if (!is.null(proc_handle) && proc_handle$is_alive()) {
    try(proc_handle$kill(), silent = TRUE)
  } else if (file.exists(pid_file)) {
    pid <- suppressWarnings(as.integer(readLines(pid_file, warn = FALSE)))
    if (!is.na(pid)) {
      if (.Platform$OS.type == "windows") {
        try(system2("taskkill", c("/F", "/PID", as.character(pid)),
                    stdout = FALSE, stderr = FALSE), silent = TRUE)
      } else {
        try(tools::pskill(pid), silent = TRUE)
      }
    }
  } else {
    ## Fallback - request shutdown via endpoint
    try({
      url <- sprintf("http://127.0.0.1:%d/shutdown", port)
      con <- url(url, open = "rb")
      close(con)
    }, silent = TRUE)
  }
  unlink(pid_file)
}
on.exit(stop_server(), add = TRUE)

## --- Wait for /health --------------------------------------------------------
health_url <- sprintf("http://127.0.0.1:%d/health", port)
max_wait <- 45L
started <- FALSE
for (i in seq_len(max_wait)) {
  Sys.sleep(1L)
  r <- tryCatch({
    con <- url(health_url, open = "rb")
    on.exit(try(close(con), silent = TRUE), add = TRUE)
    raw <- readLines(con, warn = FALSE)
    paste(raw, collapse = "\n")
  }, error = function(e) NULL, warning = function(w) NULL)
  if (!is.null(r) && nzchar(r)) {
    started <- TRUE
    break
  }
}
add_check("server_started", started,
          sprintf("waited %ds for %s", if (started) i else max_wait, health_url))

if (!started) {
  writeLines(c("# Always-on smoke - FAIL",
               "",
               sprintf("Server did not respond on %s within %ds.",
                       health_url, max_wait),
               "",
               "## server log tail",
               if (file.exists(log_out)) tail(readLines(log_out, warn = FALSE), 50) else "(no log)"),
             log_md)
  cat(sprintf("[verify_always_on] FAIL - server did not start. See %s\n", log_md))
  quit(status = 1L)
}

## --- Probe endpoints ---------------------------------------------------------
fetch_json <- function(path) {
  u <- sprintf("http://127.0.0.1:%d%s", port, path)
  r <- tryCatch({
    con <- url(u, open = "rb")
    on.exit(try(close(con), silent = TRUE), add = TRUE)
    paste(readLines(con, warn = FALSE), collapse = "\n")
  }, error = function(e) NULL, warning = function(w) NULL)
  if (is.null(r) || !nzchar(r)) return(NULL)
  tryCatch(jsonlite::fromJSON(r, simplifyVector = FALSE),
           error = function(e) list(.raw = r))
}

fetch_html <- function(path) {
  u <- sprintf("http://127.0.0.1:%d%s", port, path)
  tryCatch({
    con <- url(u, open = "rb")
    on.exit(try(close(con), silent = TRUE), add = TRUE)
    paste(readLines(con, warn = FALSE), collapse = "\n")
  }, error = function(e) NULL, warning = function(w) NULL)
}

writeLines(character(), log_resp)
append_resp <- function(path, body) {
  cat(sprintf("=== %s ===\n", path), file = log_resp, append = TRUE)
  cat(substr(paste(deparse(body), collapse = "\n"), 1L, 2000L),
      "\n\n", file = log_resp, append = TRUE)
}

endpoints_json <- list(
  "/health"      = function(b) isTRUE(!is.null(b$snapshot_source)) &&
    !is.null(b$active_slate_date) &&
    !is.null(b$requested_date) &&
    !is.null(b$n_live) &&
    !is.null(b$model_verdict) &&
    !is.null(b$staking_block_reasons) &&
    !is.null(b$raw_probability_defect_count) &&
    !is.null(b$blocked_segment_count),
  "/meta"        = function(b) !is.null(b) &&
    !is.null(b$active_slate_date) &&
    !is.null(b$requested_date) &&
    !is.null(b$model_verdict) &&
    !is.null(b$staking_block_reasons) &&
    !is.null(b$raw_probability_defect_count) &&
    !is.null(b$blocked_segment_count),
  "/recs"        = function(b) !is.null(b),
  "/props"       = function(b) !is.null(b),
  "/teams"       = function(b) !is.null(b),
  "/live"        = function(b) !is.null(b),
  "/accuracy"    = function(b) !is.null(b),
  "/qa"          = function(b) !is.null(b) && (!is.null(b$ok) || !is.null(b$checks)),
  "/coverage"    = function(b) !is.null(b),
  "/live-health" = function(b) !is.null(b) && !is.null(b$cycle_count)
)

for (nm in names(endpoints_json)) {
  body <- fetch_json(nm)
  append_resp(nm, body)
  ok <- !is.null(body) && endpoints_json[[nm]](body)
  add_check(sprintf("endpoint_%s", gsub("^/", "", nm)), ok,
            sprintf("payload_ok=%s", ok))
}

health_body <- fetch_json("/health")
meta_body <- fetch_json("/meta")
live_body <- fetch_json("/live")
health_gen <- suppressWarnings(as.POSIXct((health_body %||% list())$generated_utc %||% NA_character_, tz = "UTC", format = "%Y-%m-%dT%H:%M:%SZ"))
health_age <- if (!is.na(health_gen)) as.numeric(difftime(Sys.time(), health_gen, units = "secs")) else NA_real_
max_health_age <- suppressWarnings(as.numeric(Sys.getenv("VERIFY_ALWAYS_ON_MAX_SNAPSHOT_AGE_SEC", unset = "7200")))
if (!is.finite(max_health_age) || max_health_age <= 0) max_health_age <- 7200
n_live_health <- suppressWarnings(as.integer((health_body %||% list())$n_live %||% (meta_body %||% list())$n_live %||% 0L))
live_msg <- as.character((live_body %||% list())$message %||% (meta_body %||% list())$availability_reason %||% "")
add_check("health_snapshot_fresh_for_24x7",
          is.finite(health_age) && health_age <= max_health_age,
          sprintf("age_sec=%s max_age_sec=%s", round(health_age, 0), max_health_age))
add_check("health_live_rows_or_explained_no_live",
          isTRUE(n_live_health > 0L) || nzchar(live_msg),
          sprintf("n_live=%s message=%s", n_live_health, live_msg))

## HTML shell
html_body <- fetch_html("/")
add_check("endpoint_root_html",
          !is.null(html_body) && nchar(html_body) > 1000L &&
            grepl("<html", html_body, ignore.case = TRUE),
          sprintf("size=%s",
                  if (is.null(html_body)) 0L else nchar(html_body)))

## --- Optional: Playwright ----------------------------------------------------
playwright_ok <- NA
playwright_detail <- "skipped"
if (want_playwright) {
  pw_dir <- file.path("tools", "playwright")
  if (dir.exists(pw_dir)) {
    env_setting <- c(sprintf("SITE_URL=http://127.0.0.1:%d", port))
    pw_log <- file.path("run_logs", "verify_always_on.playwright.log")
    pw_rc <- tryCatch(
      system2("npx",
              c("playwright", "test",
                "tools/playwright/tests/dashboard.spec.ts",
                "--reporter=line"),
              stdout = pw_log, stderr = pw_log,
              env = env_setting, wait = TRUE),
      error = function(e) { message(conditionMessage(e)); 127L })
    playwright_ok <- isTRUE(pw_rc == 0L)
    playwright_detail <- sprintf("rc=%s log=%s", pw_rc, pw_log)
  } else {
    playwright_detail <- "no tools/playwright directory"
  }
  add_check("playwright_suite", isTRUE(playwright_ok), playwright_detail)
}

## --- Render report -----------------------------------------------------------
n_ok <- sum(vapply(checks, `[[`, logical(1L), "ok"))
n_total <- length(checks)
overall_ok <- n_ok == n_total

md <- c(
  sprintf("# Always-on site smoke - %s",
          format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")),
  "",
  sprintf("- port: %d", port),
  sprintf("- skip_prime: %s", skip_prime),
  sprintf("- playwright: %s", if (want_playwright) "ran" else "skipped"),
  sprintf("- overall: **%s (%d/%d)**",
          if (overall_ok) "PASS" else "FAIL", n_ok, n_total),
  "",
  "| Check | Status | Detail |",
  "|---|---|---|"
)
for (c in checks) {
  md <- c(md, sprintf("| %s | %s | %s |",
                      c$name,
                      if (c$ok) "PASS" else "FAIL",
                      gsub("\\|", "\\\\|", c$detail)))
}
writeLines(md, log_md)
cat(sprintf("[verify_always_on] report -> %s\n", log_md))

for (c in checks) {
  cat(sprintf("  [%s] %s - %s\n",
              if (c$ok) "PASS" else "FAIL", c$name, c$detail))
}
cat(sprintf("\n[verify_always_on] %s - %d/%d checks passed\n",
            if (overall_ok) "PASS" else "FAIL", n_ok, n_total))

quit(status = if (overall_ok) 0L else 1L)
