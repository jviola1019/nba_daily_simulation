#!/usr/bin/env Rscript

suppressWarnings(suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(tidyr)
}))

`%||%` <- function(x, y) if (!is.null(x)) x else y

if (file.exists(file.path("R", "probability_contract.R"))) {
  tryCatch(source(file.path("R", "probability_contract.R")), error = function(e) invisible(NULL))
}

## Sprint 21: source shared metric functions instead of inline defs
if (file.exists(file.path("R", "eval_utils.R"))) {
  source(file.path("R", "eval_utils.R"))
} else {
  ## Fallback inline defs when sourced from test harness outside project root
  clamp_prob <- function(p, eps = 1e-6) { p <- suppressWarnings(as.numeric(p)); p[!is.finite(p)] <- NA_real_; pmin(pmax(p, eps), 1 - eps) }
  clamp_p <- clamp_prob
  odds_to_prob <- function(odds) { o <- suppressWarnings(as.numeric(odds)); out <- rep(NA_real_, length(o)); neg <- !is.na(o) & o < 0; pos <- !is.na(o) & o > 0; out[neg] <- abs(o[neg]) / (abs(o[neg]) + 100); out[pos] <- 100 / (o[pos] + 100); out }
  logloss <- function(p, y) { p <- clamp_prob(p); y <- suppressWarnings(as.numeric(y)); ok <- !is.na(p) & !is.na(y); if (!any(ok)) return(NA_real_); -mean(y[ok] * log(p[ok]) + (1 - y[ok]) * log(1 - p[ok])) }
  brier <- function(p, y) { p <- clamp_prob(p); y <- suppressWarnings(as.numeric(y)); ok <- !is.na(p) & !is.na(y); if (!any(ok)) return(NA_real_); mean((p[ok] - y[ok])^2) }
  ece <- function(p, y, n_bins = 10L) { p <- clamp_prob(p); y <- suppressWarnings(as.numeric(y)); ok <- !is.na(p) & !is.na(y); p <- p[ok]; y <- y[ok]; if (length(p) == 0L) return(NA_real_); bins <- cut(p, breaks = seq(0, 1, length.out = n_bins + 1L), include.lowest = TRUE, labels = FALSE); sum(sapply(seq_len(n_bins), function(b) { idx <- which(bins == b); if (length(idx) == 0L) return(0); (length(idx) / length(p)) * abs(mean(p[idx]) - mean(y[idx])) })) }
  auc_roc <- function(p, y) { p <- clamp_prob(p); y <- suppressWarnings(as.numeric(y)); ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1); p <- p[ok]; y <- y[ok]; n_pos <- sum(y == 1); n_neg <- sum(y == 0); if (length(p) < 2L || n_pos == 0L || n_neg == 0L) return(NA_real_); r <- rank(p, ties.method = "average"); (sum(r[y == 1]) - n_pos * (n_pos + 1) / 2) / (n_pos * n_neg) }
  calibration_fit <- function(p, y) { p <- clamp_prob(p); y <- suppressWarnings(as.numeric(y)); ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1); p <- p[ok]; y <- y[ok]; if (length(p) < 25L || length(unique(y)) < 2L) return(list(slope = NA_real_, intercept = NA_real_)); fit <- tryCatch(suppressWarnings(stats::glm(y ~ qlogis(p), family = stats::binomial())), error = function(e) NULL); if (is.null(fit)) return(list(slope = NA_real_, intercept = NA_real_)); co <- suppressWarnings(stats::coef(fit)); list(intercept = suppressWarnings(as.numeric(co[[1]])), slope = suppressWarnings(as.numeric(co[[2]]))) }
}
if (file.exists(file.path("R", "market_governance.R"))) {
  tryCatch(source(file.path("R", "market_governance.R")), error = function(e) invisible(NULL))
}

binom_directional <- function(p, y) {
  p <- clamp_prob(p)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p) & !is.na(y) & y %in% c(0, 1)
  if (sum(ok) < 10L) return(list(estimate = NA_real_, p_value = NA_real_, n = 0L))
  corr <- ifelse(p[ok] >= 0.5, y[ok] == 1, y[ok] == 0)
  n <- length(corr)
  k <- sum(corr, na.rm = TRUE)
  bt <- tryCatch(stats::binom.test(k, n, p = 0.5), error = function(e) NULL)
  list(estimate = k / n, p_value = suppressWarnings(as.numeric(bt$p.value %||% NA_real_)), n = n)
}

paired_logloss <- function(p_a, p_b, y) {
  p_loss <- function(p, yy) -(yy * log(clamp_prob(p)) + (1 - yy) * log(1 - clamp_prob(p)))
  la <- p_loss(p_a, y)
  lb <- p_loss(p_b, y)
  diff <- la - lb
  test <- tryCatch(stats::t.test(la, lb, paired = TRUE), error = function(e) NULL)
  tibble(
    diff_a_minus_b = mean(diff, na.rm = TRUE),
    p_value = suppressWarnings(as.numeric(test$p.value %||% NA_real_))
  )
}

paired_secondary_tests <- function(p_a, p_b, y, label = "a_vs_b") {
  p_loss <- function(p, yy) -(yy * log(clamp_prob(p)) + (1 - yy) * log(1 - clamp_prob(p)))
  la <- p_loss(p_a, y)
  lb <- p_loss(p_b, y)
  diff <- la - lb
  ok <- is.finite(diff)
  d <- diff[ok]
  if (length(d) == 0L) {
    return(tibble(
      test = c(paste0("sign_test_", label), paste0("wilcoxon_", label)),
      metric = "logloss_delta",
      value = NA_real_,
      p_value = NA_real_,
      effect_size = NA_real_,
      ci_low = NA_real_,
      ci_high = NA_real_,
      n = 0L,
      detail = "no_valid_deltas"
    ))
  }
  nonzero <- d[abs(d) > 0]
  sign_tbl <- if (length(nonzero) > 0L) {
    wins <- sum(nonzero < 0, na.rm = TRUE) # a better if delta < 0
    n_sign <- length(nonzero)
    bt <- tryCatch(stats::binom.test(wins, n_sign, p = 0.5), error = function(e) NULL)
    ci <- if (!is.null(bt)) as.numeric(bt$conf.int %||% c(NA_real_, NA_real_)) else c(NA_real_, NA_real_)
    tibble(
      test = paste0("sign_test_", label),
      metric = "logloss_delta",
      value = mean(d, na.rm = TRUE),
      p_value = as.numeric(bt$p.value %||% NA_real_),
      effect_size = wins / n_sign,
      ci_low = ci[[1]],
      ci_high = ci[[2]],
      n = as.integer(n_sign),
      detail = sprintf("wins_a=%d;wins_b=%d;ties=%d", wins, sum(nonzero > 0), sum(abs(d) == 0))
    )
  } else {
    tibble(
      test = paste0("sign_test_", label), metric = "logloss_delta", value = mean(d, na.rm = TRUE),
      p_value = NA_real_, effect_size = NA_real_, ci_low = NA_real_, ci_high = NA_real_,
      n = 0L, detail = "all_ties"
    )
  }
  wil <- tryCatch(stats::wilcox.test(d, mu = 0, conf.int = TRUE, exact = FALSE), error = function(e) NULL)
  wil_tbl <- tibble(
    test = paste0("wilcoxon_", label),
    metric = "logloss_delta",
    value = stats::median(d, na.rm = TRUE),
    p_value = as.numeric(if (!is.null(wil)) wil$p.value else NA_real_),
    effect_size = mean(d < 0, na.rm = TRUE),
    ci_low = as.numeric(if (!is.null(wil) && !is.null(wil$conf.int)) wil$conf.int[[1]] else NA_real_),
    ci_high = as.numeric(if (!is.null(wil) && !is.null(wil$conf.int)) wil$conf.int[[2]] else NA_real_),
    n = as.integer(length(d)),
    detail = "wilcoxon signed-rank on per-event logloss deltas"
  )
  bind_rows(sign_tbl, wil_tbl)
}

