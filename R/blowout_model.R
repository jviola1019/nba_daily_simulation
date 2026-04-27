if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

spread_implied_blowout_prob <- function(spread,
                                        threshold = if (exists("BLOWOUT_SPREAD_THRESHOLD")) BLOWOUT_SPREAD_THRESHOLD else 10) {
  s <- abs(suppressWarnings(as.numeric(spread)))
  threshold <- suppressWarnings(as.numeric(threshold))
  if (!is.finite(threshold) || threshold < 0) threshold <- 10
  out <- rep(0, length(s))
  ok <- is.finite(s) & s >= threshold
  out[ok] <- stats::plogis((s[ok] - threshold) / 5)
  pmin(pmax(out, 0), 1)
}

minutes_discount_curve <- function(player_archetype,
                                   blowout_prob,
                                   starters_max = if (exists("BLOWOUT_STARTERS_MAX_DISCOUNT")) BLOWOUT_STARTERS_MAX_DISCOUNT else 0.05,
                                   bench_max = if (exists("BLOWOUT_BENCH_MAX_DISCOUNT")) BLOWOUT_BENCH_MAX_DISCOUNT else 0.25) {
  arch <- tolower(trimws(as.character(player_archetype %||% "starter")))
  p <- pmin(pmax(suppressWarnings(as.numeric(blowout_prob)), 0), 1)
  starters_max <- suppressWarnings(as.numeric(starters_max))
  bench_max <- suppressWarnings(as.numeric(bench_max))
  if (!is.finite(starters_max) || starters_max < 0) starters_max <- 0.05
  if (!is.finite(bench_max) || bench_max < 0) bench_max <- 0.25
  scale <- pmin(p / 0.5, 1)
  cap <- ifelse(arch %in% c("bench", "reserve", "role"), bench_max, starters_max)
  pmin(pmax(scale * cap, 0), pmax(starters_max, bench_max))
}

infer_blowout_archetype <- function(player_rates,
                                    cutoff = if (exists("BLOWOUT_ARCHETYPE_MINUTES_CUTOFF")) BLOWOUT_ARCHETYPE_MINUTES_CUTOFF else 20) {
  x <- tibble::as_tibble(player_rates %||% tibble::tibble())
  if (nrow(x) == 0) return(character())
  cutoff <- suppressWarnings(as.numeric(cutoff))
  if (!is.finite(cutoff) || cutoff <= 0) cutoff <- 20
  is_starter <- if ("is_starter" %in% names(x)) as.logical(x$is_starter) else rep(NA, nrow(x))
  mins <- if ("projected_minutes" %in% names(x)) suppressWarnings(as.numeric(x$projected_minutes)) else rep(NA_real_, nrow(x))
  ifelse(!is.na(is_starter) & is_starter, "starter", ifelse(is.finite(mins) & mins >= cutoff, "starter", "bench"))
}

apply_blowout_discounts <- function(player_rates,
                                    spread = NA_real_,
                                    enabled = if (exists("BLOWOUT_MINUTES_DISCOUNT_ENABLE")) isTRUE(BLOWOUT_MINUTES_DISCOUNT_ENABLE) else TRUE) {
  x <- tibble::as_tibble(player_rates %||% tibble::tibble())
  if (nrow(x) == 0) return(x)
  if (!isTRUE(enabled)) {
    x$blowout_damp <- 0
    x$blowout_prob <- 0
    return(x)
  }
  p <- spread_implied_blowout_prob(spread)
  p <- if (length(p) == 0 || !is.finite(p[[1]])) 0 else p[[1]]
  arch <- infer_blowout_archetype(x)
  discount <- minutes_discount_curve(arch, p)
  x$blowout_damp <- suppressWarnings(as.numeric(discount))
  x$blowout_prob <- suppressWarnings(as.numeric(p))
  x$blowout_archetype <- arch
  x
}
