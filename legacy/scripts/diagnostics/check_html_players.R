## Check player names in HTML output
html <- paste(readLines("output/nba_latest.html", warn = FALSE), collapse = "\n")
## Look for common player name patterns in the output
names_to_check <- c("Sabonis", "Fox", "Morant", "Wembanyama", "Cunningham",
                     "Green", "Sengun", "Brooks", "Murray", "Ivey",
                     "Bane", "Jackson", "Fontecchio")
cat("Players in today's HTML output:\n")
for (nm in names_to_check) {
  if (grepl(nm, html, fixed = TRUE)) cat("  Found:", nm, "\n")
}
