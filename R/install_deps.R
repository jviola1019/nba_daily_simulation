#!/usr/bin/env Rscript
## =============================================================================
## Dependency Installer
## =============================================================================
## Attempts to install historical data providers in priority order:
##   1) hoopR from CRAN
##   2) hoopR from SportsDataverse GitHub
##   3) fallback provider dependencies (balldontlie adapter via httr/jsonlite)
## =============================================================================

args <- commandArgs(trailingOnly = TRUE)

.arg_value <- function(name, default = NULL) {
  hit <- grep(paste0("^--", name, "="), args, value = TRUE)
  if (length(hit) == 0) return(default)
  sub(paste0("^--", name, "="), "", hit[1])
}

repos <- .arg_value("repos", "https://cloud.r-project.org")

install_if_missing <- function(pkgs, repos = "https://cloud.r-project.org") {
  pkgs <- unique(pkgs)
  missing <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]
  if (length(missing) == 0) return(invisible(TRUE))
  message("Installing missing packages: ", paste(missing, collapse = ", "))
  install.packages(missing, repos = repos)
  invisible(TRUE)
}

try_install_hoopr <- function(repos = "https://cloud.r-project.org") {
  if (requireNamespace("hoopR", quietly = TRUE)) {
    message("hoopR already installed")
    return(TRUE)
  }

  message("Attempting hoopR install from CRAN...")
  ok_cran <- tryCatch({
    install.packages("hoopR", repos = repos)
    requireNamespace("hoopR", quietly = TRUE)
  }, error = function(e) FALSE)
  if (isTRUE(ok_cran)) {
    message("Installed hoopR from CRAN")
    return(TRUE)
  }

  message("CRAN install failed. Attempting hoopR from SportsDataverse GitHub...")
  install_if_missing("remotes", repos = repos)
  ok_gh <- tryCatch({
    remotes::install_github("sportsdataverse/hoopR", upgrade = "never")
    requireNamespace("hoopR", quietly = TRUE)
  }, error = function(e) FALSE)
  if (isTRUE(ok_gh)) {
    message("Installed hoopR from GitHub")
    return(TRUE)
  }

  FALSE
}

cat("\n============================================================\n")
cat(" NBA Dependency Installer\n")
cat("============================================================\n")

core_pkgs <- c(
  "dplyr", "tidyr", "purrr", "tibble", "lubridate",
  "MASS", "mvtnorm", "Matrix", "jsonlite", "httr", "gt", "testthat"
)
install_if_missing(core_pkgs, repos = repos)

has_hoopr <- try_install_hoopr(repos = repos)

if (!has_hoopr) {
  message("hoopR unavailable. Installing fallback provider dependencies...")
  install_if_missing(c("httr", "jsonlite"), repos = repos)
}

## Summarize provider availability
provider_files <- c(
  file.path("R", "providers", "provider_interface.R"),
  file.path("R", "providers", "provider_hoopr.R"),
  file.path("R", "providers", "provider_balldontlie.R")
)
for (f in provider_files) {
  if (file.exists(f)) source(f)
}

if (exists("list_nba_providers", mode = "function")) {
  providers <- list_nba_providers()
  cat("\nProvider availability:\n")
  print(providers)
}

cat("\nSelected primary provider: ",
    if (exists("select_nba_provider", mode = "function")) {
      select_nba_provider(c("hoopr", "balldontlie", "cache")) %||% "none"
    } else {
      "unknown"
    },
    "\n", sep = "")

cat("============================================================\n")
cat("Done.\n")
