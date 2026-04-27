if (!exists("%||%", mode = "function")) {
  `%||%` <- function(x, y) if (!is.null(x)) x else y
}

.ln_col <- function(df, candidates, default = NA) {
  for (nm in candidates) if (nm %in% names(df)) return(df[[nm]])
  rep(default, nrow(df))
}

normalize_late_news_status <- function(x) {
  s <- tolower(trimws(as.character(x %||% "active")))
  dplyr::case_when(
    grepl("out|inactive|suspended|injured reserve|\\bir\\b", s) ~ "Out",
    grepl("game.?time|gtd", s) ~ "GTD",
    grepl("questionable|\\bq\\b", s) ~ "Q",
    grepl("probable|\\bp\\b", s) ~ "P",
    grepl("active|available|healthy", s) ~ "Active",
    TRUE ~ "Active"
  )
}

late_news_flip_severity <- function(from, to) {
  f <- normalize_late_news_status(from)
  t <- normalize_late_news_status(to)
  dplyr::case_when(
    f == "Q" & t == "Out" ~ "Q_to_Out",
    f == "GTD" & t == "Out" ~ "GTD_to_Out",
    f == "Active" & t == "Out" ~ "Active_to_Out",
    f == "P" & t == "Active" ~ "P_to_Active",
    f != t ~ paste0(f, "_to_", t),
    TRUE ~ "unchanged"
  )
}

detect_late_news_flips <- function(previous,
                                   current,
                                   now_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
                                   severity_allow = if (exists("LATE_NEWS_MIN_FLIP_SEVERITY")) LATE_NEWS_MIN_FLIP_SEVERITY else c("Q_to_Out", "GTD_to_Out", "Active_to_Out")) {
  prev <- tibble::as_tibble(previous %||% tibble::tibble())
  cur <- tibble::as_tibble(current %||% tibble::tibble())
  if (nrow(prev) == 0 || nrow(cur) == 0) return(tibble::tibble())
  prep <- function(x, suffix) {
    tibble::tibble(
      player_id = as.character(.ln_col(x, c("player_id"), NA_character_)),
      player_name = as.character(.ln_col(x, c("player_name"), NA_character_)),
      team = as.character(.ln_col(x, c("team"), NA_character_)),
      status = normalize_late_news_status(.ln_col(x, c("active_status", "injury_status", "status"), "Active"))
    ) %>%
      dplyr::mutate(.key = dplyr::if_else(!is.na(player_id) & nzchar(player_id), player_id, tolower(trimws(player_name)))) %>%
      dplyr::filter(!is.na(.key), nzchar(.key)) %>%
      dplyr::distinct(.key, .keep_all = TRUE) %>%
      dplyr::rename(!!paste0("status_", suffix) := status)
  }
  joined <- dplyr::inner_join(prep(prev, "from"), prep(cur, "to"), by = ".key", suffix = c("_prev", "_cur"))
  if (nrow(joined) == 0) return(tibble::tibble())
  joined %>%
    dplyr::transmute(
      player_id = dplyr::coalesce(player_id_cur, player_id_prev),
      player_name = dplyr::coalesce(player_name_cur, player_name_prev),
      team = dplyr::coalesce(team_cur, team_prev),
      from = status_from,
      to = status_to,
      severity = late_news_flip_severity(status_from, status_to),
      utc = as.character(now_utc)
    ) %>%
    dplyr::filter(from != to, severity %in% severity_allow)
}

minutes_to_next_tipoff <- function(schedule, now_utc = Sys.time()) {
  sch <- tibble::as_tibble(schedule %||% tibble::tibble())
  if (nrow(sch) == 0) return(NA_real_)
  ts <- suppressWarnings(as.POSIXct(.ln_col(sch, c("commence_time_utc", "game_time_utc", "start_time_utc"), NA_character_), tz = "UTC"))
  now <- suppressWarnings(as.POSIXct(now_utc, tz = "UTC"))
  if (is.na(now)) now <- Sys.time()
  mins <- suppressWarnings(as.numeric(difftime(ts, now, units = "mins")))
  mins <- mins[is.finite(mins) & mins >= 0]
  if (length(mins) == 0) NA_real_ else min(mins)
}

