## =============================================================================
## NBA Monte Carlo Simulation - Configuration File
## =============================================================================
##
## Centralises all tunable parameters for simulation, model estimation,
## calibration, market analytics and betting governance.  Defaults reflect
## conservative assumptions.  See README for guidance.
## =============================================================================

suppressPackageStartupMessages({
  if (!requireNamespace("lubridate", quietly = TRUE)) {
    stop("Package 'lubridate' is required. Install with: install.packages('lubridate')")
  }
  library(lubridate)
})

## =============================================================================
## LOAD .env FILE (API keys, secrets — gitignored)
## =============================================================================

local({
  env_file <- file.path(getwd(), ".env")
  if (file.exists(env_file)) {
    envs <- readLines(env_file, warn = FALSE)
    for (line in envs) {
      line <- trimws(line)
      if (nzchar(line) && !grepl("^#", line) && grepl("=", line)) {
        parts <- strsplit(line, "=", fixed = TRUE)[[1]]
        key <- trimws(parts[1])
        val <- trimws(paste(parts[-1], collapse = "="))
        ## Only set when truly unset. Respect explicitly-empty env vars so users
        ## can disable a provider without editing .env files.
        if (is.na(Sys.getenv(key, unset = NA_character_))) {
          do.call(Sys.setenv, setNames(list(val), key))
        }
      }
    }
  }
})

.cfg_env_flag <- function(key, default = FALSE) {
  dflt <- if (isTRUE(default)) "true" else "false"
  raw <- tolower(trimws(Sys.getenv(key, unset = dflt)))
  raw %in% c("1", "true", "yes", "y")
}

.cfg_env_num <- function(key, default = NA_real_) {
  raw <- trimws(Sys.getenv(key, unset = as.character(default)))
  val <- suppressWarnings(as.numeric(raw))
  if (!is.finite(val)) {
    suppressWarnings(as.numeric(default))
  } else {
    val
  }
}

.cfg_env_int <- function(key, default = NA_integer_) {
  val <- .cfg_env_num(key, default = default)
  iv <- suppressWarnings(as.integer(round(val)))
  if (!is.finite(iv)) suppressWarnings(as.integer(default)) else iv
}

## Minimum R version check
if (getRversion() < "4.0.0") {
  warning("This model is tested on R 4.0+. You are running R ", getRversion(),
          ". Some features may not work correctly.", call. = FALSE)
}

## =============================================================================
## REPRODUCIBILITY
## =============================================================================

SEED <- 42L
set.seed(SEED)

## R 4.5+ compatibility
if (getRversion() >= "4.5.0") {
  suppressWarnings(RNGversion("4.5.0"))
  set.seed(SEED)
}

## =============================================================================
## SIMULATION PARAMETERS
## =============================================================================

## Number of Monte Carlo draws per player/game.
SIMULATION_COUNT <- 10000L

## Half-life (in games) for exponential decay when weighting recent performances.
FORM_HALFLIFE_GAMES <- 12

## Minimum games required for per-player rate estimation.
## Players with fewer games are shrunk toward league averages.
MIN_GAMES_FOR_PLAYER <- 15L

## Minimum projected minutes for inclusion in simulation.
## Players below this threshold are excluded to avoid degenerate distributions.
MIN_PROJECTED_MINUTES <- 8

## Empirical minutes SD: use per-player historical minutes SD instead of flat
## injury-status-based SDs (Sprint 16). Requires >= EMPIRICAL_MINUTES_SD_MIN_GAMES.
USE_EMPIRICAL_MINUTES_SD <- TRUE
EMPIRICAL_MINUTES_SD_MIN_GAMES <- 5L

## =============================================================================
## POSITIONAL OPPONENT DEFENSE (Sprint 16)
## =============================================================================
## Per-position (guard/wing/big) opponent defense factors instead of team-aggregate.
USE_POSITIONAL_OPPONENT_ADJ <- TRUE
POSITIONAL_OPP_MIN_GAMES <- 3L

## =============================================================================
## PLAYOFFS (Sprint 13)
## =============================================================================
## Season-type awareness for NBA playoffs. Playoffs differ structurally from
## regular season: shorter rotations (typically 8 vs 9-10), rest differential
## matters more, series context (wins/losses/elimination) shifts intensity.
## Auto-detect by date; override via season_type parameter at call sites.
IS_PLAYOFFS_AUTO_DETECT <- TRUE
PLAYOFFS_START_DATE <- Sys.getenv("PLAYOFFS_START_DATE", unset = "2026-04-18")
## Play-in tournament window (covers 2026-04-14 through 2026-04-17 for the 2026 season).
PLAYIN_START_DATE <- Sys.getenv("PLAYIN_START_DATE", unset = "2026-04-14")
## Tighten rotation to top-N players by projected minutes when is_playoffs=TRUE.
PLAYOFF_ROTATION_DEPTH <- 8L
## Hard per-game cap on any single player's projected minutes in playoffs/play-in.
PLAYOFF_MAX_SINGLE_PLAYER_MINUTES <- as.integer(
  Sys.getenv("PLAYOFF_MAX_SINGLE_PLAYER_MINUTES", unset = "44")
)
## Floor (in projected minutes) below which a player is zeroed out in playoffs.
PLAYOFF_MIN_MINUTES_THRESHOLD <- 20
## Enable series context feature engineering (game number, series record, rest diff).
PLAYOFF_SERIES_CONTEXT_ENABLED <- TRUE
## Modest home court multiplier applied to team mu in playoff home games.
PLAYOFF_HOME_COURT_MULTIPLIER <- 1.015
## Hard timeout for the run_day.R subprocess launched by the always-on site.
## If the subprocess exceeds this wall-clock budget it is killed and the lock is cleared.
SUBPROCESS_TIMEOUT_SEC <- as.integer(
  Sys.getenv("SUBPROCESS_TIMEOUT_SEC", unset = "600")
)

## =============================================================================
## PROP TYPES
## =============================================================================

## Stat types to simulate: individual + combo
PROP_TYPES <- c("points", "rebounds", "assists", "pra")

## =============================================================================
## CALIBRATION SETTINGS
## =============================================================================

## Calibration method: "iso", "platt", "beta", "ensemble"
## Professional standard: isotonic regression (nonparametric, no distributional
## assumptions) as primary; Platt scaling as parametric cross-check.
CALIBRATION_METHOD <- "iso"

## Pre-trained ensemble calibration model path
ENSEMBLE_CALIBRATION_FILE <- "calibration/calibration_models/ensemble_calibration_nba.rds"

## Post-shrinkage gating calibration (institutional publish layer).
## This calibrates the published probability after market blending.
GATING_CALIBRATION_ENABLED <- TRUE
## Methods evaluated in walk-forward CV; best selected by Brier skill score vs market.
GATING_CALIBRATION_METHODS <- c("logistic", "beta", "isotonic")
## Optional runtime pin. Leave NULL to use the best per-stat method from the
## gating calibration index selected by walk-forward CV.
GATING_CALIBRATION_PREFERRED_METHOD <- NULL
GATING_CALIBRATION_MODEL_DIR <- file.path("calibration", "calibration_models", "gating")
GATING_CALIBRATION_MIN_ROWS <- 75L
## Exclude ALL non-real data sources from calibration training.
## Only real market-sourced prop lines are used for model fitting.
GATING_CALIBRATION_EXCLUDE_SOURCES <- c("synthetic_historical", "synthetic", "snapshot_archive")
## Minimum out-of-sample logloss gain versus identity required to keep a calibrator.
GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT <- 0.008
## Per-stat override: lower threshold for rebounds/assists allows isotonic selection
## when global threshold would reject. Falls back to global MIN_LOGLOSS_IMPROVEMENT.
GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT <- list(
  points   = 0.008,
  rebounds = 0.005,
  assists  = 0.005
)
## Force identity calibration for specific stats.  Overrides retrained models
## at apply time when the calibrator's BSS is negligible and compression
## destroys edge.  Points removed Sprint 17 (analytical CDF fixes raw probs;
## isotonic preferred to avoid Beta over-compression).
GATING_CALIBRATION_FORCE_IDENTITY_STATS <- c("assists", "points", "rebounds", "h2h", "spreads", "totals")  # Sprint 30: all stats incl. team markets (no calibrators for team mkts)
## Sprint 23: Assists stays on identity (market edge intact without calibration).
## Points reverted to identity (beta calibrator slope 0.094 = over-compression).
## Rebounds gating RE-ENABLED (isotonic BSS 0.017; Brier -0.0021 vs market).
## Per-stat preferred calibrator method.  NULL = use whatever retrained best.
GATING_CALIBRATION_PREFERRED_METHOD_BY_STAT <- list(
  points   = "isotonic",
  rebounds = NULL,
  assists  = NULL
)
## Runtime guardrails on calibrator-induced distribution shift.
GATING_CALIBRATION_MAX_MEAN_SHIFT <- 0.08
GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT <- 0.15
GATING_CALIBRATION_MIN_SPREAD_RATIO <- 0.30
GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW <- TRUE
## Allow blended fallback: when spread_ratio is low but non-zero, blend raw
## and calibrated to achieve min_spread_ratio instead of pure raw fallback.
GATING_CALIBRATION_ALLOW_BLENDED_FALLBACK <- TRUE

## =============================================================================
## PER-STAT PROP MODEL SELECTION (Scope 1)
## =============================================================================
## Picks which wrapper in R/models/ computes prob_over for each stat at runtime.
## Baseline = "glm" for points/rebounds/assists based on the 2026-04-14 shootout
## (run_logs/model_shootout_20260414.md): GLM beats negbin_copula on LogLoss,
## Brier, ECE, and cal_slope sign for all three stats. Unlisted stats stay on
## the raw NegBin+copula path. Env overrides: NBA_MODEL_SELECTION_<STAT>.
MODEL_SELECTION_PER_STAT <- list(
  points   = Sys.getenv("NBA_MODEL_SELECTION_POINTS",   unset = "glm"),
  rebounds = Sys.getenv("NBA_MODEL_SELECTION_REBOUNDS", unset = "glm"),
  assists  = Sys.getenv("NBA_MODEL_SELECTION_ASSISTS",  unset = "glm")
)
## Rolling training window used by the production GLM fitter.
GLM_PROD_TRAIN_WINDOW_DAYS <- as.integer(Sys.getenv("GLM_PROD_TRAIN_WINDOW_DAYS", unset = "60"))
## Minimum rows per stat before the GLM fit is accepted.
GLM_PROD_MIN_TRAIN_ROWS <- as.integer(Sys.getenv("GLM_PROD_MIN_TRAIN_ROWS", unset = "200"))

## =============================================================================
## PROFESSIONAL AUDIT / STATISTICAL TESTING
## =============================================================================

## Walk-forward cross-validation settings for calibration model selection.
## n_splits: number of expanding-window folds (minimum 5 for stability).
## min_test_size: minimum observations per test fold.
CALIBRATION_CV_N_SPLITS <- 5L
CALIBRATION_CV_MIN_TEST_SIZE <- 30L

## Brier skill score reference: compare model vs market baseline.
## BSS = 1 - Brier_model / Brier_market. BSS > 0 = model beats market.
## Minimum BSS required to accept calibrated model over identity.
CALIBRATION_MIN_BSS_VS_MARKET <- 0.0

## Reliability diagram bins for visual calibration audit.
CALIBRATION_RELIABILITY_BINS <- 10L

## Minimum resolved props per stat type for calibration to be considered valid.
CALIBRATION_MIN_RESOLVED_PER_STAT <- 100L

## Closing-line value (CLV) tracking — measures if model predictions
## anticipate line movement (professional benchmark for model skill).
CLV_TRACKING_ENABLED <- .cfg_env_flag("CLV_TRACKING_ENABLED", default = TRUE)
CLV_LOG_FILE <- Sys.getenv("CLV_LOG_FILE", unset = file.path("run_logs", "clv_log.csv"))
CLV_OPENING_LEDGER_FILE <- Sys.getenv("CLV_OPENING_LEDGER_FILE", unset = file.path("output", "opening_lines_ledger.csv"))
CLV_CLOSING_LEDGER_FILE <- Sys.getenv("CLV_CLOSING_LEDGER_FILE", unset = file.path("output", "closing_lines_ledger.csv"))
CLV_MIN_PICKS_FOR_PROMOTION <- .cfg_env_int("CLV_MIN_PICKS_FOR_PROMOTION", default = 500L)
CLV_PROMOTION_MIN_MEAN_BPS <- .cfg_env_num("CLV_PROMOTION_MIN_MEAN_BPS", default = 100)
CLV_BLOCK_BOOTSTRAP_BLOCK_LENGTH <- .cfg_env_int("CLV_BLOCK_BOOTSTRAP_BLOCK_LENGTH", default = 14L)

## Sprint 16 edge-engine controls.
SGP_ENGINE_ENABLE <- .cfg_env_flag("SGP_ENGINE_ENABLE", default = FALSE)
SGP_MAX_LEGS <- .cfg_env_int("SGP_MAX_LEGS", default = 3L)
SGP_MIN_EDGE_VS_BOOK <- .cfg_env_num("SGP_MIN_EDGE_VS_BOOK", default = 0.015)
SGP_CANDIDATE_POOL_SIZE <- .cfg_env_int("SGP_CANDIDATE_POOL_SIZE", default = 200L)
SGP_CORRELATION_SOURCE_LABEL_ENABLE <- .cfg_env_flag("SGP_CORRELATION_SOURCE_LABEL_ENABLE", default = TRUE)

LATE_NEWS_DETECTOR_ENABLE <- .cfg_env_flag("LATE_NEWS_DETECTOR_ENABLE", default = TRUE)
LATE_NEWS_REFRESH_WINDOW_MINUTES <- .cfg_env_int("LATE_NEWS_REFRESH_WINDOW_MINUTES", default = 90L)
LATE_NEWS_MIN_FLIP_SEVERITY <- strsplit(Sys.getenv("LATE_NEWS_MIN_FLIP_SEVERITY", unset = "Q_to_Out,GTD_to_Out,Active_to_Out"), ",", fixed = TRUE)[[1]]
LATE_NEWS_MAX_FLIP_EVENTS <- .cfg_env_int("LATE_NEWS_MAX_FLIP_EVENTS", default = 3L)
LATE_NEWS_REFRESH_RATE_LIMIT_MINUTES <- .cfg_env_int("LATE_NEWS_REFRESH_RATE_LIMIT_MINUTES", default = 10L)
USAGE_REALLOC_METHOD <- Sys.getenv("USAGE_REALLOC_METHOD", unset = "same_roster_historical")

REF_CREW_PRIOR_ENABLE <- .cfg_env_flag("REF_CREW_PRIOR_ENABLE", default = TRUE)
REF_FT_SENSITIVE_THRESHOLD <- .cfg_env_num("REF_FT_SENSITIVE_THRESHOLD", default = 4.0)
REF_FT_MULTIPLIER_CAP <- .cfg_env_num("REF_FT_MULTIPLIER_CAP", default = 0.08)
REF_CREW_MIN_GAMES_SAMPLE <- .cfg_env_int("REF_CREW_MIN_GAMES_SAMPLE", default = 40L)
REF_CREW_SOURCE_PRIORITY <- strsplit(Sys.getenv("REF_CREW_SOURCE_PRIORITY", unset = "official_nba,nbastuffer,espn_summary"), ",", fixed = TRUE)[[1]]
REF_CREW_PRIOR_FILE <- Sys.getenv("REF_CREW_PRIOR_FILE", unset = file.path("data", "referee_crew_priors.csv"))

BLOWOUT_MINUTES_DISCOUNT_ENABLE <- .cfg_env_flag("BLOWOUT_MINUTES_DISCOUNT_ENABLE", default = TRUE)
BLOWOUT_SPREAD_THRESHOLD <- .cfg_env_num("BLOWOUT_SPREAD_THRESHOLD", default = 10.0)
BLOWOUT_DISCOUNT_CURVE <- Sys.getenv("BLOWOUT_DISCOUNT_CURVE", unset = "piecewise_linear")
BLOWOUT_STARTERS_MAX_DISCOUNT <- .cfg_env_num("BLOWOUT_STARTERS_MAX_DISCOUNT", default = 0.05)
BLOWOUT_BENCH_MAX_DISCOUNT <- .cfg_env_num("BLOWOUT_BENCH_MAX_DISCOUNT", default = 0.25)
BLOWOUT_ARCHETYPE_MINUTES_CUTOFF <- .cfg_env_num("BLOWOUT_ARCHETYPE_MINUTES_CUTOFF", default = 20.0)

## Backtest label policy for pushes (stat == line).
## "exclude" = remove from Bernoulli metrics/calibration (recommended).
## "half" = map push to 0.5.
## "under" = map push to 0.
BACKTEST_PUSH_POLICY <- "exclude"
BACKTEST_INTEGRITY_SAMPLE_N <- 50L
BACKTEST_INTEGRITY_LOG_FILE <- file.path("run_logs", "integrity_audit_log.csv")

## Live prop snapshot logging — opt-in infrastructure for live vs pregame comparison.
## When enabled, each simulate_live_game_state() call appends prop rows (with timestamp)
## to a dated CSV in LIVE_PROP_LOG_DIR. Disabled by default to avoid disk growth.
LIVE_PROP_LOG_ENABLE         <- TRUE
LIVE_PROP_LOG_DIR            <- file.path("run_logs", "live_props")
LIVE_PROP_LOG_RETENTION_DAYS <- 30

## =============================================================================
## MARKET INTEGRATION / SHRINKAGE
## =============================================================================

## Shrinkage: final_prob = (1-SHRINKAGE)*model + SHRINKAGE*market
## Sprint 20: Reduced from 0.70 to 0.30. MU_MARKET_SHRINKAGE (0.40-0.45) already
## incorporates market information at the distribution level before simulation.
## Probability-level shrinkage is now a LIGHT smoothing step, not the primary
## market anchor. Total effective market influence: ~56% late-season (was ~78%).
SHRINKAGE <- 0.30

## Market-anchored shrinkage: used when model has NO independent signal
## (i.e., no historical logs; rates derived entirely from prop lines).
## Higher value → defer more to market (correct when model ≈ market).
SHRINKAGE_MARKET_ANCHORED <- 0.85

