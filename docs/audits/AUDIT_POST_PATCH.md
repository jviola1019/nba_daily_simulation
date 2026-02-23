# AUDIT_POST_PATCH

Date: 2026-02-20  
Scope: Post-patch institutional audit after props ingestion namespace fix, including regression validation, math/freshness QA, governance behavior, evaluation suite coverage, and artifact hygiene.

## 1) Verification Commands Executed

1. `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
2. `Rscript run_day.R 2026-02-19` with `ODDS_API_KEY` blank
3. `Rscript scripts/evaluate_model.R --start=2026-01-04 --end=2026-02-19 --domain=player_props --out=output/eval_latest`
4. `Rscript scripts/audit_math.R --html=output/nba_latest.html`

## 2) Executive Summary

- Props ingestion patch is holding: provider/schedule event-id namespace mismatches no longer zero out props on no-key path.
- Full test suite passes.
- Math QA audit on latest HTML passes all critical checks (odds/probability coherence, bounds, freshness coherence, NA header leakage).
- Governance hard-fail logic remains strict; skip-counter inflation risk from duplicate same-day skip attempts was mitigated without lowering thresholds.
- Research evaluation CLI now exists and produces deterministic latest artifacts (with overwrite semantics).

## 3) Findings

### P0-1 (Closed): Missing institutional evaluation CLI

Status: RESOLVED  
Evidence:
- Added `scripts/evaluate_model.R` with CLI:
  - `--start`, `--end`, `--domain`, `--out`, `--cv`
  - `--seed`, `--perm_n`, `--boot_n`
- Outputs generated in `output/eval_latest/`:
  - `metrics_summary.csv`
  - `metrics_by_bucket.csv`
  - `calibration_plot_data.csv`
  - `model_comparison.csv`
  - `stat_tests.csv`
  - `eval_context_latest.txt`
  - `eval_report_latest.html`
- Statistical coverage includes:
  - Brier/logloss/ECE/calibration slope-intercept
  - directional binomial test
  - paired logloss tests
  - permutation test for edge uplift
  - bootstrap CIs for metric deltas
  - structure ANOVA-style diagnostic
  - walk-forward and blocked-kfold leakage-safe CV

### P0-2 (Closed): Consecutive skip inflation by duplicate same-day attempts

Status: RESOLVED  
Evidence:
- `run_day.R` retraining log append now dedupes identical same-day skip attempts by reason/backtest window.
- `R/gating_calibration.R` and `R/publish_policy.R` retraining-health logic now guards duplicate same-day skip inflation.
- Added tests:
  - `tests/testthat/test-publish-policy.R` (`duplicate same-day skip attempts do not inflate consecutive skip count`)
  - `tests/testthat/test-run-day-governance.R` (`span_recovered reset clears consecutive skips after non-span skip reasons`)

### P1-1 (Closed): Regression guard for aligned-id mismatch rejection path

Status: RESOLVED  
Evidence:
- Added test in `tests/testthat/test-prop-odds.R`:
  - `scrape_prop_lines drops rows when IDs are declared aligned but mismatched`
- Existing positive test remains for non-aligned namespace retain/fallback path.

### P1-2 (Open): Calibration quality remains below gates in latest production run

Status: OPEN (expected governance behavior, not policy bug)  
Evidence from `run_day.R 2026-02-19`:
- Publish state `B`
- Gate failures:
  - slope drift (`0.4375` outside `[0.75, 1.25]`)
  - intercept drift (`|0.4217| > 0.20`)
- Retraining skipped on rows requirement (`29 < 250`) with consecutive skip count now reported as `0` after reset hardening.

Risk:
- Execution remains correctly disabled until calibration/retraining prerequisites pass.

## 4) Regression Check: Props Namespace Patch

Patch locus:
- `R/prop_odds_api.R` (event-id alignment fallback path)

Runtime evidence:
- No-key run loaded props cache (`rows=808`) and matched props across all 10 scheduled games.
- Warnings correctly indicate fallback matching when ids differ by namespace.

Test evidence:
- Positive retain path and negative aligned-mismatch reject path both covered in `tests/testthat/test-prop-odds.R`.

## 5) Data Integrity + Math QA Status

From `scripts/audit_math.R --html=output/nba_latest.html`:
- `props_market_prob_vs_odds`: PASS
- probability bounds checks: PASS
- freshness coherence checks: PASS
- `html_no_na_headers`: PASS

From latest run artifacts:
- Single latest report path retained (`output/nba_latest.html`)
- No uncontrolled date-stamped HTML artifact growth by default
- Team-market 401 behavior degrades domain health without forcing global State C

## 6) Reproducibility / Artifact Hygiene

Overwrite-by-default confirmed for:
- `output/nba_latest.html`
- `output/eval_latest/*`
- `run_logs/audit_context_latest.txt`

Optional history only behind explicit flags + retention caps:
- `RUN_LOG_KEEP_HISTORY`
- `KEEP_EVAL_HISTORY` + `EVAL_HISTORY_RETENTION`

## 7) Recommended Next Actions

1. Raise resolved retraining rows in current window (data/backfill + matching coverage) so retraining can re-enable calibration gates.
2. Investigate synthetic-source share in walk-forward archive to improve market realism and calibration fit stability.
3. Add CLV closing-line ingestion if available so `clv_delta` becomes computable (currently explicit `unavailable_no_closing_fields`).
