## =============================================================================
## Market-Relative Governance Helpers
## =============================================================================

if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

.mg_output_dir <- function() {
  as.character(get0("OUTPUT_DIR", ifnotfound = "output", inherits = TRUE))
}

.mg_num <- function(x) suppressWarnings(as.numeric(x))

.mg_chr <- function(x) as.character(x %||% NA_character_)

.mg_clamp <- function(p, eps = 1e-6) {
  p <- .mg_num(p)
  p[!is.finite(p)] <- NA_real_
  pmin(pmax(p, eps), 1 - eps)
}

.mg_prob_pick <- function(df, candidates) {
  n <- if (is.null(df) || !is.data.frame(df)) 0L else nrow(df)
  out <- rep(NA_real_, n)
  src <- rep(NA_character_, n)
  for (nm in candidates) {
    if (!nm %in% names(df)) next
    v <- .mg_num(df[[nm]])
    ok <- is.na(out) & is.finite(v)
    if (any(ok)) {
      out[ok] <- v[ok]
      src[ok] <- nm
    }
  }
  list(value = out, source = src)
}

.mg_brier <- function(p, y) {
  p <- .mg_clamp(p)
  y <- .mg_num(y)
  ok <- is.finite(p) & is.finite(y) & y %in% c(0, 1)
  if (!any(ok)) return(NA_real_)
  mean((p[ok] - y[ok])^2, na.rm = TRUE)
}

.mg_logloss <- function(p, y) {
  p <- .mg_clamp(p)
  y <- .mg_num(y)
  ok <- is.finite(p) & is.finite(y) & y %in% c(0, 1)
  if (!any(ok)) return(NA_real_)
  -mean(y[ok] * log(p[ok]) + (1 - y[ok]) * log(1 - p[ok]), na.rm = TRUE)
}

.mg_ece <- function(p, y, n_bins = 10L) {
  p <- .mg_clamp(p)
  y <- .mg_num(y)
  ok <- is.finite(p) & is.finite(y) & y %in% c(0, 1)
  p <- p[ok]
  y <- y[ok]
  if (length(p) == 0L) return(NA_real_)
  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1L),
              include.lowest = TRUE, labels = FALSE)
  sum(vapply(seq_len(n_bins), function(b) {
    idx <- which(bins == b)
    if (length(idx) == 0L) return(0)
    (length(idx) / length(p)) * abs(mean(p[idx], na.rm = TRUE) - mean(y[idx], na.rm = TRUE))
  }, numeric(1)), na.rm = TRUE)
}

.mg_mce <- function(p, y, n_bins = 10L) {
  p <- .mg_clamp(p)
  y <- .mg_num(y)
  ok <- is.finite(p) & is.finite(y) & y %in% c(0, 1)
  p <- p[ok]
  y <- y[ok]
  if (length(p) == 0L) return(NA_real_)
  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1L),
              include.lowest = TRUE, labels = FALSE)
  max(vapply(seq_len(n_bins), function(b) {
    idx <- which(bins == b)
    if (length(idx) == 0L) return(NA_real_)
    abs(mean(p[idx], na.rm = TRUE) - mean(y[idx], na.rm = TRUE))
  }, numeric(1)), na.rm = TRUE)
}

.mg_calibration <- function(p, y) {
  p <- .mg_clamp(p)
  y <- .mg_num(y)
  ok <- is.finite(p) & is.finite(y) & y %in% c(0, 1)
  p <- p[ok]
  y <- y[ok]
  if (length(p) < 25L || length(unique(y)) < 2L) {
    return(list(slope = NA_real_, intercept = NA_real_))
  }
  fit <- tryCatch(
    suppressWarnings(stats::glm(y ~ qlogis(p), family = stats::binomial())),
    error = function(e) NULL
  )
  if (is.null(fit)) return(list(slope = NA_real_, intercept = NA_real_))
  cf <- suppressWarnings(as.numeric(stats::coef(fit)))
  list(intercept = cf[[1]] %||% NA_real_, slope = cf[[2]] %||% NA_real_)
}

.mg_brier_decomposition <- function(p, y, n_bins = 10L) {
  p <- .mg_clamp(p)
  y <- .mg_num(y)
  ok <- is.finite(p) & is.finite(y) & y %in% c(0, 1)
  p <- p[ok]
  y <- y[ok]
  if (length(p) == 0L) {
    return(list(reliability = NA_real_, resolution = NA_real_, uncertainty = NA_real_))
  }
  bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1L), include.lowest = TRUE, labels = FALSE)
  y_bar <- mean(y, na.rm = TRUE)
  n <- length(y)
  reliability <- 0
  resolution <- 0
  for (b in seq_len(n_bins)) {
    idx <- which(bins == b)
    if (length(idx) == 0L) next
    w <- length(idx) / n
    p_b <- mean(p[idx], na.rm = TRUE)
    y_b <- mean(y[idx], na.rm = TRUE)
    reliability <- reliability + w * (p_b - y_b)^2
    resolution <- resolution + w * (y_b - y_bar)^2
  }
  list(
    reliability = reliability,
    resolution = resolution,
    uncertainty = y_bar * (1 - y_bar)
  )
}

.mg_odds_to_prob <- function(odds) {
  o <- .mg_num(odds)
  out <- rep(NA_real_, length(o))
  neg <- is.finite(o) & o < 0
  pos <- is.finite(o) & o > 0
  out[neg] <- abs(o[neg]) / (abs(o[neg]) + 100)
  out[pos] <- 100 / (o[pos] + 100)
  out
}

.mg_american_to_decimal <- function(odds) {
  o <- .mg_num(odds)
  out <- rep(NA_real_, length(o))
  neg <- is.finite(o) & o < 0
  pos <- is.finite(o) & o > 0
  out[neg] <- 1 + 100 / abs(o[neg])
  out[pos] <- 1 + o[pos] / 100
  out
}

.mg_no_vig_over <- function(df) {
  p <- .mg_prob_pick(df, c("final_market_prob_over", "market_prob_over", "p_market"))$value
  if (all(!is.finite(p))) {
    po <- .mg_odds_to_prob(.mg_prob_pick(df, c("over_odds", "odds_over"))$value)
    pu <- .mg_odds_to_prob(.mg_prob_pick(df, c("under_odds", "odds_under"))$value)
    denom <- po + pu
    p <- ifelse(is.finite(denom) & denom > 0, po / denom, NA_real_)
  }
  .mg_clamp(p)
}

market_governance_normalize_backtest <- function(bt) {
  bt <- tibble::as_tibble(bt %||% tibble::tibble())
  if (nrow(bt) == 0L) return(tibble::tibble())
  if (!"game_date" %in% names(bt) && "date" %in% names(bt)) bt$game_date <- bt$date
  if (!"game_date" %in% names(bt) || !"actual_over" %in% names(bt)) return(tibble::tibble())

  n <- nrow(bt)
  stat <- if ("stat_type" %in% names(bt)) bt$stat_type else if ("stat" %in% names(bt)) bt$stat else "unknown"
  book <- if ("bookmaker" %in% names(bt)) bt$bookmaker else if ("sportsbook" %in% names(bt)) bt$sportsbook else NA_character_
  source <- if ("source" %in% names(bt)) bt$source else book
  line <- .mg_prob_pick(bt, c("line"))$value
  over_odds <- .mg_prob_pick(bt, c("over_odds", "odds_over"))$value
  under_odds <- .mg_prob_pick(bt, c("under_odds", "odds_under"))$value
  p_market_over <- .mg_no_vig_over(bt)
  p_model_over <- .mg_prob_pick(
    bt,
    c("prob_over_recal", "p_blended", "blended_prob_over", "p_model_cal", "prob_over_cal", "prob_over")
  )$value
  p_raw_over <- .mg_prob_pick(bt, c("p_model_raw", "raw_model_prob", "prob_over"))$value
  y_over <- .mg_num(bt$actual_over)
  game_date <- as.Date(bt$game_date)
  stale <- if ("is_stale_eval" %in% names(bt)) as.logical(bt$is_stale_eval) else if ("is_stale" %in% names(bt)) as.logical(bt$is_stale) else NA
  mins <- .mg_prob_pick(bt, c("projected_minutes", "minutes_projection", "proj_minutes", "minutes"))$value
  role <- if ("role" %in% names(bt)) as.character(bt$role) else ifelse(is.finite(mins) & mins >= 28, "starter", ifelse(is.finite(mins), "bench", "unknown"))
  home_away <- if ("home_away" %in% names(bt)) as.character(bt$home_away) else if ("is_home" %in% names(bt)) ifelse(as.logical(bt$is_home), "home", "away") else "unknown"
  rest <- if ("rest_bucket" %in% names(bt)) as.character(bt$rest_bucket) else if ("back_to_back" %in% names(bt)) ifelse(as.logical(bt$back_to_back), "b2b", "rested") else "unknown"

  base <- tibble::tibble(
    game_date = game_date,
    stat = tolower(as.character(stat)),
    bookmaker = tolower(as.character(book)),
    source = tolower(as.character(source)),
    line = line,
    over_odds = over_odds,
    under_odds = under_odds,
    p_market_over = .mg_clamp(p_market_over),
    p_model_over = .mg_clamp(p_model_over),
    p_raw_over = .mg_clamp(p_raw_over),
    actual_over = y_over,
    stale = stale,
    projected_minutes = mins,
    role = tolower(as.character(role)),
    home_away = tolower(as.character(home_away)),
    rest = tolower(as.character(rest))
  ) |>
    dplyr::filter(
      !is.na(game_date),
      is.finite(p_market_over),
      is.finite(p_model_over),
      is.finite(actual_over),
      actual_over %in% c(0, 1)
    )
  if (nrow(base) == 0L) return(tibble::tibble())

  over <- base |>
    dplyr::mutate(
      side = "over",
      p_market = p_market_over,
      p_model = p_model_over,
      p_raw = p_raw_over,
      actual = actual_over,
      odds = over_odds
    )
  under <- base |>
    dplyr::mutate(
      side = "under",
      p_market = 1 - p_market_over,
      p_model = 1 - p_model_over,
      p_raw = 1 - p_raw_over,
      actual = 1 - actual_over,
      odds = under_odds
    )
  dplyr::bind_rows(over, under) |>
    dplyr::mutate(
      line_bucket = dplyr::case_when(
        !is.finite(line) ~ "line=missing",
        line < 5 ~ "line<5",
        line < 10 ~ "line_5_10",
        line < 20 ~ "line_10_20",
        TRUE ~ "line>=20"
      ),
      odds_bucket = dplyr::case_when(
        !is.finite(odds) ~ "odds=missing",
        odds <= -150 ~ "favorite<=-150",
        odds < 0 ~ "favorite_-149_-101",
        odds <= 150 ~ "plus_100_150",
        TRUE ~ "plus>150"
      ),
      stale_bucket = dplyr::case_when(
        is.na(stale) ~ "stale=unknown",
        stale ~ "stale",
        TRUE ~ "fresh"
      ),
      minutes_bucket = dplyr::case_when(
        !is.finite(projected_minutes) ~ "minutes=unknown",
        projected_minutes >= 28 ~ "starter_28plus",
        projected_minutes >= 20 ~ "rotation_20_28",
        projected_minutes > 0 ~ "bench_under20",
        TRUE ~ "no_minutes"
      ),
      stat_side = paste(stat, side, sep = "_")
    )
}

