## Sprint 13: cache staleness invariant
##
## Contract:
##   For every prop-line cache row in data/cache/prop_lines_*.rds,
##   if is_stale == FALSE then last_update_utc must parse via
##   nba_is_parseable_utc(). Equivalently: a row labeled "fresh"
##   must have a real timestamp.
##
## This is opt-in (heavy I/O — reads ~80 cache files) and skipped
## by default. Enable with NBA_RUN_CACHE_AUDIT=true.

library(testthat)
library(dplyr)

context("cache staleness invariant (opt-in)")

run_cache_audit <- identical(
  tolower(trimws(Sys.getenv("NBA_RUN_CACHE_AUDIT", ""))),
  "true"
)

test_that("is_stale=FALSE rows always have a parseable last_update_utc", {
  skip_if_not(run_cache_audit, "Set NBA_RUN_CACHE_AUDIT=true to enable cache audit")
  cache_dir <- file.path(project_root, "data", "cache")
  skip_if_not(dir.exists(cache_dir), "data/cache missing")

  files <- list.files(cache_dir, pattern = "^prop_lines_\\d{4}-\\d{2}-\\d{2}\\.rds$",
                      full.names = TRUE)
  skip_if(length(files) == 0L, "no prop_lines cache files")

  bad_rows <- 0L
  bad_files <- character()
  for (f in files) {
    d <- tryCatch(readRDS(f), error = function(e) NULL)
    if (is.null(d) || nrow(d) == 0L) next
    if (!all(c("is_stale", "last_update_utc") %in% names(d))) next
    is_stale <- as.logical(d$is_stale)
    lu <- as.character(d$last_update_utc)
    fresh <- !is.na(is_stale) & !is_stale
    parseable <- nba_is_parseable_utc(lu)
    bad <- sum(fresh & !parseable, na.rm = TRUE)
    if (bad > 0L) {
      bad_rows <- bad_rows + bad
      bad_files <- c(bad_files, basename(f))
    }
  }

  expect_equal(
    bad_rows, 0L,
    info = sprintf("Files violating invariant: %s",
                   paste(bad_files, collapse = ", "))
  )
})

test_that("timing invariant: parity_max_age <= recommendation_max_age <= staleness_ttl", {
  ## Sprint 11 invariant — re-verified each run as a regression gate.
  parity <- as.numeric(get0("LIVE_ODDS_PARITY_MAX_AGE_MIN") %||% NA_real_)
  rec <- as.numeric(get0("RECOMMENDATION_MAX_AGE_MINUTES") %||% NA_real_)
  ttl <- as.numeric(get0("ODDS_STALENESS_TTL_MINUTES") %||% NA_real_)
  expect_true(is.finite(parity) && is.finite(rec) && is.finite(ttl),
              info = "All three timing constants must be defined")
  expect_lte(parity, rec)
  expect_lte(rec, ttl)
})
