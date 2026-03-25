---
name: run-day
description: Run NBA daily Monte Carlo simulation for today or a specific date (YYYY-MM-DD)
disable-model-invocation: true
---

# Run Day Simulation

Run the NBA Monte Carlo simulation pipeline.

## Usage
- `/run-day` — Run for today's active slate date
- `/run-day 2026-03-25` — Run for a specific date

## Steps
1. Parse the optional date argument (default: today's active slate)
2. Check no Rscript processes are already running: `tasklist | grep -i rscript`
3. Run from project root: `Rscript run_day.R [date]`
4. Wait for completion (typically 2-5 minutes)
5. Report: number of games, props analyzed, +EV count, publish state (A/B/C)
6. If State B or C: explain which QA gate failed and why
7. Show the output file path for the HTML report

## Important
- Do NOT run if Rscript processes are already running
- The pipeline auto-detects live games and excludes them from pregame analysis
- Active slate date follows America/Chicago timezone with rollover rules
- The HTML report auto-opens in the default browser on completion
