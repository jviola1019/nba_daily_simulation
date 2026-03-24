## Quick test of scoreboard APIs
suppressPackageStartupMessages({
  library(httr)
  library(jsonlite)
})

ua <- user_agent("Mozilla/5.0 (compatible; NBASimBot/1.0)")

## 1. ESPN Scoreboard
cat("=== ESPN Scoreboard ===\n")
url1 <- "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=20260314"
resp1 <- tryCatch(GET(url1, ua, timeout(15)), error = function(e) { cat("Error:", conditionMessage(e), "\n"); NULL })
if (!is.null(resp1)) {
  cat("Status:", status_code(resp1), "\n")
  if (status_code(resp1) == 200) {
    p1 <- fromJSON(content(resp1, "text", encoding = "UTF-8"), simplifyVector = FALSE)
    cat("Events:", length(p1$events), "\n")
    for (ev in p1$events) {
      comp <- ev$competitions[[1]]
      st <- comp$status
      teams <- comp$competitors
      away_t <- if (length(teams) >= 2) teams[[2]]$team$abbreviation else "?"
      home_t <- if (length(teams) >= 1) teams[[1]]$team$abbreviation else "?"
      cat(sprintf("  %s @ %s: state=%s completed=%s detail=%s\n",
        away_t, home_t,
        st$type$state %||% "?",
        st$type$completed %||% "?",
        st$type$shortDetail %||% st$type$detail %||% "?"))
    }
  }
}

## 2. NBA CDN (today's scoreboard)
cat("\n=== NBA CDN Today ===\n")
url2 <- "https://cdn.nba.com/static/json/liveData/scoreboard/todaysScoreboard_00.json"
resp2 <- tryCatch(GET(url2, ua, timeout(15)), error = function(e) { cat("Error:", conditionMessage(e), "\n"); NULL })
if (!is.null(resp2)) {
  cat("Status:", status_code(resp2), "\n")
  if (status_code(resp2) == 200) {
    p2 <- fromJSON(content(resp2, "text", encoding = "UTF-8"), simplifyVector = FALSE)
    games <- p2$scoreboard$games %||% p2$games %||% list()
    cat("Games:", length(games), "\n")
    for (g in games) {
      cat(sprintf("  %s(%s) @ %s(%s): gameStatus=%s text='%s' period=%s clock='%s'\n",
        g$awayTeam$teamTricode %||% "?", g$awayTeam$score %||% "?",
        g$homeTeam$teamTricode %||% "?", g$homeTeam$score %||% "?",
        g$gameStatus %||% "?", g$gameStatusText %||% "?",
        g$period %||% "?", g$gameClock %||% "?"))
    }
  }
}

## 3. NBA CDN (date-specific)
cat("\n=== NBA CDN Date-Specific ===\n")
url3 <- "https://cdn.nba.com/static/json/liveData/scoreboard/scoreboard_20260314.json"
resp3 <- tryCatch(GET(url3, ua, timeout(15)), error = function(e) { cat("Error:", conditionMessage(e), "\n"); NULL })
if (!is.null(resp3)) {
  cat("Status:", status_code(resp3), "\n")
}
