if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

.pt_now_utc <- function() {
  format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}

.pt_norm_text <- function(x) {
  y <- tolower(trimws(as.character(x %||% "")))
  y[is.na(y)] <- ""
  y
}

.pt_norm_name <- function(x) {
  raw <- as.character(x %||% "")
  if (exists(".normalize_name", mode = "function")) {
    out <- tryCatch(.normalize_name(raw), error = function(e) raw)
    return(.pt_norm_text(out))
  }
  .pt_norm_text(gsub("[^A-Za-z0-9 ]+", "", raw))
}

.pt_norm_team <- function(x) {
  raw <- as.character(x %||% "")
  if (exists("nba_team_to_abbrev", mode = "function")) {
    out <- tryCatch(nba_team_to_abbrev(raw), error = function(e) raw)
    return(.pt_norm_text(out))
  }
  .pt_norm_text(raw)
}

.pt_norm_book <- function(x) {
  b <- .pt_norm_text(x)
  b <- gsub("[^a-z0-9]+", "", b)
  b[is.na(b)] <- ""
  b
}

.pt_pick_col <- function(df, candidates, default = NA) {
  for (nm in candidates) {
    if (nm %in% names(df)) return(df[[nm]])
  }
  rep(default, nrow(df))
}

.pt_clamp01 <- function(x) {
  v <- suppressWarnings(as.numeric(x))
  pmin(pmax(v, 0), 1)
}

create_runtime_stage_timer <- function(enable = TRUE) {
  env <- new.env(parent = emptyenv())
  env$enabled <- isTRUE(enable)
  env$rows <- data.frame(stage = character(), elapsed_sec = numeric(), stringsAsFactors = FALSE)
  env$add <- function(stage, elapsed_sec) {
    if (!isTRUE(env$enabled)) return(invisible(NULL))
    env$rows <- rbind(
      env$rows,
      data.frame(
        stage = as.character(stage %||% "unknown"),
        elapsed_sec = suppressWarnings(as.numeric(elapsed_sec %||% NA_real_)),
        stringsAsFactors = FALSE
      )
    )
    invisible(NULL)
  }
  env
}

runtime_stage_measure <- function(timer, stage, expr) {
  t0 <- proc.time()
  out <- force(expr)
  elapsed <- as.numeric((proc.time() - t0)[["elapsed"]])
  if (is.environment(timer) && exists("add", envir = timer, inherits = FALSE)) {
    timer$add(stage, elapsed)
  }
  out
}

runtime_stage_table <- function(timer) {
  if (!is.environment(timer) || !exists("rows", envir = timer, inherits = FALSE)) {
    return(data.frame(stage = character(), elapsed_sec = numeric(), stringsAsFactors = FALSE))
  }
  timer$rows
}

.pt_prepare_prop_refresh <- function(df) {
  x <- tibble::as_tibble(df %||% tibble::tibble())
  if (nrow(x) == 0) return(x)
  x <- x %>%
    dplyr::mutate(
      event_id = as.character(.pt_pick_col(., c("event_id", "game_id"), NA_character_)),
      game_id = as.character(.pt_pick_col(., c("game_id", "event_id"), NA_character_)),
      player_id = as.character(.pt_pick_col(., c("player_id"), NA_character_)),
      player_name = as.character(.pt_pick_col(., c("player_name"), NA_character_)),
      team = as.character(.pt_pick_col(., c("team"), NA_character_)),
      stat_type = tolower(as.character(.pt_pick_col(., c("stat_type", "stat"), NA_character_))),
      line = suppressWarnings(as.numeric(.pt_pick_col(., c("line"), NA_real_))),
      over_odds = suppressWarnings(as.numeric(.pt_pick_col(., c("over_odds", "odds_over"), NA_real_))),
      under_odds = suppressWarnings(as.numeric(.pt_pick_col(., c("under_odds", "odds_under"), NA_real_))),
      bookmaker = as.character(.pt_pick_col(., c("bookmaker", "sportsbook"), NA_character_)),
      last_update_utc = as.character(.pt_pick_col(., c("last_update_utc", "last_update"), NA_character_)),
      source = as.character(.pt_pick_col(., c("source"), NA_character_)),
      .row_id_refresh = dplyr::row_number(),
      .event_key = dplyr::coalesce(event_id, game_id),
      .book_norm = .pt_norm_book(bookmaker),
      .player_id_norm = .pt_norm_text(player_id),
      .name_norm = .pt_norm_name(player_name),
      .team_norm = .pt_norm_team(team),
      .stat_norm = .pt_norm_text(stat_type),
      .line_ts = suppressWarnings(as.POSIXct(last_update_utc, tz = "UTC")),
      .line_ts_num = suppressWarnings(as.numeric(.line_ts))
    )
  x
}