.mg_metric_summary <- function(p_model, p_market, y) {
  cal <- .mg_calibration(p_model, y)
  mb <- .mg_brier(p_model, y)
  xb <- .mg_brier(p_market, y)
  ml <- .mg_logloss(p_model, y)
  xl <- .mg_logloss(p_market, y)
  bd <- .mg_brier_decomposition(p_model, y)
  tibble::tibble(
    n = as.integer(sum(is.finite(.mg_clamp(p_model)) & is.finite(.mg_clamp(p_market)) & .mg_num(y) %in% c(0, 1), na.rm = TRUE)),
    model_brier = mb,
    market_brier = xb,
    delta = mb - xb,
    model_logloss = ml,
    market_logloss = xl,
    logloss_delta = ml - xl,
    ece = .mg_ece(p_model, y),
    mce = .mg_mce(p_model, y),
    calibration_slope = cal$slope,
    calibration_intercept = cal$intercept,
    brier_reliability = bd$reliability,
    brier_resolution = bd$resolution,
    brier_uncertainty = bd$uncertainty,
    brier_skill_vs_market = ifelse(is.finite(xb) && xb > 0, 1 - mb / xb, NA_real_)
  )
}

market_governance_core_metrics <- function(bt_norm) {
  bt_norm <- tibble::as_tibble(bt_norm %||% tibble::tibble())
  if (nrow(bt_norm) == 0L) {
    return(tibble::tibble(
      scope = "overall", n = 0L, model_brier = NA_real_, market_brier = NA_real_,
      delta = NA_real_, model_logloss = NA_real_, market_logloss = NA_real_,
      logloss_delta = NA_real_, ece = NA_real_, mce = NA_real_,
      calibration_slope = NA_real_, calibration_intercept = NA_real_,
      brier_skill_vs_market = NA_real_
    ))
  }
  out <- .mg_metric_summary(bt_norm$p_model, bt_norm$p_market, bt_norm$actual)
  dplyr::mutate(out, scope = "overall", .before = 1L)
}

market_governance_segment_audit <- function(bt_norm,
                                            min_n = get0("MARKET_GOVERNANCE_SEGMENT_MIN_N", ifnotfound = 100L, inherits = TRUE),
                                            slope_min = get0("PUBLISH_CALIBRATION_SLOPE_MIN", ifnotfound = 0.80, inherits = TRUE),
                                            slope_max = get0("PUBLISH_CALIBRATION_SLOPE_MAX", ifnotfound = 1.20, inherits = TRUE),
                                            ece_max = get0("PUBLISH_ECE_MAX", ifnotfound = 0.025, inherits = TRUE)) {
  bt_norm <- tibble::as_tibble(bt_norm %||% tibble::tibble())
  if (nrow(bt_norm) == 0L) {
    return(tibble::tibble(
      Segment = "overall", n = 0L, `Model Brier` = NA_real_, `Market Brier` = NA_real_,
      Delta = NA_real_, `Model LogLoss` = NA_real_, `Market LogLoss` = NA_real_,
      `LogLoss Delta` = NA_real_, ECE = NA_real_, `Calibration Slope` = NA_real_,
      Action = "BLOCK"
    ))
  }
  min_n <- suppressWarnings(as.integer(min_n))
  if (!is.finite(min_n) || min_n < 1L) min_n <- 100L
  dims <- c("stat", "side", "stat_side", "line_bucket", "odds_bucket", "bookmaker",
            "source", "stale_bucket", "minutes_bucket", "role", "home_away", "rest")
  dims <- intersect(dims, names(bt_norm))
  rows <- list()
  rows[[length(rows) + 1L]] <- dplyr::mutate(.mg_metric_summary(bt_norm$p_model, bt_norm$p_market, bt_norm$actual), Segment = "overall", .before = 1L)
  for (dim_name in dims) {
    vals <- unique(as.character(bt_norm[[dim_name]]))
    vals <- vals[!is.na(vals) & nzchar(vals)]
    for (v in vals) {
      sub <- bt_norm[as.character(bt_norm[[dim_name]]) == v, , drop = FALSE]
      rows[[length(rows) + 1L]] <- dplyr::mutate(
        .mg_metric_summary(sub$p_model, sub$p_market, sub$actual),
        Segment = paste0(dim_name, "=", v),
        .before = 1L
      )
    }
  }
  out <- dplyr::bind_rows(rows) |>
    dplyr::mutate(
      Action = dplyr::case_when(
        !is.finite(n) | n < min_n ~ "SHRINK_TO_MARKET",
        !is.finite(`model_brier`) | !is.finite(`market_brier`) |
          !is.finite(`model_logloss`) | !is.finite(`market_logloss`) ~ "BLOCK",
        grepl("^stat=points|^stat_side=points_", Segment) &
          (`model_brier` >= `market_brier` |
             `model_logloss` >= `market_logloss` |
             !is.finite(calibration_slope) |
             calibration_slope < slope_min | calibration_slope > slope_max |
             !is.finite(ece) | ece > ece_max) ~ "BLOCK",
        `model_brier` >= `market_brier` | `model_logloss` >= `market_logloss` ~ "MARKET_ONLY",
        !is.finite(calibration_slope) | calibration_slope < slope_min | calibration_slope > slope_max |
          !is.finite(ece) | ece > ece_max ~ "SHRINK_TO_MARKET",
        TRUE ~ "USE_MODEL"
      )
    ) |>
    dplyr::transmute(
      Segment,
      n = as.integer(n),
      `Model Brier` = model_brier,
      `Market Brier` = market_brier,
      Delta = delta,
      `Model LogLoss` = model_logloss,
      `Market LogLoss` = market_logloss,
      `LogLoss Delta` = logloss_delta,
      ECE = ece,
      `Calibration Slope` = calibration_slope,
      Action
    )
  out
}

