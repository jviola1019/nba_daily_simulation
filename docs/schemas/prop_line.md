# Canonical Contract — `prop_line`

**Scope.** Raw, source-ingested player-prop rows before any model pricing.
Emitted by `R/prop_odds_api.R` (BettingPros + Odds API + ESPN) and the
live scrape adapters. Every downstream consumer MUST operate on rows that
conform to this contract.

**Sprint 15 preservation rule.** Existing columns that are not listed here
but are currently emitted (e.g. `odds_american` vs `odds`, `player_id`
enrichment) are NOT deleted. This contract documents the minimum stable
shape.

## Required columns

| column | type | notes |
|---|---|---|
| `event_id` | character | Odds API / ESPN game id (string). Never internal int. |
| `player` | character | Canonical player display name. |
| `stat_type` | character | One of `points`, `rebounds`, `assists`, `pra` (canonical, lowercase). |
| `side` | character | `over` or `under`. |
| `line` | numeric | Prop line (half-points allowed). |
| `odds_american` | integer | American odds; positive values MUST remain numeric (rendering adds `+`). |
| `bookmaker` | character | Short key — `draftkings`, `fanduel`, `bettingpros`, etc. |
| `source` | character | Ingestion source tag (e.g. `bettingpros_scrape`, `odds_api`, `draftkings_scrape`). |
| `line_timestamp_utc` | character (ISO-8601 `YYYY-MM-DDTHH:MM:SSZ`) | Timestamp the line was observed by the scraper. |
| `fetched_at_utc` | character (ISO-8601) | Wall-clock fetch time (may equal `line_timestamp_utc` for instant scrapes). |

## Optional enrichment columns

`player_id`, `team`, `home_team`, `away_team`, `matchup`, `commence_time_utc`.

## Invariants

1. `odds_american` values above 0 MUST be rendered with a leading `+` at
   every UI boundary; pipeline values stay numeric.
2. `stat_type` is **lowercase canonical**. Uppercase, title case, or
   alternate tokens (e.g. `PTS`) MUST be normalized at ingestion.
3. `line_timestamp_utc` and `fetched_at_utc` MUST parse via
   `nba_is_parseable_utc()`; rows failing the check are dropped before
   downstream pricing.
4. `(event_id, player, stat_type, side, line, bookmaker,
   line_timestamp_utc)` is the dedup key used by the cache; duplicates
   collapse to the most-recent row.

## Validation entry point

`validate_prop_line_rows()` in `R/schema_validators.R` — returns a tibble
of offending rows (empty if valid) and accepts a strict mode to raise.
