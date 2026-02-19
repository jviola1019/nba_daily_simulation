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

- **Legacy HTML**: `output/nba_latest.html` (overwritten each run)
- **Always-On Site**: `reporting/always_on_site.html` served via httpuv (JSON polling)
- **Snapshot JSON**: `output/latest_snapshot.json` (updated each cycle, QA-gated)
- **Last-Known-Good**: `output/latest_snapshot_lkg.json` (preserved on QA fail)

## Key Rules

- Always use `dplyr::select()` explicitly (MASS::select conflict)
- Tests must suppress config output: `options(nba_sim.show_config = FALSE)`
- New R source files in `R/` must be added to `tests/testthat/setup.R`
- Devig BEFORE shrinkage: `p_fair = p_raw / (p_raw_over + p_raw_under)`
- Odds API returns full team names; use `nba_team_to_abbrev()` for abbreviation
- Player IDs are deterministic: `ply_{sha1(name|team)[:12]}`
- Keep `event_id` on props for game-prop matching in market-anchored mode

## Site Rules (Always-On)

- **No long IDs in UI**: `game_id`, `player_id`, `event_id` must never appear in user-facing HTML. Enforced by `.strip_id_cols()` server-side and regex tests.
- **No CDN dependencies**: All CSS/JS is inline in `reporting/always_on_site.html`. No external script/link tags.
- **QA hard-fail**: Snapshot must pass `nba_snapshot_qa()` (prob bounds, odds sign, EV consistency, freshness coherence, domain isolation). On FAIL, site serves LKG data and recommendations are hidden.
- **Simple/Analytical toggle**: Two view modes. Simple shows core columns (matchup, player, stat, line, odds, model P, EV, edge, book, injury, stale). Analytical adds raw prob, calibrated prob, shrinkage weight, Kelly, edge tier, timestamps.
- **Date rollover**: `get_active_slate_date_et()` checks ESPN `espn_all_games_final()` before switching dates. Configurable via `TIMEZONE` (default `America/New_York`). Do NOT switch until ALL games are Final or cutoff hour (6 AM) reached.
- **Bounded file growth**: Snapshot history capped by `HISTORY_RETENTION` (default 200). Pruning automatic.
- **Injury display**: `injury_status` column visible in player props tables. Source: Sleeper API with 4-hour cache.

## Governance

- **Publish State Machine**: A (execution), B (research-only), C (hard-fail)
- **Retraining**: Auto-triggered on governance gate failure. Min 30-day span, 150 resolved rows.
- **Synthetic backfill**: Generates prop lines from player game logs for dates without live data. Tagged `source="synthetic_historical"`, `bookmaker="synthetic"`.

## Always-On Server

```bash
# Start server
Rscript scripts/run_always_on_site.R

# Custom host/port
Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=9090

# Without scheduler (static serve)
Rscript scripts/run_always_on_site.R --no_scheduler
```

Endpoints: `/`, `/meta`, `/recs`, `/props`, `/teams`, `/live`, `/qa`, `/health`, `/refresh`

## API Keys

Set `ODDS_API_KEY` in `.env` file (gitignored) or as environment variable.
Free tier: 500 requests/month at https://the-odds-api.com