.pt_prepare_prop_base <- function(df) {
  x <- tibble::as_tibble(df %||% tibble::tibble())
  if (nrow(x) == 0) return(x)
  if (!"bookmaker" %in% names(x) && "sportsbook" %in% names(x)) x$bookmaker <- x$sportsbook
  if (!"bookmaker" %in% names(x)) x$bookmaker <- NA_character_
  if (!"stat_type" %in% names(x) && "stat" %in% names(x)) x$stat_type <- x$stat
  x %>%
    dplyr::mutate(
      event_id = as.character(.pt_pick_col(., c("event_id", "game_id"), NA_character_)),
      game_id = as.character(.pt_pick_col(., c("game_id", "event_id"), NA_character_)),
      player_id = as.character(.pt_pick_col(., c("player_id"), NA_character_)),
      player_name = as.character(.pt_pick_col(., c("player_name"), NA_character_)),
      team = as.character(.pt_pick_col(., c("team"), NA_character_)),
      stat_type = tolower(as.character(.pt_pick_col(., c("stat_type", "stat"), NA_character_))),
      line = suppressWarnings(as.numeric(.pt_pick_col(., c("line"), NA_real_))),
      over_odds = suppressWarnings(as.numeric(.pt_pick_col(., c("over_odds", "odds_over"), NA_real_))),
      under_odds = suppressWarnings(as.numeric(.pt_pick_col(., c("under_odds", "odds_under"), NA_real_))),
      .row_id = dplyr::row_number(),
      .event_key = dplyr::coalesce(event_id, game_id),
      .book_norm = .pt_norm_book(bookmaker),
      .player_id_norm = .pt_norm_text(player_id),
      .name_norm = .pt_norm_name(player_name),
      .team_norm = .pt_norm_team(team),
      .stat_norm = .pt_norm_text(stat_type)
    )
}

.pt_match_refresh_row <- function(base_row, refresh_df, require_key_match = TRUE) {
  if (nrow(refresh_df) == 0) return(NULL)
  event_key <- as.character(base_row$.event_key %||% "")
  stat_norm <- as.character(base_row$.stat_norm %||% "")
  book_norm <- as.character(base_row$.book_norm %||% "")
  pid_norm <- as.character(base_row$.player_id_norm %||% "")
  name_norm <- as.character(base_row$.name_norm %||% "")
  team_norm <- as.character(base_row$.team_norm %||% "")
  base_line <- suppressWarnings(as.numeric(base_row$line %||% NA_real_))

  cand <- refresh_df
  if (nzchar(event_key)) cand <- cand[cand$.event_key == event_key, , drop = FALSE]
  if (nzchar(stat_norm)) cand <- cand[cand$.stat_norm == stat_norm, , drop = FALSE]
  if (nzchar(book_norm)) cand <- cand[cand$.book_norm == book_norm, , drop = FALSE]
  if (nrow(cand) == 0 && !isTRUE(require_key_match)) {
    cand <- refresh_df
    if (nzchar(event_key)) cand <- cand[cand$.event_key == event_key, , drop = FALSE]
    if (nzchar(stat_norm)) cand <- cand[cand$.stat_norm == stat_norm, , drop = FALSE]
  }
  if (nrow(cand) == 0) return(NULL)

  if (nzchar(pid_norm)) {
    cand_pid <- cand[cand$.player_id_norm == pid_norm, , drop = FALSE]
    if (nrow(cand_pid) > 0) cand <- cand_pid
  } else {
    cand_name <- cand
    if (nzchar(name_norm)) cand_name <- cand_name[cand_name$.name_norm == name_norm, , drop = FALSE]
    if (nzchar(team_norm)) {
      cand_team <- cand_name[cand_name$.team_norm == team_norm, , drop = FALSE]
      if (nrow(cand_team) > 0) cand_name <- cand_team
    }
    if (nrow(cand_name) > 0) cand <- cand_name
  }
  if (nrow(cand) == 0) return(NULL)

  cand <- cand %>%
    dplyr::mutate(
      .line_delta_abs = abs(suppressWarnings(as.numeric(line)) - base_line),
      .line_exact = ifelse(
        is.finite(suppressWarnings(as.numeric(line))) & is.finite(base_line) &
          abs(suppressWarnings(as.numeric(line)) - base_line) <= 1e-9,
        1L, 0L
      ),
      .line_delta_abs = ifelse(is.finite(.line_delta_abs), .line_delta_abs, Inf),
      .line_ts_num = ifelse(is.finite(.line_ts_num), .line_ts_num, -Inf)
    ) %>%
    dplyr::arrange(dplyr::desc(.line_exact), .line_delta_abs, dplyr::desc(.line_ts_num), .row_id_refresh)
  cand[1, , drop = FALSE]
}

.pt_prob_from_sim <- function(sim_list, player_id, stat_type, line) {
  if (is.null(sim_list) || length(sim_list) == 0) return(NA_real_)
  pid <- as.character(player_id %||% "")
  stat <- tolower(trimws(as.character(stat_type %||% "")))
  if (!nzchar(pid) || !is.finite(suppressWarnings(as.numeric(line)))) return(NA_real_)
  if (!(pid %in% names(sim_list))) return(NA_real_)
  col_idx <- match(stat, c("points", "rebounds", "assists", "pra"))
  if (is.na(col_idx)) return(NA_real_)
  sims <- sim_list[[pid]]
  if (is.null(sims) || is.null(dim(sims)) || ncol(sims) < col_idx) return(NA_real_)
  mean(sims[, col_idx] > suppressWarnings(as.numeric(line)), na.rm = TRUE)
}

