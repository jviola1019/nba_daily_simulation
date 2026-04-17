## =============================================================================
## test-playoffs.R — Sprint 13 playoff helpers
## =============================================================================

context("playoffs helper")

test_that("is_playoffs respects PLAYOFFS_START_DATE window", {
  skip_if_not(exists("is_playoffs", mode = "function"),
              "is_playoffs not sourced")
  old_start <- tryCatch(get("PLAYOFFS_START_DATE", envir = globalenv()),
                        error = function(e) NULL)
  old_auto  <- tryCatch(get("IS_PLAYOFFS_AUTO_DETECT", envir = globalenv()),
                        error = function(e) NULL)
  on.exit({
    if (!is.null(old_start)) assign("PLAYOFFS_START_DATE", old_start, envir = globalenv())
    if (!is.null(old_auto))  assign("IS_PLAYOFFS_AUTO_DETECT", old_auto, envir = globalenv())
  }, add = TRUE)

  assign("PLAYOFFS_START_DATE", "2026-04-18", envir = globalenv())
  assign("PLAYIN_START_DATE", "2026-04-18", envir = globalenv())
  assign("IS_PLAYOFFS_AUTO_DETECT", TRUE, envir = globalenv())

  ## Stub espn_list_scores to avoid network calls
  stub_fn <- function(date) NULL
  assign("espn_list_scores", stub_fn, envir = globalenv())
  on.exit(rm("espn_list_scores", envir = globalenv()), add = TRUE)

  expect_false(is_playoffs(as.Date("2026-04-17")))
  expect_true(is_playoffs(as.Date("2026-04-18")))
  expect_true(is_playoffs(as.Date("2026-05-15")))
  expect_false(is_playoffs(NA))
  expect_false(is_playoffs("not-a-date"))
})

test_that("is_playoffs is disabled when IS_PLAYOFFS_AUTO_DETECT=FALSE", {
  skip_if_not(exists("is_playoffs", mode = "function"))
  old_auto <- tryCatch(get("IS_PLAYOFFS_AUTO_DETECT", envir = globalenv()),
                       error = function(e) NULL)
  on.exit({
    if (!is.null(old_auto)) assign("IS_PLAYOFFS_AUTO_DETECT", old_auto, envir = globalenv())
  }, add = TRUE)

  assign("IS_PLAYOFFS_AUTO_DETECT", FALSE, envir = globalenv())
  expect_false(is_playoffs(as.Date("2026-05-15")))
})

