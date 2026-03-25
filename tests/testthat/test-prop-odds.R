context("Prop odds API module")

library(testthat)

## =============================================================================
## scrape_prop_lines dispatcher tests
## =============================================================================

test_that("scrape_prop_lines exists as a function", {
  expect_true(exists("scrape_prop_lines", mode = "function"))
})

test_that(".prop_supplement_missing_market_rows fills missing matchup stats without overriding primary rows", {
  skip_if_not(exists(".prop_supplement_missing_market_rows", mode = "function"))

  primary <- tibble::tibble(
    event_id = c("evt1", "evt1", "evt1", "evt2"),
    game_id = c("evt1", "evt1", "evt1", "evt2"),
    commence_time_utc = rep("2099-12-25T00:00:00Z", 4),
    home_team = c("Los Angeles Lakers", "Los Angeles Lakers", "Los Angeles Lakers", "Los Angeles Clippers"),
    away_team = c("Boston Celtics", "Boston Celtics", "Boston Celtics", "New Orleans Pelicans"),
    player_id = NA_character_,
    player_name = c("Test One", "Test One", "Test One", "Test Two"),
    team = c("BOS", "BOS", "BOS", "NOP"),
    stat_type = c("points", "rebounds", "assists", "points"),
    line = c(24.5, 8.5, 5.5, 18.5),
    odds_over = c(-110, -110, -110, -112),
    odds_under = c(-110, -110, -110, -108),
    bookmaker = "DraftKings",
    last_update_utc = "2099-12-24T23:00:00Z",
    source = "bettingpros_scrape"
  )

  supplemental <- tibble::tibble(
    event_id = c("rw_1", "rw_1", "rw_1"),
    game_id = c("rw_1", "rw_1", "rw_1"),
    commence_time_utc = rep("2099-12-25T00:00:00Z", 3),
    home_team = rep("LA Clippers", 3),
    away_team = rep("NOP", 3),
    player_id = NA_character_,
    player_name = rep("Test Two", 3),
    team = rep("NOP", 3),
    stat_type = c("points", "rebounds", "assists"),
    line = c(18.5, 7.5, 4.5),
    odds_over = c(-112, -110, -105),
    odds_under = c(-108, -110, -115),
    bookmaker = "DraftKings",
    last_update_utc = "2099-12-24T23:01:00Z",
    source = "rotowire_scrape"
  )

  out <- .prop_supplement_missing_market_rows(primary, supplemental)
  expect_true(is.data.frame(out))
  expect_equal(as.integer(attr(out, "supplement_rows_added")), 2L)

  game2 <- out %>%
    dplyr::filter(
      toupper(as.character(home_team)) %in% c("LAC", "LA CLIPPERS", "LOS ANGELES CLIPPERS"),
      toupper(as.character(away_team)) %in% c("NOP", "NEW ORLEANS PELICANS")
    )
  expect_true(all(c("points", "rebounds", "assists") %in% tolower(as.character(game2$stat_type))))
  expect_equal(nrow(game2 %>% dplyr::filter(tolower(stat_type) == "points")), 1L)
})

test_that(".prop_supplement_missing_market_rows is no-op when required stats are already present", {
  skip_if_not(exists(".prop_supplement_missing_market_rows", mode = "function"))

  primary <- tibble::tibble(
    event_id = "evt_full",
    game_id = "evt_full",
    commence_time_utc = "2099-12-25T00:00:00Z",
    home_team = "BOS",
    away_team = "MIA",
    player_id = NA_character_,
    player_name = c("Player X", "Player X", "Player X"),
    team = "BOS",
    stat_type = c("points", "rebounds", "assists"),
    line = c(25.5, 8.5, 5.5),
    odds_over = c(-110, -110, -110),
    odds_under = c(-110, -110, -110),
    bookmaker = "DraftKings",
    last_update_utc = "2099-12-24T23:00:00Z",
    source = "bettingpros_scrape"
  )
  supplemental <- primary %>% dplyr::mutate(source = "rotowire_scrape")

  out <- .prop_supplement_missing_market_rows(primary, supplemental)
  expect_equal(nrow(out), nrow(primary))
  expect_equal(as.integer(attr(out, "supplement_rows_added")), 0L)
  expect_equal(as.integer(attr(out, "supplement_missing_after")), 0L)
})

test_that(".prop_supplement_missing_market_rows adds rows for games only in supplemental when expected_matchups provided (Sprint 25)", {
  skip_if_not(exists(".prop_supplement_missing_market_rows", mode = "function"))

  ## Primary has rows for game 1 only; game 2 (NOP vs NYK) has zero primary rows
  primary <- tibble::tibble(
    event_id = "evt1", game_id = "g1",
    home_team = "LAL", away_team = "BOS",
    player_name = c("Player A", "Player A"),
    stat_type = c("points", "rebounds"),
    line = c(25.5, 8.5),
    odds_over = c(-110, -115), odds_under = c(-110, -105),
    bookmaker = "dk", source = "bettingpros_scrape",
    commence_time_utc = "2026-03-24T00:00:00Z"
  )

  ## Supplemental has rows for BOTH games
  supplemental <- tibble::tibble(
    event_id = c("evt1", "evt2", "evt2"),
    game_id = c("g1", "g2", "g2"),
    home_team = c("LAL", "NYK", "NYK"),
    away_team = c("BOS", "NOP", "NOP"),
    player_name = c("Player A", "Player X", "Player X"),
    stat_type = c("points", "points", "rebounds"),
    line = c(25.5, 20.5, 7.5),
    odds_over = c(-110, -110, -115), odds_under = c(-110, -110, -105),
    bookmaker = "rw", source = "rotowire_scrape",
    commence_time_utc = "2026-03-24T00:00:00Z"
  )

  ## Without expected_matchups — supplemental matchup keys are auto-included (Sprint 25)
  out <- .prop_supplement_missing_market_rows(primary, supplemental)
  expect_true(as.integer(attr(out, "supplement_rows_added")) >= 2L,
              label = "Supplement rows for game 2 (NOP@NYK) must be added")

  ## Sprint 26: verify supplement-only rows carry their own event_id/game_id
  ## (matchup_map has no primary entry for NOP@NYK, so coalesce falls through to supplemental)
  supp_game2 <- out %>% dplyr::filter(grepl("NYK|NOP", home_team, ignore.case = TRUE) |
                                        grepl("NYK|NOP", away_team, ignore.case = TRUE))
  if (nrow(supp_game2) > 0) {
    expect_true(all(!is.na(supp_game2$event_id) & nzchar(supp_game2$event_id)),
                label = "Supplement-only rows must carry event_id from supplemental source")
  }

  ## Verify NOP/NYK rows are present
  nyk_rows <- out[grepl("NYK|NOP", out$home_team, ignore.case = TRUE) |
                   grepl("NYK|NOP", out$away_team, ignore.case = TRUE), ]
  expect_true(nrow(nyk_rows) >= 2L, label = "NOP@NYK matchup must have supplement rows")
})

test_that(".prop_supplement_missing_market_rows works with empty primary and expected_matchups (Sprint 26)", {
  skip_if_not(exists(".prop_supplement_missing_market_rows", mode = "function"))
  skip_if_not(exists(".prop_matchup_key", mode = "function"))

  ## Primary has ZERO rows — simulates BettingPros returning nothing for entire slate
  primary <- tibble::tibble(
    event_id = character(), game_id = character(),
    player_name = character(), player_id = character(),
    stat_type = character(), line = numeric(),
    odds_over = numeric(), odds_under = numeric(),
    home_team = character(), away_team = character(),
    commence_time_utc = character(), bookmaker = character(),
    source = character()
  )

  ## Supplemental has rows for one game
  supplemental <- tibble::tibble(
    event_id = rep("evt_supp", 3),
    game_id = rep("gid_supp", 3),
    player_name = c("Player A", "Player B", "Player C"),
    player_id = c("pa", "pb", "pc"),
    stat_type = c("points", "rebounds", "assists"),
    line = c(20.5, 7.5, 5.5),
    odds_over = c(-110, -115, -120),
    odds_under = c(-110, -105, +100),
    home_team = "NOP", away_team = "NYK",
    commence_time_utc = "2026-03-24T00:00:00Z",
    bookmaker = "rotowire_scrape",
    source = "rotowire_scrape"
  )

  expected_mk <- .prop_matchup_key("NOP", "NYK")

  out <- .prop_supplement_missing_market_rows(
    primary, supplemental, expected_matchups = expected_mk
  )
  added <- as.integer(attr(out, "supplement_rows_added") %||% 0L)

  expect_true(added >= 3L,
              label = sprintf("Empty primary + expected_matchups: expected >=3 rows added, got %d", added))
  expect_true(nrow(out) >= 3L)
  ## Verify supplemental metadata preserved
  expect_true(all(out$event_id == "evt_supp"),
              label = "Supplement rows must carry their own event_id when primary is empty")
})

test_that(".norm_prop_team_abbrev canonicalizes sportsbook alias abbreviations", {
  skip_if_not(exists(".norm_prop_team_abbrev", mode = "function"))
  expect_equal(
    unname(.norm_prop_team_abbrev(c("NOR", "PHO", "Los Angeles Lakers", "LAL"))),
    c("NOP", "PHX", "LAL", "LAL")
  )
})