.pt_effective_shrinkage <- function(df) {
  x <- tibble::as_tibble(df %||% tibble::tibble())
  if (nrow(x) == 0) return(numeric())
  model <- suppressWarnings(as.numeric(.pt_pick_col(x, c("prob_over_model_for_blend"), NA_real_)))
  market <- suppressWarnings(as.numeric(.pt_pick_col(x, c("final_market_prob_over", "market_prob_over"), NA_real_)))
  blended <- suppressWarnings(as.numeric(.pt_pick_col(x, c("blended_prob_over"), NA_real_)))
  denom <- market - model
  eff <- (blended - model) / denom
  eff[!is.finite(eff)] <- NA_real_
  eff <- pmin(pmax(eff, 0), 1)
  fallback <- if (exists("SHRINKAGE")) suppressWarnings(as.numeric(SHRINKAGE)) else 0.70
  eff[is.na(eff)] <- fallback
  eff
}

.pt_recompute_prop_market <- function(df) {
  x <- tibble::as_tibble(df %||% tibble::tibble())
  if (nrow(x) == 0) return(x)
  x <- x %>%
    dplyr::mutate(
      raw_implied_prob_over = if (exists("odds_to_implied_probability", mode = "function")) odds_to_implied_probability(over_odds) else NA_real_,
      raw_implied_prob_under = if (exists("odds_to_implied_probability", mode = "function")) odds_to_implied_probability(under_odds) else NA_real_
    ) %>%
    dplyr::mutate(
      .impl_sum = raw_implied_prob_over + raw_implied_prob_under,
      .has_pair = !is.na(raw_implied_prob_over) & !is.na(raw_implied_prob_under) & .impl_sum > 0,
      no_vig_prob_over = ifelse(.has_pair, raw_implied_prob_over / .impl_sum, raw_implied_prob_over),
      no_vig_prob_under = ifelse(.has_pair, raw_implied_prob_under / .impl_sum, raw_implied_prob_under),
      vig_unknown = !.has_pair,
      market_prob_over = no_vig_prob_over,
      market_prob_under = no_vig_prob_under
    ) %>%
    dplyr::select(-.impl_sum, -.has_pair)
  x
}

.pt_apply_benchmark_market <- function(df) {
  x <- tibble::as_tibble(df %||% tibble::tibble())
  if (nrow(x) == 0) return(x)
  if (!"bookmaker" %in% names(x) && "sportsbook" %in% names(x)) x$bookmaker <- x$sportsbook
  if (!"bookmaker" %in% names(x)) x$bookmaker <- NA_character_
  if (!"stat_type" %in% names(x) && "stat" %in% names(x)) x$stat_type <- x$stat
  drop_cols <- intersect(
    c(
      "benchmark_market_prob_over", "benchmark_market_prob_under", "benchmark_bookmaker",
      "benchmark_is_draftkings", "benchmark_available",
      "market_anchor_over", "market_anchor_under",
      "final_market_prob_over", "final_market_prob_under"
    ),
    names(x)
  )
  if (length(drop_cols) > 0) {
    x <- x %>% dplyr::select(-dplyr::all_of(drop_cols))
  }

  benchmark_book <- if (exists("SHRINKAGE_BENCHMARK_BOOK")) {
    .pt_norm_book(SHRINKAGE_BENCHMARK_BOOK)
  } else {
    "draftkings"
  }
  use_benchmark <- if (exists("SHRINKAGE_USE_BENCHMARK_BOOK")) isTRUE(SHRINKAGE_USE_BENCHMARK_BOOK) else TRUE
  group_cols <- intersect(c("event_id", "game_id", "player_id", "player_name", "stat_type", "line"), names(x))
  if (length(group_cols) == 0) {
    x$.benchmark_row_id <- seq_len(nrow(x))
    group_cols <- ".benchmark_row_id"
  }

  lookup <- x %>%
    dplyr::mutate(
      .book_norm = .pt_norm_book(bookmaker),
      .is_benchmark = .book_norm == benchmark_book,
      .has_market = !is.na(market_prob_over) & !is.na(market_prob_under)
    ) %>%
    dplyr::group_by(dplyr::across(dplyr::all_of(group_cols))) %>%
    dplyr::arrange(dplyr::desc(.is_benchmark), dplyr::desc(.has_market), .by_group = TRUE) %>%
    dplyr::slice(1L) %>%
    dplyr::ungroup() %>%
    dplyr::select(
      dplyr::all_of(group_cols),
      benchmark_market_prob_over = market_prob_over,
      benchmark_market_prob_under = market_prob_under,
      benchmark_bookmaker = bookmaker
    )

  x <- x %>%
    dplyr::left_join(lookup, by = group_cols) %>%
    dplyr::mutate(
      benchmark_market_prob_over = suppressWarnings(as.numeric(benchmark_market_prob_over)),
      benchmark_market_prob_under = suppressWarnings(as.numeric(benchmark_market_prob_under)),
      benchmark_bookmaker = as.character(benchmark_bookmaker),
      benchmark_is_draftkings = .pt_norm_book(benchmark_bookmaker) == benchmark_book,
      benchmark_available = !is.na(benchmark_market_prob_over) & !is.na(benchmark_market_prob_under),
      market_anchor_over = ifelse(isTRUE(use_benchmark) & benchmark_available, benchmark_market_prob_over, market_prob_over),
      market_anchor_under = ifelse(isTRUE(use_benchmark) & benchmark_available, benchmark_market_prob_under, market_prob_under),
      final_market_prob_over = market_anchor_over,
      final_market_prob_under = market_anchor_under
    )
  x
}

