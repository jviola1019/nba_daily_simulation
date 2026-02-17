## =============================================================================
## NBA Simulation - Logging Module
## =============================================================================
## Structured logging with levels, timestamps, and optional file output.
## Ported from NFL project's R/logging.R with NBA-specific adaptations.
## =============================================================================

## Log levels
LOG_LEVELS <- list(
  DEBUG = 1L,
  INFO  = 2L,
  WARN  = 3L,
  ERROR = 4L,
  FATAL = 5L
)

## Current log level (default: INFO)
.nba_log_level <- LOG_LEVELS$INFO

## Log file path (NULL = console only)
.nba_log_file <- NULL

## Set logging level
set_log_level <- function(level) {
  if (is.character(level)) {
    level <- toupper(level)
    if (!level %in% names(LOG_LEVELS)) {
      stop(sprintf("Invalid log level: %s. Use one of: %s",
                   level, paste(names(LOG_LEVELS), collapse = ", ")))
    }
    level <- LOG_LEVELS[[level]]
  }
  assign(".nba_log_level", level, envir = parent.env(environment()))
  invisible(level)
}

## Set log file
set_log_file <- function(path) {
  if (!is.null(path)) {
    dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  }
  assign(".nba_log_file", path, envir = parent.env(environment()))
  invisible(path)
}

## Internal log function
.log_internal <- function(level, level_name, msg, ...) {
  if (level < .nba_log_level) return(invisible(NULL))

  if (length(list(...)) > 0) {
    if (grepl("%[-+0-9.]*[sdifgxXoeEaA]", msg)) {
      msg <- tryCatch(sprintf(msg, ...), error = function(e) paste(msg, paste(..., collapse = " ")))
    } else {
      msg <- paste(msg, paste(..., collapse = " "))
    }
  }

  timestamp <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  formatted <- sprintf("[%s] [%s] %s", timestamp, level_name, msg)

  if (level >= LOG_LEVELS$WARN) {
    message(formatted)
  } else {
    cat(formatted, "\n", sep = "")
  }

  if (!is.null(.nba_log_file)) {
    tryCatch({
      cat(formatted, "\n", file = .nba_log_file, append = TRUE, sep = "")
    }, error = function(e) {
      warning(sprintf("Failed to write to log file: %s", conditionMessage(e)))
    })
  }
  invisible(formatted)
}

## Public logging functions
log_debug <- function(msg, ...) .log_internal(LOG_LEVELS$DEBUG, "DEBUG", msg, ...)
log_info  <- function(msg, ...) .log_internal(LOG_LEVELS$INFO,  "INFO",  msg, ...)
log_warn  <- function(msg, ...) .log_internal(LOG_LEVELS$WARN,  "WARN",  msg, ...)
log_error <- function(msg, ...) .log_internal(LOG_LEVELS$ERROR, "ERROR", msg, ...)
log_fatal <- function(msg, ...) .log_internal(LOG_LEVELS$FATAL, "FATAL", msg, ...)

## Timer utility for performance logging
log_timer_start <- function(label) {
  log_debug("Timer start: %s", label)
  list(label = label, start = proc.time())
}

log_timer_end <- function(timer) {
  elapsed <- (proc.time() - timer$start)["elapsed"]
  log_info("Timer %s: %.1f seconds", timer$label, elapsed)
  invisible(elapsed)
}
