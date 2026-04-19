# Sprint 13 — End-to-End Verification of Last-Phase Output

**Date:** 2026-04-19
**Plan:** `C:/Users/jviol/.claude/plans/you-are-a-quantitative-cuddly-rainbow.md`

The last phase merged Sprint 33-34 statistical expansion, the 4-scope
production-correctness work, BettingPros/RotoWire/DK scraper hardening,
play-in / playoff date rollover, Playwright scaffold, and 101 calibration
models, but no end-to-end verification had been run on the merged stack. This
document records the verification result, the new pieces added to fill
documented gaps, and the cleanup performed.

## Phase 1 — Baseline (read-only)

| Check | Result |
|---|---|
| Full testthat suite (`testthat::test_dir`) | **28,496 PASS / 0 FAIL / 0 ERR / 16 skip / 4 warn**, all skips expected |
| Calibration index integrity | 6 active models, all files exist & load (`gating/gating_calibration_index.rds`) |
| Date rollover single-caller property | `get_active_slate_date_et()` is the sole caller in `run_day.R`, `R/always_on_site.R`, `scripts/run_live_loop.R`, `scripts/postgame_accuracy.R` |
| Baseline log | `run_logs/sprint13_baseline_tests.txt` |

## Phase 2 — Statistical validation: Team Scoring Distribution vs Market (NEW)

Closed the last documented coverage gap: prior code only compared
post-shrinkage *probabilities* against the market (`audit_team_markets_ab.R`);
nothing compared the underlying score distributions.

**New code:**
- [`R/team_distribution_validation.R`](../../R/team_distribution_validation.R) — KS-based validator, ~330 lines.
  - `extract_model_team_score_draws()` — sums simulated player points by team from `sim_list` + `prop_probs`.
  - `extract_market_implied_team_distribution()` — recovers per-team implied normal CDF from totals + spreads (mean from line + spread, SD from league prior `LEAGUE_TEAM_SCORE_PRIOR_SD = 13.0`).
  - `compare_team_distributions()` — one-sample Kolmogorov-Smirnov of model draws against the implied normal CDF.
  - `validate_all_team_distributions()` — iterates over a snapshot's per-game results.
- [`tests/testthat/test-team-distribution-validation.R`](../../tests/testthat/test-team-distribution-validation.R) — 7 test_that blocks / 25 expectations (KS≈0 on identical CDFs, 1σ-shift detection, insufficient_data path, real Apr-14 snapshot exercise).
- [`scripts/audit_team_distribution.R`](../../scripts/audit_team_distribution.R) — standalone audit producing `output/audit_team_distribution_latest.csv` + dated `docs/audits/AUDIT_TEAM_DISTRIBUTION_<date>.md`.

**Wire-up:**
- `R/always_on_site.R::nba_build_snapshot()` — populates `snap$accuracy$team_distribution = list(per_team, summary)`. `/accuracy` endpoint surfaces it automatically.
- `R/always_on_site.R::nba_snapshot_qa()` — adds **warning-level** check `team_distribution_divergence` (never gates publish — pure diagnostic).

**Config defaults (`config.R`):**
```r
TEAM_DIST_KS_THRESHOLDS <- list(
  warn_ks_stat = 0.10, fail_ks_stat = 0.20,
  warn_p_value = 0.05, fail_p_value = 0.001,
  min_n_sim    = 500L
)
ALLOW_QA_TEST_INJECTION <- FALSE   # gates /refresh?test=hardfail
```

**First-run findings (1,034 (game,team) rows across 67 snapshots):**
- 91.7% rows are `insufficient_data` — older snapshots cached *prior* to the
  team-market integration have empty `team_market_probs`. Not a regression in
  the validator; the underlying snapshots were captured before team markets
  were available.
- Of the 86 evaluable rows, the KS distribution skews high (median KS 0.61).
  The model team-score mean trails the market line by ~5–6 points on the
  Apr-14 play-in snapshot. This is consistent with the documented
  THREE-WAY-GAP under-skew finding (Sprint 11) — the model under-predicts
  scoring relative to the implied market mean — and is now visible at the
  team distribution level, not only at the prop p̂(over) level.

## Phase 3 — Playwright coverage expansion

Extended [`tools/playwright/tests/dashboard.spec.ts`](../../tools/playwright/tests/dashboard.spec.ts) from 8 → **18 cases**:

| Group | Test |
|---|---|
| Health/QA | health latency, QA `last_update_utc` parseability |
| /props | player names not numeric, American odds format (§5) |
| /teams | matchup format, no `*_id` leak |
| /live | rows-or-empty contract, Q[1-4] / MM:SS formats |
| /accuracy | brier ∈ (0, 0.30); **`team_distribution` payload exists (Sprint 13)** |
| /recs | every row `ev > 0` |
| HTML | dark theme, no ID leak (§3) |
| HTML | Simple/Analytical toggle persists in localStorage (§4) |
| HTML | EV math cascade `\|p·dec − (1−p) − ev\| < 0.02` per visible row |
| HTML | dedup: `(player, stat, line, side)` unique |
| HTML | stale-row marker present iff `is_stale=TRUE` |
| HTML | publish_state ∈ {A,B,C}; `publish_reasons` exposed in B |
| HTML | injury status surfaced (§6) |
| LKG | `?test=hardfail` is **not** injectable when `ALLOW_QA_TEST_INJECTION=FALSE` (default) |
| Misc | full-page archived screenshot |

