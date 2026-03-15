if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

.pc_num_col <- function(df, name) {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0L) return(numeric())
  if (!(name %in% names(df))) return(rep(NA_real_, nrow(df)))
  suppressWarnings(as.numeric(df[[name]]))
}

.pc_chr_col <- function(df, name) {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0L) return(character())
  if (!(name %in% names(df))) return(rep(NA_character_, nrow(df)))
  as.character(df[[name]])
}

.pc_pick_first_finite <- function(df, candidates) {
  n <- nrow(df)
  value <- rep(NA_real_, n)
  source <- rep(NA_character_, n)
  for (nm in candidates) {
    if (!(nm %in% names(df))) next
    v <- suppressWarnings(as.numeric(df[[nm]]))
    ok <- is.na(value) & is.finite(v)
    if (any(ok)) {
      value[ok] <- v[ok]
      source[ok] <- nm
    }
  }
  list(value = value, source = source)
}

.pc_is_team_domain <- function(domain) {
  d <- tolower(trimws(as.character(domain %||% NA_character_)))
  grepl("^team", d)
}

resolve_published_probability_contract <- function(df, domain = NULL, context = "unknown") {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0L) {
    return(list(
      prob = numeric(),
      source_col = character(),
      fallback_used = logical(),
      primary_col = character(),
      domain = character(),
      context = as.character(context)
    ))
  }
  n <- nrow(df)
  if (is.null(domain)) {
    if ("projection_domain" %in% names(df)) {
      domain <- as.character(df$projection_domain)
    } else if ("market_type" %in% names(df) && !("player_id" %in% names(df))) {
      domain <- rep("team_markets", n)
    } else {
      domain <- rep("player_props", n)
    }
  }
  if (length(domain) == 1L) domain <- rep(domain, n)
  domain <- as.character(domain)
  is_team <- .pc_is_team_domain(domain)

  player_primary <- "prob_over_recal"
  team_primary <- "blended_prob_over"

  player_pick <- .pc_pick_first_finite(
    df = df,
    candidates = c("prob_over_recal", "blended_prob_over", "prob_over_cal", "prob_over", "pred")
  )
  team_pick <- .pc_pick_first_finite(
    df = df,
    candidates = c("blended_prob_over", "prob_over_recal", "prob_over_cal", "prob_over", "pred")
  )

  prob <- ifelse(is_team, team_pick$value, player_pick$value)
  source_col <- ifelse(is_team, team_pick$source, player_pick$source)
  primary_col <- ifelse(is_team, team_primary, player_primary)
  fallback_used <- !is.na(source_col) & !is.na(primary_col) & source_col != primary_col

  prob <- pmin(pmax(prob, 1e-6), 1 - 1e-6)
  prob[!is.finite(prob)] <- NA_real_

  list(
    prob = suppressWarnings(as.numeric(prob)),
    source_col = as.character(source_col),
    fallback_used = as.logical(fallback_used),
    primary_col = as.character(primary_col),
    domain = as.character(ifelse(is_team, "team_markets", "player_props")),
    context = as.character(context)
  )
}

apply_published_probability_contract <- function(df, domain = NULL, context = "unknown") {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0L) return(df)
  resolved <- resolve_published_probability_contract(df = df, domain = domain, context = context)
  out <- df
  out$published_prob_over <- suppressWarnings(as.numeric(resolved$prob))
  out$published_prob_source_col <- as.character(resolved$source_col)
  out$published_prob_primary_col <- as.character(resolved$primary_col)
  out$published_prob_fallback_used <- as.logical(resolved$fallback_used)
  out$published_prob_contract_domain <- as.character(resolved$domain)
  out
}

.pc_simple_hash <- function(text_value) {
  txt <- as.character(text_value %||% "")
  ints <- utf8ToInt(txt)
  if (length(ints) == 0L) return("00000000")
  mod <- 2147483647
  acc <- 17L
  for (i in seq_along(ints)) {
    acc <- (acc * 31L + as.integer(ints[[i]]) + as.integer(i)) %% mod
  }
  sprintf("%08x", as.integer(acc))
}

