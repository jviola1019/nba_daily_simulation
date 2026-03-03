# Dual-Track Execution Plan (2026-02-28)

## Objective
- Execute both approved next tracks under strict governance:
  1) Team-market remediation via fixed-row A/B + CI gating.
  2) Under-skew remediation for props (points/rebounds priors + stale-line attenuation guard).

## Non-Negotiable Constraints
- Real data only; no synthetic odds/outcomes.
- No publish-threshold relaxation.
- No bypass of `publish_policy.R`.
- Deterministic overwrite-oriented outputs.
- Changes must be test-covered and reproducible.

## Track A: Team Markets (h2h/spreads/totals)

### A1) Root-path changes
- Add market-type-specific controls in team market scoring:
  - max model-market gap by `market_type`
  - shrinkage by `market_type`
- Keep existing global defaults as fallback.

### A2) Fixed-row A/B replay
- Build deterministic same-row replay using resolved team-market rows from latest walk-forward file.
- Compare:
  - baseline: existing published `blended_prob_over`
  - candidate: recomputed probabilities under new market-type controls
- Report Brier, LogLoss, ECE (overall + by market type) and bootstrap CIs for deltas.

### A3) Acceptance
- Candidate must be non-worsening on aggregate LogLoss/Brier (mean delta <= 0).
- Any degradation must be documented as blocker with evidence.

## Track B: Under-Skew (Props)

### B1) Points/rebounds prior control refinement
- Add per-stat uplift controls for low-minute bench prior targets:
  - points uplift weight
  - rebounds uplift weight
- Keep existing global controls for backward compatibility.

### B2) Stale-line attenuation in side-bias profile
- In resolved side-bias profile construction, compute line age from real timestamps.
- Attenuate stale rows via deterministic weight function (instead of hard dropping).
- Keep holdout guard strict (no-worsening constraints).

### B3) Acceptance
- No governance regressions.
- Side-bias adjustments remain guard-gated by holdout non-worsening rules.
- Audit must explicitly show where under-skew is still structural vs where model-side attenuation helped.

## Test + Validation Protocol
- Targeted tests:
  - team-market scoring controls
  - side-bias profile attenuation + per-stat uplift controls
- Full suite:
  - `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
- Runtime + evaluations:
  - `Rscript run_day.R 2026-02-28`
  - `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=player_props --out=output/eval_latest/player_props`
  - `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=team_markets --out=output/eval_latest/team_markets`
  - `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=overall --out=output/eval_latest`
- Audits:
  - `Rscript scripts/audit_team_markets_ab.R`
  - `Rscript scripts/audit_over_under_skew.R`
  - `Rscript scripts/audit_ev_balance.R`

## Deliverables
- `docs/audits/AUDIT_TEAM_MARKETS_AB_2026-02-28.md`
- `docs/audits/AUDIT_UNDER_SKEW_IMPROVEMENTS_2026-02-28.md`
- Updated plan status in `docs/audits/PLAN_PROFESSIONAL_UPDATES_2026-02-28.md`
