# Canonical Contract — `recommendation`

**Scope.** Row emitted by `build_player_recommendations()` /
`build_team_recommendations()` and consumed by the snapshot builder and
front-end.

Sprint 15 splits the rec layer into two surfaces:

1. **Raw governed +EV table** — every row that clears the +EV / freshness
   / warnings gate. Exposed at `/recs-raw` and in Analytical view.
2. **Curated portfolio** — the ranked subset shown on the front page
   under `snap$recommendations$best_rows`, subject to diversification
   constraints.

Both layers share the row contract below.

## Required columns (superset of `pricing_output`)

| column | type | notes |
|---|---|---|
| `rank_score` | numeric | Composite score; see below. Used to order the curated portfolio. |
| `rank_reason` | character | Short human-readable explanation, e.g. `"raw_edge=0.14 clamped=0.08 ev=0.21 fresh=0.92"`. |
| `display_edge_pct` | character | Clamped edge formatted as percent (e.g. `"8.0%"`). |
| `display_ev_pct` | character | EV formatted as percent (e.g. `"21.3%"`). |
| `suggested_stake` | numeric | Kelly-derived governed stake (USD). |
| `freshness_score` | numeric `[0,1]` | `1 - min(age_min / REC_FRESHNESS_MAX_AGE_MIN, 1)`. |
| `warning_count` | integer | Count of warning flags (staleness, low-n, LKG, etc.). |
| `matchup` | character | `AWAY @ HOME` or equivalent display string. |

## Rank score

```
rank_score = 100 * raw_edge
           +  60 * clamped_edge
           +  40 * ev
           +   8 * freshness_bonus
           +   6 * stake_signal
           -   5 * warning_count
           -   8 * stale_flag
```

Weights live in `config.R::REC_PORTFOLIO_WEIGHTS`. The multipliers above
are chosen so raw_edge dominates tied clamps; any downstream A/B can tune
them without changing this contract.

## Portfolio constraints (curated layer only)

Enforced by `build_curated_portfolio()` on the top-12 displayed picks,
best-effort when the candidate pool lacks diversity:

- ≤ `REC_PORTFOLIO_MAX_PICKS_PER_PLAYER` (default 2) per player.
- ≥ `REC_PORTFOLIO_MIN_STATS` (default 2) stats represented, if the pool
  spans ≥2 stats.
- ≤ `REC_PORTFOLIO_MAX_ONE_SIDE_PCT` (default 0.70) from one side, if the
  pool spans both sides.

If any constraint cannot be honestly satisfied, the curated surface
exposes `portfolio_note` — a non-dismissible string such as
`"Candidate pool is concentrated on assists/under — top picks reflect that."`

## Invariants

1. Front-page ordering uses `rank_score` (descending). Ties break on
   `raw_edge`, then `ev`, then `player_name`.
2. `display_edge_pct` and `display_ev_pct` always end with `%` in Simple
   view; Analytical view exposes `raw_edge`, `clamped_edge`, `ev`, and
   `rank_score` as numeric.
3. `raw_edge` MAY exceed `clamped_edge` (that is the whole point — it
   preserves the ranking signal the clamp destroys).
4. `rank_reason` is human-readable and stable under round-tripping (JSON
   write → read → write).

## Validation entry point

`validate_recommendation_rows()` in `R/schema_validators.R`.
