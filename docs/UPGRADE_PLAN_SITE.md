# Always-On Site Upgrade Plan

**Date**: 2026-02-16
**Status**: Approved for implementation
**Baseline**: 620 tests, 0 failures

---

## Scope

Five changes to the always-on site, addressing all gaps from AUDIT_SITE.md:

1. Simple/Analytical view toggle
2. Math QA hard-fail panel
3. Injury status display + per-cycle refresh
4. Date rollover timezone config (America/Chicago option)
5. Site-specific tests

---

## Implementation Order

### Phase 1: Config + Server-Side (R changes)

#### 1a. Injury status in snapshot output

**File**: [R/always_on_site.R](R/always_on_site.R) `nba_player_rows_long()`

Add `injury_status` to the columns extracted from player prop tables. Source from the simulation results (which already carry injury data from `safe_load_injuries()`). If not present, default to `"Active"`.

**Est**: +10 LOC

#### 1b. Per-cycle injury refresh

**File**: [R/always_on_site.R](R/always_on_site.R) `nba_update_once()`

Before calling `nba_run_day_once()`, check if injury cache is older than `ALWAYS_ON_INJURY_REFRESH_MINUTES` (default 30). If so, invalidate the cache file so `safe_load_injuries()` re-fetches on next run.

**File**: [config.R](config.R)

Add: `ALWAYS_ON_INJURY_REFRESH_MINUTES <- 30L`

**Est**: +15 LOC

#### 1c. Date rollover timezone config

**File**: [config.R](config.R)

`TIMEZONE` already exists as `"America/New_York"`. No code change needed — users can set `TIMEZONE <- "America/Chicago"` in config.R or `TZ=America/Chicago` env var. The `run_always_on_site.R` already reads `Sys.getenv("TZ", unset = TIMEZONE)`.

Validate: Add `America/Chicago` to config validation whitelist if one exists.

**Est**: +5 LOC (validation only)

---

### Phase 2: Client-Side (HTML/JS changes)

#### 2a. Simple/Analytical toggle

**File**: [reporting/always_on_site.html](reporting/always_on_site.html)

**Design**:
- Add a toggle button pair in the header: `[Simple] [Analytical]`
- Default: Simple
- Persist choice in `localStorage`
- Each `renderX()` function checks the mode and selects column set accordingly

**Simple columns** (Player Props):
| Matchup | Player | Team | Stat | Side | Line | Odds | Model P | EV | Edge | Book | Injury | Stale |

**Analytical columns** (all of Simple plus):
| Mkt P | Raw P | Cal P | Shrinkage Wt | Kelly | Edge Tier | Updated (UTC) | Status |

Same pattern for Recommendations, Team Markets, Live.

**Est**: +80 LOC JS, +15 LOC CSS

#### 2b. Math QA hard-fail panel

**File**: [reporting/always_on_site.html](reporting/always_on_site.html)

**Design**:
- Persistent banner below header: hidden when QA passes, red when QA fails
- Banner text: "QA HARD FAIL: [failure names]. Recommendations blocked. Serving last-known-good data."
- Data Quality tab: each check gets a PASS/FAIL badge with severity and detail
- Existing behavior preserved: recommendations already hidden when `!qa.ok || !exec`

**Est**: +30 LOC JS, +10 LOC CSS

---

### Phase 3: Tests

#### 3a. Site-specific tests

**New file**: [tests/testthat/test-always-on-site.R](tests/testthat/test-always-on-site.R)

Tests:
1. `nba_snapshot_qa()` returns PASS for valid snapshot
2. `nba_snapshot_qa()` returns FAIL for out-of-bounds probabilities
3. `nba_snapshot_qa()` returns FAIL for inconsistent EV
4. `nba_snapshot_qa()` returns FAIL for bad odds sign display
5. `nba_snapshot_qa()` returns FAIL for bad freshness coherence
6. `nba_write_snapshot_files()` creates LKG on QA pass
7. `nba_write_snapshot_files()` preserves LKG on QA fail
8. `nba_build_snapshot()` includes injury_status in player rows
9. History pruning respects HISTORY_RETENTION bound
10. `nba_compute_delay_sec()` applies backoff on failure
11. `nba_compute_delay_sec()` applies jitter within bounds
12. No game_id/player_id/event_id in snapshot JSON keys

**Est**: ~150 LOC

---

## Acceptance Criteria

| Criterion | Metric |
|-----------|--------|
| All existing tests pass | 620+ PASS, 0 FAIL |
| New site tests pass | 12+ additional tests |
| Simple/Analytical toggle works | localStorage persists, column sets differ |
| QA fail shows banner | Red banner visible, recommendations empty |
| QA pass hides banner | Banner hidden, recommendations shown |
| Injury status visible | Column appears in player props table |
| No CDN dependencies | No external script/link tags |
| No long IDs in output | No game_id/player_id/event_id in tables |
| Timezone configurable | `TIMEZONE="America/Chicago"` changes rollover |

---

## Files Modified/Created

| File | Action | Est LOC |
|------|--------|---------|
| R/always_on_site.R | Injury status + refresh | +25 |
| config.R | ALWAYS_ON_INJURY_REFRESH_MINUTES | +5 |
| reporting/always_on_site.html | Toggle + QA panel | +135 |
| tests/testthat/test-always-on-site.R | **New** | +150 |
| docs/AUDIT_SITE.md | **New** | ~120 |
| docs/UPGRADE_PLAN_SITE.md | **New** (this file) | ~120 |
| docs/MATH_QA_SPEC.md | **New** | ~100 |
| docs/DATA_INTEGRITY_SPEC.md | **New** | ~100 |
| docs/UI_UX_SPEC.md | **New** | ~100 |
| docs/OPS_REPRO_SPEC.md | **New** | ~100 |
| docs/RUNBOOK_SITE.md | **New** | ~80 |

**Total**: ~315 LOC code, ~720 LOC docs
