## =============================================================================
## NBA Simulation - Data Validation Module
## =============================================================================
## Schema validation, type checks, and data quality guards.
## Ported from NFL project's R/data_validation.R.
## =============================================================================

## Required columns for player game logs
PLAYER_LOG_REQUIRED_COLS <- c(
  "game_id", "game_date", "player_id", "player_name", "team",
  "minutes", "points", "rebounds", "assists"
)

## Required columns for prop lines
PROP_LINE_REQUIRED_COLS <- c(
  "player_id", "player_name", "stat", "line", "over_odds", "under_odds"
)

## Required columns for injury data
INJURY_REQUIRED_COLS <- c("player_id", "injury_status")

## Required columns for player rates
PLAYER_RATE_REQUIRED_COLS <- c(
  "player_id", "mu_pts", "mu_reb", "mu_ast",
  "theta_pts", "theta_reb", "theta_ast", "projected_minutes"
)

## Required columns for schedule
SCHEDULE_REQUIRED_COLS <- c("game_id", "game_date", "home_team", "away_team")

## Validate data frame has required columns
validate_required_columns <- function(df, required, label = "data", strict = TRUE) {
  if (is.null(df)) {
    if (strict) stop(sprintf("%s is NULL", label))
    return(FALSE)
  }
  if (!inherits(df, "data.frame")) {
    if (strict) stop(sprintf("%s is not a data frame (got %s)", label, class(df)[1]))
    return(FALSE)
  }
  if (nrow(df) == 0) {
    if (strict) stop(sprintf("%s has zero rows", label))
    return(FALSE)
  }
  missing <- setdiff(required, names(df))
  if (length(missing) > 0) {
    msg <- sprintf("%s is missing required columns: %s\n  Available: %s",
                   label, paste(missing, collapse = ", "),
                   paste(head(names(df), 20), collapse = ", "))
    if (strict) stop(msg)
    warning(msg)
    return(FALSE)
  }
  TRUE
}

## Validate numeric column
validate_numeric_column <- function(x, name, min_val = NULL, max_val = NULL, allow_na = TRUE) {
  if (!is.numeric(x)) {
    stop(sprintf("Column '%s' must be numeric (got %s)", name, typeof(x)))
  }
  non_na <- x[!is.na(x)]
  if (!allow_na && any(is.na(x))) {
    stop(sprintf("Column '%s' contains %d NA values", name, sum(is.na(x))))
  }
  if (!is.null(min_val) && any(non_na < min_val)) {
    stop(sprintf("Column '%s' has %d values below minimum %s", name, sum(non_na < min_val), min_val))
  }
  if (!is.null(max_val) && any(non_na > max_val)) {
    stop(sprintf("Column '%s' has %d values above maximum %s", name, sum(non_na > max_val), max_val))
  }
  TRUE
}

## Validate probability column
validate_probability_column <- function(x, name, allow_na = TRUE) {
  validate_numeric_column(x, name, min_val = 0, max_val = 1, allow_na = allow_na)
}

## Validate player logs data frame
validate_player_logs <- function(df, strict = TRUE) {
  if (!validate_required_columns(df, PLAYER_LOG_REQUIRED_COLS, "player_logs", strict)) {
    return(FALSE)
  }
  validate_numeric_column(df$minutes, "minutes", min_val = 0, max_val = 60)
  validate_numeric_column(df$points, "points", min_val = 0, max_val = 100)
  validate_numeric_column(df$rebounds, "rebounds", min_val = 0, max_val = 40)
  validate_numeric_column(df$assists, "assists", min_val = 0, max_val = 35)
  TRUE
}

## Validate prop lines data frame
validate_prop_lines <- function(df, strict = TRUE) {
  if (!validate_required_columns(df, PROP_LINE_REQUIRED_COLS, "prop_lines", strict)) {
    return(FALSE)
  }
  valid_stats <- c("points", "rebounds", "assists", "pra")
  bad_stats <- setdiff(unique(tolower(df$stat)), valid_stats)
  if (length(bad_stats) > 0) {
    msg <- sprintf("prop_lines contains unknown stat types: %s", paste(bad_stats, collapse = ", "))
    if (strict) stop(msg) else warning(msg)
  }
  TRUE
}

## Validate player rates data frame
validate_player_rates <- function(df, strict = TRUE) {
  if (!validate_required_columns(df, PLAYER_RATE_REQUIRED_COLS, "player_rates", strict)) {
    return(FALSE)
  }
  validate_numeric_column(df$mu_pts, "mu_pts", min_val = 0)
  validate_numeric_column(df$mu_reb, "mu_reb", min_val = 0)
  validate_numeric_column(df$mu_ast, "mu_ast", min_val = 0)
  validate_numeric_column(df$projected_minutes, "projected_minutes", min_val = 0, max_val = 48)
  TRUE
}

## Check data freshness (returns TRUE if fresh, FALSE if stale)
check_data_freshness <- function(file_path, max_age_hours = 24) {
  if (!file.exists(file_path)) return(FALSE)
  file_time <- file.mtime(file_path)
  age_hours <- as.numeric(difftime(Sys.time(), file_time, units = "hours"))
  age_hours <= max_age_hours
}
