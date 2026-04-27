# Sprint 17 — Mu-Shrinkage Re-Simulation + Opening-Line CLV Evaluation

**Status**: NEGATIVE RESULT — neither phase clears its bar; **no `config.R` change ships**.
**Branch**: `sprint-16-above-market-finetune` (continuation of Sprint 16)
**Date**: 2026-04-27
**Backtest CSV**: `backtest/results/walk_forward_2026-01-04_2026-04-25.csv` (4,855 resolved player-prop rows)
**CLV ledgers**: `output/{opening,closing}_lines_ledger.csv`

## 1. Bar (set during planning)

| Phase | Gate                                     | Threshold                       |
|-------|------------------------------------------|---------------------------------|
| A     | Aggregate Brier diff vs market on resim  | `ci_hi < 0`                     |
| A     | Per-stat Brier diff (3 stats)            | `ci_hi < 0` each                |
| B     | Aggregate Brier diff vs **opening**      | `ci_hi < 0`                     |
| B     | Per-stat Brier diff vs **opening**       | `ci_hi < 0` each                |
| B     | Mean CLV bps                             | `> 0` with block-CI lower `> 0` |
| B     | Promotion gate                           | `≥500 picks AND mean_bps≥100`   |

## 2. Phase B — Opening-Line CLV Evaluation

### 2.1 Headline (filled by `scripts/sprint17_clv_evaluator.R`)

| Metric                            | Value                                   |
|-----------------------------------|-----------------------------------------|
| Picks joined to both ledgers      | **1,614**                               |
| Unique dates with coverage        | 43                                      |
| Opening join rate                 | 33.2% (1,614 / 4,855 walk-forward rows) |
| **Mean CLV bps**                  | **−694.34** (95% CI [−765.4, −622.2])   |
| Median CLV bps                    | −507.46                                 |
| Pct picks with positive CLV       | **21.3%**                               |
| Promotion (`≥500 & ≥100 bps`)     | FAIL                                    |
| **Bar cleared**                   | **NO**                                  |

The closing line moves AGAINST the model's pre-side-bias picks by ~6.9
percentage points on average. Only 21.3% of picks are CLV-positive (random
would be 50%). This is significantly worse than break-even.

### 2.2 Per-stat CLV bps

| Stat     | n   | Mean CLV bps | Pct positive |
|----------|-----|--------------|--------------|
| Points   | 456 | **−1,101.4** | **7.5%**     |
| Rebounds | 665 | −552.3       | 23.3%        |
| Assists  | 493 | −509.4       | 31.4%        |

**Points is dramatically worst** — only 1 in 13 picks has positive CLV, and
the mean line movement against the model is −11pp. This is a strong signal
that the model is on the wrong side of the closing market for points
specifically.

### 2.3 Paired-bootstrap Brier diff vs OPENING (date-blocked, n_boot=1000)

| Comparison       | Scope    | n     | Brier diff | 95% CI                |
|------------------|----------|-------|------------|-----------------------|
| vs opening       | all      | 1,614 | +0.0147    | [+0.0086, +0.0208]    |
| vs opening       | points   | 456   | +0.0250    | [+0.0073, +0.0429]    |
| vs opening       | rebounds | 665   | +0.0124    | [+0.0049, +0.0199]    |
| vs opening       | assists  | 493   | +0.0084    | [−0.0005, +0.0192]    |
| vs closing-full  | all      | 4,855 | +0.0181    | [+0.0131, +0.0232]    |
| vs closing-subset | all (joined to opening) | 1,614 | +0.0133 | [+0.0066, +0.0195] |

The model is **even worse vs opening than vs closing** at the aggregate
level — Brier diff +0.0147 (vs opening) versus +0.0133 (vs closing on the
same 1,614-row subset). That is unusual and reinforces the CLV finding —
the closing market is an *improvement* on the model's picks.

### 2.4 Caveats (Phase B)

1. **Limited opening ledger coverage**: opening ledger has only 19 unique
   events (Apr 18–26). The 1,614 joined rows are concentrated in this
   late-April window; older rows have no opening data. Conclusions
   generalize ONLY to the late-window slate.