## Dynamic shrinkage adjustments (professional: release model weight gradually)
USE_DYNAMIC_SHRINKAGE <- TRUE
SHRINKAGE_BASE <- 0.30  # Sprint 20: was 0.65; mu shrinkage absorbs market correction
SHRINKAGE_EARLY_SEASON_ADJ <- 0.10   # < SHRINKAGE_EARLY_GAMES_CUTOFF games: trust market more
SHRINKAGE_LATE_SEASON_ADJ  <- -0.05  # Sprint 21: was -0.10; halved — raw model under-predicts overs
SHRINKAGE_EARLY_GAMES_CUTOFF <- 20L  # games below this → early-season adjustment
SHRINKAGE_LATE_GAMES_CUTOFF  <- 60L  # games at/above this → late-season adjustment
## Per-stat shrinkage offset (added to effective_shrinkage for specific stat types).
## WARNING: positive offset INCREASES effective shrinkage (trusts market MORE).
## Sprint 20: All set to 0.0 — mu market shrinkage per stat (0.40-0.45) handles
## stat-specific market correction at the distribution level.
SHRINKAGE_STAT_OFFSET <- list(
  points   =  0.0,    # Sprint 20: was 0.05; mu shrinkage absorbs
  rebounds =  0.0,
  assists  =  0.0     # Sprint 20: was 0.05; mu shrinkage absorbs
)
## Absolute floor for effective shrinkage. Prevents amplifying raw model bias
## when the model systematically under-predicts overs in late season.
## Sprint 21: With model mean P(over)=0.433 in March, giving it 80% weight (eff=0.20)
## was too aggressive. Floor of 0.25 ensures at least 25% market weight.
SHRINKAGE_FLOOR <- 0.25

## =============================================================================
## MARKET-INFORMED MU SHRINKAGE (Sprint 18)
## =============================================================================
## Shrink model mu toward the market prop line BEFORE simulation.
## This fixes the root cause of under-skew: mu_pts from game logs is systematically
## below market lines because per-minute rates underestimate (nonlinear minutes-production).
## mu_blended = (1 - MU_MARKET_SHRINKAGE) * mu_model + MU_MARKET_SHRINKAGE * prop_line
MU_MARKET_SHRINKAGE <- 0.50         # Sprint 21: was 0.40; pull mu further toward market
MU_MARKET_SHRINKAGE_BY_STAT <- list(
  points   = 0.50,   # Sprint 29: was 0.60; reduce compression — model rate improving, slope 0.16 too compressed
  rebounds = 0.57,    # Sprint 23 Candidate B: was 0.50; pull mu further toward market for rebounds
  assists  = 0.60     # Sprint 30: was 0.50; model under-predicts assists (raw 42.7% vs actual 48.1%)
)
MU_MARKET_SHRINKAGE_MIN_N_GAMES <- 8L  # Sprint 23 Candidate B: was 10; apply earlier

## =============================================================================
## THETA BOUNDS (Sprint 18)
## =============================================================================
## Clamp MLE theta relative to mu after Empirical Bayes shrinkage.
## Floor prevents extreme overdispersion (suppresses P(over)).
## Ceiling prevents near-Poisson collapse (theta → Inf).
THETA_FLOOR_MULT <- list(points = 1.0, rebounds = 0.90, assists = 1.2)  # Sprint 23 Candidate C: reb 1.0→0.90 (more overdispersion)
THETA_CEILING_MULT <- list(points = 10.0, rebounds = 8.0, assists = 6.0)

## =============================================================================
## SKEW GOVERNANCE (Sprint 18)
## =============================================================================
## Automated EV skew detection to prevent publishing skewed recommendations.
SKEW_GOVERNANCE_ENABLE <- TRUE
SKEW_MAX_OVER_UNDER_RATIO <- 5.0     # hard-fail if +EV under/over ratio > 5.0x (Sprint 34: empirically validated; market over-prices overs ~2.5pp creating structural 4-5x ratio)
SKEW_WARN_OVER_UNDER_RATIO <- 1.8    # warning threshold
SKEW_MIN_PROPS_FOR_GATE <- 30L       # don't gate on tiny slates
SKEW_MAX_MEAN_PROB_DEVIATION <- 0.06  # mean blended P(over) must be within 6pp of 0.50

## =============================================================================
## KELLY CRITERION & STAKING
## =============================================================================

## Fraction of Kelly criterion (1/8 Kelly = conservative)
KELLY_FRACTION <- 0.125

## Maximum believable edge (cap)
MAX_EDGE <- 0.10

## Maximum stake as fraction of bankroll per prop
MAX_STAKE <- 0.02

## Standard sportsbook vig
VIG <- 0.10

## Unit-based staking
BANKROLL_UNITS  <- 100     # Persistent bankroll in units
UNIT_SIZE       <- 100 / BANKROLL_UNITS   # 1 unit as % of bankroll
UNIT_VALUE_USD  <- 25      # Dollar value per unit (user-configurable)

## Edge classification tiers
EDGE_TIER_REALISTIC  <- 0.05   # <= 5%  = realistic
EDGE_TIER_OPTIMISTIC <- 0.10   # <= 10% = optimistic
EDGE_TIER_SUSPICIOUS <- 0.15   # <= 15% = suspicious; above = implausible

## Maximum probability edge for display and EV computation (Sprint 33)
## Clamps |model_prob - market_prob| before EV calculation to prevent
## unrealistic EV display (e.g., +0.50) when model diverges from market.
MAX_PROP_EDGE <- 0.08        # player props: edge capped at 8pp (tighter than MAX_EDGE for precision)
MAX_DISPLAY_EV <- 0.12       # hard cap on displayed EV (tighter for realism)

## =============================================================================
## MARKET DATA SOURCES
## =============================================================================

## Priority list of sportsbooks for prop line scraping
MARKET_PRIORITY <- c("DraftKings", "FanDuel", "Caesars")

## Minimum implied probability threshold for inclusion
MIN_MARKET_PROBABILITY <- 0.01

## Scraping rate-limit delay (seconds between requests)
PROP_ODDS_SCRAPE_DELAY_SEC <- 0.5

## Allow model-derived fallback lines when market lines are missing
PROP_ALLOW_MODEL_LINES <- TRUE

## Allow model-derived fallback odds (conservative: FALSE)
PROP_ALLOW_MODEL_ODDS <- FALSE

## Require market odds for props in output (drop missing-odds rows)
PROP_REQUIRE_MARKET_ODDS <- TRUE

## =============================================================================
## ODDS API PROVIDER
## =============================================================================

## API key (loaded from .env or environment variable)
ODDS_API_KEY <- Sys.getenv("ODDS_API_KEY", unset = "")

## Provider selector (future-proof: "theodds", "pinnacle", "custom")
ODDS_PROVIDER <- "theodds"

## Per-event cache TTL in minutes (avoid re-fetching within this window)
ODDS_CACHE_TTL_MINUTES <- 5
## Live mode cache TTL in minutes (used by --watch polling)
ODDS_CACHE_TTL_MINUTES_LIVE <- 5

## Bookmaker row staleness threshold (hard-stop if all books stale)
## Website-mode default freshness threshold.
ODDS_STALENESS_TTL_MINUTES <- 15
## Recommendation freshness guard (pregame recommendations only).
## When enabled, recommendations with stale or over-age prices are excluded.
RECOMMENDATION_REQUIRE_FRESH_LINES <- TRUE
RECOMMENDATION_MAX_AGE_MINUTES <- ODDS_STALENESS_TTL_MINUTES
## Missing provider timestamps are conservatively marked stale by default.
PROP_MISSING_TIMESTAMP_FORCE_STALE <- TRUE
## Hide completed/final games from active report tables
LIVE_HIDE_FINISHED_GAMES <- TRUE
## Compute Live In-Game simulations during normal scheduled runs.
## Keep this FALSE by default so `run_day.R` stays focused on pregame + evaluation.
## `scripts/run_live_loop.R` still enables live simulation via live_mode=TRUE.
LIVE_IN_GAME_ENABLE_STANDARD_RUNS <- FALSE
## Refresh prop lines for currently live events as late as possible (after logs/rates)
## to reduce line-age in the Live In-Game panel without affecting slate discovery logic.
LIVE_IN_GAME_REFRESH_PROPS_LATE <- TRUE

## NBA player prop market keys for The Odds API
ODDS_API_MARKETS <- c("player_points", "player_rebounds", "player_assists")

## Preferred bookmakers (order matters — first match preferred)
ODDS_API_BOOKMAKERS <- c("draftkings", "fanduel", "betmgm", "caesars")
## Player-prop source priority. The first source is treated as operational
## primary and can be promoted/failover at runtime when unavailable.
## Supported: "bettingpros_scrape", "rotowire_scrape", "odds_api",
## "draftkings_scrape", "csv", "odds_api_archive",
## "prop_odds_api", "sportsdataio_api"
## No synthetic or snapshot_archive sources permitted.
PROP_LINE_SOURCES <- c("bettingpros_scrape", "rotowire_scrape", "draftkings_scrape", "odds_api", "csv")
## Real sources only — no synthetic data permitted anywhere in the pipeline.
HISTORICAL_PROP_SOURCES <- c("bettingpros_scrape", "prop_odds_api", "sportsdataio_api", "odds_api_archive", "rotowire_scrape")
## BettingPros public API settings (no user key required).
BETTINGPROS_API_BASE_URL <- "https://api.bettingpros.com/v3"
BETTINGPROS_PUBLIC_API_KEY <- Sys.getenv("BETTINGPROS_PUBLIC_API_KEY", unset = "CHi8Hy5CEE4khd46XNYL23dCFX96oUdw6qOt1Dnh")
BETTINGPROS_BOOK_ID <- Sys.getenv("BETTINGPROS_BOOK_ID", unset = "12")
BETTINGPROS_OFFERS_PAGE_LIMIT <- 10L
BETTINGPROS_MAX_PAGES_PER_MARKET <- 40L
BETTINGPROS_TIMEOUT_SECONDS <- 45L
BETTINGPROS_REQUEST_DELAY_SECONDS <- 0.05
PROP_ODDS_API_KEY <- Sys.getenv("PROP_ODDS_API_KEY", unset = "")
SPORTSDATAIO_API_KEY <- Sys.getenv("SPORTSDATAIO_API_KEY", unset = "")
SPORTSDATAIO_PLAYER_PROPS_URL <- "https://api.sportsdata.io/v3/nba/odds/json/PlayerPropsByDate/{date}"
HISTORICAL_PROP_ARCHIVE_DIR <- file.path("data", "cache", "odds_api")
HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS <- 1.0
## Auto-refresh prop CSV artifacts on each run from the selected source/cache.
PROP_CSV_AUTO_REFRESH <- TRUE
## Output directory for prop CSV artifacts.
PROP_LINES_CSV_DIR <- file.path("data", "props")
## Write date-keyed prop CSV (prop_lines_YYYY-MM-DD.csv) on refresh.
PROP_CSV_WRITE_DATED <- TRUE
## Write latest prop CSV (prop_lines.csv) on refresh.
PROP_CSV_WRITE_LATEST <- TRUE
## Allow implicit fallback to undated generic CSV file data/props/prop_lines.csv.
## Keep FALSE for daily production runs to avoid stale static CSV reuse.
CSV_FALLBACK_ALLOW_UNDATED_GENERIC <- FALSE
## Keep all bookmaker rows in market outputs (TRUE) or collapse to best-book
## per market key using ODDS_API_BOOKMAKERS priority (FALSE).
INCLUDE_ALL_BOOKMAKER_LINES <- TRUE
## Multi-source game-line ingestion priority for team markets.
## Supported: "odds_api", "espn", "espn_summary"
GAME_LINE_SOURCES <- c("espn_summary", "espn", "odds_api")
## Feed health and source-switch governance log.
FEED_HEALTH_LOG_FILE <- file.path("run_logs", "feed_health_log.csv")
## Require historical player logs before running projections. When TRUE,
## score runs hard-stop if no historical logs are available after provider retries.
REQUIRE_HISTORICAL_LOGS <- TRUE

## Odds API monthly budget tracking
ODDS_API_MONTHLY_BUDGET <- 500L
ODDS_API_BUDGET_WARN_PCT <- 0.80
ODDS_API_BUDGET_STOP_REMAINING <- 10L

## Sport key for The Odds API
ODDS_API_SPORT <- "basketball_nba"

## =============================================================================
## MARKET-ANCHORED FALLBACK DEFAULTS
## =============================================================================
## Used when historical player logs are unavailable (no hoopR / no cache).
## Market lines become prior means; dispersion uses these multipliers.

MARKET_ANCHOR_DEFAULT_MINUTES <- 33
## Theta estimation method: "mle" uses MASS::theta.ml (preferred), "mom" uses method-of-moments.
## MLE is more accurate for small samples (Sprint 16).
THETA_ESTIMATION_METHOD <- "mle"
## Empirical Bayes pseudocount for theta shrinkage toward league median.
## Higher = more shrinkage toward population; 0 = no shrinkage.
EB_THETA_PSEUDOCOUNT <- 10L

## Theta multipliers: theta = mu * mult.  NegBin variance = mu + mu²/theta.
## Empirical NBA game-to-game variance (2018-2026 seasons), tuned Sprint 3:
##   Points:  var ≈ 2.4×mu → mult ≈ 0.70  (high overdispersion: shot variance)
##   Rebounds: var ≈ 1.33×mu → mult ≈ 3.0  (near-Poisson: opportunity-driven)
##   Assists:  var ≈ 1.40×mu → mult ≈ 2.5  (moderate overdispersion)
## Also used as fallback theta when player-specific theta estimation fails.
MARKET_ANCHOR_THETA_MULT_PTS  <- 0.70
MARKET_ANCHOR_THETA_MULT_REB  <- 1.2   # Sprint 23 Candidate C: was 1.5; wider dispersion for rebounds
MARKET_ANCHOR_THETA_MULT_AST  <- 2.5

## Analytical NegBin CDF for individual stat prop P(over).
## DISABLED: raw model mu is significantly below market lines; the simulation's
## minutes/pace variance adds helpful right-tail weight that increases P(over).
## Analytical CDF at base mu strips that variance, making skew worse (0.187 vs 0.406).
USE_ANALYTICAL_CDF_PROPS <- FALSE

## =============================================================================
## TEAM MARKET MODEL
## =============================================================================

## Team-market ingestion behavior: stop after first successful configured
## source (config defaults to ESPN first) to avoid unnecessary paid-API calls
## and reduce live-run latency. FALSE = try all sources and combine for full coverage.
TEAM_MARKETS_STOP_ON_FIRST_SUCCESS <- FALSE
## In live mode, stop after first successful source to reduce latency.
TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE <- TRUE

## Standard deviation for Normal team total simulation
TEAM_TOTAL_SD <- 12.0

## Game-level pace factor SD (cross-player correlation).
## All players in a game share a common pace draw; higher values induce
## stronger teammate/opponent scoring correlation.
GAME_PACE_SD <- 0.03

## Correlation matrix shrinkage method (Sprint 16).
## "ledoit_wolf" = analytically optimal intensity via corpcor::cor.shrink (preferred).
## "linear" = legacy ad-hoc w=n/30 shrinkage toward defaults.
CORRELATION_SHRINKAGE_METHOD <- "ledoit_wolf"

## Default population-average NBA Spearman correlations (pts/reb/ast).
## Used as shrinkage target when player game-log sample < 30 (linear method)
## or as fallback when Ledoit-Wolf fails.
DEFAULT_CORR_PTS_REB <- 0.15
DEFAULT_CORR_PTS_AST <- 0.20
DEFAULT_CORR_REB_AST <- 0.10

## Flag threshold: if aggregate player sims differ from market total by this
## many points, the game is flagged for review
TEAM_TOTAL_DISCREPANCY_THRESHOLD <- 8.0
## Clamp raw team-model probabilities relative to market to prevent
## overconfident 0/1 pegs from sparse/unstable team simulations.
TEAM_MODEL_MARKET_MAX_GAP <- 0.15
## Optional market-type specific caps (used when names match market_type).
## Keeps h2h/spreads tighter while allowing totals/team_totals to retain signal.
TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE <- c(
  h2h = 0.08,       # Sprint 33: tighter gap for moneylines (was 0.12)
  spreads = 0.12,
  totals = 0.15,
  team_totals = 0.15
)

## Team-market specific shrinkage: simulation-derived team-level probs carry
## less signal than individual player props. Sprint 20: Reduced from 0.92/0.95
## now that analytical Normal CDF produces stable model probabilities (not
## extreme 0.10-0.90 from empirical CDF). More model signal reaches output.
SHRINKAGE_TEAM_MARKETS <- 0.88
## Optional market-type specific shrinkage (fallback is SHRINKAGE_TEAM_MARKETS).
SHRINKAGE_TEAM_MARKETS_BY_TYPE <- c(
  h2h = 0.92,
  spreads = 0.92,
  totals = 0.88,
  team_totals = 0.88
)

## =============================================================================
## CORRELATION PARAMETERS
## =============================================================================

## =============================================================================
## MINUTES MODEL
## =============================================================================

## Minutes uncertainty (std dev) by injury status
MINUTES_SD_HEALTHY      <- 3.0
MINUTES_SD_PROBABLE     <- 4.0
MINUTES_SD_QUESTIONABLE <- 6.0
MINUTES_SD_DOUBTFUL     <- 8.0

## =============================================================================
## SITUATIONAL ADJUSTMENTS
## =============================================================================

## Back-to-back penalty (multiplier on per-minute rates, <1 = penalty)
B2B_RATE_MULTIPLIER <- 0.97
## Sprint 19: Per-stat B2B penalties (overrides flat B2B_RATE_MULTIPLIER when available)
B2B_RATE_MULTIPLIER_BY_STAT <- list(
  points   = 0.95,    # 5% penalty (scoring most affected by fatigue)
  rebounds = 0.98,    # 2% penalty (rebounding is positional, less fatigue-sensitive)
  assists  = 0.96     # 4% penalty (decision-making degrades with fatigue)
)
## B2B context builder for pregame/live scoring:
## - adjacent_days: detect B2B using prior day + current slate
## - day_only: current-slate only (legacy; often under-detects true B2Bs)
PROP_B2B_CONTEXT_MODE <- "adjacent_days"

## Sprint 19: Extended rest bonus (3+ days rest)
REST_DAYS_BONUS_THRESHOLD <- 3L     # days rest to trigger bonus
REST_DAYS_BONUS_MULTIPLIER <- 1.02  # 2% boost for well-rested players

## Home court advantage (multiplier on per-minute rates)
HOME_COURT_MULTIPLIER <- 1.01

## Sprint 19: Home/away rate splits from game logs
USE_HOME_AWAY_RATE_SPLIT <- TRUE
HOME_AWAY_MIN_GAMES_PER_SPLIT <- 5L    # need >= 5 home AND >= 5 away games
HOME_AWAY_SHRINK_TOWARD_OVERALL <- 0.50 # blend split rate with overall (regularize)

## Denver altitude flag (multiplier for visiting team)
ALTITUDE_VISITOR_PENALTY <- 0.98

## Sprint 19: Opponent adjustment shrinkage (games for full weight; shrink toward 1.0)
OPP_ADJ_SHRINKAGE_N <- 20L

## =============================================================================
## PLAYER PROPS TOGGLE
## =============================================================================

