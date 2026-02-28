# Repo File Inventory

Date: 2026-02-28

## Scope

- Inventory reflects the current repository tree.
- Active operator docs were compacted to reduce duplication.
- Legacy/archived documentation moved under `legacy/docs/`.

## Production Entry Points

- `run_day.R`
  - governed daily pipeline
  - writes `output/nba_latest.html` and daily evaluation artifacts
- `scripts/run_live_loop.R`
  - lightweight live-only loop
  - writes `output/live_latest.html`
- `scripts/run_always_on_site.R`
  - optional HTTP snapshot server
- `scripts/evaluate_model.R`
  - explicit evaluation CLI
- `scripts/postgame_accuracy.R`
  - explicit postgame accuracy CLI

## Core Runtime Modules

- `NBAsimulation.R` (simulation/scoring, live game-state simulation)
- `NBAmarket.R` (HTML rendering, parity gate, live/projection panels)
- `NBAmetrics.R` (EV, devig, staking/shrinkage math)
- `R/postgame_accuracy.R` (resolved/cumulative accuracy)
- `R/daily_eval_contract.R` (daily evaluation freshness stamp / `eval_latest.json`)
- `R/publish_policy.R` (publish state / execution gating)
- `R/prop_odds_api.R` (live/team/prop source adapters and fallbacks)

## Active Documentation (Operator Path)

- `README.md`
- `docs/DEPLOYMENT.md`
- `docs/POSTGAME_ACCURACY.md`
- `docs/DATA_SOURCES.md`
- `docs/DATA_INTEGRITY_SPEC.md`
- `docs/EVALUATION_METHODS.md`
- `docs/MATH_QA_SPEC.md`
- `docs/OPS_REPRO_SPEC.md`
- `docs/UI_OUTPUT_STANDARDS.md`
- `docs/UI_UX_SPEC.md`
- `docs/audits/` (audit trail and sprint artifacts)

## Legacy / Quarantined Documentation

Moved to `legacy/docs/` in this pass:

- `legacy/docs/ARCHITECTURE_ALWAYS_ON.md`
- `legacy/docs/RUNBOOK.md`
- `legacy/docs/RUNBOOK_ALWAYS_ON.md`
- `legacy/docs/RUNBOOK_SITE.md`

Reason:

- reduced duplicate runbook paths and stale references
- retained historical context without impacting active operator flow

## Legacy / Quarantined Scripts

Diagnostics remain quarantined under `legacy/scripts/diagnostics/` and are not part of production entrypoints.

## Determinism and Artifact Hygiene Checks

- Latest outputs are overwrite-only by default (`output/*_latest*` and `output/eval_latest/*`).
- Live loop log is overwrite-only: `output/live_loop_latest.log`.
- No `.tmp_*` accumulation detected in this pass.
