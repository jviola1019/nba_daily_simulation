# Audit: Statistical Validation Expansion (Workstream D)

**Date:** 2026-03-03

## Summary

Extended `scripts/audit_skew_stat_tests.R` from 5 to 8 tests. Added 3 new `test_that` blocks to `tests/testthat/test-skew-statistical.R`. All methods use base R — no new package dependencies.

## Test Inventory

| # | Test | Method | Status |
|---|------|--------|--------|
| 1 | Per-stat over-rate vs 50% | Chi-square / Fisher exact | Existing |
| 2 | Blocked 5-fold CV (model vs market Brier) | Time-blocked k-fold | Existing |
| 3 | Per-stat ANOVA on Brier residuals | One-way ANOVA | Existing |
| 4 | A/B bootstrap (10,000 resamples) | Paired case-resampling | Existing |
| 5 | EV-weighted skew decomposition | Decile analysis | Existing |
| 6 | **Tukey HSD + CLD** | Post-hoc pairwise + letter display | **NEW** |
| 7 | **Wilcoxon signed-rank** | Non-parametric median delta test | **NEW** |
| 8 | **GLM on error drivers** | lm(brier_delta ~ stat + bookmaker + line_bucket) | **NEW** |

## New Methods Detail

### Test 6: Tukey HSD Post-Hoc + Compact Letter Display
- Only runs if ANOVA (Test 3) is significant (p < 0.05)
- `TukeyHSD(aov_fit, "stat")` produces pairwise difference CIs
- Manual CLD letter assignment: stats sharing a letter are not significantly different
- Answers "WHICH stats differ?" after ANOVA says "something differs"

### Test 7: Wilcoxon Signed-Rank
- `wilcox.test(brier_residual, mu=0, alternative="two.sided", exact=FALSE)`
- Run overall + per-stat (points, rebounds, assists)
- More robust than bootstrap for non-normal, heavy-tailed residuals
- Answers "Is the MEDIAN Brier delta significantly different from zero?"

### Test 8: GLM on Error Drivers
- `lm(brier_residual ~ stat + bookmaker_top + line_bucket)`
- Covariates: stat type, top-6 bookmakers (rest = "other"), line magnitude buckets
- ANOVA table identifies significant drivers
- R-squared indicates how much of the error variance is explained
- Low R² (< 0.05) = no dominant driver = market-structural skew

## testthat Tests Added

| Test | Assertion |
|------|-----------|
| Wilcoxon signed-rank | Overall Brier delta median NOT significantly positive (model not worse, p > 0.05) |
| GLM R² | Stat alone explains < 10% of Brier residual variance |
| Tukey HSD validity | Pairwise intervals have finite p-values in [0,1] |

All tests are data-gated with `skip_if` — they skip gracefully when the walk-forward CSV is absent or has < 100 resolved rows.

## Running

```bash
# Full audit (produces docs/audits/AUDIT_SKEW_STAT_TESTS.md)
Rscript scripts/audit_skew_stat_tests.R

# Tests only
Rscript -e "testthat::test_file('tests/testthat/test-skew-statistical.R')"
```
