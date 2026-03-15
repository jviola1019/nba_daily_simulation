# Audit: Accuracy Improvements (Brier / LogLoss)

Date: 2026-03-05
Evaluation window: `2026-02-19` to `2026-03-05`

Runs:

- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-05 --domain=player_props --out=output/eval_latest/sprint_player_props`
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-05 --domain=team_markets --out=output/eval_latest/sprint_team_markets`
- `Rscript scripts/evaluate_model.R --start=2026-02-19 --end=2026-03-05 --domain=overall --out=output/eval_latest/sprint_overall`

## 1) Core Metrics

### Player Props (`n=1572`)

- Market: Brier `0.248`, LogLoss `0.688`, DirAcc `0.535`
- Model: Brier `0.245`, LogLoss `0.682`, DirAcc `0.545`
- Blended: Brier `0.245`, LogLoss `0.683`, DirAcc `0.551`

Significance (`stat_tests.csv`):

- paired logloss model vs market: diff `-0.00572`, p `0.0208` (significant improvement)
- bootstrap CI model vs market logloss: `[-0.010661, -0.000518]` (excludes 0)

### Team Markets (`n=114`)

- Market: Brier `0.222`, LogLoss `0.629`, DirAcc `0.623`
- Model/Blended: Brier `0.232`, LogLoss `0.652`, DirAcc `0.623`

Significance:

- model vs market logloss diff `+0.0227`, p `0.0991` (not significant at 0.05)
- bootstrap CI includes/near zero region for model comparison; no promotion justified

### Overall (`n=1686`)

- Market: Brier `0.246`, LogLoss `0.684`, DirAcc `0.541`
- Model: Brier `0.244`, LogLoss `0.680`, DirAcc `0.550`
- Blended: Brier `0.244`, LogLoss `0.681`, DirAcc `0.556`

Significance:

- model vs market paired logloss p `0.127` (not significant)
- blended vs market paired logloss p `0.299` (not significant)

## 2) Promotion Decision Under Strict Significance Gate

Applied rule: only claim/persist improvements when paired tests + bootstrap CI support non-worse/improved outcomes out-of-sample.

Result:

- Player props: improvement supported (model vs market).
- Team markets: no statistically supported improvement; baseline retained.
- Overall: numerical gains present but not significant; no forced promotion.

## 3) Cross-Tab Accuracy Consistency (HTML)

`output/nba_latest.html` now includes the same backtesting consistency note/table in both:

- `Statistics` tab
- `Overall Accuracy` tab

Observed latest cross-tab deltas are near zero (same resolved non-push base and domain-correct published probability semantics):

- Directional Accuracy delta: `-0.000490`
- Brier delta: `+0.000004`
- LogLoss delta: `+0.000024`
- Resolved rows delta: `0`

## 4) Governance Integrity

- No synthetic outcomes/lines used.
- No publish threshold relaxation.
- Probability semantics remain domain-specific and governed.
