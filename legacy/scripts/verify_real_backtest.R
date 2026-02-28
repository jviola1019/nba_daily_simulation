## Verify backtest is 100% real data
options(nba_sim.show_config = FALSE)
bt <- read.csv("backtest/results/walk_forward_2026-01-04_2026-02-22.csv", stringsAsFactors = FALSE)
cat("Backtest rows:", nrow(bt), "\n")
cat("Resolved:", sum(!is.na(bt$actual_over)), "\n")
cat("Date range:", min(bt$game_date), "to", max(bt$game_date), "\n\n")

cat("Source distribution:\n")
print(table(bt$source, useNA = "always"))

synth_n <- sum(grepl("synth", tolower(bt$source)), na.rm = TRUE)
cat("\nSynthetic rows:", synth_n, "\n")
cat("Status:", if (synth_n == 0) "CLEAN - 100% REAL DATA" else "CONTAMINATED", "\n")
