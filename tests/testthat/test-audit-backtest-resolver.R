# =============================================================================
# Sprint 13b — resolve_walk_forward_csv() tests
# =============================================================================
# The two failing audits (audit_per_stat_shrinkage, audit_probability_buckets)
# hard-coded `output/walk_forward_backtest.csv`. Real artifact is
# `backtest/results/walk_forward_<start>_<end>.csv`. This resolver is the
# single source of truth — assert that it honors the CLI arg, picks the
# newest archive file, falls back to the legacy path, and surfaces an
# informative error on miss.
# =============================================================================

test_that("resolve_walk_forward_csv honors --backtest CLI arg", {
  withr::with_tempdir({
    cli_target <- file.path(getwd(), "explicit.csv")
    writeLines("x,y\n1,2", cli_target)

    result <- resolve_walk_forward_csv(cli_arg = cli_target,
                                       project_root = getwd())
    expect_identical(normalizePath(result, winslash = "/"),
                     normalizePath(cli_target, winslash = "/"))
  })
})

test_that("resolve_walk_forward_csv picks newest archive file", {
  withr::with_tempdir({
    dir.create("backtest/results", recursive = TRUE)
    old_path <- "backtest/results/walk_forward_2026-01-04_2026-03-31.csv"
    new_path <- "backtest/results/walk_forward_2026-01-04_2026-04-17.csv"
    writeLines("x", old_path)
    writeLines("x", new_path)
    # Explicitly backdate the older file so mtime ordering is deterministic.
    Sys.setFileTime(old_path, Sys.time() - 3600)
    Sys.setFileTime(new_path, Sys.time())

    result <- resolve_walk_forward_csv(project_root = getwd())
    expect_identical(basename(result), basename(new_path))
  })
})

test_that("resolve_walk_forward_csv falls back to legacy output path", {
  withr::with_tempdir({
    dir.create("output", recursive = TRUE)
    legacy <- "output/walk_forward_backtest.csv"
    writeLines("x", legacy)

    result <- resolve_walk_forward_csv(project_root = getwd())
    expect_identical(basename(result), "walk_forward_backtest.csv")
  })
})

test_that("resolve_walk_forward_csv error message lists all searched dirs", {
  withr::with_tempdir({
    err <- tryCatch(
      resolve_walk_forward_csv(project_root = getwd()),
      error = function(e) conditionMessage(e)
    )
    expect_true(grepl("walk_forward_\\*\\.csv", err))
    expect_true(grepl("walk_forward_backtest\\.csv", err))
    expect_true(grepl("cli_arg=\\(none\\)", err))
  })
})

test_that("resolve_walk_forward_csv raises when --backtest path does not exist", {
  withr::with_tempdir({
    err <- tryCatch(
      resolve_walk_forward_csv(cli_arg = "nonexistent.csv",
                               project_root = getwd()),
      error = function(e) conditionMessage(e)
    )
    expect_true(grepl("not found", err))
    expect_true(grepl("nonexistent\\.csv", err))
  })
})