market_governance_blend_weights <- function(bt_norm,
                                            weights = get0("MARKET_GOVERNANCE_WEIGHT_GRID", ifnotfound = c(0, 0.02, 0.05, seq(0.10, 0.50, by = 0.05)), inherits = TRUE)) {
  bt_norm <- tibble::as_tibble(bt_norm %||% tibble::tibble())
  weights <- sort(unique(.mg_num(weights)))
  weights <- weights[is.finite(weights) & weights >= 0 & weights <= 1]
  if (length(weights) == 0L) weights <- c(0, 0.02, 0.05, seq(0.10, 0.50, by = 0.05))
  if (nrow(bt_norm) < 50L) {
    return(tibble::tibble(
      stat = "overall", selected_w = 0, n = nrow(bt_norm), model_brier = NA_real_,
      market_brier = NA_real_, delta_brier = NA_real_, model_logloss = NA_real_,
      market_logloss = NA_real_, delta_logloss = NA_real_, selected_by = "insufficient_oos_rows"
    ))
  }
  score_one <- function(dat, stat_label) {
    if (nrow(dat) < 50L) {
      return(tibble::tibble(
        stat = stat_label, selected_w = 0, n = nrow(dat), model_brier = NA_real_,
        market_brier = .mg_brier(dat$p_market, dat$actual), delta_brier = NA_real_,
        model_logloss = NA_real_, market_logloss = .mg_logloss(dat$p_market, dat$actual),
        delta_logloss = NA_real_, selected_by = "insufficient_oos_rows"
      ))
    }
    grid <- dplyr::bind_rows(lapply(weights, function(w) {
      p <- .mg_clamp((1 - w) * dat$p_market + w * dat$p_model)
      tibble::tibble(
        w = w,
        brier = .mg_brier(p, dat$actual),
        logloss = .mg_logloss(p, dat$actual)
      )
    }))
    market_b <- .mg_brier(dat$p_market, dat$actual)
    market_l <- .mg_logloss(dat$p_market, dat$actual)
    best <- grid |>
      dplyr::arrange(brier, w) |>
      dplyr::slice(1)
    w_sel <- if (is.finite(best$brier[[1]]) && is.finite(market_b) && best$brier[[1]] < market_b) best$w[[1]] else 0
    p_sel <- .mg_clamp((1 - w_sel) * dat$p_market + w_sel * dat$p_model)
    tibble::tibble(
      stat = stat_label,
      selected_w = w_sel,
      n = nrow(dat),
      model_brier = .mg_brier(p_sel, dat$actual),
      market_brier = market_b,
      delta_brier = .mg_brier(p_sel, dat$actual) - market_b,
      model_logloss = .mg_logloss(p_sel, dat$actual),
      market_logloss = market_l,
      delta_logloss = .mg_logloss(p_sel, dat$actual) - market_l,
      selected_by = ifelse(w_sel > 0, "oos_brier_grid", "market_only_or_no_oos_edge")
    )
  }
  out <- list(score_one(bt_norm, "overall"))
  if ("stat" %in% names(bt_norm)) {
    for (st in sort(unique(as.character(bt_norm$stat)))) {
      if (!nzchar(st) || is.na(st)) next
      out[[length(out) + 1L]] <- score_one(bt_norm[as.character(bt_norm$stat) == st, , drop = FALSE], st)
    }
  }
  dplyr::bind_rows(out)
}

.mg_apply_dev_cap <- function(p, market, max_deviation = get0("MARKET_GOVERNANCE_MAX_DEVIATION", ifnotfound = 0.015, inherits = TRUE)) {
  p <- .mg_clamp(p)
  market <- .mg_clamp(market)
  max_deviation <- .mg_num(max_deviation)[[1]]
  if (!is.finite(max_deviation) || max_deviation <= 0) max_deviation <- 0.015
  .mg_clamp(market + pmax(pmin(p - market, max_deviation), -max_deviation))
}

.mg_candidate_metrics <- function(name, p, dat, selected_by = NA_character_, detail = NA_character_) {
  m <- .mg_metric_summary(p, dat$p_market, dat$actual)
  dplyr::mutate(
    m,
    candidate = name,
    selected_by = selected_by,
    detail = detail,
    professional_ready = is.finite(model_brier) && is.finite(market_brier) &&
      model_brier < market_brier &&
      is.finite(model_logloss) && is.finite(market_logloss) &&
      model_logloss < market_logloss &&
      is.finite(brier_skill_vs_market) && brier_skill_vs_market > 0,
    .before = 1L
  )
}

.mg_candidate_unavailable <- function(name, dat, selected_by, detail) {
  dat <- tibble::as_tibble(dat %||% tibble::tibble())
  tibble::tibble(
    candidate = name,
    selected_by = selected_by,
    detail = detail,
    professional_ready = FALSE,
    n = as.integer(nrow(dat)),
    model_brier = NA_real_,
    market_brier = if (nrow(dat) > 0L) .mg_brier(dat$p_market, dat$actual) else NA_real_,
    delta = NA_real_,
    model_logloss = NA_real_,
    market_logloss = if (nrow(dat) > 0L) .mg_logloss(dat$p_market, dat$actual) else NA_real_,
    logloss_delta = NA_real_,
    ece = NA_real_,
    mce = NA_real_,
    calibration_slope = NA_real_,
    calibration_intercept = NA_real_,
    brier_reliability = NA_real_,
    brier_resolution = NA_real_,
    brier_uncertainty = NA_real_,
    brier_skill_vs_market = NA_real_
  )
}

.mg_finite_median <- function(x, default = 0) {
  v <- suppressWarnings(as.numeric(x))
  v <- v[is.finite(v)]
  if (!length(v)) return(default)
  out <- suppressWarnings(stats::median(v, na.rm = TRUE))
  if (is.finite(out)) out else default
}

.mg_prepare_candidate_frames <- function(train, test) {
  train <- tibble::as_tibble(train)
  test <- tibble::as_tibble(test)
  num_cols <- c("line", "odds", "projected_minutes")
  fac_cols <- c("stat", "side", "role", "home_away", "rest", "stale_bucket",
                "minutes_bucket", "line_bucket", "odds_bucket", "bookmaker", "source")
  for (nm in num_cols) {
    if (!nm %in% names(train)) train[[nm]] <- NA_real_
    if (!nm %in% names(test)) test[[nm]] <- NA_real_
    fill <- .mg_finite_median(train[[nm]], default = 0)
    tr <- suppressWarnings(as.numeric(train[[nm]]))
    te <- suppressWarnings(as.numeric(test[[nm]]))
    tr[!is.finite(tr)] <- fill
    te[!is.finite(te)] <- fill
    train[[nm]] <- tr
    test[[nm]] <- te
  }
  train$logit_market <- qlogis(.mg_clamp(train$p_market))
  test$logit_market <- qlogis(.mg_clamp(test$p_market))
  train$model_minus_market <- .mg_clamp(train$p_model) - .mg_clamp(train$p_market)
  test$model_minus_market <- .mg_clamp(test$p_model) - .mg_clamp(test$p_market)
  train$abs_model_minus_market <- abs(train$model_minus_market)
  test$abs_model_minus_market <- abs(test$model_minus_market)
  train$raw_minus_market <- if ("p_raw" %in% names(train)) .mg_clamp(train$p_raw) - .mg_clamp(train$p_market) else train$model_minus_market
  test$raw_minus_market <- if ("p_raw" %in% names(test)) .mg_clamp(test$p_raw) - .mg_clamp(test$p_market) else test$model_minus_market

  for (nm in fac_cols) {
    if (!nm %in% names(train)) train[[nm]] <- "unknown"
    if (!nm %in% names(test)) test[[nm]] <- "unknown"
    tr <- tolower(as.character(train[[nm]]))
    te <- tolower(as.character(test[[nm]]))
    tr[is.na(tr) | !nzchar(tr)] <- "unknown"
    te[is.na(te) | !nzchar(te)] <- "unknown"
    lv <- sort(unique(tr))
    if (!length(lv)) lv <- "unknown"
    fallback_level <- names(sort(table(tr), decreasing = TRUE))[[1]] %||% lv[[1]]
    te[!te %in% lv] <- fallback_level
    train[[nm]] <- factor(tr, levels = lv)
    test[[nm]] <- factor(te, levels = lv)
  }
  list(train = train, test = test)
}

.mg_glm_terms <- function(train, numeric_terms = c("logit_market", "model_minus_market", "raw_minus_market", "line", "odds", "projected_minutes"),
                          factor_terms = c("stat", "side", "role", "home_away", "rest", "stale_bucket", "minutes_bucket")) {
  out <- character()
  for (nm in numeric_terms) {
    if (!nm %in% names(train)) next
    v <- suppressWarnings(as.numeric(train[[nm]]))
    if (sum(is.finite(v)) >= 25L && is.finite(stats::sd(v, na.rm = TRUE)) && stats::sd(v, na.rm = TRUE) > 0) {
      out <- c(out, nm)
    }
  }
  for (nm in factor_terms) {
    if (!nm %in% names(train)) next
    v <- stats::na.omit(as.character(train[[nm]]))
    if (length(unique(v)) >= 2L) out <- c(out, nm)
  }
  unique(out)
}

.mg_fit_glm_candidate <- function(name, train, test, terms, max_deviation, selected_by, detail) {
  if (!length(terms)) {
    return(.mg_candidate_unavailable(name, test, "glm_no_terms", detail))
  }
  fit <- tryCatch(
    suppressWarnings(stats::glm(
      stats::as.formula(paste("actual ~", paste(unique(terms), collapse = " + "))),
      family = stats::binomial(),
      data = train,
      control = stats::glm.control(maxit = 50)
    )),
    error = function(e) e
  )
  if (inherits(fit, "error")) {
    return(.mg_candidate_unavailable(name, test, "glm_fit_failed", conditionMessage(fit)))
  }
  pred <- tryCatch(
    suppressWarnings(as.numeric(stats::predict(fit, newdata = test, type = "response"))),
    error = function(e) e
  )
  if (inherits(pred, "error") || length(pred) != nrow(test)) {
    return(.mg_candidate_unavailable(name, test, "glm_predict_failed", if (inherits(pred, "error")) conditionMessage(pred) else "wrong prediction length"))
  }
  pred[!is.finite(pred)] <- test$p_market[!is.finite(pred)]
  .mg_candidate_metrics(name, .mg_apply_dev_cap(pred, test$p_market, max_deviation), test, selected_by, detail)
}

