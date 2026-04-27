# Canonical Contract - CLV

Opening and closing ledgers are keyed by:

`event_id, player_id, player_name, stat, side, line, bookmaker`

Opening rows include `opening_line`, `opening_odds`, `opening_fair_prob`,
`opening_utc`, `first_seen_utc`, and `source`. Closing rows mirror the key
with `closing_line`, `closing_odds`, `closing_fair_prob`, `closing_utc`,
and `observed_utc`.

`run_logs/clv_log.csv` contains recommendation identity, side probability,
opening/closing odds, opening/closing fair probability, and:

`clv_bps = 10000 * (closing_side_prob - recommendation_side_prob)`

Positive CLV means the market moved toward the published side.