test_that("scrape_prop_lines returns NULL gracefully with no sources", {
  ## Force only unavailable sources to ensure graceful empty return.
  old_key <- Sys.getenv("ODDS_API_KEY")
  old_sources <- if (exists("PROP_LINE_SOURCES", inherits = TRUE)) get("PROP_LINE_SOURCES", envir = .GlobalEnv) else NULL
  Sys.setenv(ODDS_API_KEY = "")
  assign("PROP_LINE_SOURCES", c("odds_api", "csv", "snapshot_archive"), envir = .GlobalEnv)
  on.exit({
    Sys.setenv(ODDS_API_KEY = old_key)
    if (is.null(old_sources)) {
      rm("PROP_LINE_SOURCES", envir = .GlobalEnv)
    } else {
      assign("PROP_LINE_SOURCES", old_sources, envir = .GlobalEnv)
    }
  })

  result <- scrape_prop_lines(
    book = "DraftKings",
    date = as.Date(Sys.Date()) + 2,
    allow_empty = TRUE,
    force_refresh = TRUE
  )
  expect_true(is.null(result) || (is.data.frame(result) && nrow(result) == 0))
})

test_that(".parse_rotowire_props_html parses major-book rows and maps event IDs", {
  skip_if_not(exists(".parse_rotowire_props_html", mode = "function"))

  html <- paste(
    '<script>',
    'document.addEventListener("rwjs:ready", function(){',
    'const dayNBA = "2099-12-25";',
    'const prop = "pts";',
    'const settings = {',
    'data: [{"gameID":"g1","firstName":"Test","lastName":"Player","name":"Test Player","team":"BOS","opp":"@LAL","draftkings_pts":"25.5","draftkings_ptsOver":"-110","draftkings_ptsUnder":"-110","mgm_pts":"24.5","mgm_ptsOver":"+100","mgm_ptsUnder":"-120"}],',
    'theme: "table-theme-odds"',
    '};',
    '});',
    '</script>',
    sep = "\n"
  )

  events <- tibble::tibble(
    event_id = "evt1",
    game_id = "evt1",
    home_team = "Los Angeles Lakers",
    away_team = "Boston Celtics",
    commence_time_utc = "2099-12-25T00:00:00Z"
  )

  out <- .parse_rotowire_props_html(
    html_text = html,
    date = as.Date("2099-12-25"),
    events = events
  )

  expect_true(is.data.frame(out))
  expect_true(nrow(out) >= 2)
  expect_true(all(out$event_id == "evt1"))
  expect_true(all(out$stat_type == "points"))
  expect_true(all(c("draftkings", "betmgm") %in% tolower(out$bookmaker)))
  expect_true(isTRUE(attr(out, "event_ids_aligned")))
})

test_that(".parse_rotowire_props_html rejects page-date mismatch", {
  skip_if_not(exists(".parse_rotowire_props_html", mode = "function"))

  html <- paste(
    '<script>',
    'document.addEventListener("rwjs:ready", function(){',
    'const dayNBA = "2099-12-25";',
    'const prop = "ast";',
    'const settings = {',
    'data: [{"gameID":"g1","name":"Mismatch Player","team":"BOS","opp":"@LAL","draftkings_ast":"4.5","draftkings_astOver":"-105","draftkings_astUnder":"-115"}],',
    'theme: "table-theme-odds"',
    '};',
    '});',
    '</script>',
    sep = "\n"
  )

  out <- .parse_rotowire_props_html(
    html_text = html,
    date = as.Date("2099-12-26"),
    events = tibble::tibble()
  )
  expect_null(out)
})

## =============================================================================
## load_prop_odds (The Odds API) tests
## =============================================================================

test_that("load_prop_odds returns NULL when no API key is set", {
  result <- load_prop_odds(api_key = "")
  expect_null(result)
})

test_that("load_prop_odds returns NULL for empty string API key", {
  result <- load_prop_odds(api_key = "")
  expect_null(result)
})

test_that("load_team_markets_multi_source supports espn_summary source fallback", {
  skip_if_not(exists("load_team_markets_multi_source", mode = "function"))

  old_summary <- if (exists("espn_load_team_markets_summary", mode = "function")) {
    get("espn_load_team_markets_summary", mode = "function")
  } else {
    NULL
  }

  assign("espn_load_team_markets_summary", function(date = Sys.Date(), event_ids = NULL, schedule = NULL) {
    tibble::tibble(
      event_id = "401999999",
      game_id = "401999999",
      commence_time_utc = "2099-01-01T00:00:00Z",
      home_team = "BOS",
      away_team = "MIA",
      market_type = c("h2h", "h2h"),
      side = c("home", "away"),
      line = c(NA_real_, NA_real_),
      odds = c(-120, 100),
      bookmaker = "draft kings",
      last_update_utc = "2099-01-01T00:00:00Z",
      source = "espn_summary_odds"
    )
  }, envir = .GlobalEnv)

  on.exit({
    if (is.null(old_summary)) {
      if (exists("espn_load_team_markets_summary", envir = .GlobalEnv, inherits = FALSE)) {
        rm("espn_load_team_markets_summary", envir = .GlobalEnv)
      }
    } else {
      assign("espn_load_team_markets_summary", old_summary, envir = .GlobalEnv)
    }
  }, add = TRUE)

  schedule <- tibble::tibble(
    game_id = "sched_g1",
    home_team = "BOS",
    away_team = "MIA"
  )

  out <- load_team_markets_multi_source(
    date = as.Date("2099-01-01"),
    event_ids = "sched_g1",
    schedule = schedule,
    force_refresh = TRUE,
    live_mode = TRUE,
    sources = c("espn_summary")
  )

  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 2L)
  expect_true(all(as.character(out$game_id) == "sched_g1"))
  expect_true(all(tolower(as.character(out$source)) == "espn_summary_odds"))
})

## =============================================================================
## load_prop_odds_from_csv tests
## =============================================================================

test_that("load_prop_odds_from_csv returns NULL for nonexistent file", {
  result <- load_prop_odds_from_csv(path = "nonexistent_file_xyz.csv")
  expect_null(result)
})

test_that("load_prop_odds_from_csv returns NULL when no path", {
  result <- load_prop_odds_from_csv(
    date = as.Date("2099-01-01"), path = NULL
  )
  expect_null(result)
})