bootstrap_metric_diff <- function(p_a, p_b, y, metric = c("brier", "logloss"), n_boot = 1000L, seed = 42L) {
  metric <- match.arg(metric)
  p_a <- clamp_prob(p_a)
  p_b <- clamp_prob(p_b)
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(p_a) & !is.na(p_b) & !is.na(y) & y %in% c(0, 1)
  p_a <- p_a[ok]
  p_b <- p_b[ok]
  y <- y[ok]
  n <- length(y)
  if (n < 50L) {
    return(tibble(
      metric = metric,
      mean_diff = NA_real_,
      median_diff = NA_real_,
      ci_low = NA_real_,
      ci_high = NA_real_,
      win_rate_a_lt_b = NA_real_,
      n = n,
      n_boot = n_boot
    ))
  }
  set.seed(as.integer(seed))
  diffs <- numeric(n_boot)
  for (i in seq_len(n_boot)) {
    idx <- sample.int(n, size = n, replace = TRUE)
    if (identical(metric, "brier")) {
      m_a <- mean((p_a[idx] - y[idx])^2)
      m_b <- mean((p_b[idx] - y[idx])^2)
    } else {
      m_a <- -mean(y[idx] * log(clamp_prob(p_a[idx])) + (1 - y[idx]) * log(1 - clamp_prob(p_a[idx])))
      m_b <- -mean(y[idx] * log(clamp_prob(p_b[idx])) + (1 - y[idx]) * log(1 - clamp_prob(p_b[idx])))
    }
    diffs[[i]] <- m_a - m_b
  }
  qs <- stats::quantile(diffs, probs = c(0.025, 0.5, 0.975), na.rm = TRUE, names = FALSE)
  tibble(
    metric = metric,
    mean_diff = mean(diffs, na.rm = TRUE),
    median_diff = qs[[2]],
    ci_low = qs[[1]],
    ci_high = qs[[3]],
    win_rate_a_lt_b = mean(diffs < 0, na.rm = TRUE),
    n = n,
    n_boot = n_boot
  )
}

edge_bucket_precision <- function(edge, y) {
  edge <- suppressWarnings(as.numeric(edge))
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(edge) & !is.na(y) & y %in% c(0, 1)
  edge <- edge[ok]
  y <- y[ok]
  if (length(y) == 0L) {
    return(tibble(edge_bucket = character(), n = integer(), hit_rate = numeric(), precision = numeric(), recall = numeric(), avg_abs_edge = numeric()))
  }
  pred_over <- edge >= 0
  correct <- ifelse(pred_over, y == 1, y == 0)
  abs_edge <- abs(edge)
  cut_edge <- cut(abs_edge, breaks = c(-Inf, 0.02, 0.05, 0.10, Inf), labels = c("0-2%", "2-5%", "5-10%", "10%+"), right = FALSE)
  total_correct <- sum(correct, na.rm = TRUE)
  tibble(edge_bucket = as.character(cut_edge), correct = as.numeric(correct), abs_edge = abs_edge) %>%
    group_by(edge_bucket) %>%
    summarise(
      n = n(),
      hit_rate = mean(correct, na.rm = TRUE),
      precision = mean(correct, na.rm = TRUE),
      recall = if (total_correct > 0) sum(correct, na.rm = TRUE) / total_correct else NA_real_,
      avg_abs_edge = mean(abs_edge, na.rm = TRUE),
      .groups = "drop"
    )
}

precision_at_k <- function(edge, y, k_values = c(10L, 25L)) {
  edge <- suppressWarnings(as.numeric(edge))
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(edge) & !is.na(y) & y %in% c(0, 1)
  edge <- edge[ok]
  y <- y[ok]
  n <- length(y)
  if (n == 0L) {
    return(tibble(k = integer(), n = integer(), precision_at_k = numeric()))
  }
  pred_over <- edge >= 0
  correct <- ifelse(pred_over, y == 1, y == 0)
  ord <- order(abs(edge), decreasing = TRUE)
  out <- lapply(as.integer(k_values), function(k) {
    kk <- min(k, n)
    idx <- ord[seq_len(kk)]
    tibble(k = as.integer(k), n = kk, precision_at_k = mean(correct[idx], na.rm = TRUE))
  })
  bind_rows(out)
}

permutation_edge_uplift <- function(edge, y, hi_threshold = 0.05, lo_threshold = 0.02, n_perm = 2000L, seed = 42L) {
  edge <- suppressWarnings(as.numeric(edge))
  y <- suppressWarnings(as.numeric(y))
  ok <- !is.na(edge) & !is.na(y) & y %in% c(0, 1)
  edge <- edge[ok]
  y <- y[ok]
  if (length(y) < 50L) {
    return(tibble(observed_uplift = NA_real_, p_value = NA_real_, hi_n = 0L, lo_n = 0L, n_perm = n_perm, detail = "insufficient_rows"))
  }
  pred_over <- edge >= 0
  correct <- ifelse(pred_over, y == 1, y == 0)
  abs_edge <- abs(edge)
  hi <- abs_edge >= hi_threshold
  lo <- abs_edge < lo_threshold
  hi_n <- sum(hi, na.rm = TRUE)
  lo_n <- sum(lo, na.rm = TRUE)
  if (hi_n < 25L || lo_n < 25L) {
    return(tibble(observed_uplift = NA_real_, p_value = NA_real_, hi_n = hi_n, lo_n = lo_n, n_perm = n_perm, detail = "insufficient_bucket_rows"))
  }
  obs <- mean(correct[hi], na.rm = TRUE) - mean(correct[lo], na.rm = TRUE)
  pool <- correct[hi | lo]
  n_pool <- length(pool)
  n_hi <- hi_n
  set.seed(as.integer(seed))
  diffs <- numeric(n_perm)
  for (i in seq_len(n_perm)) {
    idx <- sample.int(n_pool, size = n_pool, replace = FALSE)
    hi_idx <- idx[seq_len(n_hi)]
    lo_idx <- idx[(n_hi + 1L):n_pool]
    diffs[[i]] <- mean(pool[hi_idx], na.rm = TRUE) - mean(pool[lo_idx], na.rm = TRUE)
  }
  p <- (1 + sum(abs(diffs) >= abs(obs), na.rm = TRUE)) / (n_perm + 1)
  tibble(observed_uplift = obs, p_value = p, hi_n = hi_n, lo_n = lo_n, n_perm = n_perm, detail = sprintf("hi>=%.2f lo<%.2f", hi_threshold, lo_threshold))
}