## Set FALSE to skip prop analysis (game simulation only)
RUN_PLAYER_PROPS <- TRUE
## Rate-prior mode for points/rebounds raw model estimation.
## - global_minutes_weighted: league-wide minutes-weighted prior
## - role_minute_hier: role/minute-bucket hierarchical prior (recommended)
PROP_RATE_PRIOR_MODE <- "role_minute_hier"
## Low-minute bench prior uplift controls (data-driven quantile blend;
## no hardcoded rates).
PROP_LOW_MINUTE_PRIOR_QUANTILE <- 0.65
PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT <- 0.35
PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS <- 0.50
PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS <- 0.35
PROP_BENCH_18_26_PRIOR_QUANTILE <- 0.60
PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT <- 0.20
PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS <- 0.28
PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS <- 0.22
## Rolling resolved-data side-bias correction for prop under-skew.
## Built from real resolved walk-forward rows each run (no synthetic data).
PROP_SIDE_BIAS_ADJUST_ENABLE <- TRUE
PROP_SIDE_BIAS_BACKTEST_DIR <- file.path("backtest", "results")
PROP_SIDE_BIAS_LOOKBACK_DAYS <- 45L
PROP_SIDE_BIAS_MIN_ROWS_BUCKET <- 80L
PROP_SIDE_BIAS_MIN_ROWS_STAT <- 200L
PROP_SIDE_BIAS_SHRINK_K <- 150L
PROP_SIDE_BIAS_MAX_LOGIT_SHIFT <- 0.35
PROP_SIDE_BIAS_REFERENCE_COL <- "prob_over_cal"
PROP_SIDE_BIAS_TARGET_STATS <- c("points", "rebounds", "assists")
## Stale-line attenuation for side-bias profile fitting (no row fabrication).
## Rows with very old line timestamps receive lower influence.
PROP_SIDE_BIAS_STALE_ATTENUATION_ENABLE <- TRUE
PROP_SIDE_BIAS_STALE_MAX_LINE_AGE_MINUTES <- 120
PROP_SIDE_BIAS_STALE_HALF_LIFE_MINUTES <- 240
## Out-of-sample guard: enable side-bias shift only for stats that are
## non-worsening on recent holdout rows.
PROP_SIDE_BIAS_GUARD_ENABLE <- TRUE
PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS <- 5L
PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT <- 50L
PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS <- 0.003
PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER <- 0.005
## Additional holdout guard: do not allow a shift if it worsens over/under
## +EV side imbalance on rows with valid two-sided odds.
PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE <- 0.02
## Per-stat guard scale search (largest non-worsening scale wins).
PROP_SIDE_BIAS_GUARD_SCALE_GRID <- c(1.0, 0.75, 0.5, 0.35, 0.25, 0.15, 0.1)
## Post-gating slope recalibration layer.
## Applies a Platt-style logistic correction to published probabilities
## to address compressed calibration slopes (0.47-0.79 vs ideal 1.0).
## Disabled by default; enable after measuring slopes on resolved data.
SLOPE_RECAL_ENABLE <- FALSE   # Sprint 21: disabled pending refit — params derived from pre-Sprint 20 pipeline
## Damping factor for slope correction (0=no correction, 1=full inverse).
## 0.30 means 30% of the full inverse correction — conservative to avoid amplifying skew.
SLOPE_RECAL_DAMPING <- 0.30
## Maximum allowable mean probability shift from slope recal per stat.
## If exceeded, slope recal is auto-disabled for that stat (safety guard).
SLOPE_RECAL_MAX_MEAN_SHIFT <- 0.03
## Per-stat slope/intercept overrides (logit space: logit_corrected = intercept + slope * logit(p)).
## Derived from audit measured slopes (2026-02-28): points=0.557, assists=0.743, rebounds=0.795.
## Correction formula: slope = 1 + damping*(1/measured - 1), intercept = damping*(-meas_int/meas_slope).
## Recomputed for damping=0.30 (Sprint 16).
SLOPE_RECAL_PARAMS <- list(
  points   = list(slope = 1.239, intercept = 0.041),
  rebounds = list(slope = 1.077, intercept = 0.028),
  assists  = list(slope = 1.104, intercept = 0.008)
)

## =============================================================================
## TEAM SCORING DISTRIBUTION VALIDATOR (Sprint 13)
## =============================================================================
## Compares the model's team-score Monte-Carlo CDF to the implied normal CDF
## from totals + spreads using one-sample Kolmogorov-Smirnov. Diagnostic only;
## never gates publish (warn-level QA check).
TEAM_DIST_KS_THRESHOLDS <- list(
  warn_ks_stat = 0.10,   # KS > 0.10 → warn
  fail_ks_stat = 0.20,   # KS > 0.20 → fail
  warn_p_value = 0.05,
  fail_p_value = 0.001,
  min_n_sim    = 500L
)

## Sprint 13b: slate-level warn threshold for team_distribution_divergence.
## The THREE-WAY-GAP (Sprint 11) puts the model's team-score mean ~5 points
## below the implied market mean on play-in / late-season slates. At per-team
## granularity that produces 100% fail-rate on 8/8 pairs, which floods the
## warn channel without a matching action item. 0.80 is deliberately lax —
## the per-game detail stays in snap$accuracy$team_distribution for review.
TEAM_DIST_WARN_FAIL_RATE <- 0.80

## Debug-only QA-fail injection switch for Playwright LKG-path testing.
## When TRUE, /refresh accepts ?test=hardfail to fabricate a failed snapshot
## so the LKG fallback path can be exercised. MUST stay FALSE in production.
ALLOW_QA_TEST_INJECTION <- FALSE

## =============================================================================
## VALIDATION SCHEMA (Train/Validation/Test Splits)
## =============================================================================

## Auto-calculate based on current date (NBA seasons span Oct-Jun)
.current_nba_season <- local({
  m <- as.integer(format(Sys.Date(), "%m"))
  y <- as.integer(format(Sys.Date(), "%Y"))
  if (m >= 10) y + 1L else y
})

VALIDATION_SCHEMA <- list(
  train = list(start_season = .current_nba_season - 5L, end_season = .current_nba_season - 3L),
  valid = list(start_season = .current_nba_season - 3L, end_season = .current_nba_season - 2L),
  test  = list(start_season = .current_nba_season - 2L, end_season = .current_nba_season - 1L),
  live  = list(start_season = .current_nba_season - 1L, end_season = .current_nba_season)
)

## Number of Monte Carlo trials for backtesting (lower for speed)
BACKTEST_TRIALS <- 5000L

## =============================================================================
## INJURY DATA
## =============================================================================

## Injury data loading mode: "sleeper", "hoopr", "manual", "off"
INJURY_MODE <- "sleeper"

## Sleeper API endpoints
SLEEPER_PLAYERS_URL <- "https://api.sleeper.app/v1/players/nba"
SLEEPER_CACHE_EXPIRY_HOURS <- 4
## ESPN injuries endpoint used as a same-day override source to catch late
## status updates (e.g., players ruled out within hours of tip).
INJURY_ESPN_URL <- "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/injuries"
INJURY_ENABLE_ESPN_OVERRIDE <- TRUE

## Injury status to availability score mapping
INJURY_AVAILABILITY_MAP <- list(
  Active       = 1.00,
  Healthy      = 1.00,
  Probable     = 0.90,
  Day_To_Day   = 0.75,
  Questionable = 0.65,
  Doubtful     = 0.20,
  Out          = 0.00,
  IR           = 0.00,
  Suspended    = 0.00
)

## =============================================================================
## OUTPUT AND REPORTING
## =============================================================================

OUTPUT_DIR <- "output"
SAVE_DETAILED_RESULTS <- TRUE
GENERATE_HTML_REPORTS <- TRUE
VERBOSE <- TRUE
## Statistics panel settings (reporting/backtest diagnostics)
STATS_LOOKBACK_DAYS <- 180L
STATS_K_FOLDS <- 5L
SEASON_BACKTEST_RESULTS_DIR <- file.path("backtest", "results")
## Maximum day span to fetch via ESPN summary fallback provider when primary
## historical APIs are unavailable.
ESPN_LOG_PROVIDER_MAX_DAYS <- 60L
## Pre-publish hard gate: require complete data coverage before writing report.
PUBLISH_REQUIRE_COMPLETE_DATA <- TRUE
## Minimum prop rows expected per active game before publish.
PUBLISH_MIN_PROPS_PER_GAME <- 5L
## Sprint 20: PUBLISH_REQUIRE_TEAM_MARKETS boolean removed (was duplicated
## by PUBLISH_REQUIRED_TEAM_MARKETS character vector at line 731).
## Require at least one backtest CSV before publish.
PUBLISH_REQUIRE_BACKTEST_CSV <- TRUE
## Backtest CSV minimum row and resolved-outcome thresholds for publish.
PUBLISH_MIN_BACKTEST_ROWS <- 50L
PUBLISH_MIN_BACKTEST_RESOLVED <- 25L
## Institutional publish-state policy.
## State A: execution enabled
## State B: research-only publish (execution disabled)
## State C: hard-fail (structural integrity failure)
PUBLISH_REQUIRED_GAME_COVERAGE_PCT <- 0.95
PUBLISH_SMALL_SLATE_MAX <- 6L   # slates with <= N games allow 1 incomplete
PUBLISH_PRIMARY_BOOKS <- c("draftkings", "fanduel", "betmgm", "caesars")
PUBLISH_BENCHMARK_BOOK <- "draftkings"
PUBLISH_REQUIRE_BENCHMARK_BOOK <- TRUE
## Allow partial stat coverage (2/3 stats = 0.67 weight instead of 0)
PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE <- FALSE
## Alternative benchmark books when primary unavailable
PUBLISH_BENCHMARK_BOOK_ALTERNATIVES <- c("fanduel", "betmgm")
PUBLISH_REQUIRED_PLAYER_MARKETS <- c("points", "rebounds", "assists")
PUBLISH_REQUIRED_TEAM_MARKETS <- c("team_totals", "spreads", "h2h")
## Rolling integrity window: use last 30 days OR last 200 slates (larger sample).
PUBLISH_ROLLING_DAYS <- 30L
PUBLISH_ROLLING_SLATES <- 200L
PUBLISH_ROLLING_MAX_BRIER <- 0.27
PUBLISH_ROLLING_MAX_LOGLOSS <- 0.70
PUBLISH_ROLLING_MIN_CLV_DELTA <- 0.00
PUBLISH_CALIBRATION_SLOPE_MIN <- 0.80
PUBLISH_CALIBRATION_SLOPE_MAX <- 1.20
PUBLISH_ECE_MAX <- 0.025
PUBLISH_CALIBRATION_INTERCEPT_ABS_MAX <- 0.20
## Market-relative governance: fail closed unless out-of-sample validation
## proves the published model beats the no-vig market baseline.
PUBLISH_REQUIRE_MARKET_GOVERNANCE_ARTIFACTS <- TRUE
MARKET_GOVERNANCE_DEFAULT_WEIGHT <- 0.00
MARKET_GOVERNANCE_MAX_DEVIATION <- 0.015
MARKET_GOVERNANCE_WEIGHT_GRID <- c(0.00, 0.02, 0.05, seq(0.10, 0.50, by = 0.05))
MARKET_GOVERNANCE_SEGMENT_MIN_N <- 100L
MARKET_GOVERNANCE_MIN_TIER_ROWS <- 50L
## Governance anchor period (fixed benchmark window).
PUBLISH_BENCHMARK_PERIOD_START <- as.Date("2025-10-01")
PUBLISH_BENCHMARK_PERIOD_END <- as.Date("2026-06-30")
## Benchmark-book usage policy.
SHRINKAGE_USE_BENCHMARK_BOOK <- TRUE
SHRINKAGE_BENCHMARK_BOOK <- "draftkings"
BACKTEST_BENCHMARK_BOOK <- "draftkings"
BACKTEST_REQUIRE_BENCHMARK_BOOK <- TRUE
## Automatic retraining/recalibration when governance gates fail.
AUTO_RETRAIN_ON_GOVERNANCE_FAIL <- TRUE
AUTO_RETRAIN_MAX_ATTEMPTS <- 1L
AUTO_RETRAIN_MIN_ROWS <- 250L
AUTO_RETRAIN_MIN_RESOLVED <- 150L
AUTO_RETRAIN_MIN_SPAN_DAYS <- 30L
AUTO_RETRAIN_EXCLUDE_ROLLING_WINDOW <- TRUE
AUTO_RETRAIN_MODEL_DIR <- file.path("calibration", "calibration_models")
AUTO_RETRAIN_LOG_FILE <- file.path("run_logs", "retraining_log.csv")
AUTO_RETRAIN_SKIP_WARN_AFTER <- 1L
AUTO_RETRAIN_SKIP_SEVERE_AFTER <- 3L
AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER <- 7L
AUTO_RETRAIN_STALE_DAYS_HARD_FAIL <- 14L

## =============================================================================
## PROACTIVE RECALIBRATION (daily improvement, independent of governance state)
## =============================================================================
PROACTIVE_RECAL_ENABLED <- TRUE
PROACTIVE_RECAL_MIN_NEW_RESOLVED <- 50L
PROACTIVE_RECAL_MIN_TOTAL_RESOLVED <- 200L
PROACTIVE_RECAL_STALE_DAYS <- 3L

## Reuse last-known-good calibration models when fresh retraining is skipped.
GATING_LAST_GOOD_ALLOW_LEGACY_FALLBACK <- TRUE
## When resolved backtest volume is low, optionally backfill missing historical
## snapshots from cached historical lines and box scores.
BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED <- TRUE
BACKTEST_AUTO_BACKFILL_LOOKBACK_DAYS <- 30L
BACKTEST_AUTO_BACKFILL_MAX_DATES <- 14L
BACKTEST_AUTO_BACKFILL_SIMS <- BACKTEST_TRIALS
BACKTEST_BACKFILL_LOG_FILE <- file.path("run_logs", "backfill_log.csv")
## If historical prop odds are missing, write a parallel context-only backtest
## from observed player stats (no synthetic lines/odds).
BACKTEST_ALLOW_STATS_ANCHOR_FALLBACK <- TRUE
BACKTEST_STATS_ANCHOR_WINDOW_GAMES <- 12L
BACKTEST_STATS_ANCHOR_MIN_GAMES <- 6L
BACKTEST_BLOWOUT_MARGIN_POINTS <- 20L
BACKTEST_MINUTE_RESTRICTION_THRESHOLD <- 24L

## Watch mode defaults
WATCH_POLL_SECONDS_DEFAULT <- 120
WATCH_MAX_CYCLES_DEFAULT <- 0   # 0 = run until no active games remain
LIVE_REFRESH_SECONDS <- 60L
LIVE_LOOP_MAX_CYCLES_DEFAULT <- 0L
LIVE_LOOP_FORCE_REFRESH <- FALSE
LIVE_SIMULATION_COUNT <- 1500L  ## reduced Sprint 17: individual stats use analytical CDF
## In-process heavy-context cache (logs/rates/correlation) for lightweight live loop.
## Live markets/lines are still fetched fresh each cycle.
LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS <- 900L
LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE <- file.path(OUTPUT_DIR, "live_heavy_context_cache.rds")

## Maximum elapsed time (seconds) for heavy context loading (logs/injuries/rates)
## in live loop.  Only the context-loading phase is time-limited; simulation runs
## without a timeout to prevent mid-computation crashes.
LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC <- 90L

## Live-specific prop line sources (fastest first: DK direct API, then BettingPros)
LIVE_PROP_LINE_SOURCES <- c("draftkings_scrape", "bettingpros_scrape", "rotowire_scrape")

## Cache TTL for live prop lines (shorter than pregame for fresher odds)
LIVE_PROP_CACHE_TTL_SECONDS <- 120L

## Offline mode: when TRUE, safe_load_lines short-circuits to cache-only for
## historical dates where a cache file exists. Live scrapes run only when no
## cache exists. force_refresh=TRUE always bypasses this flag.
## Set NBA_OFFLINE_MODE=true (env var) for re-simulation sweeps to avoid
## live BettingPros scrapes on historical dates (~50s/date saved per cell).
NBA_OFFLINE_MODE <- .cfg_env_flag("NBA_OFFLINE_MODE", default = FALSE)

## Error classification: transient retries before escalation
LIVE_LOOP_MAX_TRANSIENT_RETRIES <- 5L
## Whether to exit the loop on fatal errors (TRUE = exit, FALSE = continue)
LIVE_LOOP_FATAL_EXIT <- TRUE

## Circuit breaker for data source failures
CIRCUIT_BREAKER_THRESHOLD <- 3L
CIRCUIT_BREAKER_COOLDOWN_SEC <- 300

## Short-TTL in-memory caches for live loop network calls.
## Team markets (ESPN summary + odds) change slowly; cache avoids N+2 GETs every cycle.
TEAM_MARKETS_CACHE_TTL_SECONDS <- 120L
## Game status (NBA CDN / ESPN scoreboard) changes at period boundaries (~12 min);
## short cache avoids 2-3 sequential score GETs every cycle.
GAME_STATUS_CACHE_TTL_SECONDS <- 30L
## Live player boxscore updates every ~30s on NBA CDN; cache avoids per-game GETs.
LIVE_BOXSCORE_CACHE_TTL_SECONDS <- 45L

## Always-on site: injury cache refresh interval (minutes).
## In serve mode, force injury re-fetch after this many minutes even if
## Sleeper cache TTL hasn't expired, to keep injury data fresh.
ALWAYS_ON_INJURY_REFRESH_MINUTES <- 30L

## Maximum age (seconds) for the last-known-good (LKG) snapshot before it is
## considered degraded and a forced refresh is attempted. Default 2 hours.
MAX_LKG_AGE_SECONDS <- 7200L

## Startup grace period (seconds) during which the /health endpoint returns OK
## even if LKG is stale/missing. Prevents Railway from killing the container
## during cold start before the first prime cycle has produced a fresh snapshot.
HEALTH_STARTUP_GRACE_SEC <- 600L

## Maximum consecutive QA failures before forcing a full cache-clear + fresh
## context reload on the next update cycle (prevents QA sticky-state).
MAX_CONSECUTIVE_QA_FAILURES <- 5L

## Failure count TTL (seconds): halve failure_count if last failure was more
## than this many seconds ago, preventing permanent backoff from transient errors.
FAILURE_COUNT_DECAY_SECONDS <- 1800L

## Live in-game model defaults
LIVE_BASE_PPM <- 230 / 48   # baseline combined points-per-minute