.pc_row_lineage_hash <- function(out) {
  n <- nrow(out)
  if (n == 0L) return(character())
  key_cols <- c(
    "event_id", "game_id", "player_id", "player_name", "team",
    "market_type", "stat_type", "stat", "side", "line",
    "p_raw_model", "p_post_cal", "p_post_side_bias", "p_post_shrink",
    "p_published", "market_prob", "ev_over", "ev_under"
  )
  key_cols <- intersect(key_cols, names(out))
  if (length(key_cols) == 0L) return(rep("00000000", n))
  vals <- lapply(key_cols, function(nm) as.character(out[[nm]]))
  hashes <- character(n)
  for (i in seq_len(n)) {
    txt <- paste(vapply(vals, function(v) v[[i]] %||% "", character(1)), collapse = "|")
    hashes[[i]] <- .pc_simple_hash(txt)
  }
  hashes
}

apply_probability_lineage_stamp <- function(df, domain = NULL, context = "unknown") {
  if (is.null(df) || !is.data.frame(df) || nrow(df) == 0L) return(df)
  out <- apply_published_probability_contract(df = df, domain = domain, context = context)
  n <- nrow(out)
  dom <- as.character(out$published_prob_contract_domain %||% rep("player_props", n))
  is_team <- .pc_is_team_domain(dom)

  p_raw_player <- .pc_pick_first_finite(out, c("prob_over", "p_model_raw", "raw_model_prob", "prob_over_model_for_blend"))
  p_raw_team <- .pc_pick_first_finite(out, c("raw_model_prob", "p_model_raw", "model_prob", "prob_over"))
  p_cal_player <- .pc_pick_first_finite(out, c("prob_over_cal"))
  p_cal_team <- .pc_pick_first_finite(out, c("prob_over_cal", "model_prob"))
  p_side_player <- .pc_pick_first_finite(out, c("prob_over_model_for_blend"))
  p_side_team <- .pc_pick_first_finite(out, c("model_prob", "raw_model_prob"))
  p_shrink_player <- .pc_pick_first_finite(out, c("blended_prob_over"))
  p_shrink_team <- .pc_pick_first_finite(out, c("blended_prob_over", "model_prob"))
  p_market <- .pc_pick_first_finite(out, c("final_market_prob_over", "market_prob_over", "market_prob"))
  ev_over <- .pc_pick_first_finite(out, c("ev_over", "ev"))
  ev_under <- .pc_pick_first_finite(out, c("ev_under"))

  out$p_raw_model <- ifelse(is_team, p_raw_team$value, p_raw_player$value)
  out$p_post_cal <- ifelse(is_team, p_cal_team$value, p_cal_player$value)
  out$p_post_side_bias <- ifelse(is_team, p_side_team$value, p_side_player$value)
  out$p_post_shrink <- ifelse(is_team, p_shrink_team$value, p_shrink_player$value)
  out$p_published <- suppressWarnings(as.numeric(out$published_prob_over))
  out$market_prob <- suppressWarnings(as.numeric(p_market$value))
  out$ev_over <- suppressWarnings(as.numeric(ev_over$value))
  if (!"ev_under" %in% names(out)) out$ev_under <- NA_real_
  out$ev_under <- suppressWarnings(as.numeric(ifelse(is.finite(ev_under$value), ev_under$value, out$ev_under)))
  out$lineage_hash <- .pc_row_lineage_hash(out)
  out
}