run_structure_diagnostic <- function(bt) {
  req <- c("actual_over", "line", "stat_type")
  if (!all(req %in% names(bt))) {
    return(tibble(metric = c("deviance_reduction", "p_value", "df_added"), value = NA_real_, detail = "required_columns_missing"))
  }
  team_col <- if ("team" %in% names(bt)) "team" else if ("player_team" %in% names(bt)) "player_team" else NA_character_
  away_col <- if ("away_team" %in% names(bt)) "away_team" else NA_character_
  home_col <- if ("home_team" %in% names(bt)) "home_team" else NA_character_
  player_col <- if ("player_name" %in% names(bt)) "player_name" else if ("player" %in% names(bt)) "player" else NA_character_

  if (is.na(team_col) || is.na(away_col) || is.na(home_col) || is.na(player_col)) {
    return(tibble(metric = c("deviance_reduction", "p_value", "df_added"), value = NA_real_, detail = "optional_columns_missing"))
  }

  d <- bt %>%
    transmute(
      actual_over = suppressWarnings(as.numeric(actual_over)),
      line = suppressWarnings(as.numeric(line)),
      stat_type = as.character(stat_type),
      team = as.character(.data[[team_col]]),
      away_team = as.character(.data[[away_col]]),
      home_team = as.character(.data[[home_col]]),
      player_name = as.character(.data[[player_col]])
    ) %>%
    filter(!is.na(actual_over), actual_over %in% c(0, 1), !is.na(line), !is.na(stat_type), !is.na(team), !is.na(away_team), !is.na(home_team), !is.na(player_name))
  if (nrow(d) < 200L || length(unique(d$actual_over)) < 2L) {
    return(tibble(metric = c("deviance_reduction", "p_value", "df_added"), value = NA_real_, detail = "insufficient_rows"))
  }

  d <- d %>%
    mutate(
      opponent = ifelse(team == away_team, home_team, away_team),
      team = ifelse(team == "", "UNK", team),
      opponent = ifelse(opponent == "", "UNK", opponent)
    )
  top_players <- names(sort(table(d$player_name), decreasing = TRUE))
  top_players <- top_players[seq_len(min(30L, length(top_players)))]
  d <- d %>%
    mutate(
      player_group = ifelse(player_name %in% top_players, player_name, "OTHER"),
      stat_type = as.factor(stat_type),
      team = as.factor(team),
      opponent = as.factor(opponent),
      player_group = as.factor(player_group)
    )

  null_fit <- tryCatch(suppressWarnings(stats::glm(actual_over ~ line + stat_type, family = stats::binomial(), data = d)), error = function(e) NULL)
  full_fit <- tryCatch(suppressWarnings(stats::glm(actual_over ~ line + stat_type + team + opponent + player_group, family = stats::binomial(), data = d)), error = function(e) NULL)
  if (is.null(null_fit) || is.null(full_fit)) {
    return(tibble(metric = c("deviance_reduction", "p_value", "df_added"), value = NA_real_, detail = "glm_fit_failed"))
  }
  an <- tryCatch(suppressWarnings(stats::anova(null_fit, full_fit, test = "Chisq")), error = function(e) NULL)
  if (is.null(an) || nrow(an) < 2L) {
    return(tibble(metric = c("deviance_reduction", "p_value", "df_added"), value = NA_real_, detail = "anova_failed"))
  }
  p <- suppressWarnings(as.numeric(an$`Pr(>Chi)`[[2]] %||% NA_real_))
  dev <- suppressWarnings(as.numeric(an$Deviance[[2]] %||% NA_real_))
  df_added <- suppressWarnings(as.numeric(an$Df[[2]] %||% NA_real_))
  detail <- sprintf("n=%d;player_levels=%d;team_levels=%d;opp_levels=%d", nrow(d), nlevels(d$player_group), nlevels(d$team), nlevels(d$opponent))
  tibble(metric = c("deviance_reduction", "p_value", "df_added"), value = c(dev, p, df_added), detail = detail)
}

parse_args <- function(args) {
  out <- list(
    start = NA_character_,
    end = NA_character_,
    domain = "player_props",
    out = file.path("output", "eval_latest"),
    cv = "walk_forward",
    seed = 42L,
    perm_n = 2000L,
    boot_n = 1000L,
    backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
    keep_history = tolower(Sys.getenv("KEEP_EVAL_HISTORY", unset = "false")) %in% c("1", "true", "yes"),
    history_retention = suppressWarnings(as.integer(Sys.getenv("EVAL_HISTORY_RETENTION", unset = "200")))
  )
  for (a in args) {
    if (!grepl("^--", a)) next
    kv <- sub("^--", "", a)
    sp <- strsplit(kv, "=", fixed = TRUE)[[1]]
    key <- sp[[1]]
    val <- if (length(sp) > 1L) paste(sp[-1], collapse = "=") else "true"
    out[[key]] <- val
  }
  out$keep_history <- tolower(as.character(out$keep_history)) %in% c("1", "true", "yes")
  out$history_retention <- suppressWarnings(as.integer(out$history_retention))
  if (is.na(out$history_retention) || out$history_retention < 1L) out$history_retention <- 200L
  out$seed <- suppressWarnings(as.integer(out$seed))
  if (is.na(out$seed)) out$seed <- 42L
  out$perm_n <- suppressWarnings(as.integer(out$perm_n))
  if (is.na(out$perm_n) || out$perm_n < 100L) out$perm_n <- 2000L
  out$boot_n <- suppressWarnings(as.integer(out$boot_n))
  if (is.na(out$boot_n) || out$boot_n < 100L) out$boot_n <- 1000L
  out
}

.coalesce_cols <- function(df, cols, type = c("numeric", "character", "logical")) {
  type <- match.arg(type)
  n <- nrow(df)
  if (n == 0L) {
    return(switch(
      type,
      numeric = numeric(),
      character = character(),
      logical = logical()
    ))
  }
  out <- switch(
    type,
    numeric = rep(NA_real_, n),
    character = rep(NA_character_, n),
    logical = rep(NA, n)
  )
  for (nm in cols) {
    if (!nm %in% names(df)) next
    cur <- switch(
      type,
      numeric = suppressWarnings(as.numeric(df[[nm]])),
      character = as.character(df[[nm]]),
      logical = as.logical(df[[nm]])
    )
    out <- dplyr::coalesce(out, cur)
  }
  out
}

