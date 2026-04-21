# Rate Prior A/B Analysis (2026-04-20)

## Scope
- Source: `walk_forward_2026-01-04_2026-04-19.csv`
- Resolved prop rows: 4079
- Stats: assists, points, rebounds

## Three-Way Decomposition
Source: `output/audit_rate_prior_ab_decomposition_latest.csv`

### assists (n=1086)
- Actual over rate: 0.489
- Raw model: mean=0.433 bias=-0.0556 brier=0.2590
- Calibrated: mean=0.433 bias=-0.0556 brier=0.2590
- Blended: mean=0.470 bias=-0.0189 brier=0.2516
- Recal: mean=0.470 bias=-0.0187 brier=0.2510
- Market: mean=0.496 bias=+0.0075 brier=0.2452

### points (n=1562)
- Actual over rate: 0.479
- Raw model: mean=0.415 bias=-0.0641 brier=0.2734
- Calibrated: mean=0.415 bias=-0.0641 brier=0.2734
- Blended: mean=0.501 bias=+0.0226 brier=0.2616
- Recal: mean=0.502 bias=+0.0228 brier=0.2594
- Market: mean=0.500 bias=+0.0206 brier=0.2496

### rebounds (n=1431)
- Actual over rate: 0.486
- Raw model: mean=0.432 bias=-0.0537 brier=0.2634
- Calibrated: mean=0.432 bias=-0.0537 brier=0.2634
- Blended: mean=0.491 bias=+0.0055 brier=0.2512
- Recal: mean=0.491 bias=+0.0054 brier=0.2506
- Market: mean=0.496 bias=+0.0101 brier=0.2491

## Counterfactual Shift Analysis
Source: `output/audit_rate_prior_ab_counterfactual_latest.csv`

Estimated effective shrinkage: assists=0.329, points=0.766, rebounds=0.537

Interpretation: `delta` is a hypothetical shift to raw model prob_over.
Blended prob is re-computed as `(1-shrinkage)*shifted_raw + shrinkage*market`.
`delta_brier` < 0 means the shift improved accuracy.

### assists
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4407 | -0.0483 | +0.00044 | 0.2520 |
| -0.010 | 0.4474 | -0.0416 | -0.00014 | 0.2515 |
| +0.000 | 0.4541 | -0.0349 | -0.00064 | 0.2510 |
| +0.010 | 0.4608 | -0.0282 | -0.00106 | 0.2505 |
| +0.020 | 0.4675 | -0.0215 | -0.00139 | 0.2502 |
| +0.030 | 0.4742 | -0.0147 | -0.00164 | 0.2500 |
| +0.050 | 0.4876 | -0.0013 | -0.00185 | 0.2498 |

### points
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4750 | -0.0038 | -0.01158 | 0.2500 |
| -0.010 | 0.4774 | -0.0015 | -0.01159 | 0.2500 |
| +0.000 | 0.4797 | +0.0008 | -0.01158 | 0.2500 |
| +0.010 | 0.4820 | +0.0031 | -0.01157 | 0.2501 |
| +0.020 | 0.4844 | +0.0055 | -0.01155 | 0.2501 |
| +0.030 | 0.4867 | +0.0078 | -0.01152 | 0.2501 |
| +0.050 | 0.4914 | +0.0125 | -0.01142 | 0.2502 |

### rebounds
| delta | blend_mean | blend_bias | delta_brier | brier |
| --- | --- | --- | --- | --- |
| -0.020 | 0.4570 | -0.0287 | +0.00060 | 0.2518 |
| -0.010 | 0.4616 | -0.0241 | +0.00037 | 0.2516 |
| +0.000 | 0.4662 | -0.0195 | +0.00018 | 0.2514 |
| +0.010 | 0.4708 | -0.0148 | +0.00002 | 0.2512 |
| +0.020 | 0.4755 | -0.0102 | -0.00010 | 0.2511 |
| +0.030 | 0.4801 | -0.0056 | -0.00017 | 0.2510 |
| +0.050 | 0.4894 | +0.0037 | -0.00019 | 0.2510 |

## Conclusion
- Overall best tested shift: `+0.050` with mean `delta_brier=-0.00449` across points/rebounds/assists.
- `assists`: best tested shift `+0.050` (`delta_brier=-0.00185`, blend_bias=-0.0013`) -> higher raw prob_over improves blended accuracy.
- `points`: best tested shift `-0.010` (`delta_brier=-0.01159`, blend_bias=-0.0015`) -> lower raw prob_over improves blended accuracy.
- `rebounds`: best tested shift `+0.050` (`delta_brier=-0.00019`, blend_bias=+0.0037`) -> higher raw prob_over improves blended accuracy.
- Interpret this table descriptively only; cross-check root-cause claims against the replay-corrected EV/skew audits before changing the live model.