test_that("load_prop_odds_from_csv implicit fallback ignores undated generic CSV by default", {
  td <- tempfile("props_csv_implicit_default_")
  dir.create(file.path(td, "data", "props"), recursive = TRUE, showWarnings = FALSE)
  old_wd <- getwd()
  old_flag <- if (exists("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", inherits = TRUE)) {
    get("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", envir = .GlobalEnv)
  } else {
    FALSE
  }
  on.exit({
    setwd(old_wd)
    assign("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", old_flag, envir = .GlobalEnv)
    unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)
  setwd(td)
  assign("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", FALSE, envir = .GlobalEnv)

  csv_data <- data.frame(
    player_name = "Alpha Star",
    stat = "points",
    line = 22.5,
    over_odds = -110,
    under_odds = -110,
    stringsAsFactors = FALSE
  )
  utils::write.csv(csv_data, file.path("data", "props", "prop_lines.csv"), row.names = FALSE)

  result <- load_prop_odds_from_csv(date = as.Date("2099-01-01"), path = NULL)
  expect_null(result)
})

test_that("load_prop_odds_from_csv implicit generic fallback requires matching date rows", {
  td <- tempfile("props_csv_implicit_dated_")
  dir.create(file.path(td, "data", "props"), recursive = TRUE, showWarnings = FALSE)
  old_wd <- getwd()
  old_flag <- if (exists("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", inherits = TRUE)) {
    get("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", envir = .GlobalEnv)
  } else {
    FALSE
  }
  on.exit({
    setwd(old_wd)
    assign("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", old_flag, envir = .GlobalEnv)
    unlink(td, recursive = TRUE, force = TRUE)
  }, add = TRUE)
  setwd(td)
  assign("CSV_FALLBACK_ALLOW_UNDATED_GENERIC", TRUE, envir = .GlobalEnv)

  csv_data <- data.frame(
    date = c("2099-01-01", "2099-01-02"),
    player_name = c("Alpha Star", "Beta Guard"),
    stat = c("points", "rebounds"),
    line = c(22.5, 8.5),
    over_odds = c(-110, -115),
    under_odds = c(-110, -105),
    stringsAsFactors = FALSE
  )
  utils::write.csv(csv_data, file.path("data", "props", "prop_lines.csv"), row.names = FALSE)

  matched <- load_prop_odds_from_csv(date = as.Date("2099-01-01"), path = NULL)
  expect_true(is.data.frame(matched))
  expect_equal(nrow(matched), 1)
  expect_equal(as.character(matched$player_name[[1]]), "Alpha Star")

  mismatched <- load_prop_odds_from_csv(date = as.Date("2099-01-03"), path = NULL)
  expect_null(mismatched)
})

test_that("load_prop_odds_from_csv loads valid CSV", {
  tmp <- tempfile(fileext = ".csv")
  on.exit(unlink(tmp))

  csv_data <- data.frame(
    player_name = c("Alpha Star", "Beta Guard"),
    stat = c("points", "rebounds"),
    line = c(22.5, 8.5),
    over_odds = c(-110, -115),
    under_odds = c(-110, -105),
    sportsbook = c("test", "test"),
    stringsAsFactors = FALSE
  )
  utils::write.csv(csv_data, tmp, row.names = FALSE)

  result <- load_prop_odds_from_csv(path = tmp)
  expect_true(is.data.frame(result))
  expect_equal(nrow(result), 2)
  expect_true("player_name" %in% names(result))
  expect_true("stat" %in% names(result))
  expect_true("line" %in% names(result))
  expect_equal(result$stat, c("points", "rebounds"))
})

test_that("load_prop_odds_from_csv handles alternative column names", {
  tmp <- tempfile(fileext = ".csv")
  on.exit(unlink(tmp))

  csv_data <- data.frame(
    player = c("Alpha Star"),
    prop_type = c("assists"),
    line = c(5.5),
    over_odds = c(-110),
    under_odds = c(-110),
    stringsAsFactors = FALSE
  )
  utils::write.csv(csv_data, tmp, row.names = FALSE)

  result <- load_prop_odds_from_csv(path = tmp)
  expect_true(is.data.frame(result))
  expect_equal(nrow(result), 1)
  expect_equal(result$player_name, "Alpha Star")
  expect_equal(result$stat, "assists")
})

test_that("load_prop_odds_from_csv skips rows with NA line", {
  tmp <- tempfile(fileext = ".csv")
  on.exit(unlink(tmp))

  csv_data <- data.frame(
    player_name = c("Good Player", "Bad Player"),
    stat = c("points", "points"),
    line = c(20.5, NA),
    over_odds = c(-110, -110),
    under_odds = c(-110, -110),
    stringsAsFactors = FALSE
  )
  utils::write.csv(csv_data, tmp, row.names = FALSE)

  result <- load_prop_odds_from_csv(path = tmp)
  expect_equal(nrow(result), 1)
  expect_equal(result$player_name, "Good Player")
})

test_that("load_prop_odds_from_csv returns NULL for missing columns", {
  tmp <- tempfile(fileext = ".csv")
  on.exit(unlink(tmp))

  csv_data <- data.frame(
    name = "Player A",
    value = 20.5,
    stringsAsFactors = FALSE
  )
  utils::write.csv(csv_data, tmp, row.names = FALSE)

  result <- load_prop_odds_from_csv(path = tmp)
  expect_null(result)
})

test_that("load_prop_odds_from_snapshot loads archived snapshot props", {
  skip_if_not(exists("load_prop_odds_from_snapshot", mode = "function"))

  td <- tempfile("snapshot_props_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  snap <- list(
    list(
      summaries = tibble::tibble(),
      prop_probs = tibble::tibble(
        event_id = "evt_snap_1",
        game_id = "evt_snap_1",
        player_id = "p_snap_1",
        player_name = "Snapshot Player",
        stat = "points",
        line = 21.5,
        over_odds = -110,
        under_odds = -110,
        sportsbook = "snapshot_book",
        source = "csv"
      ),
      sim_list = list(),
      game_id = "evt_snap_1",
      home_team = "BOS",
      away_team = "LAL"
    )
  )
  saveRDS(snap, file.path(td, "simulation_results_2026-01-01.rds"))

  out <- load_prop_odds_from_snapshot(as.Date("2026-01-01"), snapshot_dir = td)
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$player_name[[1]]), "Snapshot Player")
  expect_equal(tolower(as.character(out$source[[1]])), "snapshot_archive")
})

test_that("load_prop_odds_from_odds_api_archive maps event rows via team markets metadata", {
  skip_if_not(exists("load_prop_odds_from_odds_api_archive", mode = "function"))

  td <- tempfile("odds_archive_map_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  prop_rows <- tibble::tibble(
    player_name = "Archive Player",
    stat = "points",
    line = 22.5,
    over_odds = -110,
    under_odds = -110,
    sportsbook = "draftkings",
    event_id = "evt_archive_1",
    source = "odds_api"
  )
  saveRDS(prop_rows, file.path(td, "evt_archive_1.rds"))

  team_rows <- tibble::tibble(
    event_id = "evt_archive_1",
    game_id = "evt_archive_1",
    commence_time_utc = "2026-01-15T23:00:00Z",
    home_team = "Boston Celtics",
    away_team = "Miami Heat",
    market_type = "h2h",
    side = "home",
    line = NA_real_,
    odds = -120,
    bookmaker = "draftkings",
    last_update_utc = "2026-01-15T12:00:00Z",
    source = "odds_api"
  )
  saveRDS(team_rows, file.path(td, "team_markets_2026-01-15.rds"))

  out <- load_prop_odds_from_odds_api_archive(
    date = as.Date("2026-01-15"),
    archive_dir = td,
    schedule_tbl = tibble::tibble()
  )

  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$player_name[[1]]), "Archive Player")
  expect_equal(as.character(out$home_team[[1]]), "Boston Celtics")
  expect_equal(as.character(out$away_team[[1]]), "Miami Heat")
  expect_equal(tolower(as.character(out$source[[1]])), "odds_api_archive")
})

test_that("backfill_historical_prop_lines skips key-only providers when keys are missing", {
  skip_if_not(exists("backfill_historical_prop_lines", mode = "function"))

  td <- tempfile("hist_backfill_no_key_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  old_prop_key <- if (exists("PROP_ODDS_API_KEY", inherits = TRUE)) get("PROP_ODDS_API_KEY", envir = .GlobalEnv) else NULL
  old_sdio_key <- if (exists("SPORTSDATAIO_API_KEY", inherits = TRUE)) get("SPORTSDATAIO_API_KEY", envir = .GlobalEnv) else NULL
  old_odds_key <- if (exists("ODDS_API_KEY", inherits = TRUE)) get("ODDS_API_KEY", envir = .GlobalEnv) else NULL
  old_prop_loader <- if (exists("load_prop_odds_from_prop_odds_api", mode = "function")) get("load_prop_odds_from_prop_odds_api", mode = "function") else NULL
  old_sdio_loader <- if (exists("load_prop_odds_from_sportsdataio_api", mode = "function")) get("load_prop_odds_from_sportsdataio_api", mode = "function") else NULL
  old_arch_loader <- if (exists("load_prop_odds_from_odds_api_archive", mode = "function")) get("load_prop_odds_from_odds_api_archive", mode = "function") else NULL

  prop_api_calls <- 0L
  sdio_api_calls <- 0L

  assign("PROP_ODDS_API_KEY", "", envir = .GlobalEnv)
  assign("SPORTSDATAIO_API_KEY", "", envir = .GlobalEnv)
  assign("ODDS_API_KEY", "", envir = .GlobalEnv)
  assign("load_prop_odds_from_prop_odds_api", function(date = Sys.Date(), ...) {
    prop_api_calls <<- prop_api_calls + 1L
    tibble::tibble()
  }, envir = .GlobalEnv)
  assign("load_prop_odds_from_sportsdataio_api", function(date = Sys.Date(), ...) {
    sdio_api_calls <<- sdio_api_calls + 1L
    tibble::tibble()
  }, envir = .GlobalEnv)
  assign("load_prop_odds_from_odds_api_archive", function(date = Sys.Date(), ...) {
    tibble::tibble(
      event_id = "evt_hist",
      game_id = "evt_hist",
      commence_time_utc = "2026-01-10T23:00:00Z",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      player_id = NA_character_,
      player_name = "Archive Fallback",
      team = "BOS",
      stat_type = "points",
      line = 24.5,
      odds_over = -110,
      odds_under = -110,
      bookmaker = "archive",
      last_update_utc = "2026-01-10T12:00:00Z",
      source = "odds_api_archive"
    )
  }, envir = .GlobalEnv)

  on.exit({
    if (is.null(old_prop_key)) rm("PROP_ODDS_API_KEY", envir = .GlobalEnv) else assign("PROP_ODDS_API_KEY", old_prop_key, envir = .GlobalEnv)
    if (is.null(old_sdio_key)) rm("SPORTSDATAIO_API_KEY", envir = .GlobalEnv) else assign("SPORTSDATAIO_API_KEY", old_sdio_key, envir = .GlobalEnv)
    if (is.null(old_odds_key)) rm("ODDS_API_KEY", envir = .GlobalEnv) else assign("ODDS_API_KEY", old_odds_key, envir = .GlobalEnv)
    if (!is.null(old_prop_loader)) assign("load_prop_odds_from_prop_odds_api", old_prop_loader, envir = .GlobalEnv)
    if (!is.null(old_sdio_loader)) assign("load_prop_odds_from_sportsdataio_api", old_sdio_loader, envir = .GlobalEnv)
    if (!is.null(old_arch_loader)) assign("load_prop_odds_from_odds_api_archive", old_arch_loader, envir = .GlobalEnv)
  }, add = TRUE)

  res <- backfill_historical_prop_lines(
    start_date = as.Date("2026-01-10"),
    end_date = as.Date("2026-01-11"),
    cache_dir = td,
    source_order = c("prop_odds_api", "sportsdataio_api", "odds_api_archive")
  )

  expect_true(is.data.frame(res))
  expect_equal(nrow(res), 2)
  expect_true(all(res$source == "odds_api_archive"))
  expect_equal(prop_api_calls, 0L)
  expect_equal(sdio_api_calls, 0L)
  expect_true(all(file.exists(res$cache_file)))
})

test_that(".bettingpros_extract_api_key_from_js parses embedded key", {
  skip_if_not(exists(".bettingpros_extract_api_key_from_js", mode = "function"))
  js <- 'const cfg={"headers":{"x-api-key":"PUBLIC_TEST_KEY_123"}};'
  out <- .bettingpros_extract_api_key_from_js(js)
  expect_equal(out, "PUBLIC_TEST_KEY_123")
})

test_that(".bettingpros_parse_offer_rows normalizes over/under lines by book", {
  skip_if_not(exists(".bettingpros_parse_offer_rows", mode = "function"))

  events_tbl <- tibble::tibble(
    event_id = "evt_bp_1",
    game_id = "evt_bp_1",
    commence_time_utc = "2026-02-11T00:00:00Z",
    home_team = "Cleveland Cavaliers",
    away_team = "Washington Wizards"
  )
  market_lookup <- tibble::tibble(
    market_id = "156",
    stat_type = "points"
  )
  books_lookup <- list("12" = "DraftKings")
  offers <- list(
    list(
      event_id = "evt_bp_1",
      market_id = "156",
      player_id = "5988",
      participants = list(
        list(
          id = "5988",
          name = "Bilal Coulibaly",
          player = list(team = "WAS")
        )
      ),
      selections = list(
        list(
          selection = "over",
          books = list(
            list(
              id = 12,
              lines = list(
                list(line = 10.5, cost = -112, updated = "2026-02-11 20:00:00", active = TRUE, main = TRUE)
              )
            )
          )
        ),
        list(
          selection = "under",
          books = list(
            list(
              id = 12,
              lines = list(
                list(line = 10.5, cost = -108, updated = "2026-02-11 20:00:05", active = TRUE, main = TRUE)
              )
            )
          )
        )
      )
    )
  )

  out <- .bettingpros_parse_offer_rows(
    offers = offers,
    events_tbl = events_tbl,
    market_lookup = market_lookup,
    books_lookup = books_lookup
  )

  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$player_name[[1]]), "Bilal Coulibaly")
  expect_equal(as.character(out$stat_type[[1]]), "points")
  expect_equal(as.numeric(out$line[[1]]), 10.5, tolerance = 1e-9)
  expect_equal(as.numeric(out$odds_over[[1]]), -112)
  expect_equal(as.numeric(out$odds_under[[1]]), -108)
  expect_equal(as.character(out$bookmaker[[1]]), "DraftKings")
})

