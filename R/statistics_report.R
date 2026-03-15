## =============================================================================
## Statistics / Backtest Panel Helpers
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

.stats_norm_name <- function(x) {
  x <- tolower(trimws(as.character(x %||% NA_character_)))
  x <- gsub("[^a-z ]", "", x)
  x <- gsub("\\s+", " ", x)
  x
}

if (!exists("resolve_prop_outcome", mode = "function") && file.exists(file.path("R", "backtest_integrity.R"))) {
  source(file.path("R", "backtest_integrity.R"))
}
if (!exists("resolve_published_probability_contract", mode = "function") && file.exists(file.path("R", "probability_contract.R"))) {
  source(file.path("R", "probability_contract.R"))
}

.stats_empty_tbl <- function(cols = c("metric", "value")) {
  out <- as_tibble(setNames(replicate(length(cols), logical(0), simplify = FALSE), cols))
  for (nm in cols) out[[nm]] <- vector("character", 0)
  out
}

.stats_season_start <- function(run_date) {
  d <- as.Date(run_date)
  if (is.na(d)) return(as.Date(NA))
  if (exists("nba_season_from_date", mode = "function")) {
    season <- nba_season_from_date(d)
    return(as.Date(sprintf("%d-10-01", season - 1)))
  }
  y <- as.integer(format(d, "%Y"))
  m <- as.integer(format(d, "%m"))
  as.Date(sprintf("%d-10-01", ifelse(m >= 10, y, y - 1)))
}

.stats_pick_prob_col <- function(df) {
  if ("published_prob_over" %in% names(df)) return("published_prob_over")
  if (exists("apply_published_probability_contract", mode = "function") && is.data.frame(df) && nrow(df) > 0) {
    work <- tryCatch(apply_published_probability_contract(df), error = function(e) df)
    if ("published_prob_over" %in% names(work)) return("published_prob_over")
  }
  for (nm in c("blended_prob_over", "prob_over_cal", "prob_over", "pred")) {
    if (nm %in% names(df)) return(nm)
  }
  NA_character_
}

.stats_pick_stat_col <- function(df) {
  for (nm in c("stat_type", "stat")) {
    if (nm %in% names(df)) return(nm)
  }
  NA_character_
}

.stats_pick_date_col <- function(df) {
  for (nm in c("game_date", "date")) {
    if (nm %in% names(df)) return(nm)
  }
  NA_character_
}

.stats_pick_line_col <- function(df) {
  for (nm in c("line", "market_line")) {
    if (nm %in% names(df)) return(nm)
  }
  NA_character_
}

.stats_num_col <- function(df, nm) {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(numeric())
  if (!(nm %in% names(df))) return(rep(NA_real_, nrow(df)))
  suppressWarnings(as.numeric(df[[nm]]))
}

.stats_projection_domain_vec <- function(df) {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(character())
  if ("projection_domain" %in% names(df)) {
    dom <- tolower(trimws(as.character(df$projection_domain)))
  } else {
    dom <- rep(NA_character_, nrow(df))
  }
  dom[is.na(dom) | !nzchar(dom)] <- ifelse(
    ("market_type" %in% names(df)) & !("player_id" %in% names(df)),
    "team_markets",
    "player_props"
  )
  dom
}

