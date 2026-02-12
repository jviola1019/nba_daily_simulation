# NBA Player Prop Prediction Model

A production-ready Monte Carlo simulation engine for NBA player prop
betting analysis. Uses Gaussian copula + negative binomial distributions
with market-anchored shrinkage to identify positive expected value props.

**Version**: 3.0.0
**R Version Required**: 4.0.0+ (tested on 4.5.1)
**Status**: Production-Ready

---

## Documentation

- **[README.md](README.md)** - This file: project overview, architecture, quick start
- **[config.R](config.R)** - All tunable parameters with inline documentation

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                     USER INTERFACE                               │
│  run_day.R (Entry) │ config.R (Params) │ HTML Report            │
└───────────────────────────────┬─────────────────────────────────┘
                                │
┌───────────────────────────────▼─────────────────────────────────┐
│                   DATA INGESTION                                 │
│  R/prop_odds_api.R: The Odds API (event-level endpoints)         │
│  • theodds_list_events()   (FREE — no quota cost)                │
│  • theodds_event_props()   (1 call per game)                     │
│  • Fallback: DraftKings scraping → CSV import                    │
│  Schedule: Odds API events → hoopR → cache                      │
│  Injuries: Sleeper API → cache                                   │
└───────────────────────────────┬─────────────────────────────────┘
                                │
┌───────────────────────────────▼─────────────────────────────────┐
│                   SIMULATION ENGINE                              │
│  NBAsimulation.R: Monte Carlo + Gaussian copula                  │
│  • simulate_game_nb()         • calc_player_rates()              │
│  • build_market_anchored_rates() (no-hoopR fallback)             │
│  • score_games_today()        • safe_load_*() fallbacks          │
└───────────────────────────────┬─────────────────────────────────┘
                                │
┌───────────────────────────────▼─────────────────────────────────┐
│                   MARKET ANALYSIS                                │
│  NBAmarket.R: Market comparison + Kelly staking                  │
│  • build_player_prop_table()   (uses pre-blended probs)          │
│  • shrink_probability_toward_market() (60% market weight)        │
│  • conservative_kelly_stake() (1/8 Kelly)                        │
│  • generate_prop_report() (tabbed HTML)                          │
└───────────────────────────────┬─────────────────────────────────┘
                                │
┌───────────────────────────────▼─────────────────────────────────┐
│                   VALIDATION & METRICS                           │
│  NBAmetrics.R: Brier score, log loss, calibration metrics        │
│  355 unit tests across 9 test files                              │
└─────────────────────────────────────────────────────────────────┘
```

**Key Statistical Methods:**
- **Stat Distribution**: Negative binomial (captures NBA overdispersion)
- **Correlation**: Gaussian copula (within-player PTS/REB/AST)
- **Market Devig**: Proportional normalization (removes ~4.76% vig)
- **Shrinkage**: 60% market weight (85% in market-anchored mode)
- **Staking**: 1/8 Kelly with 10% max edge cap, 2% max stake
- **Calibration**: Isotonic regression (framework supports Platt, spline, beta)
- **Minutes Model**: Injury-dependent uncertainty (SD varies by status)
- **Pace Factor**: Game-level multiplier induces cross-player correlation

---

## Quick Start

### Installation (2 minutes)

```bash
# Clone the repository
git clone <repo-url>
cd nba

# Install R dependencies
Rscript -e "install.packages(c('dplyr', 'tidyr', 'purrr', 'tibble',
  'lubridate', 'MASS', 'mvtnorm', 'Matrix', 'Hmisc', 'jsonlite',
  'httr', 'gt', 'testthat'))"
```

### API Key Setup

Create a `.env` file in the project root (gitignored):

```
ODDS_API_KEY=your_key_here
```

Sign up free at [The Odds API](https://the-odds-api.com) (500 requests/month).
Without an API key the system falls back to DraftKings scraping, then CSV import.

### Run Daily Analysis

```bash
# Run for today's games
Rscript run_day.R

