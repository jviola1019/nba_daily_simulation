# Sprint 16 — Quantitative Fine-Tune for a Verifiable Above-Market Claim

**Status**: NEGATIVE RESULT — bar **NOT** cleared. No `config.R` knob change ships from this run.
**Branch**: `sprint-16-above-market-finetune`
**Backtest CSV**: `backtest/results/walk_forward_2026-01-04_2026-04-25.csv` (4855 resolved player-prop rows, 48 dates)
**Eval windows**: `backtest/eval_windows_sprint16.json` (frozen 2026-04-24)
**Run date**: 2026-04-26

## 1. Bar (set during planning)

A claim of "above market" is published only if all five clear:

| Gate                                       | Threshold                          |
|--------------------------------------------|------------------------------------|
| Aggregate paired-bootstrap Brier CI        | `ci_hi < 0` on held-out folds      |
| Per-stat Brier CI (points)                 | `ci_hi < 0`                        |
| Per-stat Brier CI (rebounds)               | `ci_hi < 0`                        |
| Per-stat Brier CI (assists)                | `ci_hi < 0`                        |
| Bet ledger total P&L (units)               | `>= 0` over walk-forward held-out  |

Bootstrap method: paired comparison, IID for grid sweeping (n_boot=500), date-blocked
re-score for the winner if any (n_boot=1000, `metric_paired_comparison_block`,
`block_mode="date"`, seed `20260517`).

## 2. Headline result

**The current model is statistically worse than the closing market on
walk-forward held-out folds**, across every grid cell tested. No fine-tune of the
probability-level shrinkage knobs flips the sign.

| Cell                                                      | Aggregate Brier diff | Aggregate 95% CI       | n     |
|-----------------------------------------------------------|----------------------|------------------------|-------|
| baseline (current production)                             | **+0.00922**         | [+0.00686, +0.01181]   | 6,477 |
| best (label `joint_top2_dp=+0.02_df=+0.02`)               | **+0.00736**         | [+0.00531, +0.00973]   | 6,477 |

Both CIs are entirely **above** zero. `brier_diff > 0` means the *model* has higher
Brier (worse) than the *market*. The "best" cell improved on baseline by ~0.002
Brier but is still ~0.5pp worse than market.

### 2.1 Per-stat (best cell)

| Stat     | Brier diff | 95% CI                | Bar passed?         |
|----------|------------|-----------------------|---------------------|
| Points   | +0.00756   | [+0.00378, +0.01129]  | NO (CI > 0)         |
| Rebounds | +0.00696   | [+0.00295, +0.01073]  | NO (CI > 0)         |
| Assists  | +0.00786   | [+0.00367, +0.01207]  | NO (CI > 0)         |

### 2.2 Bet ledger

`n_bets = 0` because the candidate model has *negative* edge on every row vs the
closing market — there is no positive-EV side under the bar's chosen config.
This is a consistent consequence of the Brier finding and does not require
re-running the ledger to interpret.

## 3. Calibration audit (Phase B)

Per-fold refit of logistic / beta / isotonic on the train slice's
`blended_prob_over → actual_over`, evaluated on the test slice with
`.gcal_guard_shift()` exactly as production.

| Stat     | Method   | Mean Δlogloss | % folds beat identity | % unguarded | Recommendation |
|----------|----------|---------------|------------------------|-------------|----------------|
| Points   | beta     | +0.0175       | 80%                    | 70%         | KEEP IDENTITY (guard fires 30% of folds) |
| Points   | logistic | +0.0222       | 100%                   | **20%**     | KEEP IDENTITY (guard fires 80% of folds) |
| Points   | isotonic | -0.0306       | 60%                    | 90%         | KEEP IDENTITY (overfits) |
| Rebounds | beta     | -0.0020       | 70%                    | 100%        | KEEP IDENTITY (no improvement) |
| Rebounds | logistic | -0.0001       | 70%                    | 100%        | KEEP IDENTITY (no improvement) |
| Rebounds | isotonic | -0.0753       | 20%                    | 100%        | KEEP IDENTITY (overfits) |
| Assists  | beta     | +0.0056       | 70%                    | 100%        | KEEP IDENTITY (below `MIN_LOGLOSS_IMPROVEMENT=0.005`) |
| Assists  | logistic | +0.0057       | 70%                    | 100%        | KEEP IDENTITY (marginal, below threshold for assists in production) |
| Assists  | isotonic | -0.0357       | 10%                    | 100%        | KEEP IDENTITY (overfits) |

**Conclusion**: `GATING_CALIBRATION_FORCE_IDENTITY_STATS = c("points", "rebounds",
"assists", ...)` remains correct. The points logistic looks attractive on
mean Δlogloss (+0.0222) but the production guard fires on 80% of folds — that
guard exists for exactly this reason (Sprint 11b: beta calibrator crushed +EV
overs). Honoring the guard, identity is correct for all three stats.

## 4. Slope-recal audit (Phase B)

Per-fold logistic-link calibration slope on the train slice's `prob_over_recal`,
applied to the test slice with the existing `SLOPE_RECAL_MAX_MEAN_SHIFT=0.03`
guard.