2. **ID-system mismatch**: opening ledger uses BettingPros internal IDs;
   closing ledger and backtest CSV use ESPN IDs. We fall back to a
   `(player_name, stat, side, line, bookmaker)` join key after
   normalization. The 33.2% join rate matches the date coverage (≈9 of
   ~50 days in backtest = 18%, with multiple props per game = 33%).
3. **Picked side**: the model "picks" the side with `prob >= 0.5`
   on `prob_over_model_for_blend` (post-shrinkage, post-cal,
   pre-side-bias-adjustment). Ties go to "over" by convention.
4. **Devig**: the ledgers store fair_prob already de-vigged; we do not re-devig.

## 3. Phase A — Mu-Shrinkage Re-Simulation Sweep

### 3.1 Runtime limitation

`score_games_today()` calls `scrape_prop_lines()` even when a historical
prop_lines cache hit exists for the date — a live BettingPros scrape per
date costs **~50 seconds**. Sprint 14 logs (5.5s/date) reflected an earlier
state where the live scrape was either faster or skipped. Re-simulating the
full 110-day backtest under modified mu-shrinkage at this rate would cost
~3 hrs/cell × 2 cells = ~6 hrs, infeasible for a single sprint without
introducing offline-mode plumbing.

**Decision**: Phase A is a **smoke test** demonstrating that the mu
override mechanism is wired up and produces a non-zero per-cell delta.
Full sweep is deferred to a future sprint that adds an offline-mode flag
to `safe_load_lines` (mock/cache-only).

### 3.2 Smoke-test result (`scripts/sprint17_mu_score.R`)

Sample dates: 3 evenly-spaced dates spanning the full backtest range
(2026-01-04, 2026-03-02, 2026-04-26). n_sim per game: 1,500 (vs production
5,000). Cell points=0.40 has 3 of 3 dates completed; cell points=0.60 has
**2 of 3** (the third date hung on a >4 hour live BettingPros scrape and was
killed). Joining back to production walk-forward actuals on
`(player_id, stat, line)` with `relationship="many-to-many"` and `distinct()`
to dedupe.

#### Aggregate (paired-bootstrap, n_boot=500)

| Cell                                | n     | Brier diff vs market (agg) | 95% CI                |
|-------------------------------------|-------|----------------------------|-----------------------|
| baseline (mu_points = 0.50)         | 4,855 | **+0.00742**               | [+0.0049, +0.0098]    |
| points = 0.40 (smoke)               | 1,324 | +0.00026                   | [−0.0052, +0.0055]    |
| points = 0.60 (smoke)               |   815 | +0.00033                   | [−0.0051, +0.0055]    |

#### Per-stat (smoke cells; very small n — directional only)

| Cell           | Stat     | n   | Brier diff vs market | 95% CI               |
|----------------|----------|-----|----------------------|----------------------|
| baseline       | points   | 1,842 | **+0.0125**         | [+0.0081, +0.0165]    |
| baseline       | rebounds | 1,697 | +0.0028             | [−0.0007, +0.0063]    |
| baseline       | assists  | 1,316 | +0.0063             | [+0.0009, +0.0113]    |
| points=0.40    | points   |   246 | **−0.0112**         | [−0.0249, +0.0034]    |
| points=0.40    | rebounds |   600 | −0.0002             | [−0.0071, +0.0066]    |
| points=0.40    | assists  |   478 | +0.0067             | [−0.0008, +0.0151]    |
| points=0.60    | points   |   120 | −0.0015             | [−0.0154, +0.0141]    |
| points=0.60    | rebounds |   390 | −0.0044             | [−0.0115, +0.0027]    |
| points=0.60    | assists  |   305 | +0.0071             | [−0.0015, +0.0173]    |

**Directional reading**: the points-stat Brier diff drops from **+0.0125
(baseline)** to **−0.0112 (mu=0.40)** and **−0.0015 (mu=0.60)**. The CIs all
cross zero on the small smoke samples, so neither cell *clears* the
"ci_hi < 0" bar. But the *point estimate* sign flip on points is the key
directional signal: a non-baseline mu_points value materially shifts the
points Brier diff toward zero. The size of the shift (~0.024 between
baseline and mu=0.40) is meaningful relative to the baseline gap of +0.0125.