.pt_reprice_game_props <- function(base_props,
                                   refreshed_props_game,
                                   sim_list,
                                   allow_line_change = TRUE,
                                   require_key_match = TRUE) {
  old <- .pt_prepare_prop_base(base_props)
  if (nrow(old) == 0) {
    return(list(
      props = tibble::as_tibble(base_props %||% tibble::tibble()),
      diagnostics = tibble::tibble(),
      attempted = 0L,
      updated = 0L,
      unmatched = 0L
    ))
  }
  refresh <- .pt_prepare_prop_refresh(refreshed_props_game)
  new <- old
  matched_ok <- rep(FALSE, nrow(old))
  unmatched_reason <- rep("", nrow(old))
  for (i in seq_len(nrow(old))) {
    m <- .pt_match_refresh_row(old[i, , drop = FALSE], refresh, require_key_match = isTRUE(require_key_match))
    if (is.null(m) || nrow(m) == 0) {
      unmatched_reason[[i]] <- "no_key_match"
      next
    }
    old_line <- suppressWarnings(as.numeric(old$line[[i]]))
    new_line <- suppressWarnings(as.numeric(m$line[[1]]))
    line_changed <- is.finite(old_line) && is.finite(new_line) && abs(new_line - old_line) > 1e-9
    if (isTRUE(line_changed) && !isTRUE(allow_line_change)) {
      unmatched_reason[[i]] <- "line_change_disallowed"
      next
    }
    if (isTRUE(line_changed)) {
      p <- .pt_prob_from_sim(sim_list, old$player_id[[i]], old$stat_type[[i]], new_line)
      if (!is.finite(p)) {
        unmatched_reason[[i]] <- "line_change_missing_sim_match"
        next
      }
      new$prob_over[[i]] <- p
      new$prob_under[[i]] <- 1 - p
    }
    new$line[[i]] <- new_line
    new$over_odds[[i]] <- suppressWarnings(as.numeric(m$over_odds[[1]]))
    new$under_odds[[i]] <- suppressWarnings(as.numeric(m$under_odds[[1]]))
    if ("odds_over" %in% names(new)) new$odds_over[[i]] <- new$over_odds[[i]]
    if ("odds_under" %in% names(new)) new$odds_under[[i]] <- new$under_odds[[i]]
    if ("bookmaker" %in% names(new)) new$bookmaker[[i]] <- as.character(m$bookmaker[[1]])
    if ("sportsbook" %in% names(new)) new$sportsbook[[i]] <- as.character(m$bookmaker[[1]])
    if ("last_update_utc" %in% names(new)) new$last_update_utc[[i]] <- as.character(m$last_update_utc[[1]])
    if ("last_update" %in% names(new)) new$last_update[[i]] <- as.character(m$last_update_utc[[1]])
    if ("source" %in% names(new)) new$source[[i]] <- as.character(m$source[[1]])
    matched_ok[[i]] <- TRUE
  }

  repriced_idx <- which(matched_ok)
  if (length(repriced_idx) > 0) {
    eff_shrink <- .pt_effective_shrinkage(old)
    work <- new[repriced_idx, , drop = FALSE] %>%
      .pt_recompute_prop_market() %>%
      .pt_apply_benchmark_market()

    if (exists("apply_calibration", mode = "function")) {
      work <- tryCatch(
        apply_calibration(work, if (exists("CALIBRATION_METHOD")) CALIBRATION_METHOD else "iso"),
        error = function(e) work
      )
    }
    model_for_blend <- if ("prob_over_cal" %in% names(work)) {
      suppressWarnings(as.numeric(work$prob_over_cal))
    } else {
      suppressWarnings(as.numeric(work$prob_over))
    }
    if ("side_bias_shift_logit" %in% names(work)) {
      shift <- suppressWarnings(as.numeric(work$side_bias_shift_logit))
      scale <- if ("side_bias_guard_scale" %in% names(work)) suppressWarnings(as.numeric(work$side_bias_guard_scale)) else rep(1, nrow(work))
      allow <- if ("side_bias_guard_allow" %in% names(work)) {
        !is.na(work$side_bias_guard_allow) & as.logical(work$side_bias_guard_allow)
      } else {
        rep(TRUE, nrow(work))
      }
      base_logit <- stats::qlogis(pmin(pmax(model_for_blend, 1e-6), 1 - 1e-6))
      adj <- ifelse(allow & is.finite(shift), shift * ifelse(is.finite(scale), scale, 1), 0)
      model_for_blend <- stats::plogis(base_logit + adj)
    }

    work$prob_over_model_for_blend <- model_for_blend
    work$prob_under_model_for_blend <- 1 - model_for_blend
    shrink_sub <- eff_shrink[repriced_idx]
    shrink_sub[!is.finite(shrink_sub)] <- if (exists("SHRINKAGE")) suppressWarnings(as.numeric(SHRINKAGE)) else 0.70
    work$blended_prob_over <- if (exists("shrink_probability_toward_market", mode = "function")) {
      shrink_probability_toward_market(model_for_blend, work$final_market_prob_over, shrink_sub)
    } else {
      (1 - shrink_sub) * model_for_blend + shrink_sub * suppressWarnings(as.numeric(work$final_market_prob_over))
    }
    work$blended_prob_under <- 1 - work$blended_prob_over

    if (exists("apply_gating_calibration_vector", mode = "function")) {
      work$prob_over_recal <- tryCatch(
        apply_gating_calibration_vector(
          pred = work$blended_prob_over,
          stat_type = work$stat_type,
          preferred_method = {
            pm <- if (exists("GATING_CALIBRATION_PREFERRED_METHOD")) {
              tolower(trimws(as.character(GATING_CALIBRATION_PREFERRED_METHOD %||% "")))
            } else {
              ""
            }
            if (nzchar(pm)) pm else NULL
          }
        ),
        error = function(e) work$blended_prob_over
      )
    } else {
      work$prob_over_recal <- work$blended_prob_over
    }
    work$prob_over_recal <- .pt_clamp01(work$prob_over_recal)
    work$prob_under_recal <- 1 - work$prob_over_recal

    if (exists("SLOPE_RECAL_ENABLE") && isTRUE(SLOPE_RECAL_ENABLE) &&
        exists(".apply_slope_recalibration", mode = "function")) {
      work$prob_over_recal <- .pt_clamp01(.apply_slope_recalibration(work$prob_over_recal, work$stat_type))
      work$prob_under_recal <- 1 - work$prob_over_recal
    }

    pending_applied <- if ("research_pending_shrinkage_applied" %in% names(old)) {
      !is.na(old$research_pending_shrinkage_applied[repriced_idx]) & as.logical(old$research_pending_shrinkage_applied[repriced_idx])
    } else {
      rep(FALSE, length(repriced_idx))
    }
    pending_target <- if ("research_pending_shrinkage_target" %in% names(old)) {
      suppressWarnings(as.numeric(old$research_pending_shrinkage_target[repriced_idx]))
    } else {
      rep(NA_real_, length(repriced_idx))
    }
    extra_weight <- ifelse(
      pending_applied & is.finite(pending_target) & pending_target > shrink_sub & shrink_sub < 1,
      (pending_target - shrink_sub) / (1 - shrink_sub),
      0
    )
    extra_weight <- pmin(pmax(extra_weight, 0), 1)
    has_extra <- is.finite(extra_weight) & extra_weight > 0
    if (any(has_extra) && exists("shrink_probability_toward_market", mode = "function")) {
      work$prob_over_recal[has_extra] <- shrink_probability_toward_market(
        work$prob_over_recal[has_extra],
        work$final_market_prob_over[has_extra],
        extra_weight[has_extra]
      )
      work$prob_under_recal <- 1 - work$prob_over_recal
    }
    if ("research_pending_shrinkage_applied" %in% names(work)) {
      work$research_pending_shrinkage_applied <- pending_applied
    }
    if ("research_pending_shrinkage_target" %in% names(work)) {
      work$research_pending_shrinkage_target <- pending_target
    }

    ## [Sprint 33] Edge clamp after repricing
    .max_pe <- if (exists("MAX_PROP_EDGE")) MAX_PROP_EDGE else 0.10
    if ("market_prob_over" %in% names(work)) {
      work$prob_over_recal <- pmin(pmax(work$prob_over_recal,
        work$market_prob_over - .max_pe), work$market_prob_over + .max_pe)
      if (exists("clamp_probability", mode = "function")) {
        work$prob_over_recal <- clamp_probability(work$prob_over_recal)
      }
      work$prob_under_recal <- 1 - work$prob_over_recal
    }

    .max_ev <- if (exists("MAX_DISPLAY_EV")) MAX_DISPLAY_EV else 0.15
    if (exists("expected_value_units", mode = "function")) {
      work$ev_over <- pmin(pmax(
        expected_value_units(work$prob_over_recal, work$over_odds),
        -.max_ev), .max_ev)
      work$ev_under <- pmin(pmax(
        expected_value_units(work$prob_under_recal, work$under_odds),
        -.max_ev), .max_ev)
    }
    if (exists("classify_edge_magnitude", mode = "function")) {
      work$edge_over_class <- classify_edge_magnitude(work$ev_over)
      work$edge_under_class <- classify_edge_magnitude(work$ev_under)
    }
    if (exists("conservative_kelly_stake", mode = "function")) {
      work$stake_over <- conservative_kelly_stake(work$prob_over_recal, work$over_odds, KELLY_FRACTION, MAX_EDGE, MAX_STAKE)
      work$stake_under <- conservative_kelly_stake(work$prob_under_recal, work$under_odds, KELLY_FRACTION, MAX_EDGE, MAX_STAKE)
    }
    if (exists("compute_stake_units", mode = "function")) {
      u_size <- if (exists("UNIT_SIZE")) UNIT_SIZE else 1.0
      work$stake_units_over <- compute_stake_units(work$stake_over, u_size)
      work$stake_units_under <- compute_stake_units(work$stake_under, u_size)
    }
    if (exists("compute_stake_usd", mode = "function")) {
      u_val <- if (exists("UNIT_VALUE_USD")) UNIT_VALUE_USD else 25
      work$stake_usd_over <- compute_stake_usd(work$stake_units_over, u_val)
      work$stake_usd_under <- compute_stake_usd(work$stake_units_under, u_val)
    }
    new[repriced_idx, names(work)] <- work
  }

  old_best <- pmax(suppressWarnings(as.numeric(old$ev_over)), suppressWarnings(as.numeric(old$ev_under)), na.rm = TRUE)
  new_best <- pmax(suppressWarnings(as.numeric(new$ev_over)), suppressWarnings(as.numeric(new$ev_under)), na.rm = TRUE)
  flip <- ((old_best > 0 & new_best <= 0) | (old_best <= 0 & new_best > 0))
  flip[is.na(flip)] <- FALSE

  diag <- tibble::tibble(
    row_id = as.integer(old$.row_id),
    event_id = as.character(old$event_id),
    game_id = as.character(old$game_id),
    player_id = as.character(old$player_id),
    player_name = as.character(old$player_name),
    team = as.character(old$team),
    stat_type = as.character(old$stat_type),
    bookmaker = as.character(new$bookmaker %||% old$bookmaker),
    old_line = suppressWarnings(as.numeric(old$line)),
    new_line = suppressWarnings(as.numeric(new$line)),
    delta_line = suppressWarnings(as.numeric(new$line) - as.numeric(old$line)),
    old_over_odds = suppressWarnings(as.numeric(old$over_odds)),
    new_over_odds = suppressWarnings(as.numeric(new$over_odds)),
    delta_over_odds = suppressWarnings(as.numeric(new$over_odds) - as.numeric(old$over_odds)),
    old_under_odds = suppressWarnings(as.numeric(old$under_odds)),
    new_under_odds = suppressWarnings(as.numeric(new$under_odds)),
    delta_under_odds = suppressWarnings(as.numeric(new$under_odds) - as.numeric(old$under_odds)),
    old_market_prob_over = suppressWarnings(as.numeric(old$market_prob_over)),
    new_market_prob_over = suppressWarnings(as.numeric(new$market_prob_over)),
    delta_implied_prob_over = suppressWarnings(as.numeric(new$market_prob_over) - as.numeric(old$market_prob_over)),
    old_best_ev = old_best,
    new_best_ev = new_best,
    ev_sign_flip = as.logical(flip),
    matched = matched_ok,
    unmatched_reason = ifelse(matched_ok, "", unmatched_reason)
  )

  list(
    props = new %>% dplyr::select(-dplyr::any_of(c(
      ".row_id", ".event_key", ".book_norm", ".player_id_norm", ".name_norm", ".team_norm", ".stat_norm"
    ))),
    diagnostics = diag,
    attempted = as.integer(nrow(old)),
    updated = as.integer(sum(matched_ok, na.rm = TRUE)),
    unmatched = as.integer(sum(!matched_ok, na.rm = TRUE))
  )
}

