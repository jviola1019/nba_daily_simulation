## Test NBA CDN with different approaches
suppressPackageStartupMessages(library(httr))

ua <- user_agent("Mozilla/5.0 (compatible; NBASimBot/1.0)")

# Try with HTTP/1.1 config
cat("=== NBA CDN with config ===\n")
url <- "https://cdn.nba.com/static/json/liveData/scoreboard/todaysScoreboard_00.json"
resp <- tryCatch(
  GET(url, ua, timeout(15), config(http_version = 0)),
  error = function(e) { cat("Error:", conditionMessage(e), "\n"); NULL }
)
if (!is.null(resp)) {
  cat("Status:", status_code(resp), "\n")
  if (status_code(resp) == 200) {
    p <- jsonlite::fromJSON(content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE)
    cat("Games:", length(p$scoreboard$games), "\n")
  }
} else {
  cat("NULL response\n")
}

# Try curl directly
cat("\n=== curl version ===\n")
cat(curl::curl_version()$version, "\n")