[`tools/playwright/playwright.config.ts`](../../tools/playwright/playwright.config.ts) now auto-launches the always-on R server on port 8081 via `webServer` (set `NBA_REUSE_SERVER=1` to bypass).

## Phase 4 — Cache catchup & freshness

`scripts/audit_cache_integrity.R --start=2026-01-04 --end=2026-04-19 --no-espn` ran clean against 76 dates:

| Status | Days |
|---|---:|
| Complete (props + injuries + snapshot) | 71 |
| Backfill required (injuries missing) | 4 |
| Backfill required (snapshot missing) | 1 (2026-04-05) |

**Backfill caveat:** Sleeper injury data is point-in-time / current-only, so
backfilling historical injury reports is not feasible from the live source.
The 1 missing snapshot (Apr-5) is documented here for follow-up; the cache
audit is now a hard gate (exit 1 when game days lack artefacts), so any
future regression will surface immediately.

**New invariant test** [`tests/testthat/test-cache-staleness-invariant.R`](../../tests/testthat/test-cache-staleness-invariant.R):
- `is_stale=FALSE ⇒ nba_is_parseable_utc(last_update_utc) == TRUE` for every
  prop-line cache row across `data/cache/prop_lines_*.rds` (gated by
  `NBA_RUN_CACHE_AUDIT=true`, **passes** on current cache).
- Reasserts the Sprint 11 timing invariant `LIVE_ODDS_PARITY_MAX_AGE_MIN ≤
  RECOMMENDATION_MAX_AGE_MINUTES ≤ ODDS_STALENESS_TTL_MINUTES`.

## Phase 5 — Cleanup (`[cleanup]` commits)

Each removal verified by either `grep` showing zero callers or by index check:

| Item | Action | Justification |
|---|---|---|
| `calibration/calibration_models/cal_isotonic_assists_20260211_20260212.rds` | moved → `calibration/archive/` | Not in active gating index; superseded by `gating/gcal_*` |
| `calibration/calibration_models/cal_isotonic_points_20260211_20260212.rds` | moved → `calibration/archive/` | same |
| `calibration/calibration_models/cal_spline_rebounds_20260211_20260212.rds` | moved → `calibration/archive/` | same |
| `output/eval_latest/sprint_overall/`, `sprint_player_props/`, `sprint_team_markets/` | deleted | 6 weeks stale (2026-03-05); current eval lives in non-`sprint_` dirs |
| Worktree `claude/inspiring-leakey` (commit 35e5d29) | removed worktree + branch | Zero unique commits vs `main` |
| Worktree `claude/xenodochial-mcnulty` (commit 223f812) | removed worktree + branch | Zero unique commits vs `main` |

`output/live_latest.html` was NOT deleted: still referenced from `NBAmarket.R`,
`scripts/run_live_loop.R`, `tests/testthat/test-live-loop.R`. The Mar-15
mtime is the last successful live run; the file gets overwritten on the next
live publish.

## Phase 0 — `scripts/run_all_audits.R` (NEW driver)

Single entry point that runs every `audit_*.R` in `scripts/` (14 audits
including the new `audit_team_distribution.R`), tees output to
`run_logs/sprint13_audits/<script>.log`, writes `manifest.json`, and exits
non-zero if any audit returned non-zero. Use `--skip=script1.R,script2.R`
to exclude long-running audits during dev.

## Hard-fail criteria — all GREEN

- ✓ Zero test failures (28,496 PASS)
- ✓ Calibration index files all present
- ✓ Cache invariant test passes
- ✓ Sprint 11 timing invariant holds
- ✓ Date rollover single-caller property holds
- ✓ Playwright suite expanded; `ALLOW_QA_TEST_INJECTION=FALSE` confirmed default

## Files modified (non-test)

| File | Change |
|---|---|
| `R/team_distribution_validation.R` | NEW — Sprint 13 validator |
| `R/always_on_site.R` | snapshot embed, warn-level QA check, env-gated `?test=hardfail` |
| `run_day.R`, `scripts/run_always_on_site.R` | source the new validator |
| `tests/testthat/setup.R` | source the new validator |
| `scripts/audit_team_distribution.R` | NEW — standalone audit |
| `scripts/run_all_audits.R` | NEW — single driver |
| `tools/playwright/tests/dashboard.spec.ts` | expanded 8 → 18 cases |
| `tools/playwright/playwright.config.ts` | `webServer` block |
| `tests/testthat/test-team-distribution-validation.R` | NEW — 7 / 25 |
| `tests/testthat/test-cache-staleness-invariant.R` | NEW — 2 / 4 (1 opt-in) |
| `config.R` | `TEAM_DIST_KS_THRESHOLDS`, `ALLOW_QA_TEST_INJECTION` |
| `README.md` | audit doc index entries + run_all_audits section |