.stats_eval_prob_vec <- function(df) {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0) return(numeric())
  if (exists("resolve_published_probability_contract", mode = "function")) {
    resolved <- tryCatch(
      resolve_published_probability_contract(
        df = df,
        domain = .stats_projection_domain_vec(df),
        context = "statistics_report.eval_prob"
      ),
      error = function(e) NULL
    )
    if (!is.null(resolved) && is.numeric(resolved$prob) && length(resolved$prob) == nrow(df)) {
      return(suppressWarnings(as.numeric(resolved$prob)))
    }
  }
  dom <- .stats_projection_domain_vec(df)
  is_team <- grepl("^team", dom)
  p_player <- dplyr::coalesce(
    .stats_num_col(df, "prob_over_recal"),
    .stats_num_col(df, "blended_prob_over"),
    .stats_num_col(df, "prob_over_cal"),
    .stats_num_col(df, "prob_over"),
    .stats_num_col(df, "pred")
  )
  p_team <- dplyr::coalesce(
    .stats_num_col(df, "blended_prob_over"),
    .stats_num_col(df, "prob_over_cal"),
    .stats_num_col(df, "prob_over"),
    .stats_num_col(df, "prob_over_recal"),
    .stats_num_col(df, "pred")
  )
  suppressWarnings(as.numeric(ifelse(is_team, p_team, p_player)))
}

.stats_read_latest_backtest <- function(backtest_dir) {
  if (is.null(backtest_dir) || !nzchar(as.character(backtest_dir))) return(NULL)
  if (!dir.exists(backtest_dir)) return(NULL)
  files <- list.files(backtest_dir, pattern = "^walk_forward_.*\\.csv$", full.names = TRUE)
  if (length(files) == 0) return(NULL)
  finfo <- file.info(files)
  files <- rownames(finfo)[order(finfo$mtime, decreasing = TRUE)]
  f <- files[[1]]
  df <- tryCatch(utils::read.csv(f, stringsAsFactors = FALSE), error = function(e) NULL)
  if (is.null(df) || nrow(df) == 0) return(NULL)
  attr(df, "backtest_file") <- f
  df
}

.stats_load_logs_window <- function(start_date, end_date, preloaded_logs = NULL) {
  start_date <- suppressWarnings(as.Date(start_date))
  end_date <- suppressWarnings(as.Date(end_date))
  if (!is.null(preloaded_logs) && is.data.frame(preloaded_logs) && nrow(preloaded_logs) > 0) {
    logs <- as_tibble(preloaded_logs)
    if ("game_date" %in% names(logs)) {
      gd <- suppressWarnings(as.Date(logs$game_date))
      keep <- !is.na(gd)
      if (!is.na(start_date)) keep <- keep & gd >= start_date
      if (!is.na(end_date)) keep <- keep & gd <= end_date
      logs <- logs[keep, , drop = FALSE]
    }
    return(logs)
  }
  if (!exists("safe_load_player_logs", mode = "function")) return(tibble())
  tryCatch(
    safe_load_player_logs(start_date = start_date, end_date = end_date, force_refresh = FALSE),
    error = function(e) tibble()
  )
}

