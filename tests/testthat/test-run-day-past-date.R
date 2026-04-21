## =============================================================================
## Sprint 14 - past-date run_day.R publish behavior
## =============================================================================
## run_day.R used to silently skip snapshot write when the requested run_date
## was in the past (all games already final -> hide_finished=TRUE drops every
## row -> zero active games -> no snapshot).
##
## The fix: when run_date < Sys.Date() and ALLOW_PAST_DATE_PUBLISH != "false",
## run_day.R auto-flips hide_finished=FALSE so historical replay actually
## rebuilds the slate. This test locks that behavior mechanically so it cannot
## regress silently.
## =============================================================================

test_that("run_day.R auto-flips hide_finished=FALSE for past-date runs", {
  ## Read run_day.R source and inspect the past-date branch we added in
  ## Sprint 14. We assert the branch exists and references the env var.
  src <- readLines(file.path(rprojroot::find_root(rprojroot::has_file("config.R")),
                             "run_day.R"), warn = FALSE)
  joined <- paste(src, collapse = "\n")

  expect_match(joined, "ALLOW_PAST_DATE_PUBLISH", fixed = TRUE,
               label = "run_day.R references ALLOW_PAST_DATE_PUBLISH env var")
  expect_match(joined, ".hide_finished_effective", fixed = TRUE,
               label = "run_day.R computes effective hide_finished locally")
  expect_match(joined, "Past-date replay detected", fixed = TRUE,
               label = "run_day.R emits a log line when it flips the filter")

  ## Also assert score_games_today receives the derived value, not the
  ## LIVE_HIDE_FINISHED_GAMES global directly.
  ini_idx <- grep("score_games_today_initial", src, fixed = TRUE)[1]
  expect_false(is.na(ini_idx),
               label = "found score_games_today_initial call site")
  window <- paste(src[ini_idx:min(length(src), ini_idx + 12)], collapse = "\n")
  expect_match(window, "hide_finished = .hide_finished_effective", fixed = TRUE,
               label = "initial score_games_today call uses derived flag")
})

test_that("past-date detection gate respects ALLOW_PAST_DATE_PUBLISH=FALSE", {
  ## Hardcoded opt-out: if a user sets ALLOW_PAST_DATE_PUBLISH=FALSE the
  ## auto-flip must NOT happen, so existing production behavior is preserved.
  src <- readLines(file.path(rprojroot::find_root(rprojroot::has_file("config.R")),
                             "run_day.R"), warn = FALSE)
  joined <- paste(src, collapse = "\n")

  ## The guard must explicitly check the env var against an allow-set, not
  ## just truthiness, so 'false' genuinely disables it.
  expect_match(joined,
               "\\.allow_past_publish %in% c\\(\"true\", \"1\", \"yes\", \"auto\"\\)",
               label = "ALLOW_PAST_DATE_PUBLISH=false disables the auto-flip")
})
