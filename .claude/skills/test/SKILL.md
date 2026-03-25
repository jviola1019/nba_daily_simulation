---
name: test
description: Run NBA testthat test suite (full or fast mode, or a specific test file)
disable-model-invocation: true
---

# Test Runner

## Usage
- `/test` — Run full test suite (~60-90s)
- `/test fast` — Run fast tests only (skip slow integration tests)
- `/test <filename>` — Run a specific test file (e.g., `/test test-simulation.R`)

## Steps
1. Parse the argument:
   - No argument: full suite
   - "fast": set environment variable `NBA_TEST_FAST_ONLY=true`
   - Filename: resolve to `tests/testthat/<file>` (add `test-` prefix and `.R` suffix if missing)
2. Run the appropriate command:
   - Full suite: `Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
   - Fast mode: `NBA_TEST_FAST_ONLY=true Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"`
   - Single file: `Rscript -e "testthat::test_file('tests/testthat/<file>')"`
3. Report: PASS/FAIL/SKIP/WARN counts
4. If any failures: show the failing test names and error messages
5. If all pass: report the total count concisely
