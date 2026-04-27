# Rate Prior A/B Analysis (2026-04-24)

## Scope
- Source: `walk_forward_2026-01-04_2026-04-19.csv`
- Resolved prop rows: 4363
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=1174)
- Actual over rate: 0.491
- Raw model: mean=0.434 bias=-0.0564 brier=0.2588
- Calibrated: mean=0.434 bias=-0.0564 brier=0.2588
- Blended: mean=0.469 bias=-0.0213 brier=0.2514
- Recal: mean=0.471 bias=-0.0200 brier=0.2507
- Market: mean=0.496 bias=+0.0057 brier=0.2451

### points (n=1662)
- Actual over rate: 0.477
- Raw model: mean=0.417 bias=-0.0599 brier=0.2735
- Calibrated: mean=0.417 bias=-0.0599 brier=0.2735
- Blended: mean=0.501 bias=+0.0240 brier=0.2619
- Recal: mean=0.502 bias=+0.0247 brier=0.2591
- Market: mean=0.500 bias=+0.0225 brier=0.2497

### rebounds (n=1527)
- Actual over rate: 0.482
- Raw model: mean=0.434 bias=-0.0480 brier=0.2630
- Calibrated: mean=0.434 bias=-0.0480 brier=0.2630
- Blended: mean=0.490 bias=+0.0084 brier=0.2515
- Recal: mean=0.490 bias=+0.0082 brier=0.2510
- Market: mean=0.495 bias=+0.0135 brier=0.2496

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.327, points=0.734, rebounds=0.492

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4411 | -0.0495 | +0.00050 | 0.2519 |
| -0.010 | 0.4478 | -0.0428 | -0.00010 | 0.2513 |
| +0.000 | 0.4545 | -0.0361 | -0.00060 | 0.2508 |
| +0.010 | 0.4612 | -0.0294 | -0.00105 | 0.2504 |
| +0.020 | 0.4680 | -0.0227 | -0.00140 | 0.2500 |
| +0.030 | 0.4747 | -0.0159 | -0.00166 | 0.2498 |
| +0.050 | 0.4882 | -0.0025 | -0.00190 | 0.2495 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4725 | -0.0047 | -0.01151 | 0.2504 |
| -0.010 | 0.4751 | -0.0020 | -0.01152 | 0.2504 |
| +0.000 | 0.4777 | +0.0006 | -0.01151 | 0.2504 |
| +0.010 | 0.4804 | +0.0032 | -0.01150 | 0.2504 |
| +0.020 | 0.4830 | +0.0059 | -0.01148 | 0.2504 |
| +0.030 | 0.4857 | +0.0086 | -0.01144 | 0.2505 |
| +0.050 | 0.4910 | +0.0139 | -0.01132 | 0.2506 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4541 | -0.0279 | +0.00113 | 0.2527 |
| -0.010 | 0.4591 | -0.0228 | +0.00089 | 0.2524 |
| +0.000 | 0.4642 | -0.0178 | +0.00070 | 0.2522 |
| +0.010 | 0.4693 | -0.0127 | +0.00054 | 0.2521 |
| +0.020 | 0.4744 | -0.0076 | +0.00044 | 0.2520 |
| +0.030 | 0.4795 | -0.0025 | +0.00039 | 0.2519 |
| +0.050 | 0.4896 | +0.0076 | +0.00044 | 0.2520 |

## Conclusion
- Overall best tested shift: `+0.050` with mean `delta_brier=-0.00426` across points/rebounds/assists.
- `assists`: best tested shift `+0.050` (`delta_brier=-0.00190`, blend_bias=-0.0025`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `-0.010` (`delta_brier=-0.01152`, blend_bias=-0.0020`) -> lower raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.030` (`delta_brier=+0.00039`, blend_bias=-0.0025`) -> no tested shift beats the current baseline.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

