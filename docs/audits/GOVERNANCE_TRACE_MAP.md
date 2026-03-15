# Governance Trace Map

Date: 2026-03-06
Repo: `C:\Users\jviol\Downloads\nba`

## 1) Entry Points, Scope, And Policy Authority

- Pregame entry: `run_day.R` -> `run_one_cycle(...)`
- Live entry: `scripts/run_live_loop.R` -> `.run_once(...)`
- Core scorer: `NBAsimulation.R` -> `score_games_today(...)`
- Policy authority: `R/publish_policy.R` -> `evaluate_publish_policy(...)`
- Pregame render: `NBAmarket.R` -> `render_nba_latest_html(...)`
- Live render: `NBAmarket.R` -> `render_live_latest_html(...)`

State `A/B/C` and execution/staking enablement are policy-owned only (`evaluate_publish_policy(...)`). No renderer or loop code bypasses policy.

## 2) Coverage Computation (Definition And Stage)

Coverage is computed in `R/publish_policy.R` from normalized in-memory result tables:

- `.pp_collect_player_props(results)`
- `.pp_collect_team_markets(results)`
- `.pp_calc_game_market_coverage(schedule, player_props, team_markets, ...)`

Per-game fields:

- `required_complete`
- `has_primary_book`
- `has_benchmark_book`
- `missing_markets`

Gate metrics:

- `coverage_pct = mean(required_complete)`
- `benchmark_pct = mean(has_benchmark_book)`

Compared to `PUBLISH_REQUIRED_GAME_COVERAGE_PCT` (small-slate adaptive minimum remains policy-controlled and deterministic).

### Numerator / Denominator

- Denominator: non-live scheduled games (`.pp_schedule_is_live(...)` excluded).
- Numerator: games where `required_complete == TRUE`.
- `required_complete` requires required market presence and primary-book availability.

This is per-game completeness, not per-row prop completeness.

## 3) Book Normalization And Domain Inputs

Book labels are normalized via `R/publish_policy.R::.pp_norm_book(...)` before coverage and benchmark checks. Normalization is shared across props/team tables and used identically in pregame/live policy.

## 4) Live vs Pregame Data Scope Separation

- Pregame run path uses non-live schedule context.
- Live loop forces `only_live_games=TRUE` in `score_games_today(...)`.
- Live/pregame exclusion is independently protected by tests:
  - `tests/testthat/test-live-nonlive-separation.R`
  - `tests/testthat/test-pregame-live-parity.R`
  - `tests/testthat/test-live-loop.R`

## 5) Compatibility Governance Flow (New)

Compatibility engine: `R/market_compatibility.R::compute_market_compatibility(...)`.

Invocation point: inside `evaluate_publish_policy(...)` for both scopes:

- `policy_scope="pregame"` (from `run_day.R`)
- `policy_scope="live"` (from `scripts/run_live_loop.R`)

Output payload mapped into policy and results:

- `compatibility_rows`
- `compatibility_summary`
- `compatibility_report$game_metrics`
- `compatibility_report$side_mix_metrics`
- `compatibility_report$baseline_stats`

Hard vs advisory policy routing:

- Hard contradictions (`severity=critical`, `status=fail`) are appended to `structural_reasons` and can force state `C`.
- Statistical drift rows (`status=advisory`, warning/severe) are added to advisory/DQ warnings and do not force `B/C`.

## 6) Live State-B Root Cause And Fix (Backtest Meta)

Observed root cause (from `output/live_loop_latest.log` baseline):

- `publish_state=B`
- `execution_gate_reasons=Backtest rows too low (0 < 50) | Backtest resolved outcomes too low (0 < 25)`

Cause: live loop previously passed zeroed `backtest_meta` into policy.

Fix: `scripts/run_live_loop.R` now uses:

- `.latest_walk_forward_file(...)`
- `.live_latest_backtest_meta(...)`

and passes real latest walk-forward metadata into `evaluate_publish_policy(..., policy_scope="live")`.

Fail-closed behavior is preserved: if no real walk-forward exists, policy still receives explicit low-data metadata and can remain `B`.

## 7) Live Domain-Decoupling Policy (New)

In `R/publish_policy.R`, when `policy_scope="live"` and `LIVE_POLICY_DECOUPLE_DOMAINS=TRUE`:

- shared structural checks are evaluated first;
- player/team execution gates are evaluated separately;
- output fields:
  - `execution_enabled_player_props`
  - `execution_enabled_team_markets`
  - `domain_states` (`player_props`, `team_markets`, `overall`)
  - domain-specific gate reasons

Overall live state rule:

- `C` if structural failure exists.
- `A` if at least one domain is executable and no structural failure.
- `B` if no domain executable (without structural failure).

## 8) Team-Market Degradation Handling

`evaluate_publish_policy(...)` computes `team_health <- .pp_team_market_health(...)`.

If primary team feed degrades (for example 401), `team_market_domain_disabled=TRUE` may be set and reflected in team-domain gate reasons. With live domain decoupling enabled, team-domain degradation does not automatically disable player-prop execution if player gates pass.

## 9) Duplicate Work Inventory (Runtime Risk Anchors)

Primary call sites addressed in this sprint:

- `R/statistics_report.R`: optional preloaded player logs to avoid repeated loads.
- `R/postgame_accuracy.R`: optional preloaded logs in player/team actual loaders.
- `R/daily_eval_contract.R` + `scripts/evaluate_model.R`: reusable preloaded backtest frame across domain runs.

## 10) Policy Outputs Propagated To Rendering

Pregame and live renderers consume policy fields from `results$publish_policy` and mirrored `results$meta`:

- overall state and execution flags
- per-domain execution flags/states
- compatibility summary/report tables
- governance blockers/advisories

Renderer is display-only; policy semantics remain unchanged.