.stats_resolve_actuals <- function(bt_df, preloaded_logs = NULL) {
  if (is.null(bt_df) || nrow(bt_df) == 0) return(bt_df)
  if ("actual_over" %in% names(bt_df) && any(!is.na(bt_df$actual_over))) return(bt_df)
  req <- c("game_id", "player_id")
  if (!all(req %in% names(bt_df))) return(bt_df)

  stat_col <- .stats_pick_stat_col(bt_df)
  line_col <- .stats_pick_line_col(bt_df)
  date_col <- .stats_pick_date_col(bt_df)
  if (is.na(stat_col) || is.na(line_col) || is.na(date_col)) return(bt_df)

  if (!exists("safe_load_player_logs", mode = "function")) return(bt_df)

  ## Normalize team abbreviation for team-constrained matching
  .stats_team_norm <- function(t) {
    t <- as.character(t)
    if (exists("nba_team_to_abbrev", mode = "function")) {
      t <- nba_team_to_abbrev(t)
    }
    ifelse(is.na(t) | !nzchar(t), NA_character_, toupper(t))
  }

  bt <- bt_df %>%
    mutate(
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      .name_norm = if ("player_name" %in% names(bt_df)) .stats_norm_name(player_name) else NA_character_,
      .team_norm = .stats_team_norm(if ("team" %in% names(bt_df)) team else NA_character_),
      .stat_key = tolower(as.character(.data[[stat_col]])),
      .line = suppressWarnings(as.numeric(.data[[line_col]])),
      .date = as.Date(.data[[date_col]])
    )
  if (all(is.na(bt$.date))) return(bt_df)

  start_date <- min(bt$.date, na.rm = TRUE)
  end_date <- max(bt$.date, na.rm = TRUE)
  logs <- .stats_load_logs_window(start_date = start_date, end_date = end_date, preloaded_logs = preloaded_logs)
  if (is.null(logs) || nrow(logs) == 0) return(bt_df)

  actual_long <- logs %>%
    mutate(
      game_id = as.character(game_id),
      player_id = as.character(player_id),
      game_date = as.Date(game_date),
      .name_norm = .stats_norm_name(player_name),
      .team_norm = .stats_team_norm(if ("team" %in% names(logs)) team else NA_character_),
      points = suppressWarnings(as.numeric(points)),
      rebounds = suppressWarnings(as.numeric(rebounds)),
      assists = suppressWarnings(as.numeric(assists)),
      pra = points + rebounds + assists
    ) %>%
    dplyr::select(game_id, player_id, game_date, .name_norm, .team_norm, points, rebounds, assists, pra) %>%
    tidyr::pivot_longer(
      cols = c(points, rebounds, assists, pra),
      names_to = ".stat_key",
      values_to = ".actual_value"
    )

  by_id <- actual_long %>%
    dplyr::select(game_id, player_id, .stat_key, .actual_value) %>%
    distinct(game_id, player_id, .stat_key, .keep_all = TRUE) %>%
    rename(.actual_value_id = .actual_value)

  ## Team-constrained name joins (handles same-name players on different teams)
  actual_with_team <- actual_long %>% filter(!is.na(.team_norm))
  by_name_team <- actual_with_team %>%
    dplyr::select(game_date, .name_norm, .team_norm, .stat_key, .actual_value) %>%
    group_by(game_date, .name_norm, .team_norm, .stat_key) %>%
    summarise(.actual_value_nt = first(.actual_value), .groups = "drop")
  by_name_team_plus1 <- actual_with_team %>%
    dplyr::select(game_date, .name_norm, .team_norm, .stat_key, .actual_value) %>%
    mutate(game_date = as.Date(game_date - 1L)) %>%
    group_by(game_date, .name_norm, .team_norm, .stat_key) %>%
    summarise(.actual_value_ntp1 = first(.actual_value), .groups = "drop")
  by_name_team_minus1 <- actual_with_team %>%
    dplyr::select(game_date, .name_norm, .team_norm, .stat_key, .actual_value) %>%
    mutate(game_date = as.Date(game_date + 1L)) %>%
    group_by(game_date, .name_norm, .team_norm, .stat_key) %>%
    summarise(.actual_value_ntm1 = first(.actual_value), .groups = "drop")

  ## Name-only joins (fallback when team is missing on either side)
  by_name <- actual_long %>%
    dplyr::select(game_date, .name_norm, .stat_key, .actual_value) %>%
    group_by(game_date, .name_norm, .stat_key) %>%
    summarise(.actual_value_name = first(.actual_value), .groups = "drop")
  by_name_plus1 <- actual_long %>%
    dplyr::select(game_date, .name_norm, .stat_key, .actual_value) %>%
    mutate(game_date = as.Date(game_date - 1L)) %>%
    group_by(game_date, .name_norm, .stat_key) %>%
    summarise(.actual_value_name_plus1 = first(.actual_value), .groups = "drop")
  by_name_minus1 <- actual_long %>%
    dplyr::select(game_date, .name_norm, .stat_key, .actual_value) %>%
    mutate(game_date = as.Date(game_date + 1L)) %>%
    group_by(game_date, .name_norm, .stat_key) %>%
    summarise(.actual_value_name_minus1 = first(.actual_value), .groups = "drop")

  ## Hierarchical join: id → name+team+date → name+team+date±1 → name+date → name+date±1
  merged <- bt %>%
    left_join(by_id, by = c("game_id", "player_id", ".stat_key")) %>%
    left_join(by_name_team, by = c(".date" = "game_date", ".name_norm", ".team_norm", ".stat_key")) %>%
    left_join(by_name_team_plus1, by = c(".date" = "game_date", ".name_norm", ".team_norm", ".stat_key")) %>%
    left_join(by_name_team_minus1, by = c(".date" = "game_date", ".name_norm", ".team_norm", ".stat_key")) %>%
    left_join(by_name, by = c(".date" = "game_date", ".name_norm", ".stat_key")) %>%
    left_join(by_name_plus1, by = c(".date" = "game_date", ".name_norm", ".stat_key")) %>%
    left_join(by_name_minus1, by = c(".date" = "game_date", ".name_norm", ".stat_key")) %>%
    mutate(
      .actual_value = dplyr::coalesce(
        .actual_value_id,
        .actual_value_nt, .actual_value_ntp1, .actual_value_ntm1,
        .actual_value_name, .actual_value_name_plus1, .actual_value_name_minus1
      )
    )

  outcome <- resolve_prop_outcome(
    actual_value = merged$.actual_value,
    line = merged$.line,
    push_policy = if (exists("BACKTEST_PUSH_POLICY")) BACKTEST_PUSH_POLICY else "exclude"
  )
  merged$actual_push <- suppressWarnings(as.integer(outcome$actual_push))
  merged$actual_over <- suppressWarnings(as.numeric(outcome$actual_over))
  merged %>%
    dplyr::select(
      -dplyr::any_of(c(
        ".actual_value_id", ".actual_value_nt", ".actual_value_ntp1", ".actual_value_ntm1",
        ".actual_value_name", ".actual_value_name_plus1", ".actual_value_name_minus1",
        ".line", ".date", ".stat_key", ".name_norm", ".team_norm"
      ))
    )
}

