# Rate Prior A/B Analysis (2026-03-22)

## Scope
- Source: `walk_forward_2026-01-04_2026-03-21.csv`
- Resolved prop rows: 3099
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=825)
- Actual over rate: 0.482
- Raw model: mean=0.426 bias=-0.0565 brier=0.2498
- Calibrated: mean=0.426 bias=-0.0565 brier=0.2498
- Blended: mean=0.456 bias=-0.0260 brier=0.2433
- Recal: mean=0.456 bias=-0.0260 brier=0.2433
- Market: mean=0.499 bias=+0.0162 brier=0.2427

### points (n=1179)
- Actual over rate: 0.482
- Raw model: mean=0.396 bias=-0.0861 brier=0.2692
- Calibrated: mean=0.396 bias=-0.0861 brier=0.2692
- Blended: mean=0.460 bias=-0.0214 brier=0.2553
- Recal: mean=0.460 bias=-0.0214 brier=0.2553
- Market: mean=0.499 bias=+0.0170 brier=0.2485

### rebounds (n=1095)
- Actual over rate: 0.465
- Raw model: mean=0.412 bias=-0.0528 brier=0.2596
- Calibrated: mean=0.412 bias=-0.0528 brier=0.2596
- Blended: mean=0.448 bias=-0.0164 brier=0.2501
- Recal: mean=0.448 bias=-0.0164 brier=0.2501
- Market: mean=0.496 bias=+0.0307 brier=0.2476

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.340, points=0.376, rebounds=0.366

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4375 | -0.0449 | +0.00110 | 0.2444 |
| -0.010 | 0.4441 | -0.0384 | +0.00056 | 0.2438 |
| +0.000 | 0.4506 | -0.0318 | +0.00009 | 0.2434 |
| +0.010 | 0.4572 | -0.0252 | -0.00028 | 0.2430 |
| +0.020 | 0.4638 | -0.0186 | -0.00057 | 0.2427 |
| +0.030 | 0.4704 | -0.0120 | -0.00077 | 0.2425 |
| +0.050 | 0.4836 | +0.0012 | -0.00092 | 0.2423 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4220 | -0.0598 | -0.00006 | 0.2552 |
| -0.010 | 0.4282 | -0.0536 | -0.00074 | 0.2545 |
| +0.000 | 0.4344 | -0.0474 | -0.00135 | 0.2539 |
| +0.010 | 0.4406 | -0.0412 | -0.00190 | 0.2534 |
| +0.020 | 0.4468 | -0.0349 | -0.00238 | 0.2529 |
| +0.030 | 0.4531 | -0.0287 | -0.00277 | 0.2525 |
| +0.050 | 0.4656 | -0.0162 | -0.00333 | 0.2519 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4300 | -0.0349 | +0.00031 | 0.2504 |
| -0.010 | 0.4363 | -0.0286 | -0.00007 | 0.2500 |
| +0.000 | 0.4426 | -0.0222 | -0.00038 | 0.2497 |
| +0.010 | 0.4489 | -0.0159 | -0.00062 | 0.2494 |
| +0.020 | 0.4553 | -0.0096 | -0.00078 | 0.2493 |
| +0.030 | 0.4616 | -0.0032 | -0.00086 | 0.2492 |
| +0.050 | 0.4743 | +0.0095 | -0.00078 | 0.2493 |

## Conclusion
- Overall best tested shift: `+0.050` with mean `delta_brier=-0.00168` across points/rebounds/assists.
- `assists`: best tested shift `+0.050` (`delta_brier=-0.00092`, blend_bias=+0.0012`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `+0.050` (`delta_brier=-0.00333`, blend_bias=-0.0162`) -> higher raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.030` (`delta_brier=-0.00086`, blend_bias=-0.0032`) -> higher raw prob_over improves blended accuracy.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

