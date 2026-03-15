# AUDIT_LIVE_UI_REDESIGN

## Scope
- Redesigned live artifact UI only (`output/live_latest.html` generator path).
- Kept live/pregame artifacts separate and semantically consistent.

## What Changed
- Switched live renderer to shared design system:
  - `<style>` now sourced from `.render_site_css("live")`
  - body mode set to `class="mode-live"`
- Reworked live hero for urgency and operational clarity:
  - live indicator pulse (`.live-dot`)
  - explicit publish/execution/staking state
  - auto-refresh prominence
- Added top live KPI strip for rapid monitoring:
  - live rows
  - live games
  - feed age p90
  - pipeline latency p90
  - stale share
  - parity gate status
- Preserved all existing live sections and table IDs while improving readability:
  - live timing, governance, projection, skew, coverage, and in-game rows
  - stronger state highlighting for stale/live/warning/+EV rows

## Why It Improves Product Quality
- Live page now communicates urgency and freshness immediately while staying professional.
- Time-sensitive diagnostics are visible above-the-fold.
- Keeps governance fail-closed behavior visually explicit.

## Intentionally Not Changed
- No live math, EV recompute, parity logic, freshness semantics, or data selection logic.
- No changes to live/pregame separation rules.
- No source/gating/recommendation logic changes.
- No breaking changes to searchable/sortable table structures.