.stats_backtest_metrics <- function(bt_df) {
  if (is.null(bt_df) || nrow(bt_df) == 0) {
    return(list(
      summary = tibble(metric = c("Backtest rows", "Resolved outcomes"), value = c("0", "0")),
      by_stat = tibble(),
      kfold = tibble()
    ))
  }

  stat_col <- .stats_pick_stat_col(bt_df)
  date_col <- .stats_pick_date_col(bt_df)
  if (!"actual_over" %in% names(bt_df)) {
    return(list(
      summary = tibble(
        metric = c("Backtest rows", "Resolved outcomes", "Status"),
        value = c(as.character(nrow(bt_df)), "0", "Missing actual_over column")
      ),
      by_stat = tibble(),
      kfold = tibble()
    ))
  }

  work <- bt_df %>%
    mutate(
      .actual = suppressWarnings(as.numeric(actual_over)),
      .actual_push = if ("actual_push" %in% names(.)) suppressWarnings(as.integer(actual_push)) else NA_integer_,
      .date = if (!is.na(date_col)) as.Date(.data[[date_col]]) else as.Date(NA),
      .stat = if (!is.na(stat_col)) tolower(as.character(.data[[stat_col]])) else "unknown",
      .projection_domain = .stats_projection_domain_vec(.)
    ) %>%
    filter(!is.na(.actual), .actual %in% c(0, 1))
  if ("actual_push" %in% names(work)) {
    work <- work %>% filter(is.na(.actual_push) | .actual_push != 1L)
  }
  work <- work %>%
    mutate(.pred = .stats_eval_prob_vec(.)) %>%
    filter(!is.na(.pred), is.finite(.pred))

  if (nrow(work) == 0) {
    return(list(
      summary = tibble(
        metric = c("Backtest rows", "Resolved outcomes", "Status"),
        value = c(as.character(nrow(bt_df)), "0", "No resolved non-push outcomes")
      ),
      by_stat = tibble(),
      kfold = tibble()
    ))
  }

  pred_bin <- ifelse(work$.pred >= 0.5, 1, 0)
  brier <- if (exists("brier_score", mode = "function")) brier_score(work$.pred, work$.actual) else mean((work$.pred - work$.actual)^2, na.rm = TRUE)
  logloss <- if (exists("log_loss", mode = "function")) log_loss(work$.pred, work$.actual) else {
    p <- pmin(pmax(work$.pred, 1e-6), 1 - 1e-6)
    -mean(work$.actual * log(p) + (1 - work$.actual) * log(1 - p), na.rm = TRUE)
  }
  acc <- mean(pred_bin == work$.actual, na.rm = TRUE)

  summary_tbl <- tibble(
    metric = c(
      "Backtest rows",
      "Resolved outcomes",
      "Accuracy",
      "Brier score",
      "Log loss"
    ),
    value = c(
      as.character(nrow(bt_df)),
      as.character(nrow(work)),
      sprintf("%.3f", acc),
      sprintf("%.4f", brier),
      sprintf("%.4f", logloss)
    )
  )

  by_stat_tbl <- work %>%
    group_by(.stat) %>%
    summarise(
      n = n(),
      accuracy = mean(ifelse(.pred >= 0.5, 1, 0) == .actual, na.rm = TRUE),
      brier = mean((.pred - .actual)^2, na.rm = TRUE),
      logloss = {
        p <- pmin(pmax(.pred, 1e-6), 1 - 1e-6)
        -mean(.actual * log(p) + (1 - .actual) * log(1 - p), na.rm = TRUE)
      },
      .groups = "drop"
    ) %>%
    arrange(desc(n))

  kfold_tbl <- tibble()
  k <- if (exists("STATS_K_FOLDS")) suppressWarnings(as.integer(STATS_K_FOLDS)) else 5L
  if (is.na(k) || k < 2L) k <- 5L
  if (nrow(work) >= (k * 10) && any(!is.na(work$.date))) {
    folds <- NULL
    if (exists("create_blocked_folds", mode = "function")) {
      folds <- tryCatch(create_blocked_folds(work$.date, k = k), error = function(e) NULL)
    }
    if (is.null(folds) || length(folds) == 0) {
      ord <- order(work$.date)
      fold_id <- rep(seq_len(k), each = ceiling(nrow(work) / k))[seq_len(nrow(work))]
      folds <- lapply(seq_len(k), function(i) {
        list(test_idx = ord[which(fold_id == i)])
      })
    }

    fold_rows <- lapply(seq_along(folds), function(i) {
      idx <- folds[[i]]$test_idx %||% integer()
      if (length(idx) == 0) return(NULL)
      sub <- work[idx, , drop = FALSE]
      if (nrow(sub) == 0) return(NULL)
      p <- pmin(pmax(sub$.pred, 1e-6), 1 - 1e-6)
      tibble(
        fold = as.integer(i),
        n = nrow(sub),
        accuracy = mean(ifelse(sub$.pred >= 0.5, 1, 0) == sub$.actual, na.rm = TRUE),
        brier = mean((sub$.pred - sub$.actual)^2, na.rm = TRUE),
        logloss = -mean(sub$.actual * log(p) + (1 - sub$.actual) * log(1 - p), na.rm = TRUE)
      )
    })
    kfold_tbl <- bind_rows(fold_rows)
    if (nrow(kfold_tbl) > 0) {
      kfold_tbl <- bind_rows(
        kfold_tbl,
        tibble(
          fold = as.integer(0L),
          n = sum(kfold_tbl$n, na.rm = TRUE),
          accuracy = mean(kfold_tbl$accuracy, na.rm = TRUE),
          brier = mean(kfold_tbl$brier, na.rm = TRUE),
          logloss = mean(kfold_tbl$logloss, na.rm = TRUE)
        )
      )
    }
  }

  list(summary = summary_tbl, by_stat = by_stat_tbl, kfold = kfold_tbl)
}

