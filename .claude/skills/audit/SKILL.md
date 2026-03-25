---
name: audit
description: List and run NBA model audit scripts (EV balance, skew, calibration, probability buckets)
disable-model-invocation: true
---

# Audit Runner

Run one of the audit scripts in `scripts/`.

## Usage
- `/audit` — List all available audit scripts with descriptions
- `/audit ev-balance` — Run the EV balance audit
- `/audit skew` — Run the over/under skew audit

## Available Audits

| Shortcut | Script | What it checks |
|----------|--------|----------------|
| ev-balance | audit_ev_balance.R | Backtest EV/calibration (4 CSVs + markdown) |
| skew | audit_over_under_skew.R | Side-skew with freshness bucketing + Fisher tests |
| ev-decomp | audit_ev_skew_decomposition.R | Three-way EV gap analysis |
| math | audit_math.R | Mathematical consistency checks |
| live-vs-pre | audit_live_vs_pregame.R | Live vs pregame comparison |
| probability | audit_probability_buckets.R | Probability bucket calibration |
| rate-prior | audit_rate_prior_ab.R | Rate prior A/B comparison |
| shrinkage | audit_per_stat_shrinkage.R | Per-stat shrinkage analysis |
| stat-tests | audit_skew_stat_tests.R | Statistical skew significance |
| team-ab | audit_team_markets_ab.R | Team markets A/B comparison |

## Steps
1. If no argument: list the table above and ask which audit to run
2. If argument given: match the shortcut to the script name
3. Run: `Rscript scripts/<script>.R` from project root
4. Report output location and key findings
5. If the audit produces CSV files, summarize the key metrics
