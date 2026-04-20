#!/usr/bin/env Rscript
## =============================================================================
## Sprint 13 — Driver: Run all audit_*.R scripts and collect outputs.
## =============================================================================
## Usage:
##   Rscript scripts/run_all_audits.R
##   Rscript scripts/run_all_audits.R --skip=audit_live_vs_pregame.R,audit_skew_stat_tests.R
##   AUDIT_SKIP=audit_live_vs_pregame.R Rscript scripts/run_all_audits.R
##
## Each audit runs in its own Rscript subprocess so a single failure does not
## abort the rest. Outputs (stdout + stderr) are tee'd to:
##   run_logs/sprint13_audits/<script>.log
##
## A roll-up `manifest.json` records: script, exit_code, runtime_sec, log_path.
## Driver exits with code 1 if any audit returned a non-zero exit code.
## On failure, prints GitHub-Actions-style `::error file=...` lines so CI
## surfaces them in the PR checks view.
## =============================================================================

suppressWarnings(suppressPackageStartupMessages({
  library(jsonlite)
}))

args <- commandArgs(trailingOnly = TRUE)
.flag <- function(name, default = "") {
  hit <- grep(paste0("^--", name, "="), args, value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^--", name, "="), "", hit[1])
}

## CLI flag wins over env var; concatenate both so CI can layer.
env_skip <- Sys.getenv("AUDIT_SKIP", unset = "")
raw_skip <- paste(c(.flag("skip", ""), env_skip), collapse = ",")
skip_list <- strsplit(raw_skip, ",", fixed = TRUE)[[1]]
skip_list <- trimws(skip_list[nzchar(skip_list)])
skip_list <- unique(skip_list)

scripts_dir <- "scripts"
out_dir <- file.path("run_logs", "sprint13_audits")
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

audits <- sort(list.files(
  scripts_dir,
  pattern = "^audit_.*\\.R$",
  full.names = FALSE
))
audits <- setdiff(audits, skip_list)

if (length(audits) == 0L) {
  stop("No audit scripts found in scripts/.")
}

cat(sprintf("Running %d audits → %s\n", length(audits), out_dir))
if (length(skip_list) > 0L) {
  cat(sprintf("Skipping: %s\n", paste(skip_list, collapse = ", ")))
}

results <- vector("list", length(audits))
overall_started <- Sys.time()

for (i in seq_along(audits)) {
  script <- audits[i]
  log_path <- file.path(out_dir, sub("\\.R$", ".log", script))
  cat(sprintf("\n[%d/%d] %s\n", i, length(audits), script))
  t0 <- Sys.time()
  res <- tryCatch({
    out <- system2(
      "Rscript",
      args = c("--vanilla", file.path(scripts_dir, script)),
      stdout = log_path,
      stderr = log_path,
      wait = TRUE
    )
    list(exit_code = as.integer(out), error = NA_character_)
  }, error = function(e) {
    list(exit_code = NA_integer_, error = conditionMessage(e))
  })
  rt <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
  results[[i]] <- list(
    script = script,
    exit_code = res$exit_code,
    runtime_sec = round(rt, 2),
    log_path = log_path,
    error = res$error
  )
  cat(sprintf("  exit_code=%s runtime=%.1fs log=%s\n",
              as.character(res$exit_code), rt, log_path))
}

manifest_path <- file.path(out_dir, "manifest.json")
writeLines(
  jsonlite::toJSON(results, auto_unbox = TRUE, pretty = TRUE, na = "string"),
  manifest_path
)
cat(sprintf("\nManifest: %s\n", manifest_path))

failed <- Filter(function(r) {
  is.na(r$exit_code) || r$exit_code != 0L
}, results)

cat(sprintf("\nTotal: %d audits, %d failed, elapsed %.1fs\n",
            length(results), length(failed),
            as.numeric(difftime(Sys.time(), overall_started, units = "secs"))))

if (length(failed) > 0L) {
  cat("\nFailed audits:\n")
  for (r in failed) {
    cat(sprintf("  - %s (exit=%s, error=%s)\n",
                r$script, as.character(r$exit_code),
                ifelse(is.na(r$error), "-", r$error)))
  }
  ## GitHub-Actions annotation so failures show up as PR-check errors.
  if (nzchar(Sys.getenv("GITHUB_ACTIONS"))) {
    for (r in failed) {
      cat(sprintf("::error file=scripts/%s::audit exited %s (see %s)\n",
                  r$script, as.character(r$exit_code), r$log_path))
    }
  }
  quit(status = 1L)
}

cat("\nAll audits passed.\n")
quit(status = 0L)