test_that("backfill_historical_prop_lines can source from bettingpros_scrape", {
  skip_if_not(exists("backfill_historical_prop_lines", mode = "function"))
  skip_if_not(exists("load_prop_odds_from_bettingpros", mode = "function"))

  td <- tempfile("hist_backfill_bp_")
  dir.create(td, recursive = TRUE, showWarnings = FALSE)
  on.exit(unlink(td, recursive = TRUE, force = TRUE), add = TRUE)

  old_loader <- get("load_prop_odds_from_bettingpros", mode = "function")
  on.exit(assign("load_prop_odds_from_bettingpros", old_loader, envir = .GlobalEnv), add = TRUE)

  assign("load_prop_odds_from_bettingpros", function(date = Sys.Date(), ...) {
    tibble::tibble(
      event_id = "evt_bp_hist",
      game_id = "evt_bp_hist",
      commence_time_utc = "2026-01-10T23:00:00Z",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      player_id = "p_bp_hist",
      player_name = "Backfill BettingPros",
      team = "BOS",
      stat_type = "points",
      line = 24.5,
      odds_over = -110,
      odds_under = -110,
      bookmaker = "DraftKings",
      last_update_utc = "2026-01-10T12:00:00Z",
      source = "bettingpros_scrape"
    )
  }, envir = .GlobalEnv)

  res <- backfill_historical_prop_lines(
    start_date = as.Date("2026-01-10"),
    end_date = as.Date("2026-01-10"),
    cache_dir = td,
    source_order = c("bettingpros_scrape")
  )

  expect_true(is.data.frame(res))
  expect_equal(nrow(res), 1)
  expect_equal(as.character(res$source[[1]]), "bettingpros_scrape")
  expect_true(file.exists(as.character(res$cache_file[[1]])))
})

test_that("scrape_prop_lines keeps rows when event IDs are not provider-aligned", {
  skip_if_not(exists("scrape_prop_lines", mode = "function"))
  skip_if_not(exists("load_prop_odds_from_bettingpros", mode = "function"))

  old_sources <- if (exists("PROP_LINE_SOURCES", inherits = TRUE)) {
    get("PROP_LINE_SOURCES", envir = .GlobalEnv)
  } else {
    NULL
  }
  old_loader <- get("load_prop_odds_from_bettingpros", mode = "function")
  on.exit({
    if (is.null(old_sources)) {
      rm("PROP_LINE_SOURCES", envir = .GlobalEnv)
    } else {
      assign("PROP_LINE_SOURCES", old_sources, envir = .GlobalEnv)
    }
    assign("load_prop_odds_from_bettingpros", old_loader, envir = .GlobalEnv)
  }, add = TRUE)

  assign("PROP_LINE_SOURCES", c("bettingpros_scrape"), envir = .GlobalEnv)
  assign("load_prop_odds_from_bettingpros", function(date = Sys.Date(), ...) {
    out <- tibble::tibble(
      event_id = "bp_evt_1",
      game_id = "bp_evt_1",
      commence_time_utc = "2026-02-19T23:00:00Z",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      player_id = "bp_player_1",
      player_name = "Test Player",
      team = "BOS",
      stat_type = "points",
      line = 21.5,
      odds_over = -110,
      odds_under = -110,
      bookmaker = "DraftKings",
      last_update_utc = "2026-02-19T12:00:00Z",
      source = "bettingpros_scrape"
    )
    attr(out, "event_ids_aligned") <- FALSE
    out
  }, envir = .GlobalEnv)

  out <- scrape_prop_lines(
    book = "DraftKings",
    date = as.Date("2026-02-19"),
    event_ids = c("schedule_evt_123"),
    allow_empty = FALSE,
    force_refresh = TRUE
  )

  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$event_id[[1]]), "bp_evt_1")
  expect_equal(as.character(attr(out, "active_prop_source")), "bettingpros_scrape")
})

test_that("scrape_prop_lines drops rows when IDs are declared aligned but mismatched", {
  skip_if_not(exists("scrape_prop_lines", mode = "function"))
  skip_if_not(exists("load_prop_odds_from_bettingpros", mode = "function"))

  old_sources <- if (exists("PROP_LINE_SOURCES", inherits = TRUE)) {
    get("PROP_LINE_SOURCES", envir = .GlobalEnv)
  } else {
    NULL
  }
  old_loader <- get("load_prop_odds_from_bettingpros", mode = "function")
  on.exit({
    if (is.null(old_sources)) {
      rm("PROP_LINE_SOURCES", envir = .GlobalEnv)
    } else {
      assign("PROP_LINE_SOURCES", old_sources, envir = .GlobalEnv)
    }
    assign("load_prop_odds_from_bettingpros", old_loader, envir = .GlobalEnv)
  }, add = TRUE)

  assign("PROP_LINE_SOURCES", c("bettingpros_scrape"), envir = .GlobalEnv)
  assign("load_prop_odds_from_bettingpros", function(date = Sys.Date(), ...) {
    out <- tibble::tibble(
      event_id = "aligned_evt_1",
      game_id = "aligned_evt_1",
      commence_time_utc = "2026-02-19T23:00:00Z",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      player_id = "bp_player_1",
      player_name = "Test Player",
      team = "BOS",
      stat_type = "points",
      line = 21.5,
      odds_over = -110,
      odds_under = -110,
      bookmaker = "DraftKings",
      last_update_utc = "2026-02-19T12:00:00Z",
      source = "bettingpros_scrape"
    )
    attr(out, "event_ids_aligned") <- TRUE
    out
  }, envir = .GlobalEnv)

  out <- scrape_prop_lines(
    book = "DraftKings",
    date = as.Date("2026-02-19"),
    event_ids = c("different_schedule_event"),
    allow_empty = TRUE,
    force_refresh = TRUE
  )

  expect_true(is.null(out) || (is.data.frame(out) && nrow(out) == 0))
})

## =============================================================================
## .nba_market_map tests
## =============================================================================

test_that("NBA market map covers all prop types", {
  expect_true("player_points" %in% names(.nba_market_map))
  expect_true("player_rebounds" %in% names(.nba_market_map))
  expect_true("player_assists" %in% names(.nba_market_map))
  expect_true("player_points_rebounds_assists" %in% names(.nba_market_map))
  expect_equal(.nba_market_map[["player_points"]], "points")
  expect_equal(.nba_market_map[["player_rebounds"]], "rebounds")
  expect_equal(.nba_market_map[["player_assists"]], "assists")
  expect_equal(.nba_market_map[["player_points_rebounds_assists"]], "pra")
})

## =============================================================================
## .select_best_book tests
## =============================================================================

