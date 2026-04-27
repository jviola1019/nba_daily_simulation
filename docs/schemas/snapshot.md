# Canonical Contract — `snapshot`

**Scope.** The `latest_snapshot.json` / `latest_snapshot.rds` payload
written by `nba_build_snapshot()` and consumed by the site HTTP handlers,
HTML renderer, and QA gate.

## Top-level shape

```
{
  "meta":            { ...see below... },
  "props":           { "rows": [...], ...freshness fields... },
  "teams":           { "rows": [...], "source_health": { ... } },
  "live":            { "rows": [...], "message": "..." },
  "recommendations": { "rows":       [...raw governed...],
                        "raw_rows":   [...raw governed, alias...],
                        "best_rows":  [...curated top-12...],
                        "rows_sgp":   [...same-game-parlay candidates...],
                        "portfolio_note": "...",
                        "summary":    { ... } },
  "qa":              { "ok": true|false, "checks": [...], "failures": [...] },
  "providers":       { "team_markets": { ... }, "player_props": { ... } },
  "accuracy":        { "summary": [...], "team_distribution": {...}, ... },
  "coverage":        { "by_game": [...], "pct": 0.0..1.0, ... }
}
```

## `meta` fields (required)

| field | type | notes |
|---|---|---|
| `generated_utc` | ISO-8601 UTC | Wall-clock when the snapshot was built. |
| `run_date` | `YYYY-MM-DD` | Active slate date (America/Chicago). |
| `cycle_id` | character | Sprint 15: identifies the build cycle; must equal `audit_cycle_id`. |
| `source_cycle_utc` | ISO-8601 UTC | When the upstream source cycle began. |
| `snapshot_age_seconds` | numeric | `generated_utc - source_cycle_utc` in seconds. |
| `audit_cycle_id` | character | Must equal `cycle_id` at publish time (see `qa.md` sync invariant). |
| `publish_state` | character | `A` (execute), `B` (display-only), `C` (tear-down). |
| `team_market_domain_disabled` | logical | `TRUE` when team market domain is degraded. |
| `n_recommendations_raw` | integer | Count of raw +EV rows. |
| `n_recommendations_best` | integer | Count of curated rows (≤ 12). |

Sprint 16 adds these meta fields: `late_news_refresh_reason`,
`late_news_flip_events`, `referee_crews`, `blowout_discount_applied`,
`sgp_engine_enabled`, and `clv_logging_enabled`.

## Recommendation sub-object

`snapshot$recommendations` carries both layers:

- `rows` / `raw_rows`: the raw governed +EV table (identical arrays; the
  dual name exists only for back-compat — see `recommendation.md`).
- `best_rows`: the curated portfolio shown on the front page.
- `rows_sgp`: same-game-parlay rows following `docs/schemas/sgp.md`.
- `portfolio_note`: string or `NA`; when non-empty, the UI surfaces it
  verbatim next to the front-page table.
- `summary`: optional per-stat summary counts.

## `providers$team_markets` shape

```
{
  "available":         true|false,
  "selected_source":   "espn_summary" | "espn" | "odds_api" | "",
  "attempted_sources": [ "espn_summary", "espn", "odds_api" ],
  "source_rows":       { "espn_summary": 42, "espn": 0, "odds_api": 0 },
  "recovery_reason":   NA | "source_espn_summary_recovered_after_N_cycles",
  "last_healthy_utc":  ISO-8601 UTC
}
```

## Invariants

1. `meta.cycle_id == meta.audit_cycle_id` (enforced in `publish_policy.R`
   at write time).
2. `recommendations.best_rows` is a (possibly empty) subset of
   `recommendations.rows`.
3. `length(recommendations.best_rows) ≤ 12`.
4. If `providers.team_markets.available == TRUE` and
   `nchar(providers.team_markets.selected_source) > 0`,
   `length(teams.rows) > 0` (else QA check `team_market_recovery_sync`
   hard-fails).
5. `snapshot_age_seconds ≤ MAX_LKG_AGE_SECONDS` for a freshly published
   (non-LKG) snapshot.

## Validation entry point

`validate_snapshot_schema()` in `R/schema_validators.R`.
