# Sprint 18 — Offline-Mode Flag + Full Mu-Shrinkage Sweep

**Status**: PENDING EXECUTION — offline-mode plumbing shipped; sweep requires R + historical cache.
**Branch**: `sprint-18-offline-mode-mu-sweep`
**Date**: 2026-05-04
**Script**: `scripts/sprint18_mu_resim.R`
**Grid output**: `output/sprint18_mu_grid_results.csv` (written by script)
**Bet ledger**: `output/sprint18_mu_bet_ledger.csv` (written by script)

## 1. Context

Sprint 17 identified that `score_games_today()` called `scrape_prop_lines()` (book=DraftKings)
even when a historical prop-lines cache hit existed for the date. The live BettingPros scrape cost
**~50 s/date** (one Sprint 17 date hung > 4 hours and was killed), making a full 110-day × 9-cell
sweep infeasible in a single sprint.

This sprint:
1. Adds `NBA_OFFLINE_MODE` — an env-var-gated flag that short-circuits `safe_load_lines` to
   cache-only for historical dates where a cache file exists, restoring the Sprint 14 wall-clock
   of ~5 s/date.
2. Runs the deferred full sweep at production parameters (n_sim=5000, n_boot=1000, 110 dates).

## 2. Bar (unchanged from Sprint 16/17)

A cell promotes to a `config.R` change ONLY if **all** of the following hold:

| Gate | Threshold |
|------|-----------|
| Aggregate Brier 95% CI fully below 0 | `ci_hi < 0` |
| Per-stat Brier 95% CI (points / rebounds / assists) | `ci_hi < 0` each |
| Bet-ledger total P&L (Kelly staking) | `>= 0` (KELLY_FRACTION=0.125, MAX_STAKE=0.02) |

## 3. Offline-Mode Implementation

### 3.1 Flag

`NBA_OFFLINE_MODE` (default: `FALSE`) is parsed from the environment in `config.R` via
`.cfg_env_flag("NBA_OFFLINE_MODE", default = FALSE)`. The config validator rejects non-logical values.

### 3.2 Guard location: `safe_load_lines` (NBAsimulation.R)

After the `cache_usable` block (which returns early if the cache has rows), a second guard intercepts
the fall-through to `scrape_prop_lines` when all of the following are true:

- `force_refresh == FALSE` (operator override always bypasses)
- `is_past_date == TRUE` (historical date only; current-day live runs are unaffected)
- `file.exists(cache_file)` (a cache file exists, even if it was empty)
- `NBA_OFFLINE_MODE == TRUE`

When triggered, `safe_load_lines` logs `offline_mode_blocked` and returns an empty tibble rather
than calling the live scraper. Execution path:

```
cache_usable? YES → .load_cached_lines → nrow>0 → return cached rows    (no change; already correct)
cache_usable? YES → .load_cached_lines → nrow==0 → [NEW] offline guard → return empty  (fix)
cache_usable? YES → .load_cached_lines → NULL    → [NEW] offline guard → return empty  (fix)
cache_usable? NO  → file.exists(cache) → [NEW] offline guard           (for missing mtime edge case)
              → (guard fires only when file.exists)
```

When `NBA_OFFLINE_MODE=FALSE` (default) the path is identical to the pre-Sprint-18 behaviour.

### 3.3 Force-refresh bypass

`force_refresh=TRUE` is checked **before** the offline guard; it always reaches `scrape_prop_lines`.
This preserves operator override semantics (e.g., `run_day.R --force-refresh`).

### 3.4 Unit tests (`tests/testthat/test-offline-mode.R`)

| Test | Asserts |
|------|---------|
| `NBA_OFFLINE_MODE=TRUE`, populated cache (past date) | returns cache rows; mock scrape NOT called |
| `NBA_OFFLINE_MODE=TRUE`, empty cache (past date) | returns empty; mock scrape NOT called |
| `NBA_OFFLINE_MODE=TRUE`, `force_refresh=TRUE` | mock scrape IS reached (guard bypassed) |
| `NBA_OFFLINE_MODE=FALSE`, empty cache | mock scrape IS reached (offline mode inactive) |
| `NBA_OFFLINE_MODE=TRUE`, current-day date | guard does not fire for is_past_date=FALSE |