test_that(".select_best_book selects preferred book", {
  props <- tibble::tibble(
    player_id = c(NA, NA),
    player_name = c("Alpha Star", "Alpha Star"),
    team = c(NA, NA),
    stat = c("points", "points"),
    line = c(22.5, 22.5),
    over_odds = c(-110, -115),
    under_odds = c(-110, -105),
    sportsbook = c("DraftKings", "FanDuel"),
    source = c("odds_api", "odds_api")
  )

  result <- .select_best_book(props)
  expect_equal(nrow(result), 1)
  ## DraftKings is the preferred book when valid prices are available.
  expect_equal(result$sportsbook, "DraftKings")
})

test_that(".select_best_book falls back when preferred book has missing prices", {
  props <- tibble::tibble(
    player_id = c(NA, NA),
    player_name = c("Alpha Star", "Alpha Star"),
    team = c(NA, NA),
    stat = c("points", "points"),
    line = c(22.5, 22.5),
    over_odds = c(-110, -115),
    under_odds = c(NA, -105),
    sportsbook = c("DraftKings", "FanDuel"),
    source = c("odds_api", "odds_api")
  )

  result <- .select_best_book(props)
  expect_equal(nrow(result), 1)
  expect_equal(result$sportsbook, "FanDuel")
})

test_that(".select_best_book keeps all unique player+stat combos", {
  props <- tibble::tibble(
    player_id = rep(NA, 4),
    player_name = c("Alpha", "Alpha", "Beta", "Beta"),
    team = rep(NA, 4),
    stat = c("points", "points", "rebounds", "rebounds"),
    line = c(22.5, 22.5, 8.5, 8.5),
    over_odds = c(-110, -115, -110, -120),
    under_odds = c(-110, -105, -110, -100),
    sportsbook = c("DraftKings", "FanDuel", "DraftKings", "FanDuel"),
    source = rep("odds_api", 4)
  )

  result <- .select_best_book(props)
  expect_equal(nrow(result), 2)
  expect_true(all(c("Alpha", "Beta") %in% result$player_name))
})

test_that(".select_best_book handles empty input", {
  empty <- tibble::tibble(
    player_id = character(),
    player_name = character(),
    team = character(),
    stat = character(),
    line = numeric(),
    over_odds = numeric(),
    under_odds = numeric(),
    sportsbook = character(),
    source = character()
  )
  result <- .select_best_book(empty)
  expect_equal(nrow(result), 0)
})

test_that("theodds_load_all_props keeps all books when configured", {
  skip_if_not(exists("theodds_load_all_props", mode = "function"))
  skip_if_not(exists("theodds_list_events", mode = "function"))
  skip_if_not(exists("theodds_event_props", mode = "function"))

  old_events <- get("theodds_list_events", mode = "function")
  old_props <- get("theodds_event_props", mode = "function")
  old_keep <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES", inherits = TRUE)) get("INCLUDE_ALL_BOOKMAKER_LINES", envir = .GlobalEnv) else TRUE

  on.exit({
    assign("theodds_list_events", old_events, envir = .GlobalEnv)
    assign("theodds_event_props", old_props, envir = .GlobalEnv)
    assign("INCLUDE_ALL_BOOKMAKER_LINES", old_keep, envir = .GlobalEnv)
  }, add = TRUE)

  assign("theodds_list_events", function(date = Sys.Date(), api_key = "", sport = "basketball_nba") {
    tibble::tibble(
      event_id = "evt1",
      game_id = "evt1",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      commence_time_utc = "2099-12-25T00:00:00Z"
    )
  }, envir = .GlobalEnv)

  assign("theodds_event_props", function(event_id, api_key, ...) {
    tibble::tibble(
      event_id = c("evt1", "evt1"),
      game_id = c("evt1", "evt1"),
      commence_time_utc = c("2099-12-25T00:00:00Z", "2099-12-25T00:00:00Z"),
      home_team = c("Boston Celtics", "Boston Celtics"),
      away_team = c("Miami Heat", "Miami Heat"),
      player_id = c(NA_character_, NA_character_),
      player_name = c("Jayson Tatum", "Jayson Tatum"),
      team = c("BOS", "BOS"),
      stat_type = c("points", "points"),
      line = c(27.5, 27.5),
      odds_over = c(-110, -112),
      odds_under = c(-110, -108),
      bookmaker = c("draftkings", "fanduel"),
      last_update_utc = c("2099-12-25T00:00:00Z", "2099-12-25T00:00:00Z"),
      source = c("odds_api", "odds_api")
    )
  }, envir = .GlobalEnv)

  assign("INCLUDE_ALL_BOOKMAKER_LINES", TRUE, envir = .GlobalEnv)
  out_all <- theodds_load_all_props(date = as.Date("2099-12-25"), api_key = "test", allow_empty = TRUE, force_refresh = TRUE)
  expect_true(nrow(out_all$props) == 2)

  assign("INCLUDE_ALL_BOOKMAKER_LINES", FALSE, envir = .GlobalEnv)
  out_best <- theodds_load_all_props(date = as.Date("2099-12-25"), api_key = "test", allow_empty = TRUE, force_refresh = TRUE)
  expect_true(nrow(out_best$props) == 1)
})

test_that("theodds_load_all_props does not hard-stop stale lines for future slates", {
  skip_if_not(exists("theodds_load_all_props", mode = "function"))
  skip_if_not(exists("theodds_list_events", mode = "function"))
  skip_if_not(exists("theodds_event_props", mode = "function"))

  old_events <- get("theodds_list_events", mode = "function")
  old_props <- get("theodds_event_props", mode = "function")
  old_ttl <- if (exists("ODDS_STALENESS_TTL_MINUTES", inherits = TRUE)) get("ODDS_STALENESS_TTL_MINUTES", envir = .GlobalEnv) else 120
  old_keep <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES", inherits = TRUE)) get("INCLUDE_ALL_BOOKMAKER_LINES", envir = .GlobalEnv) else TRUE

  on.exit({
    assign("theodds_list_events", old_events, envir = .GlobalEnv)
    assign("theodds_event_props", old_props, envir = .GlobalEnv)
    assign("ODDS_STALENESS_TTL_MINUTES", old_ttl, envir = .GlobalEnv)
    assign("INCLUDE_ALL_BOOKMAKER_LINES", old_keep, envir = .GlobalEnv)
  }, add = TRUE)

  assign("theodds_list_events", function(date = Sys.Date(), api_key = "", sport = "basketball_nba") {
    tibble::tibble(
      event_id = "evt_future_1",
      game_id = "evt_future_1",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      commence_time_utc = paste0(as.character(as.Date(date)), "T00:00:00Z")
    )
  }, envir = .GlobalEnv)

  assign("theodds_event_props", function(event_id, api_key, ...) {
    tibble::tibble(
      event_id = "evt_future_1",
      game_id = "evt_future_1",
      commence_time_utc = "2099-12-25T00:00:00Z",
      home_team = "Boston Celtics",
      away_team = "Miami Heat",
      player_id = NA_character_,
      player_name = "Jayson Tatum",
      team = "BOS",
      stat_type = "points",
      line = 27.5,
      odds_over = -110,
      odds_under = -110,
      bookmaker = "draftkings",
      last_update_utc = "2000-01-01T00:00:00Z",
      source = "odds_api"
    )
  }, envir = .GlobalEnv)

  assign("ODDS_STALENESS_TTL_MINUTES", 1, envir = .GlobalEnv)
  assign("INCLUDE_ALL_BOOKMAKER_LINES", TRUE, envir = .GlobalEnv)

  future_date <- as.Date(Sys.Date()) + 2
  out <- theodds_load_all_props(
    date = future_date,
    api_key = "test_key",
    allow_empty = TRUE,
    force_refresh = TRUE,
    live_mode = FALSE
  )

  expect_false(isTRUE(out$hard_stop))
  expect_true(nrow(out$props) == 1)
})

test_that("theodds_load_all_props soft-fails on Odds API rate limit", {
  skip_if_not(exists("theodds_load_all_props", mode = "function"))
  skip_if_not(exists("theodds_list_events", mode = "function"))

  old_events <- get("theodds_list_events", mode = "function")

  on.exit({
    assign("theodds_list_events", old_events, envir = .GlobalEnv)
  }, add = TRUE)

  assign("theodds_list_events", function(...) {
    if (exists(".odds_api_events_store")) {
      .odds_api_events_store$last_events_status <- 429L
    }
    NULL
  }, envir = .GlobalEnv)

  out <- theodds_load_all_props(
    date = as.Date("2099-12-25"),
    api_key = "test_key",
    allow_empty = FALSE,
    force_refresh = TRUE,
    live_mode = FALSE
  )

  expect_false(isTRUE(out$hard_stop))
  expect_equal(nrow(out$props), 0)
})

