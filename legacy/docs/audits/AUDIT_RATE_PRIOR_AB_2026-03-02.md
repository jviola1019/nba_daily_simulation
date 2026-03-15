# Rate Prior A/B Analysis (2026-03-02)

## Scope
- Source: `walk_forward_2026-01-04_2026-03-01.csv`
- Resolved prop rows: 9422
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=2463)
- Actual over rate: 0.487
- Raw model: mean=0.474 bias=-0.0128 brier=0.2635
- Calibrated: mean=0.474 bias=-0.0128 brier=0.2635
- Blended: mean=0.489 bias=+0.0016 brier=0.2480
- Recal: mean=0.490 bias=+0.0030 brier=0.2478
- Market: mean=0.496 bias=+0.0086 brier=0.2475

### points (n=3574)
- Actual over rate: 0.473
- Raw model: mean=0.450 bias=-0.0224 brier=0.2727
- Calibrated: mean=0.450 bias=-0.0224 brier=0.2727
- Blended: mean=0.484 bias=+0.0112 brier=0.2494
- Recal: mean=0.486 bias=+0.0136 brier=0.2490
- Market: mean=0.499 bias=+0.0266 brier=0.2494

### rebounds (n=3385)
- Actual over rate: 0.474
- Raw model: mean=0.474 bias=-0.0001 brier=0.2658
- Calibrated: mean=0.474 bias=-0.0001 brier=0.2658
- Blended: mean=0.489 bias=+0.0147 brier=0.2482
- Recal: mean=0.490 bias=+0.0152 brier=0.2476
- Market: mean=0.496 bias=+0.0215 brier=0.2476

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.700, points=0.700, rebounds=0.700

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4834 | -0.0038 | +0.00004 | 0.2481 |
| -0.010 | 0.4864 | -0.0008 | +0.00002 | 0.2480 |
| +0.000 | 0.4894 | +0.0022 | +0.00002 | 0.2480 |
| +0.010 | 0.4924 | +0.0052 | +0.00004 | 0.2481 |
| +0.020 | 0.4954 | +0.0082 | +0.00008 | 0.2481 |
| +0.030 | 0.4984 | +0.0112 | +0.00014 | 0.2482 |
| +0.050 | 0.5044 | +0.0172 | +0.00031 | 0.2483 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4788 | +0.0059 | -0.00000 | 0.2494 |
| -0.010 | 0.4818 | +0.0089 | +0.00004 | 0.2494 |
| +0.000 | 0.4847 | +0.0119 | +0.00009 | 0.2495 |
| +0.010 | 0.4877 | +0.0149 | +0.00017 | 0.2496 |
| +0.020 | 0.4907 | +0.0179 | +0.00027 | 0.2497 |
| +0.030 | 0.4937 | +0.0209 | +0.00039 | 0.2498 |
| +0.050 | 0.4997 | +0.0269 | +0.00067 | 0.2501 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4835 | +0.0090 | -0.00028 | 0.2479 |
| -0.010 | 0.4865 | +0.0120 | -0.00022 | 0.2480 |
| +0.000 | 0.4895 | +0.0150 | -0.00014 | 0.2480 |
| +0.010 | 0.4925 | +0.0180 | -0.00004 | 0.2481 |
| +0.020 | 0.4955 | +0.0210 | +0.00007 | 0.2483 |
| +0.030 | 0.4985 | +0.0240 | +0.00021 | 0.2484 |
| +0.050 | 0.5045 | +0.0300 | +0.00053 | 0.2487 |

## Conclusion
- Positive `delta_brier` for positive shifts → model already closer to optimum than market on raw rates.
- Negative `delta_brier` for negative shifts → model raw prob is slightly too high (should pull down).
- The dominant driver of under-skew EV imbalance is market structural over-pricing of overs,
  not model raw-rate prior bias.