.normalize_backtest_rows_for_eval <- function(bt, start_date, end_date) {
  bt <- tibble::as_tibble(bt %||% tibble())
  if (nrow(bt) == 0L) return(bt)

  start_date <- as.Date(start_date)
  end_date <- as.Date(end_date)

  if (!"game_date" %in% names(bt) && "date" %in% names(bt)) bt$game_date <- bt$date
  if (!"game_date" %in% names(bt)) return(tibble())

  bt <- bt %>%
    mutate(
      game_date = as.Date(game_date),
      actual_over = suppressWarnings(as.numeric(actual_over)),
      actual_push = if ("actual_push" %in% names(.)) suppressWarnings(as.integer(actual_push)) else 0L
    ) %>%
    filter(
      !is.na(game_date),
      game_date >= start_date,
      game_date <= end_date,
      !is.na(actual_over),
      actual_over %in% c(0, 1),
      is.na(actual_push) | actual_push != 1L
    )
  if (nrow(bt) == 0L) return(bt)

  n <- nrow(bt)

  p_market <- .coalesce_cols(bt, c("p_market", "market_prob_over"), type = "numeric")
  if (all(is.na(p_market))) {
    po <- .coalesce_cols(bt, c("over_odds", "odds_over"), type = "numeric")
    pu <- .coalesce_cols(bt, c("under_odds", "odds_under"), type = "numeric")
    po <- odds_to_prob(po)
    pu <- odds_to_prob(pu)
    no_vig <- ifelse(!is.na(po) & !is.na(pu) & (po + pu) > 0, po / (po + pu), NA_real_)
    p_market <- dplyr::coalesce(no_vig, po)
  }

  stat_col <- if ("stat_type" %in% names(bt)) {
    "stat_type"
  } else if ("stat" %in% names(bt)) {
    "stat"
  } else {
    NA_character_
  }
  game_ref <- .coalesce_cols(bt, c("game_id", "event_id"), type = "character")
  player_ref <- .coalesce_cols(bt, c("player_id", "player_name"), type = "character")
  book_ref <- .coalesce_cols(bt, c("bookmaker"), type = "character")
  stat_ref <- if (!is.na(stat_col) && stat_col %in% names(bt)) as.character(bt[[stat_col]]) else rep("unknown", n)
  line_ref <- suppressWarnings(as.numeric(.coalesce_cols(bt, c("line"), type = "numeric")))
  eval_key <- .coalesce_cols(bt, c("eval_key", "market_key"), type = "character")
  eval_key_default <- paste(
    as.character(bt$game_date),
    game_ref,
    player_ref,
    stat_ref,
    sprintf("%.3f", line_ref),
    book_ref,
    sep = "|"
  )
  eval_key <- dplyr::coalesce(eval_key, eval_key_default)

  domain_raw <- if ("eval_domain" %in% names(bt)) {
    as.character(bt$eval_domain)
  } else if ("projection_domain" %in% names(bt)) {
    as.character(bt$projection_domain)
  } else if ("market_type" %in% names(bt) && !"player_id" %in% names(bt)) {
    rep("team_market", n)
  } else if ("market_key" %in% names(bt)) {
    mk <- tolower(as.character(bt$market_key))
    ifelse(grepl("^(h2h|spreads|totals|team_)", mk), "team_market", "player_prop")
  } else {
    rep("player_prop", n)
  }
  eval_domain <- dplyr::case_when(
    grepl("^team", tolower(domain_raw)) ~ "team_markets",
    TRUE ~ "player_props"
  )
  is_team_eval <- grepl("^team", tolower(eval_domain))

  contract_resolved <- if (exists("resolve_published_probability_contract", mode = "function")) {
    resolve_published_probability_contract(
      df = bt,
      domain = eval_domain,
      context = "evaluate_model.normalize_backtest"
    )
  } else {
    list(
      prob = rep(NA_real_, n),
      source_col = rep(NA_character_, n),
      fallback_used = rep(FALSE, n)
    )
  }

  p_raw <- .coalesce_cols(bt, c("p_model_raw", "prob_over", "blended_prob_over", "p_model_cal", "p_blended"), type = "numeric")
  p_cal_default <- .coalesce_cols(
    bt,
    c("p_model_cal", "prob_over_recal", "prob_over_cal", "prob_over", "blended_prob_over", "p_model_raw", "p_blended"),
    type = "numeric"
  )
  p_blend_default <- .coalesce_cols(
    bt,
    c("p_blended", "blended_prob_over", "prob_over_recal", "prob_over_cal", "prob_over", "p_model_cal", "p_model_raw"),
    type = "numeric"
  )
  p_team_published <- .coalesce_cols(
    bt,
    c("p_blended", "blended_prob_over", "p_model_cal", "prob_over_cal", "prob_over", "prob_over_recal", "p_model_raw"),
    type = "numeric"
  )
  p_cal <- ifelse(is_team_eval, p_team_published, p_cal_default)
  p_blend <- ifelse(is_team_eval, p_team_published, p_blend_default)
  p_published <- suppressWarnings(as.numeric(contract_resolved$prob %||% rep(NA_real_, n)))
  p_cal <- dplyr::coalesce(p_published, p_cal)
  p_blend <- ifelse(is_team_eval, dplyr::coalesce(p_published, p_blend), p_blend)
  p_team_preblend_diag <- .coalesce_cols(
    bt,
    c("team_model_prob_preblend", "p_model_raw", "prob_over_cal", "prob_over_recal", "prob_over"),
    type = "numeric"
  )

  line_ts_col <- if ("line_timestamp_eval" %in% names(bt)) {
    "line_timestamp_eval"
  } else if ("line_timestamp_utc" %in% names(bt)) {
    "line_timestamp_utc"
  } else if ("last_update_utc" %in% names(bt)) {
    "last_update_utc"
  } else {
    NA_character_
  }
  ts_raw <- if (!is.na(line_ts_col) && line_ts_col %in% names(bt)) as.character(bt[[line_ts_col]]) else rep(NA_character_, n)
  ts_missing_derived <- is.na(ts_raw) | !nzchar(trimws(ts_raw)) | tolower(trimws(ts_raw)) %in% c("na", "null", "missing")
  ts_missing_existing <- .coalesce_cols(bt, c("timestamp_missing_eval"), type = "logical")
  ts_missing <- ifelse(is.na(ts_missing_existing), ts_missing_derived, ts_missing_existing | ts_missing_derived)

  stale_flag_existing <- .coalesce_cols(bt, c("is_stale_eval", "is_stale"), type = "logical")
  stale_flag <- ifelse(is.na(stale_flag_existing), ts_missing, stale_flag_existing | ts_missing)

  bt %>%
    mutate(
      stat_type = tolower(as.character(if (!is.na(stat_col) && stat_col %in% names(.)) .data[[stat_col]] else "unknown")),
      p_market = clamp_prob(p_market),
      p_model_raw = clamp_prob(p_raw),
      p_model_cal = clamp_prob(p_cal),
      p_blended = clamp_prob(p_blend),
      p_published_contract = clamp_prob(p_published),
      published_prob_source_col = as.character(contract_resolved$source_col %||% rep(NA_character_, n)),
      published_prob_fallback_used = as.logical(contract_resolved$fallback_used %||% rep(FALSE, n)),
      p_team_preblend_diag = ifelse(as.logical(is_team_eval), clamp_prob(p_team_preblend_diag), NA_real_),
      eval_key = as.character(eval_key),
      eval_domain = as.character(eval_domain),
      line_timestamp_eval = as.character(ts_raw),
      timestamp_missing_eval = as.logical(ts_missing),
      is_stale_eval = as.logical(stale_flag)
    ) %>%
    filter(!is.na(p_market), !is.na(p_model_cal), !is.na(p_blended), !is.na(p_model_raw)) %>%
    distinct(eval_key, .keep_all = TRUE)
}

load_backtest <- function(backtest_dir, start_date, end_date) {
  files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0L) return(tibble())
  ## Sprint 13: force ID columns to character on read. Some backtest CSVs
  ## have all-numeric player_id/game_id/event_id which read.csv parses as
  ## integer, breaking bind_rows against character-typed siblings.
  .id_cols <- c("player_id", "game_id", "event_id",
                "home_team", "away_team", "bookmaker", "source")
  rows <- lapply(files, function(f) {
    x <- tryCatch(utils::read.csv(f, stringsAsFactors = FALSE), error = function(e) NULL)
    if (is.null(x) || nrow(x) == 0L) return(NULL)
    for (cc in intersect(.id_cols, names(x))) {
      x[[cc]] <- as.character(x[[cc]])
    }
    x$source_backtest_file <- f
    x
  })
  bt <- bind_rows(Filter(Negate(is.null), rows))
  .normalize_backtest_rows_for_eval(bt, start_date = start_date, end_date = end_date)
}

