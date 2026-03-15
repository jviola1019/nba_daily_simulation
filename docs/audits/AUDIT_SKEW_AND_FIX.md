# Audit: Over/Under Skew and Fix

Date: 2026-03-04  
Repo: `C:\Users\jviol\Downloads\nba`

## Scope

This audit documents skew diagnostics and guardrails for over/under behavior, with statistical testing and regression protection.

## Implemented framework (in repo)

- Statistical skew diagnostics and tests exist and are exercised in:
  - `tests/testthat/test-skew-statistical.R`
  - evaluation outputs from `scripts/evaluate_model.R`
- Side-balance monitors are exposed in HTML:
  - pregame side monitor in `Player Props` tab
  - resolved side monitor in `Overall Accuracy` tab
- Cross-tab accuracy consistency checks are now visible in both:
  - `Overall Accuracy`
  - `Statistics`

## Verification run

Executed:

- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-02 --domain=player_props`
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-02 --domain=overall`
- test block including `test-skew-statistical.R`

Observed:

- Evaluation completed successfully for both domains.
- Skew statistical tests passed in the targeted test run.
- No synthetic balancing logic was introduced (no forced 50/50 side overrides).

## Accuracy semantics correction included

`R/statistics_report.R` now computes backtest summary metrics with:

- resolved binary outcomes only,
- pushes excluded (`actual_push == 1` removed),
- domain-specific published probability precedence:
  - player rows prefer `prob_over_recal`,
  - team rows prefer `blended_prob_over`.

This aligns statistics-tab headline accuracy with overall resolved semantics.

## Data-integrity statement

- No synthetic outcomes, synthetic prices, or forced side balancing were added.
- Skew handling remains evidence-driven and test-backed.

