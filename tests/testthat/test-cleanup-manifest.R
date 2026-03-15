context("Cleanup manifest governance")

library(testthat)

test_that("cleanup manifest exists and has required schema", {
  manifest_path <- file.path(project_root, "docs", "audits", "cleanup_manifest.csv")
  expect_true(file.exists(manifest_path))

  mf <- utils::read.csv(manifest_path, stringsAsFactors = FALSE)
  req <- c("path", "status", "justification", "owner", "last_validated_utc")
  expect_true(all(req %in% names(mf)))
  expect_gt(nrow(mf), 0L)

  allowed <- c("keep", "consolidate", "archive", "delete")
  expect_true(all(tolower(trimws(as.character(mf$status))) %in% allowed))
  expect_true(all(nzchar(trimws(as.character(mf$path)))))
  expect_true(all(nzchar(trimws(as.character(mf$justification)))))
})

test_that("cleanup manifest paths are coherent for active statuses", {
  manifest_path <- file.path(project_root, "docs", "audits", "cleanup_manifest.csv")
  mf <- utils::read.csv(manifest_path, stringsAsFactors = FALSE)
  mf$status <- tolower(trimws(as.character(mf$status)))

  must_exist <- mf[mf$status %in% c("keep", "consolidate"), , drop = FALSE]
  if (nrow(must_exist) > 0) {
    missing <- must_exist$path[!file.exists(file.path(project_root, must_exist$path))]
    expect_true(
      length(missing) == 0L,
      label = paste("Missing active-manifest paths:", paste(missing, collapse = ", "))
    )
  }
})