.pc_apply_game_contract <- function(game_obj, context = "run") {
  g <- game_obj
  if (!is.list(g)) return(g)
  if (is.data.frame(g$prop_probs)) {
    g$prop_probs <- apply_probability_lineage_stamp(g$prop_probs, domain = "player_props", context = paste0(context, ":prop_probs"))
  }
  if (is.data.frame(g$live_prop_probs)) {
    g$live_prop_probs <- apply_probability_lineage_stamp(g$live_prop_probs, domain = "player_props", context = paste0(context, ":live_prop_probs"))
  }
  if (is.data.frame(g$team_market_probs)) {
    g$team_market_probs <- apply_probability_lineage_stamp(g$team_market_probs, domain = "team_markets", context = paste0(context, ":team_market_probs"))
  }
  if (is.data.frame(g$live_team_market_probs)) {
    g$live_team_market_probs <- apply_probability_lineage_stamp(g$live_team_market_probs, domain = "team_markets", context = paste0(context, ":live_team_market_probs"))
  }
  g
}

apply_results_probability_contract <- function(results, context = "run") {
  if (is.null(results) || !is.list(results)) return(results)
  out <- results
  if (is.list(out$results) && length(out$results) > 0) {
    out$results <- lapply(out$results, .pc_apply_game_contract, context = context)
  }
  if (is.data.frame(out$team_market_table)) {
    out$team_market_table <- apply_probability_lineage_stamp(out$team_market_table, domain = "team_markets", context = paste0(context, ":team_market_table"))
  }
  if (is.data.frame(out$live_market_table)) {
    live_tbl <- out$live_market_table
    n <- nrow(live_tbl)
    dom <- rep("player_props", n)
    if ("projection_domain" %in% names(live_tbl)) {
      dom <- ifelse(.pc_is_team_domain(live_tbl$projection_domain), "team_markets", dom)
    } else if ("market_type" %in% names(live_tbl)) {
      mt <- tolower(trimws(as.character(live_tbl$market_type)))
      dom <- ifelse(mt %in% c("h2h", "spreads", "totals", "team_totals"), "team_markets", dom)
    }
    out$live_market_table <- apply_probability_lineage_stamp(live_tbl, domain = dom, context = paste0(context, ":live_market_table"))
  }
  out
}

probability_contract_fallback_summary <- function(results) {
  frames <- list()
  add_frame <- function(df, label) {
    if (!is.data.frame(df) || nrow(df) == 0L) return(invisible(NULL))
    if (!("published_prob_fallback_used" %in% names(df))) return(invisible(NULL))
    frames[[length(frames) + 1L]] <<- data.frame(
      frame = label,
      rows = as.integer(nrow(df)),
      fallback_rows = as.integer(sum(as.logical(df$published_prob_fallback_used), na.rm = TRUE)),
      stringsAsFactors = FALSE
    )
    invisible(NULL)
  }
  if (is.list(results$results)) {
    for (nm in names(results$results)) {
      g <- results$results[[nm]]
      if (!is.list(g)) next
      add_frame(g$prop_probs, paste0("results.", nm, ".prop_probs"))
      add_frame(g$team_market_probs, paste0("results.", nm, ".team_market_probs"))
      add_frame(g$live_prop_probs, paste0("results.", nm, ".live_prop_probs"))
      add_frame(g$live_team_market_probs, paste0("results.", nm, ".live_team_market_probs"))
    }
  }
  add_frame(results$team_market_table, "team_market_table")
  add_frame(results$live_market_table, "live_market_table")
  if (length(frames) == 0L) {
    return(list(total_rows = 0L, fallback_rows = 0L, fallback_rate = NA_real_, by_frame = data.frame()))
  }
  tbl <- do.call(rbind, frames)
  total_rows <- as.integer(sum(tbl$rows, na.rm = TRUE))
  fallback_rows <- as.integer(sum(tbl$fallback_rows, na.rm = TRUE))
  list(
    total_rows = total_rows,
    fallback_rows = fallback_rows,
    fallback_rate = if (total_rows > 0L) fallback_rows / total_rows else NA_real_,
    by_frame = tbl
  )
}

contract_file_hash <- function(path) {
  f <- as.character(path %||% NA_character_)
  if (is.na(f) || !nzchar(f) || !file.exists(f)) return(NA_character_)
  h <- tryCatch(unname(as.character(tools::md5sum(f))), error = function(e) NA_character_)
  as.character(h %||% NA_character_)
}