.pt_reprice_props_all_games <- function(results,
                                        refreshed_prop_lines,
                                        allow_line_change = TRUE,
                                        require_key_match = TRUE) {
  out <- results
  if (is.null(out$results) || length(out$results) == 0) {
    return(list(results = out, diagnostics = tibble::tibble(), attempted = 0L, updated = 0L, unmatched = 0L))
  }
  refresh <- .pt_prepare_prop_refresh(refreshed_prop_lines)
  diag_rows <- list()
  attempted <- 0L
  updated <- 0L
  unmatched <- 0L

  for (gid in names(out$results)) {
    g <- out$results[[gid]]
    base_props <- tibble::as_tibble(g$prop_probs %||% tibble::tibble())
    if (nrow(base_props) == 0) next
    refresh_game <- refresh
    if (nrow(refresh_game) > 0) {
      refresh_game <- refresh_game[
        refresh_game$event_id %in% as.character(gid) | refresh_game$game_id %in% as.character(gid),
        , drop = FALSE
      ]
    }
    repriced <- .pt_reprice_game_props(
      base_props = base_props,
      refreshed_props_game = refresh_game,
      sim_list = g$sim_list %||% list(),
      allow_line_change = isTRUE(allow_line_change),
      require_key_match = isTRUE(require_key_match)
    )
    g$prop_probs <- repriced$props
    out$results[[gid]] <- g
    if (nrow(repriced$diagnostics) > 0) {
      repriced$diagnostics$game_id <- as.character(gid)
      diag_rows[[length(diag_rows) + 1L]] <- repriced$diagnostics
    }
    attempted <- attempted + as.integer(repriced$attempted %||% 0L)
    updated <- updated + as.integer(repriced$updated %||% 0L)
    unmatched <- unmatched + as.integer(repriced$unmatched %||% 0L)
  }

  out$prop_market_table <- dplyr::bind_rows(lapply(out$results, function(g) {
    if (!is.null(g$prop_probs) && nrow(g$prop_probs) > 0) g$prop_probs
  }))
  list(
    results = out,
    diagnostics = dplyr::bind_rows(diag_rows),
    attempted = as.integer(attempted),
    updated = as.integer(updated),
    unmatched = as.integer(unmatched)
  )
}

