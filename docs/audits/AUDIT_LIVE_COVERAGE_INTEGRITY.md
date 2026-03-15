# Audit: Live Coverage Integrity (Workstream B)

**Date:** 2026-03-03

## Bugs Fixed

### Bug 1: Non-ASCII Player Name Normalization

**Root cause:** `.normalize_name()` used `gsub("[^a-z ]", "", x)` after `tolower()`, which strips non-ASCII characters like ć, č, ü, ñ. Players with accented names (Dončić, Jokić, Bogdanović, Şengün) could not be matched to sportsbook prop lines that use ASCII transliterations (Doncic, Jokic).

**Fix:** Added `iconv(x, from="UTF-8", to="ASCII//TRANSLIT", sub="")` before the gsub, so ć→c, č→c, ü→u, etc. Applied to both `.normalize_name()` (NBAsimulation.R:71) and `.normalize_player_name()` (R/prop_odds_api.R:4082).

**Tests added:**
- `test-prop-odds.R`: Dončić→doncic, Jokić→jokic, Bogdanović→bogdanovic, Şengün→sengun
- Verifies standard ASCII names still work post-iconv

### Bug 2: UTH Team Code Not in Alias Map

**Root cause:** `data/registry_players.csv` contains `UTH` for Utah Jazz players (e.g., Ace Bailey). `nba_team_to_abbrev("UTH")` returned `"UTH"` unchanged because `UTH` was not in `.nba_team_abbrev_alias`. Players with team=UTH were excluded from game simulation.

**Fix:** Added `"UTH" = "UTA"` to `.nba_team_abbrev_alias` in R/nba_utils.R:66.

**Tests added:**
- `test-utils.R`: `nba_team_to_abbrev("UTH")` == `"UTA"`, plus UTA, UTAH, "Utah Jazz" all map to UTA

### Bug 3: Game-Unaware Prop Fallback

**Root cause:** When event_id matching fails (NBAsimulation.R:5777), the fallback `filter(.norm_name %in% game_players_norm$.norm_name)` searches ALL prop_lines globally, not scoped to the current game's teams. If two games share a player with the same normalized name, props from the wrong game could bleed in.

**Fix:** Added team-scope guard: after the name-based fallback filter, restrict to rows where `team` matches the current game's home/away teams. Degrades gracefully when `team` column is missing or all NA.

## Known Remaining Gaps

- **ODDS_API_KEY is empty:** The entire Odds API path (events, scores, team markets) is silently skipped. ESPN is the sole team market source.
- **Live boxscore requires 10-digit NBA numeric ID:** If NBA CDN status lookup fails, `official_game_id_nba` is NA, and no live boxscore is available for that game. ESPN fallback uses `official_game_id_espn`.
- **"UNK" team players:** Players with `team="UNK"` in rates are excluded from game simulation unless rescued by event_id fallback.
