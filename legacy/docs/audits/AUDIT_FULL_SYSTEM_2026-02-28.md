# Full System Audit (2026-02-28)

## Scope
- End-to-end audit of pregame + live loop + evaluation + statistical diagnostics.
- Real data only (no synthetic lines/outcomes).
- Governance unchanged (no threshold relaxation, no publish-policy bypass).

## Commands Executed
- `Rscript run_day.R 2026-02-28`
- `Rscript run_day.R 2026-02-19`
- `Rscript run_day.R 2026-02-20`
- `Rscript run_day.R 2026-02-24`
- `Rscript scripts/run_live_loop.R --date=2026-02-28 --once`
- `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
- `Rscript -e "testthat::test_file('tests/testthat/test-latest-html-institutional-qa.R', reporter='summary')"`
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=player_props --out=output/eval_latest/player_props`
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=team_markets --out=output/eval_latest/team_markets`
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-02-28 --domain=overall --out=output/eval_latest`
- `Rscript scripts/audit_ev_balance.R`
- `Rscript scripts/audit_over_under_skew.R`
- `Rscript scripts/audit_math.R --html=output/nba_latest.html`
- `Rscript scripts/test_historical_sources.R`

## Validation Summary
- Full test suite: PASS.
- HTML institutional QA: PASS.
- Temp artifact accumulation (`.tmp_*`): `0`.
- Latest production run (`2026-02-28`): Publish `A`, Execution `ON`, Staking `ON`.
- Historical runs (`2026-02-19`, `2026-02-20`, `2026-02-24`): strict historical mode, no active games, Publish `B` fail-closed as expected.

## Test Rigour Snapshot
- Test files: `39`.
- `test_that(...)` blocks: `428`.
- Conditional skip guards in codebase: `8` (artifact staleness, fixture unavailability, API reachability, live-row conditionality).
- Full suite run did not fail on skipped-path assumptions.

## Core Metrics (2026-02-19..2026-02-28)

### Overall (`output/eval_latest/metrics_summary.csv`)
- `n=1349`
- Market: Brier `0.24498`, LogLoss `0.68248`, ECE `0.04219`, AUC `0.56358`, Directional Acc `0.54559`
- Model: Brier `0.24343`, LogLoss `0.67966`, ECE `0.02569`, AUC `0.57671`, Directional Acc `0.56338`
- Blended: Brier `0.24318`, LogLoss `0.67916`, ECE `0.02139`, AUC `0.58234`, Directional Acc `0.57079`
- Delta vs market (blended): Brier `-0.00180`, LogLoss `-0.00332`, ECE `-0.02081`

### Player Props (`output/eval_latest/player_props/metrics_summary.csv`)
- `n=1253`
- Market: Brier `0.24701`, LogLoss `0.68712`, ECE `0.04336`
- Model: Brier `0.24448`, LogLoss `0.68199`, ECE `0.02525`
- Blended: Brier `0.24420`, LogLoss `0.68145`, ECE `0.02089`
- Delta vs market (blended): Brier `-0.00281`, LogLoss `-0.00567`, ECE `-0.02247`

### Team Markets (`output/eval_latest/team_markets/metrics_summary.csv`)
- `n=96` with `warn_total_n_lt_100=1`.
- Market: Brier `0.21840`, LogLoss `0.62188`, ECE `0.08753`
- Model/Blended: Brier `0.22981`, LogLoss `0.64926`, ECE `0.12192`
- Delta vs market (model/blended): Brier `+0.01141`, LogLoss `+0.02738`, ECE `+0.03439`
- Interpretation: team segment remains the major statistical weakness, with low sample size and market underperformance.

## Statistical Tests

### Player Props (`output/eval_latest/player_props/stat_tests.csv`)
- Paired t-test model vs market logloss: `p=0.0334` (model better).
- Sign test model vs market: `p=0.00329` (wins_a=679, wins_b=574).
- Bootstrap model vs market:
  - Brier diff mean `-0.00251`, 95% CI `[-0.00482, -0.00018]`
  - LogLoss diff mean `-0.00510`, 95% CI `[-0.00994, -0.00020]`
