# Sprint 13 documentation consistency — opt-in, CI-enforced.
#
# Purpose: ensure `docs/audits/SPRINT13_VERIFICATION.md` cannot silently
# diverge from the real audit manifest. The generator script
# `scripts/write_sprint13_verification.R` is mechanical; this test guards
# against hand edits that would re-introduce the "all GREEN" / RED mismatch.
#
# Gated by NBA_RUN_DOC_CONSISTENCY=true (or CI=true) because local dev may
# legitimately have a stale manifest between audit runs.

if (!isTRUE(tolower(Sys.getenv("NBA_RUN_DOC_CONSISTENCY", "false")) %in%
            c("true", "1", "yes")) &&
    !isTRUE(tolower(Sys.getenv("CI", "false")) %in% c("true", "1", "yes"))) {
  testthat::skip("Set NBA_RUN_DOC_CONSISTENCY=true to run doc-consistency tests.")
}

.find_repo_root <- function() {
  cand <- getwd()
  for (i in seq_len(6L)) {
    if (file.exists(file.path(cand, "config.R")) &&
        dir.exists(file.path(cand, "scripts"))) {
      return(cand)
    }
    parent <- dirname(cand)
    if (parent == cand) break
    cand <- parent
  }
  getwd()
}
.repo_root <- .find_repo_root()

.doc_path      <- file.path(.repo_root, "docs/audits/SPRINT13_VERIFICATION.md")
.manifest_path <- file.path(.repo_root, "run_logs/sprint13_audits/manifest.json")

test_that("SPRINT13_VERIFICATION.md claims match manifest.json", {
  testthat::skip_if_not(file.exists(.doc_path),
                        "doc not present; run the doc generator")
  testthat::skip_if_not(file.exists(.manifest_path),
                        "manifest not present; run scripts/run_all_audits.R")

  doc <- readLines(.doc_path, warn = FALSE)
  mani <- jsonlite::fromJSON(.manifest_path, simplifyVector = TRUE)

  n_total  <- nrow(mani)
  n_failed <- sum(as.integer(mani$exit_code) != 0L, na.rm = TRUE)

  green <- any(grepl("Hard-fail status\\s*[\u2014-]\\s*GREEN", doc))
  red_pat <- "RED\\s*\\((\\d+)\\s+of\\s+(\\d+)\\s+audits failing\\)"
  red_line <- grep(red_pat, doc, value = TRUE)

  if (n_failed == 0L) {
    expect_true(
      green,
      info = paste("manifest has 0 failures but doc is not GREEN.",
                   "Regenerate via Rscript scripts/write_sprint13_verification.R")
    )
  } else {
    expect_false(
      green,
      info = sprintf("manifest shows %d failures but doc claims GREEN.", n_failed)
    )
    expect_gt(length(red_line), 0L)
    caps <- regmatches(red_line[[1L]], regexpr(red_pat, red_line[[1L]]))
    nums <- as.integer(
      regmatches(caps, gregexpr("\\d+", caps))[[1L]]
    )
    expect_equal(nums[[1L]], n_failed,
                 info = "failing-audit count in doc does not match manifest")
    expect_equal(nums[[2L]], n_total,
                 info = "total-audit count in doc does not match manifest")
  }
})