.mg_fit_stat_glm_candidate <- function(train, test, terms, max_deviation, fallback_pred = NULL) {
  p <- if (!is.null(fallback_pred) && length(fallback_pred) == nrow(test)) fallback_pred else test$p_market
  fitted <- character()
  stats <- sort(unique(as.character(test$stat)))
  base_terms <- unique(terms[!grepl("(^stat$|:stat|stat:)", terms)])
  for (st in stats) {
    idx_train <- which(as.character(train$stat) == st)
    idx_test <- which(as.character(test$stat) == st)
    if (length(idx_test) == 0L || length(idx_train) < 100L || length(unique(train$actual[idx_train])) < 2L) next
    tr <- train[idx_train, , drop = FALSE]
    te <- test[idx_test, , drop = FALSE]
    st_terms <- .mg_glm_terms(
      tr,
      numeric_terms = intersect(c("logit_market", "model_minus_market", "raw_minus_market", "line", "odds", "projected_minutes"), base_terms),
      factor_terms = intersect(c("side", "role", "home_away", "rest", "stale_bucket", "minutes_bucket"), base_terms)
    )
    if (!length(st_terms)) next
    fit <- tryCatch(
      suppressWarnings(stats::glm(
        stats::as.formula(paste("actual ~", paste(st_terms, collapse = " + "))),
        family = stats::binomial(),
        data = tr,
        control = stats::glm.control(maxit = 50)
      )),
      error = function(e) NULL
    )
    if (is.null(fit)) next
    pred <- tryCatch(suppressWarnings(as.numeric(stats::predict(fit, newdata = te, type = "response"))), error = function(e) NULL)
    if (is.null(pred) || length(pred) != length(idx_test)) next
    pred[!is.finite(pred)] <- te$p_market[!is.finite(pred)]
    p[idx_test] <- pred
    fitted <- c(fitted, st)
  }
  if (!length(fitted)) {
    return(.mg_candidate_unavailable("residual_glm_stat_models_capped", test, "glm_fit_failed", "no stat-specific model met sample/class requirements"))
  }
  .mg_candidate_metrics(
    "residual_glm_stat_models_capped",
    .mg_apply_dev_cap(p, test$p_market, max_deviation),
    test,
    "time_split_glm_by_stat",
    sprintf("stats=%s cap=%.4f", paste(fitted, collapse = ","), .mg_num(max_deviation)[[1]])
  )
}

.mg_fit_gbm_candidate <- function(train, test, terms, max_deviation) {
  if (!requireNamespace("gbm", quietly = TRUE)) {
    return(.mg_candidate_unavailable("gbm_capped", test, "package_missing", "install gbm to evaluate this candidate"))
  }
  if (!length(terms)) return(.mg_candidate_unavailable("gbm_capped", test, "gbm_no_terms", "no varying features"))
  fit <- tryCatch(
    suppressWarnings(gbm::gbm(
      stats::as.formula(paste("actual ~", paste(unique(terms), collapse = " + "))),
      data = train,
      distribution = "bernoulli",
      n.trees = 400L,
      interaction.depth = 2L,
      shrinkage = 0.03,
      bag.fraction = 0.75,
      train.fraction = 1.0,
      keep.data = FALSE,
      verbose = FALSE
    )),
    error = function(e) e
  )
  if (inherits(fit, "error")) {
    return(.mg_candidate_unavailable("gbm_capped", test, "gbm_fit_failed", conditionMessage(fit)))
  }
  pred <- tryCatch(
    suppressWarnings(as.numeric(gbm::predict.gbm(fit, newdata = test, n.trees = 400L, type = "response"))),
    error = function(e) e
  )
  if (inherits(pred, "error") || length(pred) != nrow(test)) {
    return(.mg_candidate_unavailable("gbm_capped", test, "gbm_predict_failed", if (inherits(pred, "error")) conditionMessage(pred) else "wrong prediction length"))
  }
  pred[!is.finite(pred)] <- test$p_market[!is.finite(pred)]
  .mg_candidate_metrics("gbm_capped", .mg_apply_dev_cap(pred, test$p_market, max_deviation), test, "time_split_gbm_fixed_grid", sprintf("n.trees=400 depth=2 cap=%.4f", .mg_num(max_deviation)[[1]]))
}

.mg_fit_xgboost_candidate <- function(train, test, terms, max_deviation) {
  if (!requireNamespace("xgboost", quietly = TRUE)) {
    return(.mg_candidate_unavailable("xgboost_capped", test, "package_missing", "install xgboost to evaluate this candidate"))
  }
  if (!length(terms)) return(.mg_candidate_unavailable("xgboost_capped", test, "xgboost_no_terms", "no varying features"))
  mm_form <- stats::as.formula(paste("~", paste(unique(terms), collapse = " + ")))
  x_train <- tryCatch(stats::model.matrix(mm_form, data = train), error = function(e) e)
  x_test <- tryCatch(stats::model.matrix(mm_form, data = test), error = function(e) e)
  if (inherits(x_train, "error") || inherits(x_test, "error")) {
    msg <- if (inherits(x_train, "error")) conditionMessage(x_train) else conditionMessage(x_test)
    return(.mg_candidate_unavailable("xgboost_capped", test, "xgboost_matrix_failed", msg))
  }
  missing_cols <- setdiff(colnames(x_train), colnames(x_test))
  if (length(missing_cols)) {
    zeros <- matrix(0, nrow = nrow(x_test), ncol = length(missing_cols))
    colnames(zeros) <- missing_cols
    x_test <- cbind(x_test, zeros)
  }
  extra_cols <- setdiff(colnames(x_test), colnames(x_train))
  if (length(extra_cols)) x_test <- x_test[, setdiff(colnames(x_test), extra_cols), drop = FALSE]
  x_test <- x_test[, colnames(x_train), drop = FALSE]
  fit <- tryCatch(
    suppressWarnings(xgboost::xgb.train(
      params = list(objective = "binary:logistic", eval_metric = "logloss", max_depth = 2L,
                    eta = 0.05, subsample = 0.80, colsample_bytree = 0.80),
      data = xgboost::xgb.DMatrix(data = x_train, label = as.numeric(train$actual)),
      nrounds = 250L,
      verbose = 0L
    )),
    error = function(e) e
  )
  if (inherits(fit, "error")) {
    return(.mg_candidate_unavailable("xgboost_capped", test, "xgboost_fit_failed", conditionMessage(fit)))
  }
  pred <- tryCatch(
    suppressWarnings(as.numeric(stats::predict(fit, xgboost::xgb.DMatrix(data = x_test)))),
    error = function(e) e
  )
  if (inherits(pred, "error") || length(pred) != nrow(test)) {
    return(.mg_candidate_unavailable("xgboost_capped", test, "xgboost_predict_failed", if (inherits(pred, "error")) conditionMessage(pred) else "wrong prediction length"))
  }
  pred[!is.finite(pred)] <- test$p_market[!is.finite(pred)]
  .mg_candidate_metrics("xgboost_capped", .mg_apply_dev_cap(pred, test$p_market, max_deviation), test, "time_split_xgboost_fixed_grid", sprintf("nrounds=250 depth=2 cap=%.4f", .mg_num(max_deviation)[[1]]))
}

