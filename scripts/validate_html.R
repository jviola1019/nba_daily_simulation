## Validate HTML output quality
options(nba_sim.show_config = FALSE)
html <- readLines("output/nba_latest.html", warn = FALSE)
full <- paste(html, collapse = "\n")

## Check for ID leaks
id_patterns <- c(
  "game_id", "player_id", "event_id",
  "[0-9a-f]{32}",  # 32-char hex IDs
  "ply_[0-9]"      # player ID pattern
)
cat("=== ID Leak Check ===\n")
for (pat in id_patterns) {
  matches <- grep(pat, html, value = TRUE)
  ## Filter out script/style/meta — only check visible content
  visible <- matches[!grepl("^\\s*<(script|style|meta|link)", matches)]
  if (length(visible) > 0) {
    cat("WARNING: Found", length(visible), "lines matching", pat, "\n")
    cat("  First:", substr(visible[1], 1, 120), "\n")
  } else {
    cat("OK:", pat, "- no leaks\n")
  }
}

## Check for player names (should exist)
cat("\n=== Content Check ===\n")
player_patterns <- c("Victor Wembanyama", "De'Aaron Fox", "Jalen Green",
                      "Domantas Sabonis", "Ja Morant")
found <- 0
for (p in player_patterns) {
  if (grepl(p, full, fixed = TRUE)) {
    found <- found + 1
  }
}
cat("Known player names found:", found, "/", length(player_patterns), "\n")

## Check for team abbreviations
team_patterns <- c("SAS", "DET", "SAC", "MEM", "UTA", "HOU")
team_found <- 0
for (t in team_patterns) {
  if (grepl(t, full, fixed = TRUE)) team_found <- team_found + 1
}
cat("Team abbreviations found:", team_found, "/", length(team_patterns), "\n")

## Check for key sections
sections <- c("Positive EV", "State A", "Backtest", "Coverage", "Player Props")
for (s in sections) {
  if (grepl(s, full, ignore.case = TRUE)) {
    cat("Section present:", s, "\n")
  } else {
    cat("MISSING section:", s, "\n")
  }
}

## Check for reasonable probabilities
prob_matches <- regmatches(full, gregexpr("\\b0\\.[0-9]{2,4}\\b", full))[[1]]
if (length(prob_matches) > 0) {
  probs <- as.numeric(prob_matches)
  probs <- probs[!is.na(probs) & probs > 0.05 & probs < 0.95]
  cat("\nProbability values found:", length(probs), "\n")
  if (length(probs) > 0) {
    cat("Range:", min(probs), "to", max(probs), "\n")
    cat("Mean:", mean(probs), "\n")
  }
}

## Check file size
cat("\nHTML file size:", file.size("output/nba_latest.html"), "bytes\n")
cat("Line count:", length(html), "\n")
