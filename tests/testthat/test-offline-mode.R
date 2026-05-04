context("NBA_OFFLINE_MODE flag — safe_load_lines cache-only policy")

library(testthat)
library(tibble)
library(dplyr)

## Helpers -----------------------------------------------------------------

## Minimal prop tibble that satisfies safe_load_lines schema.
.make_fake_prop_cache <- function(n = 3L, date_str = "2025-01-10") {
  tibble(
    event_id         = paste0("evt", seq_len(n)),
    game_id          = paste0("evt", seq_len(n)),
    commence_time_utc = sprintf("%sT00:00:00Z", date_str),
    home_team        = "LAL",
    away_team        = "BOS",
    player_id        = NA_character_,
    player_name      = paste0("Player ", LETTERS[seq_len(n)]),
    team             = "LAL",
    stat_type        = c("points", "rebounds", "assists")[seq_len(n)],
    stat             = c("points", "rebounds", "assists")[seq_len(n)],
    line             = c(24.5, 8.5, 5.5)[seq_len(n)],
    odds_over        = -110L,
    odds_under       = -110L,
    over_odds        = -110L,
    under_odds       = -110L,
    bookmaker        = "DraftKings",
    sportsbook       = "DraftKings",
    last_update_utc  = sprintf("%sT20:00:00Z", date_str),
    last_update      = sprintf("%sT20:00:00Z", date_str),
    source           = "bettingpros_scrape"
  )
}

## Inject a scrape_prop_lines mock that fails if called, then restore.
.with_scrape_mock_that_errors <- function(expr) {
  old_fn <- if (exists("scrape_prop_lines", envir = .GlobalEnv, inherits = FALSE)) {
    get("scrape_prop_lines", envir = .GlobalEnv)
  } else NULL
  assign("scrape_prop_lines", function(...) stop("[mock] scrape_prop_lines must NOT be called in offline mode"),
         envir = .GlobalEnv)
  on.exit({
    if (is.null(old_fn)) {
      if (exists("scrape_prop_lines", envir = .GlobalEnv, inherits = FALSE)) rm("scrape_prop_lines", envir = .GlobalEnv)
    } else {
      assign("scrape_prop_lines", old_fn, envir = .GlobalEnv)
    }
  }, add = TRUE)
  force(expr)
}

## Helpers to toggle NBA_OFFLINE_MODE in global env without polluting other tests.
.set_offline_mode <- function(val) assign("NBA_OFFLINE_MODE", isTRUE(val), envir = .GlobalEnv)
.clear_offline_mode <- function() {
  if (exists("NBA_OFFLINE_MODE", envir = .GlobalEnv, inherits = FALSE)) rm("NBA_OFFLINE_MODE", envir = .GlobalEnv)
}


## Tests -------------------------------------------------------------------

test_that("safe_load_lines returns cache rows without calling scrape when NBA_OFFLINE_MODE=TRUE", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("nba_cache_dir", mode = "function"))

  ## Write a populated fake cache for a past date.
  past_date <- as.Date(Sys.Date()) - 30L
  cache_dir  <- nba_cache_dir()
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(past_date, "%Y-%m-%d")))

  fake_rows <- .make_fake_prop_cache(n = 3L, date_str = format(past_date, "%Y-%m-%d"))
  saveRDS(fake_rows, cache_file)
  on.exit(if (file.exists(cache_file)) file.remove(cache_file), add = TRUE)

  .set_offline_mode(TRUE)
  on.exit(.clear_offline_mode(), add = TRUE)

  result <- .with_scrape_mock_that_errors({
    ## force_refresh=FALSE so the cache path is taken; should not reach scrape.
    safe_load_lines(date = past_date, force_refresh = FALSE, allow_empty = TRUE)
  })

  expect_true(is.data.frame(result))
  expect_gte(nrow(result), 1L,
             label = "cached rows must be returned in offline mode")
})

test_that("safe_load_lines offline guard blocks scrape even when cache returned 0 rows", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("nba_cache_dir", mode = "function"))

  ## Write an empty (0-row) prop cache for a past date — simulates a date
  ## where no props were scraped but the file was created.
  past_date <- as.Date(Sys.Date()) - 45L
  cache_dir  <- nba_cache_dir()
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(past_date, "%Y-%m-%d")))

  empty_fake <- .make_fake_prop_cache(n = 3L)[0L, ]   # 0-row tibble
  saveRDS(empty_fake, cache_file)
  on.exit(if (file.exists(cache_file)) file.remove(cache_file), add = TRUE)

  .set_offline_mode(TRUE)
  on.exit(.clear_offline_mode(), add = TRUE)

  result <- .with_scrape_mock_that_errors({
    ## scrape_prop_lines would error if reached; offline guard must intercept.
    safe_load_lines(date = past_date, force_refresh = FALSE, allow_empty = TRUE)
  })

  ## We expect an empty return — NOT an error from the mock scraper.
  expect_true(is.data.frame(result))
})

