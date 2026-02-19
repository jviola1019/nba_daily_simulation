# Always-On Site Audit

**Date**: 2026-02-16
**Scope**: `reporting/always_on_site.html`, `R/always_on_site.R`, `scripts/run_always_on_site.R`
**Baseline**: 620 tests passing, 0 failures

---

## Executive Summary

The always-on site infrastructure is architecturally sound: JSON-polling client, httpuv server, QA-gated snapshot publishing with LKG fallback, bounded file history with pruning. Math formulas verified correct. Five gaps identified requiring implementation.

---

## Architecture Overview

```
scripts/run_always_on_site.R
  -> sources config.R, R/always_on_site.R, etc.
  -> nba_update_once() -> nba_run_day_once() -> nba_publish_snapshot_from_results()
  -> nba_build_http_app() -> httpuv::runServer()

Client (always_on_site.html):
  -> polls /meta, /recs, /props, /teams, /live, /qa
  -> renders tables, KPIs, filters
  -> adaptive poll interval from server (recommended_poll_seconds)
```

---

## Validated Correct

| Component | Location | Status |
|-----------|----------|--------|
| Odds conversion (American -> decimal) | always_on_site.R:90-100 | Correct. +odds: 1+odds/100, -odds: 1+100/abs(odds) |
| EV calculation | always_on_site.R:106-121 | Correct. ev = prob * payout - (1-prob) * 1 |
| QA: prob bounds [0,1] | always_on_site.R:581-591 | Correct. Checks market_prob, model_prob |
| QA: odds sign display | always_on_site.R:597-604 | Correct. Positive odds must show + prefix |
| QA: EV consistency | always_on_site.R:606-613 | Correct. Recalculates EV, compares within tolerance |
| QA: freshness coherence | always_on_site.R:615-622 | Correct. Non-stale rows must have parseable timestamps |
| QA: domain isolation | always_on_site.R:624-634 | Correct. Team domain failure + props OK + state C = FAIL |
| LKG fallback | always_on_site.R:680-690 | Correct. QA fail -> keep last-known-good snapshot |
| History pruning | always_on_site.R:699-708 | Correct. Bounded to HISTORY_RETENTION (default 200) |
| Snapshot JSON structure | always_on_site.R:522-558 | Correct. meta, recommendations, props, teams, live, qa |
| HTTP endpoints | always_on_site.R:928-977 | Correct. /, /meta, /recs, /props, /teams, /live, /qa, /health, /refresh |
| Scheduler with backoff | always_on_site.R:856-907 | Correct. Exponential backoff on failure, jitter |
| HTML escaping | always_on_site.html:299-302 | Correct. &, <, >, " escaped |
| Recommendation gating | always_on_site.html:363-378 | Correct. Hidden unless execution_enabled AND qa.ok |
| No CDN dependencies | always_on_site.html:1-604 | Correct. All CSS/JS inline |
| No long IDs in HTML | always_on_site.html columns | Correct. No game_id/player_id/event_id columns |
| Filter/search binding | always_on_site.html:554-567 | Correct. Re-renders on input/change events |
| Adaptive poll interval | always_on_site.html:569-573 | Correct. Uses server-recommended interval |

---

## Gaps Identified

### G1: No Simple/Analytical View Toggle (Medium)

**Current**: All tables show a fixed set of columns. No mechanism for users to switch between a simplified view (core betting info) and an analytical view (raw probs, shrinkage, diagnostics).

**Impact**: Information overload for casual users; insufficient detail for analysts.

**Fix**: Add per-section toggle button. Simple view shows 8-10 core columns; Analytical view shows all available columns including raw model prob, calibrated prob, shrinkage weight, Kelly fraction, edge tier.

### G2: Injury Status Not Displayed (Medium)

**Current**: `safe_load_injuries()` fetches Sleeper data and applies availability multipliers to minutes model. However, injury status (Questionable, Doubtful, Out, etc.) is NOT included in snapshot output tables. The only trace is `warning_injury_uncertainty` flag in recommendations.

**Impact**: Users cannot see which players have injury designations affecting projections.

**Fix**: Add `injury_status` column to player rows in `nba_player_rows_long()`. Display in both Simple and Analytical views.

### G3: No Per-Cycle Injury Refresh (Low)

**Current**: `safe_load_injuries()` has 4-hour cache TTL. In always-on mode with 2-minute poll cycles, injury data goes stale between cache refreshes.

**Impact**: Injury designations can lag up to 4 hours.

**Fix**: Add explicit injury re-fetch in `nba_update_once()` cycle. Configurable via `ALWAYS_ON_INJURY_REFRESH_INTERVAL`.

### G4: No Math QA Hard-Fail Panel (Medium)

**Current**: QA checks exist server-side (`nba_snapshot_qa()`), and results display in the Data Quality tab. However, no dedicated "Math QA" panel shows check-by-check results with PASS/FAIL badges, and no visual hard-fail banner blocks the entire site when QA fails.

**Impact**: QA failures may not be immediately obvious to users.

**Fix**: Add a persistent QA status bar in the header. When QA fails, show a red banner with failure details. Expand Data Quality tab with per-check PASS/FAIL badges.

### G5: Date Rollover Uses America/New_York Only (Low)

**Current**: `TIMEZONE` config defaults to `America/New_York`. `get_active_slate_date_et()` uses this timezone. No option for `America/Chicago`.

**Impact**: Central timezone users see date rollover 1 hour late.

**Fix**: Make timezone configurable. Add `America/Chicago` as a supported option. `get_active_slate_date_et()` already accepts timezone parameter — just needs config wiring.

---

## No-Regression Constraints

1. All 620 existing tests must continue passing
2. QA gating logic must not be weakened
3. LKG fallback must remain functional
4. No external CDN dependencies introduced
5. No game_id/player_id/event_id in user-facing output
6. Snapshot JSON schema must remain backwards-compatible (additive only)
