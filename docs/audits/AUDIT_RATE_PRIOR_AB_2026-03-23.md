# Rate Prior A/B Analysis (2026-03-23)

## Scope
- Source: `walk_forward_2026-01-04_2026-03-21.csv`
- Resolved prop rows: 2703
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=716)
- Actual over rate: 0.469
- Raw model: mean=0.425 bias=-0.0445 brier=0.2461
- Calibrated: mean=0.425 bias=-0.0445 brier=0.2461
- Blended: mean=0.454 bias=-0.0148 brier=0.2406
- Recal: mean=0.454 bias=-0.0148 brier=0.2406
- Market: mean=0.498 bias=+0.0289 brier=0.2419

### points (n=1031)
- Actual over rate: 0.481
- Raw model: mean=0.400 bias=-0.0811 brier=0.2661
- Calibrated: mean=0.400 bias=-0.0811 brier=0.2661
- Blended: mean=0.461 bias=-0.0200 brier=0.2544
- Recal: mean=0.461 bias=-0.0200 brier=0.2544
- Market: mean=0.499 bias=+0.0176 brier=0.2488

### rebounds (n=956)
- Actual over rate: 0.467
- Raw model: mean=0.418 bias=-0.0486 brier=0.2564
- Calibrated: mean=0.418 bias=-0.0486 brier=0.2564
- Blended: mean=0.451 bias=-0.0156 brier=0.2490
- Recal: mean=0.451 bias=-0.0156 brier=0.2490
- Market: mean=0.496 bias=+0.0294 brier=0.2475

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.342, points=0.376, rebounds=0.363

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4367 | -0.0325 | +0.00073 | 0.2413 |
| -0.010 | 0.4433 | -0.0260 | +0.00035 | 0.2410 |
| +0.000 | 0.4498 | -0.0194 | +0.00006 | 0.2407 |
| +0.010 | 0.4564 | -0.0129 | -0.00015 | 0.2405 |
| +0.020 | 0.4630 | -0.0063 | -0.00027 | 0.2403 |
| +0.030 | 0.4696 | +0.0003 | -0.00031 | 0.2403 |
| +0.050 | 0.4827 | +0.0135 | -0.00013 | 0.2405 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4246 | -0.0565 | +0.00009 | 0.2545 |
| -0.010 | 0.4308 | -0.0503 | -0.00055 | 0.2538 |
| +0.000 | 0.4370 | -0.0441 | -0.00111 | 0.2532 |
| +0.010 | 0.4433 | -0.0378 | -0.00163 | 0.2527 |
| +0.020 | 0.4495 | -0.0316 | -0.00206 | 0.2523 |
| +0.030 | 0.4558 | -0.0253 | -0.00241 | 0.2519 |
| +0.050 | 0.4682 | -0.0128 | -0.00289 | 0.2515 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4336 | -0.0329 | +0.00043 | 0.2494 |
| -0.010 | 0.4400 | -0.0266 | +0.00006 | 0.2490 |
| +0.000 | 0.4463 | -0.0202 | -0.00024 | 0.2487 |
| +0.010 | 0.4527 | -0.0138 | -0.00045 | 0.2485 |
| +0.020 | 0.4591 | -0.0075 | -0.00059 | 0.2484 |
| +0.030 | 0.4654 | -0.0011 | -0.00064 | 0.2483 |
| +0.050 | 0.4782 | +0.0116 | -0.00051 | 0.2485 |

## Conclusion
- Overall best tested shift: `+0.050` with mean `delta_brier=-0.00118` across points/rebounds/assists.
- `assists`: best tested shift `+0.030` (`delta_brier=-0.00031`, blend_bias=+0.0003`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `+0.050` (`delta_brier=-0.00289`, blend_bias=-0.0128`) -> higher raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.030` (`delta_brier=-0.00064`, blend_bias=-0.0011`) -> higher raw prob_over improves blended accuracy.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