.stats_anova_metrics <- function(run_date = Sys.Date(), preloaded_logs = NULL) {
  if (is.null(preloaded_logs) && !exists("safe_load_player_logs", mode = "function")) return(tibble())

  lookback_days <- if (exists("STATS_LOOKBACK_DAYS")) suppressWarnings(as.integer(STATS_LOOKBACK_DAYS)) else 180L
  if (is.na(lookback_days) || lookback_days < 30L) lookback_days <- 180L
  end_date <- min(as.Date(run_date) - 1, as.Date(Sys.Date()) - 1)
  start_date <- max(.stats_season_start(run_date), end_date - lookback_days)
  if (is.na(start_date) || is.na(end_date) || start_date > end_date) return(tibble())

  logs <- .stats_load_logs_window(start_date = start_date, end_date = end_date, preloaded_logs = preloaded_logs)
  if (is.null(logs) || nrow(logs) < 200) return(tibble())

  logs <- logs %>%
    mutate(
      points = suppressWarnings(as.numeric(points)),
      rebounds = suppressWarnings(as.numeric(rebounds)),
      assists = suppressWarnings(as.numeric(assists)),
      team = as.character(team),
      player_name = as.character(player_name),
      game_id = as.character(game_id)
    ) %>%
    filter(!is.na(team), nzchar(team))

  extract_anova <- function(fit, test_name, n_obs) {
    if (is.null(fit)) return(NULL)
    sm <- tryCatch(summary(fit), error = function(e) NULL)
    if (is.null(sm) || length(sm) == 0) return(NULL)
    tab <- sm[[1]]
    if (is.null(tab) || nrow(tab) < 1) return(NULL)
    f_col <- intersect(colnames(tab), c("F value", "F"))
    p_col <- intersect(colnames(tab), c("Pr(>F)", "Pr(>F) "))
    if (length(f_col) == 0 || length(p_col) == 0) return(NULL)
    p_val <- suppressWarnings(as.numeric(tab[1, p_col[1]] %||% NA_real_))
    tibble(
      test = test_name,
      df_model = suppressWarnings(as.numeric(tab[1, "Df"] %||% NA_real_)),
      df_resid = suppressWarnings(as.numeric(tab[nrow(tab), "Df"] %||% NA_real_)),
      f_stat = suppressWarnings(as.numeric(tab[1, f_col[1]] %||% NA_real_)),
      p_value = p_val,
      n = as.integer(n_obs),
      significant_05 = ifelse(!is.na(p_val) && p_val < 0.05, "yes", "no")
    )
  }

  out <- list()
  pts_fit <- tryCatch(stats::aov(points ~ team, data = logs %>% filter(!is.na(points))), error = function(e) NULL)
  reb_fit <- tryCatch(stats::aov(rebounds ~ team, data = logs %>% filter(!is.na(rebounds))), error = function(e) NULL)
  ast_fit <- tryCatch(stats::aov(assists ~ team, data = logs %>% filter(!is.na(assists))), error = function(e) NULL)
  out[[length(out) + 1L]] <- extract_anova(pts_fit, "ANOVA: points by team", nrow(logs %>% filter(!is.na(points))))
  out[[length(out) + 1L]] <- extract_anova(reb_fit, "ANOVA: rebounds by team", nrow(logs %>% filter(!is.na(rebounds))))
  out[[length(out) + 1L]] <- extract_anova(ast_fit, "ANOVA: assists by team", nrow(logs %>% filter(!is.na(assists))))

  team_totals <- logs %>%
    filter(!is.na(points)) %>%
    group_by(game_id, team) %>%
    summarise(team_points = sum(points, na.rm = TRUE), .groups = "drop")
  if (nrow(team_totals) >= 100) {
    tot_fit <- tryCatch(stats::aov(team_points ~ team, data = team_totals), error = function(e) NULL)
    out[[length(out) + 1L]] <- extract_anova(tot_fit, "ANOVA: team points by team", nrow(team_totals))
  }

  top_players <- logs %>%
    filter(!is.na(points), !is.na(player_name), nzchar(player_name)) %>%
    count(player_name, sort = TRUE) %>%
    filter(n >= 20) %>%
    slice_head(n = 25)
  if (nrow(top_players) >= 5) {
    player_logs <- logs %>% filter(player_name %in% top_players$player_name, !is.na(points))
    if (nrow(player_logs) >= 200) {
      ply_fit <- tryCatch(stats::aov(points ~ player_name, data = player_logs), error = function(e) NULL)
      out[[length(out) + 1L]] <- extract_anova(ply_fit, "ANOVA: points by top players", nrow(player_logs))
    }
  }

  bind_rows(Filter(Negate(is.null), out))
}