build_splits <- function(df, cv = "walk_forward", k = 5L) {
  dates <- sort(unique(as.Date(df$game_date)))
  if (length(dates) < 10L) return(list())
  out <- list()
  if (identical(cv, "blocked_kfold")) {
    blocks <- split(dates, cut(seq_along(dates), breaks = k, labels = FALSE, include.lowest = TRUE))
    for (i in seq_along(blocks)) {
      te <- as.Date(blocks[[i]])
      tr <- dates[dates < min(te)]
      if (length(tr) < 5L) next
      out[[length(out) + 1L]] <- list(train_idx = which(df$game_date %in% tr), test_idx = which(df$game_date %in% te))
    }
  } else {
    initial <- max(14L, floor(length(dates) * 0.6))
    assess <- max(7L, floor(length(dates) * 0.2))
    step <- max(1L, floor(assess / 2))
    st <- initial + 1L
    while ((st + assess - 1L) <= length(dates)) {
      tr <- dates[seq_len(st - 1L)]
      te <- dates[st:(st + assess - 1L)]
      out[[length(out) + 1L]] <- list(train_idx = which(df$game_date %in% tr), test_idx = which(df$game_date %in% te))
      st <- st + step
    }
  }
  out
}

check_no_leakage <- function(df, splits) {
  for (sp in splits) {
    trd <- as.Date(df$game_date[sp$train_idx])
    ted <- as.Date(df$game_date[sp$test_idx])
    if (length(trd) == 0L || length(ted) == 0L) next
    if (max(trd, na.rm = TRUE) >= min(ted, na.rm = TRUE)) return(FALSE)
  }
  TRUE
}

fold_predict <- function(df, splits, model) {
  preds <- list()
  for (sp in splits) {
    tr <- df[sp$train_idx, , drop = FALSE]
    te <- df[sp$test_idx, , drop = FALSE]
    if (nrow(tr) < 50L || nrow(te) < 20L) next
    pr <- switch(
      model,
      market = te$p_market,
      model = te$p_model_cal,
      blended = te$p_blended,
      glm = {
        ## Guard against unseen stat_type levels at predict time (e.g. overall
        ## domain mixes player stats with team markets and a walk-forward
        ## training fold may lack h2h/spreads/totals). Predict only rows whose
        ## stat_type appeared in training; leave others NA.
        tr_levels <- unique(as.character(tr$stat_type))
        fit <- tryCatch(suppressWarnings(stats::glm(actual_over ~ p_market + p_model_raw + line + stat_type, data = tr, family = stats::binomial())), error = function(e) NULL)
        if (is.null(fit)) {
          rep(NA_real_, nrow(te))
        } else {
          out <- rep(NA_real_, nrow(te))
          ok_rows <- which(as.character(te$stat_type) %in% tr_levels)
          if (length(ok_rows) > 0L) {
            out[ok_rows] <- tryCatch(
              suppressWarnings(as.numeric(stats::predict(fit, newdata = te[ok_rows, , drop = FALSE], type = "response"))),
              error = function(e) rep(NA_real_, length(ok_rows))
            )
          }
          out
        }
      }
    )
    preds[[length(preds) + 1L]] <- tibble(idx = sp$test_idx, pred = clamp_prob(pr), actual_over = te$actual_over)
  }
  out <- bind_rows(preds)
  if (nrow(out) == 0L) return(NULL)
  out %>% group_by(idx) %>% summarise(pred = first(pred), actual_over = first(actual_over), .groups = "drop")
}

