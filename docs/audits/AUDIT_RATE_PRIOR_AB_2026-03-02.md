# Rate Prior A/B Analysis (2026-03-02)

## Scope
- Source: `walk_forward_2026-01-04_2026-03-01.csv`
- Resolved prop rows: 9348
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=2445)
- Actual over rate: 0.488
- Raw model: mean=0.474 bias=-0.0131 brier=0.2629
- Calibrated: mean=0.474 bias=-0.0131 brier=0.2629
- Blended: mean=0.489 bias=+0.0013 brier=0.2478
- Recal: mean=0.490 bias=+0.0027 brier=0.2477
- Market: mean=0.496 bias=+0.0084 brier=0.2474

### points (n=3546)
- Actual over rate: 0.473
- Raw model: mean=0.450 bias=-0.0228 brier=0.2720
- Calibrated: mean=0.450 bias=-0.0228 brier=0.2720
- Blended: mean=0.484 bias=+0.0110 brier=0.2492
- Recal: mean=0.487 bias=+0.0137 brier=0.2489
- Market: mean=0.499 bias=+0.0265 brier=0.2493

### rebounds (n=3357)
- Actual over rate: 0.474
- Raw model: mean=0.474 bias=+0.0002 brier=0.2652
- Calibrated: mean=0.474 bias=+0.0002 brier=0.2652
- Blended: mean=0.489 bias=+0.0150 brier=0.2479
- Recal: mean=0.490 bias=+0.0156 brier=0.2474
- Market: mean=0.496 bias=+0.0218 brier=0.2474

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.700, points=0.700, rebounds=0.700

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4835 | -0.0040 | +0.00006 | 0.2478 |
| -0.010 | 0.4865 | -0.0010 | +0.00004 | 0.2478 |
| +0.000 | 0.4895 | +0.0020 | +0.00004 | 0.2478 |
| +0.010 | 0.4925 | +0.0050 | +0.00006 | 0.2479 |
| +0.020 | 0.4955 | +0.0080 | +0.00010 | 0.2479 |
| +0.030 | 0.4985 | +0.0110 | +0.00016 | 0.2479 |
| +0.050 | 0.5045 | +0.0170 | +0.00032 | 0.2481 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4787 | +0.0058 | +0.00004 | 0.2492 |
| -0.010 | 0.4817 | +0.0087 | +0.00008 | 0.2493 |
| +0.000 | 0.4847 | +0.0117 | +0.00013 | 0.2493 |
| +0.010 | 0.4877 | +0.0147 | +0.00021 | 0.2494 |
| +0.020 | 0.4907 | +0.0177 | +0.00031 | 0.2495 |
| +0.030 | 0.4937 | +0.0207 | +0.00042 | 0.2496 |
| +0.050 | 0.4997 | +0.0267 | +0.00071 | 0.2499 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4835 | +0.0093 | -0.00026 | 0.2477 |
| -0.010 | 0.4865 | +0.0123 | -0.00020 | 0.2477 |
| +0.000 | 0.4895 | +0.0153 | -0.00012 | 0.2478 |
| +0.010 | 0.4925 | +0.0183 | -0.00002 | 0.2479 |
| +0.020 | 0.4955 | +0.0213 | +0.00010 | 0.2480 |
| +0.030 | 0.4985 | +0.0243 | +0.00024 | 0.2481 |
| +0.050 | 0.5045 | +0.0303 | +0.00056 | 0.2485 |

## Conclusion
- Positive `delta_brier` for positive shifts → model already closer to optimum than market on raw rates.
- Negative `delta_brier` for negative shifts → model raw prob is slightly too high (should pull down).
- The dominant driver of under-skew EV imbalance is market structural over-pricing of overs,
  not model raw-rate prior bias.

