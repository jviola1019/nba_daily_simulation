# Evaluation Methods

## CLI

Primary command:

```bash
Rscript scripts/evaluate_model.R --start=YYYY-MM-DD --end=YYYY-MM-DD --domain=player_props --out=output/eval_latest --cv=walk_forward --seed=42 --perm_n=2000 --boot_n=1000
```

Options:
- `--start` / `--end`: inclusive backtest date window
- `--domain`: currently `player_props`
- `--out`: output directory (default `output/eval_latest`)
- `--cv`: `walk_forward` (default) or `blocked_kfold`
- `--seed`: deterministic seed for permutation/bootstrap diagnostics
- `--perm_n`: number of permutation draws for edge-uplift test
- `--boot_n`: number of bootstrap draws for metric-difference confidence intervals
- `KEEP_EVAL_HISTORY=true` to keep timestamped history snapshots
- `EVAL_HISTORY_RETENTION=<N>` retention cap for history folders

## Data Source for Evaluation

- Reads `backtest/results/walk_forward_*.csv`
- Filters to resolved non-push labels in requested date window
- Uses:
  - `p_market`: `market_prob_over` (or no-vig implied from odds if missing)
  - `p_model_raw`: `prob_over`
  - `p_model_cal`: `prob_over_recal` -> `prob_over_cal` -> `prob_over`
  - `p_blended`: `blended_prob_over` fallback chain

## Core Metrics

Computed for `market`, `model`, and `blended`:
- Brier score
- Log loss
- ECE (10 bins)
- Calibration slope/intercept (`glm(actual ~ qlogis(p))`)
- Directional accuracy
- Binomial p-value vs 0.5 directional baseline

Edge diagnostics:
- Hit-rate / precision by edge buckets: `0-2%`, `2-5%`, `5-10%`, `10%+`
- Recall share by edge bucket
- Precision@K on top absolute edges (`K=25,50,100`)
- Paired logloss tests:
  - model vs market
  - blended vs market
  - blended vs model
- Permutation test for edge-uplift (`|edge|>=5%` vs `|edge|<2%`)
- Bootstrap confidence intervals for brier/logloss differences
- Structure diagnostic (`anova(null, full, test='Chisq')`) with player/team/opponent factors

CLV:
- If closing probability fields are present, computes CLV delta.
- Otherwise reports explicit unavailable reason.

## Cross-Validation

Leakage-safe by design:
- `walk_forward`: expanding train window, forward test blocks
- `blocked_kfold`: contiguous time blocks with train dates strictly earlier than test block

Leakage guard:
- Evaluation aborts if any split has `max(train_date) >= min(test_date)`.

Model comparison table includes:
- `market` baseline
- `model` baseline
- `blended` baseline
- `glm` learned baseline

## Output Artifacts

Written to `output/eval_latest` (overwrite-by-default):
- `metrics_summary.csv`
- `metrics_by_bucket.csv`
- `calibration_plot_data.csv`
- `model_comparison.csv`
- `stat_tests.csv`
- `eval_context_latest.txt`
- `eval_report_latest.html`

Optional history:
- `output/eval_history/eval_YYYYMMDD_HHMMSS/` (only when `KEEP_EVAL_HISTORY=true`)