market_governance_candidate_search <- function(bt_norm,
                                               weights = get0("MARKET_GOVERNANCE_WEIGHT_GRID", ifnotfound = c(0, 0.02, 0.05, seq(0.10, 0.50, by = 0.05)), inherits = TRUE),
                                               max_deviation = get0("MARKET_GOVERNANCE_MAX_DEVIATION", ifnotfound = 0.015, inherits = TRUE),
                                               min_train = 500L,
                                               min_test = 250L) {
  dat <- tibble::as_tibble(bt_norm %||% tibble::tibble())
  if (nrow(dat) == 0L || !"game_date" %in% names(dat)) {
    return(tibble::tibble(
      candidate = "unavailable", selected_by = "missing_oos_backtest", detail = "no normalized rows",
      n = 0L, model_brier = NA_real_, market_brier = NA_real_, delta = NA_real_,
      model_logloss = NA_real_, market_logloss = NA_real_, logloss_delta = NA_real_,
      ece = NA_real_, mce = NA_real_, calibration_slope = NA_real_,
      calibration_intercept = NA_real_, brier_reliability = NA_real_,
      brier_resolution = NA_real_, brier_uncertainty = NA_real_,
      brier_skill_vs_market = NA_real_, professional_ready = FALSE
    ))
  }
  dat <- dat |>
    dplyr::filter(is.finite(p_market), is.finite(p_model), actual %in% c(0, 1), !is.na(game_date)) |>
    dplyr::arrange(game_date)
  min_train <- suppressWarnings(as.integer(min_train))
  min_test <- suppressWarnings(as.integer(min_test))
  if (!is.finite(min_train) || min_train < 1L) min_train <- 500L
  if (!is.finite(min_test) || min_test < 1L) min_test <- 250L
  if (nrow(dat) < (min_train + min_test)) {
    return(tibble::tibble(
      candidate = "unavailable", selected_by = "insufficient_oos_rows",
      detail = sprintf("rows=%d min_required=%d", nrow(dat), min_train + min_test),
      n = nrow(dat), model_brier = NA_real_, market_brier = .mg_brier(dat$p_market, dat$actual),
      delta = NA_real_, model_logloss = NA_real_, market_logloss = .mg_logloss(dat$p_market, dat$actual),
      logloss_delta = NA_real_, ece = NA_real_, mce = NA_real_,
      calibration_slope = NA_real_, calibration_intercept = NA_real_,
      brier_reliability = NA_real_, brier_resolution = NA_real_,
      brier_uncertainty = NA_real_, brier_skill_vs_market = NA_real_,
      professional_ready = FALSE
    ))
  }

  split_idx <- max(min_train, floor(nrow(dat) * 0.70))
  split_idx <- min(split_idx, nrow(dat) - min_test)
  train <- dat[seq_len(split_idx), , drop = FALSE]
  test <- dat[(split_idx + 1L):nrow(dat), , drop = FALSE]
  weights <- sort(unique(.mg_num(weights)))
  weights <- weights[is.finite(weights) & weights >= 0 & weights <= 1]
  if (length(weights) == 0L) weights <- c(0, 0.02, 0.05, seq(0.10, 0.50, by = 0.05))

  pick_w <- function(d, cap = max_deviation) {
    if (nrow(d) < 100L) return(0)
    grid <- dplyr::bind_rows(lapply(weights, function(w) {
      p <- .mg_apply_dev_cap((1 - w) * d$p_market + w * d$p_model, d$p_market, cap)
      tibble::tibble(w = w, brier = .mg_brier(p, d$actual))
    }))
    best <- dplyr::arrange(grid, brier, w) |> dplyr::slice(1)
    market_b <- .mg_brier(d$p_market, d$actual)
    if (is.finite(best$brier[[1]]) && is.finite(market_b) && best$brier[[1]] < market_b) best$w[[1]] else 0
  }

  w_all <- pick_w(train)
  rows <- list(
    .mg_candidate_metrics("market_only", test$p_market, test, "baseline", "final_prob=market_no_vig_prob"),
    .mg_candidate_metrics("current_model_capped", .mg_apply_dev_cap(test$p_model, test$p_market, max_deviation), test, "existing_model", sprintf("cap=%.4f", .mg_num(max_deviation)[[1]])),
    .mg_candidate_metrics("blend_overall_capped", .mg_apply_dev_cap((1 - w_all) * test$p_market + w_all * test$p_model, test$p_market, max_deviation), test, "oos_train_brier_grid", sprintf("w=%.3f cap=%.4f", w_all, .mg_num(max_deviation)[[1]]))
  )

  for (cap in c(0.010, 0.015, 0.025)) {
    w_cap <- pick_w(train, cap = cap)
    rows[[length(rows) + 1L]] <- .mg_candidate_metrics(
      sprintf("blend_overall_cap_%03d", as.integer(round(cap * 1000))),
      .mg_apply_dev_cap((1 - w_cap) * test$p_market + w_cap * test$p_model, test$p_market, cap),
      test,
      "oos_train_brier_grid_cap_sweep",
      sprintf("w=%.3f cap=%.4f", w_cap, cap)
    )
  }

  if ("stat_side" %in% names(train)) {
    keys <- unique(as.character(train$stat_side))
    key_w <- stats::setNames(vapply(keys, function(k) pick_w(train[as.character(train$stat_side) == k, , drop = FALSE]), numeric(1)), keys)
    w_vec <- key_w[as.character(test$stat_side)]
    w_vec[!is.finite(w_vec)] <- w_all
    p_ss <- .mg_apply_dev_cap((1 - w_vec) * test$p_market + w_vec * test$p_model, test$p_market, max_deviation)
    rows[[length(rows) + 1L]] <- .mg_candidate_metrics(
      "blend_stat_side_capped", p_ss, test, "oos_train_brier_grid_by_stat_side",
      sprintf("groups=%d fallback_w=%.3f cap=%.4f", length(keys), w_all, .mg_num(max_deviation)[[1]])
    )
  }

  glm_pred <- NULL
  if (nrow(train) >= min_train && length(unique(train$actual)) == 2L) {
    frames <- .mg_prepare_candidate_frames(train, test)
    train_glm <- frames$train
    test_glm <- frames$test
    base_terms <- .mg_glm_terms(train_glm)
    rows[[length(rows) + 1L]] <- .mg_fit_glm_candidate(
      "residual_glm_capped",
      train_glm,
      test_glm,
      base_terms,
      max_deviation,
      "time_split_glm_logit_market",
      sprintf("terms=%s cap=%.4f", paste(base_terms, collapse = ","), .mg_num(max_deviation)[[1]])
    )

    spline_terms <- unique(c(
      if ("logit_market" %in% base_terms) "splines::ns(logit_market, df = 3)" else character(),
      if ("model_minus_market" %in% base_terms) "splines::ns(model_minus_market, df = 3)" else character(),
      setdiff(base_terms, c("logit_market", "model_minus_market"))
    ))
    rows[[length(rows) + 1L]] <- .mg_fit_glm_candidate(
      "residual_glm_spline_capped",
      train_glm,
      test_glm,
      spline_terms,
      max_deviation,
      "time_split_glm_splines",
      sprintf("terms=%s cap=%.4f", paste(spline_terms, collapse = ","), .mg_num(max_deviation)[[1]])
    )

    interaction_terms <- base_terms
    if ("logit_market" %in% base_terms && "side" %in% base_terms) interaction_terms <- c(interaction_terms, "logit_market:side")
    if ("model_minus_market" %in% base_terms && "stat" %in% base_terms) interaction_terms <- c(interaction_terms, "model_minus_market:stat")
    if ("line" %in% base_terms && "stat" %in% base_terms) interaction_terms <- c(interaction_terms, "line:stat")
    rows[[length(rows) + 1L]] <- .mg_fit_glm_candidate(
      "residual_glm_interactions_capped",
      train_glm,
      test_glm,
      unique(interaction_terms),
      max_deviation,
      "time_split_glm_interactions",
      sprintf("terms=%s cap=%.4f", paste(unique(interaction_terms), collapse = ","), .mg_num(max_deviation)[[1]])
    )

    overall_fit <- tryCatch(
      suppressWarnings(stats::glm(
        stats::as.formula(paste("actual ~", paste(unique(base_terms), collapse = " + "))),
        family = stats::binomial(),
        data = train_glm,
        control = stats::glm.control(maxit = 50)
      )),
      error = function(e) NULL
    )
    if (!is.null(overall_fit)) {
      glm_pred <- tryCatch(suppressWarnings(as.numeric(stats::predict(overall_fit, newdata = test_glm, type = "response"))), error = function(e) NULL)
      if (!is.null(glm_pred) && length(glm_pred) == nrow(test_glm)) {
        glm_pred[!is.finite(glm_pred)] <- test_glm$p_market[!is.finite(glm_pred)]
      } else {
        glm_pred <- NULL
      }
    }

    rows[[length(rows) + 1L]] <- .mg_fit_stat_glm_candidate(
      train_glm,
      test_glm,
      base_terms,
      max_deviation,
      fallback_pred = glm_pred
    )

    ml_terms <- .mg_glm_terms(
      train_glm,
      numeric_terms = c("logit_market", "model_minus_market", "raw_minus_market", "abs_model_minus_market", "line", "odds", "projected_minutes"),
      factor_terms = c("stat", "side", "role", "home_away", "rest", "stale_bucket", "minutes_bucket", "line_bucket", "odds_bucket", "bookmaker", "source")
    )
    rows[[length(rows) + 1L]] <- .mg_fit_gbm_candidate(train_glm, test_glm, ml_terms, max_deviation)
    rows[[length(rows) + 1L]] <- .mg_fit_xgboost_candidate(train_glm, test_glm, ml_terms, max_deviation)
  } else {
    rows[[length(rows) + 1L]] <- .mg_candidate_unavailable("residual_glm_capped", test, "insufficient_oos_rows", "not enough train rows or only one target class")
    rows[[length(rows) + 1L]] <- .mg_candidate_unavailable("residual_glm_spline_capped", test, "insufficient_oos_rows", "not enough train rows or only one target class")
    rows[[length(rows) + 1L]] <- .mg_candidate_unavailable("residual_glm_interactions_capped", test, "insufficient_oos_rows", "not enough train rows or only one target class")
    rows[[length(rows) + 1L]] <- .mg_candidate_unavailable("residual_glm_stat_models_capped", test, "insufficient_oos_rows", "not enough train rows or only one target class")
    rows[[length(rows) + 1L]] <- .mg_candidate_unavailable("gbm_capped", test, "insufficient_oos_rows", "not enough train rows or only one target class")
    rows[[length(rows) + 1L]] <- .mg_candidate_unavailable("xgboost_capped", test, "insufficient_oos_rows", "not enough train rows or only one target class")
  }

  out <- dplyr::bind_rows(rows) |>
    dplyr::mutate(
      train_rows = nrow(train),
      test_rows = nrow(test),
      train_start = as.character(min(train$game_date, na.rm = TRUE)),
      train_end = as.character(max(train$game_date, na.rm = TRUE)),
      test_start = as.character(min(test$game_date, na.rm = TRUE)),
      test_end = as.character(max(test$game_date, na.rm = TRUE))
    ) |>
    dplyr::arrange(model_brier, model_logloss)
  out
}

