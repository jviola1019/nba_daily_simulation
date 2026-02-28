# Verification of AUDIT_FULL_SYSTEM_2026-02-28 (as of 2026-02-28)

## Audit File + Commit Provenance
- Target audit file: `docs/audits/AUDIT_FULL_SYSTEM_2026-02-28.md`
- Commit containing target file: `af31081`
- Verification status: file present in `HEAD` and content reviewed.

## Topic Verification Checklist

### 1) Validation Commands and Test Status
- Full suite command: `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
  - Result: PASS (executed in this verification pass).
- HTML institutional QA command: `Rscript -e "testthat::test_file('tests/testthat/test-latest-html-institutional-qa.R', reporter='summary')"`
  - Result: PASS.
- Math audit command: `Rscript scripts/audit_math.R --html=output/nba_latest.html`
  - Result: PASS critical checks.

### 2) Governance State (Latest Active Run)
- Source: `output/nba_latest.html` metadata rows.
- Verified values:
  - Publish state: `State A - Full Publish (Execution Ready)`
  - Execution enabled: `yes`
  - Staking enabled: `yes`
  - Run timestamp present: `2026-02-28 03:40:23 EST`

### 3) Historical No-Active-Game Fail-Closed Behavior
- Commands re-run and verified:
  - `Rscript run_day.R 2026-02-19`
  - `Rscript run_day.R 2026-02-20`
  - `Rscript run_day.R 2026-02-24`
- Result: strict historical mode with no active games, publish fail-closed to `B` as expected.

### 4) Core Evaluation Metrics (2026-02-19..2026-02-28)
- Sources:
  - `output/eval_latest/metrics_summary.csv` (overall)
  - `output/eval_latest/player_props/metrics_summary.csv`
  - `output/eval_latest/team_markets/metrics_summary.csv`
- Verified against audit claims:
  - Overall blended Brier/LogLoss/ECE: `0.24317556 / 0.67915768 / 0.02138514`
  - Player props blended delta vs market (Brier/LogLoss/ECE): `-0.00281369 / -0.00567185 / -0.02246784`
  - Team markets model delta vs market (Brier/LogLoss/ECE): `+0.01141435 / +0.02738225 / +0.03438653`
- Status: consistent with audit conclusions.

### 5) Statistical Test Claims
- Source:
  - `output/eval_latest/player_props/stat_tests.csv`
  - `output/eval_latest/team_markets/stat_tests.csv`
- Verified highlights:
  - Player props paired logloss model vs market p-value: `0.03338515`.
  - Player props sign test model vs market p-value: `0.00328704`.
  - Team markets paired logloss model vs market p-value: `0.09353832` (not significant).
- Status: consistent with audit conclusions.

### 6) EV/Side-Skew Claims
- Source:
  - `output/audit_ev_side_split_latest.csv`
  - `output/audit_ou_side_roi_latest.csv`
  - `output/audit_ou_tests_latest.csv`
- Verified highlights:
  - Positive-EV under/over ratio: assists `1.489`, points `2.070`, rebounds `1.439`.
  - Points side realized ROI: over `-0.06556`, under `+0.04812`.
- Status: consistent with audit conclusions.

### 7) Integrity + Hygiene
- `.tmp_*` accumulation check: `0`.
- Historical source probe (`scripts/test_historical_sources.R`):
  - BettingPros viable without paid key.
  - Paid historical endpoints unavailable without keys/plan.
- Status: consistent with audit conclusions.

## Notes
- The target audit document remains accurate with current artifacts for all major quantitative/governance claims.
- Runtime provider fallback warnings still occur in active runs (non-fatal), consistent with stated P1 ingestion alignment debt.
