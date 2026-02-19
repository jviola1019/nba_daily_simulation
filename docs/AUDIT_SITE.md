# Site Audit: NBA Monte Carlo Always-On

Date: 2026-02-18  
Scope: `output/nba_latest.html`, `reporting/always_on_site.html`, `R/always_on_site.R`, `run_day.R`, `R/nba_utils.R`

## Executive Summary
- Core defects from prior static report flow are remediated (ID leakage, odds sign, stale/timestamp coherence, NA headers, live empty-state messaging).
- Always-on architecture is present and functional (HTTP endpoints + polling frontend + QA-gated snapshot publish + LKG fallback).
- Additional hardening was required and is now implemented:
  - default timezone moved to `America/Chicago`
  - rollover logic tightened: do not switch slate until prior day is Final (status-first, cutoff fallback only on status uncertainty)
  - always-on injury refresh cadence wired to `ALWAYS_ON_INJURY_REFRESH_MINUTES`
  - test cache writes fully sandboxed (no `tests/testthat/data/cache` leakage).

## Evidence (Current State)

### UI/HTML integrity
- `output/nba_latest.html` regex checks:
  - long hash tokens: `0`
  - `NA` headers: `0`
- Snapshot row schemas (`output/latest_snapshot.json`) contain no ID columns in display rows:
  - props/teams/live `*_id` columns: none
- Positive odds formatting QA:
  - bad positive `odds_display` rows: `0` across props/teams/live.

### Always-on behavior
- Endpoints implemented: `/meta`, `/recs`, `/props`, `/teams`, `/live`, `/qa`, `/health`, `/refresh`
- Frontend toggles implemented:
  - `Simple` / `Analytical` view (persisted in `localStorage`)
  - panel-scoped filters/search.
- QA hard-fail gate enforced in `nba_snapshot_qa()`:
  - prob bounds
  - odds sign rendering
  - EV recompute tolerance
  - freshness coherence
  - domain isolation.

### Reproducibility and file governance
- Latest artifacts overwrite by default; history opt-in only (`KEEP_HISTORY=TRUE` + `HISTORY_RETENTION`).
- Test runtime sandbox now includes cache root override (`NBA_CACHE_DIR`), preventing repo mutation.

## Root Cause Mapping (Historical Defects)
1. ID/NA header/odds display defects originated in rendering/formatting paths (`NBAmarket.R`).
2. Freshness incoherence came from `is_stale` not being coupled with parseable `last_update_utc`.
3. Static-report-only workflow lacked runtime snapshot API and poll-based client updates.
4. Rollover behavior was cutoff-biased rather than status-first.
5. Cache root assumptions (`data/cache`) caused test artifact leakage under some test contexts.

## Severity & Resolution

### P0 (Resolved)
- Math/data QA hard-fail gating for publish/recommendations.
- No long IDs visible in user-facing tables.
- No file explosion by default in always-on outputs.

### P1 (Resolved)
- Simple/Analytical UI toggles.
- Injury status surfaced in player rows.
- Injury refresh cadence enforced during always-on cycles.
- Team-domain degradation isolation from props publish path.

### P2 (Resolved)
- Chicago-centered rollover defaults and status-first rollover rule.
- Test isolation strengthened for cache writes.

## Residual Risks
- External provider volatility (401/429/network) can still reduce domain availability; this is now isolated and surfaced rather than silently poisoning publish state.
- Package-build warnings in test output (R version mismatch) are non-functional but noisy.
