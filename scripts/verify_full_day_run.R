#!/usr/bin/env Rscript
## =============================================================================
## Sprint 14 — Full-day run verification driver
## =============================================================================
## Drives `run_day.R` end-to-end and mechanically verifies the publish contract:
## snapshot file exists + is non-empty, QA block ok, HTML report written, stdout
## reports games/props/pos_ev/publish_state. Emits a checklist to
## `run_logs/verify_full_day.md` and exits 0/1.
##
## Usage:
##   Rscript scripts/verify_full_day_run.R
##   Rscript scripts/verify_full_day_run.R --date=2026-04-19
##   Rscript scripts/verify_full_day_run.R --expect-qa-ok=false
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(jsonlite)
}))

`%||%` <- function(x, y) if (!is.null(x) && length(x) && !is.na(x[[1L]])) x else y

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  m <- grep(paste0("^--", flag, "="), args, value = TRUE)
  if (length(m)) sub(paste0("^--", flag, "="), "", m[1]) else default
}

if (!file.exists("config.R") && file.exists("../config.R")) setwd("..")
if (!file.exists("config.R")) stop("Cannot locate config.R. Run from project root.")

run_date <- parse_arg("date", NA_character_)
expect_qa_ok <- tolower(parse_arg("expect-qa-ok", "true")) %in% c("true", "1", "yes")

dir.create("run_logs", showWarnings = FALSE, recursive = TRUE)
log_md  <- file.path("run_logs", "verify_full_day.md")
log_out <- file.path("run_logs", "verify_full_day.stdout.log")

out_dir   <- "output"
snap_json <- file.path(out_dir, "latest_snapshot.json")
qa_json   <- file.path(out_dir, "latest_qa.json")
html_path <- file.path(out_dir, "nba_latest.html")

checks <- list()
add_check <- function(name, ok, detail = "") {
  checks[[length(checks) + 1L]] <<- list(name = name, ok = isTRUE(ok), detail = detail)
}

cat(sprintf("[verify_full_day] starting at %s\n",
            format(Sys.time(), "%Y-%m-%d %H:%M:%S")))

rd_args <- c("run_day.R")
if (!is.na(run_date) && nzchar(run_date)) rd_args <- c(rd_args, run_date)

t0 <- Sys.time()
rc <- tryCatch(
  system2("Rscript", rd_args, stdout = log_out, stderr = log_out, wait = TRUE),
  error = function(e) {
    message("[verify_full_day] run_day.R launch failed: ", conditionMessage(e))
    127L
  }
)
elapsed <- round(as.numeric(Sys.time() - t0, units = "secs"), 1)

stdout_txt <- if (file.exists(log_out)) {
  paste(readLines(log_out, warn = FALSE), collapse = "\n")
} else ""
cat(sprintf("[verify_full_day] run_day.R rc=%s elapsed=%ss\n", rc, elapsed))

add_check("run_day_rc_0", rc == 0L,
          sprintf("rc=%s elapsed=%ss log=%s", rc, elapsed, log_out))

grab <- function(rx) {
  m <- regmatches(stdout_txt, regexec(rx, stdout_txt))[[1L]]
  if (length(m) >= 2L) m[[2L]] else NA_character_
}
n_games       <- suppressWarnings(as.integer(grab("Games simulated:\\s*(\\d+)")))
n_props       <- suppressWarnings(as.integer(grab("Props analyzed:\\s*(\\d+)")))
pos_ev        <- suppressWarnings(as.integer(grab("Positive EV:\\s*(\\d+)")))
publish_state <- grab("Publish state:\\s*([A-Z])")
execution     <- grab("Execution:\\s*(ENABLED|DISABLED)")

add_check("stdout_has_games", !is.na(n_games) && n_games >= 0L,
          sprintf("n_games=%s", n_games))
add_check("stdout_has_props", !is.na(n_props) && n_props >= 0L,
          sprintf("n_props=%s", n_props))
add_check("stdout_publish_state", !is.na(publish_state) && nzchar(publish_state),
          sprintf("publish_state=%s execution=%s", publish_state, execution))

snap_size <- if (file.exists(snap_json)) file.info(snap_json)$size else NA_integer_
qa_size   <- if (file.exists(qa_json))   file.info(qa_json)$size   else NA_integer_
html_size <- if (file.exists(html_path)) file.info(html_path)$size else NA_integer_

add_check("latest_snapshot_json_exists",
          file.exists(snap_json) && isTRUE(snap_size > 0),
          sprintf("%s size=%s", snap_json, snap_size))
add_check("latest_qa_json_exists",
          file.exists(qa_json) && isTRUE(qa_size > 0),
          sprintf("%s size=%s", qa_json, qa_size))
add_check("nba_latest_html_exists",
          file.exists(html_path) && isTRUE(html_size > 0),
          sprintf("%s size=%s", html_path, html_size))

qa_ok <- NA
qa_failures <- character()
if (file.exists(qa_json)) {
  qa <- tryCatch(jsonlite::fromJSON(qa_json, simplifyVector = FALSE),
                 error = function(e) NULL)
  if (!is.null(qa)) {
    qa_ok <- isTRUE(qa$ok)
    if (!is.null(qa$failures)) qa_failures <- as.character(unlist(qa$failures))
  }
}
if (expect_qa_ok) {
  add_check("qa_ok_true", isTRUE(qa_ok),
            sprintf("qa.ok=%s failures=[%s]", qa_ok,
                    paste(qa_failures, collapse = ",")))
} else {
  add_check("qa_present", !is.na(qa_ok),
            sprintf("qa.ok=%s (expect-qa-ok=false)", qa_ok))
}

snap <- if (file.exists(snap_json)) {
  tryCatch(jsonlite::fromJSON(snap_json, simplifyVector = FALSE),
           error = function(e) NULL)
} else NULL
has_meta  <- !is.null(snap$meta)
has_recs  <- !is.null(snap$recommendations)
has_props <- !is.null(snap$props)
has_teams <- !is.null(snap$teams)
add_check("snapshot_schema_meta", has_meta,
          sprintf("meta.generated_utc=%s", snap$meta$generated_utc %||% NA))
add_check("snapshot_schema_domains",
          has_recs && has_props && has_teams,
          sprintf("recs=%s props=%s teams=%s", has_recs, has_props, has_teams))

n_ok <- sum(vapply(checks, `[[`, logical(1L), "ok"))
n_total <- length(checks)
overall_ok <- n_ok == n_total

md <- c(
  sprintf("# Full-day run verification — %s",
          format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")),
  "",
  sprintf("- run_date: %s", if (is.na(run_date)) "(auto)" else run_date),
  sprintf("- elapsed: %ss", elapsed),
  sprintf("- run_day rc: %s", rc),
  sprintf("- n_games=%s n_props=%s pos_ev=%s publish_state=%s execution=%s",
          n_games %||% NA, n_props %||% NA, pos_ev %||% NA,
          publish_state %||% NA, execution %||% NA),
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
cat(sprintf("[verify_full_day] report -> %s\n", log_md))

for (c in checks) {
  cat(sprintf("  [%s] %s - %s\n",
              if (c$ok) "PASS" else "FAIL", c$name, c$detail))
}
cat(sprintf("\n[verify_full_day] %s - %d/%d checks passed\n",
            if (overall_ok) "PASS" else "FAIL", n_ok, n_total))

quit(status = if (overall_ok) 0L else 1L)
