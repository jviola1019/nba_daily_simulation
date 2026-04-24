## =============================================================================
## Sprint 15 — canonical schema contract tests
## =============================================================================

context("schema-contracts")

## Guard: setup.R sources R/schema_validators.R; if it is missing, skip.
skip_if_no_validator <- function() {
  if (!exists("validate_snapshot_schema", mode = "function")) {
    skip("schema_validators.R not loaded")
  }
}

## ---------------------------------------------------------------------------
## Prop-line contract
## ---------------------------------------------------------------------------
test_that("validate_prop_line_rows: accepts canonical rows", {
  skip_if_no_validator()
  df <- tibble::tibble(
    event_id = "401810349",
    player = "Cade Cunningham",
    stat_type = "points",
    side = c("over", "under"),
    line = c(25.5, 25.5),
    odds_american = c(-110, -110),
    bookmaker = "draftkings",
    source = "bettingpros_scrape",
    line_timestamp_utc = "2026-04-22T19:01:09Z",
    fetched_at_utc = "2026-04-22T19:01:09Z"
  )
  res <- validate_prop_line_rows(df)
  expect_true(res$ok)
  expect_equal(length(res$failures), 0L)
})

test_that("validate_prop_line_rows: rejects unknown stat / bad side / bad ts", {
  skip_if_no_validator()
  df <- tibble::tibble(
    event_id = "401810349",
    player = "X",
    stat_type = c("points", "threes", "points"),      # "threes" is not canonical
    side = c("over", "over", "YES"),                  # "YES" is not canonical
    line = c(25.5, 5.5, 3.5),
    odds_american = c(-110, -110, -110),
    bookmaker = "draftkings",
    source = "bettingpros_scrape",
    line_timestamp_utc = c("2026-04-22T19:01:09Z", "not-a-date", "2026-04-22T19:01:09Z"),
    fetched_at_utc = "2026-04-22T19:01:09Z"
  )
  res <- validate_prop_line_rows(df)
  expect_false(res$ok)
  expect_true("row_level_violations" %in% res$failures)
  expect_true(nrow(res$detail$per_row_failures) >= 2L)
})

## ---------------------------------------------------------------------------
## Pricing contract
## ---------------------------------------------------------------------------
test_that("validate_pricing_output_rows: enforces clamp invariant and sign", {
  skip_if_no_validator()
  df <- tibble::tibble(
    model_prob = c(0.56, 0.40),
    market_prob = c(0.48, 0.48),
    raw_edge = c(0.14, -0.12),
    clamped_edge = c(0.08, -0.08)
  )
  res <- validate_pricing_output_rows(df)
  expect_true(res$ok)

  ## Flip sign — raw positive, clamped negative — must fail.
  df_bad <- tibble::tibble(
    model_prob = 0.56,
    market_prob = 0.48,
    raw_edge = 0.14,
    clamped_edge = -0.08
  )
  res_bad <- validate_pricing_output_rows(df_bad)
  expect_false(res_bad$ok)
  expect_true(any(grepl("row_level_violations", res_bad$failures)))

  ## Over-clamped — absolute value > MAX_PROP_EDGE.
  df_over <- tibble::tibble(
    model_prob = 0.70,
    market_prob = 0.48,
    raw_edge = 0.22,
    clamped_edge = 0.20     # exceeds 0.08
  )
  res_over <- validate_pricing_output_rows(df_over)
  expect_false(res_over$ok)
})

## ---------------------------------------------------------------------------
## Recommendation contract
## ---------------------------------------------------------------------------
test_that("validate_recommendation_rows: requires %-suffixed display fields", {
  skip_if_no_validator()
  df_good <- tibble::tibble(
    rank_score = c(12.1, 8.3),
    rank_reason = c("raw_edge=0.14 clamped=0.08 ev=0.21", "raw_edge=0.10 clamped=0.08 ev=0.15"),
    display_edge_pct = c("8.0%", "8.0%"),
    display_ev_pct = c("21.3%", "15.0%")
  )
  res_good <- validate_recommendation_rows(df_good)
  expect_true(res_good$ok)

  df_bad <- df_good
  df_bad$display_edge_pct <- c("0.08", "0.08")       # decimals, no "%"
  res_bad <- validate_recommendation_rows(df_bad)
  expect_false(res_bad$ok)
  expect_true("display_edge_pct_missing_percent" %in% res_bad$failures)
})

