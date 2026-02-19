# Upgrade Plan: Audit -> Implement -> Verify

Date: 2026-02-18

## Objective
Deliver a continuously updating, governance-safe NBA Monte Carlo site with:
- simple vs analytical UX
- math/freshness hard-fail QA
- injury recheck cadence
- Chicago date rollover discipline
- deterministic outputs without artifact growth.

## Implementation Roadmap

### Phase A: Audit + Spec (Completed)
- Audited output HTML + site shell + runtime paths.
- Mapped defects to source modules.
- Produced product/ops/math/data specs under `docs/`.

### Phase B: Runtime and Math Integrity (Completed)
- QA gate (`nba_snapshot_qa`) enforced before publishing latest snapshot.
- LKG fallback retained on QA fail.
- Positive odds sign enforcement + EV recompute checks + freshness coherence checks.

### Phase C: UX and Site Serving (Completed)
- Always-on shell with endpoint polling and panel-scoped filtering.
- Simple/Analytical mode toggle persisted via `localStorage`.
- Data Quality panel + QA hard-fail banner.

### Phase D: Rollover + Injury Cadence (Completed)
- Default timezone moved to `America/Chicago`.
- Active slate resolution uses prior-day-final status first, then cutoff fallback.
- Always-on cycle now forces injury cache refresh on `ALWAYS_ON_INJURY_REFRESH_MINUTES`.

### Phase E: Reproducibility + Test Isolation (Completed)
- Cache root now configurable (`NBA_CACHE_DIR`) and respected across provider/simulation paths.
- Test setup routes mutable cache writes to temp sandbox.
- Regression tests added to prevent cache leakage and stale-date regressions.

## Acceptance Checklist
- [x] No long IDs visible in user-facing site tables
- [x] No external CDN dependencies in site shell
- [x] Simple/Analytical toggle works per panel
- [x] QA hard-fail blocks recommendations and preserves LKG
- [x] Freshness coherence enforced (`is_stale=FALSE` requires parseable timestamp)
- [x] Injury status visible in player rows
- [x] Injury refresh cadence active in always-on update cycles
- [x] Date rollover defaults to America/Chicago and does not switch before prior slate final
- [x] Latest artifacts overwrite by default; history bounded behind opt-in
- [x] Full `testthat` suite passes

## Validation Strategy
1. Unit tests: QA checks, staleness coherence, rollover logic, no file growth.
2. Integration tests: run-day governance and snapshot publish behavior.
3. Smoke tests:
   - `Rscript run_day.R <date>`
   - `Rscript scripts/run_always_on_site.R --skip-prime --no-scheduler` and endpoint checks.

## Remaining Optional Enhancements (Non-Blocking)
- Add a dedicated Methodology tab to the always-on shell (currently methodology lives in legacy report + docs).
- Add synthetic provider outage replay fixtures for richer chaos testing.
