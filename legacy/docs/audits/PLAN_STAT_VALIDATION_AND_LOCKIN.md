# Agent 5 Plan: Statistical Validation and Lock-In

## Authoritative Metrics
1. LogLoss, Brier, ECE, calibration slope/intercept.
2. Blocked/rolling validation splits.
3. Fisher/chi-square and bootstrap CI deltas for side imbalance and model-vs-market deltas.

## Diagnostic Metrics
1. Precision@K, EV-bucket ROI.
2. ANOVA/GLM/logistic and Tukey/CLD where sample sizes permit.

## Minimum N Rules
1. Props per-stat hard-claim threshold: >= 500 resolved.
2. Team per-market-type hard-claim threshold: >= 150 resolved.
3. Below threshold: explicitly marked insufficient evidence.

## Acceptance
1. Improvements must hold out-of-sample and survive paired/bootstrap inference.
2. No single-window gain is accepted as durable.

