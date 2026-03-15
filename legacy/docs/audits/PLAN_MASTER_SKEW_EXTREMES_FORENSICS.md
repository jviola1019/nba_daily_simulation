# Master Plan: Skew/Extremes Forensic Sprint

Date: 2026-03-06  
Owner: Quant Engineering / Production QA  
Mode: Forensic-first, test-driven, governance-safe

## 1) Objective

Eliminate recurring:

1. Player-prop under-skew drift across reruns.
2. Team-market probability collapse toward 0/1.

Without synthetic data, threshold relaxation, or policy bypasses.

## 2) Locked Invariants

- No fabricated lines/outcomes.
- `publish_policy.R` is sole A/B/C authority.
- Published probabilities and EV/stake must remain coherent and finite.
- HTML/state badges must reflect policy exactly.
- Same-input reruns must be deterministic within defined tolerance.

## 3) Agent Execution Order (Locked)

1. Agent 1: repo duplication/dead-path forensics.
2. Agent 2: governance/policy truth map.
3. Agent 7: rerun-state and cache determinism audit.
4. Agent 6: source/refresh/mapping integrity audit.
5. Agent 3: prop under-skew forensic trace.
6. Agent 4: team-market 0/1 extremes forensic trace.
7. Agent 5: statistical significance suite.
8. Agent 8: regression/CI hardening.
9. Agent 9: docs cleanup and semantic contracts.
10. Approve implementation backlog (no hand tuning before this point).

## 4) Prioritized Backlog

P0:

- Probability lineage contract mismatch between scorer/eval/HTML.
- Duplicate transform application (side-bias, shrink, calibration).
- Source-side asymmetry creating under-heavy actionable rows.
- Team-market transform path producing unstable tails.
- Rerun drift from stale cache/artifact reuse.

P1:

- Domain aggregation and policy truth mismatches.
- Live/pregame contamination in edge paths.
- Evaluation using non-published probabilities in any headline path.

P2:

- Dead/deprecated probability columns still consumed.
- Doc drift and missing operational runbooks.
- Missing 24/7 drift alarms and cache-health telemetry.

## 5) Risk Matrix

| Risk | Likelihood | Impact | Detection |
|---|---|---|---|
| Duplicate transform application | High | High | per-step lineage + applied-once tests |
| Under-side source asymmetry | High | High | side-availability diagnostics by source/book |
| Team fallback semantic mismatch | Medium | High | tail quantiles by source + calibration diagnostics |
| Cache/artifact stale reuse | High | High | repeated-run hash and provenance checks |
| Calibration/side-bias interaction instability | Medium | High | blocked CV + side calibration tests |
| Governance domain aggregation mismatch | Medium | Medium | policy truth-table and renderer parity tests |

## 6) Deliverables

- `PLAN_REPO_FORENSICS.md`
- `PLAN_GOVERNANCE_A_STATE_VERIFICATION.md`
- `PLAN_PROP_UNDER_SKEW_FORENSICS.md`
- `PLAN_TEAM_MARKET_EXTREMES_FORENSICS.md`
- `PLAN_STATISTICAL_VALIDATION_SUITE.md`
- `PLAN_SOURCE_INTEGRITY_AND_REFRESH.md`
- `PLAN_RERUN_STATE_AND_REPRODUCIBILITY.md`
- `PLAN_REGRESSION_SUITE.md`
- `PLAN_REPO_CLEANUP_AND_DOCS.md`

## 7) Acceptance Criteria For Implementation Sprint

- Root causes identified with reproducible evidence and corrected at source.
- Props/team/live use coherent published-probability semantics.
- No forced balancing or cosmetic clamping.
- Reruns do not reintroduce drift.
- Policy remains truthful; State A only when gates genuinely pass.
- Full suite passes with only documented skips/warnings.

