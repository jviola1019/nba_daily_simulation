# NBA Monte Carlo Simulation - Developer Guide

## Quick Reference

```bash
# Standard run (auto-selects date based on ET timezone + ESPN game status)
Rscript run_day.R

# Explicit date
Rscript run_day.R 2026-02-19

# Custom bankroll / unit value
Rscript run_day.R --unit_value_usd=50 --bankroll_units=200

# Watch mode (live polling)
Rscript run_day.R --watch --poll_seconds=120

# Run tests
Rscript -e "testthat::test_dir('tests/testthat')"
```

## Architecture

- **config.R** - All tunable parameters (sourced first by everything)
- **NBAsimulation.R** - Core Monte Carlo engine (NegBin + Gaussian copula)
- **NBAmarket.R** - HTML report renderer + validation
- **NBAmetrics.R** - Staking, EV, Kelly, calibration metrics
- **R/nba_utils.R** - Odds conversion, team mapping, shared helpers
- **R/prop_odds_api.R** - The Odds API integration (events + player props + team markets)
- **R/espn_scoreboard.R** - ESPN scoreboard API for game completion status
- **R/id_registry.R** - Deterministic player ID registry
- **run_day.R** - CLI entry point with watch mode

## Output

Single file: `output/nba_latest.html` (overwritten each run).

## Key Rules

- Always use `dplyr::select()` explicitly (MASS::select conflict)
- Tests must suppress config output: `options(nba_sim.show_config = FALSE)`
- New R source files in `R/` must be added to `tests/testthat/setup.R`
- Devig BEFORE shrinkage: `p_fair = p_raw / (p_raw_over + p_raw_under)`
- Odds API returns full team names; use `nba_team_to_abbrev()` for abbreviation
- Player IDs are deterministic: `ply_{sha1(name|team)[:12]}`
- Keep `event_id` on props for game-prop matching in market-anchored mode

## API Keys

Set `ODDS_API_KEY` in `.env` file (gitignored) or as environment variable.
Free tier: 500 requests/month at https://the-odds-api.com