# Or specify a date
Rscript run_day.R 2026-02-11
```

The script generates a tabbed HTML report in `output/YYYY-MM-DD/` with:
- **Game Summaries**: Per-game simulation results
- **Prop Tables**: Full prop comparison with model vs market probabilities
- **Positive-EV Recommendations**: Filtered positive expected value props
- **Kelly Stakes**: Conservative 1/8 Kelly stake sizing

---

## Operating Modes

The system works in three modes depending on available data:

| Mode | Data Sources | Quality | When Used |
|------|-------------|---------|-----------|
| **Full** | hoopR + Odds API + Sleeper | Best | hoopR installed, API key set |
| **Market-Anchored** | Odds API + Sleeper | Good | No hoopR, API key set (default) |
| **Offline** | CSV props + cached logs | Stale | No API key, no hoopR |

In **market-anchored mode**, player rates are derived from prop lines
(line ≈ NegBin mean) with 85% market shrinkage. This correctly defers
to market pricing when the model has no independent historical signal.

---

## How the Model Works

### Step 1: Collect Data

- **Prop Lines**: The Odds API event-level endpoints fetch player props
  from DraftKings, FanDuel, BetMGM, and Caesars. DraftKings is preferred.
  Events listing is free (no quota cost); props cost 1 API call per game.
- **Schedule**: Derived from Odds API events (no hoopR required).
- **Player Logs**: hoopR historical game logs (optional; enables
  data-driven rate estimation and per-player correlation matrices).
- **Injuries**: Sleeper API provides injury status and team assignments.

### Step 2: Estimate Player Rates

**With historical data** (full mode):
- Per-minute rates for PTS, REB, AST computed with exponential decay
  weighting (half-life = 10 games).
- Small-sample players shrunk toward league averages.
- Dispersion (theta) estimated via method of moments: `theta = mu^2 / (var - mu)`.
- Injury adjustments reduce projected minutes by availability factor.

**Without historical data** (market-anchored mode):
- Prop line ≈ NegBin mean for each stat.
- Dispersion uses empirically-calibrated multipliers:
  - Points: `theta = 0.56 * mu` (high overdispersion from shot variance)
  - Rebounds: `theta = 3.0 * mu` (near-Poisson, opportunity-driven)
  - Assists: `theta = 2.5 * mu` (moderate overdispersion)
- Default 33 projected minutes for all players.

### Step 3: Apply Situational Adjustments

- **Opponent Defense**: Defensive efficiency factors adjust expected rates
- **Home Court**: +1% scoring multiplier (`HOME_COURT_MULTIPLIER = 1.01`)
- **Back-to-Back**: -3% rate penalty (`B2B_RATE_MULTIPLIER = 0.97`)
- **Denver Altitude**: -2% for visiting teams

### Step 4: Run Monte Carlo Simulation

For each game (10,000 iterations per player):

1. Draw correlated uniforms via Gaussian copula (Spearman correlation
   matrix estimated from player history or league defaults).
2. Map uniforms to NegBin counts via inverse CDF (`qnbinom`).
3. Apply per-draw minutes scaling (injury-dependent SD + pace factor).
4. Compute PRA combo as sum of PTS + REB + AST per draw.
5. Calculate `P(over line)` as fraction of draws exceeding the line.

**Game-level pace factor** (SD = 0.08): A shared random multiplier
applied to all players in a game. This induces positive correlation
between teammates and opponents, reflecting game tempo variation.

### Step 5: Calibrate Probabilities

Raw simulation probabilities are calibrated using isotonic regression
(or Platt scaling / GAM splines). Without trained models, calibration
is identity (passthrough).

### Step 6: Devig and Blend with Market

1. **Devig market odds**: Proportional normalization removes bookmaker vig.
   For -110/-110, raw implied = 0.5238/0.5238 (sum 1.048); devigged =
   0.50/0.50 (sum 1.00).
2. **Blend**: `blended = (1 - shrinkage) * model + shrinkage * market`
   - Standard: 60% market weight
   - Market-anchored: 85% market weight (no independent signal)
3. **EV calculation**: `EV = blended_prob * decimal_odds - 1`
4. **Kelly staking**: `stake = min(kelly_fraction * edge / odds, max_stake)`

### Step 7: Generate Report

A single self-contained HTML report with tabbed interface (game summaries,
prop tables, positive-EV recommendations). All CSS/JS inlined for offline use.

---

## Configuration

Key parameters in `config.R`:

### Simulation
| Parameter | Default | Description |
|-----------|---------|-------------|
| `SIMULATION_COUNT` | 10,000 | Monte Carlo draws per player |
| `SEED` | 42 | Random seed for reproducibility |
| `FORM_HALFLIFE_GAMES` | 10 | Exponential decay half-life (games) |
| `MIN_GAMES_FOR_PLAYER` | 15 | Min games before per-player estimation |
| `MIN_PROJECTED_MINUTES` | 8 | Min minutes for inclusion |

### Market Integration
| Parameter | Default | Description |
|-----------|---------|-------------|
| `SHRINKAGE` | 0.60 | Market weight in blended probability |
| `SHRINKAGE_MARKET_ANCHORED` | 0.85 | Market weight when no historical data |
| `KELLY_FRACTION` | 0.125 | Fraction of Kelly criterion (1/8) |
| `MAX_EDGE` | 0.10 | Maximum believable edge cap |
| `MAX_STAKE` | 0.02 | Maximum stake per prop (2% bankroll) |
| `VIG` | 0.10 | Standard sportsbook vig (10%) |

### Odds API
| Parameter | Default | Description |
|-----------|---------|-------------|
| `ODDS_API_KEY` | (from .env) | The Odds API key |
| `ODDS_PROVIDER` | "theodds" | Provider selector |
| `ODDS_CACHE_TTL_MINUTES` | 5 | Per-event cache TTL |
| `ODDS_API_BOOKMAKERS` | DK, FD, BetMGM, Caesars | Preferred bookmakers |

### NegBin Dispersion (Market-Anchored)
| Parameter | Default | Description |
|-----------|---------|-------------|
| `MARKET_ANCHOR_THETA_MULT_PTS` | 0.56 | Points: high overdispersion |
| `MARKET_ANCHOR_THETA_MULT_REB` | 3.0 | Rebounds: near-Poisson |
| `MARKET_ANCHOR_THETA_MULT_AST` | 2.5 | Assists: moderate overdispersion |

### Calibration
| Parameter | Default | Description |
|-----------|---------|-------------|
| `CALIBRATION_METHOD` | "iso" | Method: iso, spline, platt, beta, ensemble |

### Injuries
| Parameter | Default | Description |
|-----------|---------|-------------|
| `INJURY_MODE` | "sleeper" | Source: sleeper, hoopr, manual, off |
| `MINUTES_SD_HEALTHY` | 3.0 | Minutes SD for healthy players |
| `MINUTES_SD_QUESTIONABLE` | 6.0 | Minutes SD for questionable players |

---

## Statistical Methodology

### Negative Binomial Distribution

NBA stat counts exhibit overdispersion (variance > mean). The negative
binomial is parameterized as NB(mu, theta) where:
- `mu` = expected count (mean)
- `theta` = dispersion (higher = more Poisson-like)
- `variance = mu + mu^2 / theta`

Empirical NBA overdispersion ratios (2018-2025):
- **Points**: variance/mean ≈ 2.8 (shot attempts, hot/cold shooting)
- **Rebounds**: variance/mean ≈ 1.33 (opportunity-driven, lower variance)
- **Assists**: variance/mean ≈ 1.40 (moderate variance)

### Gaussian Copula

The copula preserves marginal NegBin distributions while introducing
cross-stat correlation. Steps:
1. Draw `Z ~ MVN(0, Sigma)` where `Sigma` is the Spearman correlation matrix
2. Transform to uniforms: `U = Phi(Z)`
3. Map to counts: `X_j = qnbinom(U_j, mu=mu_j, size=theta_j)`

This correctly models that a player who scores more points tends to also
have more rebounds and assists (positive within-player correlation).

### Market Devigging

Bookmaker odds include vig (~4.76% for standard -110/-110 lines). Before
blending with model probabilities, market odds are devigged via
proportional normalization:

```
p_fair_over  = p_raw_over  / (p_raw_over + p_raw_under)
p_fair_under = p_raw_under / (p_raw_over + p_raw_under)
```

This ensures market probabilities sum to 1.0, preventing phantom edge
from vig leaking into the blended probability.

### Shrinkage

The blended probability combines model and market:

```
blended = (1 - w) * model_prob + w * market_prob
```

Where `w = SHRINKAGE` (0.60) or `w = SHRINKAGE_MARKET_ANCHORED` (0.85)
when no historical player data is available.

### Kelly Criterion

Stake sizing uses fractional Kelly (1/8) with governance caps:

```
edge = blended_prob - breakeven_prob
kelly = edge / decimal_odds
stake = min(KELLY_FRACTION * kelly, MAX_STAKE)
```

Only applied when `edge > 0` and `edge <= MAX_EDGE`.

---

## Data Sources

### The Odds API (Primary)

- **Events endpoint** (`/v4/sports/basketball_nba/events`): Lists
  today's games with event IDs. **Free** — does not count against quota.
- **Event props endpoint** (`/v4/sports/.../events/{id}/odds`): Returns
  player props (points, rebounds, assists) per game. 1 API call per game.
- **Quota**: Free tier = 500 requests/month (~35 days at 14 games/day).
- **Bookmakers**: DraftKings (preferred), FanDuel, BetMGM, Caesars.

### hoopR (Optional)

- Historical player game logs for data-driven rate estimation.
- NBA schedule data.
- Install: `remotes::install_github("sportsdataverse/hoopR")`

### Sleeper API (Injuries)

- Player injury status (Active, Probable, Questionable, Doubtful, Out).
- Team assignments for player-to-game mapping.
- Cache TTL: 4 hours.

### Fallback Chain

```
Props:    The Odds API → DraftKings scraping → CSV import
Schedule: Odds API events → hoopR → stale cache → empty
Logs:     hoopR → stale cache → empty (market-anchored fallback)
Injuries: Sleeper API → stale cache → empty
```

---

## Complete File Inventory

### Entry Points
| File | Purpose |
|------|---------|
| `run_day.R` | **PRIMARY ENTRYPOINT** — daily prediction pipeline |
| `config.R` | All tunable parameters with inline documentation |
| `.env` | API keys (gitignored) |

### Core Engine
| File | Purpose |
|------|---------|
| `NBAsimulation.R` | Monte Carlo simulation engine: rates, copula, NegBin, scoring |
| `NBAmarket.R` | Market comparison, prop tables, HTML report generation |
| `NBAmetrics.R` | Brier score, log loss, EV, Kelly, shrinkage, edge classification |

### R Modules (`R/`)
| File | Purpose |
|------|---------|
| `R/nba_utils.R` | **CANONICAL** — odds conversion, clamping, devig, team mapping |
| `R/prop_odds_api.R` | The Odds API client: event listing, prop fetching, caching |
| `R/logging.R` | Structured logging (log_info, log_warn, log_error) |
| `R/data_validation.R` | Data quality tracking and schema validation |
| `R/feature_engineering.R` | Opponent adjustments, back-to-back detection |
| `R/minutes_model.R` | Minutes uncertainty model (injury-dependent SD) |

### Scripts
| File | Purpose |
|------|---------|
| `scripts/run_nightly.R` | Automated cron pipeline with monitoring alerts |

### Calibration (`calibration/`)
| File | Purpose |
|------|---------|
| `calibration/train_calibration.R` | Train calibration models from backtest data |
| `calibration/evaluate_calibration.R` | ECE, reliability diagrams, per-stat evaluation |
| `calibration/calibration_models/` | Trained model files (.rds) |

### Backtesting (`backtest/`)
| File | Purpose |
|------|---------|
| `backtest/walk_forward.R` | Walk-forward backtesting over date ranges |
| `backtest/results/` | Backtest output files |

### Test Suite (`tests/`)
| File | Tests | Purpose |
|------|-------|---------|
| `tests/testthat/setup.R` | — | Test infrastructure: sources all modules |
| `tests/testthat/test-simulation.R` | 28 | Simulation engine, copula, NegBin, devig |
| `tests/testthat/test-market.R` | 25 | Shrinkage, EV, Kelly, prop tables |
| `tests/testthat/test-utils.R` | 40 | Odds conversion, clamping, devig |
| `tests/testthat/test-prop-odds.R` | 57 | Odds API client, mock parsing, caching |
| `tests/testthat/test-data-validation.R` | 30 | Schema validation, freshness |
| `tests/testthat/test-calibration.R` | 15 | Calibration framework |
| `tests/testthat/test-feature-engineering.R` | 20 | Opponent adjustments |
| `tests/testthat/test-minutes-model.R` | 15 | Minutes uncertainty |
| `tests/testthat/test-integration.R` | 10 | End-to-end pipeline |
| `tests/fixtures/` | — | Mock JSON responses for API testing |

**Total: 355 tests, 0 failures**

### Generated Outputs (gitignored)
| Directory | Purpose |
|-----------|---------|
| `output/YYYY-MM-DD/` | HTML reports, full results RDS, session info |
| `artifacts/` | Audit artifacts (baseline report, props CSV) |
| `run_logs/` | Execution logs with timing and counts |
| `data/cache/` | API response cache, player logs, schedule |
| `data/snapshots/` | Simulation result snapshots |

---

## Testing

```bash
# Run full test suite
Rscript -e "testthat::test_dir('tests/testthat')"