## 4. Sweep Design

### 4.1 Grid

| Stat | Candidates | Production baseline |
|------|-----------|---------------------|
| points | 0.40, **0.50**, 0.60 | 0.50 |
| rebounds | 0.50, **0.57**, 0.65 | 0.57 |
| assists | 0.55, **0.60**, 0.70 | 0.60 |

9 non-baseline cells + 1 baseline = 10 total evaluation points.
Each non-baseline cell re-simulates the full cache window with the overridden stat mu,
while the other two stats remain at their production values.

### 4.2 Parameters

| Parameter | Value |
|-----------|-------|
| n_sim per game | 5000 (BACKTEST_TRIALS) |
| Cache window | All `data/cache/prop_lines_*.rds` before today (~110 dates) |
| Scoring metric | `metric_paired_comparison_block(block_mode="date", n_boot=1000)` |
| Comparison baseline | closing-line `market_prob_over` |
| Staking | fractional Kelly: KELLY_FRACTION=0.125, MAX_STAKE=0.02 |

### 4.3 Shadow snapshot dirs

Each cell writes to `data/snapshots_sprint18_<stat>_<value>/` (gitignored).
Production `data/snapshots/` is never overwritten: the script renames each prod snapshot to
a `.sprint18.bak` before calling `score_games_today`, then renames the output to the shadow dir
and restores the backup.

## 5. Smoke-Test Results

*(Run: `NBA_OFFLINE_MODE=true N_SIM_OVERRIDE=1500 N_DATES_OVERRIDE=5 Rscript scripts/sprint18_mu_resim.R`)*

**PENDING EXECUTION** — R runtime and historical prop cache not available in CI environment.
Expected wall-clock: 5 dates × 9 cells × ~5 s/date = ~3.75 min total.

| Metric | Sprint 17 (3 dates, live scrape) | Expected Sprint 18 (5 dates, offline) |
|--------|----------------------------------|---------------------------------------|
| Wall-clock per date | ~50 s | ~5 s |
| Per-cell total (5 dates) | ~250 s | ~25 s |

## 6. Full Sweep Results

*(Run: `NBA_OFFLINE_MODE=true Rscript scripts/sprint18_mu_resim.R`)*

**PENDING EXECUTION** — see `output/sprint18_mu_grid_results.csv` after sweep completes.

Expected wall-clock: 110 dates × 9 cells × ~5 s/date ≈ **82 min** total (~9 min/cell).

### 6.1 Aggregate Brier diff vs market (date-blocked, n_boot=1000)

| Cell | n | Brier diff | 95% CI | ci_hi < 0? |
|------|---|-----------|--------|-----------|
| baseline (production) | — | — | — | — |
| points = 0.40 | — | — | — | — |
| points = 0.60 | — | — | — | — |
| rebounds = 0.50 | — | — | — | — |
| rebounds = 0.65 | — | — | — | — |
| assists = 0.55 | — | — | — | — |
| assists = 0.70 | — | — | — | — |

### 6.2 Per-stat Brier diff

| Cell | Points diff [CI] | Rebounds diff [CI] | Assists diff [CI] |
|------|------------------|--------------------|-------------------|
| baseline | — | — | — |
| points = 0.40 | — | — | — |
| points = 0.60 | — | — | — |
| rebounds = 0.50 | — | — | — |
| rebounds = 0.65 | — | — | — |
| assists = 0.55 | — | — | — |
| assists = 0.70 | — | — | — |

### 6.3 Bet-ledger P&L (Kelly staking)

| Cell | n_bets | Total P&L | Mean P&L | pnl >= 0? |
|------|--------|-----------|----------|-----------|
| points = 0.40 | — | — | — | — |
| points = 0.60 | — | — | — | — |
| rebounds = 0.50 | — | — | — | — |
| rebounds = 0.65 | — | — | — | — |
| assists = 0.55 | — | — | — | — |
| assists = 0.70 | — | — | — | — |

