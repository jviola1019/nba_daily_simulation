# NBA Simulation - Runbook

## Daily Operation

```bash
# Auto-selects today's date (or yesterday if before 6 AM ET and games still active)
Rscript run_day.R

# Explicit date override
Rscript run_day.R 2026-02-19

# Watch mode: re-runs every 2 minutes for live games
Rscript run_day.R --watch --poll_seconds=120
```

## Output

Single file: `output/nba_latest.html` (overwritten each run)

## Configuration

Edit `config.R` for all tunable parameters. Key ones:

| Parameter | Default | Description |
|-----------|---------|-------------|
| SIMULATION_COUNT | 10000 | Monte Carlo draws per game |
| SHRINKAGE | 0.60 | Market weight in blending |
| KELLY_FRACTION | 0.125 | 1/8 Kelly (conservative) |
| UNIT_VALUE_USD | 25 | Dollar value per unit |
| BANKROLL_UNITS | 100 | Bankroll in units |

## API Keys

Create `.env` file in project root:
```
ODDS_API_KEY=your_key_here
```

## Testing

```bash
Rscript -e "testthat::test_dir('tests/testthat')"
```

## Troubleshooting

- **No events found**: Check Odds API key, check if games are scheduled
- **hoopR not installed**: Normal - market-anchored mode activates automatically
- **Validation fails**: Check `output/debug_last.rds` for diagnostics
- **Stale data**: Delete `data/cache/` to force refresh
