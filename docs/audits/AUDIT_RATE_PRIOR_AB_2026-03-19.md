# Rate Prior A/B Analysis (2026-03-19)

## Scope
- Source: `walk_forward_2026-01-04_2026-03-17.csv`
- Resolved prop rows: 3007
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=767)
- Actual over rate: 0.476
- Raw model: mean=0.427 bias=-0.0486 brier=0.2461
- Calibrated: mean=0.427 bias=-0.0486 brier=0.2461
- Blended: mean=0.456 bias=-0.0198 brier=0.2413
- Recal: mean=0.456 bias=-0.0198 brier=0.2413
- Market: mean=0.498 bias=+0.0222 brier=0.2432

### points (n=1179)
- Actual over rate: 0.482
- Raw model: mean=0.396 bias=-0.0861 brier=0.2692
- Calibrated: mean=0.396 bias=-0.0861 brier=0.2692
- Blended: mean=0.460 bias=-0.0214 brier=0.2553
- Recal: mean=0.460 bias=-0.0214 brier=0.2553
- Market: mean=0.499 bias=+0.0170 brier=0.2485

### rebounds (n=1061)
- Actual over rate: 0.463
- Raw model: mean=0.413 bias=-0.0497 brier=0.2596
- Calibrated: mean=0.413 bias=-0.0497 brier=0.2596
- Blended: mean=0.449 bias=-0.0140 brier=0.2502
- Recal: mean=0.449 bias=-0.0140 brier=0.2502
- Market: mean=0.496 bias=+0.0328 brier=0.2475

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.340, points=0.376, rebounds=0.366

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4382 | -0.0377 | +0.00079 | 0.2421 |
| -0.010 | 0.4448 | -0.0311 | +0.00032 | 0.2416 |
| +0.000 | 0.4513 | -0.0246 | -0.00006 | 0.2412 |
| +0.010 | 0.4579 | -0.0180 | -0.00034 | 0.2410 |
| +0.020 | 0.4645 | -0.0114 | -0.00053 | 0.2408 |
| +0.030 | 0.4711 | -0.0048 | -0.00064 | 0.2407 |
| +0.050 | 0.4843 | +0.0084 | -0.00059 | 0.2407 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4220 | -0.0598 | -0.00006 | 0.2552 |
| -0.010 | 0.4282 | -0.0536 | -0.00074 | 0.2545 |
| +0.000 | 0.4343 | -0.0474 | -0.00135 | 0.2539 |
| +0.010 | 0.4406 | -0.0412 | -0.00190 | 0.2534 |
| +0.020 | 0.4468 | -0.0349 | -0.00238 | 0.2529 |
| +0.030 | 0.4531 | -0.0287 | -0.00277 | 0.2525 |
| +0.050 | 0.4656 | -0.0162 | -0.00333 | 0.2519 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4306 | -0.0321 | +0.00017 | 0.2504 |
| -0.010 | 0.4370 | -0.0258 | -0.00018 | 0.2500 |
| +0.000 | 0.4433 | -0.0195 | -0.00045 | 0.2498 |
| +0.010 | 0.4496 | -0.0131 | -0.00066 | 0.2496 |
| +0.020 | 0.4560 | -0.0068 | -0.00079 | 0.2494 |
| +0.030 | 0.4623 | -0.0005 | -0.00083 | 0.2494 |
| +0.050 | 0.4750 | +0.0122 | -0.00068 | 0.2495 |

## Conclusion
- Overall best tested shift: `+0.050` with mean `delta_brier=-0.00154` across points/rebounds/assists.
- `assists`: best tested shift `+0.030` (`delta_brier=-0.00064`, blend_bias=-0.0048`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `+0.050` (`delta_brier=-0.00333`, blend_bias=-0.0162`) -> higher raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.030` (`delta_brier=-0.00083`, blend_bias=-0.0005`) -> higher raw prob_over improves blended accuracy.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

