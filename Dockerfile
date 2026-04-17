## =============================================================================
## NBA Monte Carlo Site — Docker Image
## =============================================================================
## Builds a self-contained image that runs the always-on simulation site.
##
## Build:
##   docker build -t nba-site .
##
## Run (requires ODDS_API_KEY in .env):
##   docker run -p 8080:8080 --env-file .env nba-site
##
## Cloud (Railway / Render / Fly.io):
##   Push this image or point to this Dockerfile directly.
##   Set environment variables for API keys in the platform dashboard.
##
## Health check endpoint: GET /health
## =============================================================================

FROM rocker/r-ver:4.4.0

## Use Posit Package Manager binary mirror — pre-compiled packages, no source compilation.
## Cuts install time from ~15min to ~2min, avoiding Railway's 10-min build timeout.
RUN echo 'options(repos = c(CRAN = "https://packagemanager.posit.co/cran/__linux__/jammy/latest"))' \
    >> /usr/local/lib/R/etc/Rprofile.site

## System libraries needed by R packages (curl, xml2, openssl, png/jpeg for gt)
RUN apt-get update && apt-get install -y --no-install-recommends \
    libcurl4-openssl-dev \
    libssl-dev \
    libxml2-dev \
    libfontconfig1-dev \
    libharfbuzz-dev \
    libfribidi-dev \
    libfreetype6-dev \
    libpng-dev \
    libtiff5-dev \
    libjpeg-dev \
    curl \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

## Copy project files
COPY . .

## Create runtime directories (cache, output, logs)
RUN mkdir -p data/cache data/snapshots output run_logs \
             calibration/calibration_models/gating

## Install R package dependencies explicitly — hard-fails build if any package is missing.
## Full list derived from grep of all library()/require()/requireNamespace() calls in R/ and scripts/.
RUN Rscript -e " \
  pkgs <- c( \
    'dplyr','tidyr','purrr','tibble','lubridate','readr', \
    'MASS','mvtnorm','Matrix','mgcv', \
    'gbm','xgboost', \
    'jsonlite','httr','httr2','xml2','rvest', \
    'httpuv','later','digest', \
    'gt','testthat','remotes' \
  ); \
  install.packages(pkgs); \
  missing <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly=TRUE)]; \
  if (length(missing) > 0) stop('Failed to install: ', paste(missing, collapse=', ')) \
"

## hoopR install (best-effort; falls back to BallDontLie/cache if unavailable)
RUN Rscript -e " \
  tryCatch({ \
    install.packages('hoopR'); \
    if (!requireNamespace('hoopR', quietly=TRUE)) { \
      remotes::install_github('sportsdataverse/hoopR', upgrade='never') \
    } \
  }, error = function(e) message('hoopR unavailable, will use fallback provider: ', e\$message)) \
"

## Site listens on 8080; bind to 0.0.0.0 for external access in container
EXPOSE 8080

## Health check — /health returns {"ok":true} when site is serving snapshots.
## start-period=300s covers cold-start R package loading + first simulation.
## Uses $PORT so the check targets the same port the app binds to.
HEALTHCHECK --interval=30s --timeout=15s --start-period=300s \
  CMD curl -sf http://localhost:${PORT:-8080}/health || exit 1

## Shell form (not JSON array) so $PORT expands at container start.
## Railway injects PORT dynamically; the app reads it via Sys.getenv("PORT").
## --skip-prime: don't block startup on a full simulation. The scheduler fires
## its first update after UPDATE_INTERVAL_PREGAME seconds (default 300s).
## This keeps the server immediately reachable so Railway's health check passes.
CMD Rscript scripts/run_always_on_site.R --host=0.0.0.0 --port=${PORT:-8080} --skip-prime
