# Professional Remediation Plan (Post Verification)

## Rules Lock (Non-Negotiable)
- [x] Real data only (no synthetic odds/outcomes).
- [x] No governance-threshold relaxation.
- [x] Publish state driven only by `publish_policy.R`.
- [x] Deterministic overwrite-oriented artifacts.
- [x] Execution/staking fail-closed when state is not `A`.

## Baseline After Verification
- [x] Execution/staking disablement root cause diagnosed and fixed (in-progress rows removed from market-coverage denominator).
- [x] Current active run returns `A` with execution/staking enabled.
- [x] Full test suite passes.
- [x] Domain evaluations refreshed for `2026-02-19..2026-02-28`.

## Sprint Checklist

### P0 Governance + Pipeline Integrity
- [x] Coverage gate denominator aligned to pregame-only games.
- [x] Regression test added for in-progress exclusion.
- [ ] Remove recurring non-fatal source-ID fallback warnings by hardening event matching (game_id + normalized teams + start-time tolerance).
  - Acceptance: no `Prop source IDs not aligned...` warnings on stable fixtures.

### P1 Team Markets (Primary Quant Gap)
- [ ] Deepen team-market feature/cali review by market type (`h2h`, `spreads`, `totals`) on fixed resolved row sets.
  - Current baseline: model lags market on `h2h/spreads`, beats on `totals`; aggregate still behind market.
- [ ] Add market-type-specific calibration diagnostics to release gate report.
  - Acceptance: non-worsening aggregate deltas and improved `h2h/spreads` logloss CI vs current baseline.
- [ ] Add source-quality split in evaluation (`espn fallback` vs primary where available).
  - Acceptance: explicit blocker when sample is fallback-heavy.

### P1 Under-Skew / Side-Balance
- [ ] Run controlled exact-row A/B on points/rebounds raw-rate priors (low-minute bench buckets) with current allocator fixed.
  - Acceptance: no worsening of Brier/LogLoss per stat; reduced under/over +EV imbalance where feasible.
- [ ] Add stale-line attenuation guard for pregame recommendation ranking only (no probability fabrication).
  - Acceptance: under-skew reduces in stale buckets; fresh-line performance not degraded.
- [ ] Keep side-shift guard strict per stat (apply only when holdout delta is non-worsening).
  - Acceptance: guard blocks rebounds regressions while preserving points gains.

### P1 Live vs Pregame Separation + Performance
- [ ] Reconfirm `run_live_loop` path is lightweight-only and does not trigger heavy daily evaluation/backtest code.
- [ ] Instrument cycle-time breakdown (fetch/normalize/score/render) and enforce target budget for non-live fast-exit.
  - Acceptance: deterministic logs with cycle duration and data-age metrics each run.

### P2 Output/Docs Hygiene
- [ ] Consolidate ad-hoc audit outputs under a bounded `output/audits/` retention policy.
- [ ] Keep runbooks concise: one daily main-site command, one live-loop command, one verification command set.

## Validation Protocol for Closing This Sprint
- [x] `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
- [x] `Rscript run_day.R 2026-02-28`
- [x] `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=player_props --out=output/eval_latest/player_props`
- [x] `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=team_markets --out=output/eval_latest/team_markets`
- [x] `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=overall --out=output/eval_latest`
- [x] `Rscript scripts/audit_ev_balance.R`
- [x] `Rscript scripts/audit_over_under_skew.R`
- [x] DOM check on `output/nba_latest.html`: publish/execution/staking coherence, no raw schema leakage, no duplicate headers.

## Exit Criteria
- [ ] Team-market aggregate no longer materially trails market on resolved window (or blocker documented with evidence and source limitations).
- [ ] Under-skew diagnostics show controlled, explained imbalance with no hidden pipeline defect.
- [ ] Execution/staking remain policy-truthful (`A` only) across current active run.