.pt_reprice_team_markets_all_games <- function(results, refreshed_team_markets) {
  out <- results
  if (is.null(out$results) || length(out$results) == 0) {
    return(list(results = out, attempted = 0L, updated = 0L, unmatched = 0L))
  }
  refreshed <- tibble::as_tibble(refreshed_team_markets %||% tibble::tibble())
  if (!"event_id" %in% names(refreshed) && "game_id" %in% names(refreshed)) refreshed$event_id <- refreshed$game_id
  if (!"game_id" %in% names(refreshed) && "event_id" %in% names(refreshed)) refreshed$game_id <- refreshed$event_id
  refreshed$event_id <- as.character(refreshed$event_id %||% NA_character_)
  refreshed$game_id <- as.character(refreshed$game_id %||% NA_character_)

  attempted <- 0L
  updated <- 0L
  unmatched <- 0L
  for (gid in names(out$results)) {
    g <- out$results[[gid]]
    base_tm <- tibble::as_tibble(g$team_market_probs %||% tibble::tibble())
    if (nrow(base_tm) == 0) next
    attempted <- attempted + as.integer(nrow(base_tm))
    tm_game <- refreshed
    if (nrow(tm_game) > 0) {
      tm_game <- tm_game[
        tm_game$event_id %in% as.character(gid) | tm_game$game_id %in% as.character(gid),
        , drop = FALSE
      ]
    }
    if (nrow(tm_game) == 0 || !exists("score_team_markets", mode = "function")) {
      unmatched <- unmatched + as.integer(nrow(base_tm))
      next
    }
    ## Use post-allocator game_players if available (avoids double-counting
    ## minute normalization with stale player_rates that have pre-scale projected_minutes).
    game_players <- if (!is.null(g$game_players_post_alloc) && is.data.frame(g$game_players_post_alloc) && nrow(g$game_players_post_alloc) > 0) {
      g$game_players_post_alloc
    } else {
      player_rates <- tibble::as_tibble(out$player_rates %||% tibble::tibble())
      player_rates %>% dplyr::filter(team %in% c(g$home_team %||% NA_character_, g$away_team %||% NA_character_))
    }
    rescored <- tryCatch(
      score_team_markets(
        game_result = g,
        game_players = game_players,
        team_markets = tm_game,
        home_team = g$home_team,
        away_team = g$away_team
      ),
      error = function(e) tibble::tibble()
    )
    if (nrow(rescored) == 0) {
      unmatched <- unmatched + as.integer(nrow(base_tm))
      next
    }
    g$team_market_probs <- rescored
    out$results[[gid]] <- g
    updated <- updated + as.integer(nrow(rescored))
    if (nrow(rescored) < nrow(base_tm)) {
      unmatched <- unmatched + as.integer(nrow(base_tm) - nrow(rescored))
    }
  }
  out$team_market_table <- dplyr::bind_rows(lapply(out$results, function(g) {
    if (!is.null(g$team_market_probs) && nrow(g$team_market_probs) > 0) g$team_market_probs
  }))
  list(results = out, attempted = as.integer(attempted), updated = as.integer(updated), unmatched = as.integer(unmatched))
}

