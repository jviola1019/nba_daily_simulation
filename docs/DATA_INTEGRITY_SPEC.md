# Data Integrity Specification

**Date**: 2026-02-16
**Scope**: Freshness, timestamps, staleness, injury data, caching

---

## Freshness SLAs

| Data Type | Threshold | Config Key | Action on Breach |
|-----------|-----------|------------|------------------|
| Player prop lines | 3 hours | `FRESHNESS_PROPS_HOURS` | `is_stale=TRUE` on rows |
| Injury reports | 6 hours | `FRESHNESS_INJURY_HOURS` | Stale injury warning |
| Box scores (resolution) | 24 hours | `FRESHNESS_LOGS_HOURS` | Backtest delayed |
| Team markets | Implied by `ODDS_STALENESS_TTL_MINUTES=120` | Config | Domain degraded |

---

## Staleness Detection

### Prop Line Staleness

Each prop row carries `last_update_utc` timestamp from the source provider. Staleness is computed at snapshot build time:

```
is_stale = (now_utc - last_update_utc) > ODDS_STALENESS_TTL_MINUTES
```

Stale rows remain in output with `is_stale=TRUE`. Users can filter by stale status in the site UI.

### Team Market Staleness

Team market domain is marked degraded when:
1. Primary source (ESPN/Odds API) returns no data
2. All bookmaker lines are older than `ODDS_STALENESS_TTL_MINUTES`

Degraded state: `team_market_domain_disabled=TRUE` in snapshot. Team Markets tab shows degradation message.

---

## Timestamp Format

All timestamps use ISO 8601 UTC format: `YYYY-MM-DDTHH:MM:SSZ`

Parser supports multiple formats (`always_on_site.R:42-63`):
- `%Y-%m-%dT%H:%M:%OSZ` (primary)
- `%Y-%m-%dT%H:%M:%S%z` (with offset)
- `%Y-%m-%d %H:%M:%OS` (space-separated)
- `%Y-%m-%d %H:%M:%S` (space-separated, no fractional)

QA check `freshness_coherence` validates that non-stale rows have parseable timestamps.

---

## Injury Data Pipeline

### Source Chain

1. **Sleeper API** (`INJURY_MODE="sleeper"`)
   - Endpoint: `https://api.sleeper.app/v1/players/nba`
   - Cache: `data/cache/sleeper_players_cache.rds`
   - TTL: `SLEEPER_CACHE_EXPIRY_HOURS=4`

2. **hoopR** (`INJURY_MODE="hoopr"`)
   - Requires hoopR package installed
   - Falls back to Sleeper if unavailable

3. **Manual** (`INJURY_MODE="manual"`)
   - CSV at `data/injuries.csv`

4. **Off** (`INJURY_MODE="off"`)
   - All players treated as Active

### Availability Mapping

```r
INJURY_AVAILABILITY_MAP <- list(
  Active       = 1.00,
  Healthy      = 1.00,
  Probable     = 0.90,
  Questionable = 0.65,
  Doubtful     = 0.20,
  Out          = 0.00,
  IR           = 0.00,
  Suspended    = 0.00
)
```

### Application in Simulation

1. `safe_load_injuries()` fetches injury data (NBAsimulation.R:253-316)
2. `calc_player_rates()` applies availability multiplier to projected minutes (NBAsimulation.R:615-629)
3. Minutes SD varies by injury status:
   - Healthy: `MINUTES_SD_HEALTHY=3.0`
   - Probable: `MINUTES_SD_PROBABLE=4.0`
   - Questionable: `MINUTES_SD_QUESTIONABLE=6.0`
   - Doubtful: `MINUTES_SD_DOUBTFUL=8.0`

### Current Gap: Injury Status Not in Output

Injury status affects the simulation but is NOT passed through to snapshot output tables. The only visibility is `warning_injury_uncertainty` flag on recommendations.

**Fix (planned)**: Add `injury_status` column to `nba_player_rows_long()` output. Source from simulation results `player_injury_status` field.

### Planned: Per-Cycle Injury Refresh

In always-on mode, the Sleeper cache (4-hour TTL) may go stale between update cycles. Add configurable refresh interval (`ALWAYS_ON_INJURY_REFRESH_MINUTES`, default 30) to force cache invalidation during long-running serve sessions.

---

## Caching Strategy

### Bounded File Growth

| File Pattern | Pruning Rule | Default Limit |
|-------------|-------------|---------------|
| `snapshot_history_*.json` | Oldest beyond retention deleted | `HISTORY_RETENTION=200` |
| `snapshot_history_*.rds` | Oldest beyond retention deleted | `HISTORY_RETENTION=200` |
| `prop_lines_*.rds` | No auto-pruning (accumulates) | N/A |
| `simulation_results_*.rds` | No auto-pruning | N/A |
| `sleeper_players_cache.rds` | Overwritten on refresh | 1 file |

### Always-On Output Files

| File | Purpose | Update Frequency |
|------|---------|-----------------|
| `output/latest_snapshot.json` | Current snapshot for site | Every update cycle |
| `output/latest_snapshot.rds` | Binary snapshot | Every update cycle |
| `output/latest_snapshot_lkg.json` | Last-known-good snapshot | On QA pass only |
| `output/latest_snapshot_lkg.rds` | Binary LKG | On QA pass only |
| `output/latest_qa.json` | QA results | Every update cycle |
| `output/latest_qa.rds` | Binary QA | Every update cycle |

### Prop Line Cache (Historical)

Files: `data/cache/prop_lines_YYYY-MM-DD.rds`

Used by:
- Backfill system (`attempt_backfill_snapshots()`)
- Synthetic historical provider (fills gaps for retraining)
- Snapshot archive (historical backtest resolution)

---

## Data Source Priority Chain

### Player Props (`PROP_LINE_SOURCES`)

```
1. rotowire_scrape    (primary, no API key)
2. draftkings_scrape  (secondary, no API key)
3. odds_api           (tertiary, requires ODDS_API_KEY)
4. csv                (manual import)
5. snapshot_archive   (historical snapshots)
6. synthetic_historical (generated from game logs, past dates only)
```

### Team Markets (`GAME_LINE_SOURCES`)

```
1. espn     (ESPN scoreboard API)
2. odds_api (The Odds API)
```

### Schedule

```
1. ESPN scoreboard (get_active_slate_date_et())
2. Odds API events list
3. Cache provider (local RDS)
```

---

## Integrity Validation Points

1. **Pre-publish**: `nba_snapshot_qa()` — 5 critical checks
2. **Pre-commit**: Closing-line filter ensures only pre-tip lines used
3. **Backtest**: Resolution method tracked per row (id+game, name+team+date, rollover, etc.)
4. **No look-ahead**: Synthetic lines use only games before target_date
5. **Devig**: Fair probability normalized before shrinkage blending
