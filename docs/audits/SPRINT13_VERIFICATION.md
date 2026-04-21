# Sprint 13 — End-to-End Verification of Last-Phase Output

**Generated at:** 2026-04-20 21:37:24 CDT
**Source manifest:** `run_logs/sprint13_audits/manifest.json`
**Generator:** `scripts/write_sprint13_verification.R`

This file is **regenerated**, not hand-written. Do not edit directly — run
`Rscript scripts/write_sprint13_verification.R` after an audit run to refresh.
The generator reads the real manifest and cache-integrity CSV; any drift
between the audit logs and the claims below is a generator bug, not a
stale doc.

## Hard-fail status — GREEN

All 15 audits returned exit code 0 on the last `run_all_audits.R` run.

## Phase summary — actual exit codes and runtimes

| Audit | Exit | Runtime | Log |
|---|---:|---:|---|
| `audit_actuals_vs_boxscore.R` | 0 | 9.37 s | `run_logs/sprint13_audits/audit_actuals_vs_boxscore.log` |
| `audit_baseline_metrics.R` | 0 | 3.16 s | `run_logs/sprint13_audits/audit_baseline_metrics.log` |
| `audit_cache_integrity.R` | 0 | 62.15 s | `run_logs/sprint13_audits/audit_cache_integrity.log` |
| `audit_ev_balance.R` | 0 | 10.31 s | `run_logs/sprint13_audits/audit_ev_balance.log` |
| `audit_ev_skew_decomposition.R` | 0 | 1.61 s | `run_logs/sprint13_audits/audit_ev_skew_decomposition.log` |
| `audit_live_vs_pregame.R` | 0 | 3.33 s | `run_logs/sprint13_audits/audit_live_vs_pregame.log` |
| `audit_math.R` | 0 | 3.82 s | `run_logs/sprint13_audits/audit_math.log` |
| `audit_over_under_skew.R` | 0 | 10.76 s | `run_logs/sprint13_audits/audit_over_under_skew.log` |
| `audit_per_stat_shrinkage.R` | 0 | 2.41 s | `run_logs/sprint13_audits/audit_per_stat_shrinkage.log` |
| `audit_probability_buckets.R` | 0 | 2.18 s | `run_logs/sprint13_audits/audit_probability_buckets.log` |
| `audit_rate_prior_ab.R` | 0 | 2.51 s | `run_logs/sprint13_audits/audit_rate_prior_ab.log` |
| `audit_skew_stat_tests.R` | 0 | 7.46 s | `run_logs/sprint13_audits/audit_skew_stat_tests.log` |
| `audit_sprint34_calibration.R` | 0 | 4.07 s | `run_logs/sprint13_audits/audit_sprint34_calibration.log` |
| `audit_team_distribution.R` | 0 | 35.08 s | `run_logs/sprint13_audits/audit_team_distribution.log` |
| `audit_team_markets_ab.R` | 0 | 4.81 s | `run_logs/sprint13_audits/audit_team_markets_ab.log` |

## Cache integrity

**Source:** `audit/cache_integrity_2026-04-20.csv`

| Metric | Count |
|---|---:|
| Game days inspected | 98 |
| Complete (props + injuries + snapshot) | 72 |
| Needs backfill (any artifact) | 26 |
| Missing prop lines | 2 |
| Missing injuries | 26 |
| Missing snapshot | 23 |

### Dates still requiring backfill

| Date | Props | Injuries | Snapshot |
|---|:-:|:-:|:-:|
| 2026-01-07 | yes | no | no |
| 2026-02-09 | yes | no | no |
| 2026-02-15 | no | no | no |
| 2026-02-19 | yes | no | no |
| 2026-03-07 | yes | no | no |
| 2026-03-08 | yes | no | no |
| 2026-03-09 | yes | no | no |
| 2026-03-10 | yes | no | no |
| 2026-03-11 | yes | no | no |
| 2026-03-12 | yes | no | no |
| 2026-03-13 | yes | no | no |
| 2026-03-22 | yes | no | no |
| 2026-03-23 | yes | no | no |
| 2026-03-26 | yes | no | yes |
| 2026-03-28 | yes | no | no |
| 2026-03-30 | yes | no | yes |
| 2026-04-03 | yes | no | no |
| 2026-04-04 | yes | no | no |
| 2026-04-05 | yes | no | no |
| 2026-04-06 | yes | no | no |
| 2026-04-07 | yes | no | no |
| 2026-04-08 | yes | no | no |
| 2026-04-09 | yes | no | no |
| 2026-04-10 | yes | no | no |
| 2026-04-12 | no | no | no |
| 2026-04-19 | yes | no | yes |

## Unrecoverable injury dates (documented, not synthesized)

Sleeper is point-in-time only; historical injury state cannot be
reconstructed from the live source. The following dates are skipped by
the backfill driver and accepted as warn-not-fail by the audit driver.
No synthetic fallback is produced.

| Date | Reason | Note |
|---|---|---|
| 2026-01-07 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-02-09 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-02-15 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-02-19 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-07 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-08 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-09 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-10 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-11 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-12 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-13 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-22 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-23 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-26 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-28 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-03-30 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-03 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-04 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-05 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-06 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-07 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-08 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-09 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-10 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-12 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |
| 2026-04-18 | `sleeper_history_not_available` | Sleeper injury source is point-in-time / current-only. Historical backfill is not possible from the live source. |

## Reproduction

```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
Rscript scripts/run_all_audits.R
Rscript scripts/write_sprint13_verification.R
NBA_RUN_DOC_CONSISTENCY=true \
  Rscript -e "testthat::test_file('tests/testthat/test-sprint13-doc-consistency.R')"
```

