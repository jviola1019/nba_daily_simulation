## =============================================================================
## Shared Evaluation Utility Functions
## =============================================================================
## Sprint 20: Consolidated from duplicate definitions across 5+ audit/eval scripts.
## Source this file instead of redefining these functions in each script.
## =============================================================================

#' Clamp probabilities to [eps, 1-eps] range
clamp_prob <- function(p, eps = 1e-6) {
  p <- suppressWarnings(as.numeric(p))
  p[!is.finite(p)] <- NA_real_
  pmin(pmax(p, eps), 1 - eps)
}

#' Convert American odds to implied probability
odds_to_prob <- function(odds) {
  o <- suppressWarnings(as.numeric(odds))
  out <- rep(NA_real_, length(o))
  neg <- !is.na(o) & o < 0
  pos <- !is.na(o) & o > 0
  out[neg] <- abs(o[neg]) / (abs(o[neg]) + 100)
  out[pos] <- 100 / (o[pos] + 100)
  out
}

#' Log loss (cross-entropy)
logloss <- function(p, y) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y)
  if (!any(ok)) return(NA_real_)
  -mean(y[ok] * log(p[ok]) + (1 - y[ok]) * log(1 - p[ok]))
}

#' Brier score
brier <- function(p, y) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y)
  if (!any(ok)) return(NA_real_)
  mean((p[ok] - y[ok])^2)
}

#' Expected Calibration Error (ECE)
ece <- function(p, y, n_bins = 10L) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y)
  p <- p[ok]
  y <- y[ok]
  if (length(p) == 0L) return(NA_real_)
  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1L), include.lowest = TRUE, labels = FALSE)
  sum(sapply(seq_len(n_bins), function(b) {
    idx <- which(bins == b)
    if (length(idx) == 0L) return(0)
    (length(idx) / length(p)) * abs(mean(p[idx]) - mean(y[idx]))
  }))
}

#' AUC-ROC via Wilcoxon rank-sum
auc_roc <- function(p, y) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1)
  p <- p[ok]
  y <- y[ok]
  n_pos <- sum(y == 1)
  n_neg <- sum(y == 0)
  if (length(p) < 2L || n_pos == 0L || n_neg == 0L) return(NA_real_)
  r <- rank(p, ties.method = "average")
  (sum(r[y == 1]) - n_pos * (n_pos + 1) / 2) / (n_pos * n_neg)
}

#' Calibration slope and intercept via logistic regression
calibration_fit <- function(p, y) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 25L || length(unique(y)) < 2L) return(list(slope = NA_real_, intercept = NA_real_))
  fit <- tryCatch(suppressWarnings(stats::glm(y ~ qlogis(p), family = stats::binomial())), error = function(e) NULL)
  if (is.null(fit)) return(list(slope = NA_real_, intercept = NA_real_))
  co <- suppressWarnings(stats::coef(fit))
  list(intercept = suppressWarnings(as.numeric(co[[1]] %||% NA_real_)), slope = suppressWarnings(as.numeric(co[[2]] %||% NA_real_)))
}

## Alias used by older audit scripts
clamp_p <- clamp_prob

#' Resolve the walk-forward backtest CSV path used by downstream audits.
#'
#' Search order:
#'   1. `cli_arg` (explicit `--backtest=<path>`).
#'   2. Newest `backtest/results/walk_forward_*.csv` (canonical pipeline output,
#'      see `R/backtest_archive.R` ~line 1601).
#'   3. Legacy `output/walk_forward_backtest.csv` for back-compat.
#'
#' Returns the first match. On miss, raises an error listing every directory
#' searched so the user sees what the resolver did.
resolve_walk_forward_csv <- function(cli_arg = NULL,
                                     project_root = getwd(),
                                     archive_dir = "backtest/results",
                                     legacy_path = "output/walk_forward_backtest.csv") {
  if (!is.null(cli_arg) && nzchar(cli_arg)) {
    cand <- if (file.exists(cli_arg)) cli_arg else file.path(project_root, cli_arg)
    if (file.exists(cand)) return(normalizePath(cand, winslash = "/", mustWork = TRUE))
    stop(sprintf("resolve_walk_forward_csv: --backtest='%s' not found", cli_arg),
         call. = FALSE)
  }

  archive_path <- file.path(project_root, archive_dir)
  if (dir.exists(archive_path)) {
    files <- list.files(archive_path,
                        pattern = "^walk_forward_\\d{4}-\\d{2}-\\d{2}_\\d{4}-\\d{2}-\\d{2}\\.csv$",
                        full.names = TRUE)
    if (length(files) > 0L) {
      mtimes <- file.info(files)$mtime
      return(normalizePath(files[which.max(mtimes)], winslash = "/", mustWork = TRUE))
    }
  }

  legacy_full <- file.path(project_root, legacy_path)
  if (file.exists(legacy_full)) {
    return(normalizePath(legacy_full, winslash = "/", mustWork = TRUE))
  }

  stop(sprintf(
    "resolve_walk_forward_csv: no backtest CSV found. Searched:\n  - cli_arg=%s\n  - %s/walk_forward_*.csv\n  - %s",
    if (is.null(cli_arg)) "(none)" else cli_arg,
    archive_path,
    legacy_full
  ), call. = FALSE)
}
