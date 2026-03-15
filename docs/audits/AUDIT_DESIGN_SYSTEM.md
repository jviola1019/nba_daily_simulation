# AUDIT_DESIGN_SYSTEM

## Scope
- Implemented a shared presentational design system for both renderers in `NBAmarket.R` via `.render_site_css(mode)`.
- Applied the system to both artifacts:
  - Pregame: `render_nba_latest_html(...)`
  - Live: `render_live_latest_html(...)`

## What Changed
- Added a shared tokenized CSS layer:
  - color tokens (`--bg-*`, `--panel`, `--line`, `--text`, `--muted`, `--ok`, `--warn`, `--bad`, accents)
  - component styles (`.kpi`, `.panel`, `.tabs`, `.state-badge`, `.panel-search`, `.table-wrap`, `.data-table`)
  - table UX upgrades (sticky headers, zebra striping, hover states, numeric alignment, sort-dir indicators)
  - row state classes (`ev-pos`, `row-stale`, `row-live`, `row-warning`, `row-signal`)
  - accessibility/motion controls (`prefers-reduced-motion`)
- Added mode-specific themes while keeping one shared system:
  - `mode = "pregame"`: analytical/calm palette and hierarchy
  - `mode = "live"`: urgent/energetic palette with restrained pulse treatment
- Added shared utility classes for polished badges/chips/notes:
  - `.state-badge`, `.chip.*`, `.note-block`, `.blocker-panel`, `.live-dot`

## Why It Improves Product Quality
- Improves visual hierarchy and scan speed across dense sportsbook-style tables.
- Keeps governance state highly visible and consistent with existing logic.
- Provides a durable shared frontend foundation instead of duplicated inline CSS.
- Preserves deterministic server-side rendering and lightweight runtime behavior.

## Intentionally Not Changed
- No math/probability/EV/calibration logic.
- No publish policy/governance/staking/execution semantics.
- No source, coverage, or recommendation logic.
- No table IDs, core tab panel IDs, filtering hooks, or sorting function semantics.