.stats_extract_ttest <- function(x,
                                 y,
                                 test_name,
                                 group_a = "group_a",
                                 group_b = "group_b") {
  x <- suppressWarnings(as.numeric(x))
  y <- suppressWarnings(as.numeric(y))
  x <- x[!is.na(x)]
  y <- y[!is.na(y)]
  if (length(x) < 5L || length(y) < 5L) return(NULL)

  fit <- tryCatch(stats::t.test(x, y), error = function(e) NULL)
  if (is.null(fit)) return(NULL)
  p_val <- suppressWarnings(as.numeric(fit$p.value %||% NA_real_))
  tibble(
    test = as.character(test_name),
    group_a = as.character(group_a),
    group_b = as.character(group_b),
    mean_a = mean(x, na.rm = TRUE),
    mean_b = mean(y, na.rm = TRUE),
    diff_a_minus_b = mean(x, na.rm = TRUE) - mean(y, na.rm = TRUE),
    t_stat = suppressWarnings(as.numeric(fit$statistic %||% NA_real_)),
    df = suppressWarnings(as.numeric(fit$parameter %||% NA_real_)),
    p_value = p_val,
    n = as.integer(length(x) + length(y)),
    significant_05 = ifelse(!is.na(p_val) && p_val < 0.05, "yes", "no")
  )
}