market_governance_professional_readiness <- function(core, segments, tier, candidates) {
  core <- tibble::as_tibble(core %||% tibble::tibble())
  segments <- tibble::as_tibble(segments %||% tibble::tibble())
  tier <- tibble::as_tibble(tier %||% tibble::tibble())
  candidates <- tibble::as_tibble(candidates %||% tibble::tibble())
  overall <- if (nrow(core) > 0 && "scope" %in% names(core)) core[core$scope == "overall", , drop = FALSE] else core[1, , drop = FALSE]
  if (nrow(overall) == 0L) overall <- tibble::tibble()
  best <- if (nrow(candidates) > 0L && "model_brier" %in% names(candidates)) dplyr::arrange(candidates, model_brier, model_logloss) |> dplyr::slice(1) else tibble::tibble()
  blocked_segments <- if (nrow(segments) > 0L && "Action" %in% names(segments)) sum(as.character(segments$Action) == "BLOCK", na.rm = TRUE) else NA_integer_
  tier_pass <- nrow(tier) > 0L && any(as.character(tier$verdict %||% character()) == "PASS", na.rm = TRUE)
  ready <- nrow(overall) > 0L &&
    is.finite(overall$model_brier[[1]]) && is.finite(overall$market_brier[[1]]) && overall$model_brier[[1]] < overall$market_brier[[1]] &&
    is.finite(overall$model_logloss[[1]]) && is.finite(overall$market_logloss[[1]]) && overall$model_logloss[[1]] < overall$market_logloss[[1]] &&
    is.finite(overall$brier_skill_vs_market[[1]]) && overall$brier_skill_vs_market[[1]] > 0 &&
    is.finite(overall$calibration_slope[[1]]) && overall$calibration_slope[[1]] >= get0("PUBLISH_CALIBRATION_SLOPE_MIN", ifnotfound = 0.80, inherits = TRUE) &&
    overall$calibration_slope[[1]] <= get0("PUBLISH_CALIBRATION_SLOPE_MAX", ifnotfound = 1.20, inherits = TRUE) &&
    is.finite(overall$ece[[1]]) && overall$ece[[1]] <= get0("PUBLISH_ECE_MAX", ifnotfound = 0.025, inherits = TRUE) &&
    isTRUE(tier_pass) &&
    is.finite(blocked_segments) && blocked_segments == 0L
  tibble::tibble(
    metric = c(
      "professional_readiness",
      "best_candidate",
      "overall_model_brier",
      "overall_market_brier",
      "overall_model_logloss",
      "overall_market_logloss",
      "brier_skill_vs_market",
      "ece",
      "calibration_slope",
      "blocked_segments",
      "tier_clv_roi_pass",
      "reason"
    ),
    value = c(
      ifelse(isTRUE(ready), "YES", "NO"),
      as.character(best$candidate[[1]] %||% "unavailable"),
      as.character(overall$model_brier[[1]] %||% NA_real_),
      as.character(overall$market_brier[[1]] %||% NA_real_),
      as.character(overall$model_logloss[[1]] %||% NA_real_),
      as.character(overall$market_logloss[[1]] %||% NA_real_),
      as.character(overall$brier_skill_vs_market[[1]] %||% NA_real_),
      as.character(overall$ece[[1]] %||% NA_real_),
      as.character(overall$calibration_slope[[1]] %||% NA_real_),
      as.character(blocked_segments %||% NA_integer_),
      as.character(isTRUE(tier_pass)),
      ifelse(isTRUE(ready), "all_governance_gates_pass", "one_or_more_governance_gates_fail")
    )
  )
}

market_governance_raw_probability_defects <- function(player_props) {
  pp <- tibble::as_tibble(player_props %||% tibble::tibble())
  if (nrow(pp) == 0L) return(tibble::tibble())
  raw <- .mg_prob_pick(pp, c("raw_model_prob", "p_model_raw", "prob_over", "prob_over_model_for_blend"))$value
  status <- tolower(trimws(as.character(
    if ("player_status" %in% names(pp)) pp$player_status else if ("status" %in% names(pp)) pp$status else NA_character_
  )))
  mins <- .mg_prob_pick(pp, c("projected_minutes", "minutes_projection", "proj_minutes", "minutes"))$value
  inactive_flag <- rep(FALSE, nrow(pp))
  for (nm in intersect(c("is_inactive", "inactive", "no_minutes_projection"), names(pp))) {
    inactive_flag <- inactive_flag | (tolower(as.character(pp[[nm]])) %in% c("true", "t", "1", "yes"))
  }
  inactive_status <- status %in% c("out", "inactive", "no minutes projection", "no_minutes_projection", "no minutes", "no_minutes")
  inactive_minutes <- is.finite(mins) & mins <= 0
  active <- !(inactive_flag | inactive_status | inactive_minutes)
  bad <- active & is.finite(raw) & (raw <= 0.01 | raw >= 0.99)
  if (!any(bad, na.rm = TRUE)) return(tibble::tibble())
  pp[bad, , drop = FALSE] |>
    dplyr::mutate(
      raw_probability = raw[bad],
      defect_code = "RAW_PROB_DEFECT",
      defect_reason = "active player prop raw probability <=0.01 or >=0.99"
    ) |>
    dplyr::select(dplyr::any_of(c(
      "defect_code", "defect_reason", "game_id", "event_id", "player_id", "player_name",
      "stat_type", "stat", "line", "bookmaker", "player_status", "status",
      "projected_minutes", "minutes_projection", "raw_probability"
    )))
}

.mg_block_boot_lower <- function(x, seed = 42L, n_boot = 1000L, block = 14L, probs = 0.05) {
  x <- .mg_num(x)
  x <- x[is.finite(x)]
  if (length(x) < 25L) return(NA_real_)
  block <- suppressWarnings(as.integer(block))
  if (!is.finite(block) || block < 1L) block <- 14L
  n_boot <- suppressWarnings(as.integer(n_boot))
  if (!is.finite(n_boot) || n_boot < 100L) n_boot <- 1000L
  set.seed(as.integer(seed))
  n <- length(x)
  starts <- seq_len(n)
  vals <- numeric(n_boot)
  for (i in seq_len(n_boot)) {
    idx <- integer(0)
    while (length(idx) < n) {
      s <- sample(starts, 1L)
      idx <- c(idx, ((s - 1L) + seq_len(block) - 1L) %% n + 1L)
    }
    idx <- idx[seq_len(n)]
    vals[[i]] <- mean(x[idx], na.rm = TRUE)
  }
  as.numeric(stats::quantile(vals, probs = probs, na.rm = TRUE, names = FALSE))
}

