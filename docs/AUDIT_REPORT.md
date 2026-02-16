# NBA Simulation - Audit Report

**Date**: 2026-02-16
**Auditor**: Claude Code (Opus 4.6)

## Executive Summary

The codebase is substantially mature with a working end-to-end pipeline:
single-file HTML output, 5-tab report, runtime validation, per-tab search,
sortable tables, deterministic player IDs, unit-based staking, team market
simulation, live in-game simulation, timezone config, and watch mode.

## Math Correctness: PASS

| Check | Status | Location |
|-------|--------|----------|
| `american_to_probability()` | PASS | R/nba_utils.R:87 |
| `devig_american_odds()` proportional norm | PASS | R/nba_utils.R:159 |
| Shrinkage `(1-s)*model + s*market` | PASS | NBAmetrics.R:60 |
| EV `p*(dec-1) - (1-p)` | PASS | NBAmetrics.R:75 |
| Kelly with edge scepticism | PASS | NBAmetrics.R |
| `validate_outputs()` hard-fail | PASS | NBAmarket.R:586 |

## Data Correctness: PASS

| Check | Status | Notes |
|-------|--------|-------|
| ID registry deterministic hash | PASS | `ply_{sha1(name|team)[:12]}` |
| 30 NBA teams in mapping | PASS | R/nba_utils.R |
| Devig normalization | PASS | NBAsimulation.R |
| UNK sanitization | PASS | `.sanitize_unknown_strings()` |

## Simulation Correctness: PASS

- NegBin + Gaussian copula correlation structure
- Minutes model with injury-dependent SD
- Pace factor shared cross-player
- Market-anchored fallback when no hoopR

## P0 Issues (Blocking - visible in HTML)

### P0-1: Long IDs visible in HTML tables
- `game_id` hash and `player_id` (`ply_xxx`) shown as table columns
- **Root cause**: `.collect_player_table()` and `build_team_market_table()` pass through ID columns
- **Fix**: Strip `game_id`, `player_id`, `event_id` from display tables before rendering

### P0-2: Team column blank for player props
- Empty `team` column for all player prop rows
- **Root cause**: Market-anchored rates don't carry team; name join doesn't propagate team from player_rates
- **Fix**: After name join in `score_games_today()`, enrich game_props with team from game_players

### P0-3: Raw column names as table headers
- Headers like `blended_prob_over`, `stake_units_over` shown raw
- **Root cause**: `.render_df_table_html()` uses column names as-is
- **Fix**: Add column display name mapping

## P1 Issues (Important)

### P1-1: No game-completion-based slate rollover
- Uses cutoff-hour only (before 6 AM ET = prior day)
- **Fix**: Query ESPN NBA scoreboard API for actual game status

### P1-2: Player prop freshness "unavailable"
- Data Quality tab shows "last_update age: unavailable"
- **Root cause**: `last_update_utc` is empty for player props from Odds API

### P1-3: Team markets extreme model_prob
- With < 5 players, aggregate cross-check is meaningless
- **Fix**: Market-parameterized model only when player count < 5

### P1-4: No `get_next_games_et()`
- No way to see upcoming game times in ET

## P2 Issues (Nice-to-have)

### P2-1: Duplicate columns in player props
- Both `stat_type`/`stat`, `odds_over`/`over_odds`, etc.
- **Fix**: Drop alias columns before rendering
