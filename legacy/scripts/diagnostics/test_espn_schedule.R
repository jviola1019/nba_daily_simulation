## Compare hoopR vs ESPN schedule
suppressPackageStartupMessages({
  library(httr)
  library(jsonlite)
})

ua <- user_agent("Mozilla/5.0 (compatible; NBASimBot/1.0)")
url <- "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=20260314"
resp <- GET(url, ua, timeout(15))
p <- fromJSON(content(resp, "text", encoding = "UTF-8"), simplifyVector = FALSE)

cat("ESPN games for 2026-03-14:\n")
for (ev in p$events) {
  comp <- ev$competitions[[1]]
  teams <- comp$competitors
  # ESPN uses homeAway to distinguish
  home_team <- NULL
  away_team <- NULL
  for (t in teams) {
    if (identical(t$homeAway, "home")) home_team <- t$team
    if (identical(t$homeAway, "away")) away_team <- t$team
  }
  cat(sprintf("  %s(%s) @ %s(%s) [id=%s] state=%s date=%s\n",
    away_team$abbreviation %||% "?", away_team$displayName %||% "?",
    home_team$abbreviation %||% "?", home_team$displayName %||% "?",
    ev$id %||% "?",
    comp$status$type$state %||% "?",
    comp$date %||% "?"))
}

# Also check March 15
cat("\nESPN games for 2026-03-15:\n")
url2 <- "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=20260315"
resp2 <- GET(url2, ua, timeout(15))
p2 <- fromJSON(content(resp2, "text", encoding = "UTF-8"), simplifyVector = FALSE)
for (ev in p2$events) {
  comp <- ev$competitions[[1]]
  teams <- comp$competitors
  home_team <- NULL
  away_team <- NULL
  for (t in teams) {
    if (identical(t$homeAway, "home")) home_team <- t$team
    if (identical(t$homeAway, "away")) away_team <- t$team
  }
  cat(sprintf("  %s @ %s [id=%s] state=%s\n",
    away_team$abbreviation %||% "?",
    home_team$abbreviation %||% "?",
    ev$id %||% "?",
    comp$status$type$state %||% "?"))
}
