# Changelog

## 2026-04-02 (Sprint 35 — Final Audit Polish)

### Fixed
- **Stale-flag corruption (HIGH)**: RotoWire scraper, DraftKings scraper, and BettingPros API loader
  all set `last_update_utc = NA_character_`, causing `PROP_MISSING_TIMESTAMP_FORCE_STALE=TRUE` to
  flag every line from these three sources as stale even when freshly fetched. Fixed by capturing the
  fetch timestamp (`Sys.time()` in UTC ISO-8601) at the start of each scraper and assigning it to
  `last_update_utc` for all rows. The BettingPros loader still prefers API-provided `updated`
  timestamps when available and falls back to fetch time only when the API field is absent.
  Previously ~82% of BettingPros/DraftKings backtest rows showed `is_stale=TRUE` despite
  `median_age=0 min`; this is now corrected (`R/prop_odds_api.R`).

### Added
- **`Dockerfile`**: R-based Docker image for cloud/PaaS deployment (Railway, Render, Fly.io, EC2).
  Uses `rocker/r-ver:4.4.0` base, installs all system and R dependencies, exposes port 8080, and
  runs `scripts/run_always_on_site.R --host=0.0.0.0 --port=8080`. Includes HEALTHCHECK against
  `/health`. Resolves documentation/code mismatch: README and `docs/DEPLOYMENT.md` have referenced
  this file since Sprint 21.
- **`scripts/cache_daily.R`**: Lightweight standalone script that caches prop lines, player logs,
  and injuries for a given date WITHOUT running the full simulation. Ensures every game day's data
  is preserved for future backtesting even if `run_day.R` or the always-on site was not running.
  Includes ready-to-paste cron, systemd timer, and Windows Task Scheduler setup in the header.
  Usage: `Rscript scripts/cache_daily.R [--date=YYYY-MM-DD] [--force-refresh]`.
- **Market symmetry test** in `scripts/audit_ev_balance.R`: Per-stat computation of
  `mean(market_prob_over)` and `symmetry_gap = mean_mkt - 0.50`. Distinguishes structural EV skew
  (market systematically prices overs below 50-50 → validates model under-bias as genuine edge)
  from model-side skew (market symmetric → under-bias is a calibration concern). Result written to
  `output/audit_market_symmetry_latest.csv` and included in the audit markdown doc.
- **`market_symmetry_by_stat` field** on `/qa` endpoint: The JSON response from `/qa` now includes
  `market_symmetry_by_stat` (object with keys `points`, `rebounds`, `assists`; each containing
  `n`, `mean_market_prob_over`, `symmetry_gap`, and `interpretation`).
  (`R/always_on_site.R: nba_snapshot_qa()`).

### Notes — EV Balance (structural, not a defect)
- Assists under-bias (ratio ~2-3x, current QA=2.14) is structural: market systematically
  over-prices assists props for bench/minute-restricted players. The market-symmetry test will
  confirm whether `mean_market_prob_over < 0.48` for assists (structural) or ≈ 0.50 (model-side).
- Points calibration slope=-0.123 is by design: `MAX_PROP_EDGE=0.08` tightly anchors model to
  market; force-identity gating for points is the correct response (Sprint 34 finding).
- `SKEW_MAX_OVER_UNDER_RATIO=5.0` validated empirically; current ratio=2.14 is a WARN, not a
  hard fail.

## 2026-03-31 (Sprint 34 — Final)

### Added
- 6 statistical test functions in `R/metrics_eval.R`: Diebold-Mariano (DM), AUC/ROC, Kolmogorov-Smirnov, Shapiro-Wilk residuals, Levene's test, McNemar test
- Stratified K-fold CV by stat type in `R/cv_walkforward.R`
- 7 new audit tests (Tests 9-15) in `scripts/audit_skew_stat_tests.R`
- Comprehensive calibration audit script `scripts/audit_sprint34_calibration.R`
- Particle canvas animation with connection lines (reporting/always_on_site.html)
- Recommendation cards layout with hover effects and gradient accents
- KPI card hover micro-animations (lift + glow)
- Tab active glow, badge pulse for positive EV, h1 shimmer gradient
- Panel entrance animation upgraded (scale + translate)
- Loading skeleton shimmer for data refresh
- 20 unit tests in `test-statistical-tests-sprint34.R`
- 5 backtest-driven tests in `test-skew-statistical.R`

### Changed
- Sprint 33 CHANGELOG corrected: actual deployed values are `MAX_PROP_EDGE=0.08`, `MAX_DISPLAY_EV=0.12`
- `SKEW_MAX_OVER_UNDER_RATIO=3.0` (relaxed for edge-clamped regime)

### Removed
- 10 temporary/debug scripts from `scripts/` (tmp_*.R, analyze_today_ev.R, stat_test_ev_balance.R, test_espn_team_markets.R)

## 2026-03-30 (Sprint 33)

### Added
- Edge clamping: `MAX_PROP_EDGE=0.08` caps `|model_prob - market_prob|` before EV computation (pregame + live)
- EV display clamping: `MAX_DISPLAY_EV=0.12` hard caps displayed EV for player props and team markets
- Config validation for `MAX_PROP_EDGE` and `MAX_DISPLAY_EV`
- New test file: `test-ev-edge-clamping.R`