.pt_build_line_movement_summary <- function(diag_tbl) {
  d <- tibble::as_tibble(diag_tbl %||% tibble::tibble())
  if (nrow(d) == 0) {
    return(list(
      rows_compared = 0L,
      delta_line_mean = NA_real_,
      delta_line_abs_mean = NA_real_,
      delta_over_odds_mean = NA_real_,
      delta_under_odds_mean = NA_real_,
      delta_implied_prob_over_mean = NA_real_,
      ev_sign_flips = 0L
    ))
  }
  list(
    rows_compared = as.integer(nrow(d)),
    delta_line_mean = suppressWarnings(mean(as.numeric(d$delta_line), na.rm = TRUE)),
    delta_line_abs_mean = suppressWarnings(mean(abs(as.numeric(d$delta_line)), na.rm = TRUE)),
    delta_over_odds_mean = suppressWarnings(mean(as.numeric(d$delta_over_odds), na.rm = TRUE)),
    delta_under_odds_mean = suppressWarnings(mean(as.numeric(d$delta_under_odds), na.rm = TRUE)),
    delta_implied_prob_over_mean = suppressWarnings(mean(as.numeric(d$delta_implied_prob_over), na.rm = TRUE)),
    ev_sign_flips = as.integer(sum(as.logical(d$ev_sign_flip), na.rm = TRUE))
  )
}

