if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

.sgp_as_legs <- function(legs) {
  if (is.null(legs)) return(tibble::tibble())
  if (is.data.frame(legs)) return(tibble::as_tibble(legs))
  if (is.list(legs) && length(legs) > 0 && all(vapply(legs, is.list, logical(1)))) {
    return(dplyr::bind_rows(lapply(legs, tibble::as_tibble)))
  }
  tibble::tibble()
}

.sgp_col <- function(x, candidates, default = NA) {
  for (nm in candidates) if (nm %in% names(x)) return(x[[nm]])
  rep(default, nrow(x))
}

.sgp_stat_name <- function(stat) {
  s <- tolower(trimws(as.character(stat %||% "")))
  dplyr::case_when(
    s %in% c("pts", "point", "points") ~ "points",
    s %in% c("reb", "rebound", "rebounds") ~ "rebounds",
    s %in% c("ast", "assist", "assists") ~ "assists",
    s %in% c("pra", "points_rebounds_assists") ~ "pra",
    TRUE ~ s
  )
}

.sgp_leg_prob <- function(legs) {
  x <- .sgp_as_legs(legs)
  if (nrow(x) == 0) return(numeric())
  side <- tolower(as.character(.sgp_col(x, c("side"), "over")))
  direct <- suppressWarnings(as.numeric(.sgp_col(x, c("leg_fair_prob", "fair_prob", "model_prob"), NA_real_)))
  over <- suppressWarnings(as.numeric(.sgp_col(x, c("model_prob_over", "prob_over_recal", "blended_prob_over", "prob_over_cal", "prob_over"), NA_real_)))
  under <- suppressWarnings(as.numeric(.sgp_col(x, c("model_prob_under", "prob_under_recal", "blended_prob_under", "prob_under"), NA_real_)))
  out <- direct
  out[!is.finite(out) & side == "over"] <- over[!is.finite(out) & side == "over"]
  out[!is.finite(out) & side == "under"] <- under[!is.finite(out) & side == "under"]
  idx <- !is.finite(out) & side == "under" & is.finite(over)
  out[idx] <- 1 - over[idx]
  pmin(pmax(out, 0), 1)
}

naive_independence_prob <- function(legs) {
  p <- .sgp_leg_prob(legs)
  if (length(p) == 0 || any(!is.finite(p))) return(NA_real_)
  prod(p)
}

.sgp_get_draws <- function(sim_source, player_id, stat) {
  stat <- .sgp_stat_name(stat)
  pid <- as.character(player_id %||% "")
  if (!nzchar(pid)) return(NULL)
  sim_list <- sim_source
  if (is.list(sim_source) && !is.null(sim_source$sim_list)) sim_list <- sim_source$sim_list
  if (is.null(sim_list) || !is.list(sim_list) || is.null(sim_list[[pid]])) return(NULL)
  mat <- sim_list[[pid]]
  if (is.null(dim(mat))) return(NULL)
  if (!stat %in% colnames(mat)) return(NULL)
  suppressWarnings(as.numeric(mat[, stat]))
}

joint_prob_from_draws <- function(legs, sim_tensor) {
  x <- .sgp_as_legs(legs)
  if (nrow(x) == 0) return(NA_real_)
  side <- tolower(as.character(.sgp_col(x, c("side"), "over")))
  line <- suppressWarnings(as.numeric(.sgp_col(x, c("line"), NA_real_)))
  pid <- as.character(.sgp_col(x, c("player_id"), NA_character_))
  stat <- .sgp_stat_name(.sgp_col(x, c("stat", "stat_type"), NA_character_))
  indicators <- vector("list", nrow(x))
  n_draws <- NA_integer_
  for (i in seq_len(nrow(x))) {
    draws <- .sgp_get_draws(sim_tensor, pid[[i]], stat[[i]])
    if (is.null(draws) || !is.finite(line[[i]])) return(NA_real_)
    if (is.na(n_draws)) n_draws <- length(draws)
    if (length(draws) != n_draws) return(NA_real_)
    indicators[[i]] <- if (identical(side[[i]], "under")) draws < line[[i]] else draws > line[[i]]
  }
  mean(Reduce(`&`, indicators), na.rm = TRUE)
}

