# Rate Prior A/B Analysis (2026-03-24)

## Scope
- Source: `walk_forward_2026-01-04_2026-03-21.csv`
- Resolved prop rows: 3074
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=825)
- Actual over rate: 0.482
- Raw model: mean=0.426 bias=-0.0561 brier=0.2492
- Calibrated: mean=0.426 bias=-0.0561 brier=0.2492
- Blended: mean=0.457 bias=-0.0256 brier=0.2430
- Recal: mean=0.457 bias=-0.0256 brier=0.2430
- Market: mean=0.499 bias=+0.0162 brier=0.2427

### points (n=1166)
- Actual over rate: 0.483
- Raw model: mean=0.403 bias=-0.0800 brier=0.2661
- Calibrated: mean=0.403 bias=-0.0800 brier=0.2661
- Blended: mean=0.500 bias=+0.0170 brier=0.2538
- Recal: mean=0.500 bias=+0.0170 brier=0.2538
- Market: mean=0.499 bias=+0.0159 brier=0.2486

### rebounds (n=1083)
- Actual over rate: 0.468
- Raw model: mean=0.418 bias=-0.0498 brier=0.2569
- Calibrated: mean=0.418 bias=-0.0498 brier=0.2569
- Blended: mean=0.476 bias=+0.0075 brier=0.2456
- Recal: mean=0.476 bias=+0.0075 brier=0.2456
- Market: mean=0.496 bias=+0.0275 brier=0.2477

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.340, points=0.876, rebounds=0.518

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4377 | -0.0447 | +0.00110 | 0.2441 |
| -0.010 | 0.4443 | -0.0381 | +0.00056 | 0.2435 |
| +0.000 | 0.4509 | -0.0315 | +0.00011 | 0.2431 |
| +0.010 | 0.4575 | -0.0249 | -0.00026 | 0.2427 |
| +0.020 | 0.4641 | -0.0183 | -0.00055 | 0.2424 |
| +0.030 | 0.4707 | -0.0117 | -0.00075 | 0.2422 |
| +0.050 | 0.4839 | +0.0015 | -0.00088 | 0.2421 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4844 | +0.0015 | -0.00598 | 0.2478 |
| -0.010 | 0.4856 | +0.0028 | -0.00598 | 0.2478 |
| +0.000 | 0.4868 | +0.0040 | -0.00596 | 0.2478 |
| +0.010 | 0.4881 | +0.0052 | -0.00595 | 0.2478 |
| +0.020 | 0.4893 | +0.0065 | -0.00594 | 0.2479 |
| +0.030 | 0.4906 | +0.0077 | -0.00592 | 0.2479 |
| +0.050 | 0.4931 | +0.0102 | -0.00588 | 0.2479 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4487 | -0.0195 | +0.00199 | 0.2476 |
| -0.010 | 0.4535 | -0.0146 | +0.00183 | 0.2475 |
| +0.000 | 0.4583 | -0.0098 | +0.00172 | 0.2474 |
| +0.010 | 0.4631 | -0.0050 | +0.00164 | 0.2473 |
| +0.020 | 0.4680 | -0.0002 | +0.00162 | 0.2473 |
| +0.030 | 0.4728 | +0.0046 | +0.00164 | 0.2473 |
| +0.050 | 0.4824 | +0.0143 | +0.00182 | 0.2475 |

## Conclusion
- Overall best tested shift: `+0.030` with mean `delta_brier=-0.00168` across points/rebounds/assists.
- `assists`: best tested shift `+0.050` (`delta_brier=-0.00088`, blend_bias=+0.0015`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `-0.020` (`delta_brier=-0.00598`, blend_bias=+0.0015`) -> lower raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.020` (`delta_brier=+0.00162`, blend_bias=-0.0002`) -> no tested shift beats the current baseline.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