apply_two_stage_pregame_reprice <- function(results,
                                            run_date,
                                            force_refresh_cycle = FALSE,
                                            live_mode = FALSE,
                                            log_fn = message) {
  out <- list(
    results = results,
    attempted = FALSE,
    line_timing_mode = "single_stage_snapshot",
    lines_refetch_ts_utc = as.character(NA),
    rows_attempted = 0L,
    rows_updated = 0L,
    rows_unmatched = 0L,
    movement_summary = .pt_build_line_movement_summary(tibble::tibble()),
    diagnostics = tibble::tibble(),
    message = "Two-stage line repricing not attempted."
  )

  if (isTRUE(live_mode)) {
    out$line_timing_mode <- "live_mode_no_pregame_reprice"
    out$message <- "Skipped two-stage pregame repricing in live mode."
    return(out)
  }
  if (!exists("PREGAME_TWO_STAGE_LINE_REFRESH") || !isTRUE(PREGAME_TWO_STAGE_LINE_REFRESH)) {
    out$line_timing_mode <- "single_stage_snapshot"
    out$message <- "PREGAME_TWO_STAGE_LINE_REFRESH=FALSE"
    return(out)
  }
  if (is.null(results) || !is.list(results) || is.null(results$results) || length(results$results) == 0) {
    out$line_timing_mode <- "two_stage_refetch_last_no_games"
    out$message <- "No games available for two-stage repricing."
    return(out)
  }
  if (!exists("safe_load_lines", mode = "function")) {
    out$line_timing_mode <- "two_stage_refetch_last_unavailable"
    out$message <- "safe_load_lines() unavailable; cannot refetch lines."
    return(out)
  }

  schedule <- tibble::as_tibble(results$schedule %||% tibble::tibble())
  if (nrow(schedule) == 0 || !"game_id" %in% names(schedule)) {
    out$line_timing_mode <- "two_stage_refetch_last_no_schedule"
    out$message <- "No schedule rows available for line refetch."
    return(out)
  }

  date_used <- as.Date(results$schedule_date_used %||% run_date)
  event_ids <- unique(as.character(schedule$game_id))
  event_ids <- event_ids[!is.na(event_ids) & nzchar(event_ids)]
  if (length(event_ids) == 0) {
    out$line_timing_mode <- "two_stage_refetch_last_no_event_ids"
    out$message <- "No active event IDs available for line refetch."
    return(out)
  }

  force_refetch <- if (exists("PREGAME_LINE_REFETCH_FORCE_REFRESH")) {
    isTRUE(PREGAME_LINE_REFETCH_FORCE_REFRESH)
  } else {
    TRUE
  }
  require_match <- if (exists("PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH")) {
    isTRUE(PREGAME_LINE_REFETCH_REQUIRE_KEY_MATCH)
  } else {
    TRUE
  }
  allow_line_change <- if (exists("PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE")) {
    isTRUE(PREGAME_LINE_REFETCH_ALLOW_LINE_CHANGE_REPRICE)
  } else {
    TRUE
  }

  out$attempted <- TRUE
  out$lines_refetch_ts_utc <- .pt_now_utc()
  refreshed_props <- tryCatch(
    safe_load_lines(
      date = date_used,
      force_refresh = isTRUE(force_refetch),
      event_ids = event_ids,
      allow_empty = TRUE,
      live_mode = FALSE,
      schedule = schedule
    ),
    error = function(e) {
      if (is.function(log_fn)) log_fn(sprintf("Two-stage prop refetch failed: %s", conditionMessage(e)))
      tibble::tibble()
    }
  )
  if (is.null(refreshed_props)) refreshed_props <- tibble::tibble()

  refreshed_team <- tibble::tibble()
  if (exists("load_team_markets_multi_source", mode = "function")) {
    refreshed_team <- tryCatch(
      load_team_markets_multi_source(
        date = date_used,
        event_ids = event_ids,
        schedule = schedule,
        force_refresh = isTRUE(force_refetch),
        live_mode = FALSE
      ),
      error = function(e) {
        if (is.function(log_fn)) log_fn(sprintf("Two-stage team-market refetch failed: %s", conditionMessage(e)))
        tibble::tibble()
      }
    )
    if (is.null(refreshed_team)) refreshed_team <- tibble::tibble()
  }

  prop_reprice <- .pt_reprice_props_all_games(
    results = results,
    refreshed_prop_lines = refreshed_props,
    allow_line_change = isTRUE(allow_line_change),
    require_key_match = isTRUE(require_match)
  )
  team_reprice <- .pt_reprice_team_markets_all_games(
    results = prop_reprice$results,
    refreshed_team_markets = refreshed_team
  )

  out$results <- team_reprice$results
  out$diagnostics <- prop_reprice$diagnostics
  out$rows_attempted <- as.integer(prop_reprice$attempted %||% 0L)
  out$rows_updated <- as.integer(prop_reprice$updated %||% 0L)
  out$rows_unmatched <- as.integer(prop_reprice$unmatched %||% 0L)
  out$movement_summary <- .pt_build_line_movement_summary(prop_reprice$diagnostics)
  out$movement_summary$team_rows_attempted <- as.integer(team_reprice$attempted %||% 0L)
  out$movement_summary$team_rows_updated <- as.integer(team_reprice$updated %||% 0L)
  out$movement_summary$team_rows_unmatched <- as.integer(team_reprice$unmatched %||% 0L)
  out$line_timing_mode <- "two_stage_refetch_last"
  out$message <- sprintf(
    "Two-stage repricing complete: props updated=%d/%d unmatched=%d; team updated=%d/%d unmatched=%d.",
    as.integer(prop_reprice$updated %||% 0L),
    as.integer(prop_reprice$attempted %||% 0L),
    as.integer(prop_reprice$unmatched %||% 0L),
    as.integer(team_reprice$updated %||% 0L),
    as.integer(team_reprice$attempted %||% 0L),
    as.integer(team_reprice$unmatched %||% 0L)
  )
  if (is.function(log_fn)) log_fn(out$message)
  out
}
