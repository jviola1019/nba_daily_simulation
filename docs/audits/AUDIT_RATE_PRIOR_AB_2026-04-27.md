# Rate Prior A/B Analysis (2026-04-27)

## Scope
- Source: `walk_forward_2026-01-04_2026-04-26.csv`
- Resolved prop rows: 4967
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=1347)
- Actual over rate: 0.480
- Raw model: mean=0.438 bias=-0.0423 brier=0.2572
- Calibrated: mean=0.438 bias=-0.0423 brier=0.2572
- Blended: mean=0.472 bias=-0.0084 brier=0.2507
- Recal: mean=0.474 bias=-0.0058 brier=0.2496
- Market: mean=0.497 bias=+0.0164 brier=0.2447

### points (n=1884)
- Actual over rate: 0.477
- Raw model: mean=0.424 bias=-0.0529 brier=0.2768
- Calibrated: mean=0.424 bias=-0.0529 brier=0.2768
- Blended: mean=0.501 bias=+0.0246 brier=0.2643
- Recal: mean=0.503 bias=+0.0264 brier=0.2591
- Market: mean=0.500 bias=+0.0229 brier=0.2498

### rebounds (n=1736)
- Actual over rate: 0.492
- Raw model: mean=0.438 bias=-0.0539 brier=0.2628
- Calibrated: mean=0.438 bias=-0.0539 brier=0.2628
- Blended: mean=0.490 bias=-0.0023 brier=0.2520
- Recal: mean=0.490 bias=-0.0022 brier=0.2511
- Market: mean=0.496 bias=+0.0040 brier=0.2493

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.318, points=0.665, rebounds=0.411

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4431 | -0.0372 | -0.00020 | 0.2505 |
| -0.010 | 0.4499 | -0.0304 | -0.00063 | 0.2501 |
| +0.000 | 0.4567 | -0.0236 | -0.00097 | 0.2497 |
| +0.010 | 0.4635 | -0.0168 | -0.00124 | 0.2495 |
| +0.020 | 0.4703 | -0.0100 | -0.00143 | 0.2493 |
| +0.030 | 0.4772 | -0.0032 | -0.00152 | 0.2492 |
| +0.050 | 0.4908 | +0.0105 | -0.00142 | 0.2493 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4676 | -0.0090 | -0.01215 | 0.2521 |
| -0.010 | 0.4709 | -0.0058 | -0.01217 | 0.2521 |
| +0.000 | 0.4742 | -0.0025 | -0.01217 | 0.2521 |
| +0.010 | 0.4775 | +0.0009 | -0.01218 | 0.2521 |
| +0.020 | 0.4809 | +0.0042 | -0.01216 | 0.2521 |
| +0.030 | 0.4842 | +0.0076 | -0.01212 | 0.2521 |
| +0.050 | 0.4909 | +0.0143 | -0.01197 | 0.2523 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4501 | -0.0419 | +0.00224 | 0.2542 |
| -0.010 | 0.4559 | -0.0360 | +0.00181 | 0.2538 |
| +0.000 | 0.4618 | -0.0302 | +0.00143 | 0.2534 |
| +0.010 | 0.4677 | -0.0243 | +0.00111 | 0.2531 |
| +0.020 | 0.4736 | -0.0184 | +0.00086 | 0.2528 |
| +0.030 | 0.4795 | -0.0125 | +0.00068 | 0.2526 |
| +0.050 | 0.4913 | -0.0007 | +0.00052 | 0.2525 |

## Conclusion
- Overall best tested shift: `+0.030` with mean `delta_brier=-0.00432` across points/rebounds/assists.
- `assists`: best tested shift `+0.030` (`delta_brier=-0.00152`, blend_bias=-0.0032`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `+0.010` (`delta_brier=-0.01218`, blend_bias=+0.0009`) -> higher raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.050` (`delta_brier=+0.00052`, blend_bias=-0.0007`) -> no tested shift beats the current baseline.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

