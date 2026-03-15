# Audit: Test Suite & CI Stability (Workstream F)

**Date:** 2026-03-03

## Changes

### 1. Fast-Only Test Mode

Added `NBA_TEST_FAST_ONLY` environment variable support to `tests/testthat/setup.R`.

When set to any truthy value (`"true"`, `"1"`, `"yes"`), slow integration tests are skipped:
- `test-integration.R` — full pipeline integration (network + simulation)
- `test-run-day-governance.R` — governance contract tests
- `test-professional-audit.R` — professional audit tests

Usage:
```bash
# Fast tests only (~30s)
NBA_TEST_FAST_ONLY=true Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"

# Full suite (~2-5min depending on network)
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

### 2. Improved Skip Messages

Replaced generic `skip("No resolved data")` with descriptive messages in `test-skew-statistical.R`:

| Condition | Old Message | New Message |
|-----------|------------|-------------|
| CSV missing | "No resolved data" | "Walk-forward CSV not found at {path}" |
| CSV unreadable | "No resolved data" | "Walk-forward CSV could not be read" |
| Too few rows | "No resolved data" | "Walk-forward CSV has only {n} resolved rows (need >= 100)" |

Implemented via `.load_resolved_info()` helper that returns `list(df = ..., skip_reason = ...)`.

### 3. Fixture Tests

**Accented name round-trip** (`test-prop-odds.R`):
- Dončić → doncic
- Jokić → jokic
- Bogdanović → bogdanovic
- Şengün → sengun
- Standard ASCII names unchanged

**Legacy team codes** (`test-utils.R`):
- UTH → UTA (new alias)
- UTA, UTAH, "Utah Jazz" → UTA (existing)

### 4. Data-Gated Statistical Tests

All 3 new statistical tests in `test-skew-statistical.R` use `skip_if` guards:
- Skip if walk-forward CSV is absent
- Skip if CSV has < 100 resolved rows
- Skip if CSV cannot be read

This ensures CI passes cleanly in environments without backtest data.

## Test Categories

| Category | Count | Example Files | Skipped by FAST_ONLY? |
|----------|-------|---------------|----------------------|
| Unit | ~600+ | test-math-qc.R, test-utils.R, test-prop-odds.R | No |
| Component | ~200+ | test-live-nonlive-separation.R, test-pregame-live-parity.R | No |
| HTML/DOM | ~50+ | test-latest-html-institutional-qa.R | No |
| Statistical | ~10 | test-skew-statistical.R | No (data-gated) |
| Integration | ~50+ | test-integration.R, test-run-day-governance.R | Yes |
