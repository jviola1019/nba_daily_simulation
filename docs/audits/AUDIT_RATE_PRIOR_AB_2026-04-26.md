# Rate Prior A/B Analysis (2026-04-26)

## Scope
- Source: `walk_forward_2026-01-04_2026-04-25.csv`
- Resolved prop rows: 4855
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=1316)
- Actual over rate: 0.480
- Raw model: mean=0.437 bias=-0.0434 brier=0.2573
- Calibrated: mean=0.437 bias=-0.0434 brier=0.2573
- Blended: mean=0.471 bias=-0.0088 brier=0.2508
- Recal: mean=0.474 bias=-0.0063 brier=0.2497
- Market: mean=0.496 bias=+0.0163 brier=0.2450

### points (n=1842)
- Actual over rate: 0.477
- Raw model: mean=0.423 bias=-0.0546 brier=0.2760
- Calibrated: mean=0.423 bias=-0.0546 brier=0.2760
- Blended: mean=0.502 bias=+0.0245 brier=0.2636
- Recal: mean=0.503 bias=+0.0259 brier=0.2589
- Market: mean=0.500 bias=+0.0225 brier=0.2497

### rebounds (n=1697)
- Actual over rate: 0.490
- Raw model: mean=0.437 bias=-0.0530 brier=0.2632
- Calibrated: mean=0.437 bias=-0.0530 brier=0.2632
- Blended: mean=0.490 bias=-0.0005 brier=0.2522
- Recal: mean=0.490 bias=-0.0004 brier=0.2514
- Market: mean=0.496 bias=+0.0053 brier=0.2496

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.323, points=0.682, rebounds=0.431

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4427 | -0.0375 | -0.00029 | 0.2505 |
| -0.010 | 0.4494 | -0.0308 | -0.00072 | 0.2501 |
| +0.000 | 0.4561 | -0.0241 | -0.00106 | 0.2498 |
| +0.010 | 0.4629 | -0.0173 | -0.00134 | 0.2495 |
| +0.020 | 0.4697 | -0.0106 | -0.00153 | 0.2493 |
| +0.030 | 0.4764 | -0.0038 | -0.00162 | 0.2492 |
| +0.050 | 0.4900 | +0.0097 | -0.00154 | 0.2493 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4689 | -0.0083 | -0.01212 | 0.2515 |
| -0.010 | 0.4720 | -0.0052 | -0.01214 | 0.2515 |
| +0.000 | 0.4751 | -0.0021 | -0.01214 | 0.2515 |
| +0.010 | 0.4783 | +0.0011 | -0.01214 | 0.2515 |
| +0.020 | 0.4815 | +0.0043 | -0.01212 | 0.2515 |
| +0.030 | 0.4847 | +0.0075 | -0.01209 | 0.2515 |
| +0.050 | 0.4910 | +0.0138 | -0.01195 | 0.2517 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4510 | -0.0392 | +0.00189 | 0.2541 |
| -0.010 | 0.4567 | -0.0336 | +0.00151 | 0.2537 |
| +0.000 | 0.4624 | -0.0279 | +0.00117 | 0.2534 |
| +0.010 | 0.4681 | -0.0222 | +0.00088 | 0.2531 |
| +0.020 | 0.4738 | -0.0165 | +0.00066 | 0.2529 |
| +0.030 | 0.4794 | -0.0108 | +0.00051 | 0.2527 |
| +0.050 | 0.4908 | +0.0006 | +0.00039 | 0.2526 |

## Conclusion
- Overall best tested shift: `+0.030` with mean `delta_brier=-0.00440` across points/rebounds/assists.
- `assists`: best tested shift `+0.030` (`delta_brier=-0.00162`, blend_bias=-0.0038`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `+0.010` (`delta_brier=-0.01214`, blend_bias=+0.0011`) -> higher raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.050` (`delta_brier=+0.00039`, blend_bias=+0.0006`) -> no tested shift beats the current baseline.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