## Live in-game tuning constants (Sprint 24: extracted from NBAsimulation.R)
SIM_MIN_SCALE_FLOOR   <- 0.3    # min minutes-scaling multiplier (prevents degenerate distributions)
SIM_MIN_SCALE_CEILING <- 1.5    # max minutes-scaling multiplier
SIM_MU_FLOOR          <- 1e-6   # mu floor to avoid qnbinom(mu=0)
LIVE_BLOWOUT_START_MARGIN  <- 10    # score margin where blowout dampening begins
LIVE_BLOWOUT_FULL_MARGIN   <- 20    # score margin for full blowout dampening
LIVE_BLOWOUT_DAMP_FACTOR   <- 0.08  # max dampening fraction per unit blowout pressure
LIVE_CONTEXT_SHIFT_BASE    <- 0.02  # baseline context shift for trailing team
LIVE_CONTEXT_SHIFT_SCALE   <- 0.03  # additional shift scaled by margin and elapsed
LIVE_CONTEXT_SHIFT_MARGIN_CAP  <- 18    # score margin denominator cap for context shift
LIVE_CONTEXT_SHIFT_ELAPSED_CAP <- 0.75  # elapsed fraction cap for context shift
LIVE_FOUL_ADJ_THRESHOLD    <- 4L    # fouls threshold before adjustment kicks in (Q4+)
LIVE_FOUL_ADJ_PER_FOUL     <- 0.01  # per-foul probability increase
LIVE_FOUL_ADJ_MAX          <- 0.06  # max foul adjustment
LIVE_OBS_WEIGHT_SCALING    <- 16    # denominator for obs_weight = min_played / (min_played + scaling)
LIVE_PACE_LATENT_SD        <- 0.06  # SD of latent pace factor in live simulation
## Refresh the full active slate's prop lines again right before simulation so
## daily pregame EV/model-vs-market comparisons use fresher odds.
ACTIVE_SLATE_REFRESH_PROPS_LATE <- TRUE
## Pregame two-stage line timing controls (heavy compute first, lines refetched last).
PREGAME_TWO_STAGE_LINE_REFRESH <- .cfg_env_flag("PREGAME_TWO_STAGE_LINE_REFRESH", default = TRUE)
PREGAME_LINE_REFETCH_FORCE_REFRESH <- .cfg_env_flag("PREGAME_LINE_REFETCH_FORCE_REFRESH", default = TRUE)
PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH <- .cfg_env_flag("PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH", default = TRUE)
PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE <- .cfg_env_flag("PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE", default = TRUE)
PREGAME_RUNTIME_TIMING_TABLE_ENABLE <- .cfg_env_flag("PREGAME_RUNTIME_TIMING_TABLE_ENABLE", default = TRUE)
## Team/player market compatibility monitoring (governance-safe, no synthetic corrections).
COMPATIBILITY_CHECKS_ENABLE <- .cfg_env_flag("COMPATIBILITY_CHECKS_ENABLE", default = TRUE)
COMPATIBILITY_LOOKBACK_DAYS <- .cfg_env_int("COMPATIBILITY_LOOKBACK_DAYS", default = 60L)
COMPATIBILITY_WARN_Z <- .cfg_env_num("COMPATIBILITY_WARN_Z", default = 2.5)
COMPATIBILITY_SEVERE_Z <- .cfg_env_num("COMPATIBILITY_SEVERE_Z", default = 3.5)
COMPATIBILITY_MIN_BASELINE_N <- .cfg_env_int("COMPATIBILITY_MIN_BASELINE_N", default = 200L)
COMPATIBILITY_HARD_TOL <- .cfg_env_num("COMPATIBILITY_HARD_TOL", default = 1e-6)
LIVE_POLICY_DECOUPLE_DOMAINS <- .cfg_env_flag("LIVE_POLICY_DECOUPLE_DOMAINS", default = TRUE)
LIVE_POLICY_USE_LATEST_BACKTEST_META <- .cfg_env_flag("LIVE_POLICY_USE_LATEST_BACKTEST_META", default = TRUE)
## CI/test budget control: slow integration/perf tests are opt-in.
RUN_SLOW_TESTS <- .cfg_env_flag("RUN_SLOW_TESTS", default = FALSE)
## Live odds parity gate (render-time): if live odds are not fresh/trusted and
## synchronized to live state, suppress live betting rows and show projections only.
LIVE_ODDS_PARITY_ENFORCE <- TRUE
LIVE_ODDS_PARITY_MAX_AGE_MIN <- 5
LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE <- 0.75

## =============================================================================
## MONITORING
## =============================================================================

ENABLE_MONITORING <- FALSE

## Brier score alert threshold (NBA prop baseline ~0.25)
MONITORING_BRIER_THRESHOLD <- 0.28

## ROI alert threshold (rolling 30-day)
MONITORING_ROI_THRESHOLD <- -0.10

## Data freshness alert thresholds (hours)
FRESHNESS_LOGS_HOURS   <- 24
FRESHNESS_INJURY_HOURS <- 6
FRESHNESS_PROPS_HOURS  <- 3

## =============================================================================
## TIMEZONE
## =============================================================================

TIMEZONE <- "America/Chicago"
## Default run-date cutoff hour (local TIMEZONE). Before this hour, default
## date resolves to prior day unless a date is explicitly passed on CLI.
DEFAULT_RUN_DATE_CUTOFF_HOUR <- 6L
## When requested/default run date has no games, search forward this many days
## for the next available NBA slate before hard-stopping.
NEXT_GAME_LOOKAHEAD_DAYS <- 7L

## =============================================================================
## CONFIGURATION VALIDATION
## =============================================================================

