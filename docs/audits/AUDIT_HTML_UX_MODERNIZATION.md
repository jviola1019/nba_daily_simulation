# Audit: HTML/UX Modernization (Workstream C)

**Date:** 2026-03-03

## Constraint

All changes are CSS/HTML template-only. Zero changes to data computation, probability math, EV formulas, or staking logic.

## Changes

### 1. Colored Publish State Badges
- Added `.state-badge` CSS class with `.state-A` (green), `.state-B` (amber), `.state-C` (red)
- Replaced plain text publish state KPI with `<span class="state-badge state-{state}">State {state}</span>`
- File: NBAmarket.R (pregame render + live render)

### 2. Zebra Striping
- Added `tbody tr:nth-child(even) td{background:#f8fafc}` to `.data-table`
- Hover color adjusted to `#eef3ff` (slightly more saturated than even-row)
- Applied to both pregame and live HTML renders

### 3. Improved KPI Cards
- Background: `var(--accent-soft)` → `var(--panel)` with subtle `box-shadow:0 1px 4px rgba(15,23,42,.04)`
- Typography: `.k` now uppercase with letter-spacing; `.v` increased to 22px with `line-height:1`

### 4. Right-Aligned Numeric Columns
- Added `.data-table td.num{text-align:right;font-variant-numeric:tabular-nums}`
- Consistent with existing `th[data-type='num']` alignment

### 5. Positive EV Row Highlight
- Added `tr.ev-pos td:first-child{border-left:3px solid var(--ok)}` for subtle green left border on +EV rows

### 6. Live Render CSS Sync
- Added `:root` custom properties to `render_live_latest_html()` matching the pregame render
- All new CSS classes (state-badge, zebra striping, ev-pos) available in both renders

## Tests Added

- `test-latest-html-institutional-qa.R`:
  - Publish state badge has `state-badge` CSS class
  - Zebra striping `nth-child` CSS rule present
  - `ev-pos` CSS class present for positive EV row highlights