test_that("apply_playoff_rotation_clamp zeros bench players beyond top-N", {
  skip_if_not(exists("apply_playoff_rotation_clamp", mode = "function"))
  old_auto <- tryCatch(get("IS_PLAYOFFS_AUTO_DETECT", envir = globalenv()),
                       error = function(e) NULL)
  old_start <- tryCatch(get("PLAYOFFS_START_DATE", envir = globalenv()),
                        error = function(e) NULL)
  old_depth <- tryCatch(get("PLAYOFF_ROTATION_DEPTH", envir = globalenv()),
                        error = function(e) NULL)
  on.exit({
    if (!is.null(old_auto))  assign("IS_PLAYOFFS_AUTO_DETECT", old_auto, envir = globalenv())
    if (!is.null(old_start)) assign("PLAYOFFS_START_DATE", old_start, envir = globalenv())
    if (!is.null(old_depth)) assign("PLAYOFF_ROTATION_DEPTH", old_depth, envir = globalenv())
  }, add = TRUE)
  assign("IS_PLAYOFFS_AUTO_DETECT", TRUE, envir = globalenv())
  assign("PLAYOFFS_START_DATE", "2026-04-18", envir = globalenv())
  assign("PLAYOFF_ROTATION_DEPTH", 3L, envir = globalenv())
  assign("espn_list_scores", function(date) NULL, envir = globalenv())
  on.exit(rm("espn_list_scores", envir = globalenv()), add = TRUE)

  pr <- data.frame(
    player_id = sprintf("p%02d", 1:10),
    team = rep(c("BOS", "DEN"), each = 5),
    projected_minutes = c(36, 32, 28, 18, 8, 34, 30, 25, 15, 5),
    mu_pts = c(20, 18, 14, 9, 4, 22, 18, 14, 8, 3),
    mu_reb = c(6, 5, 4, 3, 1, 7, 5, 4, 2, 1),
    mu_ast = c(4, 6, 3, 2, 1, 5, 4, 3, 2, 0.5),
    availability = rep(1, 10),
    stringsAsFactors = FALSE
  )

  clamped <- apply_playoff_rotation_clamp(pr, date = as.Date("2026-04-20"))

  ## Top-3 per team retained
  bos <- clamped[clamped$team == "BOS", ]
  den <- clamped[clamped$team == "DEN", ]
  expect_equal(sum(bos$projected_minutes > 0), 3)
  expect_equal(sum(den$projected_minutes > 0), 3)

  ## Bench zeroed
  bench_bos <- bos[bos$projected_minutes == 0, ]
  expect_true(all(bench_bos$mu_pts == 0))
  expect_true(all(bench_bos$availability == 0))

  ## Top-3 mu_pts unchanged (only minutes redistributed, not stats)
  expect_equal(sort(bos$mu_pts[bos$mu_pts > 0]), sort(c(20, 18, 14)))

  ## Minutes redistributed: total should equal pre-clamp total per team
  bos_pre <- pr[pr$team == "BOS", ]
  den_pre <- pr[pr$team == "DEN", ]
  expect_equal(sum(bos$projected_minutes), sum(bos_pre$projected_minutes), tolerance = 1)
  expect_equal(sum(den$projected_minutes), sum(den_pre$projected_minutes), tolerance = 1)

  ## No single player exceeds 44 minutes
  expect_true(all(clamped$projected_minutes <= 44))
})

test_that("apply_playoff_rotation_clamp is a no-op during regular season", {
  skip_if_not(exists("apply_playoff_rotation_clamp", mode = "function"))
  old_start <- tryCatch(get("PLAYOFFS_START_DATE", envir = globalenv()),
                        error = function(e) NULL)
  on.exit({
    if (!is.null(old_start)) assign("PLAYOFFS_START_DATE", old_start, envir = globalenv())
  }, add = TRUE)
  assign("PLAYOFFS_START_DATE", "2026-04-18", envir = globalenv())
  assign("espn_list_scores", function(date) NULL, envir = globalenv())
  on.exit(rm("espn_list_scores", envir = globalenv()), add = TRUE)

  pr <- data.frame(
    player_id = sprintf("p%02d", 1:6),
    team = rep("BOS", 6),
    projected_minutes = c(36, 32, 28, 18, 8, 4),
    mu_pts = c(20, 18, 14, 9, 4, 2),
    mu_reb = c(6, 5, 4, 3, 1, 0.5),
    mu_ast = c(4, 6, 3, 2, 1, 0.3),
    availability = rep(1, 6),
    stringsAsFactors = FALSE
  )
  clamped <- apply_playoff_rotation_clamp(pr, date = as.Date("2026-03-01"))
  expect_equal(clamped, pr)
})

## =============================================================================
## Scope 2c — Play-in gate split
## =============================================================================