# Run specific test file
Rscript -e "testthat::test_file('tests/testthat/test-simulation.R')"
```

---

## Troubleshooting

**Common issues:**

- **"ODDS_API_KEY not set"**: Create `.env` file with your key, or
  `set ODDS_API_KEY=your_key` in terminal.
- **"No schedule data available"**: Check API key is valid and NBA
  games are scheduled for the requested date.
- **"No players found for game"**: Team name mapping issue. Ensure
  `R/nba_utils.R` has the team in `.nba_team_abbrev`.
- **"could not find function 'year'"**: `install.packages("lubridate")`
- **"could not find function '%>%'"**: `install.packages("dplyr")`
- **hoopR not installed**: System works without it (market-anchored mode).
  Install with `remotes::install_github("sportsdataverse/hoopR")`.
- **Tests fail**: Ensure working directory is project root. Run
  `Rscript -e "testthat::test_dir('tests/testthat')"` from `nba/`.
- **Stale cache**: Delete `data/cache/` directory to force fresh API calls.

**Quota management:**
- Free tier: 500 API calls/month.
- Events listing: FREE (no cost).
- Props: 1 call per game. 14 games/day = 14 calls.
- Monthly budget: ~35 full days of coverage.
- Check remaining: response header `x-requests-remaining`.

---

## Requirements

- **R Version**: 4.0.0+ (tested on 4.5.1)
- **RAM**: 4 GB minimum (8 GB recommended for full historical mode)
- **Packages**: dplyr, tidyr, purrr, tibble, lubridate, MASS, mvtnorm,
  Matrix, Hmisc, jsonlite, httr, gt, testthat
- **Optional**: hoopR (historical data), remotes (for hoopR install)

---

## Disclaimer

This software is provided for research and informational purposes only.
Betting involves risk, and there is no guarantee of profit. Use at your
own discretion and always gamble responsibly.
