# Canonical Contract — `pricing_output`

**Scope.** Model-priced row emitted by `NBAmarket.R` (after simulation,
shrinkage, gating calibration, identity-override, and edge clamping).
Consumed by `build_player_recommendations()` and the snapshot builder.

## Required columns (superset of `prop_line`)

All fields from [prop_line.md](prop_line.md) plus the pricing block:

| column | type | notes |
|---|---|---|
| `model_prob` | numeric `[0,1]` | Final blended model probability after shrinkage + identity-override. |
| `raw_model_prob` | numeric `[0,1]` | Pre-shrinkage model estimate (reference only; never used for EV). |
| `market_prob` | numeric `[0,1]` | Devigged market-implied probability for the same side. |
| `raw_edge` | numeric | **Unclamped** `model_prob − market_prob`. Sprint 15 rank input. |
| `clamped_edge` | numeric | `sign(raw_edge) * min(abs(raw_edge), MAX_PROP_EDGE)` (default 0.08). |
| `ev` | numeric | Governed EV from `nba_expected_value_units(clamped_prob, odds)`, clamped to `MAX_DISPLAY_EV`. |
| `calibration_tier` | character | `raw`, `market_shrunk`, or `recal` (gating-calibration branch actually applied). |

### Back-compat

`edge` is retained as an alias of `clamped_edge`. Downstream code MAY
continue reading `edge`, but the Sprint 15+ source of truth is
`clamped_edge` (and the unclamped signal is `raw_edge`).

## Invariants

1. `0 ≤ model_prob ≤ 1` and `0 ≤ market_prob ≤ 1`.
2. `abs(clamped_edge) ≤ MAX_PROP_EDGE` by construction.
3. `abs(raw_edge) ≥ abs(clamped_edge)` (strict inequality iff the clamp
   fired).
4. `sign(raw_edge) == sign(clamped_edge)` whenever `raw_edge ≠ 0`.
5. If `clamped_edge > 0` and odds < 0, EV can still be negative (the
   clamp does not guarantee profitability).
6. `calibration_tier` is reported for every row — missing tier = pipeline
   bug (the default branch is `raw`).

## Validation entry point

`validate_pricing_output_rows()` in `R/schema_validators.R`.