compute_backtest_file_hash <- function(backtest_file) {
  contract_file_hash(backtest_file)
}

compute_calibration_artifact_hash <- function() {
  idx <- if (exists("GATING_CALIBRATION_MODEL_DIR", inherits = TRUE)) {
    file.path(as.character(get("GATING_CALIBRATION_MODEL_DIR", inherits = TRUE)), "gating_calibration_index.rds")
  } else {
    file.path("calibration", "calibration_models", "gating", "gating_calibration_index.rds")
  }
  contract_file_hash(idx)
}

compute_pipeline_version_hash <- function() {
  sha <- tryCatch(
    suppressWarnings(system2("git", c("rev-parse", "HEAD"), stdout = TRUE, stderr = FALSE)),
    error = function(e) character()
  )
  sha <- trimws(as.character(sha %||% character()))
  if (length(sha) > 0L && nzchar(sha[[1]])) return(sha[[1]])
  if (exists(".compute_model_version_hash", mode = "function")) {
    return(as.character(tryCatch(.compute_model_version_hash(), error = function(e) NA_character_)))
  }
  NA_character_
}

compute_results_snapshot_hash <- function(results) {
  if (is.null(results) || !is.list(results)) return("00000000")
  rows <- list(
    schedule_date = as.character(results$schedule_date_used %||% NA_character_),
    requested_date = as.character(results$requested_date %||% NA_character_),
    n_games = as.character(length(results$results %||% list())),
    live_rows = as.character(if (is.data.frame(results$live_market_table)) nrow(results$live_market_table) else 0L),
    team_rows = as.character(if (is.data.frame(results$team_market_table)) nrow(results$team_market_table) else 0L)
  )
  txt <- paste(unlist(rows), collapse = "|")
  .pc_simple_hash(txt)
}

assert_publish_policy_immutable <- function(results, context = "runtime") {
  if (is.null(results) || !is.list(results)) return(invisible(TRUE))
  pol <- results$publish_policy %||% NULL
  if (is.null(pol) || !is.list(pol)) return(invisible(TRUE))
  mismatches <- character()
  .check <- function(lhs, rhs, label) {
    if (is.null(lhs) || is.null(rhs)) return(invisible(NULL))
    if (!identical(as.character(lhs), as.character(rhs))) {
      mismatches <<- c(mismatches, sprintf("%s policy=%s runtime=%s", label, as.character(lhs), as.character(rhs)))
    }
    invisible(NULL)
  }
  .check(pol$state, results$publish_state, "publish_state")
  .check(pol$execution_enabled, results$execution_enabled, "execution_enabled")
  .check(pol$staking_enabled, results$staking_enabled, "staking_enabled")
  .check(pol$recommendations_enabled, results$recommendations_enabled, "recommendations_enabled")
  .check(pol$execution_enabled_player_props, results$execution_enabled_player_props, "execution_enabled_player_props")
  .check(pol$execution_enabled_team_markets, results$execution_enabled_team_markets, "execution_enabled_team_markets")
  if (is.list(results$meta)) {
    .check(pol$state, results$meta$publish_state, "meta.publish_state")
    .check(pol$execution_enabled, results$meta$execution_enabled, "meta.execution_enabled")
    .check(pol$staking_enabled, results$meta$staking_enabled, "meta.staking_enabled")
    .check(pol$recommendations_enabled, results$meta$recommendations_enabled, "meta.recommendations_enabled")
    .check(pol$execution_enabled_player_props, results$meta$execution_enabled_player_props, "meta.execution_enabled_player_props")
    .check(pol$execution_enabled_team_markets, results$meta$execution_enabled_team_markets, "meta.execution_enabled_team_markets")
  }
  if (length(mismatches) > 0L) {
    stop(sprintf(
      "publish_policy immutability assertion failed (%s): %s",
      as.character(context %||% "runtime"),
      paste(unique(mismatches), collapse = " | ")
    ))
  }
  invisible(TRUE)
}