.stats_ttest_metrics <- function(run_date = Sys.Date(), bt_df = NULL, preloaded_logs = NULL) {
  out <- list()

  if (!is.null(bt_df) && nrow(bt_df) > 0 && "actual_over" %in% names(bt_df)) {
    bt_eval <- if (exists("apply_published_probability_contract", mode = "function")) {
      tryCatch(
        apply_published_probability_contract(bt_df, domain = .stats_projection_domain_vec(bt_df), context = "statistics_report.ttest"),
        error = function(e) bt_df
      )
    } else {
      bt_df
    }
    prob_col <- .stats_pick_prob_col(bt_eval)
    if (!is.na(prob_col)) {
      bt_work <- bt_eval %>%
        mutate(
          .pred = suppressWarnings(as.numeric(.data[[prob_col]])),
          .actual = suppressWarnings(as.numeric(actual_over))
        ) %>%
        filter(!is.na(.pred), !is.na(.actual), .actual %in% c(0, 1))
      if (nrow(bt_work) >= 20) {
        over_pred <- bt_work$.pred[bt_work$.actual == 1]
        under_pred <- bt_work$.pred[bt_work$.actual == 0]
        out[[length(out) + 1L]] <- .stats_extract_ttest(
          x = over_pred,
          y = under_pred,
          test_name = "T-test: predicted P(over) by actual result",
          group_a = "actual_over=1",
          group_b = "actual_over=0"
        )
      }
    }
  }

  if (!is.null(preloaded_logs) || exists("safe_load_player_logs", mode = "function")) {
    lookback_days <- if (exists("STATS_LOOKBACK_DAYS")) suppressWarnings(as.integer(STATS_LOOKBACK_DAYS)) else 180L
    if (is.na(lookback_days) || lookback_days < 30L) lookback_days <- 180L
    end_date <- min(as.Date(run_date) - 1, as.Date(Sys.Date()) - 1)
    start_date <- max(.stats_season_start(run_date), end_date - lookback_days)

    if (!is.na(start_date) && !is.na(end_date) && start_date <= end_date) {
      logs <- .stats_load_logs_window(start_date = start_date, end_date = end_date, preloaded_logs = preloaded_logs)
      if (!is.null(logs) && nrow(logs) >= 100) {
        logs <- logs %>%
          mutate(
            points = suppressWarnings(as.numeric(points)),
            rebounds = suppressWarnings(as.numeric(rebounds)),
            assists = suppressWarnings(as.numeric(assists)),
            is_home = as.logical(is_home),
            starter = as.logical(starter)
          )

        home_pts <- logs$points[logs$is_home %in% TRUE]
        away_pts <- logs$points[logs$is_home %in% FALSE]
        out[[length(out) + 1L]] <- .stats_extract_ttest(
          x = home_pts,
          y = away_pts,
          test_name = "T-test: player points home vs away",
          group_a = "home",
          group_b = "away"
        )

        if ("starter" %in% names(logs)) {
          starter_pts <- logs$points[logs$starter %in% TRUE]
          bench_pts <- logs$points[logs$starter %in% FALSE]
          out[[length(out) + 1L]] <- .stats_extract_ttest(
            x = starter_pts,
            y = bench_pts,
            test_name = "T-test: player points starters vs bench",
            group_a = "starter",
            group_b = "bench"
          )
        }
      }
    }
  }

  bind_rows(Filter(Negate(is.null), out))
}

