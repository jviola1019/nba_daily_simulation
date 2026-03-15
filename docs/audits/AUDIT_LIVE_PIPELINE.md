# Audit: Live Pipeline

Date: 2026-03-04  
Repo: `C:\Users\jviol\Downloads\nba`

## Scope

This audit verifies live-loop correctness, governance parity with pregame, and strict live/pregame game-scope separation.

## Separation rules (implemented)

`NBAsimulation.R` enforces:

- Pregame mode excludes started/in-progress games.
- Live-only mode includes started/in-progress non-final games only.

This protects against status-lag and prevents cross-contamination between pregame and live scopes.

## Governance parity (implemented)

`scripts/run_live_loop.R` now applies publish policy each live cycle:

- `publish_state`
- `execution_enabled`
- `staking_enabled`
- `recommendations_enabled`
- `team_market_domain_disabled`

These fields are propagated to:

- live results/meta
- `output/live_latest.html` summary
- `output/live_loop_latest.log`

`NBAmarket.R` live renderer now includes:

- `Live Governance` panel
- policy governance rows
- data quality diagnostics table.

## Verification run

Executed:

- `Rscript scripts/run_live_loop.R --once --date=2026-03-03 --quiet`

Observed:

- No live games path executed cleanly.
- `live_loop_latest.log` includes:
  - `scoring_scope=only_live_games`
  - `publish_state=...`
  - execution/staking/recommendations flags
- `output/live_latest.html` includes:
  - `Live Governance`
  - `Publish state`
  - `Execution enabled`
  - `Staking enabled`
  - DQ diagnostics.

## Regression tests

Passed targeted tests in this session:

- `tests/testthat/test-live-loop.R`
- `tests/testthat/test-live-nonlive-separation.R`
- `tests/testthat/test-live-math-renderer.R` parse and targeted assertions

## Data-integrity statement

- Live tables remain real-source only.
- No synthetic live odds/outcomes were introduced.

