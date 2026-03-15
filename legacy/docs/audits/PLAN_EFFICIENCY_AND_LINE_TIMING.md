# Agent 8 Plan: Efficiency and Line Timing

## Profiling Targets
1. Schedule load
2. Props ingestion/refresh
3. Player-log loads
4. Simulation
5. Eval refresh
6. Render/export

## Implemented Efficiency Guardrails
1. Shared report-log preload path in `run_day.R` (`shared_player_logs`) to reduce duplicate historical loads.
2. Existing stage timing table retained and exported in metadata.
3. Two-stage pregame repricing remains enabled with fail-closed matching.

## Tests
1. Existing line-timing and runtime tests.
2. Regression checks ensure no semantic drift from optimization.

## Acceptance
1. Runtime reductions must preserve probability/EV contract outputs.
2. No rigor degradation (simulation counts and governance unchanged).

