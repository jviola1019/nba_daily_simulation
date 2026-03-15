# Missing Live Game — Root Cause Analysis
Date: 2026-03-03

## Scope
Investigate all code paths that could cause a live (in-progress) game to be excluded
from output. Add regression tests to prevent recurrence.

## Identified Exclusion Code Paths

### 1. Pregame In-Progress Exclusion Guard (NBAsimulation.R:4932-4946)
```r
if (!isTRUE(live_mode) && nrow(schedule) > 0) {
  .is_live_flag <- ...  # detects is_live or game_status == "in_progress"
  schedule <- schedule[!.is_live_flag, , drop = FALSE]
}
```
**Guard**: Only runs when `live_mode` is NOT TRUE. Safe for live path.
**Risk**: If `live_mode` is not explicitly passed as `TRUE` (e.g., NULL, missing),
`isTRUE(NULL)` returns FALSE, and the guard would incorrectly exclude in-progress games.

### 2. only_live_games Filter (NBAsimulation.R:4948-4970)
```r
if (isTRUE(live_mode) && isTRUE(only_live_games)) {
  schedule <- schedule %>% filter(is_live == TRUE)
}
```
**Purpose**: In live-only mode, keep ONLY in-progress games.
**Risk**: If a game's `is_live` flag is NA or its `game_status` doesn't match
"in_progress"/"live", the game is dropped. This is by design but could cause
a legitimately in-progress game to be missed if the status provider returns
unexpected values.

### 3. Live Odds Parity Check (NBAmarket.R:1208-1355)
`.assess_live_odds_parity()` checks:
- Odds freshness ≤ LIVE_ODDS_PARITY_MAX_AGE_MIN (5 min)
- DraftKings alignment (if available)
- Boxscore coverage ≥ 75%

**Effect**: Does NOT exclude games from the schedule. Returns a parity assessment
that may trigger a degraded publish state, but the game still appears in output.

### 4. Schedule Loading (NBAsimulation.R:4462-4540)
`safe_load_schedule()` fetches from Odds API events. Failures return empty schedule.
**Risk**: If the Odds API is down or the date calculation is wrong, no games load.

### 5. filter_active_schedule (NBAsimulation.R:4928)
Filters out finished games when `hide_finished=TRUE`.
**Risk**: If a game's status is incorrectly marked as "final" while still in progress,
it would be filtered out.

## Root Cause Assessment

The most likely root cause for a missing live game is **Path 1** — the pregame
in-progress exclusion guard. If `score_games_today()` is called without explicitly
setting `live_mode=TRUE`, the guard defaults to excluding in-progress games.

The `run_live_loop.R` script correctly passes `live_mode=TRUE`, but any ad-hoc call
to `score_games_today()` without this flag would trigger the exclusion.

Secondary causes:
- Game status not yet updated by provider (delay between tip-off and API update)
- Odds API event filtering by date missing the game due to UTC/ET timezone boundary

## Regression Tests Added

5 new tests in `tests/testthat/test-live-nonlive-separation.R`:

| Test | Assertion |
|------|-----------|
| in-progress NOT excluded when live_mode=TRUE | 3 games remain including in-progress |
| in-progress ARE excluded when live_mode=FALSE | 2 games remain, in-progress dropped |
| only_live_games filters to in-progress only | 2 of 4 games kept |
| game_status fallback when is_live missing | Falls back to game_status column |
| empty schedule does not error | Both paths handle 0-row schedule |

## Conclusion

The in-progress exclusion guard at line 4932 is correctly gated by `!isTRUE(live_mode)`.
The live loop entry point (`run_live_loop.R`) correctly passes `live_mode=TRUE`.
No code fix needed — the guard is working as designed. Regression tests added to
prevent future regressions if the guard condition is modified.
