# Data Sources Inventory

**Date**: 2026-02-16

---

## Source Matrix

| Data Type | Primary | Secondary | Fallback | Freshness SLA |
|-----------|---------|-----------|----------|---------------|
| Player props | RotoWire scrape | DraftKings scrape | Odds API -> CSV -> Snapshot -> Synthetic | < 3 hours pre-tip |
| Team markets | Odds API | CSV import | Snapshot archive | < 6 hours pre-tip |
| Schedule | ESPN scoreboard | Odds API events | Cache provider | Day-of |
| Box scores (resolution) | Provider interface (hoopR/cache) | ESPN scoreboard | Manual CSV | < 24 hours post-game |
| Injuries | Sleeper API | hoopR | Manual | < 6 hours |
| Player logs (historical) | hoopR | Cache backfill | Synthetic provider | Seasonal |

---

## Prop Line Sources (Priority Chain)

Configured via `PROP_LINE_SOURCES` in config.R. Default order:

1. **rotowire_scrape** — RotoWire prop lines page. Free, no API key. ~200-500 props/day.
2. **draftkings_scrape** — DraftKings sportsbook pages. Free, no API key.
3. **odds_api** — The Odds API event-level endpoints. Requires `ODDS_API_KEY`. Rate limited.
4. **csv** — Manual CSV import from `data/prop_lines/` directory.
5. **snapshot_archive** — Historical snapshots from `data/snapshots/`. Past dates only.
6. **synthetic_historical** — Generated from player game logs. Past dates only. Tagged `bookmaker="synthetic"`.

---

## Rate Limit Budget (The Odds API)

| Tier | Limit | Allocation |
|------|-------|------------|
| Free | 500 req/month | ~16/day |
| Paid | Varies | Scale per tier |

**Allocation plan** (free tier):
- Events list: 1 req/day (shared across all games)
- Per-game props: 1 req/game/day x ~8 games = ~8 req/day
- Team markets: 1 req/day
- Reserve: ~6 req/day for retries and live mode

**Mitigation**: RotoWire scrape is primary source (no API quota). Odds API is secondary. Automated nightly runs should prefer scraping to conserve quota.

---

## Provider Interface

All historical data flows through `R/providers/provider_interface.R`:

| Provider | Logs | Schedule | Availability |
|----------|------|----------|-------------|
| hoopR | Yes | Yes | Requires hoopR package |
| nba_official | Yes | Yes | Requires NBA stats API access |
| balldontlie | Yes | Yes | Requires API key |
| cache | Yes | Yes | Always (from local RDS files) |

Provider selection: first available in preference order. Cache is always-available fallback.

---

## Freshness Monitoring

Config thresholds (alerting when exceeded):
- `FRESHNESS_LOGS_HOURS = 24` — Player box scores
- `FRESHNESS_INJURY_HOURS = 6` — Injury reports
- `FRESHNESS_PROPS_HOURS = 3` — Prop lines

Health events logged to `run_logs/feed_health_log.csv` with severity levels: info, warning, critical.

---

## Legal / ToS Notes

- **The Odds API**: Commercial use permitted per Terms of Service. Free tier for non-commercial.
- **RotoWire**: Scraping for personal/research use. Not for redistribution.
- **ESPN**: Public API, personal use. No bulk commercial redistribution.
- **hoopR**: Open-source R package. Data sourced from ESPN/NBA.com public APIs.
- **Synthetic data**: Derived from cached box scores. No external service dependency.
