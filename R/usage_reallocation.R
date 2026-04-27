if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

.ur_col <- function(df, candidates, default = NA) {
  for (nm in candidates) if (nm %in% names(df)) return(df[[nm]])
  rep(default, nrow(df))
}

reallocate_usage <- function(logs, out_player_id, team_id = NULL, min_share = 0.80) {
  lg <- tibble::as_tibble(logs %||% tibble::tibble())
  if (nrow(lg) == 0) return(list(out_player_id = out_player_id, usage_to_reallocate = 0, recipients = tibble::tibble()))
  lg <- lg %>%
    dplyr::mutate(
      player_id = as.character(.ur_col(., c("player_id"), NA_character_)),
      team = as.character(.ur_col(., c("team"), NA_character_)),
      minutes = suppressWarnings(as.numeric(.ur_col(., c("minutes", "min"), 0))),
      points = suppressWarnings(as.numeric(.ur_col(., c("points", "pts"), 0))),
      rebounds = suppressWarnings(as.numeric(.ur_col(., c("rebounds", "reb"), 0))),
      assists = suppressWarnings(as.numeric(.ur_col(., c("assists", "ast"), 0))),
      fga = suppressWarnings(as.numeric(.ur_col(., c("fga", "field_goal_attempts"), NA_real_))),
      usage_rate = suppressWarnings(as.numeric(.ur_col(., c("usage_rate", "usg", "usg_pct"), NA_real_))),
      usage_proxy = dplyr::coalesce(usage_rate, fga, points + 0.7 * assists + 0.3 * rebounds)
    )
  team_id <- as.character(team_id %||% lg$team[match(as.character(out_player_id), lg$player_id)] %||% NA_character_)
  out_rows <- lg %>% dplyr::filter(player_id == as.character(out_player_id))
  if (nrow(out_rows) == 0) return(list(out_player_id = out_player_id, usage_to_reallocate = 0, recipients = tibble::tibble()))
  out_usage <- mean(out_rows$usage_proxy, na.rm = TRUE)
  out_minutes <- mean(out_rows$minutes, na.rm = TRUE)
  if (!is.finite(out_usage)) out_usage <- 0
  if (!is.finite(out_minutes)) out_minutes <- 0
  pool <- lg %>%
    dplyr::filter(player_id != as.character(out_player_id), team == team_id, is.finite(minutes), minutes > 0) %>%
    dplyr::group_by(player_id) %>%
    dplyr::summarise(
      player_name = dplyr::first(as.character(.ur_col(dplyr::pick(dplyr::everything()), c("player_name"), NA_character_))),
      team = dplyr::first(team),
      weight = mean(pmax(minutes, 1), na.rm = TRUE),
      .groups = "drop"
    )
  if (nrow(pool) == 0 || sum(pool$weight, na.rm = TRUE) <= 0) {
    return(list(out_player_id = out_player_id, usage_to_reallocate = out_usage, recipients = tibble::tibble()))
  }
  share <- pmax(0, suppressWarnings(as.numeric(min_share)))
  if (!is.finite(share) || share <= 0) share <- 0.80
  pool <- pool %>%
    dplyr::mutate(
      recipient_share = weight / sum(weight, na.rm = TRUE),
      usage_delta = out_usage * share * recipient_share,
      minutes_delta = out_minutes * share * recipient_share
    )
  list(
    out_player_id = as.character(out_player_id),
    team_id = team_id,
    usage_to_reallocate = out_usage,
    minutes_to_reallocate = out_minutes,
    applied_share = share,
    recipients = pool
  )
}

apply_usage_reallocation <- function(player_rates, reallocation) {
  x <- tibble::as_tibble(player_rates %||% tibble::tibble())
  rec <- tibble::as_tibble(reallocation$recipients %||% tibble::tibble())
  if (nrow(x) == 0 || nrow(rec) == 0 || !"player_id" %in% names(x)) return(x)
  rec <- rec %>% dplyr::select(player_id, usage_delta, minutes_delta)
  x %>%
    dplyr::left_join(rec, by = "player_id") %>%
    dplyr::mutate(
      projected_minutes = if ("projected_minutes" %in% names(.)) suppressWarnings(as.numeric(projected_minutes)) + dplyr::coalesce(suppressWarnings(as.numeric(minutes_delta)), 0) else NA_real_,
      mu_pts = if ("mu_pts" %in% names(.)) suppressWarnings(as.numeric(mu_pts)) + dplyr::coalesce(suppressWarnings(as.numeric(usage_delta)), 0) * 0.65 else NA_real_,
      mu_ast = if ("mu_ast" %in% names(.)) suppressWarnings(as.numeric(mu_ast)) + dplyr::coalesce(suppressWarnings(as.numeric(usage_delta)), 0) * 0.20 else NA_real_,
      mu_reb = if ("mu_reb" %in% names(.)) suppressWarnings(as.numeric(mu_reb)) + dplyr::coalesce(suppressWarnings(as.numeric(usage_delta)), 0) * 0.15 else NA_real_
    ) %>%
    dplyr::select(-dplyr::any_of(c("usage_delta", "minutes_delta")))
}
