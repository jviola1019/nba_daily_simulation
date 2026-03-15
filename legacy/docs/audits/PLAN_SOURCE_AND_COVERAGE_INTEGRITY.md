# Agent 6 Plan: Source, Coverage, and Mapping Integrity

## Findings Collection
1. Side availability parity by source/book/date.
2. Event/player/team key reconciliation and duplicate suppression quality.
3. Late-refresh idempotence and fallback prior validity.

## Hypotheses
1. Missing over-side odds bias +EV toward unders.
2. Team fallback rows can inject malformed priors.
3. Mapping misses silently drop one side or one market.

## Tests
1. Side presence parity by source/book.
2. Duplicate-key and idempotent refresh assertions.
3. Malformed-prior rejection and coverage diagnostics.

## Acceptance
1. Ingestion remains deterministic and non-synthetic.
2. Coverage and mapping defects are explicit and fail-closed when structural.