test_that("load_team_markets_multi_source combines and honors include_all toggle", {
  skip_if_not(exists("load_team_markets_multi_source", mode = "function"))
  skip_if_not(exists("theodds_load_team_markets", mode = "function"))
  skip_if_not(exists("espn_load_team_markets", mode = "function"))

  old_odds <- get("theodds_load_team_markets", mode = "function")
  old_espn <- get("espn_load_team_markets", mode = "function")
  old_keep <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES", inherits = TRUE)) get("INCLUDE_ALL_BOOKMAKER_LINES", envir = .GlobalEnv) else TRUE
  old_sources <- if (exists("GAME_LINE_SOURCES", inherits = TRUE)) get("GAME_LINE_SOURCES", envir = .GlobalEnv) else c("odds_api", "espn")
  old_books <- if (exists("ODDS_API_BOOKMAKERS", inherits = TRUE)) get("ODDS_API_BOOKMAKERS", envir = .GlobalEnv) else c("draftkings", "fanduel")
  old_stop_first <- if (exists("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", inherits = TRUE)) get("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", envir = .GlobalEnv) else FALSE

  on.exit({
    assign("theodds_load_team_markets", old_odds, envir = .GlobalEnv)
    assign("espn_load_team_markets", old_espn, envir = .GlobalEnv)
    assign("INCLUDE_ALL_BOOKMAKER_LINES", old_keep, envir = .GlobalEnv)
    assign("GAME_LINE_SOURCES", old_sources, envir = .GlobalEnv)
    assign("ODDS_API_BOOKMAKERS", old_books, envir = .GlobalEnv)
    assign("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", old_stop_first, envir = .GlobalEnv)
  }, add = TRUE)

  assign("GAME_LINE_SOURCES", c("odds_api", "espn"), envir = .GlobalEnv)
  assign("ODDS_API_BOOKMAKERS", c("draftkings", "fanduel"), envir = .GlobalEnv)
  assign("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", FALSE, envir = .GlobalEnv)

  assign("theodds_load_team_markets", function(...) {
    tibble::tibble(
      event_id = "evt1", game_id = "evt1",
      commence_time_utc = "2099-12-25T00:00:00Z",
      home_team = "BOS", away_team = "MIA",
      market_type = "spreads", side = "home", line = -2.5, odds = -110,
      bookmaker = "draftkings", last_update_utc = "2099-12-25T00:00:00Z", source = "odds_api"
    )
  }, envir = .GlobalEnv)

  assign("espn_load_team_markets", function(...) {
    tibble::tibble(
      event_id = "evt1", game_id = "evt1",
      commence_time_utc = "2099-12-25T00:00:00Z",
      home_team = "BOS", away_team = "MIA",
      market_type = "spreads", side = "home", line = -2.5, odds = -110,
      bookmaker = "Draft Kings", last_update_utc = "2099-12-25T00:00:00Z", source = "espn_scoreboard_odds"
    )
  }, envir = .GlobalEnv)

  assign("INCLUDE_ALL_BOOKMAKER_LINES", TRUE, envir = .GlobalEnv)
  out_all <- load_team_markets_multi_source(date = as.Date("2099-12-25"))
  expect_true(nrow(out_all) == 2)
  expect_true(all(c("odds_api", "espn_scoreboard_odds") %in% tolower(out_all$source)))

  assign("INCLUDE_ALL_BOOKMAKER_LINES", FALSE, envir = .GlobalEnv)
  out_best <- load_team_markets_multi_source(date = as.Date("2099-12-25"))
  expect_true(nrow(out_best) == 1)
  expect_equal(tolower(out_best$source[[1]]), "odds_api")
})

test_that("load_team_markets_multi_source can stop after first successful source to avoid paid API fallback call", {
  skip_if_not(exists("load_team_markets_multi_source", mode = "function"))
  skip_if_not(exists("theodds_load_team_markets", mode = "function"))
  skip_if_not(exists("espn_load_team_markets", mode = "function"))

  old_odds <- get("theodds_load_team_markets", mode = "function")
  old_espn <- get("espn_load_team_markets", mode = "function")
  old_sources <- if (exists("GAME_LINE_SOURCES", inherits = TRUE)) get("GAME_LINE_SOURCES", envir = .GlobalEnv) else c("espn", "odds_api")
  old_keep <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES", inherits = TRUE)) get("INCLUDE_ALL_BOOKMAKER_LINES", envir = .GlobalEnv) else TRUE
  old_stop_first <- if (exists("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", inherits = TRUE)) get("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", envir = .GlobalEnv) else FALSE

  on.exit({
    assign("theodds_load_team_markets", old_odds, envir = .GlobalEnv)
    assign("espn_load_team_markets", old_espn, envir = .GlobalEnv)
    assign("GAME_LINE_SOURCES", old_sources, envir = .GlobalEnv)
    assign("INCLUDE_ALL_BOOKMAKER_LINES", old_keep, envir = .GlobalEnv)
    assign("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", old_stop_first, envir = .GlobalEnv)
  }, add = TRUE)

  calls <- new.env(parent = emptyenv())
  calls$espn <- 0L
  calls$odds <- 0L

  assign("GAME_LINE_SOURCES", c("espn", "odds_api"), envir = .GlobalEnv)
  assign("INCLUDE_ALL_BOOKMAKER_LINES", TRUE, envir = .GlobalEnv)
  assign("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS", TRUE, envir = .GlobalEnv)

  assign("espn_load_team_markets", function(...) {
    calls$espn <- calls$espn + 1L
    tibble::tibble(
      event_id = "evt1", game_id = "evt1",
      commence_time_utc = "2099-12-25T00:00:00Z",
      home_team = "BOS", away_team = "MIA",
      market_type = "h2h", side = "home", line = NA_real_, odds = -120,
      bookmaker = "Draft Kings", last_update_utc = "2099-12-25T00:00:00Z", source = "espn_scoreboard_odds"
    )
  }, envir = .GlobalEnv)
  assign("theodds_load_team_markets", function(...) {
    calls$odds <- calls$odds + 1L
    tibble::tibble(
      event_id = "evt1", game_id = "evt1",
      commence_time_utc = "2099-12-25T00:00:00Z",
      home_team = "BOS", away_team = "MIA",
      market_type = "h2h", side = "home", line = NA_real_, odds = -118,
      bookmaker = "draftkings", last_update_utc = "2099-12-25T00:00:00Z", source = "odds_api"
    )
  }, envir = .GlobalEnv)

  out <- load_team_markets_multi_source(date = as.Date("2099-12-25"))
  expect_equal(calls$espn, 1L)
  expect_equal(calls$odds, 0L)
  expect_equal(nrow(out), 1L)
  expect_equal(tolower(as.character(out$source[[1]])), "espn_scoreboard_odds")

  health <- attr(out, "team_market_health")
  expect_true(is.list(health))
  expect_equal(as.character(health$primary_source), "espn")
  expect_equal(as.character(health$selected_source), "espn")
  expect_true(grepl("skipped_after_success=odds_api", as.character(health$detail), fixed = TRUE))
})

test_that("load_team_markets_multi_source aligns ESPN IDs to active schedule IDs", {
  skip_if_not(exists("load_team_markets_multi_source", mode = "function"))
  skip_if_not(exists("theodds_load_team_markets", mode = "function"))
  skip_if_not(exists("espn_load_team_markets", mode = "function"))

  old_odds <- get("theodds_load_team_markets", mode = "function")
  old_espn <- get("espn_load_team_markets", mode = "function")
  old_keep <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES", inherits = TRUE)) get("INCLUDE_ALL_BOOKMAKER_LINES", envir = .GlobalEnv) else TRUE
  old_sources <- if (exists("GAME_LINE_SOURCES", inherits = TRUE)) get("GAME_LINE_SOURCES", envir = .GlobalEnv) else c("odds_api", "espn")

  on.exit({
    assign("theodds_load_team_markets", old_odds, envir = .GlobalEnv)
    assign("espn_load_team_markets", old_espn, envir = .GlobalEnv)
    assign("INCLUDE_ALL_BOOKMAKER_LINES", old_keep, envir = .GlobalEnv)
    assign("GAME_LINE_SOURCES", old_sources, envir = .GlobalEnv)
  }, add = TRUE)

  assign("GAME_LINE_SOURCES", c("odds_api", "espn"), envir = .GlobalEnv)
  assign("INCLUDE_ALL_BOOKMAKER_LINES", TRUE, envir = .GlobalEnv)

  assign("theodds_load_team_markets", function(...) tibble::tibble(), envir = .GlobalEnv)
  assign("espn_load_team_markets", function(...) {
    tibble::tibble(
      event_id = "401999001", game_id = "401999001",
      commence_time_utc = "2099-12-25T00:00:00Z",
      home_team = "BOS", away_team = "MIA",
      market_type = "h2h", side = "home", line = NA_real_, odds = -115,
      bookmaker = "ESPN BET", last_update_utc = "2099-12-25T00:00:00Z", source = "espn_scoreboard_odds"
    )
  }, envir = .GlobalEnv)

  schedule <- tibble::tibble(
    game_id = "evt_odds_001",
    game_date = as.Date("2099-12-25"),
    home_team = "BOS",
    away_team = "MIA",
    commence_time_utc = "2099-12-25T00:00:00Z"
  )

  out <- load_team_markets_multi_source(
    date = as.Date("2099-12-25"),
    event_ids = "evt_odds_001",
    schedule = schedule
  )

  expect_equal(nrow(out), 1)
  expect_equal(as.character(out$event_id[[1]]), "evt_odds_001")
  expect_equal(as.character(out$game_id[[1]]), "evt_odds_001")
  expect_equal(as.character(out$source_event_id[[1]]), "401999001")
})

