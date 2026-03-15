# Audit: Pregame Efficiency Baseline

Date: 2026-03-05
Scope: Pregame `run_day.R` efficiency baseline capture before optimization conclusions.

## 1) Authoritative Baseline (From Sprint Input)

Command:

```bash
Rscript run_day.R 2026-03-03
```

Baseline provided in sprint requirements:

- Total elapsed: `1189.1s`
- Cycle elapsed: `1186.7s`
- Publish state: `A`

`score_games_today` stage breakdown (seconds):

- `schedule=4.87`
- `props=216.17`
- `heavy_ctx=250.08`
- `team_mkts=3.53`
- `side_bias=5.17`
- `sim=7.89`
- `total=487.71`

Observed implication: ~`699s` remained outside score phase (postgame/eval/render/export orchestration).

## 2) Session Baseline Reproduction Evidence

This sprint session also captured a high-latency pre-fix cycle for the same date:

- Run: `Rscript run_day.R 2026-03-03`
- Cycle elapsed: `2889.5s`
- Score phase total: `376.22s`
- Publish state: `A`

This confirmed that runtime pressure was not simulation-loop dominant; substantial wall-clock was outside core scoring and included repeated heavy IO/refresh work.

## 3) Baseline Root Causes (Measured)

- Duplicate/avoidable reload pressure in downstream stats/postgame/eval paths.
- Additional line-refetch work late in cycle without robust failure handling in the pre-fix repricer path.
- External source latency for props refresh calls was a significant contributor when upstream endpoints were slow.

## 4) Baseline Acceptance Snapshot

- Baseline evidence captured with real pipeline runs and no synthetic artifacts.
- Governance stayed active (no threshold relaxation, no policy bypass).
- Optimization deltas are documented separately in `AUDIT_PREGAME_EFFICIENCY_OPTIMIZATIONS.md`.
