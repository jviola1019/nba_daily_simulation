## =============================================================================
## Backtest Integrity Audit Helpers
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

.bti_norm_name <- function(x) {
  x <- tolower(trimws(as.character(x %||% NA_character_)))
  x <- gsub("[^a-z ]", "", x)
  x <- gsub("\\s+", " ", x)
  x
}

.bti_american_to_prob <- function(x) {
  if (exists("odds_to_implied_probability", mode = "function")) {
    return(suppressWarnings(as.numeric(odds_to_implied_probability(x))))
  }
  v <- suppressWarnings(as.numeric(x))
  out <- rep(NA_real_, length(v))
  pos <- !is.na(v) & v > 0
  neg <- !is.na(v) & v < 0
  out[pos] <- 100 / (v[pos] + 100)
  out[neg] <- abs(v[neg]) / (abs(v[neg]) + 100)
  out
}

## Delegate to canonical .pp_pick_prob_col (publish_policy.R, sourced first)
.bti_pick_prob_col <- function(df) {
  if (exists(".pp_pick_prob_col", mode = "function")) return(.pp_pick_prob_col(df))
  for (nm in c("prob_over_recal", "blended_prob_over", "prob_over_cal", "prob_over")) {
    if (nm %in% names(df)) return(nm)
  }
  NA_character_
}

.bti_expected_label_from_rows <- function(bt,
                                          push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude") {
  n <- if (is.null(bt)) 0L else nrow(bt)
  out <- list(
    actual_over = rep(NA_real_, n),
    actual_push = rep(NA_integer_, n)
  )
  if (n == 0L) return(out)

  actual_value <- if ("actual_value" %in% names(bt)) suppressWarnings(as.numeric(bt$actual_value)) else rep(NA_real_, n)
  line <- if ("line" %in% names(bt)) suppressWarnings(as.numeric(bt$line)) else rep(NA_real_, n)
  projection_domain <- if ("projection_domain" %in% names(bt)) tolower(trimws(as.character(bt$projection_domain))) else rep("player_props", n)
  market_type <- if ("market_type" %in% names(bt)) tolower(trimws(as.character(bt$market_type))) else rep(NA_character_, n)
  side <- if ("side" %in% names(bt)) tolower(trimws(as.character(bt$side))) else rep(NA_character_, n)

  tol <- 1e-9

  prop_mask <- is.na(projection_domain) | projection_domain != "team_markets"
  if (any(prop_mask)) {
    resolved <- resolve_prop_outcome(
      actual_value = actual_value[prop_mask],
      line = line[prop_mask],
      push_policy = push_policy
    )
    out$actual_over[prop_mask] <- suppressWarnings(as.numeric(resolved$actual_over))
    out$actual_push[prop_mask] <- suppressWarnings(as.integer(resolved$actual_push))
  }

  team_mask <- projection_domain == "team_markets"
  if (any(team_mask)) {
    idx <- which(team_mask)
    mkt <- market_type[idx]
    s <- side[idx]
    av <- actual_value[idx]
    ln <- line[idx]

    spread_mask <- !is.na(mkt) & mkt == "spreads" & is.finite(av) & is.finite(ln)
    if (any(spread_mask)) {
      z <- av[spread_mask] + ln[spread_mask]
      push <- as.integer(abs(z) <= tol)
      out$actual_push[idx[spread_mask]] <- push
      out$actual_over[idx[spread_mask]] <- ifelse(push == 1L, NA_real_, as.numeric(z > 0))
    }

    h2h_mask <- !is.na(mkt) & mkt == "h2h" & is.finite(av)
    if (any(h2h_mask)) {
      push <- as.integer(abs(av[h2h_mask]) <= tol)
      out$actual_push[idx[h2h_mask]] <- push
      out$actual_over[idx[h2h_mask]] <- ifelse(push == 1L, NA_real_, as.numeric(av[h2h_mask] > 0))
    }

    total_mask <- !is.na(mkt) & mkt %in% c("totals", "team_totals") & is.finite(av) & is.finite(ln)
    if (any(total_mask)) {
      total_idx <- idx[total_mask]
      total_side <- s[total_mask]
      total_av <- av[total_mask]
      total_ln <- ln[total_mask]
      push <- as.integer(abs(total_av - total_ln) <= tol)
      out$actual_push[total_idx] <- push

      is_over_side <- grepl("over", total_side, fixed = TRUE)
      is_under_side <- grepl("under", total_side, fixed = TRUE)
      expected <- rep(NA_real_, length(total_idx))
      expected[is_over_side] <- as.numeric(total_av[is_over_side] > total_ln[is_over_side])
      expected[is_under_side] <- as.numeric(total_av[is_under_side] < total_ln[is_under_side])
      expected[push == 1L] <- NA_real_
      out$actual_over[total_idx] <- expected
    }
  }

  out
}

