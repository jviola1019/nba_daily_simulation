# Prompt/structure/efficiency audit — session 2026-04-17

Scope: the user's asks were (a) verify date rollover for future playoff dates,
(b) review the engineered structure/prompting and token/efficiency usage,
(c) install Playwright for HTML verification. This note covers (b).

## Agents used in this session

| Agent              | Purpose                                        | Tokens (approx) | Payback |
|--------------------|------------------------------------------------|-----------------|---------|
| Explore #1         | Initial site/snapshot state audit              | ~54k            | Found the repo mismatch — critical |
| Explore #2         | Test/model infrastructure audit                | ~50k            | Confirmed the mismatch; narrowed scope |
| Explore #3         | Existing date/playoff handling                 | ~25k            | Anchored plan to real functions (`get_active_slate_date_et` at `R/nba_utils.R:299-333`) |
| Explore #4 (post-pull) | DONE/MISSING/DEVIATES audit of the commit  | ~82k            | 31/36 contract items confirmed in place; three gaps closed this session |

Net: four Explore calls. The first two could have been merged into one broader brief — they were launched in parallel expecting the 5-scope plan to already be on disk, which it was not. Lesson: always check `git log --oneline` and the remote ref state **before** issuing a deep audit, so the agent briefing matches reality.

## MCP churn (observed, not actionable)

The `context7` MCP server connected and disconnected twice during the session (once after ToolSearch surfaced its tools, once after the plan-mode branch was approved). No effect on the work delivered — no `context7` tools were invoked. Flag only; no settings change.

## Skills surfaced but unused

- `review`, `security-review`, `simplify` — all three overlap with CLAUDE.md §5 QA gates, but none were needed here because the scope was additive (new config constants, new tests, Playwright scaffolding). Retain.
- `init`, `session-start-hook` — irrelevant to this repo state; retain quietly.
- `fewer-permission-prompts` — worth considering as a follow-up to cut the permission prompts we hit for `sudo apt-get install` and `npm install`. Not used this session.

## Contract enforcement today vs achievable

CLAUDE.md §1–§6 are currently **prose-only**. There is no hook in `.claude/settings.json` that blocks a commit or tool call that would violate the contract. The only enforcement is testthat tests that happen to check a few of the invariants. Candidates for real enforcement (future work, not today):

1. A `PreCommit` hook that greps for rendered `player_id`/`game_id` in `R/always_on_site.R` HTML builders — catches §3 leakage at commit time.
2. A `PostToolUse` hook after `Edit` that re-runs `tests/testthat/test-probability-contract.R` — catches §5 prob-bounds regressions in under 5 s.
3. A `SessionEnd` hook that runs `scripts/validate_team_player_realism.R` against the latest snapshot and uploads to `run_logs/` — archives §5 QA state for every session.

Do not add these without explicit user approval — CLAUDE.md is the source of truth, hooks are the scaffolding.

## Environmental blockers hit this session

- **R 4.3.3 / Ubuntu 24.04** — `gt` package unavailable via apt (only on CRAN, and CRAN is not reachable from this sandbox). Blocks `Rscript run_day.R 2026-04-17` and the always-on site because `NBAmarket.R` hard-`library(gt)`s. **Not a defect in the commit** — the user's Windows environment has `gt` installed. Phases 4 & 5 (live smoke + site /health) deferred to the user's machine.
- **Network restricted for playwright-core browser downloads** — Chromium binary can be fetched on the host instead. The spec + config are authored; Phase 6 running deferred.
- **No `ODDS_API_KEY`, no `hoopR` cache** — even with `gt`, run_day.R would skip live fetches and run in market-anchored mode. Again, user-environment concern.

## Verification that *was* possible in this environment

1. **R test suite (focused)**: `testthat::test_dir` filtered to `rollover|playoffs|models-prod|models-interface|always-on`  → **184 tests, 1 failure, 1 error**. Both pre-existing, both caused by `library(gt)` failure. All rollover, playoffs, models-prod, models-interface, always-on-robustness (new timeout test included) pass.
2. **Direct date gate calls** (manual, captured via `Rscript -e`):
   - `is_playoff_series("2026-04-18")` → `TRUE`
   - `is_playoff_series("2026-04-17")` → `FALSE`  (play-in does not trigger series context)
   - `is_playoff_rotation_tight("2026-04-15")` → `TRUE`
   - `is_playoff_rotation_tight("2026-04-17")` → `TRUE`
   - `is_playoff_rotation_tight("2026-04-10")` → `FALSE`
3. **Config constants**: `PLAYIN_START_DATE=2026-04-14`, `PLAYOFFS_START_DATE=2026-04-18`, `PLAYOFF_MAX_SINGLE_PLAYER_MINUTES=44`, `SUBPROCESS_TIMEOUT_SEC=600` — all loaded from `config.R`.
4. **Rotation clamp telemetry** observed during test-playoffs.R run: `Playoff rotation clamp: benched 4 player(s) beyond top-3 per team, minutes redistributed` — the iterative cap + proportional redistribution fires as designed.
5. **Playwright spec enumerates cleanly**: `npx playwright test --list` prints all 8 test cases; spec parses with strict TypeScript types.

## Recommendations (not executed unless asked)

- Make `gt` a soft dependency in `NBAmarket.R` (wrap `library(gt)` in `requireNamespace("gt")` + a graceful degradation path). Today a missing package takes down the entire pipeline — would make Linux CI / alt-environment smoke runs possible.
- Promote `PLAYIN_START_DATE` usage inside `R/playoffs.R:.playin_start_default()` default branch from `2026-04-15` to `2026-04-14` so the hardcoded fallback matches the config default. Left untouched today because the global-var path wins when config is loaded; only matters if config load fails.
