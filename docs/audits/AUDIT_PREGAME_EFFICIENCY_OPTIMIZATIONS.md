# Audit: Pregame Efficiency Optimizations

Date: 2026-03-05
Scope: Production-safe runtime reductions without reducing simulation rigor.

## 1) Implemented Optimizations

### A) Runtime stage instrumentation

Added deterministic per-stage timing capture in `run_day.R` (via `R/pregame_line_timing.R` timer helpers):

- persists `results$meta$runtime_stage_timing_sec`
- shows timing sections in logs and Data Quality HTML panel

### B) Duplicate-work reductions

- `R/statistics_report.R`: added `preloaded_logs` path; reuses `results$player_logs` when available.
- `R/postgame_accuracy.R`: added `preloaded_logs` to player/team actual loaders.
- `run_day.R`: passes `preloaded_logs = results$player_logs` into postgame process.
- `R/daily_eval_contract.R`: preloads backtest once and reuses across domains.
- `scripts/evaluate_model.R`: `run_eval(..., backtest_df=...)` support for reuse.

### C) Deterministic late-line repricing

- Two-stage pregame repricing path added (`PREGAME_TWO_STAGE_LINE_REFRESH=TRUE` default).
- Re-fetch lines late and recompute market/devig/EV/stake on stable model outputs.
- Deterministic matching and fail-closed unmatched accounting.

### D) No rigor reduction

- Simulation count stayed at production default (`10,000`) for pregame runs.
- No threshold relaxation; `publish_policy.R` remains sole governance decision path.

## 2) Before/After Runtime Evidence

Representative `2026-03-03` run comparison:

| Mode | Cycle Elapsed | Publish | Notes |
|---|---:|---|---|
| Baseline (authoritative sprint baseline) | 1186.7s | A | Provided in sprint input |
| Session pre-fix high-latency run | 2889.5s | A | Two-stage repricer failure fallback + heavy orchestration latency |
| Session post-fix run | 1026.1s | A | Two-stage repricer succeeded |

Improvement versus authoritative baseline: ~`13.5%` faster (`1186.7s -> 1026.1s`).

## 3) Post-Fix Stage Timing (From `output/full_results_latest.rds`)

`runtime_stage_timing_sec` snapshot:

- `score_games_today_initial=403.68`
- `backtest_archive_refresh_initial=376.92`
- `publish_policy_initial=19.67`
- `daily_eval_refresh=26.74`
- `pregame_two_stage_line_reprice=160.70`
- `render_html_report=13.68`
- `save_full_results_rds=1.05`
- `publish_always_on_snapshot=3.89`
- Internal score breakdown:
  - `score_phase_schedule_load=4.53`
  - `score_phase_props_load=181.02`
  - `score_phase_heavy_context=203.92`
  - `score_phase_team_markets=3.37`
  - `score_phase_prop_side_bias=2.30`
  - `score_phase_simulation_loop=7.13`
  - `score_phase_total=402.27`

## 4) Regression Protection

Added/updated tests covering optimization pathways:

- `tests/testthat/test-daily-eval-contract.R` (single preload reused across domains)
- `tests/testthat/test-statistics-report.R` (preloaded logs path)
- `tests/testthat/test-postgame-accuracy.R` (preloaded logs in postgame loaders)
- `tests/testthat/test-pregame-line-timing.R` (determinism and EV parity)

## 5) Risk And Rollback

- Risk: stale reuse across cycles.
- Mitigation: reuse scoped to run-cycle inputs and deterministic keys.
- Rollback switches available through config/env toggles (`PREGAME_TWO_STAGE_LINE_REFRESH`, `RUN_SLOW_TESTS`, etc.) without code rollback.
