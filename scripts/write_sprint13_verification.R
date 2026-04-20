#!/usr/bin/env Rscript
# scripts/write_sprint13_verification.R
#
# Regenerates docs/audits/SPRINT13_VERIFICATION.md from the real artifacts left
# behind by scripts/run_all_audits.R. The generator is deliberately mechanical:
# it refuses to print "all GREEN" language unless manifest.json shows zero
# failures, and it enumerates every backfill-unrecoverable date so the doc
# cannot silently diverge from the audit logs again.
#
# Inputs (read-only):
#   run_logs/sprint13_audits/manifest.json
#   audit/cache_integrity_<latest>.csv          (newest available)
#   run_logs/sprint13_audits/injury_backfill_skipped.csv  (optional)
#
# Output:
#   docs/audits/SPRINT13_VERIFICATION.md        (overwritten)

suppressPackageStartupMessages({
  library(jsonlite)
})

`%||%` <- function(x, y) if (is.null(x) || length(x) == 0L) y else x

.find_project_root <- function() {
  cand <- getwd()
  if (file.exists(file.path(cand, "config.R"))) return(cand)
  sf <- try(sys.frame(1)$ofile, silent = TRUE)
  if (!inherits(sf, "try-error") && !is.null(sf)) {
    root <- normalizePath(file.path(dirname(sf), ".."),
                          winslash = "/", mustWork = FALSE)
    if (dir.exists(root) && file.exists(file.path(root, "config.R"))) {
      return(root)
    }
  }
  cand
}
project_root <- .find_project_root()

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(key, default = NULL) {
  hit <- grep(paste0("^--", key, "="), args, value = TRUE)
  if (length(hit) == 0L) return(default)
  sub(paste0("^--", key, "="), "", hit[[1L]])
}

manifest_path    <- parse_arg("manifest",
                              file.path(project_root, "run_logs/sprint13_audits/manifest.json"))
skipped_csv_path <- parse_arg("skipped",
                              file.path(project_root, "run_logs/sprint13_audits/injury_backfill_skipped.csv"))
out_path         <- parse_arg("out",
                              file.path(project_root, "docs/audits/SPRINT13_VERIFICATION.md"))
cache_csv_path   <- parse_arg("cache-integrity", NULL)

if (is.null(cache_csv_path)) {
  candidates <- list.files(file.path(project_root, "audit"),
                           pattern = "^cache_integrity_\\d{4}-\\d{2}-\\d{2}\\.csv$",
                           full.names = TRUE)
  if (length(candidates) > 0L) {
    cache_csv_path <- candidates[which.max(file.info(candidates)$mtime)]
  }
}

stopifnot(file.exists(manifest_path))
manifest <- jsonlite::fromJSON(manifest_path, simplifyVector = TRUE)
if (is.list(manifest) && !is.data.frame(manifest)) {
  manifest <- as.data.frame(manifest, stringsAsFactors = FALSE)
}
manifest$exit_code   <- as.integer(manifest$exit_code)
manifest$runtime_sec <- suppressWarnings(as.numeric(manifest$runtime_sec))

n_total  <- nrow(manifest)
n_failed <- sum(manifest$exit_code != 0L, na.rm = TRUE)
n_passed <- n_total - n_failed
failed_scripts <- manifest$script[manifest$exit_code != 0L]

cache <- NULL
if (!is.null(cache_csv_path) && file.exists(cache_csv_path)) {
  cache <- utils::read.csv(cache_csv_path, stringsAsFactors = FALSE)
}

skipped <- NULL
if (file.exists(skipped_csv_path)) {
  skipped <- utils::read.csv(skipped_csv_path, stringsAsFactors = FALSE)
}

fmt_runtime <- function(x) {
  if (is.na(x)) return("NA")
  sprintf("%.2f s", x)
}
fmt_bool <- function(x) ifelse(isTRUE(x) | x == "TRUE" | x == TRUE, "yes", "no")