should_trigger_late_news_refresh <- function(flip_events,
                                             minutes_to_tipoff,
                                             refresh_window_minutes = if (exists("LATE_NEWS_REFRESH_WINDOW_MINUTES")) LATE_NEWS_REFRESH_WINDOW_MINUTES else 90L,
                                             max_events = if (exists("LATE_NEWS_MAX_FLIP_EVENTS")) LATE_NEWS_MAX_FLIP_EVENTS else 3L) {
  ev <- tibble::as_tibble(flip_events %||% tibble::tibble())
  if (nrow(ev) == 0 || nrow(ev) > max_events) return(FALSE)
  mt <- suppressWarnings(as.numeric(minutes_to_tipoff))
  is.finite(mt) && mt >= 0 && mt <= suppressWarnings(as.numeric(refresh_window_minutes))
}

late_news_refresh_reason <- function(flip_events) {
  ev <- tibble::as_tibble(flip_events %||% tibble::tibble())
  if (nrow(ev) == 0) return(NA_character_)
  r <- ev[1, , drop = FALSE]
  sprintf("player_%s_flipped_%s_to_%s_at_%s",
          as.character(r$player_id %||% r$player_name %||% "unknown"),
          as.character(r$from %||% "unknown"),
          as.character(r$to %||% "unknown"),
          as.character(r$utc %||% format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")))
}

late_news_refresh_rate_allowed <- function(game_id,
                                           now_utc = Sys.time(),
                                           state_env = NULL,
                                           min_spacing_minutes = if (exists("LATE_NEWS_REFRESH_RATE_LIMIT_MINUTES")) LATE_NEWS_REFRESH_RATE_LIMIT_MINUTES else 10L) {
  if (is.null(state_env)) {
    if (!exists(".late_news_refresh_state", envir = .GlobalEnv, inherits = FALSE)) {
      assign(".late_news_refresh_state", new.env(parent = emptyenv()), envir = .GlobalEnv)
    }
    state_env <- get(".late_news_refresh_state", envir = .GlobalEnv, inherits = FALSE)
  }
  gid <- as.character(game_id %||% "unknown")
  now <- suppressWarnings(as.POSIXct(now_utc, tz = "UTC"))
  if (is.na(now)) now <- Sys.time()
  last <- state_env[[gid]]
  if (!is.null(last)) {
    elapsed <- suppressWarnings(as.numeric(difftime(now, as.POSIXct(last, tz = "UTC"), units = "mins")))
    if (is.finite(elapsed) && elapsed < suppressWarnings(as.numeric(min_spacing_minutes))) {
      return(list(allowed = FALSE, coalesced = TRUE, minutes_since_last = elapsed))
    }
  }
  state_env[[gid]] <- now
  list(allowed = TRUE, coalesced = FALSE, minutes_since_last = NA_real_)
}

build_late_news_meta <- function(previous, current, schedule = NULL, now_utc = Sys.time()) {
  flips <- detect_late_news_flips(previous, current, now_utc = format(as.POSIXct(now_utc, tz = "UTC"), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
  mt <- minutes_to_next_tipoff(schedule, now_utc = now_utc)
  trigger <- should_trigger_late_news_refresh(flips, mt)
  list(
    late_news_refresh_reason = if (trigger) late_news_refresh_reason(flips) else NA_character_,
    late_news_flip_events = flips,
    minutes_to_tipoff_utc = mt,
    late_news_refresh_triggered = isTRUE(trigger),
    late_news_warning = if (nrow(flips) > (if (exists("LATE_NEWS_MAX_FLIP_EVENTS")) LATE_NEWS_MAX_FLIP_EVENTS else 3L)) "too_many_flip_events_skip_auto_refresh" else NA_character_
  )
}