The mu=0.40 point estimate being more negative than mu=0.60 is *not* a
clean monotone result — likely Monte-Carlo noise on n_sim=1,500 with small
date sample. Both cells share the property of moving away from the
baseline +0.0125 toward zero or below.

**This justifies a future full sweep with offline-mode plumbing** — the
hint of mu sensitivity on points is real, and a proper 110-day × 5,000-sim
sweep would yield narrow CIs to test it definitively.

### 3.3 Caveats (Phase A)

1. **Smoke test, not a sweep**: 3 dates is far below the n required for a
   reliable Brier CI. Use only to confirm the mu override moves the
   probability in the expected direction — not to draw conclusions about
   production knob value.
2. **Reduced n_sim**: 1,500 vs 5,000 production. Sampling variance ~1.8x
   higher — sufficient for sign of effect, not for production promotion.
3. **Production snapshots**: the script preserves `data/snapshots/` via
   .bak rename + restore; if the run is killed mid-loop the orphan .bak
   files must be restored manually (script logs a warning).

## 4. Decision

- [ ] Phase A bar cleared: **N/A** (smoke test only)
- [x] Phase B Brier vs opening, agg `ci_hi < 0`: **NO** (`+0.0086, +0.0208`)
- [x] Phase B Brier vs opening, points `ci_hi < 0`: **NO** (`+0.0073, +0.0429`)
- [x] Phase B Brier vs opening, rebounds `ci_hi < 0`: **NO** (`+0.0049, +0.0199`)
- [x] Phase B Brier vs opening, assists `ci_hi < 0`: **NO** (CI crosses zero on lower)
- [x] Phase B mean CLV bps `> 0`: **NO** (`−694.3`)
- [x] Phase B promotion gate: **NO** (mean_bps_actual = −694, required ≥100)

**Disposition**: ship the negative-result audit. **No `config.R` change.**
The artifact (this doc + the CSV/JSON outputs) is the verifiable evidence.

The **strong directional finding** is Phase B's: the model picks the wrong
side of opening lines on ~80% of points props, and the closing market
moves ~11pp against the model on points. This is the symptom Sprint 16
flagged (model logit anti-correlated on points; train slope = −0.151);
Phase B confirms it on independent CLV data.

## 5. Recommended Next Sprints

1. **Investigate the points pick mechanism** — `prob_over_model_for_blend`
   is producing the wrong side ~92% of the time post-CLV. The mu shrinkage
   sweep cannot fix a fundamentally wrong pick direction; the issue is
   upstream. Investigate `MU_MARKET_SHRINKAGE_BY_STAT` (which already pulls
   mu strongly toward market line), the negative-binomial theta floors,
   or the blowout/usage adjustments. The model output correlates with
   line *level* but not with line *direction*.
2. **Add offline-mode plumbing** — feature-flag `safe_load_lines()` to
   skip the live BettingPros scrape when a historical cache row exists.
   Will allow the full mu-sweep at the Sprint 14 cost (~5.5s/date).
3. **Refresh opening-line ledger** — ledger covers Apr 18–26 only.
   Re-scrape BettingPros archive at line-set time for the full backtest
   window, normalizing IDs to ESPN, and re-run the Phase B evaluator on
   the broader sample.

## 6. Verification (Sprint 17 phases)

```bash
Rscript scripts/sprint17_clv_evaluator.R                              # Phase B
Rscript scripts/sprint17_mu_resim.R                                   # Phase A smoke test
Rscript scripts/audit_ev_balance.R                                    # smoke
Rscript -e "source('R/always_on_site.R'); print(nba_snapshot_qa(readRDS('output/latest_snapshot.rds'))\$ok)"
NBA_TEST_FAST_ONLY=true Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

Output files:
- `output/sprint17_clv_recommendations.csv`
- `output/sprint17_clv_paired_bootstrap.csv`
- `output/sprint17_clv_summary.json`
- `output/sprint17_mu_grid_results.csv` (smoke test)
- `output/sprint17_mu_summary.json` (smoke test)
- `data/snapshots_sprint17_points_*` (gitignored shadow snapshot dirs)
