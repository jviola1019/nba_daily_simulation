# Audit: Team Markets Reliability

Date: 2026-03-04  
Repo: `C:\Users\jviol\Downloads\nba`

## Scope

This audit covers team-market ingestion reliability under primary-feed failures and governance-safe fallback behavior.

## Observed failure mode

During current pregame run:

- Primary team-market API returned `401` (logged warning).
- Fallback sources were used.

Run evidence (`Rscript run_day.R 2026-03-04`):

- Warning: `Team markets API returned status 401`
- Feed health promoted fallback (`espn`/`espn_summary` path)
- Team market rows still present (`35` rows in latest HTML KPI)

## Implemented reliability architecture

In `R/prop_odds_api.R`:

- `load_team_markets_multi_source(...)` defines deterministic source order.
- ESPN scoreboard and ESPN summary parsers produce real h2h/spread/total lines:
  - `espn_load_team_markets(...)`
  - `espn_load_team_markets_summary(...)`
- Book and team normalization are applied before policy checks.

In `R/publish_policy.R`:

- Team-market health is assessed separately.
- `team_market_domain_disabled` supports graceful domain degradation.
- This prevents team-feed outages from blindly hard-failing valid props execution.

## Governance outcome verification

Current realistic pregame run (`2026-03-04`) produced:

- Publish State `A`
- Execution `ENABLED`
- Staking `ENABLED`
- Team-market warning preserved in DQ records (transparent but non-fatal in this run).

This confirms team-market degradation is handled without contaminating props governance when props quality passes.

## Tests

Targeted tests passed in this session, including team-market ingestion paths through:

- `tests/testthat/test-prop-odds.R`
- `tests/testthat/test-publish-policy.R`

## Data-integrity statement

- Fallback uses real sportsbook/ESPN lines only.
- No synthetic team-market prices were introduced.