.validate_config <- function() {
  errors <- character(0)
  warnings <- character(0)
  infos <- character(0)

  if (!is.numeric(SIMULATION_COUNT) || SIMULATION_COUNT < 1000) {
    errors <- c(errors, sprintf("SIMULATION_COUNT=%s is too low. Minimum 1000.", SIMULATION_COUNT))
  }
  if (SIMULATION_COUNT > 500000) {
    warnings <- c(warnings, sprintf("SIMULATION_COUNT=%s is very high. May be slow.",
                                    format(SIMULATION_COUNT, big.mark = ",")))
  }
  if (!is.numeric(SHRINKAGE) || SHRINKAGE < 0 || SHRINKAGE > 1) {
    errors <- c(errors, sprintf("SHRINKAGE=%s is invalid. Must be 0-1.", SHRINKAGE))
  }
  if (!is.numeric(SHRINKAGE_MARKET_ANCHORED) || SHRINKAGE_MARKET_ANCHORED < 0 || SHRINKAGE_MARKET_ANCHORED > 1) {
    errors <- c(errors, sprintf("SHRINKAGE_MARKET_ANCHORED=%s is invalid. Must be 0-1.", SHRINKAGE_MARKET_ANCHORED))
  }
  if (!is.numeric(SHRINKAGE_BASE) || SHRINKAGE_BASE < 0 || SHRINKAGE_BASE > 1) {
    errors <- c(errors, sprintf("SHRINKAGE_BASE=%s is invalid. Must be in [0, 1].", SHRINKAGE_BASE))
  }
  if (!is.numeric(SHRINKAGE_EARLY_SEASON_ADJ) || abs(SHRINKAGE_EARLY_SEASON_ADJ) > 0.3) {
    errors <- c(errors, sprintf("SHRINKAGE_EARLY_SEASON_ADJ=%s out of range [-0.3, 0.3].", SHRINKAGE_EARLY_SEASON_ADJ))
  }
  if (!is.numeric(SHRINKAGE_LATE_SEASON_ADJ) || abs(SHRINKAGE_LATE_SEASON_ADJ) > 0.3) {
    errors <- c(errors, sprintf("SHRINKAGE_LATE_SEASON_ADJ=%s out of range [-0.3, 0.3].", SHRINKAGE_LATE_SEASON_ADJ))
  }
  if (!is.numeric(SHRINKAGE_EARLY_GAMES_CUTOFF) || SHRINKAGE_EARLY_GAMES_CUTOFF < 1) {
    errors <- c(errors, sprintf("SHRINKAGE_EARLY_GAMES_CUTOFF=%s invalid. Must be >= 1.", SHRINKAGE_EARLY_GAMES_CUTOFF))
  }
  if (!is.numeric(SHRINKAGE_LATE_GAMES_CUTOFF) || SHRINKAGE_LATE_GAMES_CUTOFF <= SHRINKAGE_EARLY_GAMES_CUTOFF) {
    errors <- c(errors, sprintf("SHRINKAGE_LATE_GAMES_CUTOFF=%s must be > SHRINKAGE_EARLY_GAMES_CUTOFF=%s.", SHRINKAGE_LATE_GAMES_CUTOFF, SHRINKAGE_EARLY_GAMES_CUTOFF))
  }
  if (exists("SHRINKAGE_FLOOR") && (!is.numeric(SHRINKAGE_FLOOR) || SHRINKAGE_FLOOR < 0 || SHRINKAGE_FLOOR > 0.5)) {
    errors <- c(errors, sprintf("SHRINKAGE_FLOOR=%s invalid. Must be in [0, 0.5].", SHRINKAGE_FLOOR))
  }
  if (!is.numeric(KELLY_FRACTION) || KELLY_FRACTION <= 0 || KELLY_FRACTION > 0.5) {
    errors <- c(errors, sprintf("KELLY_FRACTION=%s is invalid. Must be (0, 0.5].", KELLY_FRACTION))
  }
  if (exists("MAX_PROP_EDGE") && (!is.numeric(MAX_PROP_EDGE) || MAX_PROP_EDGE < 0.01 || MAX_PROP_EDGE > 0.25)) {
    errors <- c(errors, sprintf("MAX_PROP_EDGE=%s is invalid. Must be in [0.01, 0.25].", MAX_PROP_EDGE))
  }
  if (exists("MAX_DISPLAY_EV") && (!is.numeric(MAX_DISPLAY_EV) || MAX_DISPLAY_EV < 0.05 || MAX_DISPLAY_EV > 0.50)) {
    errors <- c(errors, sprintf("MAX_DISPLAY_EV=%s is invalid. Must be in [0.05, 0.50].", MAX_DISPLAY_EV))
  }
  if (!is.numeric(SEED) || SEED < 1) {
    errors <- c(errors, sprintf("SEED=%s is invalid. Must be positive integer.", SEED))
  }
  if (!is.numeric(FORM_HALFLIFE_GAMES) || FORM_HALFLIFE_GAMES < 1) {
    errors <- c(errors, sprintf("FORM_HALFLIFE_GAMES=%s is invalid. Must be >= 1.", FORM_HALFLIFE_GAMES))
  }
  if (!is.numeric(MIN_PROJECTED_MINUTES) || MIN_PROJECTED_MINUTES < 0) {
    errors <- c(errors, sprintf("MIN_PROJECTED_MINUTES=%s is invalid. Must be >= 0.", MIN_PROJECTED_MINUTES))
  }
  if (!is.numeric(BANKROLL_UNITS) || BANKROLL_UNITS <= 0) {
    errors <- c(errors, sprintf("BANKROLL_UNITS=%s is invalid. Must be > 0.", BANKROLL_UNITS))
  }
  if (!is.numeric(UNIT_VALUE_USD) || UNIT_VALUE_USD <= 0) {
    errors <- c(errors, sprintf("UNIT_VALUE_USD=%s is invalid. Must be > 0.", UNIT_VALUE_USD))
  }
  if (!is.numeric(UNIT_SIZE) || UNIT_SIZE <= 0 || UNIT_SIZE > 100) {
    errors <- c(errors, sprintf("UNIT_SIZE=%s is invalid. Must be in (0, 100].", UNIT_SIZE))
  }
  if (!is.numeric(ODDS_STALENESS_TTL_MINUTES) || ODDS_STALENESS_TTL_MINUTES <= 0) {
    errors <- c(errors, sprintf("ODDS_STALENESS_TTL_MINUTES=%s is invalid. Must be > 0.", ODDS_STALENESS_TTL_MINUTES))
  }
  if (!is.logical(RECOMMENDATION_REQUIRE_FRESH_LINES) || length(RECOMMENDATION_REQUIRE_FRESH_LINES) != 1) {
    errors <- c(errors, sprintf("RECOMMENDATION_REQUIRE_FRESH_LINES=%s is invalid. Must be TRUE/FALSE.", RECOMMENDATION_REQUIRE_FRESH_LINES))
  }
  if (!is.numeric(RECOMMENDATION_MAX_AGE_MINUTES) || RECOMMENDATION_MAX_AGE_MINUTES <= 0) {
    errors <- c(errors, sprintf("RECOMMENDATION_MAX_AGE_MINUTES=%s is invalid. Must be > 0.", RECOMMENDATION_MAX_AGE_MINUTES))
  }
  if (!is.logical(PROP_MISSING_TIMESTAMP_FORCE_STALE) || length(PROP_MISSING_TIMESTAMP_FORCE_STALE) != 1) {
    errors <- c(errors, sprintf("PROP_MISSING_TIMESTAMP_FORCE_STALE=%s is invalid. Must be TRUE/FALSE.", PROP_MISSING_TIMESTAMP_FORCE_STALE))
  }
  if (!is.numeric(ODDS_CACHE_TTL_MINUTES_LIVE) || ODDS_CACHE_TTL_MINUTES_LIVE < 0) {
    errors <- c(errors, sprintf("ODDS_CACHE_TTL_MINUTES_LIVE=%s is invalid. Must be >= 0.", ODDS_CACHE_TTL_MINUTES_LIVE))
  }
  if (!is.logical(INCLUDE_ALL_BOOKMAKER_LINES) || length(INCLUDE_ALL_BOOKMAKER_LINES) != 1) {
    errors <- c(errors, sprintf("INCLUDE_ALL_BOOKMAKER_LINES=%s is invalid. Must be TRUE/FALSE.", INCLUDE_ALL_BOOKMAKER_LINES))
  }
  if (!is.character(PROP_LINE_SOURCES) || length(PROP_LINE_SOURCES) < 1) {
    errors <- c(errors, "PROP_LINE_SOURCES must be a non-empty character vector.")
  } else {
    allowed_prop_sources <- c("bettingpros_scrape", "rotowire_scrape", "odds_api", "draftkings_scrape", "csv", "snapshot_archive", "odds_api_archive", "prop_odds_api", "sportsdataio_api")
    bad_prop_sources <- setdiff(tolower(PROP_LINE_SOURCES), allowed_prop_sources)
    if (length(bad_prop_sources) > 0) {
      errors <- c(errors, sprintf("PROP_LINE_SOURCES has unsupported source(s): %s", paste(bad_prop_sources, collapse = ", ")))
    }
  }
  if (!is.character(HISTORICAL_PROP_SOURCES) || length(HISTORICAL_PROP_SOURCES) < 1) {
    errors <- c(errors, "HISTORICAL_PROP_SOURCES must be a non-empty character vector.")
  } else {
    allowed_hist_sources <- c("bettingpros_scrape", "odds_api_archive", "prop_odds_api", "sportsdataio_api", "rotowire_scrape", "csv", "odds_api", "draftkings_scrape")
    bad_hist_sources <- setdiff(tolower(HISTORICAL_PROP_SOURCES), allowed_hist_sources)
    if (length(bad_hist_sources) > 0) {
      errors <- c(errors, sprintf("HISTORICAL_PROP_SOURCES has unsupported source(s): %s", paste(bad_hist_sources, collapse = ", ")))
    }
  }
  if (!is.character(HISTORICAL_PROP_ARCHIVE_DIR) || length(HISTORICAL_PROP_ARCHIVE_DIR) != 1 || !nzchar(HISTORICAL_PROP_ARCHIVE_DIR)) {
    errors <- c(errors, "HISTORICAL_PROP_ARCHIVE_DIR must be a single non-empty path string.")
  }
  if (!is.numeric(HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS) || HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS < 0) {
    errors <- c(errors, sprintf("HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS=%s is invalid. Must be >= 0.", HISTORICAL_PROP_BACKFILL_RATE_LIMIT_SECONDS))
  }
  if (!is.character(SPORTSDATAIO_PLAYER_PROPS_URL) || length(SPORTSDATAIO_PLAYER_PROPS_URL) != 1 || !nzchar(SPORTSDATAIO_PLAYER_PROPS_URL)) {
    errors <- c(errors, "SPORTSDATAIO_PLAYER_PROPS_URL must be a single non-empty URL template.")
  }
  if (!is.logical(CSV_FALLBACK_ALLOW_UNDATED_GENERIC) || length(CSV_FALLBACK_ALLOW_UNDATED_GENERIC) != 1) {
    errors <- c(errors, sprintf("CSV_FALLBACK_ALLOW_UNDATED_GENERIC=%s is invalid. Must be TRUE/FALSE.", CSV_FALLBACK_ALLOW_UNDATED_GENERIC))
  }
  if (!is.logical(PROP_CSV_AUTO_REFRESH) || length(PROP_CSV_AUTO_REFRESH) != 1) {
    errors <- c(errors, sprintf("PROP_CSV_AUTO_REFRESH=%s is invalid. Must be TRUE/FALSE.", PROP_CSV_AUTO_REFRESH))
  }
  if (!is.character(PROP_LINES_CSV_DIR) || length(PROP_LINES_CSV_DIR) != 1 || !nzchar(PROP_LINES_CSV_DIR)) {
    errors <- c(errors, "PROP_LINES_CSV_DIR must be a single non-empty path string.")
  }
  if (!is.logical(PROP_CSV_WRITE_DATED) || length(PROP_CSV_WRITE_DATED) != 1) {
    errors <- c(errors, sprintf("PROP_CSV_WRITE_DATED=%s is invalid. Must be TRUE/FALSE.", PROP_CSV_WRITE_DATED))
  }
  if (!is.logical(PROP_CSV_WRITE_LATEST) || length(PROP_CSV_WRITE_LATEST) != 1) {
    errors <- c(errors, sprintf("PROP_CSV_WRITE_LATEST=%s is invalid. Must be TRUE/FALSE.", PROP_CSV_WRITE_LATEST))
  }
  if (!is.character(GAME_LINE_SOURCES) || length(GAME_LINE_SOURCES) < 1) {
    errors <- c(errors, "GAME_LINE_SOURCES must be a non-empty character vector.")
  } else {
    allowed_sources <- c("odds_api", "espn", "espn_summary")
    bad_sources <- setdiff(tolower(GAME_LINE_SOURCES), allowed_sources)
    if (length(bad_sources) > 0) {
      errors <- c(errors, sprintf("GAME_LINE_SOURCES has unsupported source(s): %s", paste(bad_sources, collapse = ", ")))
    }
  }
  if (!is.logical(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS) || length(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS) != 1) {
    errors <- c(errors, sprintf("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS=%s is invalid. Must be TRUE/FALSE.", TEAM_MARKETS_STOP_ON_FIRST_SUCCESS))
  }
  if (!is.logical(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE) || length(TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE) != 1) {
    errors <- c(errors, sprintf("TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE=%s is invalid. Must be TRUE/FALSE.", TEAM_MARKETS_STOP_ON_FIRST_SUCCESS_LIVE))
  }
  if (!is.logical(REQUIRE_HISTORICAL_LOGS) || length(REQUIRE_HISTORICAL_LOGS) != 1) {
    errors <- c(errors, sprintf("REQUIRE_HISTORICAL_LOGS=%s is invalid. Must be TRUE/FALSE.", REQUIRE_HISTORICAL_LOGS))
  }
  if (!is.character(FEED_HEALTH_LOG_FILE) || length(FEED_HEALTH_LOG_FILE) != 1 || !nzchar(FEED_HEALTH_LOG_FILE)) {
    errors <- c(errors, "FEED_HEALTH_LOG_FILE must be a single non-empty path string.")
  }
  if (!is.logical(LIVE_HIDE_FINISHED_GAMES) || length(LIVE_HIDE_FINISHED_GAMES) != 1) {
    errors <- c(errors, sprintf("LIVE_HIDE_FINISHED_GAMES=%s is invalid. Must be TRUE/FALSE.", LIVE_HIDE_FINISHED_GAMES))
  }
  if (!is.logical(LIVE_IN_GAME_ENABLE_STANDARD_RUNS) || length(LIVE_IN_GAME_ENABLE_STANDARD_RUNS) != 1) {
    errors <- c(errors, sprintf("LIVE_IN_GAME_ENABLE_STANDARD_RUNS=%s is invalid. Must be TRUE/FALSE.", LIVE_IN_GAME_ENABLE_STANDARD_RUNS))
  }
  if (!is.logical(LIVE_IN_GAME_REFRESH_PROPS_LATE) || length(LIVE_IN_GAME_REFRESH_PROPS_LATE) != 1) {
    errors <- c(errors, sprintf("LIVE_IN_GAME_REFRESH_PROPS_LATE=%s is invalid. Must be TRUE/FALSE.", LIVE_IN_GAME_REFRESH_PROPS_LATE))
  }
  if (!is.logical(ACTIVE_SLATE_REFRESH_PROPS_LATE) || length(ACTIVE_SLATE_REFRESH_PROPS_LATE) != 1) {
    errors <- c(errors, sprintf("ACTIVE_SLATE_REFRESH_PROPS_LATE=%s is invalid. Must be TRUE/FALSE.", ACTIVE_SLATE_REFRESH_PROPS_LATE))
  }
  if (!is.logical(PREGAME_TWO_STAGE_LINE_REFRESH) || length(PREGAME_TWO_STAGE_LINE_REFRESH) != 1) {
    errors <- c(errors, sprintf("PREGAME_TWO_STAGE_LINE_REFRESH=%s is invalid. Must be TRUE/FALSE.", PREGAME_TWO_STAGE_LINE_REFRESH))
  }
  if (!is.logical(PREGAME_LINE_REFETCH_FORCE_REFRESH) || length(PREGAME_LINE_REFETCH_FORCE_REFRESH) != 1) {
    errors <- c(errors, sprintf("PREGAME_LINE_REFETCH_FORCE_REFRESH=%s is invalid. Must be TRUE/FALSE.", PREGAME_LINE_REFETCH_FORCE_REFRESH))
  }
  if (!is.logical(PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH) || length(PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH) != 1) {
    errors <- c(errors, sprintf("PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH=%s is invalid. Must be TRUE/FALSE.", PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH))
  }
  if (!is.logical(PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE) || length(PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE) != 1) {
    errors <- c(errors, sprintf("PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE=%s is invalid. Must be TRUE/FALSE.", PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE))
  }
  if (!is.logical(PREGAME_RUNTIME_TIMING_TABLE_ENABLE) || length(PREGAME_RUNTIME_TIMING_TABLE_ENABLE) != 1) {
    errors <- c(errors, sprintf("PREGAME_RUNTIME_TIMING_TABLE_ENABLE=%s is invalid. Must be TRUE/FALSE.", PREGAME_RUNTIME_TIMING_TABLE_ENABLE))
  }
  if (!is.logical(COMPATIBILITY_CHECKS_ENABLE) || length(COMPATIBILITY_CHECKS_ENABLE) != 1) {
    errors <- c(errors, sprintf("COMPATIBILITY_CHECKS_ENABLE=%s is invalid. Must be TRUE/FALSE.", COMPATIBILITY_CHECKS_ENABLE))
  }
  if (!is.numeric(COMPATIBILITY_LOOKBACK_DAYS) || COMPATIBILITY_LOOKBACK_DAYS < 1) {
    errors <- c(errors, sprintf("COMPATIBILITY_LOOKBACK_DAYS=%s is invalid. Must be >= 1.", COMPATIBILITY_LOOKBACK_DAYS))
  }
  if (!is.numeric(COMPATIBILITY_WARN_Z) || COMPATIBILITY_WARN_Z <= 0) {
    errors <- c(errors, sprintf("COMPATIBILITY_WARN_Z=%s is invalid. Must be > 0.", COMPATIBILITY_WARN_Z))
  }
  if (!is.numeric(COMPATIBILITY_SEVERE_Z) || COMPATIBILITY_SEVERE_Z <= 0) {
    errors <- c(errors, sprintf("COMPATIBILITY_SEVERE_Z=%s is invalid. Must be > 0.", COMPATIBILITY_SEVERE_Z))
  }
  if (is.numeric(COMPATIBILITY_WARN_Z) && is.numeric(COMPATIBILITY_SEVERE_Z) &&
      COMPATIBILITY_SEVERE_Z <= COMPATIBILITY_WARN_Z) {
    errors <- c(errors, sprintf(
      "COMPATIBILITY_SEVERE_Z=%s must be greater than COMPATIBILITY_WARN_Z=%s.",
      COMPATIBILITY_SEVERE_Z, COMPATIBILITY_WARN_Z
    ))
  }
  if (!is.numeric(COMPATIBILITY_MIN_BASELINE_N) || COMPATIBILITY_MIN_BASELINE_N < 1) {
    errors <- c(errors, sprintf("COMPATIBILITY_MIN_BASELINE_N=%s is invalid. Must be >= 1.", COMPATIBILITY_MIN_BASELINE_N))
  }
  if (!is.numeric(COMPATIBILITY_HARD_TOL) || COMPATIBILITY_HARD_TOL <= 0) {
    errors <- c(errors, sprintf("COMPATIBILITY_HARD_TOL=%s is invalid. Must be > 0.", COMPATIBILITY_HARD_TOL))
  }
  if (!is.logical(LIVE_POLICY_DECOUPLE_DOMAINS) || length(LIVE_POLICY_DECOUPLE_DOMAINS) != 1) {
    errors <- c(errors, sprintf("LIVE_POLICY_DECOUPLE_DOMAINS=%s is invalid. Must be TRUE/FALSE.", LIVE_POLICY_DECOUPLE_DOMAINS))
  }
  if (!is.logical(LIVE_POLICY_USE_LATEST_BACKTEST_META) || length(LIVE_POLICY_USE_LATEST_BACKTEST_META) != 1) {
    errors <- c(errors, sprintf("LIVE_POLICY_USE_LATEST_BACKTEST_META=%s is invalid. Must be TRUE/FALSE.", LIVE_POLICY_USE_LATEST_BACKTEST_META))
  }
  if (!is.logical(RUN_SLOW_TESTS) || length(RUN_SLOW_TESTS) != 1) {
    errors <- c(errors, sprintf("RUN_SLOW_TESTS=%s is invalid. Must be TRUE/FALSE.", RUN_SLOW_TESTS))
  }
  if (!is.logical(LIVE_ODDS_PARITY_ENFORCE) || length(LIVE_ODDS_PARITY_ENFORCE) != 1) {
    errors <- c(errors, sprintf("LIVE_ODDS_PARITY_ENFORCE=%s is invalid. Must be TRUE/FALSE.", LIVE_ODDS_PARITY_ENFORCE))
  }
  if (!is.numeric(LIVE_ODDS_PARITY_MAX_AGE_MIN) || LIVE_ODDS_PARITY_MAX_AGE_MIN <= 0) {
    errors <- c(errors, sprintf("LIVE_ODDS_PARITY_MAX_AGE_MIN=%s is invalid. Must be > 0.", LIVE_ODDS_PARITY_MAX_AGE_MIN))
  }
  if (!is.numeric(LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE) ||
      LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE < 0 || LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE > 1) {
    errors <- c(errors, sprintf("LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE=%s is invalid. Must be in [0,1].", LIVE_ODDS_PARITY_MIN_BOX_SCORE_MATCH_RATE))
  }
  if (!is.numeric(WATCH_POLL_SECONDS_DEFAULT) || WATCH_POLL_SECONDS_DEFAULT < 15) {
    warnings <- c(warnings, sprintf("WATCH_POLL_SECONDS_DEFAULT=%s is low. Recommend >= 15 to avoid request churn.", WATCH_POLL_SECONDS_DEFAULT))
  }
  if (!is.numeric(WATCH_MAX_CYCLES_DEFAULT) || WATCH_MAX_CYCLES_DEFAULT < 0) {
    errors <- c(errors, sprintf("WATCH_MAX_CYCLES_DEFAULT=%s is invalid. Must be >= 0.", WATCH_MAX_CYCLES_DEFAULT))
  }
  if (!is.numeric(LIVE_REFRESH_SECONDS) || LIVE_REFRESH_SECONDS < 15) {
    warnings <- c(warnings, sprintf("LIVE_REFRESH_SECONDS=%s is low. Recommend >= 15 to avoid request churn.", LIVE_REFRESH_SECONDS))
  }
  if (!is.logical(LIVE_LOOP_FORCE_REFRESH) || length(LIVE_LOOP_FORCE_REFRESH) != 1) {
    errors <- c(errors, sprintf("LIVE_LOOP_FORCE_REFRESH=%s is invalid. Must be TRUE/FALSE.", LIVE_LOOP_FORCE_REFRESH))
  }
  if (!is.numeric(LIVE_SIMULATION_COUNT) || LIVE_SIMULATION_COUNT < 1000) {
    errors <- c(errors, sprintf("LIVE_SIMULATION_COUNT=%s is invalid. Must be >= 1000.", LIVE_SIMULATION_COUNT))
  }
  if (is.numeric(LIVE_SIMULATION_COUNT) && is.numeric(SIMULATION_COUNT) && LIVE_SIMULATION_COUNT > SIMULATION_COUNT) {
    warnings <- c(warnings, sprintf("LIVE_SIMULATION_COUNT=%s exceeds SIMULATION_COUNT=%s. This may slow live loop.", LIVE_SIMULATION_COUNT, SIMULATION_COUNT))
  }
  if (!is.numeric(LIVE_LOOP_MAX_CYCLES_DEFAULT) || LIVE_LOOP_MAX_CYCLES_DEFAULT < 0) {
    errors <- c(errors, sprintf("LIVE_LOOP_MAX_CYCLES_DEFAULT=%s is invalid. Must be >= 0.", LIVE_LOOP_MAX_CYCLES_DEFAULT))
  }
  if (!is.numeric(LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS) || LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS < 0) {
    errors <- c(errors, sprintf("LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS=%s is invalid. Must be >= 0.", LIVE_LOOP_HEAVY_CONTEXT_CACHE_TTL_SECONDS))
  }
  if (!is.numeric(LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC) || LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC < 5) {
    errors <- c(errors, sprintf("LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC=%s is invalid. Must be >= 5.", LIVE_LOOP_HEAVY_OP_TIMEOUT_SEC))
  }
  if (!is.character(LIVE_PROP_LINE_SOURCES) || length(LIVE_PROP_LINE_SOURCES) < 1) {
    errors <- c(errors, "LIVE_PROP_LINE_SOURCES must be a character vector with at least 1 source.")
  }
  if (!is.numeric(LIVE_PROP_CACHE_TTL_SECONDS) || LIVE_PROP_CACHE_TTL_SECONDS < 10) {
    errors <- c(errors, sprintf("LIVE_PROP_CACHE_TTL_SECONDS=%s is invalid. Must be >= 10.", LIVE_PROP_CACHE_TTL_SECONDS))
  }
  if (exists("NBA_OFFLINE_MODE") && (!is.logical(NBA_OFFLINE_MODE) || length(NBA_OFFLINE_MODE) != 1)) {
    errors <- c(errors, "NBA_OFFLINE_MODE must be a single TRUE/FALSE value.")
  }
  if (!is.numeric(LIVE_LOOP_MAX_TRANSIENT_RETRIES) || LIVE_LOOP_MAX_TRANSIENT_RETRIES < 1) {
    errors <- c(errors, sprintf("LIVE_LOOP_MAX_TRANSIENT_RETRIES=%s is invalid. Must be >= 1.", LIVE_LOOP_MAX_TRANSIENT_RETRIES))
  }
  if (!is.numeric(CIRCUIT_BREAKER_THRESHOLD) || CIRCUIT_BREAKER_THRESHOLD < 1) {
    errors <- c(errors, sprintf("CIRCUIT_BREAKER_THRESHOLD=%s is invalid. Must be >= 1.", CIRCUIT_BREAKER_THRESHOLD))
  }
  if (!is.numeric(CIRCUIT_BREAKER_COOLDOWN_SEC) || CIRCUIT_BREAKER_COOLDOWN_SEC < 0) {
    errors <- c(errors, sprintf("CIRCUIT_BREAKER_COOLDOWN_SEC=%s is invalid. Must be >= 0.", CIRCUIT_BREAKER_COOLDOWN_SEC))
  }
  if (!is.character(LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE) || length(LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE) != 1 || !nzchar(LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE)) {
    errors <- c(errors, "LIVE_LOOP_HEAVY_CONTEXT_CACHE_FILE must be a single non-empty path string.")
  }
  if (!is.numeric(TEAM_MARKETS_CACHE_TTL_SECONDS) || TEAM_MARKETS_CACHE_TTL_SECONDS < 0) {
    errors <- c(errors, sprintf("TEAM_MARKETS_CACHE_TTL_SECONDS=%s is invalid. Must be >= 0.", TEAM_MARKETS_CACHE_TTL_SECONDS))
  }
  if (!is.numeric(GAME_STATUS_CACHE_TTL_SECONDS) || GAME_STATUS_CACHE_TTL_SECONDS < 0) {
    errors <- c(errors, sprintf("GAME_STATUS_CACHE_TTL_SECONDS=%s is invalid. Must be >= 0.", GAME_STATUS_CACHE_TTL_SECONDS))
  }
  if (!is.numeric(LIVE_BOXSCORE_CACHE_TTL_SECONDS) || LIVE_BOXSCORE_CACHE_TTL_SECONDS < 0) {
    errors <- c(errors, sprintf("LIVE_BOXSCORE_CACHE_TTL_SECONDS=%s is invalid. Must be >= 0.", LIVE_BOXSCORE_CACHE_TTL_SECONDS))
  }
  if (!is.numeric(LIVE_BASE_PPM) || LIVE_BASE_PPM <= 0) {
    errors <- c(errors, sprintf("LIVE_BASE_PPM=%s is invalid. Must be > 0.", LIVE_BASE_PPM))
  }
  ## Sprint 24: live in-game tuning constants
  for (.cv_name in c("SIM_MIN_SCALE_FLOOR", "SIM_MIN_SCALE_CEILING", "SIM_MU_FLOOR",
                      "LIVE_BLOWOUT_START_MARGIN", "LIVE_BLOWOUT_FULL_MARGIN",
                      "LIVE_BLOWOUT_DAMP_FACTOR", "LIVE_CONTEXT_SHIFT_BASE",
                      "LIVE_CONTEXT_SHIFT_SCALE", "LIVE_CONTEXT_SHIFT_MARGIN_CAP",
                      "LIVE_CONTEXT_SHIFT_ELAPSED_CAP", "LIVE_FOUL_ADJ_PER_FOUL",
                      "LIVE_FOUL_ADJ_MAX", "LIVE_OBS_WEIGHT_SCALING", "LIVE_PACE_LATENT_SD")) {
    .cv_val <- get0(.cv_name, envir = .GlobalEnv, ifnotfound = NULL)
    if (!is.null(.cv_val) && (!is.numeric(.cv_val) || length(.cv_val) != 1 || !is.finite(.cv_val) || .cv_val <= 0)) {
      errors <- c(errors, sprintf("%s=%s is invalid. Must be a positive finite number.", .cv_name, .cv_val))
    }
  }
  if (exists("LIVE_FOUL_ADJ_THRESHOLD") && (!is.numeric(LIVE_FOUL_ADJ_THRESHOLD) || LIVE_FOUL_ADJ_THRESHOLD < 0)) {
    errors <- c(errors, sprintf("LIVE_FOUL_ADJ_THRESHOLD=%s is invalid. Must be >= 0.", LIVE_FOUL_ADJ_THRESHOLD))
  }
  if (!is.numeric(STATS_LOOKBACK_DAYS) || STATS_LOOKBACK_DAYS < 30) {
    warnings <- c(warnings, sprintf("STATS_LOOKBACK_DAYS=%s is low. Recommend >= 30 for stable diagnostics.", STATS_LOOKBACK_DAYS))
  }
  if (!is.numeric(STATS_K_FOLDS) || STATS_K_FOLDS < 2) {
    errors <- c(errors, sprintf("STATS_K_FOLDS=%s is invalid. Must be >= 2.", STATS_K_FOLDS))
  }
  if (!is.character(SEASON_BACKTEST_RESULTS_DIR) || !nzchar(SEASON_BACKTEST_RESULTS_DIR)) {
    errors <- c(errors, "SEASON_BACKTEST_RESULTS_DIR must be a non-empty character path.")
  }
  if (!is.numeric(ESPN_LOG_PROVIDER_MAX_DAYS) || ESPN_LOG_PROVIDER_MAX_DAYS < 7) {
    errors <- c(errors, sprintf("ESPN_LOG_PROVIDER_MAX_DAYS=%s is invalid. Must be >= 7.", ESPN_LOG_PROVIDER_MAX_DAYS))
  }
  if (!is.logical(PUBLISH_REQUIRE_COMPLETE_DATA) || length(PUBLISH_REQUIRE_COMPLETE_DATA) != 1) {
    errors <- c(errors, sprintf("PUBLISH_REQUIRE_COMPLETE_DATA=%s is invalid. Must be TRUE/FALSE.", PUBLISH_REQUIRE_COMPLETE_DATA))
  }
  if (!is.numeric(PUBLISH_MIN_PROPS_PER_GAME) || PUBLISH_MIN_PROPS_PER_GAME < 1) {
    errors <- c(errors, sprintf("PUBLISH_MIN_PROPS_PER_GAME=%s is invalid. Must be >= 1.", PUBLISH_MIN_PROPS_PER_GAME))
  }
  ## Sprint 20: PUBLISH_REQUIRE_TEAM_MARKETS boolean removed; validation now
  ## checks only the character vector PUBLISH_REQUIRED_TEAM_MARKETS (line 731).
  if (exists("PUBLISH_REQUIRE_TEAM_MARKETS") && is.logical(PUBLISH_REQUIRE_TEAM_MARKETS)) {
    ## Legacy boolean form — tolerate but ignore
  }
  if (!is.logical(PUBLISH_REQUIRE_BACKTEST_CSV) || length(PUBLISH_REQUIRE_BACKTEST_CSV) != 1) {
    errors <- c(errors, sprintf("PUBLISH_REQUIRE_BACKTEST_CSV=%s is invalid. Must be TRUE/FALSE.", PUBLISH_REQUIRE_BACKTEST_CSV))
  }
  if (!is.numeric(PUBLISH_MIN_BACKTEST_ROWS) || PUBLISH_MIN_BACKTEST_ROWS < 0) {
    errors <- c(errors, sprintf("PUBLISH_MIN_BACKTEST_ROWS=%s is invalid. Must be >= 0.", PUBLISH_MIN_BACKTEST_ROWS))
  }
  if (!is.numeric(PUBLISH_MIN_BACKTEST_RESOLVED) || PUBLISH_MIN_BACKTEST_RESOLVED < 0) {
    errors <- c(errors, sprintf("PUBLISH_MIN_BACKTEST_RESOLVED=%s is invalid. Must be >= 0.", PUBLISH_MIN_BACKTEST_RESOLVED))
  }
  if (!is.numeric(PUBLISH_REQUIRED_GAME_COVERAGE_PCT) || PUBLISH_REQUIRED_GAME_COVERAGE_PCT <= 0 || PUBLISH_REQUIRED_GAME_COVERAGE_PCT > 1) {
    errors <- c(errors, sprintf("PUBLISH_REQUIRED_GAME_COVERAGE_PCT=%s is invalid. Must be in (0, 1].", PUBLISH_REQUIRED_GAME_COVERAGE_PCT))
  }
  if (!is.character(PUBLISH_PRIMARY_BOOKS) || length(PUBLISH_PRIMARY_BOOKS) < 1) {
    errors <- c(errors, "PUBLISH_PRIMARY_BOOKS must be a non-empty character vector.")
  }
  if (!is.character(PUBLISH_BENCHMARK_BOOK) || length(PUBLISH_BENCHMARK_BOOK) != 1 || !nzchar(PUBLISH_BENCHMARK_BOOK)) {
    errors <- c(errors, "PUBLISH_BENCHMARK_BOOK must be a single non-empty string.")
  }
  if (!is.logical(PUBLISH_REQUIRE_BENCHMARK_BOOK) || length(PUBLISH_REQUIRE_BENCHMARK_BOOK) != 1) {
    errors <- c(errors, sprintf("PUBLISH_REQUIRE_BENCHMARK_BOOK=%s is invalid. Must be TRUE/FALSE.", PUBLISH_REQUIRE_BENCHMARK_BOOK))
  }
  if (!is.logical(PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE) || length(PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE) != 1) {
    errors <- c(errors, sprintf("PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE=%s is invalid. Must be TRUE/FALSE.", PUBLISH_ALLOW_PARTIAL_STAT_COVERAGE))
  }
  if (!is.character(PUBLISH_BENCHMARK_BOOK_ALTERNATIVES) || length(PUBLISH_BENCHMARK_BOOK_ALTERNATIVES) < 1) {
    errors <- c(errors, "PUBLISH_BENCHMARK_BOOK_ALTERNATIVES must be a non-empty character vector.")
  }
  if (!is.character(PUBLISH_REQUIRED_PLAYER_MARKETS) || length(PUBLISH_REQUIRED_PLAYER_MARKETS) < 1) {
    errors <- c(errors, "PUBLISH_REQUIRED_PLAYER_MARKETS must be a non-empty character vector.")
  }
  if (!is.character(PUBLISH_REQUIRED_TEAM_MARKETS) || length(PUBLISH_REQUIRED_TEAM_MARKETS) < 1) {
    errors <- c(errors, "PUBLISH_REQUIRED_TEAM_MARKETS must be a non-empty character vector.")
  }
  if (!is.numeric(PUBLISH_ROLLING_DAYS) || PUBLISH_ROLLING_DAYS < 1) {
    errors <- c(errors, sprintf("PUBLISH_ROLLING_DAYS=%s is invalid. Must be >= 1.", PUBLISH_ROLLING_DAYS))
  }
  if (!is.numeric(PUBLISH_ROLLING_SLATES) || PUBLISH_ROLLING_SLATES < 1) {
    errors <- c(errors, sprintf("PUBLISH_ROLLING_SLATES=%s is invalid. Must be >= 1.", PUBLISH_ROLLING_SLATES))
  }
  if (!is.numeric(PUBLISH_ROLLING_MAX_BRIER) || PUBLISH_ROLLING_MAX_BRIER <= 0) {
    errors <- c(errors, sprintf("PUBLISH_ROLLING_MAX_BRIER=%s is invalid. Must be > 0.", PUBLISH_ROLLING_MAX_BRIER))
  }
  if (!is.numeric(PUBLISH_ROLLING_MAX_LOGLOSS) || PUBLISH_ROLLING_MAX_LOGLOSS <= 0) {
    errors <- c(errors, sprintf("PUBLISH_ROLLING_MAX_LOGLOSS=%s is invalid. Must be > 0.", PUBLISH_ROLLING_MAX_LOGLOSS))
  }
  if (!is.numeric(PUBLISH_ROLLING_MIN_CLV_DELTA)) {
    errors <- c(errors, sprintf("PUBLISH_ROLLING_MIN_CLV_DELTA=%s is invalid. Must be numeric.", PUBLISH_ROLLING_MIN_CLV_DELTA))
  }
  if (!is.numeric(PUBLISH_CALIBRATION_SLOPE_MIN) || !is.numeric(PUBLISH_CALIBRATION_SLOPE_MAX) ||
      PUBLISH_CALIBRATION_SLOPE_MIN <= 0 || PUBLISH_CALIBRATION_SLOPE_MAX <= 0 ||
      PUBLISH_CALIBRATION_SLOPE_MIN > PUBLISH_CALIBRATION_SLOPE_MAX) {
    errors <- c(errors, sprintf("Calibration slope bounds invalid: min=%s max=%s.", PUBLISH_CALIBRATION_SLOPE_MIN, PUBLISH_CALIBRATION_SLOPE_MAX))
  }
  if (!is.numeric(PUBLISH_CALIBRATION_INTERCEPT_ABS_MAX) || PUBLISH_CALIBRATION_INTERCEPT_ABS_MAX < 0) {
    errors <- c(errors, sprintf("PUBLISH_CALIBRATION_INTERCEPT_ABS_MAX=%s is invalid. Must be >= 0.", PUBLISH_CALIBRATION_INTERCEPT_ABS_MAX))
  }
  if (!inherits(PUBLISH_BENCHMARK_PERIOD_START, "Date") || !inherits(PUBLISH_BENCHMARK_PERIOD_END, "Date") ||
      is.na(PUBLISH_BENCHMARK_PERIOD_START) || is.na(PUBLISH_BENCHMARK_PERIOD_END) ||
      PUBLISH_BENCHMARK_PERIOD_START > PUBLISH_BENCHMARK_PERIOD_END) {
    errors <- c(errors, "PUBLISH_BENCHMARK_PERIOD_START/END must be valid Dates with start <= end.")
  }
  if (!is.logical(AUTO_RETRAIN_ON_GOVERNANCE_FAIL) || length(AUTO_RETRAIN_ON_GOVERNANCE_FAIL) != 1) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_ON_GOVERNANCE_FAIL=%s is invalid. Must be TRUE/FALSE.", AUTO_RETRAIN_ON_GOVERNANCE_FAIL))
  }
  if (!is.numeric(AUTO_RETRAIN_MAX_ATTEMPTS) || AUTO_RETRAIN_MAX_ATTEMPTS < 0) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_MAX_ATTEMPTS=%s is invalid. Must be >= 0.", AUTO_RETRAIN_MAX_ATTEMPTS))
  }
  if (!is.numeric(AUTO_RETRAIN_MIN_ROWS) || AUTO_RETRAIN_MIN_ROWS < 1) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_MIN_ROWS=%s is invalid. Must be >= 1.", AUTO_RETRAIN_MIN_ROWS))
  }
  if (!is.numeric(AUTO_RETRAIN_MIN_RESOLVED) || AUTO_RETRAIN_MIN_RESOLVED < 1) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_MIN_RESOLVED=%s is invalid. Must be >= 1.", AUTO_RETRAIN_MIN_RESOLVED))
  }
  if (!is.numeric(AUTO_RETRAIN_MIN_SPAN_DAYS) || AUTO_RETRAIN_MIN_SPAN_DAYS < 1) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_MIN_SPAN_DAYS=%s is invalid. Must be >= 1.", AUTO_RETRAIN_MIN_SPAN_DAYS))
  }
  if (!is.logical(AUTO_RETRAIN_EXCLUDE_ROLLING_WINDOW) || length(AUTO_RETRAIN_EXCLUDE_ROLLING_WINDOW) != 1) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_EXCLUDE_ROLLING_WINDOW=%s is invalid. Must be TRUE/FALSE.", AUTO_RETRAIN_EXCLUDE_ROLLING_WINDOW))
  }
  if (!is.character(AUTO_RETRAIN_MODEL_DIR) || length(AUTO_RETRAIN_MODEL_DIR) != 1 || !nzchar(AUTO_RETRAIN_MODEL_DIR)) {
    errors <- c(errors, "AUTO_RETRAIN_MODEL_DIR must be a single non-empty string.")
  }
  if (!is.character(AUTO_RETRAIN_LOG_FILE) || length(AUTO_RETRAIN_LOG_FILE) != 1 || !nzchar(AUTO_RETRAIN_LOG_FILE)) {
    errors <- c(errors, "AUTO_RETRAIN_LOG_FILE must be a single non-empty string.")
  }
  if (!is.numeric(AUTO_RETRAIN_SKIP_WARN_AFTER) || AUTO_RETRAIN_SKIP_WARN_AFTER < 0) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_SKIP_WARN_AFTER=%s is invalid. Must be >= 0.", AUTO_RETRAIN_SKIP_WARN_AFTER))
  }
  if (!is.numeric(AUTO_RETRAIN_SKIP_SEVERE_AFTER) || AUTO_RETRAIN_SKIP_SEVERE_AFTER < 0) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_SKIP_SEVERE_AFTER=%s is invalid. Must be >= 0.", AUTO_RETRAIN_SKIP_SEVERE_AFTER))
  }
  if (!is.numeric(AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER) || AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER < 0) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER=%s is invalid. Must be >= 0.", AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER))
  }
  if (!is.numeric(AUTO_RETRAIN_STALE_DAYS_HARD_FAIL) || AUTO_RETRAIN_STALE_DAYS_HARD_FAIL < 1) {
    errors <- c(errors, sprintf("AUTO_RETRAIN_STALE_DAYS_HARD_FAIL=%s is invalid. Must be >= 1.", AUTO_RETRAIN_STALE_DAYS_HARD_FAIL))
  }
  if (AUTO_RETRAIN_SKIP_WARN_AFTER > AUTO_RETRAIN_SKIP_SEVERE_AFTER ||
      AUTO_RETRAIN_SKIP_SEVERE_AFTER > AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER) {
    errors <- c(errors, sprintf(
      "Retraining skip escalation is invalid: warn=%s severe=%s hard_fail=%s.",
      AUTO_RETRAIN_SKIP_WARN_AFTER, AUTO_RETRAIN_SKIP_SEVERE_AFTER, AUTO_RETRAIN_SKIP_HARD_FAIL_AFTER
    ))
  }
  if (!is.logical(PROACTIVE_RECAL_ENABLED) || length(PROACTIVE_RECAL_ENABLED) != 1) {
    errors <- c(errors, sprintf("PROACTIVE_RECAL_ENABLED=%s is invalid. Must be TRUE/FALSE.", PROACTIVE_RECAL_ENABLED))
  }
  if (!is.numeric(PROACTIVE_RECAL_MIN_NEW_RESOLVED) || PROACTIVE_RECAL_MIN_NEW_RESOLVED < 1) {
    errors <- c(errors, sprintf("PROACTIVE_RECAL_MIN_NEW_RESOLVED=%s is invalid. Must be >= 1.", PROACTIVE_RECAL_MIN_NEW_RESOLVED))
  }
  if (!is.numeric(PROACTIVE_RECAL_MIN_TOTAL_RESOLVED) || PROACTIVE_RECAL_MIN_TOTAL_RESOLVED < 1) {
    errors <- c(errors, sprintf("PROACTIVE_RECAL_MIN_TOTAL_RESOLVED=%s is invalid. Must be >= 1.", PROACTIVE_RECAL_MIN_TOTAL_RESOLVED))
  }
  if (!is.numeric(PROACTIVE_RECAL_STALE_DAYS) || PROACTIVE_RECAL_STALE_DAYS < 1) {
    errors <- c(errors, sprintf("PROACTIVE_RECAL_STALE_DAYS=%s is invalid. Must be >= 1.", PROACTIVE_RECAL_STALE_DAYS))
  }
  if (!is.logical(GATING_CALIBRATION_ENABLED) || length(GATING_CALIBRATION_ENABLED) != 1) {
    errors <- c(errors, sprintf("GATING_CALIBRATION_ENABLED=%s is invalid. Must be TRUE/FALSE.", GATING_CALIBRATION_ENABLED))
  }
  if (!is.character(GATING_CALIBRATION_METHODS) || length(GATING_CALIBRATION_METHODS) < 1) {
    errors <- c(errors, "GATING_CALIBRATION_METHODS must be a non-empty character vector.")
  } else {
    bad_gcal_methods <- setdiff(tolower(GATING_CALIBRATION_METHODS), c("logistic", "beta", "isotonic"))
    if (length(bad_gcal_methods) > 0) {
      errors <- c(errors, sprintf("Unsupported GATING_CALIBRATION_METHODS: %s", paste(bad_gcal_methods, collapse = ", ")))
    }
  }
  if (!is.null(GATING_CALIBRATION_PREFERRED_METHOD)) {
    if (!is.character(GATING_CALIBRATION_PREFERRED_METHOD) || length(GATING_CALIBRATION_PREFERRED_METHOD) != 1) {
      errors <- c(errors, "GATING_CALIBRATION_PREFERRED_METHOD must be NULL or a single string.")
    } else {
      gpm <- tolower(trimws(as.character(GATING_CALIBRATION_PREFERRED_METHOD)))
      if (nzchar(gpm) && !(gpm %in% c("logistic", "beta", "isotonic", "identity"))) {
        errors <- c(errors, sprintf("Unsupported GATING_CALIBRATION_PREFERRED_METHOD: %s", GATING_CALIBRATION_PREFERRED_METHOD))
      }
    }
  }
  if (!is.character(GATING_CALIBRATION_MODEL_DIR) || length(GATING_CALIBRATION_MODEL_DIR) != 1 || !nzchar(GATING_CALIBRATION_MODEL_DIR)) {
    errors <- c(errors, "GATING_CALIBRATION_MODEL_DIR must be a single non-empty string.")
  }
  if (!is.numeric(GATING_CALIBRATION_MIN_ROWS) || GATING_CALIBRATION_MIN_ROWS < 30) {
    errors <- c(errors, sprintf("GATING_CALIBRATION_MIN_ROWS=%s is invalid. Must be >= 30.", GATING_CALIBRATION_MIN_ROWS))
  }
  if (!is.character(GATING_CALIBRATION_EXCLUDE_SOURCES)) {
    errors <- c(errors, "GATING_CALIBRATION_EXCLUDE_SOURCES must be a character vector.")
  }
  if (!is.numeric(GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT) || GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT < 0) {
    errors <- c(errors, sprintf("GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT=%s is invalid. Must be >= 0.", GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT))
  }
  if (exists("GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT") && is.list(GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT)) {
    for (.ll_stat in names(GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT)) {
      .ll_val <- suppressWarnings(as.numeric(GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT[[.ll_stat]]))
      if (is.na(.ll_val) || .ll_val < 0) {
        errors <- c(errors, sprintf("GATING_CALIBRATION_MIN_LOGLOSS_IMPROVEMENT_BY_STAT$%s=%s is invalid. Must be >= 0.", .ll_stat, .ll_val))
      }
    }
  }
  if (!is.numeric(GATING_CALIBRATION_MAX_MEAN_SHIFT) || GATING_CALIBRATION_MAX_MEAN_SHIFT <= 0 || GATING_CALIBRATION_MAX_MEAN_SHIFT >= 0.5) {
    errors <- c(errors, sprintf("GATING_CALIBRATION_MAX_MEAN_SHIFT=%s is invalid. Must be in (0, 0.5).", GATING_CALIBRATION_MAX_MEAN_SHIFT))
  }
  if (!is.numeric(GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT) || GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT <= 0 || GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT >= 0.5) {
    errors <- c(errors, sprintf("GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT=%s is invalid. Must be in (0, 0.5).", GATING_CALIBRATION_MAX_MEDIAN_ABS_SHIFT))
  }
  if (!is.numeric(GATING_CALIBRATION_MIN_SPREAD_RATIO) || GATING_CALIBRATION_MIN_SPREAD_RATIO < 0 || GATING_CALIBRATION_MIN_SPREAD_RATIO > 1) {
    errors <- c(errors, sprintf("GATING_CALIBRATION_MIN_SPREAD_RATIO=%s is invalid. Must be in [0, 1].", GATING_CALIBRATION_MIN_SPREAD_RATIO))
  }
  if (!is.logical(GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW) || length(GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW) != 1) {
    errors <- c(errors, sprintf("GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW=%s is invalid. Must be TRUE/FALSE.", GATING_CALIBRATION_GUARD_FALLBACK_TO_RAW))
  }
  if (exists("GATING_CALIBRATION_FORCE_IDENTITY_STATS") &&
      (!is.character(GATING_CALIBRATION_FORCE_IDENTITY_STATS) ||
       any(!nzchar(trimws(GATING_CALIBRATION_FORCE_IDENTITY_STATS))))) {
    errors <- c(errors, "GATING_CALIBRATION_FORCE_IDENTITY_STATS must be a character vector of stat names.")
  }
  if (!is.logical(GATING_LAST_GOOD_ALLOW_LEGACY_FALLBACK) || length(GATING_LAST_GOOD_ALLOW_LEGACY_FALLBACK) != 1) {
    errors <- c(errors, sprintf("GATING_LAST_GOOD_ALLOW_LEGACY_FALLBACK=%s is invalid. Must be TRUE/FALSE.", GATING_LAST_GOOD_ALLOW_LEGACY_FALLBACK))
  }
  if (!is.numeric(TEAM_MODEL_MARKET_MAX_GAP) || TEAM_MODEL_MARKET_MAX_GAP <= 0 || TEAM_MODEL_MARKET_MAX_GAP >= 1) {
    errors <- c(errors, sprintf("TEAM_MODEL_MARKET_MAX_GAP=%s is invalid. Must be in (0, 1).", TEAM_MODEL_MARKET_MAX_GAP))
  }
  if (!is.numeric(TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE) || length(TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE) < 1 ||
      any(!is.finite(as.numeric(TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE))) ||
      any(as.numeric(TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE) <= 0 | as.numeric(TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE) >= 1)) {
    errors <- c(errors, "TEAM_MODEL_MARKET_MAX_GAP_BY_TYPE must be numeric values in (0,1).")
  }
  if (!is.numeric(SHRINKAGE_TEAM_MARKETS) || SHRINKAGE_TEAM_MARKETS < 0 || SHRINKAGE_TEAM_MARKETS > 1) {
    errors <- c(errors, sprintf("SHRINKAGE_TEAM_MARKETS=%s is invalid. Must be in [0, 1].", SHRINKAGE_TEAM_MARKETS))
  }
  if (!is.numeric(SHRINKAGE_TEAM_MARKETS_BY_TYPE) || length(SHRINKAGE_TEAM_MARKETS_BY_TYPE) < 1 ||
      any(!is.finite(as.numeric(SHRINKAGE_TEAM_MARKETS_BY_TYPE))) ||
      any(as.numeric(SHRINKAGE_TEAM_MARKETS_BY_TYPE) < 0 | as.numeric(SHRINKAGE_TEAM_MARKETS_BY_TYPE) > 1)) {
    errors <- c(errors, "SHRINKAGE_TEAM_MARKETS_BY_TYPE must be numeric values in [0,1].")
  }
  if (exists("SHRINKAGE_STAT_OFFSET") && is.list(SHRINKAGE_STAT_OFFSET)) {
    for (.so_stat in names(SHRINKAGE_STAT_OFFSET)) {
      .so_val <- suppressWarnings(as.numeric(SHRINKAGE_STAT_OFFSET[[.so_stat]]))
      if (is.na(.so_val) || .so_val < -0.15 || .so_val > 0.15) {
        errors <- c(errors, sprintf("SHRINKAGE_STAT_OFFSET$%s=%s is invalid. Must be in [-0.15, 0.15].", .so_stat, .so_val))
      }
    }
  }
  if (!is.character(PROP_B2B_CONTEXT_MODE) || length(PROP_B2B_CONTEXT_MODE) != 1 ||
      !tolower(trimws(PROP_B2B_CONTEXT_MODE)) %in% c("adjacent_days", "day_only")) {
    errors <- c(errors, sprintf("PROP_B2B_CONTEXT_MODE='%s' is invalid. Must be adjacent_days/day_only.", PROP_B2B_CONTEXT_MODE))
  }
  if (!is.character(PROP_RATE_PRIOR_MODE) || length(PROP_RATE_PRIOR_MODE) != 1 ||
      !tolower(trimws(PROP_RATE_PRIOR_MODE)) %in% c("global_minutes_weighted", "role_minute_hier")) {
    errors <- c(errors, sprintf("PROP_RATE_PRIOR_MODE='%s' is invalid. Must be global_minutes_weighted/role_minute_hier.", PROP_RATE_PRIOR_MODE))
  }
  if (!is.numeric(PROP_LOW_MINUTE_PRIOR_QUANTILE) || PROP_LOW_MINUTE_PRIOR_QUANTILE <= 0 || PROP_LOW_MINUTE_PRIOR_QUANTILE >= 1) {
    errors <- c(errors, sprintf("PROP_LOW_MINUTE_PRIOR_QUANTILE=%s is invalid. Must be in (0,1).", PROP_LOW_MINUTE_PRIOR_QUANTILE))
  }
  if (!is.numeric(PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT) || PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT < 0 || PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT > 1) {
    errors <- c(errors, sprintf("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT=%s is invalid. Must be in [0,1].", PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT))
  }
  if (!is.numeric(PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS) || PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS < 0 || PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS > 1) {
    errors <- c(errors, sprintf("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS=%s is invalid. Must be in [0,1].", PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_POINTS))
  }
  if (!is.numeric(PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS) || PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS < 0 || PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS > 1) {
    errors <- c(errors, sprintf("PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS=%s is invalid. Must be in [0,1].", PROP_LOW_MINUTE_PRIOR_UPLIFT_WEIGHT_REBOUNDS))
  }
  if (!is.numeric(PROP_BENCH_18_26_PRIOR_QUANTILE) || PROP_BENCH_18_26_PRIOR_QUANTILE <= 0 || PROP_BENCH_18_26_PRIOR_QUANTILE >= 1) {
    errors <- c(errors, sprintf("PROP_BENCH_18_26_PRIOR_QUANTILE=%s is invalid. Must be in (0,1).", PROP_BENCH_18_26_PRIOR_QUANTILE))
  }
  if (!is.numeric(PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT) || PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT < 0 || PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT > 1) {
    errors <- c(errors, sprintf("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT=%s is invalid. Must be in [0,1].", PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT))
  }
  if (!is.numeric(PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS) || PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS < 0 || PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS > 1) {
    errors <- c(errors, sprintf("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS=%s is invalid. Must be in [0,1].", PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_POINTS))
  }
  if (!is.numeric(PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS) || PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS < 0 || PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS > 1) {
    errors <- c(errors, sprintf("PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS=%s is invalid. Must be in [0,1].", PROP_BENCH_18_26_PRIOR_UPLIFT_WEIGHT_REBOUNDS))
  }
  if (!is.logical(PROP_SIDE_BIAS_ADJUST_ENABLE) || length(PROP_SIDE_BIAS_ADJUST_ENABLE) != 1) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_ADJUST_ENABLE=%s is invalid. Must be TRUE/FALSE.", PROP_SIDE_BIAS_ADJUST_ENABLE))
  }
  if (!is.character(PROP_SIDE_BIAS_BACKTEST_DIR) || length(PROP_SIDE_BIAS_BACKTEST_DIR) != 1 || !nzchar(PROP_SIDE_BIAS_BACKTEST_DIR)) {
    errors <- c(errors, "PROP_SIDE_BIAS_BACKTEST_DIR must be a single non-empty string.")
  }
  if (!is.numeric(PROP_SIDE_BIAS_LOOKBACK_DAYS) || PROP_SIDE_BIAS_LOOKBACK_DAYS < 7) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_LOOKBACK_DAYS=%s is invalid. Must be >= 7.", PROP_SIDE_BIAS_LOOKBACK_DAYS))
  }
  if (!is.numeric(PROP_SIDE_BIAS_MIN_ROWS_BUCKET) || PROP_SIDE_BIAS_MIN_ROWS_BUCKET < 20) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_MIN_ROWS_BUCKET=%s is invalid. Must be >= 20.", PROP_SIDE_BIAS_MIN_ROWS_BUCKET))
  }
  if (!is.numeric(PROP_SIDE_BIAS_MIN_ROWS_STAT) || PROP_SIDE_BIAS_MIN_ROWS_STAT < 50) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_MIN_ROWS_STAT=%s is invalid. Must be >= 50.", PROP_SIDE_BIAS_MIN_ROWS_STAT))
  }
  if (!is.numeric(PROP_SIDE_BIAS_SHRINK_K) || PROP_SIDE_BIAS_SHRINK_K < 1) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_SHRINK_K=%s is invalid. Must be >= 1.", PROP_SIDE_BIAS_SHRINK_K))
  }
  if (!is.numeric(PROP_SIDE_BIAS_MAX_LOGIT_SHIFT) || PROP_SIDE_BIAS_MAX_LOGIT_SHIFT <= 0 || PROP_SIDE_BIAS_MAX_LOGIT_SHIFT > 1.5) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_MAX_LOGIT_SHIFT=%s is invalid. Must be in (0, 1.5].", PROP_SIDE_BIAS_MAX_LOGIT_SHIFT))
  }
  if (!is.character(PROP_SIDE_BIAS_REFERENCE_COL) || length(PROP_SIDE_BIAS_REFERENCE_COL) != 1 || !nzchar(PROP_SIDE_BIAS_REFERENCE_COL)) {
    errors <- c(errors, "PROP_SIDE_BIAS_REFERENCE_COL must be a single non-empty string.")
  }
  if (!is.character(PROP_SIDE_BIAS_TARGET_STATS) || length(PROP_SIDE_BIAS_TARGET_STATS) < 1 || any(!nzchar(PROP_SIDE_BIAS_TARGET_STATS))) {
    errors <- c(errors, "PROP_SIDE_BIAS_TARGET_STATS must be a non-empty character vector.")
  }
  if (!is.logical(PROP_SIDE_BIAS_STALE_ATTENUATION_ENABLE) || length(PROP_SIDE_BIAS_STALE_ATTENUATION_ENABLE) != 1) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_STALE_ATTENUATION_ENABLE=%s is invalid. Must be TRUE/FALSE.", PROP_SIDE_BIAS_STALE_ATTENUATION_ENABLE))
  }
  if (!is.numeric(PROP_SIDE_BIAS_STALE_MAX_LINE_AGE_MINUTES) || PROP_SIDE_BIAS_STALE_MAX_LINE_AGE_MINUTES < 0) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_STALE_MAX_LINE_AGE_MINUTES=%s is invalid. Must be >= 0.", PROP_SIDE_BIAS_STALE_MAX_LINE_AGE_MINUTES))
  }
  if (!is.numeric(PROP_SIDE_BIAS_STALE_HALF_LIFE_MINUTES) || PROP_SIDE_BIAS_STALE_HALF_LIFE_MINUTES <= 0) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_STALE_HALF_LIFE_MINUTES=%s is invalid. Must be > 0.", PROP_SIDE_BIAS_STALE_HALF_LIFE_MINUTES))
  }
  if (!is.logical(PROP_SIDE_BIAS_GUARD_ENABLE) || length(PROP_SIDE_BIAS_GUARD_ENABLE) != 1) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_GUARD_ENABLE=%s is invalid. Must be TRUE/FALSE.", PROP_SIDE_BIAS_GUARD_ENABLE))
  }
  if (!is.numeric(PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS) || PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS < 1) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS=%s is invalid. Must be >= 1.", PROP_SIDE_BIAS_GUARD_HOLDOUT_DAYS))
  }
  if (!is.numeric(PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT) || PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT < 1) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT=%s is invalid. Must be >= 1.", PROP_SIDE_BIAS_GUARD_MIN_HOLDOUT_ROWS_STAT))
  }
  if (!is.numeric(PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS)) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS=%s is invalid. Must be numeric.", PROP_SIDE_BIAS_GUARD_MAX_DELTA_LOGLOSS))
  }
  if (!is.numeric(PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER)) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER=%s is invalid. Must be numeric.", PROP_SIDE_BIAS_GUARD_MAX_DELTA_BRIER))
  }
  if (!is.numeric(PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE)) {
    errors <- c(errors, sprintf("PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE=%s is invalid. Must be numeric.", PROP_SIDE_BIAS_GUARD_MAX_DELTA_EV_IMBALANCE))
  }
  if (!is.numeric(PROP_SIDE_BIAS_GUARD_SCALE_GRID) ||
      length(PROP_SIDE_BIAS_GUARD_SCALE_GRID) < 1 ||
      any(!is.finite(PROP_SIDE_BIAS_GUARD_SCALE_GRID)) ||
      any(PROP_SIDE_BIAS_GUARD_SCALE_GRID <= 0 | PROP_SIDE_BIAS_GUARD_SCALE_GRID > 1)) {
    errors <- c(errors, "PROP_SIDE_BIAS_GUARD_SCALE_GRID must be a numeric vector in (0,1].")
  }
  if (!is.logical(BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED) || length(BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED) != 1) {
    errors <- c(errors, sprintf("BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED=%s is invalid. Must be TRUE/FALSE.", BACKTEST_AUTO_BACKFILL_ON_LOW_RESOLVED))
  }
  if (!is.numeric(BACKTEST_AUTO_BACKFILL_LOOKBACK_DAYS) || BACKTEST_AUTO_BACKFILL_LOOKBACK_DAYS < 1) {
    errors <- c(errors, sprintf("BACKTEST_AUTO_BACKFILL_LOOKBACK_DAYS=%s is invalid. Must be >= 1.", BACKTEST_AUTO_BACKFILL_LOOKBACK_DAYS))
  }
  if (!is.numeric(BACKTEST_AUTO_BACKFILL_MAX_DATES) || BACKTEST_AUTO_BACKFILL_MAX_DATES < 1) {
    errors <- c(errors, sprintf("BACKTEST_AUTO_BACKFILL_MAX_DATES=%s is invalid. Must be >= 1.", BACKTEST_AUTO_BACKFILL_MAX_DATES))
  }
  if (!is.numeric(BACKTEST_AUTO_BACKFILL_SIMS) || BACKTEST_AUTO_BACKFILL_SIMS < 100) {
    errors <- c(errors, sprintf("BACKTEST_AUTO_BACKFILL_SIMS=%s is invalid. Must be >= 100.", BACKTEST_AUTO_BACKFILL_SIMS))
  }
  if (!is.character(BACKTEST_BACKFILL_LOG_FILE) || length(BACKTEST_BACKFILL_LOG_FILE) != 1 || !nzchar(BACKTEST_BACKFILL_LOG_FILE)) {
    errors <- c(errors, "BACKTEST_BACKFILL_LOG_FILE must be a single non-empty string.")
  }
  if (!is.character(BACKTEST_PUSH_POLICY) || length(BACKTEST_PUSH_POLICY) != 1 ||
      !tolower(BACKTEST_PUSH_POLICY) %in% c("exclude", "half", "under")) {
    errors <- c(errors, sprintf("BACKTEST_PUSH_POLICY='%s' is invalid. Must be exclude/half/under.", BACKTEST_PUSH_POLICY))
  }
  if (!is.numeric(BACKTEST_INTEGRITY_SAMPLE_N) || BACKTEST_INTEGRITY_SAMPLE_N < 1) {
    errors <- c(errors, sprintf("BACKTEST_INTEGRITY_SAMPLE_N=%s is invalid. Must be >= 1.", BACKTEST_INTEGRITY_SAMPLE_N))
  }
  if (!is.character(BACKTEST_INTEGRITY_LOG_FILE) || length(BACKTEST_INTEGRITY_LOG_FILE) != 1 || !nzchar(BACKTEST_INTEGRITY_LOG_FILE)) {
    errors <- c(errors, "BACKTEST_INTEGRITY_LOG_FILE must be a single non-empty string.")
  }
  if (!is.logical(LIVE_PROP_LOG_ENABLE) || length(LIVE_PROP_LOG_ENABLE) != 1) {
    errors <- c(errors, "LIVE_PROP_LOG_ENABLE must be TRUE/FALSE.")
  }
  if (!is.character(LIVE_PROP_LOG_DIR) || !nzchar(LIVE_PROP_LOG_DIR)) {
    errors <- c(errors, "LIVE_PROP_LOG_DIR must be a non-empty string.")
  }
  if (exists("LIVE_PROP_LOG_RETENTION_DAYS") &&
      (!is.numeric(LIVE_PROP_LOG_RETENTION_DAYS) || length(LIVE_PROP_LOG_RETENTION_DAYS) != 1 ||
       LIVE_PROP_LOG_RETENTION_DAYS < 1 || LIVE_PROP_LOG_RETENTION_DAYS > 365)) {
    errors <- c(errors, "LIVE_PROP_LOG_RETENTION_DAYS must be a single number between 1 and 365.")
  }
  if (!is.logical(SHRINKAGE_USE_BENCHMARK_BOOK) || length(SHRINKAGE_USE_BENCHMARK_BOOK) != 1) {
    errors <- c(errors, sprintf("SHRINKAGE_USE_BENCHMARK_BOOK=%s is invalid. Must be TRUE/FALSE.", SHRINKAGE_USE_BENCHMARK_BOOK))
  }
  if (!is.character(SHRINKAGE_BENCHMARK_BOOK) || length(SHRINKAGE_BENCHMARK_BOOK) != 1 || !nzchar(SHRINKAGE_BENCHMARK_BOOK)) {
    errors <- c(errors, "SHRINKAGE_BENCHMARK_BOOK must be a single non-empty string.")
  }
  if (!is.character(BACKTEST_BENCHMARK_BOOK) || length(BACKTEST_BENCHMARK_BOOK) != 1 || !nzchar(BACKTEST_BENCHMARK_BOOK)) {
    errors <- c(errors, "BACKTEST_BENCHMARK_BOOK must be a single non-empty string.")
  }
  if (!is.logical(BACKTEST_REQUIRE_BENCHMARK_BOOK) || length(BACKTEST_REQUIRE_BENCHMARK_BOOK) != 1) {
    errors <- c(errors, sprintf("BACKTEST_REQUIRE_BENCHMARK_BOOK=%s is invalid. Must be TRUE/FALSE.", BACKTEST_REQUIRE_BENCHMARK_BOOK))
  }
  if (!is.numeric(DEFAULT_RUN_DATE_CUTOFF_HOUR) ||
      DEFAULT_RUN_DATE_CUTOFF_HOUR < 0 || DEFAULT_RUN_DATE_CUTOFF_HOUR > 23) {
    errors <- c(errors, sprintf("DEFAULT_RUN_DATE_CUTOFF_HOUR=%s is invalid. Must be integer 0-23.", DEFAULT_RUN_DATE_CUTOFF_HOUR))
  }
  if (!is.numeric(NEXT_GAME_LOOKAHEAD_DAYS) || NEXT_GAME_LOOKAHEAD_DAYS < 1) {
    errors <- c(errors, sprintf("NEXT_GAME_LOOKAHEAD_DAYS=%s is invalid. Must be >= 1.", NEXT_GAME_LOOKAHEAD_DAYS))
  }
  if (!CALIBRATION_METHOD %in% c("iso", "spline", "platt", "beta", "ensemble")) {
    errors <- c(errors, sprintf("CALIBRATION_METHOD='%s' is invalid.", CALIBRATION_METHOD))
  }
  if (!INJURY_MODE %in% c("sleeper", "hoopr", "manual", "off")) {
    errors <- c(errors, sprintf(
      "INJURY_MODE='%s' is invalid. Must be sleeper/hoopr/manual/off.",
      INJURY_MODE))
  }
  if (!is.character(TIMEZONE) || !nzchar(TIMEZONE) ||
      !TIMEZONE %in% OlsonNames()) {
    errors <- c(errors, sprintf(
      "TIMEZONE='%s' is invalid. Must be a valid OlsonNames() entry.",
      TIMEZONE))
  }
  if (!is.numeric(ALWAYS_ON_INJURY_REFRESH_MINUTES) ||
      ALWAYS_ON_INJURY_REFRESH_MINUTES < 1) {
    errors <- c(errors,
      "ALWAYS_ON_INJURY_REFRESH_MINUTES must be >= 1.")
  }
  if (!is.numeric(MAX_LKG_AGE_SECONDS) || MAX_LKG_AGE_SECONDS < 60) {
    errors <- c(errors,
      sprintf("MAX_LKG_AGE_SECONDS=%s is invalid. Must be numeric >= 60.", MAX_LKG_AGE_SECONDS))
  }
  if (CALIBRATION_METHOD == "ensemble" && !file.exists(ENSEMBLE_CALIBRATION_FILE)) {
    warnings <- c(warnings, sprintf("ENSEMBLE_CALIBRATION_FILE '%s' not found. Calibration will be identity.",
                                    ENSEMBLE_CALIBRATION_FILE))
  }
  if (exists("SLOPE_RECAL_ENABLE") && !is.logical(SLOPE_RECAL_ENABLE)) {
    errors <- c(errors, "SLOPE_RECAL_ENABLE must be TRUE/FALSE.")
  }
  if (exists("SLOPE_RECAL_DAMPING")) {
    if (!is.numeric(SLOPE_RECAL_DAMPING) || SLOPE_RECAL_DAMPING < 0 || SLOPE_RECAL_DAMPING > 1) {
      errors <- c(errors, sprintf("SLOPE_RECAL_DAMPING=%s is invalid. Must be in [0,1].", SLOPE_RECAL_DAMPING))
    }
  }
  if (exists("SLOPE_RECAL_PARAMS") && is.list(SLOPE_RECAL_PARAMS)) {
    for (.sr_stat in names(SLOPE_RECAL_PARAMS)) {
      .sr_p <- SLOPE_RECAL_PARAMS[[.sr_stat]]
      if (!is.list(.sr_p) || !all(c("slope", "intercept") %in% names(.sr_p))) {
        errors <- c(errors, sprintf("SLOPE_RECAL_PARAMS$%s must have 'slope' and 'intercept'.", .sr_stat))
      }
    }
  }
  ## --- Simulation parameter validation (Sprint 15) ---
  if (!is.numeric(TEAM_TOTAL_SD) || TEAM_TOTAL_SD < 3.0 || TEAM_TOTAL_SD > 25.0) {
    errors <- c(errors, sprintf("TEAM_TOTAL_SD=%s is invalid. Must be in [3.0, 25.0].", TEAM_TOTAL_SD))
  }
  if (!is.numeric(TEAM_TOTAL_DISCREPANCY_THRESHOLD) || TEAM_TOTAL_DISCREPANCY_THRESHOLD <= 0) {
    errors <- c(errors, sprintf("TEAM_TOTAL_DISCREPANCY_THRESHOLD=%s is invalid. Must be > 0.", TEAM_TOTAL_DISCREPANCY_THRESHOLD))
  }
  if (!is.numeric(MARKET_ANCHOR_DEFAULT_MINUTES) || MARKET_ANCHOR_DEFAULT_MINUTES < 20 || MARKET_ANCHOR_DEFAULT_MINUTES > 42) {
    errors <- c(errors, sprintf("MARKET_ANCHOR_DEFAULT_MINUTES=%s is invalid. Must be in [20, 42].", MARKET_ANCHOR_DEFAULT_MINUTES))
  }
  if (!is.numeric(MARKET_ANCHOR_THETA_MULT_PTS) || MARKET_ANCHOR_THETA_MULT_PTS <= 0) {
    errors <- c(errors, sprintf("MARKET_ANCHOR_THETA_MULT_PTS=%s is invalid. Must be > 0.", MARKET_ANCHOR_THETA_MULT_PTS))
  }
  if (!is.numeric(MARKET_ANCHOR_THETA_MULT_REB) || MARKET_ANCHOR_THETA_MULT_REB <= 0) {
    errors <- c(errors, sprintf("MARKET_ANCHOR_THETA_MULT_REB=%s is invalid. Must be > 0.", MARKET_ANCHOR_THETA_MULT_REB))
  }
  if (!is.numeric(MARKET_ANCHOR_THETA_MULT_AST) || MARKET_ANCHOR_THETA_MULT_AST <= 0) {
    errors <- c(errors, sprintf("MARKET_ANCHOR_THETA_MULT_AST=%s is invalid. Must be > 0.", MARKET_ANCHOR_THETA_MULT_AST))
  }
  if (exists("GAME_PACE_SD") && (!is.numeric(GAME_PACE_SD) || GAME_PACE_SD < 0.005 || GAME_PACE_SD > 0.10)) {
    errors <- c(errors, sprintf("GAME_PACE_SD=%s is invalid. Must be in [0.005, 0.10].", GAME_PACE_SD))
  }
  if (exists("DEFAULT_CORR_PTS_REB") && (!is.numeric(DEFAULT_CORR_PTS_REB) || abs(DEFAULT_CORR_PTS_REB) > 1)) {
    errors <- c(errors, sprintf("DEFAULT_CORR_PTS_REB=%s is invalid. Must be in [-1, 1].", DEFAULT_CORR_PTS_REB))
  }
  if (exists("DEFAULT_CORR_PTS_AST") && (!is.numeric(DEFAULT_CORR_PTS_AST) || abs(DEFAULT_CORR_PTS_AST) > 1)) {
    errors <- c(errors, sprintf("DEFAULT_CORR_PTS_AST=%s is invalid. Must be in [-1, 1].", DEFAULT_CORR_PTS_AST))
  }
  if (exists("DEFAULT_CORR_REB_AST") && (!is.numeric(DEFAULT_CORR_REB_AST) || abs(DEFAULT_CORR_REB_AST) > 1)) {
    errors <- c(errors, sprintf("DEFAULT_CORR_REB_AST=%s is invalid. Must be in [-1, 1].", DEFAULT_CORR_REB_AST))
  }
  ## Sprint 16: theta estimation config validation
  if (exists("THETA_ESTIMATION_METHOD") && !tolower(trimws(THETA_ESTIMATION_METHOD)) %in% c("mle", "mom")) {
    errors <- c(errors, sprintf("THETA_ESTIMATION_METHOD='%s' is invalid. Must be 'mle' or 'mom'.", THETA_ESTIMATION_METHOD))
  }
  if (exists("EB_THETA_PSEUDOCOUNT") && (!is.numeric(EB_THETA_PSEUDOCOUNT) || EB_THETA_PSEUDOCOUNT < 0)) {
    errors <- c(errors, sprintf("EB_THETA_PSEUDOCOUNT=%s is invalid. Must be numeric >= 0.", EB_THETA_PSEUDOCOUNT))
  }
  if (exists("SLOPE_RECAL_MAX_MEAN_SHIFT") && (!is.numeric(SLOPE_RECAL_MAX_MEAN_SHIFT) || SLOPE_RECAL_MAX_MEAN_SHIFT <= 0)) {
    errors <- c(errors, sprintf("SLOPE_RECAL_MAX_MEAN_SHIFT=%s is invalid. Must be numeric > 0.", SLOPE_RECAL_MAX_MEAN_SHIFT))
  }
  ## Sprint 18: mu market shrinkage validation
  if (exists("MU_MARKET_SHRINKAGE") && (!is.numeric(MU_MARKET_SHRINKAGE) || MU_MARKET_SHRINKAGE < 0 || MU_MARKET_SHRINKAGE > 1)) {
    errors <- c(errors, sprintf("MU_MARKET_SHRINKAGE=%s is invalid. Must be in [0,1].", MU_MARKET_SHRINKAGE))
  }
  if (exists("MU_MARKET_SHRINKAGE_BY_STAT") && is.list(MU_MARKET_SHRINKAGE_BY_STAT)) {
    for (.ms_stat in names(MU_MARKET_SHRINKAGE_BY_STAT)) {
      .ms_val <- MU_MARKET_SHRINKAGE_BY_STAT[[.ms_stat]]
      if (!is.numeric(.ms_val) || .ms_val < 0 || .ms_val > 1) {
        errors <- c(errors, sprintf("MU_MARKET_SHRINKAGE_BY_STAT$%s=%s is invalid. Must be in [0,1].", .ms_stat, .ms_val))
      }
    }
  }
  if (exists("MU_MARKET_SHRINKAGE_MIN_N_GAMES") && (!is.numeric(MU_MARKET_SHRINKAGE_MIN_N_GAMES) || MU_MARKET_SHRINKAGE_MIN_N_GAMES < 1)) {
    errors <- c(errors, sprintf("MU_MARKET_SHRINKAGE_MIN_N_GAMES=%s is invalid. Must be >= 1.", MU_MARKET_SHRINKAGE_MIN_N_GAMES))
  }
  ## Sprint 18: theta bounds validation
  if (exists("THETA_FLOOR_MULT") && is.list(THETA_FLOOR_MULT)) {
    for (.tf_stat in names(THETA_FLOOR_MULT)) {
      if (!is.numeric(THETA_FLOOR_MULT[[.tf_stat]]) || THETA_FLOOR_MULT[[.tf_stat]] <= 0) {
        errors <- c(errors, sprintf("THETA_FLOOR_MULT$%s=%s is invalid. Must be > 0.", .tf_stat, THETA_FLOOR_MULT[[.tf_stat]]))
      }
    }
  }
  if (exists("THETA_CEILING_MULT") && is.list(THETA_CEILING_MULT)) {
    for (.tc_stat in names(THETA_CEILING_MULT)) {
      if (!is.numeric(THETA_CEILING_MULT[[.tc_stat]]) || THETA_CEILING_MULT[[.tc_stat]] <= 0) {
        errors <- c(errors, sprintf("THETA_CEILING_MULT$%s=%s is invalid. Must be > 0.", .tc_stat, THETA_CEILING_MULT[[.tc_stat]]))
      }
    }
  }
  ## Sprint 18: skew governance validation
  if (exists("SKEW_GOVERNANCE_ENABLE") && !is.logical(SKEW_GOVERNANCE_ENABLE)) {
    errors <- c(errors, "SKEW_GOVERNANCE_ENABLE must be TRUE/FALSE.")
  }
  if (exists("SKEW_MAX_OVER_UNDER_RATIO") && (!is.numeric(SKEW_MAX_OVER_UNDER_RATIO) || SKEW_MAX_OVER_UNDER_RATIO <= 1)) {
    errors <- c(errors, sprintf("SKEW_MAX_OVER_UNDER_RATIO=%s is invalid. Must be > 1.", SKEW_MAX_OVER_UNDER_RATIO))
  }
  if (exists("SKEW_MIN_PROPS_FOR_GATE") && (!is.numeric(SKEW_MIN_PROPS_FOR_GATE) || SKEW_MIN_PROPS_FOR_GATE < 1)) {
    errors <- c(errors, sprintf("SKEW_MIN_PROPS_FOR_GATE=%s is invalid. Must be >= 1.", SKEW_MIN_PROPS_FOR_GATE))
  }
  if (exists("SKEW_MAX_MEAN_PROB_DEVIATION") && (!is.numeric(SKEW_MAX_MEAN_PROB_DEVIATION) || SKEW_MAX_MEAN_PROB_DEVIATION <= 0 || SKEW_MAX_MEAN_PROB_DEVIATION > 0.20)) {
    errors <- c(errors, sprintf("SKEW_MAX_MEAN_PROB_DEVIATION=%s is invalid. Must be in (0, 0.20].", SKEW_MAX_MEAN_PROB_DEVIATION))
  }

  ## Sprint 19: Validate new config parameters
  if (exists("B2B_RATE_MULTIPLIER_BY_STAT") && is.list(B2B_RATE_MULTIPLIER_BY_STAT)) {
    for (.stat in c("points", "rebounds", "assists")) {
      .v <- B2B_RATE_MULTIPLIER_BY_STAT[[.stat]]
      if (!is.null(.v) && (!is.numeric(.v) || .v < 0.80 || .v > 1.00)) {
        errors <- c(errors, sprintf("B2B_RATE_MULTIPLIER_BY_STAT$%s=%s is invalid. Must be in [0.80, 1.00].", .stat, .v))
      }
    }
  }
  if (exists("REST_DAYS_BONUS_THRESHOLD") && (!is.numeric(REST_DAYS_BONUS_THRESHOLD) || REST_DAYS_BONUS_THRESHOLD < 2)) {
    errors <- c(errors, sprintf("REST_DAYS_BONUS_THRESHOLD=%s is invalid. Must be >= 2.", REST_DAYS_BONUS_THRESHOLD))
  }
  if (exists("REST_DAYS_BONUS_MULTIPLIER") && (!is.numeric(REST_DAYS_BONUS_MULTIPLIER) || REST_DAYS_BONUS_MULTIPLIER < 1.0 || REST_DAYS_BONUS_MULTIPLIER > 1.10)) {
    errors <- c(errors, sprintf("REST_DAYS_BONUS_MULTIPLIER=%s is invalid. Must be in [1.0, 1.10].", REST_DAYS_BONUS_MULTIPLIER))
  }
  if (exists("USE_HOME_AWAY_RATE_SPLIT") && !is.logical(USE_HOME_AWAY_RATE_SPLIT)) {
    errors <- c(errors, "USE_HOME_AWAY_RATE_SPLIT must be TRUE/FALSE.")
  }
  if (exists("HOME_AWAY_MIN_GAMES_PER_SPLIT") && (!is.numeric(HOME_AWAY_MIN_GAMES_PER_SPLIT) || HOME_AWAY_MIN_GAMES_PER_SPLIT < 3)) {
    errors <- c(errors, sprintf("HOME_AWAY_MIN_GAMES_PER_SPLIT=%s is invalid. Must be >= 3.", HOME_AWAY_MIN_GAMES_PER_SPLIT))
  }
  if (exists("HOME_AWAY_SHRINK_TOWARD_OVERALL") && (!is.numeric(HOME_AWAY_SHRINK_TOWARD_OVERALL) || HOME_AWAY_SHRINK_TOWARD_OVERALL < 0 || HOME_AWAY_SHRINK_TOWARD_OVERALL > 1)) {
    errors <- c(errors, sprintf("HOME_AWAY_SHRINK_TOWARD_OVERALL=%s is invalid. Must be in [0, 1].", HOME_AWAY_SHRINK_TOWARD_OVERALL))
  }
  if (exists("OPP_ADJ_SHRINKAGE_N") && (!is.numeric(OPP_ADJ_SHRINKAGE_N) || OPP_ADJ_SHRINKAGE_N < 5)) {
    errors <- c(errors, sprintf("OPP_ADJ_SHRINKAGE_N=%s is invalid. Must be >= 5.", OPP_ADJ_SHRINKAGE_N))
  }

  if (!nzchar(ODDS_API_KEY)) {
    infos <- c(infos,
      "ODDS_API_KEY not set. Set via .env file or ODDS_API_KEY env var.",
      "Sign up free at https://the-odds-api.com (500 requests/month)")
  }

  if (length(infos) > 0) {
    for (i in infos) message("CONFIG INFO: ", i)
  }
  if (length(warnings) > 0) {
    for (w in warnings) warning(w, call. = FALSE)
  }
  if (length(errors) > 0) {
    for (e in errors) message("CONFIG ERROR: ", e)
    stop("Configuration validation failed. Fix errors above.", call. = FALSE)
  }
  invisible(TRUE)
}

