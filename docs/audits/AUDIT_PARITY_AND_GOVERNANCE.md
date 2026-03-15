# Live/Pregame Parity + Governance Verification

Generated: 2026-03-14 | Recovery Sprint 12

## Live/Pregame Mathematical Parity

### Shared Code Paths (Verified)
Both pregame and live paths in NBAsimulation.R use identical:

1. **Dynamic Shrinkage** (pregame: line ~2987, live: line ~4084)
   - Same n_games -> effective_shrinkage interpolation
   - Same SHRINKAGE_STAT_OFFSET application
   - Same market-anchored override (n_games=0 -> 0.85)

2. **Gating Calibration** (pregame: line ~3053, live: line ~4167)
   - Both call apply_gating_calibration_vector()
   - Same FORCE_IDENTITY_STATS override
   - Same guard rail checks (.gcal_guard_shift)

3. **EV/Kelly Staking** (shared via NBAmetrics.R)
   - expected_value_units() and conservative_kelly_stake()
   - Edge skepticism penalties identical

### Intentional Differences
- Live uses LIVE_SIMULATION_COUNT=4000 (vs 10000 pregame) for latency
- Live recomputes against current live odds (not pregame lines)
- Live conditions on current game state (minutes elapsed, scores)
- Live path caches heavy context for 900s (LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS)

### In-Progress Game Exclusion
- Pregame run_day.R filters out games with is_live/in_progress status
- Verified in latest run: "Excluding 2 started/live game(s) from pregame run"

## Governance Verification

### Publish State Machine (R/publish_policy.R)
States:
- **A**: All gates pass. Execution + staking enabled.
- **B**: Some gates fail. HTML published, execution disabled.
- **C**: Critical failure. Last-known-good snapshot served.

### Current State: B
Reason: "Required market coverage 42.9% is below 95.0%"
- 3 of 7 games have complete prop coverage (all 3 stat types)
- This is a data availability issue, not a code defect
- When full-slate data is available, coverage gate passes

### QA Hard-Fail Rules (Verified via test-math-qc.R, 12 tests)
1. Probability bounds: 0 <= p <= 1 -- ENFORCED
2. American odds: positive rendered with "+" -- ENFORCED
3. EV recompute: must match within 1e-6 -- ENFORCED
4. Freshness: is_stale=FALSE requires parseable last_update_utc -- ENFORCED
5. Domain isolation: team degrade cannot poison global state C -- ENFORCED

### Recommendation Freshness Guard
- RECOMMENDATION_REQUIRE_FRESH_LINES = TRUE
- RECOMMENDATION_MAX_AGE_MINUTES = 15
- Stale props excluded from recommendations (but still displayed)

### Live Odds Parity
- LIVE_ODDS_PARITY_ENFORCE = TRUE
- LIVE_ODDS_PARITY_MAX_AGE_MIN = 5
- Timing invariant: LIVE_ODDS_PARITY_MAX_AGE_MIN <= RECOMMENDATION_MAX_AGE_MINUTES <= ODDS_STALENESS_TTL_MINUTES

### Internal ID Enforcement
- game_id, event_id, player_id, team_id never shown in UI
- Verified by test-ui-id-enforcement.R (8 tests)

## Source/Mapping Integrity

### Player Props Sources
- Primary: BettingPros scrape (154 lines loaded in latest run)
- Fallback: RotoWire, DraftKings, Odds API, CSV
- All 154/154 rows aligned to schedule IDs by team-name matching

### Team Markets Sources
- GAME_LINE_SOURCES = c("espn_summary", "espn", "odds_api")
- ESPN summary: 401 error (intermittent) -- fallback to ESPN scoreboard
- ESPN scoreboard: 42 team market rows loaded successfully
- ODDS_API_KEY: empty (not configured)

### Player Name Matching
- nba_team_to_abbrev() in nba_utils.R handles full name -> abbreviation
- Roster team reconciliation: 297 matched, 2 changed, 0 missing

## Forward Stability

- Governance state is computed (not hardcoded) by evaluate_publish_policy()
- All parity guarantees are tested (test-pregame-live-parity.R, 4 tests)
- QA hard-fail rules are tested (test-math-qc.R, 12 tests)
- Source fallback chains handle provider outages gracefully
- All of the above runs automatically on every daily execution