test_that("is_playoff_rotation_tight returns TRUE for play-in dates", {
  skip_if_not(exists("is_playoff_rotation_tight", mode = "function"))
  old_auto <- tryCatch(get("IS_PLAYOFFS_AUTO_DETECT", envir = globalenv()),
                       error = function(e) NULL)
  on.exit({
    if (!is.null(old_auto)) assign("IS_PLAYOFFS_AUTO_DETECT", old_auto, envir = globalenv())
  }, add = TRUE)
  assign("IS_PLAYOFFS_AUTO_DETECT", TRUE, envir = globalenv())

  ## Stub ESPN to return play-in (season_type=5) for 2026-04-15
  assign("espn_list_scores", function(date) {
    d <- as.Date(date)
    if (d == as.Date("2026-04-15")) {
      data.frame(season_type = 5L, is_playoffs_espn = FALSE, stringsAsFactors = FALSE)
    } else if (d == as.Date("2026-04-18")) {
      data.frame(season_type = 3L, is_playoffs_espn = TRUE, stringsAsFactors = FALSE)
    } else if (d == as.Date("2026-03-15")) {
      data.frame(season_type = 2L, is_playoffs_espn = FALSE, stringsAsFactors = FALSE)
    } else {
      NULL
    }
  }, envir = globalenv())
  on.exit(rm("espn_list_scores", envir = globalenv()), add = TRUE)

  ## Play-in: rotation tight, but NOT a series

  expect_true(is_playoff_rotation_tight(as.Date("2026-04-15")))
  expect_false(is_playoff_series(as.Date("2026-04-15")))

  ## True playoffs: both TRUE
  expect_true(is_playoff_rotation_tight(as.Date("2026-04-18")))
  expect_true(is_playoff_series(as.Date("2026-04-18")))

  ## Regular season: both FALSE
  expect_false(is_playoff_rotation_tight(as.Date("2026-03-15")))
  expect_false(is_playoff_series(as.Date("2026-03-15")))
})

test_that("get_playoff_series_context returns NA for play-in dates", {
  skip_if_not(exists("get_playoff_series_context", mode = "function"))
  old_auto <- tryCatch(get("IS_PLAYOFFS_AUTO_DETECT", envir = globalenv()),
                       error = function(e) NULL)
  on.exit({
    if (!is.null(old_auto)) assign("IS_PLAYOFFS_AUTO_DETECT", old_auto, envir = globalenv())
  }, add = TRUE)
  assign("IS_PLAYOFFS_AUTO_DETECT", TRUE, envir = globalenv())

  assign("espn_list_scores", function(date) {
    data.frame(season_type = 5L, is_playoffs_espn = FALSE,
               home_team_abbrev = "GSW", away_team_abbrev = "LAC",
               series_game_number = NA_integer_,
               series_home_wins = NA_integer_, series_away_wins = NA_integer_,
               stringsAsFactors = FALSE)
  }, envir = globalenv())
  on.exit(rm("espn_list_scores", envir = globalenv()), add = TRUE)

  ctx <- get_playoff_series_context(as.Date("2026-04-15"), "GSW")
  expect_true(is.na(ctx$series_game_number))
  expect_true(is.na(ctx$is_elimination_game))
})

## =============================================================================

test_that("get_series_rest_diff handles missing inputs", {
  skip_if_not(exists("get_series_rest_diff", mode = "function"))
  expect_true(is.na(get_series_rest_diff(NULL, "BOS", as.Date("2026-04-20"))))
  expect_true(is.na(get_series_rest_diff("BOS", NULL, as.Date("2026-04-20"))))
  expect_true(is.na(get_series_rest_diff("BOS", "DEN", "not-a-date")))
})

test_that("get_series_rest_diff computes rest delta from team_logs", {
  skip_if_not(exists("get_series_rest_diff", mode = "function"))
  team_logs <- data.frame(
    team = c("BOS", "BOS", "DEN", "DEN"),
    game_date = as.Date(c("2026-04-15", "2026-04-17",
                          "2026-04-14", "2026-04-18")),
    stringsAsFactors = FALSE
  )
  ## On 2026-04-20: BOS last played 04-17 (3 days), DEN last played 04-18 (2 days)
  rd <- get_series_rest_diff("BOS", "DEN", as.Date("2026-04-20"),
                             team_logs = team_logs)
  expect_equal(rd, 1)
})