- Permutation uplift (blended hi-edge vs lo-edge): `+0.0941`, `p=0.00550`.

### Team Markets (`output/eval_latest/team_markets/stat_tests.csv`)
- Paired t-test model vs market logloss: `p=0.0935` (not significant).
- Sign test model vs market: `p=0.475` (wins_a=44, wins_b=52).
- Bootstrap model vs market:
  - Brier diff mean `+0.01141`, 95% CI `[-0.00359, +0.02624]`
  - LogLoss diff mean `+0.02712`, 95% CI `[-0.00365, +0.05763]`
- Interpretation: performance deficit exists, but statistical certainty is limited by small `n`.

## EV and Side-Balance Diagnostics

### EV imbalance (`output/audit_ev_side_split_latest.csv`)
- Assists: under/over positive-EV ratio `1.489`
- Points: under/over positive-EV ratio `2.070`
- Rebounds: under/over positive-EV ratio `1.439`

### Realized ROI by side (`output/audit_ou_side_roi_latest.csv`)
- Points over: `-0.0656`
- Points under: `+0.0481`
- Assists over: `+0.0575`
- Assists under: `-0.0042`
- Rebounds over: `-0.0339`
- Rebounds under: `-0.0225`

### Under-skew significance (`output/audit_ou_tests_latest.csv`)
- Positive-EV under-share is statistically elevated across points/rebounds/assists.
- Points and rebounds show stronger under concentration in stale/older-age buckets.

## Calibration Diagnostics
- Prop calibration slopes (`output/audit_calibration_slope_latest.csv`):
  - Points blended slope `0.4736`
  - Rebounds blended slope `0.6685`
  - Assists blended slope `0.6714`
- Team-market model slope (`metrics_summary`): `1.0746`, but quality constrained by low sample size and weaker discrimination.

## Integrity + Governance
- `scripts/audit_math.R` on `output/nba_latest.html`: PASS critical checks.
- Odds sign handling check: PASS.
- Probability bounds: PASS.
- Freshness coherence checks: PASS.
- No synthetic historical source used in active resolved-eval path.
- Run artifacts remain overwrite-oriented for latest paths, but output directory contains many ad-hoc analysis artifacts from prior experiments.

## Structure and Operational Findings

### P1
- Team market quality remains below market benchmark with low `n`.
- Feed fallback warnings persist (`espn_summary -> espn` and prop ID mismatch fallback), indicating ingestion alignment debt.

### P2
- Evaluation artifact consistency gap:
  - `output/eval_latest.json` is run-day resolved window (`...end=2026-02-26`).
  - Explicit CLI evaluation artifacts can use wider windows (`...end=2026-02-28`).
  - This is truthful but operationally easy to misread unless clearly segmented.
- Output hygiene gap:
  - `output/` has many one-off audit artifacts (count observed: `99` entries), increasing operational noise.

## Live Loop Status
- `run_live_loop --once` on no-live slate: fast-exit path active.
- Last measured cycle: total `~4.38s`, `live_rows=0`, heavy steps skipped.
- Live scoring correctness cannot be statistically validated on this snapshot due no in-progress games.

## Historical Source Check
- `scripts/test_historical_sources.R`:
  - BettingPros: available candidate.
  - Paid APIs (Prop-Odds/SportsDataIO/Odds historical endpoint): unavailable without keys/plan.
  - Conclusion: scraping-based merge remains the viable free path and should stay primary for no-paid-key operation.

## Conclusion
- System is operational and governance-safe on active slates (`A` when earned, fail-closed on no-active historical runs).
- Statistical edge is concentrated in player props; team markets remain the principal quantitative risk area.
- Next-step work should target ingestion alignment, team-market quality, eval artifact consistency, and output hygiene without relaxing governance.