market_governance_tier_roi_clv <- function(clv_log_file = get0("CLV_LOG_FILE", ifnotfound = file.path("run_logs", "clv_log.csv"), inherits = TRUE),
                                           seed = 42L) {
  if (is.null(clv_log_file) || !nzchar(as.character(clv_log_file)) || !file.exists(as.character(clv_log_file))) {
    return(tibble::tibble(
      tier = "missing", n = 0L, mean_clv_bps = NA_real_, median_clv_bps = NA_real_,
      rolling_250_mean_clv_bps = NA_real_, clv_lower_95 = NA_real_,
      mean_roi = NA_real_, roi_lower_95 = NA_real_, max_drawdown = NA_real_,
      realized_profit_units = NA_real_, expected_profit_units = NA_real_,
      verdict = "BLOCK", reason = "missing_clv_log"
    ))
  }
  df <- tryCatch(utils::read.csv(as.character(clv_log_file), stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0L) {
    return(tibble::tibble(
      tier = "missing", n = 0L, mean_clv_bps = NA_real_, median_clv_bps = NA_real_,
      rolling_250_mean_clv_bps = NA_real_, clv_lower_95 = NA_real_,
      mean_roi = NA_real_, roi_lower_95 = NA_real_, max_drawdown = NA_real_,
      realized_profit_units = NA_real_, expected_profit_units = NA_real_,
      verdict = "BLOCK", reason = "empty_clv_log"
    ))
  }
  df <- tibble::as_tibble(df)
  tier <- if ("recommendation_tier" %in% names(df)) df$recommendation_tier else if ("tier" %in% names(df)) df$tier else "all"
  clv <- if ("clv_bps" %in% names(df)) .mg_num(df$clv_bps) else if ("closing_side_prob" %in% names(df) && "recommendation_side_prob" %in% names(df)) {
    10000 * (.mg_num(df$closing_side_prob) - .mg_num(df$recommendation_side_prob))
  } else {
    rep(NA_real_, nrow(df))
  }
  roi <- if ("roi" %in% names(df)) .mg_num(df$roi) else if ("profit_units" %in% names(df)) .mg_num(df$profit_units) else rep(NA_real_, nrow(df))
  exp_profit <- if ("expected_profit_units" %in% names(df)) .mg_num(df$expected_profit_units) else if ("ev" %in% names(df)) .mg_num(df$ev) else rep(NA_real_, nrow(df))
  work <- tibble::tibble(tier = as.character(tier), clv_bps = clv, roi = roi, expected_profit_units = exp_profit) |>
    dplyr::filter(is.finite(clv_bps) | is.finite(roi))
  if (nrow(work) == 0L) {
    return(tibble::tibble(
      tier = "missing", n = 0L, mean_clv_bps = NA_real_, median_clv_bps = NA_real_,
      rolling_250_mean_clv_bps = NA_real_, clv_lower_95 = NA_real_,
      mean_roi = NA_real_, roi_lower_95 = NA_real_, max_drawdown = NA_real_,
      realized_profit_units = NA_real_, expected_profit_units = NA_real_,
      verdict = "BLOCK", reason = "no_finite_clv_or_roi"
    ))
  }
  min_n <- suppressWarnings(as.integer(get0("MARKET_GOVERNANCE_MIN_TIER_ROWS", ifnotfound = 50L, inherits = TRUE)))
  if (!is.finite(min_n) || min_n < 1L) min_n <- 50L
  tier_names <- unique(c("all", sort(unique(work$tier))))
  rows <- lapply(tier_names, function(tier_name) {
    d <- if (identical(tier_name, "all")) work else work[work$tier == tier_name, , drop = FALSE]
    roi_vec <- d$roi[is.finite(d$roi)]
    eq <- cumsum(ifelse(is.finite(d$roi), d$roi, 0))
    dd <- if (length(eq) > 0L) min(eq - cummax(c(0, eq)[seq_along(eq)]), na.rm = TRUE) else NA_real_
    r250 <- if (nrow(d) >= 250L) mean(tail(d$clv_bps[is.finite(d$clv_bps)], 250), na.rm = TRUE) else NA_real_
    clv_lower <- .mg_block_boot_lower(d$clv_bps, seed = seed + nchar(tier_name), probs = 0.05)
    roi_lower <- .mg_block_boot_lower(roi_vec, seed = seed + nchar(tier_name) + 17L, probs = 0.05)
    pass <- nrow(d) >= min_n && is.finite(mean(d$clv_bps, na.rm = TRUE)) &&
      mean(d$clv_bps, na.rm = TRUE) > 0 && is.finite(clv_lower) && clv_lower > 0 &&
      is.finite(mean(roi_vec, na.rm = TRUE)) && mean(roi_vec, na.rm = TRUE) > 0 &&
      is.finite(roi_lower) && roi_lower >= 0
    tibble::tibble(
      tier = tier_name,
      n = as.integer(nrow(d)),
      mean_clv_bps = mean(d$clv_bps, na.rm = TRUE),
      median_clv_bps = stats::median(d$clv_bps, na.rm = TRUE),
      rolling_250_mean_clv_bps = r250,
      clv_lower_95 = clv_lower,
      mean_roi = mean(roi_vec, na.rm = TRUE),
      roi_lower_95 = roi_lower,
      max_drawdown = dd,
      realized_profit_units = sum(roi_vec, na.rm = TRUE),
      expected_profit_units = sum(d$expected_profit_units, na.rm = TRUE),
      verdict = ifelse(pass, "PASS", "BLOCK"),
      reason = ifelse(pass, "tier_clv_roi_pass", ifelse(nrow(d) < min_n, "insufficient_tier_sample", "tier_clv_roi_fail"))
    )
  })
  dplyr::bind_rows(rows)
}

.mg_write_csv <- function(df, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  tmp <- paste0(path, ".tmp")
  utils::write.csv(df, tmp, row.names = FALSE)
  ok <- file.rename(tmp, path)
  if (!isTRUE(ok)) {
    file.copy(tmp, path, overwrite = TRUE)
    unlink(tmp, force = TRUE)
  }
  invisible(path)
}

write_market_governance_artifacts <- function(bt = NULL,
                                              player_props = NULL,
                                              output_dir = .mg_output_dir(),
                                              clv_log_file = get0("CLV_LOG_FILE", ifnotfound = file.path("run_logs", "clv_log.csv"), inherits = TRUE),
                                              seed = 42L) {
  output_dir <- as.character(output_dir %||% "output")
  bt_norm <- market_governance_normalize_backtest(bt %||% tibble::tibble())
  core <- market_governance_core_metrics(bt_norm)
  segments <- market_governance_segment_audit(bt_norm)
  weights <- market_governance_blend_weights(bt_norm)
  candidates <- market_governance_candidate_search(bt_norm)
  defects <- market_governance_raw_probability_defects(player_props %||% tibble::tibble())
  if (nrow(defects) == 0L) {
    defects <- tibble::tibble(defect_code = character(), defect_reason = character(), raw_probability = numeric())
  }
  tier <- market_governance_tier_roi_clv(clv_log_file = clv_log_file, seed = seed)
  risk <- tibble::tibble(
    metric = c("top_tier_clv_roi_gate", "active_raw_probability_defects", "blocked_segments"),
    value = c(
      as.character(any((tier$verdict %||% character()) == "PASS", na.rm = TRUE)),
      as.character(nrow(defects)),
      as.character(sum((segments$Action %||% character()) == "BLOCK", na.rm = TRUE))
    )
  )
  readiness <- market_governance_professional_readiness(core, segments, tier, candidates)
  .mg_write_csv(core, file.path(output_dir, "market_edge_validation_latest.csv"))
  .mg_write_csv(segments, file.path(output_dir, "segment_brier_audit_latest.csv"))
  .mg_write_csv(weights, file.path(output_dir, "residual_blend_weights_latest.csv"))
  .mg_write_csv(candidates, file.path(output_dir, "professional_readiness_candidates_latest.csv"))
  .mg_write_csv(defects, file.path(output_dir, "raw_probability_defects_latest.csv"))
  .mg_write_csv(tier, file.path(output_dir, "tier_roi_clv_latest.csv"))
  .mg_write_csv(risk, file.path(output_dir, "risk_staking_latest.csv"))
  .mg_write_csv(readiness, file.path(output_dir, "professional_readiness_latest.csv"))
  md_path <- file.path(output_dir, "professional_readiness_latest.md")
  md <- c(
    "# Professional Readiness",
    "",
    sprintf("- verdict: **%s**", readiness$value[readiness$metric == "professional_readiness"] %||% "NO"),
    sprintf("- best_candidate: %s", readiness$value[readiness$metric == "best_candidate"] %||% "unavailable"),
    sprintf("- model_brier_vs_market: %s vs %s",
            readiness$value[readiness$metric == "overall_model_brier"] %||% "NA",
            readiness$value[readiness$metric == "overall_market_brier"] %||% "NA"),
    sprintf("- model_logloss_vs_market: %s vs %s",
            readiness$value[readiness$metric == "overall_model_logloss"] %||% "NA",
            readiness$value[readiness$metric == "overall_market_logloss"] %||% "NA"),
    sprintf("- brier_skill_vs_market: %s", readiness$value[readiness$metric == "brier_skill_vs_market"] %||% "NA"),
    sprintf("- ece: %s", readiness$value[readiness$metric == "ece"] %||% "NA"),
    sprintf("- calibration_slope: %s", readiness$value[readiness$metric == "calibration_slope"] %||% "NA"),
    sprintf("- blocked_segments: %s", readiness$value[readiness$metric == "blocked_segments"] %||% "NA"),
    sprintf("- tier_clv_roi_pass: %s", readiness$value[readiness$metric == "tier_clv_roi_pass"] %||% "FALSE"),
    "",
    "State A and staking remain blocked unless every market-relative governance gate passes."
  )
  dir.create(dirname(md_path), recursive = TRUE, showWarnings = FALSE)
  writeLines(md, md_path, useBytes = TRUE)
  list(core = core, segments = segments, weights = weights, candidates = candidates, defects = defects, tier = tier, risk = risk, readiness = readiness)
}

market_governance_gate <- function(artifacts,
                                   require_artifacts = get0("PUBLISH_REQUIRE_MARKET_GOVERNANCE_ARTIFACTS", ifnotfound = TRUE, inherits = TRUE),
                                   slope_min = get0("PUBLISH_CALIBRATION_SLOPE_MIN", ifnotfound = 0.80, inherits = TRUE),
                                   slope_max = get0("PUBLISH_CALIBRATION_SLOPE_MAX", ifnotfound = 1.20, inherits = TRUE),
                                   ece_max = get0("PUBLISH_ECE_MAX", ifnotfound = 0.025, inherits = TRUE)) {
  reasons <- character()
  critical <- character()
  codes <- character()
  core <- tibble::as_tibble(artifacts$core %||% tibble::tibble())
  segments <- tibble::as_tibble(artifacts$segments %||% tibble::tibble())
  defects <- tibble::as_tibble(artifacts$defects %||% tibble::tibble())
  tier <- tibble::as_tibble(artifacts$tier %||% tibble::tibble())
  if (nrow(core) == 0L || nrow(segments) == 0L || nrow(tier) == 0L) {
    reasons <- c(reasons, "[ARTIFACT_STALE] Required market governance artifacts missing or empty.")
    codes <- c(codes, "ARTIFACT_STALE")
    if (isTRUE(require_artifacts)) critical <- c(critical, "Required market governance artifacts missing or empty.")
  }
  rr <- core[core$scope == "overall", , drop = FALSE]
  if (nrow(rr) == 0L) rr <- core[1, , drop = FALSE]
  if (nrow(rr) > 0L) {
    if (!is.finite(rr$model_brier[[1]]) || !is.finite(rr$market_brier[[1]]) || rr$model_brier[[1]] >= rr$market_brier[[1]]) {
      reasons <- c(reasons, sprintf("[MARKET_BRIER_FAIL] model_brier=%s market_brier=%s",
                                    as.character(rr$model_brier[[1]]), as.character(rr$market_brier[[1]])))
      codes <- c(codes, "MARKET_BRIER_FAIL")
    }
    if (!is.finite(rr$model_logloss[[1]]) || !is.finite(rr$market_logloss[[1]]) || rr$model_logloss[[1]] >= rr$market_logloss[[1]]) {
      reasons <- c(reasons, sprintf("[MARKET_LOGLOSS_FAIL] model_logloss=%s market_logloss=%s",
                                    as.character(rr$model_logloss[[1]]), as.character(rr$market_logloss[[1]])))
      codes <- c(codes, "MARKET_LOGLOSS_FAIL")
    }
    if (!is.finite(rr$brier_skill_vs_market[[1]]) || rr$brier_skill_vs_market[[1]] <= 0) {
      reasons <- c(reasons, sprintf("[BSS_MARKET_FAIL] brier_skill_vs_market=%s", as.character(rr$brier_skill_vs_market[[1]])))
      codes <- c(codes, "BSS_MARKET_FAIL")
    }
    if (!is.finite(rr$calibration_slope[[1]]) || rr$calibration_slope[[1]] < slope_min || rr$calibration_slope[[1]] > slope_max) {
      reasons <- c(reasons, sprintf("[CALIBRATION_FAIL] calibration_slope=%s outside [%.2f, %.2f]",
                                    as.character(rr$calibration_slope[[1]]), slope_min, slope_max))
      codes <- c(codes, "CALIBRATION_FAIL")
    }
    if (!is.finite(rr$ece[[1]]) || rr$ece[[1]] > ece_max) {
      reasons <- c(reasons, sprintf("[ECE_FAIL] ece=%s max=%.3f", as.character(rr$ece[[1]]), ece_max))
      codes <- c(codes, "ECE_FAIL")
    }
  }
  if (nrow(defects) > 0L) {
    reasons <- c(reasons, sprintf("[RAW_PROB_DEFECT] %d active player prop raw probability defects.", nrow(defects)))
    critical <- c(critical, sprintf("%d active player prop raw probability defects.", nrow(defects)))
    codes <- c(codes, "RAW_PROB_DEFECT")
  }
  blocked_segments <- if (nrow(segments) > 0L) sum(as.character(segments$Action %||% character()) == "BLOCK", na.rm = TRUE) else 0L
  if (blocked_segments > 0L) {
    reasons <- c(reasons, sprintf("[SEGMENT_BLOCK] %d validation segments are BLOCK.", blocked_segments))
    codes <- c(codes, "SEGMENT_BLOCK")
  }
  points_rows <- if (nrow(segments) > 0L) segments[grepl("^stat=points|^stat_side=points_", as.character(segments$Segment)), , drop = FALSE] else tibble::tibble()
  if (nrow(points_rows) > 0L && any(as.character(points_rows$Action) %in% c("BLOCK", "MARKET_ONLY", "SHRINK_TO_MARKET"), na.rm = TRUE)) {
    reasons <- c(reasons, "[POINTS_QUARANTINE] Points props are research-only until their segment beats market and calibrates.")
    codes <- c(codes, "POINTS_QUARANTINE")
  }
  tier_check <- tier
  if (nrow(tier_check) > 0L && "tier" %in% names(tier_check)) {
    tier_check <- tier_check[!is.na(tier_check$tier) & nzchar(as.character(tier_check$tier)), , drop = FALSE]
  }
  tier_failed <- nrow(tier_check) == 0L ||
    any(as.character(tier_check$verdict %||% rep("BLOCK", nrow(tier_check))) != "PASS", na.rm = TRUE)
  if (isTRUE(tier_failed)) {
    fail_reasons <- unique(as.character(tier_check$reason %||% "missing"))
    fail_reasons <- fail_reasons[!is.na(fail_reasons) & nzchar(fail_reasons)]
    reasons <- c(reasons, sprintf("[CLV_FAIL] CLV/ROI tier gate failed (%s).", paste(fail_reasons %||% "missing", collapse = ",")))
    codes <- c(codes, "CLV_FAIL", "ROI_FAIL")
  }
  list(
    ok = length(reasons) == 0L,
    critical = unique(critical),
    reasons = unique(reasons),
    codes = unique(codes),
    raw_probability_defect_count = as.integer(nrow(defects)),
    blocked_segment_count = as.integer(blocked_segments),
    artifacts = artifacts
  )
}

apply_market_governance_blend_to_results <- function(results,
                                                     governance = NULL,
                                                     default_w = get0("MARKET_GOVERNANCE_DEFAULT_WEIGHT", ifnotfound = 0, inherits = TRUE),
                                                     max_deviation = get0("MARKET_GOVERNANCE_MAX_DEVIATION", ifnotfound = 0.015, inherits = TRUE)) {
  if (is.null(results) || !is.list(results)) return(results)
  max_deviation <- .mg_num(max_deviation)[[1]]
  if (!is.finite(max_deviation) || max_deviation <= 0) max_deviation <- 0.015
  default_w <- .mg_num(default_w)[[1]]
  if (!is.finite(default_w) || default_w < 0) default_w <- 0
  weights <- tibble::as_tibble((governance$artifacts %||% governance)$weights %||% tibble::tibble())
  weight_for_stat <- function(stat) {
    st <- tolower(as.character(stat %||% "overall"))
    if (nrow(weights) > 0 && all(c("stat", "selected_w") %in% names(weights))) {
      hit <- weights[tolower(as.character(weights$stat)) == st, , drop = FALSE]
      if (nrow(hit) == 0L) hit <- weights[tolower(as.character(weights$stat)) == "overall", , drop = FALSE]
      if (nrow(hit) > 0L && is.finite(.mg_num(hit$selected_w[[1]]))) return(max(0, min(1, .mg_num(hit$selected_w[[1]]))))
    }
    default_w
  }
  apply_df <- function(df) {
    if (is.null(df) || !is.data.frame(df) || nrow(df) == 0L) return(df)
    out <- tibble::as_tibble(df)
    market <- .mg_no_vig_over(out)
    model <- .mg_prob_pick(out, c("prob_over_recal", "prob_over_cal", "blended_prob_over", "prob_over", "raw_model_prob"))$value
    stat <- if ("stat_type" %in% names(out)) out$stat_type else if ("stat" %in% names(out)) out$stat else "overall"
    w <- vapply(stat, weight_for_stat, numeric(1))
    ifelse_points <- tolower(as.character(stat)) == "points"
    w[ifelse_points & !is.finite(w)] <- 0
    raw_final <- (1 - w) * market + w * .mg_clamp(model)
    delta <- raw_final - market
    capped_delta <- pmax(pmin(delta, max_deviation), -max_deviation)
    final <- .mg_clamp(market + capped_delta)
    changed <- is.finite(final) & is.finite(model)
    if (any(changed)) {
      out$market_governance_weight <- w
      out$market_governance_max_deviation <- max_deviation
      out$market_governance_deviation_cap_applied <- is.finite(delta) & abs(delta) > max_deviation
      out$market_governance_final_prob_over <- final
      out$prob_over_recal <- final
      out$blended_prob_over <- final
      out$prob_under_recal <- 1 - final
      out$blended_prob_under <- 1 - final
      over_odds <- .mg_prob_pick(out, c("over_odds", "odds_over"))$value
      under_odds <- .mg_prob_pick(out, c("under_odds", "odds_under"))$value
      dec_o <- .mg_american_to_decimal(over_odds)
      dec_u <- .mg_american_to_decimal(under_odds)
      out$ev_over <- ifelse(is.finite(dec_o), final * (dec_o - 1) - (1 - final), out$ev_over %||% NA_real_)
      out$ev_under <- ifelse(is.finite(dec_u), (1 - final) * (dec_u - 1) - final, out$ev_under %||% NA_real_)
    }
    out
  }
  if (is.list(results$results) && length(results$results) > 0L) {
    for (nm in names(results$results)) {
      if (is.data.frame(results$results[[nm]]$prop_probs)) {
        results$results[[nm]]$prop_probs <- apply_df(results$results[[nm]]$prop_probs)
      }
      if (is.data.frame(results$results[[nm]]$live_prop_probs)) {
        results$results[[nm]]$live_prop_probs <- apply_df(results$results[[nm]]$live_prop_probs)
      }
    }
  }
  results$market_governance_blend <- list(
    applied = TRUE,
    default_w = default_w,
    max_deviation = max_deviation,
    generated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  )
  results
}
