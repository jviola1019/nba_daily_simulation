# NBA Monte Carlo - shared design system

Single source of truth for every dashboard's look and feel.

## Files

| File | Purpose |
|---|---|
| `tokens.css` | All CSS custom properties (colors, fonts, spacing, motion). Default palette = pregame (cyan/purple). `body.mode-live` overrides swap in the live palette (burgundy/cyan). |
| `base.css` | Layout primitives (panel, kpi, tab, table, badge, pulse, rec-card, etc.) keyed entirely on tokens. No palette literals. |
| `mode-live.css` | Live-only behavior that can't be expressed via token swaps: background gradient composition, the `.live-dot` pulse animation, active-game row accent. |

Load order is always **tokens -> base -> mode-live**. Each surface either links
the files at runtime (always-on) or inlines them at render time (pregame / live
one-shot HTML files).

## Surfaces

| Surface | HTML | How it gets the CSS |
|---|---|---|
| Pregame | `output/nba_latest.html` | `.render_site_css("pregame")` at `NBAmarket.R:2307` inlines the concatenation of the three files. One-shot file, no external fetches. |
| Live | `output/live_latest.html` | Same splice function with `mode="live"`; the renderer adds `class="mode-live"` to `<body>`. |
| Always-on | `reporting/always_on_site.html` served at `/` | Three `<link rel="stylesheet">` tags pointing at `/assets/theme/*.css`. Files are served from `reporting/theme/` by `nba_build_http_app()` in `R/always_on_site.R`. |

## Contract with Playwright

`tools/playwright/tests/dashboard.spec.ts` is the canonical visual contract. It
asserts the presence of specific selectors - **do not rename these in `base.css`
without also updating the spec file in the same commit.**

Load-bearing selectors (as of Sprint 14):

- `.kpi .k`, `.kpi .v` - KPI label/value (count-up animation target)
- `button.tab[data-panel="..."]` - tab navigation
- `.panel.active` - active tab panel
- `tr.ev-pos`, `tr.row-stale`, `tr.row-warning`, `tr.row-live`, `tr.row-signal` - row state highlights
- `.pulse`, `.live-dot` - live heartbeat indicators
- `#pTeamDist`, `.td-cell`, `.td-heatmap`, `.td-c-ok|warn|fail|insufficient_data` - team-distribution panel (Sprint 13)
- `.rec-card`, `.rec-tier-Aplus|A|B|C|D` - edge-tier visual hierarchy (Sprint 14)
- `.lkg-badge`, `.lkg-badge.visible` - last-known-good age badge (Sprint 14)
- `.cmd-overlay`, `.cmd-box`, `.cmd-input`, `.cmd-list`, `.cmd-item.active` - keyboard command palette (Sprint 14)
- `.sparkline` - probability sparkline in Analytical view (Sprint 14)

## Adding a new dashboard

1. Create the HTML shell in `reporting/` (or wherever it's served from).
2. Import `tokens.css`, `base.css`, and `mode-live.css` in that order.
3. Use **only** `var(--token)` values for colors/fonts/spacing. Do not add new
   palette literals - extend the token set instead.
4. If the new surface needs a palette variant, add a `body.mode-<name>` block
   to `tokens.css` with the overrides, and a corresponding `body.mode-<name>`
   block to `mode-live.css` only for behaviors that can't be token-swapped.
5. If the surface's DOM introduces new selectors Playwright should guard,
   add specs to `tools/playwright/tests/dashboard.spec.ts` and list them
   under "Load-bearing selectors" above.

## Hard rules

- **No Bootstrap, Tailwind, or any framework** - this is a hand-maintained
  three-file system with Playwright-locked selectors.
- **No palette literals in `base.css`** - if you need a new color, add it to
  `tokens.css` first.
- **No inline `<style>` in surface HTML** - either inline via the R splice
  function (pregame/live) or link at runtime (always-on).