test_that("validate_recommendation_rows: curated limit = 12 rows", {
  skip_if_no_validator()
  df <- tibble::tibble(
    rank_score = seq_len(20),
    rank_reason = rep("x", 20),
    display_edge_pct = rep("8.0%", 20),
    display_ev_pct = rep("21.3%", 20)
  )
  res <- validate_recommendation_rows(df, require_curated_limits = TRUE)
  expect_false(res$ok)
  expect_true("curated_exceeds_12_rows" %in% res$failures)
})

## ---------------------------------------------------------------------------
## Snapshot contract
## ---------------------------------------------------------------------------
test_that("validate_snapshot_schema: cycle_id must match audit_cycle_id", {
  skip_if_no_validator()
  snap_ok <- list(
    meta = list(
      generated_utc = "2026-04-22T19:01:09Z",
      run_date = "2026-04-22",
      cycle_id = "abc-1",
      audit_cycle_id = "abc-1",
      source_cycle_utc = "2026-04-22T18:58:00Z",
      snapshot_age_seconds = 189
    ),
    teams = list(rows = data.frame()),
    providers = list(team_markets = list(available = FALSE, selected_source = "")),
    recommendations = list(rows = data.frame(), best_rows = data.frame())
  )
  res_ok <- validate_snapshot_schema(snap_ok)
  expect_true(res_ok$ok)

  snap_bad <- snap_ok
  snap_bad$meta$audit_cycle_id <- "abc-2"
  res_bad <- validate_snapshot_schema(snap_bad)
  expect_false(res_bad$ok)
  expect_true("cycle_id_mismatch_with_audit_cycle_id" %in% res_bad$failures)
})

test_that("validate_snapshot_schema: team-market recovery without rows hard-fails", {
  skip_if_no_validator()
  snap <- list(
    meta = list(
      generated_utc = "2026-04-22T19:01:09Z",
      run_date = "2026-04-22",
      cycle_id = "abc-1",
      audit_cycle_id = "abc-1",
      source_cycle_utc = "2026-04-22T18:58:00Z",
      snapshot_age_seconds = 189
    ),
    teams = list(rows = data.frame()),        # empty despite healthy source
    providers = list(team_markets = list(
      available = TRUE,
      selected_source = "espn_summary",
      attempted_sources = c("espn_summary", "espn", "odds_api")
    )),
    recommendations = list(rows = data.frame(), best_rows = data.frame())
  )
  res <- validate_snapshot_schema(snap)
  expect_false(res$ok)
  expect_true("team_market_recovery_without_rows" %in% res$failures)
})

test_that("validate_snapshot_schema: best_rows cap at 12", {
  skip_if_no_validator()
  snap <- list(
    meta = list(
      generated_utc = "2026-04-22T19:01:09Z",
      run_date = "2026-04-22",
      cycle_id = "abc-1",
      audit_cycle_id = "abc-1",
      source_cycle_utc = "2026-04-22T18:58:00Z",
      snapshot_age_seconds = 189
    ),
    teams = list(rows = data.frame()),
    providers = list(team_markets = list(available = FALSE, selected_source = "")),
    recommendations = list(
      rows = data.frame(x = 1:20),
      best_rows = data.frame(x = 1:20)
    )
  )
  res <- validate_snapshot_schema(snap)
  expect_false(res$ok)
  expect_true("best_rows_exceeds_12" %in% res$failures)
})

## ---------------------------------------------------------------------------
## QA payload contract
## ---------------------------------------------------------------------------
test_that("validate_qa_payload: cycle_id divergence from snapshot is flagged", {
  skip_if_no_validator()
  qa <- list(ok = TRUE, cycle_id = "abc-1", checks = list())
  res_ok <- validate_qa_payload(qa, snapshot_cycle_id = "abc-1")
  expect_true(res_ok$ok)

  res_bad <- validate_qa_payload(qa, snapshot_cycle_id = "abc-999")
  expect_false(res_bad$ok)
  expect_true("cycle_id_divergence_from_snapshot" %in% res_bad$failures)
})
