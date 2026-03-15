# AUDIT_PREGAME_UI_REDESIGN

## Scope
- Redesigned pregame artifact UI only (`output/nba_latest.html` generator path).
- Preserved all governance, data semantics, and existing tab/table interactions.

## What Changed
- Switched pregame renderer to shared design system:
  - `<style>` now sourced from `.render_site_css("pregame")`
  - body mode set to `class="mode-pregame"`
- Reworked pregame hero/header hierarchy:
  - clearer title/subtitle block
  - explicit publish/execution/staking state in header metadata
  - KPI card set expanded with staking state
- Upgraded readability and premium styling across all pregame tabs:
  - section cards and tab styling
  - improved search control styling
  - sticky table headers, row-state accents, stronger spacing/contrast

## Why It Improves Product Quality
- Pregame now presents as a research/planning terminal with calmer emphasis.
- Governance truth remains prominent without visual ambiguity.
- Dense sections (Player Props, Team Markets, Data Quality, Statistics, Overall Accuracy) scan faster with clearer hierarchy.

## Intentionally Not Changed
- No calculations, probabilities, EV, calibration, gating, or publish-state logic.
- No changes to recommendation inclusion/exclusion.
- No changes to table data, sort/filter behavior, or IDs/anchors.