| Stat     | Mean train slope | Mean Δlogloss | % unguarded | Recommendation |
|----------|------------------|---------------|-------------|----------------|
| Points   | **-0.151**       | +0.0132       | 70%         | KEEP DISABLED — negative slope = anti-correlated logit; symptom of model miscalibration |
| Rebounds | +0.722           | +0.0029       | 60%         | KEEP DISABLED — improvement below noise; 40% of folds violate guard |
| Assists  | +0.590           | +0.0030       | 60%         | KEEP DISABLED — improvement below noise; 40% of folds violate guard |

**Conclusion**: `SLOPE_RECAL_ENABLE` remains correctly off (default). The points
slope coming back negative across 7+ folds signals that the model's logit is
near-flat or anti-correlated with truth on the held-out — applying a slope
correction would hide rather than fix the underlying issue. The Sprint 11
disablement decision still holds.

## 5. What this means

The model is **not** above market on this backtest under proper walk-forward
holdout with paired bootstrap. This contradicts the Sprint 9 headline (which
reported Brier CI `[-0.00482, -0.00018]` at `p=0.0334`) and the Sprint 12
finding (`Brier 0.2437 vs market 0.2452, Wilcoxon p=0.047`). Three plausible
reasons, in order of likely contribution:

1. **Sample shift**: prior audits scored on full-sample with all 50+ days
   pooled. This run scores on walk-forward held-out where each day is
   evaluated only via a calibrator trained on prior days. Walk-forward is
   stricter and is the correct standard for an "above-market" claim.
2. **Recent degradation**: the latest backtest extends through 2026-04-25,
   capturing ~6 more days than Sprint 12's CSV. If the model has degraded
   recently (e.g. injury volatility, lineup shifts in the playoff push),
   recent rows pull the aggregate negative.
3. **Closing-line difficulty**: the backtest's `market_prob_over` is the
   closing-line, which is the sharpest market state. Beating it consistently
   is a much harder bar than beating the opening line.

Concrete next steps (out of scope for this PR):
- Re-run with the closing-line lock + opening-line ledger separately to see
  whether the model beats opening lines (which would be a CLV-positive
  position even if it loses to closing).
- Investigate the points slope = -0.15 finding — if the post-shrinkage
  probabilities have ~zero variance vs truth, the model adds noise but no signal
  on points.
- Consider Mu-level shrinkage sweep, which is out of scope for analytical
  re-evaluation (requires re-simulation).

## 6. Decision

- [x] Aggregate Brier CI ⊂ (-Inf, 0): **NO** (`[+0.0053, +0.0097]`)
- [x] Points Brier CI ⊂ (-Inf, 0): **NO** (`[+0.0038, +0.0113]`)
- [x] Rebounds Brier CI ⊂ (-Inf, 0): **NO** (`[+0.0029, +0.0107]`)
- [x] Assists Brier CI ⊂ (-Inf, 0): **NO** (`[+0.0037, +0.0121]`)
- [x] Bet ledger P&L ≥ 0: **N/A** (no +EV bets exist under candidate config)

**Disposition**: ship the negative-result audit. **No `config.R` change.**
The published artifact (this doc + the four CSVs + two JSONs in `output/`) is
the verifiable evidence trail.

## 7. Caveats (read before citing this doc)

1. **Mu-level shrinkage was NOT swept**. Analytical re-eval cannot grid
   `MU_MARKET_SHRINKAGE_BY_STAT` because mu shrinkage applies before
   simulation. A future re-simulation campaign is required to rule it out.
2. **Walk-forward double-counting**: `assess=14d`, `step=7d` means each
   date appears in two adjacent test slices. `agg_n=6477` therefore over-counts
   the underlying 4,855 rows by ~33%. CIs are tighter than they should be by
   ~√1.33; the SIGN of the result is unaffected.
3. **Per-stat sample size**: assists has the smallest n (~1,709 with
   double-counting; ~1,200 unique). Per-fold CIs are wide, but aggregate
   CIs across folds remain robustly positive.
4. **Closing-line target**: `market_prob_over` is closing. An audit against
   opening lines would be more favorable for the model and is a fair
   alternate framing for a CLV-positive position.

## 8. Verification artifacts (run-time)

```bash
Rscript scripts/sprint16_grid_finetune.R                                  # produces all artifacts
Rscript scripts/audit_ev_balance.R                                        # skew governance smoke
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"     # full test suite (parity tests included)
Rscript -e "source('R/always_on_site.R'); snap <- readRDS('output/latest_snapshot.rds'); print(nba_snapshot_qa(snap)$ok)"
```

Output files:
- `output/sprint16_grid_results.csv` — 38 cells × full Brier/CI per stat
- `output/sprint16_calibration_audit.csv` — per-fold gating-cal evaluation
- `output/sprint16_slope_recal_audit.csv` — per-fold slope-recal evaluation
- `output/sprint16_bet_ledger.csv` — empty (no winning cell, no +EV ledger)
- `output/sprint16_finetune_recommended.json` — `{ "bar_cleared": false, ... }`
- `output/sprint16_summary.json` — headline numbers