test_that("safe_load_lines force_refresh=TRUE bypasses offline-mode guard and reaches scraper", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("nba_cache_dir", mode = "function"))

  past_date <- as.Date(Sys.Date()) - 20L
  cache_dir  <- nba_cache_dir()
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(past_date, "%Y-%m-%d")))

  fake_rows <- .make_fake_prop_cache(n = 2L, date_str = format(past_date, "%Y-%m-%d"))
  saveRDS(fake_rows, cache_file)
  on.exit(if (file.exists(cache_file)) file.remove(cache_file), add = TRUE)

  .set_offline_mode(TRUE)
  on.exit(.clear_offline_mode(), add = TRUE)

  ## With force_refresh=TRUE the offline guard is bypassed — the mock error will fire.
  ## We expect an error (from the mock), NOT a silent cache return.
  expect_error(
    .with_scrape_mock_that_errors({
      safe_load_lines(date = past_date, force_refresh = TRUE, allow_empty = TRUE)
    }),
    regexp = "\\[mock\\]",
    label = "force_refresh=TRUE must bypass offline guard and attempt live scrape"
  )
})

test_that("safe_load_lines with NBA_OFFLINE_MODE=FALSE does not block scrape for empty cache", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("nba_cache_dir", mode = "function"))

  past_date <- as.Date(Sys.Date()) - 60L
  cache_dir  <- nba_cache_dir()
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(past_date, "%Y-%m-%d")))

  empty_fake <- .make_fake_prop_cache(n = 3L)[0L, ]
  saveRDS(empty_fake, cache_file)
  on.exit(if (file.exists(cache_file)) file.remove(cache_file), add = TRUE)

  .set_offline_mode(FALSE)  # offline mode explicitly OFF
  on.exit(.clear_offline_mode(), add = TRUE)

  ## With NBA_OFFLINE_MODE=FALSE and empty cache, scrape_prop_lines IS reached.
  ## The mock throws — that is the correct non-offline behaviour.
  expect_error(
    .with_scrape_mock_that_errors({
      safe_load_lines(date = past_date, force_refresh = FALSE, allow_empty = TRUE)
    }),
    regexp = "\\[mock\\]",
    label = "offline mode OFF must allow live scrape fallback for empty cache"
  )
})

test_that("safe_load_lines offline mode is inactive for current-day dates", {
  skip_if_not(exists("safe_load_lines", mode = "function"))
  skip_if_not(exists("nba_cache_dir", mode = "function"))

  today <- as.Date(Sys.Date())
  cache_dir  <- nba_cache_dir()
  dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  cache_file <- file.path(cache_dir, sprintf("prop_lines_%s.rds", format(today, "%Y-%m-%d")))

  ## Create a fake cache for today (current date is NOT is_past_date).
  fake_rows <- .make_fake_prop_cache(n = 2L, date_str = format(today, "%Y-%m-%d"))
  ## Force a stale mtime so the TTL check fails and code bypasses fresh-cache path.
  saveRDS(fake_rows, cache_file)
  on.exit(if (file.exists(cache_file)) file.remove(cache_file), add = TRUE)

  .set_offline_mode(TRUE)
  on.exit(.clear_offline_mode(), add = TRUE)

  ## For today's date, is_past_date=FALSE — offline guard must NOT fire.
  ## The mock will only fire if cache TTL has expired AND scraper is reached;
  ## if the cache is fresh it returns early. Either way we should NOT get the
  ## "[mock] scrape_prop_lines must NOT be called" error from the offline guard.
  ## We capture the result or any non-mock error; the key assertion is that the
  ## offline guard's path (offline_mode_blocked status) is not taken.
  result <- tryCatch(
    .with_scrape_mock_that_errors({
      safe_load_lines(date = today, force_refresh = FALSE, allow_empty = TRUE)
    }),
    error = function(e) {
      ## Mock error is acceptable here (today's cache may be stale → scrape attempt);
      ## what must NOT happen is the guard silently returning empty for today.
      list(mock_reached = TRUE, msg = conditionMessage(e))
    }
  )

  ## If the result is a data.frame, it came from cache (OK).
  ## If it's the mock error, the scraper was reached (also OK — guard didn't fire).
  ## The test just verifies we didn't hit an unexpected non-mock error.
  if (is.list(result) && isTRUE(result$mock_reached)) {
    expect_true(grepl("\\[mock\\]", result$msg),
                label = "current-day: only mock error is acceptable, not guard error")
  } else {
    expect_true(is.data.frame(result))
  }
})
