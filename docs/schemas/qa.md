# Canonical Contract — `qa`

**Scope.** The `latest_qa.json` / `latest_qa.rds` payload written
alongside every snapshot, and the per-check structure inside
`snapshot$qa`.

## Shape

```
{
  "ok":               true|false,
  "cycle_id":         "matches snapshot.meta.cycle_id",
  "audit_cycle_id":   "matches snapshot.meta.audit_cycle_id",
  "generated_utc":    ISO-8601 UTC,
  "source_cycle_utc": ISO-8601 UTC,
  "checks": [
    { "name": "props_prob_bounds", "ok": true, "severity": "critical",
      "detail": "n_bad=0", "ts_utc": "..." },
    ...
  ],
  "failures":         [ "name1", "name2" ]
}
```

## Required `checks` entries

Every snapshot publish MUST include, at minimum:

- `props_prob_bounds`
- `teams_prob_bounds`
- `live_prob_bounds`
- `props_market_prob_vs_odds`
- `teams_market_prob_vs_odds`
- `live_market_prob_vs_odds`
- `snapshot_cycle_metadata` — Sprint 15: cycle_id identity + parseable
  UTCs
- `snapshot_staleness` — Sprint 15: age ≤ `MAX_LKG_AGE_SECONDS`
- `odds_sign_display` — positive American odds render with `+`
- `ev_consistency` — EV matches recompute within tolerance
- `freshness_coherence` — `is_stale=FALSE` ⇒ `last_update_utc`
  parseable
- `domain_isolation` — team-market degrade must not poison props domain
- `team_market_recovery_sync` — Sprint 15: if a team-market source is
  healthy this cycle, `teams.rows > 0`

Additional checks (EV skew governance, team distribution divergence,
etc.) are added per sprint but MUST NOT be removed without an explicit
deprecation entry.

## Severity

- `critical`: `ok = FALSE` ⇒ `qa.ok = FALSE` ⇒ publish_policy withholds
  the snapshot, serves LKG, blocks recommendations.
- `warning`: downgrade (amber badge) but still publish.
- `info`: diagnostic only.

## Cycle identity invariant (Sprint 15)

`qa.cycle_id == snapshot.meta.cycle_id` is required by
`publish_policy.R`. If they diverge, publish aborts — this prevents the
class of bug where QA was computed against an older snapshot than the
one being written.

## Validation entry point

`validate_qa_payload()` in `R/schema_validators.R`.