test_that("team market 401 is classified as domain degradation without critical hard-stop", {
  skip_if_not(exists("load_team_markets_multi_source", mode = "function"))
  skip_if_not(exists("theodds_load_team_markets", mode = "function"))
  skip_if_not(exists("espn_load_team_markets", mode = "function"))

  old_odds <- get("theodds_load_team_markets", mode = "function")
  old_espn <- get("espn_load_team_markets", mode = "function")
  old_sources <- if (exists("GAME_LINE_SOURCES", inherits = TRUE)) get("GAME_LINE_SOURCES", envir = .GlobalEnv) else c("odds_api", "espn")
  old_keep <- if (exists("INCLUDE_ALL_BOOKMAKER_LINES", inherits = TRUE)) get("INCLUDE_ALL_BOOKMAKER_LINES", envir = .GlobalEnv) else TRUE
  old_last_status <- if (exists(".odds_api_events_store", inherits = TRUE)) .odds_api_events_store$last_team_status else NA_integer_

  on.exit({
    assign("theodds_load_team_markets", old_odds, envir = .GlobalEnv)
    assign("espn_load_team_markets", old_espn, envir = .GlobalEnv)
    assign("GAME_LINE_SOURCES", old_sources, envir = .GlobalEnv)
    assign("INCLUDE_ALL_BOOKMAKER_LINES", old_keep, envir = .GlobalEnv)
    if (exists(".odds_api_events_store", inherits = TRUE)) .odds_api_events_store$last_team_status <- old_last_status
  }, add = TRUE)

  assign("GAME_LINE_SOURCES", c("odds_api", "espn"), envir = .GlobalEnv)
  assign("INCLUDE_ALL_BOOKMAKER_LINES", TRUE, envir = .GlobalEnv)
  assign("theodds_load_team_markets", function(...) tibble::tibble(), envir = .GlobalEnv)
  assign("espn_load_team_markets", function(...) tibble::tibble(), envir = .GlobalEnv)
  if (exists(".odds_api_events_store", inherits = TRUE)) .odds_api_events_store$last_team_status <- 401L

  out <- load_team_markets_multi_source(date = as.Date("2099-12-25"))
  expect_true(is.data.frame(out))
  expect_equal(nrow(out), 0)

  health <- attr(out, "team_market_health")
  expect_true(is.list(health))
  status_val <- if (is.null(health$status)) NA_character_ else as.character(health$status)
  severity_val <- if (is.null(health$severity)) NA_character_ else as.character(health$severity)
  primary_status <- if (is.null(health$primary_status)) NA_integer_ else as.integer(health$primary_status)
  expect_equal(status_val, "auth_401_degraded")
  expect_equal(severity_val, "warning")
  expect_true(isTRUE(health$domain_disabled))
  expect_true(isTRUE(primary_status == 401L))
})

## =============================================================================
## theodds_list_events parsing tests (mock fixtures)
## =============================================================================

test_that("theodds_list_events returns NULL when API key is empty", {
  result <- theodds_list_events(date = Sys.Date(), api_key = "")
  expect_null(result)
})

test_that("theodds_list_events returns NULL when API key is NULL", {
  result <- theodds_list_events(date = Sys.Date(), api_key = NULL)
  expect_null(result)
})

test_that("mock events JSON parses correctly", {
  fixture_path <- file.path(
    normalizePath(file.path(dirname(getwd()), ".."), winslash = "/"),
    "tests", "fixtures", "odds_api_events.json"
  )
  if (!file.exists(fixture_path)) skip("Events fixture not found")

  content <- jsonlite::fromJSON(fixture_path, simplifyVector = FALSE)
  events <- dplyr::bind_rows(lapply(content, function(ev) {
    tibble::tibble(
      event_id      = ev$id,
      home_team     = ev$home_team,
      away_team     = ev$away_team,
      commence_time = ev$commence_time
    )
  }))

  expect_equal(nrow(events), 2)
  expect_true("evt_001abc" %in% events$event_id)
  expect_true("evt_002def" %in% events$event_id)
  expect_equal(events$home_team[1], "Boston Celtics")
  expect_equal(events$away_team[2], "Miami Heat")
})

## =============================================================================
## theodds_event_props parsing tests (mock fixtures)
## =============================================================================

test_that("theodds_event_props returns NULL when API key is empty", {
  result <- theodds_event_props(event_id = "test_123", api_key = "")
  expect_null(result)
})

test_that("mock event props JSON parses correctly", {
  fixture_path <- file.path(
    normalizePath(file.path(dirname(getwd()), ".."), winslash = "/"),
    "tests", "fixtures", "odds_api_event_props.json"
  )
  if (!file.exists(fixture_path)) skip("Event props fixture not found")

  event_data <- jsonlite::fromJSON(fixture_path, simplifyVector = FALSE)

  ## Parse just like theodds_event_props does
  all_props <- list()
  for (book in event_data$bookmakers) {
    book_name   <- book$key
    last_update <- book$last_update
    for (mkt in book$markets) {
      market_key    <- mkt$key
      internal_stat <- .nba_market_map[[market_key]]
      player_outcomes <- list()
      for (outcome in mkt$outcomes) {
        pname <- outcome$description
        if (is.null(player_outcomes[[pname]])) {
          player_outcomes[[pname]] <- list(
            line = NA_real_, over_odds = NA_real_, under_odds = NA_real_
          )
        }
        if (outcome$name == "Over") {
          player_outcomes[[pname]]$over_odds <- outcome$price
          player_outcomes[[pname]]$line <- outcome$point
        } else if (outcome$name == "Under") {
          player_outcomes[[pname]]$under_odds <- outcome$price
        }
      }
      for (pname in names(player_outcomes)) {
        po <- player_outcomes[[pname]]
        all_props[[length(all_props) + 1]] <- tibble::tibble(
          player_name = pname, stat = internal_stat,
          line = po$line, over_odds = po$over_odds, under_odds = po$under_odds,
          sportsbook = book_name, event_id = event_data$id,
          last_update = last_update
        )
      }
    }
  }

  props <- dplyr::bind_rows(all_props)

  ## Check structure
  expect_true(nrow(props) >= 4)
  expect_true("Jayson Tatum" %in% props$player_name)
  expect_true("LeBron James" %in% props$player_name)
  expect_true("points" %in% props$stat)
  expect_true("rebounds" %in% props$stat)
  expect_true("assists" %in% props$stat)

  ## Check DraftKings Tatum points line
  tatum_pts <- props %>%
    dplyr::filter(player_name == "Jayson Tatum", stat == "points",
                  sportsbook == "draftkings")
  expect_equal(nrow(tatum_pts), 1)
  expect_equal(tatum_pts$line, 27.5)
  expect_equal(tatum_pts$over_odds, -115)
  expect_equal(tatum_pts$under_odds, -105)

  ## Check LeBron assists
  lbj_ast <- props %>%
    dplyr::filter(player_name == "LeBron James", stat == "assists")
  expect_equal(nrow(lbj_ast), 1)
  expect_equal(lbj_ast$line, 7.5)
})

test_that("mock team markets JSON fixture parses correctly", {
  fixture_path <- file.path(
    normalizePath(file.path(dirname(getwd()), ".."), winslash = "/"),
    "tests", "fixtures", "odds_api_team_markets.json"
  )
  if (!file.exists(fixture_path)) skip("Team markets fixture not found")

  payload <- jsonlite::fromJSON(fixture_path, simplifyVector = FALSE)
  expect_true(length(payload) >= 1)

  event <- payload[[1]]
  expect_equal(event$id, "evt_team_001")
  expect_equal(event$home_team, "Boston Celtics")
  expect_equal(event$away_team, "Los Angeles Lakers")
  expect_true(length(event$bookmakers) >= 1)
})

## =============================================================================
## .normalize_player_name tests
## =============================================================================

test_that(".normalize_player_name handles standard names", {
  expect_equal(.normalize_player_name("LeBron James"), "lebron james")
  expect_equal(.normalize_player_name("  Jayson  Tatum  "), "jayson tatum")
})

test_that(".normalize_player_name strips suffixes and punctuation", {
  expect_equal(.normalize_player_name("Robert Williams III"), "robert williams iii")
  expect_equal(.normalize_player_name("Jaren Jackson Jr."), "jaren jackson jr")
})

test_that(".normalize_player_name handles accented/non-ASCII via iconv transliteration", {
  expect_equal(.normalize_player_name("Luka Dončić"), "luka doncic")
  expect_equal(.normalize_player_name("Nikola Jokić"), "nikola jokic")
  expect_equal(.normalize_player_name("Bojan Bogdanović"), "bojan bogdanovic")
  expect_equal(.normalize_player_name("Alperen Şengün"), "alperen sengun")
  ## Standard ASCII names remain unchanged
  expect_equal(.normalize_player_name("LeBron James"), "lebron james")
})

## =============================================================================
## .normalize_name (NBAsimulation.R) tests
## =============================================================================

test_that(".normalize_name handles standard cases", {
  skip_if_not(exists(".normalize_name", mode = "function"),
              ".normalize_name not loaded")
  expect_equal(.normalize_name("LeBron James"), "lebron james")
  expect_equal(.normalize_name("  Jayson  Tatum  "), "jayson tatum")
  expect_equal(.normalize_name("Jaren Jackson Jr."), "jaren jackson jr")
})