.sgp_book_prob <- function(legs) {
  x <- .sgp_as_legs(legs)
  if (nrow(x) == 0) return(NA_real_)
  ticket_prob <- suppressWarnings(as.numeric(unique(stats::na.omit(.sgp_col(x, c("book_implied_prob", "sgp_book_prob"), NA_real_)))))
  if (length(ticket_prob) == 1L && is.finite(ticket_prob)) return(ticket_prob)
  ticket_odds <- suppressWarnings(as.numeric(unique(stats::na.omit(.sgp_col(x, c("sgp_book_odds", "ticket_odds"), NA_real_)))))
  if (length(ticket_odds) == 1L && is.finite(ticket_odds) && exists("odds_to_implied_probability", mode = "function")) {
    return(odds_to_implied_probability(ticket_odds))
  }
  side <- tolower(as.character(.sgp_col(x, c("side"), "over")))
  mp <- suppressWarnings(as.numeric(.sgp_col(x, c("market_prob", "book_prob"), NA_real_)))
  mpo <- suppressWarnings(as.numeric(.sgp_col(x, c("market_prob_over", "final_market_prob_over"), NA_real_)))
  mpu <- suppressWarnings(as.numeric(.sgp_col(x, c("market_prob_under", "final_market_prob_under"), NA_real_)))
  odds <- suppressWarnings(as.numeric(.sgp_col(x, c("book_odds", "odds"), NA_real_)))
  mp[!is.finite(mp) & side == "over"] <- mpo[!is.finite(mp) & side == "over"]
  mp[!is.finite(mp) & side == "under"] <- mpu[!is.finite(mp) & side == "under"]
  if (exists("odds_to_implied_probability", mode = "function")) mp[!is.finite(mp)] <- odds_to_implied_probability(odds[!is.finite(mp)])
  if (any(!is.finite(mp))) return(NA_real_)
  prod(pmin(pmax(mp, 0), 1))
}

.sgp_correlation_source <- function(legs) {
  x <- .sgp_as_legs(legs)
  players <- unique(as.character(.sgp_col(x, c("player_id"), NA_character_)))
  stats <- unique(.sgp_stat_name(.sgp_col(x, c("stat", "stat_type"), NA_character_)))
  if (length(players) == 1L && length(stats) > 1L) return("copula")
  if (length(players) > 1L && length(stats) <= 1L) return("pace")
  "mixed"
}

price_sgp <- function(legs, sim_tensor) {
  if (is.list(legs) && !is.data.frame(legs) && length(legs) > 0 && is.data.frame(legs[[1]])) {
    return(dplyr::bind_rows(lapply(seq_along(legs), function(i) {
      row <- price_sgp(legs[[i]], sim_tensor)
      if (nrow(row) > 0) row$sgp_id <- sprintf("sgp_%03d", i)
      row
    })))
  }
  x <- .sgp_as_legs(legs)
  if (nrow(x) == 0) return(tibble::tibble())
  joint <- joint_prob_from_draws(x, sim_tensor)
  naive <- naive_independence_prob(x)
  book <- .sgp_book_prob(x)
  ev <- joint - book
  if (exists("expected_value_units", mode = "function")) {
    ticket_odds <- suppressWarnings(as.numeric(unique(stats::na.omit(.sgp_col(x, c("sgp_book_odds", "ticket_odds"), NA_real_)))))
    if (length(ticket_odds) == 1L && is.finite(ticket_odds)) ev <- expected_value_units(joint, ticket_odds)
  }
  tibble::tibble(
    event_id = as.character(.sgp_col(x, c("event_id", "game_id"), NA_character_))[[1]],
    game_id = as.character(.sgp_col(x, c("game_id", "event_id"), NA_character_))[[1]],
    n_legs = nrow(x),
    legs = as.character(jsonlite::toJSON(x, auto_unbox = TRUE, na = "null")),
    fair_prob = joint,
    joint_prob = joint,
    naive_independent_prob = naive,
    book_prob = book,
    book_implied_prob = book,
    model_edge_vs_book = joint - book,
    edge_vs_book = joint - book,
    ev = ev,
    rank_score = (joint - book) + pmax(naive - book, 0),
    correlation_source = .sgp_correlation_source(x)
  )
}

.sgp_candidate_legs <- function(props) {
  p <- tibble::as_tibble(props %||% tibble::tibble())
  if (nrow(p) == 0) return(tibble::tibble())
  if (!"stat_type" %in% names(p) && "stat" %in% names(p)) p$stat_type <- p$stat
  over <- tibble::tibble(
    game_id = as.character(.sgp_col(p, c("game_id", "event_id"), NA_character_)),
    event_id = as.character(.sgp_col(p, c("event_id", "game_id"), NA_character_)),
    player_id = as.character(.sgp_col(p, c("player_id"), NA_character_)),
    player_name = as.character(.sgp_col(p, c("player_name"), NA_character_)),
    stat = .sgp_stat_name(.sgp_col(p, c("stat_type", "stat"), NA_character_)),
    side = "over",
    line = suppressWarnings(as.numeric(.sgp_col(p, c("line"), NA_real_))),
    model_prob = suppressWarnings(as.numeric(.sgp_col(p, c("prob_over_recal", "blended_prob_over", "prob_over_cal", "prob_over"), NA_real_))),
    market_prob = suppressWarnings(as.numeric(.sgp_col(p, c("market_prob_over", "final_market_prob_over"), NA_real_))),
    book_odds = suppressWarnings(as.numeric(.sgp_col(p, c("odds_over", "over_odds"), NA_real_))),
    ev = suppressWarnings(as.numeric(.sgp_col(p, c("ev_over"), NA_real_)))
  )
  under <- tibble::tibble(
    game_id = as.character(.sgp_col(p, c("game_id", "event_id"), NA_character_)),
    event_id = as.character(.sgp_col(p, c("event_id", "game_id"), NA_character_)),
    player_id = as.character(.sgp_col(p, c("player_id"), NA_character_)),
    player_name = as.character(.sgp_col(p, c("player_name"), NA_character_)),
    stat = .sgp_stat_name(.sgp_col(p, c("stat_type", "stat"), NA_character_)),
    side = "under",
    line = suppressWarnings(as.numeric(.sgp_col(p, c("line"), NA_real_))),
    model_prob = suppressWarnings(as.numeric(.sgp_col(p, c("prob_under_recal", "blended_prob_under", "prob_under"), NA_real_))),
    market_prob = suppressWarnings(as.numeric(.sgp_col(p, c("market_prob_under", "final_market_prob_under"), NA_real_))),
    book_odds = suppressWarnings(as.numeric(.sgp_col(p, c("odds_under", "under_odds"), NA_real_))),
    ev = suppressWarnings(as.numeric(.sgp_col(p, c("ev_under"), NA_real_)))
  )
  dplyr::bind_rows(over, under) %>%
    dplyr::mutate(edge = model_prob - market_prob) %>%
    dplyr::filter(!is.na(game_id), nzchar(game_id), is.finite(model_prob), is.finite(line),
                  is.finite(edge), (is.finite(ev) & ev > 0) | edge > 0) %>%
    dplyr::arrange(game_id, dplyr::desc(edge), dplyr::desc(ev))
}