.validate_config()

## =============================================================================
## CONFIG SUMMARY (interactive only)
## =============================================================================

if (interactive() || getOption("nba_sim.show_config", default = FALSE)) {
  cat("\n")
  cat("=== NBA PLAYER PROP SIMULATION - CONFIG ===\n")
  cat(sprintf("  Seed:            %d\n", SEED))
  cat(sprintf("  Simulations:     %s\n", format(SIMULATION_COUNT, big.mark = ",")))
  cat(sprintf("  Prop types:      %s\n", paste(PROP_TYPES, collapse = ", ")))
  cat(sprintf("  Calibration:     %s\n", CALIBRATION_METHOD))
  cat(sprintf("  Shrinkage:       %.0f%% market weight\n", SHRINKAGE * 100))
  cat(sprintf("  Kelly fraction:  1/%d\n", round(1 / KELLY_FRACTION)))
  cat(sprintf("  Max stake:       %.1f%%\n", MAX_STAKE * 100))
  cat(sprintf("  Injury mode:     %s\n", INJURY_MODE))
  cat(sprintf("  Min minutes:     %d\n", MIN_PROJECTED_MINUTES))
  cat(sprintf("  Require logs:    %s\n", ifelse(REQUIRE_HISTORICAL_LOGS, "TRUE", "FALSE")))
  cat(sprintf("  Publish gate:    %s\n", ifelse(PUBLISH_REQUIRE_COMPLETE_DATA, "TRUE", "FALSE")))
  cat(sprintf("  Live hide final: %s\n", ifelse(LIVE_HIDE_FINISHED_GAMES, "TRUE", "FALSE")))
  cat(sprintf("  Watch poll sec:  %d\n", WATCH_POLL_SECONDS_DEFAULT))
  cat(sprintf("  Live refresh sec:%d\n", as.integer(LIVE_REFRESH_SECONDS)))
  cat(sprintf("  Live sims:       %s\n", format(as.integer(LIVE_SIMULATION_COUNT), big.mark = ",")))
  cat(sprintf("  Live force ref.: %s\n", ifelse(isTRUE(LIVE_LOOP_FORCE_REFRESH), "TRUE", "FALSE")))
  cat(sprintf("  Pregame repricer:%s\n", ifelse(isTRUE(PREGAME_TWO_STAGE_LINE_REFRESH), "TRUE", "FALSE")))
  cat(sprintf("  Pregame timing:  %s\n", ifelse(isTRUE(PREGAME_RUNTIME_TIMING_TABLE_ENABLE), "TRUE", "FALSE")))
  cat(sprintf("  Compat checks:   %s\n", ifelse(isTRUE(COMPATIBILITY_CHECKS_ENABLE), "TRUE", "FALSE")))
  cat(sprintf("  Compat lookback: %d days\n", as.integer(COMPATIBILITY_LOOKBACK_DAYS)))
  cat(sprintf("  Compat z-bands:  warn=%.2f severe=%.2f\n", as.numeric(COMPATIBILITY_WARN_Z), as.numeric(COMPATIBILITY_SEVERE_Z)))
  cat(sprintf("  Live decouple:   %s\n", ifelse(isTRUE(LIVE_POLICY_DECOUPLE_DOMAINS), "TRUE", "FALSE")))
  cat(sprintf("  Live bt meta:    %s\n", ifelse(isTRUE(LIVE_POLICY_USE_LATEST_BACKTEST_META), "TRUE", "FALSE")))
  cat(sprintf("  Slow tests:      %s\n", ifelse(isTRUE(RUN_SLOW_TESTS), "TRUE", "FALSE")))
  cat("============================================\n\n")
}
