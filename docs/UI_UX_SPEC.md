# UI/UX Specification

**Date**: 2026-02-16
**Scope**: `reporting/always_on_site.html` client-side design

---

## Layout Architecture

```
+--------------------------------------------------------------+
| Header: Title, Meta Line, KPI Dashboard (6 cards)            |
| [Simple] [Analytical] toggle                                 |
+--------------------------------------------------------------+
| QA Banner (hidden when PASS, red when FAIL)                  |
+--------------------------------------------------------------+
| Tab Bar: Recs | Props | Teams | Live | Data Quality          |
+--------------------------------------------------------------+
| Active Panel                                                 |
|   Filters/Search row                                         |
|   Table (scrollable, sticky headers)                         |
+--------------------------------------------------------------+
| Footer: meta line                                            |
+--------------------------------------------------------------+
```

---

## Simple vs Analytical Toggle

### Behavior

- Toggle button pair in header area, below KPI dashboard
- Two states: **Simple** (default) and **Analytical**
- Persisted in `localStorage("nba_view_mode")`
- Applies to all tabs simultaneously
- Toggle changes visible columns in all tables

### Column Sets

#### Player Props

| Column | Simple | Analytical |
|--------|--------|------------|
| Matchup | Yes | Yes |
| Player | Yes | Yes |
| Team | Yes | Yes |
| Stat | Yes | Yes |
| Side | Yes | Yes |
| Line | Yes | Yes |
| Odds | Yes | Yes |
| Mkt P | No | Yes |
| Model P | Yes | Yes |
| EV | Yes | Yes |
| Edge | Yes | Yes |
| Book | Yes | Yes |
| Injury | Yes | Yes |
| Stale | Yes | Yes |
| Raw P | No | Yes |
| Cal P | No | Yes |
| Shrinkage Wt | No | Yes |
| Kelly | No | Yes |
| Edge Tier | No | Yes |
| Updated (UTC) | No | Yes |
| Status | No | Yes |

#### Recommendations

| Column | Simple | Analytical |
|--------|--------|------------|
| Selection | Yes | Yes |
| Market | Yes | Yes |
| Stat | Yes | Yes |
| Side | Yes | Yes |
| Line | Yes | Yes |
| Odds | Yes | Yes |
| Model P | Yes | Yes |
| EV | Yes | Yes |
| Edge | Yes | Yes |
| Book | Yes | Yes |
| Injury Flag | Yes | Yes |
| Stale Flag | Yes | Yes |
| Mkt P | No | Yes |
| Rationale | No | Yes |
| Kelly | No | Yes |
| Edge Tier | No | Yes |

#### Team Markets

| Column | Simple | Analytical |
|--------|--------|------------|
| Matchup | Yes | Yes |
| Market | Yes | Yes |
| Side | Yes | Yes |
| Line | Yes | Yes |
| Odds | Yes | Yes |
| Model P | Yes | Yes |
| EV | Yes | Yes |
| Edge | Yes | Yes |
| Book | Yes | Yes |
| Stale | Yes | Yes |
| Mkt P | No | Yes |
| Updated (UTC) | No | Yes |

---

## QA Hard-Fail Banner

### States

1. **QA PASS**: Banner hidden (display: none)
2. **QA FAIL**: Red banner visible with failure details

### Banner Content

```html
<div id="qaBanner" class="qa-banner bad" style="display:none">
  QA HARD FAIL: <span id="qaFailures"></span>.
  Recommendations blocked. Serving last-known-good data.
</div>
```

### Styling

```css
.qa-banner {
  padding: 10px 16px;
  border-radius: 10px;
  font-weight: 700;
  font-size: 13px;
  margin-top: 8px;
}
.qa-banner.bad {
  background: #fff1f3;
  border: 1px solid #efc0c8;
  color: #a7172f;
}
```

### Data Quality Tab Enhancement

Each QA check row gets a badge:
- PASS: green badge
- FAIL: red badge with severity

---

## KPI Dashboard

Six cards in the header (existing):

| KPI | Source | Format |
|-----|--------|--------|
| Publish | `meta.publish_state` | A / B / C |
| QA | `qa.ok` | PASS (green) / FAIL (red) badge |
| Games | `meta.n_games` | Integer |
| Props | `meta.n_props` | Integer |
| Team Mkts | `meta.n_team_markets` | Integer |
| Live | `meta.n_live` | Integer |

---

## Filtering and Search

### Per-Tab Filters (existing)

| Tab | Filters |
|-----|---------|
| Recommendations | Search text, Bookmaker |
| Player Props | Search text, Team, Stat, Bookmaker, Stale, Status |
| Team Markets | Search text, Team, Bookmaker, Stale |
| Live In-Game | Search text, Team, Bookmaker |
| Data Quality | None (summary table) |

All filters bind to `input` and `change` events for immediate re-render.

---

## Responsive Design

Existing breakpoints:
- `< 960px`: KPI grid collapses to 2 columns; bar chart simplifies

No additional breakpoints planned.

---

## Accessibility

- All table headers use semantic `<th>` elements
- Sticky headers maintain context during scroll
- Color is not sole indicator (badges use text labels)
- HTML escaping on all user-visible data

---

## ID Leakage Prevention

Hard rule: No `game_id`, `player_id`, or `event_id` in any table column.

Enforcement:
- Server-side: `.strip_id_cols()` removes ID columns before snapshot output
- Client-side: Column definitions in `buildTable()` never reference ID keys
- Test: `test-ui-id-enforcement.R` regex checks for hex patterns
