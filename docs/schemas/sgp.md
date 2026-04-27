# Canonical Contract - `same_game_parlay`

Rows are emitted by `R/sgp_engine.R` and may appear in
`snapshot$recommendations$rows_sgp` and curated recommendations.

Required fields: `game_id`, `event_id`, `legs`, `n_legs`,
`naive_independent_prob`, `joint_prob`, `book_implied_prob`,
`edge_vs_book`, and `correlation_source`.

`edge_vs_book = joint_prob - book_implied_prob`; positive means the
joint simulation prices the parlay above the book or naive-independence
proxy. Sprint 16 allows at most one SGP per game in the curated
portfolio.

