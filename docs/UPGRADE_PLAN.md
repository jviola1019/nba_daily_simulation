# NBA Simulation - Upgrade Plan

## Sprint 4: Professional Audit Fixes

### Completed
1. P0-1: Strip internal IDs from HTML display tables
2. P0-2: Fix blank team column via player_rates enrichment
3. P0-3: Human-readable column display name mapping
4. P1-1: ESPN scoreboard API for game-completion-based slate rollover
5. P1-4: `get_next_games_et()` for upcoming games in ET
6. P1-2: Freshness tracking from Odds API bookmaker timestamps
7. P2-1: Drop duplicate alias columns from display

### Future Sprints

**Sprint 5: Calibration & Backtesting**
- Train calibration models on historical data
- Walk-forward backtesting framework
- Dynamic shrinkage by season progression

**Sprint 6: Cloud Deployment**
- hoopR integration for historical rates
- Rate limit management for Odds API (500/month free tier)
- Automated nightly runs
- Web hosting for HTML output

**Sprint 7: Advanced Features**
- Same-game parlays (SGP) using copula correlations
- Live boxscore auto-fetch from NBA/ESPN APIs
- Injury news integration for real-time availability