enumerate_candidate_sgps <- function(props, max_legs = if (exists("SGP_MAX_LEGS")) SGP_MAX_LEGS else 3L,
                                     candidate_pool_size = if (exists("SGP_CANDIDATE_POOL_SIZE")) SGP_CANDIDATE_POOL_SIZE else 200L) {
  legs <- .sgp_candidate_legs(props)
  if (nrow(legs) == 0) return(list())
  max_legs <- max(2L, min(3L, suppressWarnings(as.integer(max_legs %||% 3L))))
  candidate_pool_size <- max(1L, suppressWarnings(as.integer(candidate_pool_size %||% 200L)))
  legs <- legs %>% dplyr::slice_head(n = candidate_pool_size)
  out <- list()
  for (gid in unique(legs$game_id)) {
    g <- legs[legs$game_id == gid, , drop = FALSE]
    if (nrow(g) < 2L) next
    for (k in seq.int(2L, min(max_legs, nrow(g)))) {
      for (idx in utils::combn(seq_len(nrow(g)), k, simplify = FALSE)) {
        cand <- g[idx, , drop = FALSE]
        if (any(duplicated(paste(cand$player_id, cand$stat, cand$side, sep = "|")))) next
        out[[length(out) + 1L]] <- cand
        if (length(out) >= candidate_pool_size) return(out)
      }
    }
  }
  out
}

build_sgp_recommendations_from_results <- function(results,
                                                   min_edge = if (exists("SGP_MIN_EDGE_VS_BOOK")) SGP_MIN_EDGE_VS_BOOK else 0.015,
                                                   max_legs = if (exists("SGP_MAX_LEGS")) SGP_MAX_LEGS else 3L) {
  if (is.null(results) || length(results) == 0) return(tibble::tibble())
  rows <- list()
  for (gid in names(results)) {
    g <- results[[gid]]
    props <- g$prop_probs %||% tibble::tibble()
    sim_list <- g$sim_list %||% list()
    if (nrow(tibble::as_tibble(props)) == 0 || length(sim_list) == 0) next
    priced <- price_sgp(enumerate_candidate_sgps(props, max_legs = max_legs), sim_list)
    if (nrow(priced) == 0) next
    priced <- priced %>%
      dplyr::filter(is.finite(edge_vs_book), edge_vs_book >= min_edge) %>%
      dplyr::arrange(dplyr::desc(edge_vs_book), dplyr::desc(rank_score)) %>%
      dplyr::slice_head(n = 1L)
    if (nrow(priced) == 0) next
    priced$recommendation_type <- "same_game_parlay"
    priced$market_type <- "same_game_parlay"
    priced$market_key <- "same_game_parlay"
    priced$selection <- paste0("SGP ", priced$n_legs, " legs")
    priced$side <- "sgp"
    priced$stat_type <- "sgp"
    priced$player_name <- NA_character_
    priced$line <- NA_real_
    priced$market_prob <- priced$book_implied_prob
    priced$model_prob <- priced$joint_prob
    priced$edge <- priced$edge_vs_book
    priced$raw_edge <- priced$edge_vs_book
    priced$odds <- NA_real_
    priced$bookmaker <- "sgp_naive_independence"
    priced$last_update_utc <- format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
    priced$is_stale <- FALSE
    priced$stake_units <- 0
    priced$stake_usd <- 0
    priced$scope <- "pregame_sgp"
    priced$rank_reason <- sprintf("joint-book edge %.1fbps via %s", priced$edge_vs_book * 10000, priced$correlation_source)
    priced$display_edge_pct <- sprintf("%+.2f%%", priced$edge_vs_book * 100)
    priced$display_ev_pct <- sprintf("%+.2f%%", priced$ev * 100)
    rows[[length(rows) + 1L]] <- priced
  }
  if (length(rows) == 0) tibble::tibble() else dplyr::bind_rows(rows)
}
