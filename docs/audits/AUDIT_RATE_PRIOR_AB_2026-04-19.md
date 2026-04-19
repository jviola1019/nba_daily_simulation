# Rate Prior A/B Analysis (2026-04-19)

## Scope
- Source: `walk_forward_2026-01-04_2026-04-14.csv`
- Resolved prop rows: 5069
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=1340)
- Actual over rate: 0.483
- Raw model: mean=0.431 bias=-0.0520 brier=0.2519
- Calibrated: mean=0.431 bias=-0.0520 brier=0.2519
- Blended: mean=0.468 bias=-0.0147 brier=0.2459
- Recal: mean=0.468 bias=-0.0150 brier=0.2458
- Market: mean=0.496 bias=+0.0133 brier=0.2436

### points (n=1942)
- Actual over rate: 0.480
- Raw model: mean=0.410 bias=-0.0695 brier=0.2722
- Calibrated: mean=0.410 bias=-0.0695 brier=0.2722
- Blended: mean=0.503 bias=+0.0232 brier=0.2596
- Recal: mean=0.503 bias=+0.0229 brier=0.2581
- Market: mean=0.499 bias=+0.0192 brier=0.2493

### rebounds (n=1787)
- Actual over rate: 0.481
- Raw model: mean=0.426 bias=-0.0554 brier=0.2607
- Calibrated: mean=0.426 bias=-0.0554 brier=0.2607
- Blended: mean=0.487 bias=+0.0062 brier=0.2493
- Recal: mean=0.487 bias=+0.0061 brier=0.2489
- Market: mean=0.496 bias=+0.0143 brier=0.2486

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.338, points=0.810, rebounds=0.547

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4397 | -0.0431 | +0.00060 | 0.2465 |
| -0.010 | 0.4463 | -0.0365 | +0.00007 | 0.2459 |
| +0.000 | 0.4529 | -0.0299 | -0.00036 | 0.2455 |
| +0.010 | 0.4595 | -0.0233 | -0.00071 | 0.2451 |
| +0.020 | 0.4661 | -0.0167 | -0.00098 | 0.2449 |
| +0.030 | 0.4728 | -0.0101 | -0.00116 | 0.2447 |
| +0.050 | 0.4860 | +0.0032 | -0.00125 | 0.2446 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4786 | -0.0014 | -0.01029 | 0.2493 |
| -0.010 | 0.4804 | +0.0005 | -0.01029 | 0.2493 |
| +0.000 | 0.4823 | +0.0024 | -0.01027 | 0.2493 |
| +0.010 | 0.4842 | +0.0043 | -0.01026 | 0.2493 |
| +0.020 | 0.4861 | +0.0062 | -0.01024 | 0.2493 |
| +0.030 | 0.4880 | +0.0081 | -0.01021 | 0.2494 |
| +0.050 | 0.4918 | +0.0119 | -0.01014 | 0.2494 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4550 | -0.0263 | +0.00051 | 0.2498 |
| -0.010 | 0.4595 | -0.0218 | +0.00031 | 0.2496 |
| +0.000 | 0.4640 | -0.0172 | +0.00014 | 0.2495 |
| +0.010 | 0.4685 | -0.0127 | +0.00001 | 0.2493 |
| +0.020 | 0.4731 | -0.0082 | -0.00009 | 0.2492 |
| +0.030 | 0.4776 | -0.0037 | -0.00014 | 0.2492 |
| +0.050 | 0.4867 | +0.0054 | -0.00013 | 0.2492 |

## Conclusion
- Overall best tested shift: `+0.030` with mean `delta_brier=-0.00384` across points/rebounds/assists.
- `assists`: best tested shift `+0.050` (`delta_brier=-0.00125`, blend_bias=+0.0032`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `-0.020` (`delta_brier=-0.01029`, blend_bias=-0.0014`) -> lower raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.030` (`delta_brier=-0.00014`, blend_bias=-0.0037`) -> higher raw prob_over improves blended accuracy.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