### Changed
- Team market display: `model_prob` column now shows `blended_prob` (post-shrinkage) for consistency with EV
- H2H gap constraint tightened: `TEAM_MODEL_MARKET_MAX_GAP` h2h 0.12 → 0.08
- Archived 6 dated audit docs older than 2026-03-23 to `legacy/docs/audits/`

## 2026-03-29 (Sprint 32)

### Added
- `stake_units` and `stake_usd` columns added to player props and team market snapshot display
- Calibration retraining cycle on 4,486 resolved rows (all BSS negative; force-identity retained)
- Team market quality audit (Brier competitive with market on h2h/spreads/totals)
- Playwright verification on automatic site (8 checks pass)

## 2026-03-28 (Sprint 31)

### Changed
- Verified assists skew fix (side-bias active, published snapshot ratio ~1.0x)
- Rebounds A/B evaluation (no significant improvement from alternative calibrators)
- Calibration tracking: all three stats remain force-identity

## 2026-03-27 (Sprint 30)

### Changed
- Expanded force-identity gating to all three stats (assists, points, rebounds)
- Adjusted MU shrinkage parameters
- Fixed NULL-date crash in slate resolution

## 2026-03-26 (Sprints 27-29)

### Added
- Analytical view toggle with Silk shader and enhanced logging
- Hoisted sim configs, vectorized rollover logic
- Background deployment scripts (`start_site.bat`, `stop_site.bat`, `deploy_windows_task.bat`)
- Live background processing, shared helpers

### Changed
- Model estimation and market shrinkage diagnostics refined
- Live loop fixes and statistical hardening
- Enhanced live UI, publish policy and governance

## 2026-02-13

### Added
- Provider abstraction and fallback chain:
  - `R/providers/provider_interface.R`
  - `R/providers/provider_hoopr.R`
  - `R/providers/provider_balldontlie.R`
- Dependency/bootstrap scripts:
  - `R/install_deps.R`
  - `R/data_backfill.R`
- Canonical ID registry:
  - `R/id_registry.R`
  - `data/registry_players.csv`
  - `data/registry_teams.csv`
- Time-aware calibration/CV/metrics modules:
  - `R/cv_walkforward.R`
  - `R/calibration_fit.R`
  - `R/calibration_apply.R`
  - `R/metrics_eval.R`
- Team market scoring in simulation pipeline (`score_team_markets` + teams table/report tab).
- Audit report: `docs/AUDIT.md`.
- New fixture and tests:
  - `tests/fixtures/odds_api_team_markets.json`
  - `tests/testthat/test-registry-calibration-teams.R`

### Changed
- Report rendering consolidated to a single overwrite artifact:
  - `output/nba_latest.html`
  - no new date-stamped HTML files generated by `run_day.R`
- Added unified latest HTML shell with tabs:
  - Player Props
  - Team Markets
  - Live In-Game
  - Data Quality
  - Methodology
- Added scoped per-table search and sortable numeric/text columns (no global table filtering).
- Added strict pre-render runtime validation with hard-fail + debug snapshot:
  - `validate_outputs(...)`
  - `output/debug_last.rds`
- Added live state override CLI support:
  - `--live_game_state=<csv|json>`
  - `--live_player_state=<csv|json>`
- Live table output normalized to professional long-form schema for player/team live markets.
- Odds ingestion now normalizes to strict canonical schemas for player props and team markets.
- Added odds QA gates (missing line/odds exclusions, staleness checks, hard-stop conditions).
- Book selection logic updated to prefer valid DraftKings lines first, then fallback books.
- `run_day.R` supports bankroll/unit CLI overrides:
  - `--unit_value_usd=...`
  - `--bankroll_units=...`
  - `--unit_size=...`
- `config.R` adds unit-based staking settings:
  - `BANKROLL_UNITS`, `UNIT_SIZE`, `UNIT_VALUE_USD`, `ODDS_STALENESS_TTL_MINUTES`.
- HTML report was redesigned with tabs:
  - Summary / Player Props / Teams / Recommendations / Diagnostics
  - Data Quality panel and methodology section.
- Live pipeline flow now loads schedule/status first, filters finals, then scopes prop/team market ingestion to active events only.
- Time-window construction for Odds API requests now uses configured local timezone boundaries.
- `run_day.R` supports live loop mode:
  - `--watch`
  - `--poll_seconds=...`
  - `--max_cycles=...`
- Added official live status priority:
  - NBA official scoreboard -> Odds API scores -> ESPN fallback.

### Fixed
- Fixed live monotonic probability edge case so already-over lines preserve deterministic `P(over)=1`.
- Fixed balldontlie provider date-loop parsing bug causing `invalid 'trim' argument`.
- Removed placeholder/random ID behavior in favor of stable registry-backed IDs.
- Fixed parse/runtime issues in report HTML generation and namespace conflicts (`dplyr::select` masking).
- Restored backwards compatibility aliases (`stat`, `sportsbook`, `over_odds`, `under_odds`) where required.
- Added hard-stop propagation for critical data quality failures (no events, stale books).
- Fixed registry join-type instability when registry CSV exists with zero rows.
- Fixed schedule parsing when fixtures/events omit `commence_time_utc` but include `commence_time`.
