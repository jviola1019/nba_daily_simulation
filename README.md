# NBA Daily Monte Carlo (Player + Team)

[![Audits & Tests](https://github.com/jviola1019/nba/actions/workflows/audits.yml/badge.svg?branch=main)](https://github.com/jviola1019/nba/actions/workflows/audits.yml)
[![Playwright](https://github.com/jviola1019/nba/actions/workflows/playwright.yml/badge.svg?branch=main)](https://github.com/jviola1019/nba/actions/workflows/playwright.yml)

Daily NBA betting research pipeline with:
- player prop simulation
- team market simulation (moneyline, spreads, totals, team totals when available)
- market devigging and shrinkage
- calibration with time-aware CV
- unit-based staking with optional USD conversion
- single latest HTML report (`output/nba_latest.html`) + latest RDS/TXT outputs

## Requirements

- R 4.0+
- API keys:
  - `ODDS_API_KEY` (The Odds API, primary for events/odds/props)
  - `BALLDONTLIE_API_KEY` (optional fallback historical provider)

Create `.env` in repo root:

```env
ODDS_API_KEY=your_odds_api_key
BALLDONTLIE_API_KEY=optional_key
```

## Install Dependencies

Use the dependency installer (includes hoopR install attempts + fallback):

```bash
Rscript R/install_deps.R
```

Installer behavior:
1. tries `hoopR` from CRAN
2. tries `hoopR` from SportsDataverse GitHub
3. keeps fallback provider path active (`nba_official` -> `balldontlie` -> local cache) if hoopR is unavailable

## Run Daily / Date-Based Scoring

```bash
# Today
Rscript run_day.R

# Specific date (recommended: completed historical slate <= yesterday ET)
Rscript run_day.R <YYYY-MM-DD>

# Live watch loop (updates in-progress games, hides finals by default)
Rscript run_day.R <YYYY-MM-DD> --watch --poll_seconds=120 --max_cycles=0

# Live watch with explicit game/player state overrides
Rscript run_day.R <YYYY-MM-DD> --watch --live_game_state=live_games.csv --live_player_state=live_players.csv
```

Nightly scheduler-friendly run (latest-overwrite by default):

```bash
Rscript scripts/run_nightly.R --date=<YYYY-MM-DD> --stage=all
```

Lightweight live-only loop (no backtest/postgame/evaluation heavy steps):

```bash
Rscript scripts/run_live_loop.R --once
Rscript scripts/run_live_loop.R --interval=60 --max_cycles=0
```

Live loop output:
- `output/live_latest.html` (overwrite-only)
- `output/live_loop_latest.log` (overwrite-only)

Live loop parity behavior (strict):
- actionable live odds rows are shown only when parity checks pass
  - player props: fresh + DraftKings-aligned source/book + synchronized live boxscore + minimum boxscore team-match coverage
  - team markets: fresh + ESPN/DraftKings-aligned source/book
- if parity fails, live odds rows are suppressed and the page automatically falls back to projection-only live panels (team/player projected finals)
- this logic is applied in live rendering only; it does not alter daily pregame/evaluation outputs

Live loop performance controls (for 60-second automation):
- `LIVE_REFRESH_SECONDS` (default `60`) controls HTML refresh + loop interval
- `LIVE_SIMULATION_COUNT` (default `4000`) controls live simulation trials (independent from daily `SIMULATION_COUNT`)
- `LIVE_LOOP_FORCE_REFRESH` (default `FALSE`) allows cache-aware cycles instead of hard-refreshing every pass
- `ODDS_CACHE_TTL_MINUTES_LIVE` (default `5`) controls live line cache reuse window
- `LIVE_ODDS_PARITY_MAX_AGE_MIN` and `LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE` enforce fail-closed live actionability

Nightly output retention mode:
- default: writes to `output/nightly_latest` (overwrites latest artifacts)
- set `NIGHTLY_KEEP_HISTORY=TRUE` to keep date-stamped folders

Default date behavior (when no date is passed):
- uses `TIMEZONE` from `config.R` (`America/Chicago` by default)
- before `DEFAULT_RUN_DATE_CUTOFF_HOUR` (default `6`), it auto-runs the **prior** day
- at/after cutoff, it auto-runs the current day
- status-first guard: if prior-day slate is not Final yet, the active date remains prior day
- if the selected date has no events, it auto-rolls forward to the next league day with games (up to `NEXT_GAME_LOOKAHEAD_DAYS`, default `7`)
- if all games on a selected slate are final/completed, it continues rolling forward to the next playable slate
- explicit CLI date always takes precedence

Overnight carryover behavior for explicit "today" date:
- if you pass today (e.g. `2026-02-13`) before cutoff and no events are returned for that date,
  the pipeline retries prior league day (`2026-02-12`) to capture games still in progress after midnight
- if neither requested date nor carryover date has events, the pipeline scans forward for the next date with games
- when scanning forward, the resolver prefers slates that have active games and available lines

CLI overrides for bankroll/unit settings:

```bash
Rscript run_day.R <YYYY-MM-DD> --unit_value_usd=50 --bankroll_units=200
Rscript run_day.R <YYYY-MM-DD> --unit_size=0.5
```

Watch mode flags:
- `--watch` enable continuous polling loop
- `--poll_seconds=<n>` polling interval seconds (default from config)
- `--max_cycles=<n>` stop after n cycles (`0` = run until no active games remain)

## Outputs

Each run overwrites latest artifacts in `output/`:
- `nba_latest.html` (single unified shell with tabs: Player Props / Team Markets / Live In-Game / Postgame Accuracy / Data Quality / Statistics / Methodology)
- `full_results_latest.rds`
- `eval_latest.json` (machine-readable evaluation freshness stamp + evaluated window + domain outputs)
- `eval_latest/` (overall evaluation artifacts)
- `eval_latest/player_props/` (player-props evaluation artifacts)
- `eval_latest/team_markets/` (team-markets evaluation artifacts)
- `config_snapshot_latest.rds`
- `session_info_latest.txt`
- `debug_last.rds` (written only when runtime validation fails)
- run context log `run_logs/audit_context_latest.txt` (overwritten each run unless `RUN_LOG_KEEP_HISTORY=TRUE`)
- prop CSV artifacts refreshed each run from selected source/cache:
  - `data/props/prop_lines_YYYY-MM-DD.csv`
  - `data/props/prop_lines.csv` (latest)

No new date-stamped HTML files are generated by `run_day.R`.

## Audit Documents

Active audit and governance documentation in `docs/audits/`:

- `docs/audits/AUDIT_SPRINT16_EDGE_ENGINE.md` — Sprint 16 CLV-primary edge-engine audit
- `docs/audits/AUDIT_SPRINT16_ABOVE_MARKET.md` — Sprint 16 walk-forward fine-tune for an above-market claim (negative result; no config change)
- `docs/audits/AUDIT_SPRINT17_MUSWEEP_AND_CLV.md` — Sprint 17 mu-shrinkage re-simulation smoke test + opening-line CLV evaluation (negative result; no config change)
- `docs/audits/AUDIT_SPRINT18_FULL_MU_SWEEP.md` — Sprint 18 offline-mode flag + full 9-cell mu-shrinkage sweep across all 3 stats (pending execution; sweep script at `scripts/sprint18_mu_resim.R`)
- `docs/audits/PROMOTION_POLICY.md` — CLV-primary, BH-adjusted, block-bootstrap promotion gates
- `docs/audits/GOVERNANCE_TRACE_MAP.md` — A/B/C governance state machine trace
- `docs/audits/AUDIT_OVER_UNDER_SKEW_2026-03-05.md` — Latest over/under skew analysis
- `docs/audits/AUDIT_SKEW_STAT_TESTS.md` — Statistical skew tests (chi-square, ANOVA, bootstrap)
- `docs/audits/AUDIT_TEAM_MARKETS_AB_2026-03-03.md` — Latest team market A/B comparison
- `docs/audits/AUDIT_EV_BALANCE_2026-03-01.md` — Latest EV balance audit
- `docs/audits/AUDIT_RATE_PRIOR_AB_2026-03-02.md` — Rate prior A/B analysis
- `docs/audits/AUDIT_MODEL_FORENSICS.md` — Consolidated backtest + skew + team market forensics
- `docs/audits/AUDIT_PARITY_AND_GOVERNANCE.md` — Live/pregame parity + governance verification
- `docs/audits/AUDIT_RECOVERY_STRUCTURE.md` — Recovery sprint structure, cleanup, A-state validation
- `docs/audits/AUDIT_TEAM_DISTRIBUTION_<date>.md` — Sprint 13 team scoring distribution vs market (KS divergence)
- `docs/audits/SPRINT13_VERIFICATION.md` — Sprint 13 end-to-end verification: tests, audits, Playwright, cleanup
- `docs/audits/cleanup_manifest.csv` — File triage manifest

Completed sprint plans and superseded dated audits are archived in `legacy/docs/audits/` for provenance.

### Run all audits

`scripts/run_all_audits.R` is the single driver — runs every `audit_*.R` script in
`scripts/`, tees output to `run_logs/sprint13_audits/<script>.log`, writes a
`manifest.json`, and exits non-zero if any audit fails:

```bash
Rscript scripts/run_all_audits.R
```

Daily evaluation/statistics contract (non-optional in `run_day.R`):
- `run_day.R` refreshes cumulative Overall Accuracy + model-vs-market evaluation on every run
- applies even when there are no games or only live/in-progress games
- `output/nba_latest.html` shows an evaluation freshness stamp in `Overall Accuracy` (timestamp + evaluated window + latest resolved archive date)

## Full Tutorial: Simulation + 24/7 Website

### 1) Choose a stable run date (historical, completed slate)
Use a date at or before yesterday ET to avoid partial-day drift.

PowerShell example:
```powershell
$target = (Get-Date).AddDays(-1).ToString("yyyy-MM-dd")
Rscript run_day.R $target
```

### 2) Validate one-off simulation outputs
After the run finishes, verify latest artifacts:
- `output/nba_latest.html`
- `output/latest_snapshot.json`
- `output/latest_qa.json`
- `output/accuracy/accuracy_summary_latest.csv` (postgame, when finals are resolved)
- `run_logs/audit_context_latest.txt`

### 3) Run full tests before going always-on
```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

Force tests to use an exact historical reference date:
```powershell
$env:NBA_TEST_REF_DATE = "2026-02-17"   # must be < system date
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
Remove-Item Env:NBA_TEST_REF_DATE
```

### 4) Start the always-on website service
```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080
```

Alternative (lower-latency live updates with static hosting):

1. Run the daily main-site job once per day (`Rscript run_day.R`)
2. Run the lightweight live loop continuously (`Rscript scripts/run_live_loop.R --interval=60 --max_cycles=0`)
3. Serve `output/nba_latest.html` and `output/live_latest.html` as static pages

Open in browser:
- `http://127.0.0.1:8080/` (site shell)
- `http://127.0.0.1:8080/meta`
- `http://127.0.0.1:8080/accuracy`
- `http://127.0.0.1:8080/qa`

### 5) Configure live cadence for 24/7 operation
```powershell
$env:UPDATE_INTERVAL_PREGAME = "300"   # 5 min
$env:UPDATE_INTERVAL_LIVE = "20"       # 20 sec
$env:KEEP_HISTORY = "FALSE"            # latest-only overwrite mode
$env:TZ = "America/Chicago"
Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080
```

### 6) Keep it running continuously (Windows)
Recommended production pattern:
1. Use Task Scheduler or NSSM to start `Rscript scripts/run_always_on_site.R` at boot.
2. Enable auto-restart on failure.
3. Monitor `/health` and `/qa` endpoints.

PowerShell health check:
```powershell
Invoke-WebRequest http://127.0.0.1:8080/health | Select-Object -ExpandProperty Content
Invoke-WebRequest http://127.0.0.1:8080/accuracy | Select-Object -ExpandProperty Content
Invoke-WebRequest http://127.0.0.1:8080/qa | Select-Object -ExpandProperty Content
```

### 7) Date integrity rule for testing and backfills
- For tests and reproducibility, anchor run/backfill windows to explicit historical dates.
- Avoid future-dated ranges.
- When invoking backfill helpers, use `end <= Sys.Date() - 1`.

## Data Layer and Providers

- Player-prop ingestion (`PROP_LINE_SOURCES` priority chain):
  - `bettingpros_scrape` (primary)
  - `rotowire_scrape` (RotoWire NBA player-props page scrape; multi-book lines)
    - includes per-book rows where available (`draftkings`, `fanduel`, `betmgm`, `caesars`, `betrivers`, etc.)
  - `draftkings_scrape` (website/API scrape fallback)
  - `odds_api` (The Odds API event-level endpoints)
  - `csv` (local offline import)
    - implicit fallback requires dated rows/files by default to avoid stale static CSV reuse
    - undated generic fallback `data/props/prop_lines.csv` is disabled unless `CSV_FALLBACK_ALLOW_UNDATED_GENERIC=TRUE`
  - if primary source is unavailable (e.g., `401`/`429`), the next validated source is promoted and logged
  - source-switch and feed-health events are written to `run_logs/feed_health_log.csv`
  - configurable all-book mode (`INCLUDE_ALL_BOOKMAKER_LINES=TRUE` default) to keep every market line per bookmaker
  - per-row `bookmaker` and `last_update_utc` stored
- Team game lines source chain (`GAME_LINE_SOURCES`):
  - `espn_summary` (default primary in current config)
  - `espn` scoreboard odds feed (fallback)
  - `odds_api` team markets endpoint (fallback when available)
- Official game status ingestion (for filtering finals/live):
  - NBA official scoreboard endpoint (primary)
  - The Odds API scores endpoint (secondary)
  - ESPN scoreboard (fallback)
- Historical/backtest providers:
  - `hoopr` (preferred)
  - `nba_official` (stats.nba.com with ESPN summary fallback when blocked)
  - `balldontlie` (fallback)
  - cache (`data/cache/`) if live provider unavailable
- Historical prop-line sources for backtesting (no live API required):
  - date-keyed cached prop files (`data/cache/prop_lines_YYYY-MM-DD.rds`) are reused for past dates even when stale
  - snapshot archive fallback (`data/snapshots/simulation_results_YYYY-MM-DD.rds`)

Backfill historical caches:

```bash
Rscript R/data_backfill.R --start=2025-10-01 --end=<YYYY-MM-DD>
```

Notes:
- This writes/updates `data/cache/player_box_<season>.rds` and `data/cache/prop_lines_YYYY-MM-DD.rds`.
- Non-game dates remain uncached by design.

Backfill outputs include:
- date-keyed player logs in `data/cache/backfill/player_logs_YYYY-MM-DD.rds`
- date-keyed schedules in `data/cache/backfill/schedule_YYYY-MM-DD.rds`
- season schedule cache files in `data/cache/schedule_<season>.rds` for runtime/backtest reuse

Build/update backtest CSV from snapshot archive:

```bash
Rscript -e "source('config.R'); source('NBAsimulation.R'); source('R/backtest_archive.R'); build_backtest_csv_from_snapshots()"
```

## QA Gates and Hard Stops

Run stops with actionable errors when:
- no events are found for the date and none are found within `NEXT_GAME_LOOKAHEAD_DAYS`
- all books are stale beyond TTL
- historical logs are unavailable after provider retries when `REQUIRE_HISTORICAL_LOGS=TRUE`
- rows are timestamp-missing and `PROP_MISSING_TIMESTAMP_FORCE_STALE=TRUE`

Recommendation freshness guard (pregame recommendations):
- controlled by `RECOMMENDATION_REQUIRE_FRESH_LINES` and `RECOMMENDATION_MAX_AGE_MINUTES`
- excludes stale/over-age pregame recommendations from Best Recommendations
- does not suppress Live In-Game recommendations; live remains governed by live parity/freshness rules

No-games behavior:
- if all prior slates are complete and no future playable slate with lines is found in the lookahead window, output states `No games available`

Publish gate behavior:
- when `PUBLISH_REQUIRE_COMPLETE_DATA=TRUE`, the run blocks publish if required props/team markets/player rates/backtest coverage are missing

Rows are excluded (and logged in report Diagnostics > Data Quality) for:
- missing lines
- missing odds

Live behavior:
- final/completed games are removed from active simulation/report tables by default
- in-progress games remain in output and refresh in watch mode
- watch mode uses short live cache TTLs to reduce API churn while still updating underway games
- explicit live-state overrides are supported via `--live_game_state` and `--live_player_state`
- when provider timestamps are missing, rows retain `timestamp_missing=TRUE` and staleness defaults to age-based unless `PROP_MISSING_TIMESTAMP_FORCE_STALE=TRUE`

## IDs and Registries

Canonical registries:
- `data/registry_players.csv`
- `data/registry_teams.csv`

Player ID priority:
1. upstream provider/NBA id when present
2. existing registry match by normalized name + team
3. deterministic hash `ply_<hash>` from normalized `name|team`

No randomized placeholder IDs.

## Staking Model (Units First)

`config.R` exposes:
- `BANKROLL_UNITS`
- `UNIT_SIZE`
- `UNIT_VALUE_USD`

Stakes are computed in units from conservative Kelly and exported as:
- `stake_units`
- `stake_usd = stake_units * UNIT_VALUE_USD`

Governance remains:
- market anchoring/shrinkage
- `1/8` Kelly (`KELLY_FRACTION = 0.125`)
- max stake cap `2%` bankroll (`MAX_STAKE = 0.02`)
- edge cap `10%` for display (`MAX_EDGE = 0.10`)

## Calibration, CV, and Evaluation

New modules:
- `R/cv_walkforward.R`
- `R/calibration_fit.R`
- `R/calibration_apply.R`
- `R/metrics_eval.R`

Gating calibration safeguards:
- retraining excludes low-fidelity sources via `GATING_CALIBRATION_EXCLUDE_SOURCES` (real-source-only policy)
- non-identity calibrators must beat identity by `GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT` (0.008)
- `GATING_CALIBRATION_FORCE_IDENTITY_STATS` overrides specific stats to identity calibration at apply time (currently: `c("points")` — bypasses beta calibrator that compresses overs)
- runtime shift guard falls back to raw pre-calibration probabilities when transforms over-shift or over-compress (`GATING_CALIBRATION_MAX_MEAN_SHIFT`, `GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT`, `GATING_CALIBRATION_MIN_SPREAD_RATIO`)
- per-stat shrinkage offset via `SHRINKAGE_STAT_OFFSET` (points=+0.15, rebounds=+0.05, assists=+0.05)
- side-bias guard: `PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER` (0.005) allows corrections through
- slope recalibration: `SLOPE_RECAL_ENABLE` = TRUE, damping 0.30, per-stat mean-shift safety guard (`SLOPE_RECAL_MAX_MEAN_SHIFT` = 0.03)
- form recency: `FORM_HALFLIFE_GAMES` = 12 (half-life for exponential form weighting)
- game pace factor: `GAME_PACE_SD` = 0.03 (cross-player pace correlation SD)
- theta estimation: `THETA_ESTIMATION_METHOD` = "mle" (MASS::theta.ml preferred, MoM fallback); `EB_THETA_PSEUDOCOUNT` = 10 (Empirical Bayes shrinkage toward league median)
- theta multipliers: `MARKET_ANCHOR_THETA_MULT_PTS` = 0.70, `_REB` = 3.0, `_AST` = 2.5 (NegBin overdispersion; also used as fallback when player-specific theta estimation fails)
- correlation shrinkage: `CORRELATION_SHRINKAGE_METHOD` = "ledoit_wolf" (analytically optimal via corpcor::cor.shrink; "linear" as legacy fallback)
- correlation defaults: `DEFAULT_CORR_PTS_REB` = 0.15, `DEFAULT_CORR_PTS_AST` = 0.20, `DEFAULT_CORR_REB_AST` = 0.10 (population-average NBA Spearman correlations)
- empirical minutes SD: `USE_EMPIRICAL_MINUTES_SD` = TRUE (per-player SD from game logs; falls back to injury-status defaults)
- positional defense: `USE_POSITIONAL_OPPONENT_ADJ` = TRUE (guard/wing/big opponent factors; team-level fallback for < 3 games)
- Brier Skill Score (BSS): `metric_bss()` in metrics_eval.R (vs climatology and vs market reference)

Supports per-stat calibrator selection among:
- isotonic
- spline/GAM
- Platt/logistic
- beta calibration

Selection order:
1. logloss
2. Brier
3. ECE

Calibrators are stored in `calibration/calibration_models/` with index:
- `calibration_index.rds`

### Example: Fit Calibrators from Historical Predictions

```r
source("R/calibration_fit.R")
pred_df <- read.csv("backtest/results/walk_forward_2025-10-20_2025-11-01.csv")
pred_df$game_date <- as.Date(pred_df$game_date)
idx <- fit_calibration_models(
  predictions_df = pred_df,
  stat_col = "stat",
  pred_col = "prob_over",
  actual_col = "actual_over",
  date_col = "game_date"
)
print(idx)
```

### Example: Metrics Table

```r
source("R/metrics_eval.R")
m <- evaluate_prediction_frame(data.frame(pred = c(0.55, 0.47), actual = c(1, 0)))
print_metrics_eval(m, title = "Quick Eval")
```

### Full Evaluation & Backtesting CLI

Run research-grade model-vs-market evaluation over a date window:

```bash
Rscript scripts/evaluate_model.R --start=2026-01-04 --end=2026-02-19 --domain=player_props --out=output/eval_latest --cv=walk_forward --seed=42 --perm_n=2000 --boot_n=1000
```

Outputs (overwrite-by-default):
- `output/eval_latest/metrics_summary.csv`
- `output/eval_latest/metrics_by_bucket.csv`
- `output/eval_latest/calibration_plot_data.csv`
- `output/eval_latest/model_comparison.csv`
- `output/eval_latest/stat_tests.csv`
- `output/eval_latest/eval_context_latest.txt`
- `output/eval_latest/eval_report_latest.html`

Optional history retention:
- `KEEP_EVAL_HISTORY=true`
- `EVAL_HISTORY_RETENTION=200`

Methodology reference:
- `docs/EVALUATION_METHODS.md`

## Teams Tab

The unified latest report includes a Team Markets tab with:
- moneyline
- spreads
- totals
- team totals (when available)

Per-row fields include:
- market odds/line
- devigged market probability
- model probability
- blended probability
- EV and edge
- `stake_units` / `stake_usd`
- bookmaker and `last_update_utc`
- stale flag

## Statistics Tab

The unified latest report includes a Statistics tab with:
- season backtest accuracy summary (when `backtest/results/walk_forward_*.csv` exists)
- per-stat metrics (accuracy, Brier, log-loss)
- blocked k-fold diagnostics
- t-test significance diagnostics on backtest separation and player splits
- ANOVA significance tests over recent player/team historical logs

Config controls:
- `STATS_LOOKBACK_DAYS`
- `STATS_K_FOLDS`
- `SEASON_BACKTEST_RESULTS_DIR`
- `ESPN_LOG_PROVIDER_MAX_DAYS`

## Testing

Run all tests:

```bash
Rscript -e "testthat::test_dir('tests/testthat', reporter='summary')"
```

Targeted new automation tests:

```bash
Rscript -e "testthat::test_file('tests/testthat/test-daily-eval-contract.R', reporter='summary')"
Rscript -e "testthat::test_file('tests/testthat/test-eval-freshness.R', reporter='summary')"
Rscript -e "testthat::test_file('tests/testthat/test-live-loop.R', reporter='summary')"
```

Run strict math/freshness audit against latest HTML + snapshot:

```bash
Rscript scripts/audit_math.R --html=output/nba_latest.html
```

Run strict over/under side-skew attribution audit (resolved-only, points/rebounds/assists):

```bash
Rscript scripts/audit_over_under_skew.R
```

Notes on test dates:
- test runs default to `TEST_RUN_DATE = Sys.Date() - 1` (historical, never future-dated)
- some fixture files intentionally use fixed historical sample dates to keep parser tests deterministic
- you can force a specific historical anchor with `NBA_TEST_REF_DATE=YYYY-MM-DD`

## Postgame Accuracy

Generate/update postgame accuracy for a slate date:

```bash
Rscript scripts/postgame_accuracy.R --date=2026-02-19
```

Artifacts (overwrite-only by default):
- `output/projections/projections_latest.csv`
- `output/projections/team_projections_latest.csv`
- `output/accuracy/accuracy_latest.csv`
- `output/accuracy/accuracy_summary_latest.csv`
- `output/accuracy/accuracy_context_latest.txt`

Behavior:
- if games are not final, status is `pending` and accuracy remains deferred
- once all games are final, metrics/diagnostics are recomputed automatically and shown in:
  - `output/nba_latest.html` (`Postgame Accuracy` panel)
  - always-on `/accuracy` endpoint

Detailed spec: `docs/POSTGAME_ACCURACY.md`

Fixtures for API parsing are under:
- `tests/fixtures/odds_api_events.json`
- `tests/fixtures/odds_api_event_props.json`
- `tests/fixtures/odds_api_team_markets.json`

Tests run without live API calls.

## Deployment

### Quick Start (Terminal)

```bash
Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080
```

Open `http://127.0.0.1:8080` in your browser. The site auto-detects live games and switches between pregame (5-min refresh) and live (30-sec refresh) cadences.

### Background Mode (No Terminal Required)

```bash
scripts\start_site.bat              # Start in background
scripts\start_site.bat 8080         # Custom port
scripts\start_site.bat 8080 0.0.0.0 # Custom port + host

scripts\stop_site.bat               # Stop background process
```

Log output: `output/site.log`

### Auto-Start on Windows Login

Run once with admin privileges:

```bash
scripts\deploy_windows_task.bat
```

This creates a Windows Task Scheduler task (`NBA_AlwaysOn`) that starts the site on every login. To remove: `schtasks /delete /tn "NBA_AlwaysOn" /f`

### Daily Pregame (Scheduled, Standalone)

Run once daily, typically after 6am CT when the prior slate is final:

```bash
# Linux/Mac cron (6:15am CT daily)
15 6 * * * cd /path/to/nba && Rscript run_day.R >> run_logs/cron.log 2>&1

# Windows Task Scheduler equivalent:
# Action: Rscript.exe
# Arguments: run_day.R
# Start in: C:\path\to\nba
# Trigger: Daily at 6:15 AM
```

For a specific date: `Rscript run_day.R 2026-03-01`

### Live Loop (Standalone Background Process)

Continuously refreshes in-game odds during live games:

```bash
# Run indefinitely (max_cycles=0 = unlimited)
nohup Rscript scripts/run_live_loop.R --max_cycles=0 >> run_logs/live_loop.log 2>&1 &

# Single one-shot cycle (useful for testing)
Rscript scripts/run_live_loop.R --once
```

Output: `output/live_latest.html` (auto-refreshes in browser via `<meta http-equiv="refresh">`).

Heavy context (player logs, rates, correlation matrix) is cached for 900s between cycles via `LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS`. Live odds/props are always fetched fresh. Timeout is scoped to heavy context loading only (default 90s) — simulation runs without time limit.

### Always-On Site (Recommended for 24/7 Operation)

The always-on site serves both pregame and live data from a single process:

```bash
Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080
```

**How it works:**
1. Pregame: shells out to `Rscript run_day.R` (process isolation prevents memory leaks)
2. Live: after pregame completes, detects in-progress games via ESPN scoreboard and runs `score_games_today(live_mode=TRUE)` in-process
3. Results are merged into a single snapshot served at `/`

**Endpoints:**
- `/` — Dashboard (dark sportsbook theme with column sorting, search, live indicators)
- `/props` — Player props JSON
- `/teams` — Team markets JSON
- `/live` — Live in-game JSON
- `/refresh` — Manual refresh trigger
- `/health` — Health check
- `/qa` — QA status
- `/accuracy` — Postgame accuracy

**Update intervals** (auto-adapting):
- Pregame: every 300s (configurable: `UPDATE_INTERVAL_PREGAME`)
- Live games detected: every 30s (configurable: `UPDATE_INTERVAL_LIVE`)
- The scheduler auto-adapts based on game state via `nba_recommended_poll_seconds()`

### Live Prop Source Priority

Live mode uses a separate source priority chain optimized for speed:
1. `draftkings_scrape` — Direct sportsbook API (fastest, no HTML parsing)
2. `bettingpros_scrape` — Public API backup
3. `rotowire_scrape` — Multi-book scrape fallback

Configurable via `LIVE_PROP_LINE_SOURCES` in `config.R`. Cache TTL for live is 120s (vs 300s pregame).

### Architecture Note

Both pregame and live paths share the same `score_games_today()` core in NBAsimulation.R, diverging only via the `live_mode` flag. Dynamic shrinkage, gating calibration, and EV formulas are identical across both paths (aligned in Sprint 8/11).

### Health Monitoring

```powershell
Invoke-WebRequest http://127.0.0.1:8080/health | Select-Object -ExpandProperty Content
Invoke-WebRequest http://127.0.0.1:8080/qa | Select-Object -ExpandProperty Content
```

### Cloud Hosting (No Local Computer Required)

To run the pipeline 24/7 without keeping a personal computer on, deploy to a cloud VM or VPS:

**Option 1: AWS EC2 / Azure VM / Google Cloud Compute (Recommended)**
1. Provision a small VM (e.g., AWS `t3.small`, 2 GB RAM, ~$15/mo)
2. Install R 4.0+ and dependencies (`Rscript R/install_deps.R`)
3. Clone the repo and configure `.env` with API keys
4. Run as a systemd service (Linux) or Windows Service (Windows Server):

```bash
# Linux systemd service (/etc/systemd/system/nba-site.service)
[Unit]
Description=NBA Always-On Site
After=network.target

[Service]
Type=simple
User=ubuntu
WorkingDirectory=/home/ubuntu/nba
ExecStart=/usr/bin/Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=8080
Restart=always
RestartSec=30

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl enable nba-site && sudo systemctl start nba-site
```

5. Access from anywhere via the VM's public IP (add firewall rule for port 8080)

**Option 2: Oracle Cloud Free Tier (Free)**
- Oracle offers always-free ARM VMs (4 OCPU, 24 GB RAM) — more than sufficient
- Same setup as Option 1 with systemd
- No cost for continuous operation

**Option 3: DigitalOcean / Linode / Vultr (Budget)**
- $5-12/mo for a 1-2 GB VPS
- Same Linux setup as above
- Most providers offer automated snapshots for backup

**Option 4: Railway / Render (PaaS)**
- Deploy via Dockerfile (R base image + dependencies)
- Auto-restart on crash, built-in logging
- $5-7/mo for always-on containers

**Networking tips:**
- Use a reverse proxy (nginx/Caddy) to add HTTPS and a custom domain
- For private access only, use a VPN or SSH tunnel (`ssh -L 8080:localhost:8080 user@vm`)
- The site binds to `0.0.0.0` for remote access; use `127.0.0.1` for local-only

## Live Report Audit + Runbook

- Live loop audit: `docs/audits/AUDIT_LIVE_LOOP.md`
- Daily evaluation contract audit: `docs/audits/AUDIT_DAILY_EVAL_CONTRACT.md`
- Deployment guide (daily job + live loop): `docs/DEPLOYMENT.md`

## File/Entry-Point Map (Current)

Primary entry points:

- `run_day.R` — governed main-site pipeline (`output/nba_latest.html`) with daily evaluation refresh
- `scripts/run_live_loop.R` — lightweight live-only loop (`output/live_latest.html`)
- `scripts/run_always_on_site.R` — existing always-on HTTP app / snapshot server
- `scripts/evaluate_model.R` — explicit evaluation CLI (research / validation)
- `scripts/postgame_accuracy.R` — postgame accuracy CLI

Core modules:

- `NBAsimulation.R` — scoring/simulation engine + live in-game simulation
- `NBAmarket.R` — HTML rendering (main + live), tables, UI logic
- `NBAmetrics.R` — devig, EV, shrinkage, staking primitives
- `R/postgame_accuracy.R` — closed-loop accuracy + cumulative backtest evaluation panels
- `R/daily_eval_contract.R` — daily evaluation orchestration + `output/eval_latest.json`
- `R/publish_policy.R` — governance / publish state / execution gating

Repo hygiene:

- Unreferenced ad hoc diagnostic scripts (`scripts/check_*`, `scripts/debug_retrain*.R`) were quarantined to `legacy/scripts/diagnostics/` to reduce top-level clutter without affecting production entry points.