## 7. Bar Verdict

**PENDING** — tables in §6 must be completed before a verdict can be rendered.

Per bar rules: a cell promotes to a `config.R` change only if ALL of:
- `agg ci_hi < 0`
- `pts ci_hi < 0`, `reb ci_hi < 0`, `ast ci_hi < 0`
- `pnl_total >= 0`

**If no cell clears**: ship this audit as a negative result. `MU_MARKET_SHRINKAGE_BY_STAT` in
`config.R` remains unchanged.

## 8. Decision

- [ ] Aggregate Brier 95% CI fully below 0: PENDING
- [ ] Points Brier 95% CI fully below 0: PENDING
- [ ] Rebounds Brier 95% CI fully below 0: PENDING
- [ ] Assists Brier 95% CI fully below 0: PENDING
- [ ] Bet-ledger total P&L >= 0: PENDING

**Disposition**: PENDING. Run `scripts/sprint18_mu_resim.R` with `NBA_OFFLINE_MODE=true` in
an environment with R + historical prop cache to populate §6 and make the §7 determination.

## 9. Caveats

1. **sweep isolation**: each cell varies one stat's mu while holding the other two at production
   defaults. A multi-stat joint optimum may differ from any single-stat winner.
2. **n_sim variance**: at n_sim=5000 per game, Monte-Carlo variance is low; CI width is dominated
   by inter-date variability, not simulation noise.
3. **CLV signal from Sprint 17**: Phase B found points is worst-CLV stat (mean −1101 bps, 7.5%
   positive CLV). The mu sweep cannot fix a fundamentally wrong pick *direction*; it only adjusts
   rate magnitude. Phase B's finding suggests the issue may be upstream of mu (blowout/usage
   adjustments, theta floors, or the negative-binomial shape assumption). A Brier improvement
   in mu=0.40 on points would reduce the magnitude of the wrong side rather than correct it.
4. **Production snapshot safety**: `scripts/sprint18_mu_resim.R` uses a `.sprint18.bak` rename
   protocol. If the script is killed mid-cell, orphaned `.bak` files must be restored manually.
   The script logs a warning when backups exist at startup.

## 10. Recommended Next Sprints

1. **Execute the sweep** in an environment with R ≥ 4.0 and a warmed prop-lines cache
   (`data/cache/prop_lines_*.rds`). Fill in §6 tables and render the §7 verdict.
2. **Investigate the points pick direction** — Sprint 17 Phase B found 92.5% of points picks have
   *negative* CLV. The mu sweep reduces rate compression but cannot flip pick direction.
   Investigate whether `prob_over_model_for_blend` for points is correct post-blowout-adjustment.
3. **Refresh opening-line ledger** — Sprint 17 opening ledger covers Apr 18–26 only (19 events).
   A full-window opening ledger would allow Phase B re-evaluation on 110+ days.

## 11. Verification Commands

```bash
# Offline-mode smoke (5 dates, n_sim=1500 — verify ~5s/date):
NBA_OFFLINE_MODE=true N_SIM_OVERRIDE=1500 N_DATES_OVERRIDE=5 Rscript scripts/sprint18_mu_resim.R

# Full sweep:
NBA_OFFLINE_MODE=true Rscript scripts/sprint18_mu_resim.R

# Test suite:
NBA_TEST_FAST_ONLY=true Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"

# EV balance audit:
Rscript scripts/audit_ev_balance.R

# Snapshot QA:
Rscript -e "source('R/always_on_site.R'); print(nba_snapshot_qa(readRDS('output/latest_snapshot.rds'))\$ok)"
```

Output files (written by sweep script):
- `output/sprint18_mu_grid_results.csv`
- `output/sprint18_mu_summary.json`
- `output/sprint18_mu_bet_ledger.csv`
- `data/snapshots_sprint18_<stat>_<value>/` (gitignored shadow snapshot dirs)
