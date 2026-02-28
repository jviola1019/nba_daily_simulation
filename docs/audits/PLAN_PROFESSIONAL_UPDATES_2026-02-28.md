# Professional Upgrade Plan (Post-Audit)

## Goal
- Raise professional reliability and statistical quality while preserving strict governance:
  - no synthetic lines/outcomes
  - no gate-threshold relaxation
  - publish/execution controlled by `publish_policy.R`
  - deterministic overwrite-oriented outputs

## Phase 1 (Immediate, 1-2 sprints)

1. Ingestion key alignment hardening (P1)
- Objective: remove ID fallback warnings and reduce cross-source mismatch risk.
- Design: add deterministic event-key reconciliation layer (`schedule_event_id`, normalized teams, commence bucket) and traceable match-reason columns.
- Statistical advantage: lowers silent row loss and improves coverage integrity.
- Validation: zero `Prop source IDs not aligned...` warnings on stable fixtures; new tests for join-key collision and false-match rejection.

2. Team-market quality recovery (P1)
- Objective: close Brier/LogLoss gap vs market in `team_markets`.
- Design: domain-specific feature and calibration audit for `h2h/spreads/totals`; keep published-probability semantics strict (`blended_prob_over` primary for team eval).
- Statistical advantage: expected reduction in team-market Brier and LogLoss from current `+0.0114` / `+0.0274` deltas vs market.
- Validation: resolved-only replay on fixed row set with paired bootstrap + Wilcoxon; require non-worsening confidence intervals before release.

3. Evaluation artifact contract unification (P2)
- Objective: eliminate ambiguity between `eval_latest.json` run-day window and explicit CLI windows.
- Design: write `eval_latest.json` via shared evaluator entrypoint with explicit `mode=run_day|manual` and per-domain window stamps.
- Statistical advantage: prevents stale-window misinterpretation in ops decisions.
- Validation: DOM + JSON tests assert same domain/window in HTML metadata and machine-readable stamp.

4. Output hygiene partitioning (P2)
- Objective: reduce `output/` operational noise without deleting governed latest artifacts.
- Design: move ad-hoc analytics under `output/audits/` + bounded retention (`N` latest per audit family).
- Statistical advantage: faster operator inspection, lower accidental artifact confusion.
- Validation: no-file-growth tests extended to audit families; overwrite defaults preserved.

## Phase 2 (Quality Lift, 2-4 sprints)

1. Side-skew control framework for props (P1)
- Objective: address persistent under-heavy positive-EV concentration while preserving true edge.
- Design: resolved-only rolling monitor with per-stat guardrails:
  - side share drift z-score
  - stale/fresh split attribution
  - per-stat non-worsening gate for side-adjustment transforms
- Statistical advantage: stabilize side distribution without sacrificing points-side uplift gains.
- Validation: A/B exact-row replays; require non-worsening LogLoss and Brier per stat and no integrity regression.

2. Calibration modernization under strict gates (P1)
- Objective: improve compressed slopes (notably points/rebounds blended slope < 0.75 in audit).
- Design: compare existing calibrator to alternatives already supported in code path; select by deterministic walk-forward objective and shift guards.
- Statistical advantage: better reliability (slope/intercept, ECE) and less over-compression.
- Validation: holdout-only acceptance with fixed seed and explicit CI reporting.

3. Team-market sample and source transparency panel expansion (P1)
- Objective: keep low-`n` uncertainty explicit and actionable.
- Design: add domain panel with market-type/source/book/coverage splits plus blocker severity.
- Statistical advantage: reduces false confidence from thin sample windows.
- Validation: panel counts reconcile exactly to resolved dataset and evaluation rows.

## Phase 3 (Production Hardening, 3-6 sprints)

1. Live active-game parity testing pack (P1)
- Objective: validate live simulation quality on true in-progress windows.
- Design: capture deterministic live snapshots (scoreboard + odds + boxscore timestamps), replay through live scorer, compare projection error calibration.
- Statistical advantage: measurable live precision instead of no-live-slate smoke-only confidence.
- Validation: replay harness with per-minute MAE/Brier tracking and parity pass criteria.

2. Provider redundancy for no-paid-key mode (P1)
- Objective: improve resilience when paid APIs unavailable.
- Design: formalize scraping merge precedence and health scoring across BettingPros/ESPN/other allowed public endpoints.
- Statistical advantage: better continuity and lower stale odds probability.
- Validation: source-failover integration tests with deterministic fixture playback.

3. Continuous quality scorecard (P2)
- Objective: one-page daily SRE+Quant status.
- Design: daily generated scorecard from eval + audits:
  - core metrics
  - stale/fresh deltas
  - side-balance
  - governance state
  - blocker list
- Statistical advantage: faster regression detection and release gating.
- Validation: scorecard generated every run, with schema-locked tests.

## Acceptance Gates for Plan Completion
- Player props maintain non-worsening Brier/LogLoss vs current baseline on resolved-only replays.
- Team markets show directional improvement toward market benchmark with CI-supported gains.
- Live loop validated on true in-progress snapshots with parity-compliant data.
- No governance regressions and no threshold relaxations.
- All new behavior covered by deterministic tests and documented runbook updates.

