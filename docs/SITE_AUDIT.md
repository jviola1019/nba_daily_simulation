# SITE AUDIT: `output/nba_latest.html` TO ALWAYS-ON WEBSITE

Audit date: `2026-02-18`  
Baseline artifact: `output/nba_latest.html` (single-line unified HTML)

## Scope
- UI correctness and readability
- Mathematical/data integrity display coherence
- Governance-safe publish behavior in site surface
- Runtime artifact hygiene (no unbounded file growth)

## Confirmed Defects In Baseline
1. **Odds sign formatting defect (high)**
- Evidence in baseline HTML contained rows like:
  - `data-sort="625">625</td>`
  - `data-sort="260">260</td>`
  - `data-sort="150">150</td>`
- Impact: positive American odds displayed without `+`, reducing trust in implied probability and EV interpretation.

2. **Freshness coherence defect (high)**
- Evidence in baseline HTML contained rows with:
  - empty `Updated (UTC)` cell
  - `Stale?` displayed as `FALSE`
- Impact: non-auditable freshness and stale-state contradiction.

3. **Header rendering defect (`NA` column names) (high)**
- Evidence in baseline HTML had repeated:
  - `<th ...>NA</th>`
- Impact: schema readability and analyst confidence degraded.

4. **Live panel empty-state defect (medium)**
- Evidence in baseline HTML showed generic message:
  - `No rows available for Live Simulation Outputs...`
- Impact: no explicit live detection context and no next-tip transparency.

5. **ID leakage risk path (medium)**
- The display pipeline removed core ID columns but did not enforce generalized ID-like field sanitization across all display text paths.
- Impact: latent risk of event/game/player IDs leaking in visible fields during schema drift.

## Source-Level Root Causes
1. `NBAmarket.R:.render_df_table_html`
- Numeric rendering did not apply American-odds display rules for positive values.

2. `NBAmarket.R:normalize_player_display` and team/live table builders
- Missing `last_update_utc` defaulted to non-stale (`FALSE`) instead of forcing stale on unparseable/missing timestamp.

3. `NBAmarket.R:.render_df_table_html`
- Header label resolution used a named-vector lookup pattern that returned `NA` for unknown columns.

4. `NBAmarket.R:render_nba_latest_html`
- Live panel used generic empty renderer output with no schedule-aware message.

## Implemented Fixes
1. **Signed American odds rendering**
- Added explicit odds-column detection and `+` prefix formatting for positive odds.
- Verified post-fix in output:
  - `data-sort="625">+625</td>` now present.

2. **Freshness coherence enforcement**
- Added staleness coherence helper:
  - if `is_stale == FALSE`, `last_update_utc` must be parseable
  - otherwise row is forced stale.
- Applied across player/team/live display paths.

3. **Header fallback correctness**
- Added robust display-name resolver and invalid-column fallback (`column_n`) to prevent `NA` headers.
- Verified post-fix: `NA` header count is zero.

4. **Live empty-state upgrade**
- Added schedule-aware live message:
  - `No live games detected. Next starts: ...`
- Verified in live panel output.

5. **Generalized display sanitization**
- Added ID-like text/token sanitization in rendered string cells and expanded ID-column stripping logic.

## Always-On Website Refactor (Implemented)
- Added snapshot runtime + QA gate: `R/always_on_site.R`
- Added server launcher: `scripts/run_always_on_site.R`
- Added live HTML shell: `reporting/always_on_site.html`
- Added endpoints:
  - `/meta`
  - `/recs`
  - `/props`
  - `/teams`
  - `/live`
  - `/qa`
  - `/health`
  - `/refresh`

## QA Publish Gate Behavior
- QA checks run before publishing latest snapshot.
- If QA fails:
  - `latest_snapshot.*` is **not overwritten**
  - last-known-good snapshot remains served
  - `latest_qa.*` is updated with failure details.

## Artifact Hygiene
- Default behavior overwrites:
  - `output/latest_snapshot.json`
  - `output/latest_snapshot.rds`
  - `output/latest_qa.json`
  - `output/latest_qa.rds`
- History creation is opt-in only:
  - `KEEP_HISTORY=TRUE`
  - retention enforced by `HISTORY_RETENTION`.