# --- Header -----------------------------------------------------------------
lines <- c(
  "# Sprint 13 — End-to-End Verification of Last-Phase Output",
  "",
  sprintf("**Generated at:** %s",
          format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z", tz = "America/Chicago")),
  sprintf("**Source manifest:** `%s`",
          sub(paste0("^", project_root, "/"), "", manifest_path)),
  sprintf("**Generator:** `scripts/write_sprint13_verification.R`"),
  "",
  "This file is **regenerated**, not hand-written. Do not edit directly — run",
  "`Rscript scripts/write_sprint13_verification.R` after an audit run to refresh.",
  "The generator reads the real manifest and cache-integrity CSV; any drift",
  "between the audit logs and the claims below is a generator bug, not a",
  "stale doc.",
  ""
)

# --- Hard-fail status -------------------------------------------------------
if (n_failed == 0L) {
  status_block <- c(
    "## Hard-fail status — GREEN",
    "",
    sprintf("All %d audits returned exit code 0 on the last `run_all_audits.R` run.", n_total),
    ""
  )
} else {
  status_block <- c(
    sprintf("## Hard-fail status — RED (%d of %d audits failing)", n_failed, n_total),
    "",
    "The following audits exited non-zero on the last `run_all_audits.R` run.",
    "The sprint is **not complete** until this list is empty or every entry",
    "is reconciled against `run_logs/sprint13_audits/injury_backfill_skipped.csv`",
    "with a documented unrecoverable reason.",
    "",
    paste0("- `", failed_scripts, "`"),
    ""
  )
}
lines <- c(lines, status_block)

# --- Phase summary table ----------------------------------------------------
lines <- c(
  lines,
  "## Phase summary — actual exit codes and runtimes",
  "",
  "| Audit | Exit | Runtime | Log |",
  "|---|---:|---:|---|"
)
for (i in seq_len(nrow(manifest))) {
  log_rel <- manifest$log_path[i]
  lines <- c(
    lines,
    sprintf("| `%s` | %d | %s | `%s` |",
            manifest$script[i],
            manifest$exit_code[i],
            fmt_runtime(manifest$runtime_sec[i]),
            log_rel)
  )
}
lines <- c(lines, "")

# --- Cache-integrity block --------------------------------------------------
if (!is.null(cache)) {
  game_days <- cache[cache$is_game_day %in% c(TRUE, "TRUE"), , drop = FALSE]
  n_game   <- nrow(game_days)
  n_backfill <- sum(game_days$needs_backfill %in% c(TRUE, "TRUE"), na.rm = TRUE)
  n_complete <- n_game - n_backfill

  rows_props   <- sum(game_days$ok_props   %in% c(FALSE, "FALSE"), na.rm = TRUE)
  rows_inj     <- sum(game_days$ok_injuries %in% c(FALSE, "FALSE"), na.rm = TRUE)
  rows_snap    <- sum(game_days$ok_snapshot %in% c(FALSE, "FALSE"), na.rm = TRUE)

  lines <- c(
    lines,
    "## Cache integrity",
    "",
    paste0("**Source:** `",
           sub(paste0("^", project_root, "/"), "", cache_csv_path),
           "`"),
    "",
    "| Metric | Count |",
    "|---|---:|",
    sprintf("| Game days inspected | %d |", n_game),
    sprintf("| Complete (props + injuries + snapshot) | %d |", n_complete),
    sprintf("| Needs backfill (any artifact) | %d |", n_backfill),
    sprintf("| Missing prop lines | %d |", rows_props),
    sprintf("| Missing injuries | %d |", rows_inj),
    sprintf("| Missing snapshot | %d |", rows_snap),
    ""
  )

  if (n_backfill > 0L) {
    bf <- game_days[game_days$needs_backfill %in% c(TRUE, "TRUE"), , drop = FALSE]
    lines <- c(
      lines,
      "### Dates still requiring backfill",
      "",
      "| Date | Props | Injuries | Snapshot |",
      "|---|:-:|:-:|:-:|"
    )
    for (i in seq_len(nrow(bf))) {
      lines <- c(lines, sprintf(
        "| %s | %s | %s | %s |",
        bf$date[i],
        fmt_bool(bf$ok_props[i]),
        fmt_bool(bf$ok_injuries[i]),
        fmt_bool(bf$ok_snapshot[i])
      ))
    }
    lines <- c(lines, "")
  }
}

# --- Unrecoverable-injury block --------------------------------------------
if (!is.null(skipped) && nrow(skipped) > 0L) {
  lines <- c(
    lines,
    "## Unrecoverable injury dates (documented, not synthesized)",
    "",
    "Sleeper is point-in-time only; historical injury state cannot be",
    "reconstructed from the live source. The following dates are skipped by",
    "the backfill driver and accepted as warn-not-fail by the audit driver.",
    "No synthetic fallback is produced.",
    "",
    "| Date | Reason | Note |",
    "|---|---|---|"
  )
  for (i in seq_len(nrow(skipped))) {
    lines <- c(lines, sprintf(
      "| %s | `%s` | %s |",
      skipped$date[i],
      skipped$reason[i],
      skipped$note[i]
    ))
  }
  lines <- c(lines, "")
}

# --- Provenance footer ------------------------------------------------------
lines <- c(
  lines,
  "## Reproduction",
  "",
  "```bash",
  "Rscript -e \"testthat::test_dir('tests/testthat', reporter='summary')\"",
  "Rscript scripts/run_all_audits.R",
  "Rscript scripts/write_sprint13_verification.R",
  "NBA_RUN_DOC_CONSISTENCY=true \\",
  "  Rscript -e \"testthat::test_file('tests/testthat/test-sprint13-doc-consistency.R')\"",
  "```",
  ""
)

dir.create(dirname(out_path), recursive = TRUE, showWarnings = FALSE)
writeLines(lines, con = out_path, useBytes = TRUE)

cat(sprintf("[write_sprint13_verification] wrote %s (%d lines, %d audits, %d failing)\n",
            out_path, length(lines), n_total, n_failed))
invisible(NULL)