build_statistics_panel_data <- function(results,
                                        run_date = Sys.Date(),
                                        backtest_dir = if (exists("SEASON_BACKTEST_RESULTS_DIR")) SEASON_BACKTEST_RESULTS_DIR else file.path("backtest", "results"),
                                        preloaded_logs = NULL) {
  bt <- .stats_read_latest_backtest(backtest_dir)
  bt_file <- attr(bt, "backtest_file") %||% NA_character_
  logs_for_stats <- preloaded_logs
  if (is.null(logs_for_stats) && is.list(results) && is.data.frame(results$player_logs %||% NULL)) {
    logs_for_stats <- as_tibble(results$player_logs %||% tibble())
  }
  if (!is.null(bt)) bt <- .stats_resolve_actuals(bt, preloaded_logs = logs_for_stats)
  bt_metrics <- .stats_backtest_metrics(bt)
  anova_tbl <- .stats_anova_metrics(run_date, preloaded_logs = logs_for_stats)
  ttest_tbl <- .stats_ttest_metrics(run_date = run_date, bt_df = bt, preloaded_logs = logs_for_stats)
  run_meta <- results$meta %||% list()
  stats_generated_at <- as.character(run_meta$run_timestamp_utc %||% NA_character_)
  if (is.na(stats_generated_at) || !nzchar(stats_generated_at)) {
    stats_generated_at <- format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")
  }

  details_tbl <- tibble(
    metric = c(
      "Statistics source run timestamp",
      "Run date",
      "Backtest file",
      "Backtest rows available",
      "Resolved outcomes available"
    ),
    value = c(
      stats_generated_at,
      as.character(as.Date(run_date)),
      ifelse(is.na(bt_file), "none", bt_file),
      as.character(ifelse(is.null(bt), 0, nrow(bt))),
      as.character(ifelse(is.null(bt) || !"actual_over" %in% names(bt), 0, sum(!is.na(bt$actual_over))))
    )
  )

  list(
    details = details_tbl,
    summary = bt_metrics$summary %||% tibble(),
    by_stat = bt_metrics$by_stat %||% tibble(),
    kfold = bt_metrics$kfold %||% tibble(),
    anova = anova_tbl %||% tibble(),
    ttest = ttest_tbl %||% tibble()
  )
}
