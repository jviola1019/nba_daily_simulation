# AUDIT: Retraining Unblock + Feed Health + Governance

## 1) Root Cause Analysis (why span was 2 days)

### Baseline facts (before patch)
- Cached history existed:
  - `run_logs/backfill_log.csv`: successful backfill attempts recorded.
  - `artifacts/snapshot_rebuild_summary_latest.csv`: coverage from `2026-01-04` through `2026-02-16`.
  - `data/snapshots`: 43 snapshot files (`2026-01-04` to `2026-02-19`).
- Yet latest backtest file was `backtest/results/walk_forward_2026-02-11_2026-02-12.csv` with:
  - `rows=92`, `resolved_non_push=64`, `resolved_span_days=2`.

### Data-lineage failure points
`snapshot props -> backtest row extraction -> actual outcome resolution -> publish governance`

1. Snapshot extraction was effectively over-pruning historical rows.
   - Strict benchmark selection logic dropped many rows when benchmark book was absent in a group.
2. Historical matching was not robust enough for archival data variance.
   - Missing/variant identifiers across history: `game_id`, `player_id`, team abbreviations, and name variants.
3. Governance treated span-insufficiency skips as accumulating toward hard-fail without explicit span-recovery reset.
4. Team market provider `401` failures were treated as domain-wide criticality instead of scoped degradation.

## 2) Matching / Leakage Risk Assessment

### Implemented matching order (auditable)
1. Exact `game_id + player_id + stat` (`match_reason=game_id`).
2. `date + normalized matchup + normalized player (+ team when present)` (`match_reason=date_team_player`).
3. `date±1` rollover (`match_reason=rollover_date_team_player`) only when midnight ET rollover is confirmed via `commence_time_utc`.

### Leakage controls
- Matching uses only pregame-identifiable keys (date, matchup, player normalization, ids).
- Outcome labels use postgame box score stats (`points/rebounds/assists/pra`) only for backtest truth.
- No postgame signal is used to choose market rows.

### Additional integrity constraints
- Deterministic name normalization (punctuation/suffix/diacritics handling + alias map).
- Team/matchup constraint checks and mismatch flags.
- Active participation guard (`minutes > 0` or participation proxy) to avoid DNP mislabels.
- Pushes excluded from resolved non-push metrics and tracked separately.

## 3) Plan to Reach >=30-Day Span Without Relaxing Gates

Implemented and validated:
- Stronger canonical resolver in `R/backtest_archive.R`.
- Snapshot rebuild now resolves across historical window.
- Backtest metadata now tracks:
  - `resolved_non_push`
  - `push_rate`
  - `resolved_span_days`
- Governance left strict; span requirement unchanged.

Result: strict retraining is unblocked with `resolved_span_days=39`.

## 4) State Machine / Governance Findings

### Why State C happened previously
- Retraining stayed skipped on insufficient span, and skip count accumulated into hard-fail path.

### Governance fixes (thresholds unchanged)
- `pending_due_span` is explicit in retraining health and publish policy.
- While pending span (below threshold), publish remains State B unless hard-fail conditions are reached.
- `span_recovered` event resets consecutive skip escalation when span is restored.
- Consecutive-skip hard-fail still enforced at configured threshold.

## 5) Team Markets 401 Classification and Degradation

Implemented:
- `401` detected and classified as auth/environment degradation (`auth_401_degraded`).
- Team market domain is disabled/research-only when degraded.
- Player-props publish path remains healthy and can still publish if integrity gates pass.
- Feed health is logged with scoped domain status instead of poisoning global publish state.

## 6) Quantitative Pre/Post Summary

Source: `artifacts/unblock_metrics_summary.csv`

| phase | file | rows | resolved_rows | resolved_non_push | span_days | accuracy | brier | logloss | ECE | cal_slope | cal_intercept | CLV delta | binomial p | t-test p |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| pre | `backtest/results/walk_forward_2026-02-11_2026-02-12.csv` | 92 | 64 | 64 | 2 | 0.5156 | 0.2487 | 0.6906 | 0.1215 | 0.3937 | -0.3614 | 0.0417 | 0.7080 | 0.6209 |
| post | `backtest/results/walk_forward_2026-01-04_2026-02-16.csv` | 4895 | 3750 | 3750 | 39 | 0.5501 | 0.2468 | 0.6877 | 0.0983 | 0.4285 | 0.4216 | -0.0022 | 1.65e-10 | 1.38e-10 |

Post-resolution auditability (post file):
- `match_reason` counts:
  - `game_id`: 4202
  - `date_team_player`: 24
  - unresolved: 669
- mismatch flags present for review in `match_mismatch_flags`.

## 7) Publish Outcome on Target Date

Baseline provided: `2026-02-19` publish reached State C.

Post-patch executed:
- Command: `Rscript run_day.R 2026-02-19`
- Outcome:
  - `Publish state: A`
  - `Execution: ENABLED`
  - `Staking: ENABLED`
  - `Backtest CSV: backtest/results/walk_forward_2026-01-04_2026-02-16.csv`
  - `resolved_non_push=3750`
  - `span=39 days`
  - `Retraining: SUCCESS (3 models)`

## 8) Code/Test Coverage Added

Core code changes:
- `R/backtest_archive.R`: canonical resolver + audit fields + non-push span metrics.
- `run_day.R`: span-aware retraining telemetry, `span_recovered` reset event, source-only mode for tests.
- `R/gating_calibration.R`: skip counting/pending span logic with reset behavior.
- `R/publish_policy.R`: scoped team-domain degradation + span-pending governance behavior.
- `R/prop_odds_api.R`: team market health classification with 401 degradation.
- `NBAsimulation.R`: propagates `team_market_health` into results.

New/updated tests:
- `tests/testthat/test-backtest-archive.R`
- `tests/testthat/test-publish-policy.R`
- `tests/testthat/test-prop-odds.R`
- `tests/testthat/test-run-day-governance.R`
- `tests/testthat/test-team-constraint.R` (updated to current resolver contract)

Validation command:
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"` (pass, with existing non-blocking warns/skips)