test_that(".normalize_name handles accented/non-ASCII via iconv transliteration", {
  skip_if_not(exists(".normalize_name", mode = "function"),
              ".normalize_name not loaded")
  expect_equal(.normalize_name("Luka Dončić"), "luka doncic")
  expect_equal(.normalize_name("Nikola Jokić"), "nikola jokic")
  expect_equal(.normalize_name("Bojan Bogdanović"), "bojan bogdanovic")
  expect_equal(.normalize_name("Goran Dragić"), "goran dragic")
  ## Ensure standard ASCII still works post-iconv
  expect_equal(.normalize_name("LeBron James"), "lebron james")
  ## NA/empty guard
  expect_equal(.normalize_name(""), "")
})

## =============================================================================
## build_market_anchored_rates tests
## =============================================================================

test_that("build_market_anchored_rates produces valid rates from prop lines", {
  skip_if_not(exists("build_market_anchored_rates", mode = "function"),
              "build_market_anchored_rates not loaded")

  props <- tibble::tibble(
    player_id = rep(NA_character_, 6),
    player_name = rep(c("Alpha Star", "Beta Guard"), each = 3),
    team = rep(c("BOS", "LAL"), each = 3),
    stat = rep(c("points", "rebounds", "assists"), 2),
    line = c(25.5, 8.5, 5.5, 18.5, 4.5, 6.5),
    over_odds = rep(-110, 6),
    under_odds = rep(-110, 6),
    sportsbook = rep("DraftKings", 6)
  )

  rates <- build_market_anchored_rates(props)

  ## Check output schema matches calc_player_rates
  expect_true(is.data.frame(rates))
  expect_equal(nrow(rates), 2)
  expected_cols <- c("player_id", "player_name", "team", "n_games",
                     "projected_minutes", "mu_pts", "mu_reb", "mu_ast",
                     "theta_pts", "theta_reb", "theta_ast",
                     "is_starter", "injury_status", "availability")
  expect_true(all(expected_cols %in% names(rates)))

  ## Check values derived from lines
  alpha <- rates %>% dplyr::filter(player_name == "Alpha Star")
  expect_equal(alpha$mu_pts, 25.5)
  expect_equal(alpha$mu_reb, 8.5)
  expect_equal(alpha$mu_ast, 5.5)
  expect_equal(alpha$n_games, 0L)
  expect_equal(alpha$availability, 1.0)

  ## Theta should use config multipliers
  expect_equal(alpha$theta_pts, 25.5 * MARKET_ANCHOR_THETA_MULT_PTS)
  expect_equal(alpha$theta_reb, 8.5 * MARKET_ANCHOR_THETA_MULT_REB)
})

test_that("build_market_anchored_rates handles partial stat coverage", {
  skip_if_not(exists("build_market_anchored_rates", mode = "function"),
              "build_market_anchored_rates not loaded")

  ## Player with only points line
  props <- tibble::tibble(
    player_id = NA_character_,
    player_name = "Points Only",
    team = "BOS",
    stat = "points",
    line = 20.5,
    over_odds = -110,
    under_odds = -110,
    sportsbook = "DraftKings"
  )

  rates <- build_market_anchored_rates(props)
  expect_equal(nrow(rates), 1)
  expect_equal(rates$mu_pts, 20.5)
  ## Missing stats should use defaults
  expect_equal(rates$mu_reb, 5)
  expect_equal(rates$mu_ast, 4)
})

## =============================================================================
## safe_load_schedule Odds API fallback tests
## =============================================================================

test_that("safe_load_schedule uses Odds API events when available", {
  skip_if_not(exists("get_odds_api_events", mode = "function"),
              "get_odds_api_events not loaded")
  skip_if_not(exists(".store_odds_api_events", mode = "function"),
              ".store_odds_api_events not loaded")

  ## Store mock events
  mock_events <- tibble::tibble(
    event_id = c("mock_ev1", "mock_ev2"),
    home_team = c("BOS", "GSW"),
    away_team = c("LAL", "MIA"),
    commence_time = c("2099-12-25T00:10:00Z", "2099-12-25T02:00:00Z")
  )
  .store_odds_api_events(mock_events)

  sched <- safe_load_schedule(as.Date("2099-12-25"))
  expect_true(nrow(sched) == 2)
  expect_true("mock_ev1" %in% sched$game_id)
  expect_true(all(c("home_team", "away_team") %in% names(sched)))

  ## Cleanup
  .store_odds_api_events(NULL)
})

test_that("safe_load_schedule returns empty for no-game date", {
  ## Clear stored events
  if (exists(".store_odds_api_events", mode = "function")) {
    .store_odds_api_events(NULL)
  }
  ## Isolate from provider-interface tests that register mock providers globally.
  old_provider_fetch_schedule <- if (exists("provider_fetch_schedule", mode = "function", inherits = TRUE)) {
    get("provider_fetch_schedule", envir = .GlobalEnv)
  } else {
    NULL
  }
  on.exit({
    if (is.null(old_provider_fetch_schedule)) {
      if (exists("provider_fetch_schedule", envir = .GlobalEnv, inherits = FALSE)) {
        rm("provider_fetch_schedule", envir = .GlobalEnv)
      }
    } else {
      assign("provider_fetch_schedule", old_provider_fetch_schedule, envir = .GlobalEnv)
    }
  }, add = TRUE)
  assign(
    "provider_fetch_schedule",
    function(date, preferred = NULL, ...) {
      list(provider = NA_character_, data = tibble::tibble(), attempts = tibble::tibble())
    },
    envir = .GlobalEnv
  )

  sched <- safe_load_schedule(as.Date("2099-06-15"))
  expect_true(is.data.frame(sched))
  expect_true(nrow(sched) == 0)
  expect_true(all(c("game_id", "home_team", "away_team") %in% names(sched)))
})

## =============================================================================
## Name-based prop→player matching tests
## =============================================================================

test_that("prop→player join matches by name, not player_id", {
  skip_if_not(exists(".normalize_name", mode = "function"),
              ".normalize_name not loaded")

  ## Simulate what score_games_today does
  player_rates <- tibble::tibble(
    player_id = c("101", "102"),
    player_name = c("Jayson Tatum", "LeBron James"),
    team = c("BOS", "LAL")
  )

  prop_lines <- tibble::tibble(
    player_id = c(NA_character_, NA_character_),
    player_name = c("Jayson Tatum", "LeBron James"),
    team = c(NA_character_, NA_character_),
    stat = c("points", "points"),
    line = c(27.5, 25.5),
    over_odds = c(-110, -110),
    under_odds = c(-110, -110),
    sportsbook = c("DraftKings", "DraftKings")
  )

  ## Name-based matching (mimics score_games_today logic)
  game_players_norm <- player_rates %>%
    dplyr::mutate(.norm_name = .normalize_name(player_name))

  game_props <- prop_lines %>%
    dplyr::mutate(.norm_name = .normalize_name(player_name)) %>%
    dplyr::filter(.norm_name %in% game_players_norm$.norm_name)

  name_map <- game_players_norm %>%
    dplyr::select(player_id, .norm_name) %>%
    dplyr::distinct(.norm_name, .keep_all = TRUE)

  game_props <- game_props %>%
    dplyr::select(-player_id) %>%
    dplyr::left_join(name_map, by = ".norm_name") %>%
    dplyr::select(-.norm_name) %>%
    dplyr::filter(!is.na(player_id))

  expect_equal(nrow(game_props), 2)
  expect_true(all(c("101", "102") %in% game_props$player_id))
  expect_equal(game_props$line, c(27.5, 25.5))
})

## =============================================================================
## calc_player_rates empty logs test
## =============================================================================

test_that("calc_player_rates returns empty frame for empty logs", {
  skip_if_not(exists("calc_player_rates", mode = "function"),
              "calc_player_rates not loaded")

  empty_logs <- tibble::tibble(
    game_id = character(), game_date = as.Date(character()),
    season = integer(), player_id = character(),
    player_name = character(), team = character(),
    opponent = character(), is_home = logical(),
    starter = logical(), minutes = numeric(),
    points = numeric(), rebounds = numeric(),
    assists = numeric(), steals = numeric(),
    blocks = numeric(), turnovers = numeric(),
    fg_made = numeric(), fg_attempted = numeric(),
    ft_made = numeric(), fg3_made = numeric()
  )

  result <- calc_player_rates(empty_logs)
  expect_true(is.data.frame(result))
  expect_equal(nrow(result), 0)
  expect_true(all(c("player_id", "mu_pts", "mu_reb", "mu_ast") %in% names(result)))
})

## =============================================================================
## get_odds_api_events / .store_odds_api_events tests
## =============================================================================

test_that("events store/retrieve round-trips", {
  skip_if_not(exists("get_odds_api_events", mode = "function"),
              "get_odds_api_events not loaded")

  ## Initially may be NULL
  .store_odds_api_events(NULL)
  expect_null(get_odds_api_events())

  ## Store and retrieve
  mock <- tibble::tibble(event_id = "test_1", home_team = "BOS",
                         away_team = "LAL", commence_time = "2026-01-01T00:00:00Z")
  .store_odds_api_events(mock)
  retrieved <- get_odds_api_events()
  expect_equal(nrow(retrieved), 1)
  expect_equal(retrieved$event_id, "test_1")

  ## Cleanup
  .store_odds_api_events(NULL)
})