run_eval <- function(start_date, end_date, domain = "player_props", out_dir = file.path("output", "eval_latest"), cv = "walk_forward", backtest_dir = file.path("backtest", "results"), keep_history = FALSE, history_retention = 200L, seed = 42L, perm_n = 2000L, boot_n = 1000L, backtest_df = NULL) {
  domain <- tolower(as.character(domain %||% "player_props"))
  if (!domain %in% c("player_props", "team_markets", "overall")) {
    stop("domain must be one of: player_props, team_markets, overall")
  }

  bt_all <- if (!is.null(backtest_df) && is.data.frame(backtest_df)) {
    tibble::as_tibble(backtest_df)
  } else {
    load_backtest(backtest_dir, as.Date(start_date), as.Date(end_date))
  }
  bt_all <- .normalize_backtest_rows_for_eval(
    bt_all,
    start_date = as.Date(start_date),
    end_date = as.Date(end_date)
  )
  if (nrow(bt_all) == 0L) {
    bt <- bt_all
  } else if (identical(domain, "overall")) {
    bt <- bt_all
  } else {
    bt <- bt_all %>% dplyr::filter(eval_domain == domain)
  }

  write_eval_artifacts_empty <- function(reason) {
    dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
    summary <- tibble(
      section = "status",
      entity = domain,
      metric = "unevaluable",
      value = NA_real_,
      detail = as.character(reason)
    )
    bucket <- tibble(section = "status", domain = domain, detail = as.character(reason))
    calib <- tibble(method = character(), bin = integer(), predicted_mean = numeric(), observed_rate = numeric(), count = integer())
    cmp <- tibble(model = character(), cv_mode = character(), available = logical(), n = integer(), brier = numeric(), logloss = numeric(), ece = numeric(), auc = numeric())
    stat_tests <- tibble(section = "status", test = domain, metric = "unevaluable", value = NA_real_, p_value = NA_real_, detail = as.character(reason))
    utils::write.csv(summary, file.path(out_dir, "metrics_summary.csv"), row.names = FALSE)
    utils::write.csv(bucket, file.path(out_dir, "metrics_by_bucket.csv"), row.names = FALSE)
    utils::write.csv(calib, file.path(out_dir, "calibration_plot_data.csv"), row.names = FALSE)
    utils::write.csv(cmp, file.path(out_dir, "model_comparison.csv"), row.names = FALSE)
    utils::write.csv(stat_tests, file.path(out_dir, "stat_tests.csv"), row.names = FALSE)
    if (identical(domain, "overall") && exists("write_market_governance_artifacts", mode = "function")) {
      gov_root <- if (basename(out_dir) == "eval_latest") dirname(out_dir) else dirname(dirname(out_dir))
      tryCatch(
        write_market_governance_artifacts(
          bt = tibble::tibble(),
          player_props = tibble::tibble(),
          output_dir = gov_root,
          clv_log_file = get0("CLV_LOG_FILE", ifnotfound = file.path("run_logs", "clv_log.csv"), inherits = TRUE),
          seed = as.integer(seed)
        ),
        error = function(e) invisible(NULL)
      )
    }
    writeLines(
      c(
        sprintf("generated_utc=%s", format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
        sprintf("start=%s", as.character(start_date)),
        sprintf("end=%s", as.character(end_date)),
        sprintf("domain=%s", domain),
        sprintf("rows=%d", as.integer(nrow(bt))),
        sprintf("rows_all=%d", as.integer(nrow(bt_all))),
        sprintf("status=unevaluable"),
        sprintf("reason=%s", as.character(reason))
      ),
      file.path(out_dir, "eval_context_latest.txt")
    )
    html <- paste0(
      "<!doctype html><html><head><meta charset='utf-8'><title>Evaluation Report</title></head><body>",
      "<h2>Evaluation Report (Latest)</h2>",
      "<p>Status: unevaluable</p>",
      "<p>Domain: ", domain, "</p>",
      "<p>Reason: ", gsub("<", "&lt;", as.character(reason), fixed = TRUE), "</p>",
      "</body></html>"
    )
    writeLines(html, file.path(out_dir, "eval_report_latest.html"))
    return(invisible(list(summary = summary, bucket = bucket, calib = calib, model_comparison = cmp, stat_tests = stat_tests, rows = 0L)))
  }

  if (nrow(bt) == 0L) {
    reason <- sprintf("No resolved backtest rows available for domain=%s in [%s,%s].", domain, as.character(start_date), as.character(end_date))
    if (identical(domain, "team_markets")) {
      reason <- paste0(reason, " Root cause: ESPN pickcenter source may return empty data and ODDS_API_KEY is not configured.")
    }
    return(write_eval_artifacts_empty(reason))
  }
  splits <- build_splits(bt, cv = cv)
  leakage_ok <- TRUE
  if (length(splits) > 0L) {
    leakage_ok <- check_no_leakage(bt, splits)
    if (!leakage_ok) stop("Leakage guard failed: training dates overlap test dates.")
  }

  methods <- list(market = "p_market", model = "p_model_cal", blended = "p_blended")
  core <- bind_rows(lapply(names(methods), function(m) {
    p <- bt[[methods[[m]]]]
    y <- bt$actual_over
    cal <- calibration_fit(p, y)
    b <- binom_directional(p, y)
    tibble(
      domain = domain,
      method = m,
      n = sum(!is.na(p) & !is.na(y)),
      brier = brier(p, y),
      logloss = logloss(p, y),
      ece = ece(p, y, n_bins = 10L),
      auc = auc_roc(p, y),
      calibration_slope = cal$slope,
      calibration_intercept = cal$intercept,
      directional_accuracy = b$estimate,
      binomial_p_value = b$p_value
    )
  }))

  ## Per-stat calibration slope breakdown (model only)
  per_stat_cal <- if ("stat" %in% names(bt) && length(unique(bt$stat)) > 1L) {
    bind_rows(lapply(unique(bt$stat), function(st) {
      sub <- bt[bt$stat == st & !is.na(bt$p_model_cal) & !is.na(bt$actual_over), , drop = FALSE]
      if (nrow(sub) < 20L) return(NULL)
      cal_st <- tryCatch(calibration_fit(sub$p_model_cal, sub$actual_over),
                         error = function(e) list(slope = NA_real_, intercept = NA_real_))
      tibble(
        section = "per_stat_calibration",
        entity = st,
        metric = c("calibration_slope", "calibration_intercept", "n"),
        value = c(cal_st$slope, cal_st$intercept, nrow(sub)),
        detail = c(NA_character_, NA_character_, NA_character_)
      )
    }))
  } else {
    tibble(section = character(), entity = character(), metric = character(), value = numeric(), detail = character())
  }

  method_edges <- lapply(names(methods), function(m) {
    p <- clamp_prob(bt[[methods[[m]]]])
    edge <- if (identical(m, "market")) p - 0.5 else p - bt$p_market
    list(method = m, edge = edge, prob = p)
  })
  names(method_edges) <- names(methods)

  bucket <- bind_rows(lapply(names(methods), function(m) {
    eb <- edge_bucket_precision(method_edges[[m]]$edge, bt$actual_over)
    eb %>% mutate(method = m, .before = 1L)
  }))

  calib <- bind_rows(lapply(names(methods), function(m) {
    p <- clamp_prob(bt[[methods[[m]]]])
    y <- bt$actual_over
    bins <- cut(p, breaks = seq(0, 1, length.out = 11), include.lowest = TRUE, labels = FALSE)
    bind_rows(lapply(1:10, function(i) {
      idx <- which(bins == i)
      tibble(domain = domain, method = m, bin = i, predicted_mean = if (length(idx) > 0) mean(p[idx]) else NA_real_, observed_rate = if (length(idx) > 0) mean(y[idx]) else NA_real_, count = length(idx))
    }))
  }))

  cmp_methods <- c("market", "model", "blended", "glm")
  cmp <- bind_rows(lapply(cmp_methods, function(m) {
    pd <- fold_predict(bt, splits, m)
    if (is.null(pd) || nrow(pd) == 0L) {
      return(tibble(domain = domain, model = m, cv_mode = cv, available = FALSE, n = 0L, brier = NA_real_, logloss = NA_real_, ece = NA_real_, auc = NA_real_))
    }
    tibble(
      domain = domain,
      model = m,
      cv_mode = cv,
      available = TRUE,
      n = nrow(pd),
      brier = brier(pd$pred, pd$actual_over),
      logloss = logloss(pd$pred, pd$actual_over),
      ece = ece(pd$pred, pd$actual_over),
      auc = auc_roc(pd$pred, pd$actual_over)
    )
  }))

  paired <- bind_rows(
    paired_logloss(bt$p_model_cal, bt$p_market, bt$actual_over) %>% mutate(test = "paired_logloss_model_vs_market", .before = 1L),
    paired_logloss(bt$p_blended, bt$p_market, bt$actual_over) %>% mutate(test = "paired_logloss_blended_vs_market", .before = 1L),
    paired_logloss(bt$p_blended, bt$p_model_cal, bt$actual_over) %>% mutate(test = "paired_logloss_blended_vs_model", .before = 1L)
  )
  paired_secondary <- bind_rows(
    paired_secondary_tests(bt$p_model_cal, bt$p_market, bt$actual_over, label = "model_vs_market"),
    paired_secondary_tests(bt$p_blended, bt$p_market, bt$actual_over, label = "blended_vs_market"),
    paired_secondary_tests(bt$p_blended, bt$p_model_cal, bt$actual_over, label = "blended_vs_model")
  )

  ranking <- bind_rows(lapply(names(methods), function(m) {
    edge <- method_edges[[m]]$edge
    pk <- precision_at_k(edge, bt$actual_over, k_values = c(10L, 25L))
    pk %>%
      mutate(domain = domain, method = m, metric = paste0("precision_at_", k), value = precision_at_k, detail = sprintf("n=%d", n)) %>%
      dplyr::select(domain, method, metric, value, detail)
  }))

  perm <- bind_rows(
    permutation_edge_uplift(method_edges$model$edge, bt$actual_over, n_perm = as.integer(perm_n), seed = as.integer(seed) + 11L) %>% mutate(method = "model", .before = 1L),
    permutation_edge_uplift(method_edges$blended$edge, bt$actual_over, n_perm = as.integer(perm_n), seed = as.integer(seed) + 23L) %>% mutate(method = "blended", .before = 1L)
  )

  boot <- bind_rows(
    bootstrap_metric_diff(bt$p_model_cal, bt$p_market, bt$actual_over, metric = "brier", n_boot = as.integer(boot_n), seed = as.integer(seed) + 101L) %>% mutate(comparison = "model_vs_market", .before = 1L),
    bootstrap_metric_diff(bt$p_model_cal, bt$p_market, bt$actual_over, metric = "logloss", n_boot = as.integer(boot_n), seed = as.integer(seed) + 103L) %>% mutate(comparison = "model_vs_market", .before = 1L),
    bootstrap_metric_diff(bt$p_blended, bt$p_market, bt$actual_over, metric = "brier", n_boot = as.integer(boot_n), seed = as.integer(seed) + 107L) %>% mutate(comparison = "blended_vs_market", .before = 1L),
    bootstrap_metric_diff(bt$p_blended, bt$p_market, bt$actual_over, metric = "logloss", n_boot = as.integer(boot_n), seed = as.integer(seed) + 109L) %>% mutate(comparison = "blended_vs_market", .before = 1L)
  )

  anova_diag <- run_structure_diagnostic(bt)

  clv_cols <- intersect(names(bt), c("closing_market_prob_over", "close_market_prob_over"))
  clv_val <- if (length(clv_cols) > 0) mean(clamp_prob(bt[[clv_cols[[1]]]]) - bt$p_market, na.rm = TRUE) else NA_real_
  clv_detail <- if (length(clv_cols) > 0) sprintf("computed_from=%s", clv_cols[[1]]) else "unavailable_no_closing_fields"

  core_wide <- core %>% dplyr::select(method, brier, logloss, ece)
  market_row <- core_wide %>% filter(method == "market") %>% slice(1)
  delta_tbl <- tibble()
  if (nrow(market_row) == 1L) {
    delta_tbl <- bind_rows(lapply(setdiff(core_wide$method, "market"), function(meth) {
      r <- core_wide %>% filter(method == meth) %>% slice(1)
      tibble(
        section = "delta_vs_market",
        entity = meth,
        metric = c("delta_brier_model_minus_market", "delta_logloss_model_minus_market", "delta_ece_model_minus_market"),
        value = c(
          r$brier[[1]] - market_row$brier[[1]],
          r$logloss[[1]] - market_row$logloss[[1]],
          r$ece[[1]] - market_row$ece[[1]]
        )
      )
    }))
  }

  has_market_prob_over <- "market_prob_over" %in% names(bt) &&
    any(!is.na(suppressWarnings(as.numeric(bt$market_prob_over))))

  integrity_checks <- tibble(
    section = "integrity_checks",
    entity = c("probabilities", "odds", "devig", "stale_flags"),
    metric = c("all_probs_in_unit_interval", "american_odds_sign_handling", "market_prob_source", "timestamp_missing_rows"),
    value = c(
      as.numeric(all(is.finite(bt$p_market) & bt$p_market >= 0 & bt$p_market <= 1 &
                       is.finite(bt$p_model_raw) & bt$p_model_raw >= 0 & bt$p_model_raw <= 1 &
                       is.finite(bt$p_model_cal) & bt$p_model_cal >= 0 & bt$p_model_cal <= 1 &
                       is.finite(bt$p_blended) & bt$p_blended >= 0 & bt$p_blended <= 1)),
      as.numeric(all.equal(odds_to_prob(c(-110, +150)), c(110 / 210, 100 / 250), tolerance = 1e-12) == TRUE),
      NA_real_,
      as.numeric(sum(bt$timestamp_missing_eval %in% TRUE, na.rm = TRUE))
    ),
    detail = c(
      sprintf("rows=%d", nrow(bt)),
      "validated_formula=neg:abs(o)/(abs(o)+100); pos:100/(o+100)",
      ifelse(has_market_prob_over, "market_prob_over_or_devig_from_odds", "devig_from_odds_or_missing"),
      sprintf("stale_flag_available=%s", as.character(any(!is.na(bt$is_stale_eval))))
    )
  )

  stale_metrics <- tibble()
  if (any(!is.na(bt$is_stale_eval))) {
    stale_metrics <- bind_rows(lapply(c(FALSE, TRUE), function(flag) {
      d <- bt %>% filter(is_stale_eval %in% flag)
      tibble(
        section = "stale_split",
        entity = ifelse(flag, "stale", "fresh"),
        metric = c("n", "brier_model", "logloss_model", "ece_model"),
        value = c(
          nrow(d),
          if (nrow(d) > 0) brier(d$p_model_cal, d$actual_over) else NA_real_,
          if (nrow(d) > 0) logloss(d$p_model_cal, d$actual_over) else NA_real_,
          if (nrow(d) > 0) ece(d$p_model_cal, d$actual_over) else NA_real_
        ),
        detail = sprintf("domain=%s", domain)
      )
    }))
  } else {
    stale_metrics <- tibble(
      section = "stale_split",
      entity = "overall",
      metric = "unevaluable",
      value = NA_real_,
      detail = "missing_is_stale_flag_in_backtest_rows"
    )
  }

  outlier_rows <- bt %>%
    mutate(
      abs_prob_delta = abs(p_model_cal - p_market),
      model_miss = abs(p_model_cal - actual_over),
      market_miss = abs(p_market - actual_over)
    ) %>%
    arrange(desc(abs_prob_delta)) %>%
    slice_head(n = 10) %>%
    transmute(
      section = "outliers",
      method = "model_vs_market_delta",
      eval_key,
      game_date = as.character(game_date),
      eval_domain,
      stat_type,
      abs_prob_delta,
      p_model = p_model_cal,
      p_market,
      actual_over,
      is_stale_eval,
      timestamp_missing_eval
    )
  model_miss_rows <- bt %>%
    mutate(model_miss = abs(p_model_cal - actual_over)) %>%
    arrange(desc(model_miss)) %>%
    slice_head(n = 10) %>%
    transmute(
      section = "outliers",
      method = "model_miss",
      eval_key,
      game_date = as.character(game_date),
      eval_domain,
      stat_type,
      abs_prob_delta = model_miss,
      p_model = p_model_cal,
      p_market,
      actual_over,
      is_stale_eval,
      timestamp_missing_eval
    )
  market_miss_rows <- bt %>%
    mutate(market_miss = abs(p_market - actual_over)) %>%
    arrange(desc(market_miss)) %>%
    slice_head(n = 10) %>%
    transmute(
      section = "outliers",
      method = "market_miss",
      eval_key,
      game_date = as.character(game_date),
      eval_domain,
      stat_type,
      abs_prob_delta = market_miss,
      p_model = p_model_cal,
      p_market,
      actual_over,
      is_stale_eval,
      timestamp_missing_eval
    )

  sample_warn <- tibble(
    section = "sample_size_warnings",
    entity = domain,
    metric = c("n_total", "warn_total_n_lt_100", "n_distinct_dates"),
    value = c(nrow(bt), as.numeric(nrow(bt) < 100L), length(unique(as.Date(bt$game_date)))),
    detail = c(NA_character_, "threshold=100", NA_character_)
  )

  if (identical(domain, "overall")) {
    by_domain_n <- bt %>% count(eval_domain, name = "n")
    sample_warn <- bind_rows(
      sample_warn,
      by_domain_n %>% transmute(section = "sample_size_warnings", entity = as.character(eval_domain), metric = "n_rows", value = as.numeric(n), detail = "overall_domain_coverage")
    )
  }

  summary <- core %>%
    pivot_longer(cols = c(n, brier, logloss, ece, auc, calibration_slope, calibration_intercept, directional_accuracy, binomial_p_value), names_to = "metric", values_to = "value") %>%
    rename(entity = method) %>%
    mutate(section = "core_metrics")
  summary <- bind_rows(
    summary,
    delta_tbl,
    paired %>% transmute(section = "paired_tests", entity = test, metric = "diff_a_minus_b", value = diff_a_minus_b, p_value = p_value, detail = NA_character_),
    ranking %>% transmute(section = "ranking", entity = method, metric = metric, value = value, detail = detail),
    perm %>% transmute(section = "permutation_tests", entity = method, metric = "edge_uplift_hi_vs_lo", value = observed_uplift, p_value = p_value, detail = sprintf("hi_n=%d;lo_n=%d;%s", hi_n, lo_n, detail)),
    stale_metrics,
    sample_warn,
    integrity_checks,
    anova_diag %>% transmute(section = "anova_diagnostics", entity = "structure", metric = metric, value = value, detail = detail),
    tibble(section = "clv", entity = "overall", metric = "clv_delta", value = clv_val, detail = clv_detail),
    per_stat_cal
  )
  summary$domain <- domain

  stat_tests <- bind_rows(
    paired %>% transmute(section = "paired_tests", test = test, metric = "logloss_diff", value = diff_a_minus_b, p_value = p_value, detail = NA_character_, effect_size = NA_real_, ci_low = NA_real_, ci_high = NA_real_),
    paired_secondary %>% transmute(section = "paired_tests_secondary", test = test, metric = metric, value = value, p_value = p_value, detail = detail, effect_size = effect_size, ci_low = ci_low, ci_high = ci_high),
    perm %>% transmute(section = "permutation_tests", test = paste0(method, "_edge_uplift_hi_vs_lo"), metric = "uplift", value = observed_uplift, p_value = p_value, detail = sprintf("hi_n=%d;lo_n=%d;%s", hi_n, lo_n, detail)),
    boot %>% transmute(section = "bootstrap_ci", test = paste0(comparison, "_", metric), metric = metric, value = mean_diff, p_value = NA_real_, detail = sprintf("median=%.6f;ci=[%.6f, %.6f];win_rate_a_lt_b=%.4f;n=%d;boot=%d", median_diff, ci_low, ci_high, win_rate_a_lt_b, n, n_boot), effect_size = win_rate_a_lt_b, ci_low = ci_low, ci_high = ci_high),
    anova_diag %>% transmute(section = "anova_diagnostics", test = "structure_effect", metric = metric, value = value, p_value = ifelse(metric == "p_value", value, NA_real_), detail = detail, effect_size = NA_real_, ci_low = NA_real_, ci_high = NA_real_)
  )
  stat_tests$domain <- domain

  bucket <- bind_rows(
    bucket %>% mutate(section = "edge_buckets", domain = domain, .before = 1L),
    outlier_rows %>% mutate(domain = domain, .before = 1L),
    model_miss_rows %>% mutate(domain = domain, .before = 1L),
    market_miss_rows %>% mutate(domain = domain, .before = 1L)
  )

  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(summary, file.path(out_dir, "metrics_summary.csv"), row.names = FALSE)
  utils::write.csv(bucket, file.path(out_dir, "metrics_by_bucket.csv"), row.names = FALSE)
  utils::write.csv(calib, file.path(out_dir, "calibration_plot_data.csv"), row.names = FALSE)
  utils::write.csv(cmp, file.path(out_dir, "model_comparison.csv"), row.names = FALSE)
  utils::write.csv(stat_tests, file.path(out_dir, "stat_tests.csv"), row.names = FALSE)
  if (identical(domain, "overall") && exists("write_market_governance_artifacts", mode = "function")) {
    gov_root <- if (basename(out_dir) == "eval_latest") dirname(out_dir) else dirname(dirname(out_dir))
    tryCatch(
      write_market_governance_artifacts(
        bt = bt,
        player_props = tibble::tibble(),
        output_dir = gov_root,
        clv_log_file = get0("CLV_LOG_FILE", ifnotfound = file.path("run_logs", "clv_log.csv"), inherits = TRUE),
        seed = as.integer(seed)
      ),
      error = function(e) {
        message(sprintf("market governance artifact write failed: %s", conditionMessage(e)))
      }
    )
  }
  writeLines(
    c(
      sprintf("generated_utc=%s", format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
      sprintf("start=%s", as.character(start_date)),
      sprintf("end=%s", as.character(end_date)),
      sprintf("domain=%s", as.character(domain)),
      sprintf("cv=%s", as.character(cv)),
      sprintf("seed=%d", as.integer(seed)),
      sprintf("perm_n=%d", as.integer(perm_n)),
      sprintf("boot_n=%d", as.integer(boot_n)),
      sprintf("rows=%d", as.integer(nrow(bt))),
      sprintf("splits=%d", as.integer(length(splits))),
      sprintf("leakage_ok=%s", as.character(check_no_leakage(bt, splits))),
      sprintf("clv=%s", as.character(clv_detail))
    ),
    file.path(out_dir, "eval_context_latest.txt")
  )

  html <- paste0(
    "<!doctype html><html><head><meta charset='utf-8'><title>Evaluation Report</title></head><body>",
    "<h2>Evaluation Report (Latest)</h2>",
    "<p>Rows: ", nrow(bt), " | Splits: ", length(splits), " | CV: ", cv, "</p>",
    "<p>Artifacts: metrics_summary.csv, metrics_by_bucket.csv, calibration_plot_data.csv, model_comparison.csv, stat_tests.csv, eval_context_latest.txt</p>",
    "</body></html>"
  )
  writeLines(html, file.path(out_dir, "eval_report_latest.html"))

  if (isTRUE(keep_history)) {
    hist_root <- file.path(dirname(out_dir), "eval_history")
    dir.create(hist_root, recursive = TRUE, showWarnings = FALSE)
    stamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
    dst <- file.path(hist_root, paste0("eval_", stamp))
    dir.create(dst, recursive = TRUE, showWarnings = FALSE)
    files <- list.files(out_dir, full.names = TRUE)
    file.copy(files, file.path(dst, basename(files)), overwrite = TRUE)
    dirs <- list.dirs(hist_root, recursive = FALSE, full.names = TRUE)
    if (length(dirs) > history_retention) {
      info <- file.info(dirs)
      ord <- order(info$mtime, decreasing = TRUE)
      drop <- dirs[ord][seq(history_retention + 1L, length(dirs))]
      unlink(drop, recursive = TRUE, force = TRUE)
    }
  }

  invisible(list(summary = summary, bucket = bucket, calib = calib, model_comparison = cmp, stat_tests = stat_tests, rows = nrow(bt)))
}

if (!tolower(Sys.getenv("EVALUATE_MODEL_SOURCE_ONLY", unset = "false")) %in% c("1", "true", "yes")) {
  if (file.exists("config.R")) source("config.R")
  opts <- parse_args(commandArgs(trailingOnly = TRUE))
  if (is.na(as.Date(opts$start)) || is.na(as.Date(opts$end))) {
    stop("Usage: Rscript scripts/evaluate_model.R --start=YYYY-MM-DD --end=YYYY-MM-DD [--domain=player_props] [--out=output/eval_latest] [--cv=walk_forward|blocked_kfold] [--seed=42] [--perm_n=2000] [--boot_n=1000]")
  }
  res <- run_eval(
    start_date = as.Date(opts$start),
    end_date = as.Date(opts$end),
    domain = as.character(opts$domain %||% "player_props"),
    out_dir = as.character(opts$out %||% file.path("output", "eval_latest")),
    cv = as.character(opts$cv %||% "walk_forward"),
    backtest_dir = as.character(opts$backtest_dir %||% file.path("backtest", "results")),
    keep_history = isTRUE(opts$keep_history),
    history_retention = as.integer(opts$history_retention %||% 200L),
    seed = as.integer(opts$seed %||% 42L),
    perm_n = as.integer(opts$perm_n %||% 2000L),
    boot_n = as.integer(opts$boot_n %||% 1000L)
  )
  cat(sprintf("Evaluation complete: rows=%d, output=%s\n", as.integer(res$rows), as.character(opts$out)))
}
