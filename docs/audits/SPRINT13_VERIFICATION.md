# Sprint 13 — End-to-End Verification of Last-Phase Output

**Generated at:** 2026-04-20 01:24:18 CDT
**Source manifest:** `run_logs/sprint13_audits/manifest.json`
**Generator:** `scripts/write_sprint13_verification.R`

This file is **regenerated**, not hand-written. Do not edit directly — run
`Rscript scripts/write_sprint13_verification.R` after an audit run to refresh.
The generator reads the real manifest and cache-integrity CSV; any drift
between the audit logs and the claims below is a generator bug, not a
stale doc.

## Hard-fail status — GREEN

All 13 audits returned exit code 0 on the last `run_all_audits.R` run.

## Phase summary — actual exit codes and runtimes

| Audit | Exit | Runtime | Log |
|---|---:|---:|---|
| `audit_actuals_vs_boxscore.R` | 0 | 7.84 s | `run_logs/sprint13_audits/audit_actuals_vs_boxscore.log` |
| `audit_baseline_metrics.R` | 0 | 3.10 s | `run_logs/sprint13_audits/audit_baseline_metrics.log` |
| `audit_cache_integrity.R` | 0 | 59.48 s | `run_logs/sprint13_audits/audit_cache_integrity.log` |
| `audit_ev_balance.R` | 0 | 14.13 s | `run_logs/sprint13_audits/audit_ev_balance.log` |
| `audit_ev_skew_decomposition.R` | 0 | 3.69 s | `run_logs/sprint13_audits/audit_ev_skew_decomposition.log` |
| `audit_math.R` | 0 | 7.88 s | `run_logs/sprint13_audits/audit_math.log` |
| `audit_over_under_skew.R` | 0 | 11.23 s | `run_logs/sprint13_audits/audit_over_under_skew.log` |
| `audit_per_stat_shrinkage.R` | 0 | 2.39 s | `run_logs/sprint13_audits/audit_per_stat_shrinkage.log` |
| `audit_probability_buckets.R` | 0 | 2.05 s | `run_logs/sprint13_audits/audit_probability_buckets.log` |
| `audit_rate_prior_ab.R` | 0 | 2.35 s | `run_logs/sprint13_audits/audit_rate_prior_ab.log` |
| `audit_sprint34_calibration.R` | 0 | 4.20 s | `run_logs/sprint13_audits/audit_sprint34_calibration.log` |
| `audit_team_distribution.R` | 0 | 30.95 s | `run_logs/sprint13_audits/audit_team_distribution.log` |
| `audit_team_markets_ab.R` | 0 | 4.34 s | `run_logs/sprint13_audits/audit_team_markets_ab.log` |

## Cache integrity

**Source:** `audit/cache_integrity_2026-04-20.csv`

| Metric | Count |
|---|---:|
| Game days inspected | 98 |
| Complete (props + injuries + snapshot) | 71 |
| Needs backfill (any artifact) | 27 |
| Missing prop lines | 2 |
| Missing injuries | 27 |
| Missing snapshot | 24 |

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
| 2026-04-18 | yes | no | no |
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