resolve_prop_outcome <- function(actual_value,
                                 line,
                                 push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude") {
  v <- suppressWarnings(as.numeric(actual_value))
  l <- suppressWarnings(as.numeric(line))
  push <- as.integer(!is.na(v) & !is.na(l) & abs(v - l) <= 1e-9)
  over <- ifelse(!is.na(v) & !is.na(l) & v > l, 1, ifelse(!is.na(v) & !is.na(l) & v < l, 0, NA_real_))

  policy <- tolower(as.character(push_policy %||% "exclude"))
  if (policy == "half") {
    over <- ifelse(push == 1L, 0.5, over)
  } else if (policy == "under") {
    over <- ifelse(push == 1L, 0, over)
  } else {
    over <- ifelse(push == 1L, NA_real_, over)
  }

  list(
    actual_over = over,
    actual_push = push
  )
}

audit_backtest_integrity <- function(backtest_df = NULL,
                                     backtest_file = NA_character_,
                                     sample_n = if (exists("BACKTEST_INTEGRITY_SAMPLE_N")) suppressWarnings(as.integer(BACKTEST_INTEGRITY_SAMPLE_N)) else 50L,
                                     seed = 42L,
                                     push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude",
                                     resolve_label_sample = TRUE,
                                     write_log = TRUE,
                                     log_file = if (exists("BACKTEST_INTEGRITY_LOG_FILE")) as.character(BACKTEST_INTEGRITY_LOG_FILE) else file.path("run_logs", "integrity_audit_log.csv")) {
  if (is.null(backtest_df) && !is.na(backtest_file) && nzchar(backtest_file) && file.exists(backtest_file)) {
    backtest_df <- tryCatch(utils::read.csv(backtest_file, stringsAsFactors = FALSE), error = function(e) NULL)
  }
  if (is.null(backtest_df) || !is.data.frame(backtest_df) || nrow(backtest_df) == 0) {
    checks <- tibble(
      check_id = "backtest_non_empty",
      severity = "critical",
      failed = TRUE,
      n_issue = 1L,
      n_total = 0L,
      detail = "Backtest data frame is empty or unavailable."
    )
    return(list(
      ok = FALSE,
      checks = checks,
      critical_messages = checks$detail,
      warning_messages = character(),
      summary = "Backtest integrity audit failed: no rows."
    ))
  }

  bt <- as_tibble(backtest_df)
  if (is.na(sample_n) || sample_n < 1L) sample_n <- 50L

  checks <- list()
  add_check <- function(check_id, severity, failed, n_issue, n_total, detail) {
    checks[[length(checks) + 1L]] <<- tibble(
      check_id = as.character(check_id),
      severity = as.character(severity),
      failed = isTRUE(failed),
      n_issue = as.integer(n_issue %||% 0L),
      n_total = as.integer(n_total %||% 0L),
      detail = as.character(detail %||% "")
    )
  }

  ## ---------------------------------------------------------------------------
  ## Step 0A: Probability bounds + NaN/Inf logits
  ## ---------------------------------------------------------------------------
  model_col <- .bti_pick_prob_col(bt)
  if (!is.na(model_col)) {
    p_model <- suppressWarnings(as.numeric(bt[[model_col]]))
    n_total <- sum(!is.na(p_model))
    n_outside <- sum(!is.na(p_model) & (p_model < 0 | p_model > 1), na.rm = TRUE)
    add_check(
      "prob_bounds_model",
      "critical",
      n_outside > 0,
      n_outside,
      n_total,
      sprintf("Model probability bounds check on '%s': %d out-of-range rows.", model_col, n_outside)
    )
    lg <- suppressWarnings(qlogis(p_model))
    n_bad_logit <- sum(!is.na(p_model) & !is.finite(lg), na.rm = TRUE)
    add_check(
      "logit_finite_model",
      "critical",
      n_bad_logit > 0,
      n_bad_logit,
      n_total,
      sprintf("Model logits non-finite on '%s': %d rows.", model_col, n_bad_logit)
    )
  } else {
    add_check(
      "prob_bounds_model",
      "critical",
      TRUE,
      1L,
      0L,
      "No model probability column found in backtest CSV."
    )
  }

  if ("market_prob_over" %in% names(bt)) {
    p_mkt <- suppressWarnings(as.numeric(bt$market_prob_over))
    n_total <- sum(!is.na(p_mkt))
    n_outside <- sum(!is.na(p_mkt) & (p_mkt < 0 | p_mkt > 1), na.rm = TRUE)
    add_check(
      "prob_bounds_market",
      "critical",
      n_outside > 0,
      n_outside,
      n_total,
      sprintf("Market probability bounds check: %d out-of-range rows.", n_outside)
    )
    lg <- suppressWarnings(qlogis(p_mkt))
    n_bad_logit <- sum(!is.na(p_mkt) & !is.finite(lg), na.rm = TRUE)
    add_check(
      "logit_finite_market",
      "critical",
      n_bad_logit > 0,
      n_bad_logit,
      n_total,
      sprintf("Market logits non-finite: %d rows.", n_bad_logit)
    )
  }

  ## ---------------------------------------------------------------------------
  ## Step 0B: Label alignment + push handling
  ## ---------------------------------------------------------------------------
  if (all(c("actual_value", "line", "actual_over") %in% names(bt))) {
    resolved <- .bti_expected_label_from_rows(bt, push_policy = push_policy)
    expected <- suppressWarnings(as.numeric(resolved$actual_over))
    actual <- suppressWarnings(as.numeric(bt$actual_over))
    push <- suppressWarnings(as.integer(resolved$actual_push))

    keep <- !is.na(expected) & !is.na(actual)
    mismatch_mask <- keep & (actual != expected)
    mismatch <- sum(mismatch_mask, na.rm = TRUE)
    mismatch_detail_str <- ""
    if (mismatch > 0) {
      mm_idx <- which(mismatch_mask)
      mm_show <- head(mm_idx, 10)
      mm_examples <- vapply(mm_show, function(idx) {
        pn <- if ("player_name" %in% names(bt)) as.character(bt$player_name[idx]) else "?"
        st <- if ("stat" %in% names(bt)) as.character(bt$stat[idx]) else "?"
        ln <- if ("line" %in% names(bt)) as.character(bt$line[idx]) else "?"
        av <- if ("actual_value" %in% names(bt)) as.character(bt$actual_value[idx]) else "?"
        sprintf("row %d %s %s line=%s actual=%s expected=%s stored=%s",
                idx, pn, st, ln, av, expected[idx], actual[idx])
      }, character(1))
      mismatch_detail_str <- paste0(" Examples: ", paste(mm_examples, collapse = "; "))
    }
    add_check(
      "label_alignment_rows",
      "critical",
      mismatch > 0,
      mismatch,
      sum(keep, na.rm = TRUE),
      paste0(sprintf("Label alignment mismatch rows: %d.", mismatch), mismatch_detail_str)
    )

    push_leak <- sum(push == 1L & !is.na(actual), na.rm = TRUE)
    add_check(
      "push_exclusion_rows",
      "critical",
      push_leak > 0 && tolower(as.character(push_policy %||% "exclude")) == "exclude",
      push_leak,
      sum(push == 1L, na.rm = TRUE),
      sprintf("Push rows with non-NA label under policy '%s': %d.", push_policy, push_leak)
    )
  } else {
    add_check(
      "label_alignment_rows",
      "warning",
      FALSE,
      0L,
      0L,
      "Label alignment check skipped (actual_value/line/actual_over columns unavailable)."
    )
  }

  if (isTRUE(resolve_label_sample) &&
      all(c("game_date", "stat", "line") %in% names(bt)) &&
      exists("safe_load_player_logs", mode = "function")) {
    set.seed(seed)
    cand <- bt %>%
      mutate(
        game_date = as.Date(game_date),
        projection_domain = tolower(as.character(projection_domain %||% "player_props")),
        stat = tolower(as.character(stat)),
        line = suppressWarnings(as.numeric(line)),
        .name_norm = .bti_norm_name(player_name)
      ) %>%
      filter(
        projection_domain != "team_markets",
        !is.na(game_date),
        !is.na(line),
        !is.na(stat),
        nzchar(stat),
        !is.na(.name_norm),
        nzchar(.name_norm)
      )

    if (nrow(cand) > 0) {
      n_take <- min(nrow(cand), as.integer(sample_n))
      sample_rows <- cand[sample(seq_len(nrow(cand)), n_take), , drop = FALSE]
      ## Sprint 25: expand fetch window ±1 day for UTC date rollover
      ## (evening ET games have next-day UTC dates in hoopR logs)
      logs <- tryCatch(
        safe_load_player_logs(
          start_date = min(sample_rows$game_date, na.rm = TRUE) - 1L,
          end_date = max(sample_rows$game_date, na.rm = TRUE) + 1L,
          force_refresh = FALSE
        ),
        error = function(e) tibble()
      )

      if (!is.null(logs) && nrow(logs) > 0) {
        actual_long <- logs %>%
          mutate(
            game_date = as.Date(game_date),
            game_id = as.character(game_id),
            player_id = as.character(player_id),
            .name_norm = .bti_norm_name(player_name),
            points = suppressWarnings(as.numeric(points)),
            rebounds = suppressWarnings(as.numeric(rebounds)),
            assists = suppressWarnings(as.numeric(assists)),
            pra = points + rebounds + assists
          ) %>%
          dplyr::select(game_date, game_id, player_id, .name_norm, points, rebounds, assists, pra) %>%
          pivot_longer(
            cols = c(points, rebounds, assists, pra),
            names_to = "stat",
            values_to = ".actual_resolved"
          ) %>%
          mutate(stat = tolower(as.character(stat)))

        sample_join <- sample_rows %>%
          mutate(game_id = as.character(game_id), player_id = as.character(player_id)) %>%
          left_join(
            actual_long %>% dplyr::select(game_id, player_id, stat, .actual_resolved) %>% distinct(),
            by = c("game_id", "player_id", "stat")
          )
        miss_id <- is.na(sample_join$.actual_resolved)
        if (any(miss_id)) {
          fb <- sample_join[miss_id, , drop = FALSE] %>%
            dplyr::select(game_date, .name_norm, stat) %>%
            left_join(
              actual_long %>% dplyr::select(game_date, .name_norm, stat, .actual_resolved) %>% distinct(),
              by = c("game_date", ".name_norm", "stat")
            )
          sample_join$.actual_resolved[miss_id] <- fb$.actual_resolved
        }

        ## ±1 day rollover fallback for UTC date mismatches
        ## (e.g., evening ET game on Jan 5 has Jan 6 UTC date in hoopR logs)
        miss_id2 <- is.na(sample_join$.actual_resolved)
        if (any(miss_id2)) {
          rollover_actual <- actual_long %>%
            dplyr::select(game_date, .name_norm, stat, .actual_resolved) %>%
            distinct()
          ## Vectorized: expand rollover_actual to ±1 day keys, then join once
          rollover_minus1 <- rollover_actual %>% mutate(join_date = game_date - 1L)
          rollover_plus1  <- rollover_actual %>% mutate(join_date = game_date + 1L)
          rollover_expanded <- bind_rows(rollover_minus1, rollover_plus1) %>%
            dplyr::select(join_date, .name_norm, stat, .actual_resolved) %>%
            distinct(join_date, .name_norm, stat, .keep_all = TRUE)
          miss_rows <- sample_join[miss_id2, , drop = FALSE]
          fb2 <- miss_rows %>%
            dplyr::select(game_date, .name_norm, stat) %>%
            left_join(rollover_expanded,
                      by = c("game_date" = "join_date", ".name_norm", "stat"))
          sample_join$.actual_resolved[miss_id2] <- fb2$.actual_resolved
        }

        n_comp <- sum(!is.na(sample_join$actual_value) & !is.na(sample_join$.actual_resolved), na.rm = TRUE)
        sample_mm_mask <- !is.na(sample_join$actual_value) & !is.na(sample_join$.actual_resolved) &
          abs(suppressWarnings(as.numeric(sample_join$actual_value)) - suppressWarnings(as.numeric(sample_join$.actual_resolved))) > 1e-6
        n_mismatch <- sum(sample_mm_mask, na.rm = TRUE)
        sample_mm_detail <- ""
        if (n_mismatch > 0) {
          mm_rows <- sample_join[which(sample_mm_mask), , drop = FALSE]
          mm_show <- head(mm_rows, 10)
          mm_ex <- vapply(seq_len(nrow(mm_show)), function(k) {
            pn <- if ("player_name" %in% names(mm_show)) as.character(mm_show$player_name[k]) else
                  if (".name_norm" %in% names(mm_show)) as.character(mm_show$.name_norm[k]) else "?"
            sprintf("%s %s line=%s stored=%s resolved=%s (date=%s)",
                    pn,
                    as.character(mm_show$stat[k]),
                    as.character(mm_show$line[k]),
                    as.character(mm_show$actual_value[k]),
                    as.character(mm_show$.actual_resolved[k]),
                    as.character(mm_show$game_date[k]))
          }, character(1))
          sample_mm_detail <- paste0(" Examples: ", paste(mm_ex, collapse = "; "))
        }
        add_check(
          "label_alignment_sample50",
          "critical",
          n_mismatch > 0,
          n_mismatch,
          n_comp,
          paste0(sprintf("Sample label-value alignment mismatch in %d/%d sampled rows.", n_mismatch, n_comp), sample_mm_detail)
        )
      } else {
        add_check(
          "label_alignment_sample50",
          "warning",
          FALSE,
          0L,
          n_take,
          "Sample label alignment skipped: historical logs unavailable."
        )
      }
    }
  }

  ## ---------------------------------------------------------------------------
  ## Step 0C: Odds conversion + devig sanity
  ## ---------------------------------------------------------------------------
  if (all(c("over_odds", "under_odds") %in% names(bt))) {
    over_imp <- .bti_american_to_prob(bt$over_odds)
    under_imp <- .bti_american_to_prob(bt$under_odds)
    denom <- over_imp + under_imp
    fair_over <- ifelse(denom > 0, over_imp / denom, NA_real_)
    fair_under <- ifelse(denom > 0, under_imp / denom, NA_real_)

    sum_bad <- sum(!is.na(fair_over) & !is.na(fair_under) & abs((fair_over + fair_under) - 1) > 0.02, na.rm = TRUE)
    add_check(
      "devig_sum",
      "critical",
      sum_bad > 0,
      sum_bad,
      sum(!is.na(fair_over) & !is.na(fair_under), na.rm = TRUE),
      sprintf("Devig normalization invalid rows: %d.", sum_bad)
    )

    eq_mask <- !is.na(bt$over_odds) & !is.na(bt$under_odds) &
      suppressWarnings(as.numeric(bt$over_odds)) == -110 &
      suppressWarnings(as.numeric(bt$under_odds)) == -110
    if (any(eq_mask)) {
      eq_bad <- sum(abs(fair_over[eq_mask] - 0.5) > 0.03 | abs(fair_under[eq_mask] - 0.5) > 0.03, na.rm = TRUE)
      add_check(
        "devig_minus110",
        "critical",
        eq_bad > 0,
        eq_bad,
        sum(eq_mask, na.rm = TRUE),
        sprintf("Devig at -110/-110 not near 0.5 in %d rows.", eq_bad)
      )
    }

    if ("market_prob_over" %in% names(bt)) {
      mkt <- suppressWarnings(as.numeric(bt$market_prob_over))
      delta <- abs(mkt - fair_over)
      n_bad <- sum(!is.na(delta) & delta > 0.05, na.rm = TRUE)
      add_check(
        "market_prob_vs_devig",
        "warning",
        n_bad > 0,
        n_bad,
        sum(!is.na(delta), na.rm = TRUE),
        sprintf("Stored market_prob_over deviates from odds-derived devig by > 0.05 in %d rows.", n_bad)
      )
    }
  } else {
    add_check(
      "devig_sum",
      "warning",
      FALSE,
      0L,
      0L,
      "Devig checks skipped (over_odds/under_odds unavailable)."
    )
  }

  checks_tbl <- bind_rows(checks)
  critical_fail <- checks_tbl %>% filter(failed, tolower(severity) == "critical")
  warning_fail <- checks_tbl %>% filter(failed, tolower(severity) == "warning")
  ok <- nrow(critical_fail) == 0

  if (isTRUE(write_log) && nzchar(as.character(log_file %||% ""))) {
    dir.create(dirname(log_file), recursive = TRUE, showWarnings = FALSE)
    out_rows <- checks_tbl %>%
      mutate(
        timestamp_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
        backtest_file = as.character(backtest_file %||% NA_character_),
        overall_ok = isTRUE(ok)
      ) %>%
      dplyr::select(timestamp_utc, backtest_file, overall_ok, check_id, severity, failed, n_issue, n_total, detail)
    if (file.exists(log_file)) {
      old <- tryCatch(utils::read.csv(log_file, stringsAsFactors = FALSE), error = function(e) NULL)
      if (!is.null(old) && is.data.frame(old)) {
        out_rows <- bind_rows(as_tibble(old), out_rows)
      }
    }
    tryCatch(utils::write.csv(out_rows, log_file, row.names = FALSE), error = function(e) NULL)
  }

  list(
    ok = ok,
    checks = checks_tbl,
    critical_messages = as.character(critical_fail$detail %||% character()),
    warning_messages = as.character(warning_fail$detail %||% character()),
    summary = if (ok) {
      "Backtest integrity audit passed."
    } else {
      paste(c("Backtest integrity audit failed.", critical_fail$detail), collapse = " ")
    }
  )
}
