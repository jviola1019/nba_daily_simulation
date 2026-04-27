## =============================================================================
## Sprint 16 Referee Crew Ingestion
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

if (!exists("%||%")) {
  `%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y
}

.ref_norm_name <- function(x) {
  x <- as.character(x %||% NA_character_)
  x <- iconv(x, from = "", to = "ASCII//TRANSLIT")
  x <- tolower(trimws(x))
  x <- gsub("[^a-z ]", " ", x)
  x <- gsub("\\s+", " ", x)
  trimws(x)
}

.ref_cap <- function(x, cap = if (exists("REF_FT_MULTIPLIER_CAP")) REF_FT_MULTIPLIER_CAP else 0.08) {
  x <- suppressWarnings(as.numeric(x))
  cap <- suppressWarnings(as.numeric(cap))
  if (!is.finite(cap) || cap <= 0) cap <- 0.08
  pmax(pmin(x, cap), -cap)
}

.ref_source_open <- function(source) {
  if (exists(".cb_is_open", mode = "function")) {
    isTRUE(tryCatch(.cb_is_open(source), error = function(e) FALSE))
  } else {
    FALSE
  }
}

.ref_source_success <- function(source) {
  if (exists(".cb_record_success", mode = "function")) {
    tryCatch(.cb_record_success(source), error = function(e) NULL)
  }
  invisible(TRUE)
}

.ref_source_failure <- function(source) {
  if (exists(".cb_record_failure", mode = "function")) {
    tryCatch(.cb_record_failure(source), error = function(e) NULL)
  }
  invisible(TRUE)
}

.ref_read_html_table <- function(url) {
  if (!requireNamespace("rvest", quietly = TRUE) || !requireNamespace("xml2", quietly = TRUE)) {
    stop("rvest/xml2 required for referee ingestion")
  }
  page <- xml2::read_html(url)
  tabs <- rvest::html_table(page, fill = TRUE)
  tabs <- tabs[vapply(tabs, nrow, integer(1)) > 0L]
  if (length(tabs) == 0L) tibble() else as_tibble(tabs[[which.max(vapply(tabs, nrow, integer(1)))]])
}

fetch_official_nba_crews <- function(date = Sys.Date(),
                                     url = "https://official.nba.com/referee-assignments/",
                                     html_table = NULL) {
  source <- "official_nba"
  if (.ref_source_open(source)) {
    return(tibble(source = character(), game_date = as.Date(character()), game_id = character(),
                  home_team = character(), away_team = character(), crew_lead_name = character(),
                  officials = character()))
  }
  raw <- tryCatch({
    if (!is.null(html_table)) as_tibble(html_table) else .ref_read_html_table(url)
  }, error = function(e) {
    .ref_source_failure(source)
    return(NULL)
  })
  if (is.null(raw) || nrow(raw) == 0L) {
    .ref_source_failure(source)
    return(tibble())
  }
  names(raw) <- make.names(tolower(names(raw)), unique = TRUE)
  text_cols <- names(raw)
  row_text <- apply(raw[, text_cols, drop = FALSE], 1L, function(z) paste(as.character(z), collapse = " | "))

  game_col <- intersect(c("game", "matchup"), names(raw))[1] %||% NA_character_
  officials_col <- intersect(c("officials", "referees", "crew"), names(raw))[1] %||% NA_character_
  time_col <- intersect(c("time", "date"), names(raw))[1] %||% NA_character_

  officials <- if (!is.na(officials_col)) as.character(raw[[officials_col]]) else row_text
  lead <- vapply(strsplit(officials, "\\s*,\\s*|\\s*/\\s*|\\s+-\\s+|\\s+;\\s+"), function(parts) {
    parts <- trimws(parts)
    parts <- parts[nzchar(parts)]
    if (length(parts) == 0L) NA_character_ else parts[[1]]
  }, character(1))

  matchup <- if (!is.na(game_col)) as.character(raw[[game_col]]) else row_text
  away <- home <- rep(NA_character_, length(matchup))
  split_idx <- grepl("\\s+at\\s+|\\s+@\\s+|\\s+vs\\.?\\s+", matchup, ignore.case = TRUE)
  for (i in which(split_idx)) {
    parts <- strsplit(matchup[[i]], "(?i)\\s+at\\s+|\\s+@\\s+|\\s+vs\\.?\\s+", perl = TRUE)[[1]]
    if (length(parts) >= 2L) {
      away[[i]] <- trimws(parts[[1]])
      home[[i]] <- trimws(parts[[2]])
    }
  }

  out <- tibble(
    source = source,
    game_date = as.Date(date),
    game_id = as.character(seq_len(nrow(raw))),
    home_team = home,
    away_team = away,
    crew_lead_name = lead,
    officials = officials,
    assignment_time = if (!is.na(time_col)) as.character(raw[[time_col]]) else NA_character_
  ) %>%
    filter(!is.na(crew_lead_name), nzchar(crew_lead_name))
  if (nrow(out) > 0L) .ref_source_success(source) else .ref_source_failure(source)
  out
}

fetch_nbastuffer_crew_priors <- function(
    url = "https://www.nbastuffer.com/2025-2026-nba-referee-stats/",
    html_table = NULL,
    csv_file = if (exists("REF_CREW_PRIOR_FILE")) REF_CREW_PRIOR_FILE else file.path("data", "referee_crew_priors.csv")) {
  source <- "nbastuffer"
  if (.ref_source_open(source)) return(tibble())
  raw <- tryCatch({
    if (!is.null(html_table)) {
      as_tibble(html_table)
    } else if (!is.null(csv_file) && file.exists(csv_file)) {
      as_tibble(utils::read.csv(csv_file, stringsAsFactors = FALSE))
    } else {
      .ref_read_html_table(url)
    }
  }, error = function(e) {
    .ref_source_failure(source)
    return(NULL)
  })
  if (is.null(raw) || nrow(raw) == 0L) {
    .ref_source_failure(source)
    return(tibble())
  }
  names(raw) <- make.names(tolower(names(raw)), unique = TRUE)
  name_col <- intersect(c("crew_lead_name", "official", "referee", "name"), names(raw))[1] %||% names(raw)[1]
  games_col <- intersect(c("n_games_sample", "games", "gp", "g"), names(raw))[1] %||% NA_character_
  ft_col <- intersect(c("ft_rate_multiplier", "fta.rate", "free.throw.rate", "ft.rate", "foul_rate_multiplier", "personal.fouls", "fouls"), names(raw))[1] %||% NA_character_
  pace_col <- intersect(c("pace_multiplier", "pace"), names(raw))[1] %||% NA_character_

  n_games <- if (!is.na(games_col)) suppressWarnings(as.numeric(raw[[games_col]])) else NA_real_
  proxy <- if (!is.na(ft_col)) suppressWarnings(as.numeric(raw[[ft_col]])) else NA_real_
  if (all(!is.finite(proxy))) proxy <- rep(0, nrow(raw))
  if (max(abs(proxy), na.rm = TRUE) > 1) {
    proxy <- (proxy - mean(proxy, na.rm = TRUE)) / mean(proxy, na.rm = TRUE)
  }

  out <- tibble(
    source = source,
    crew_id = paste0("nbastuffer_", seq_len(nrow(raw))),
    crew_lead_name = as.character(raw[[name_col]]),
    crew_lead_key = .ref_norm_name(raw[[name_col]]),
    ft_rate_multiplier = .ref_cap(proxy),
    pace_multiplier = if (!is.na(pace_col)) .ref_cap(suppressWarnings(as.numeric(raw[[pace_col]])), cap = 0.04) else 0,
    foul_rate_multiplier = .ref_cap(proxy),
    n_games_sample = suppressWarnings(as.integer(n_games)),
    season = "2025-2026",
    source_note = if (!is.na(ft_col) && ft_col %in% c("foul_rate_multiplier", "personal.fouls", "fouls")) {
      "nbastuffer_foul_rate_proxy"
    } else {
      "nbastuffer_public_prior"
    },
    last_updated_utc = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  ) %>%
    filter(!is.na(crew_lead_name), nzchar(crew_lead_name))
  if (nrow(out) > 0L) .ref_source_success(source) else .ref_source_failure(source)
  out
}

espn_crew_fallback <- function(event_id, summary = NULL) {
  source <- "espn_summary"
  officials <- character()
  if (!is.null(summary)) {
    comps <- summary$competitions %||% summary$header$competitions %||% list()
    first <- if (length(comps) > 0L) comps[[1]] else summary
    officials <- first$officials %||% summary$officials %||% character()
    if (is.data.frame(officials) && "displayName" %in% names(officials)) officials <- officials$displayName
    if (is.list(officials) && !is.data.frame(officials)) {
      officials <- vapply(officials, function(x) as.character(x$displayName %||% x$name %||% NA_character_), character(1))
    }
  }
  officials <- as.character(officials)
  officials <- officials[!is.na(officials) & nzchar(officials)]
  tibble(
    source = source,
    game_id = as.character(event_id %||% NA_character_),
    crew_lead_name = officials[1] %||% NA_character_,
    officials = paste(officials, collapse = ", "),
    ft_rate_multiplier = 0,
    pace_multiplier = 0,
    foul_rate_multiplier = 0,
    n_games_sample = NA_integer_,
    source_note = "espn_summary_fallback"
  ) %>%
    filter(!is.na(crew_lead_name), nzchar(crew_lead_name))
}

apply_referee_ft_prior <- function(player_rates,
                                   crew_prior,
                                   threshold = if (exists("REF_FT_SENSITIVE_THRESHOLD")) REF_FT_SENSITIVE_THRESHOLD else 4.0,
                                   min_games = if (exists("REF_CREW_MIN_GAMES_SAMPLE")) REF_CREW_MIN_GAMES_SAMPLE else 40L) {
  rates <- as_tibble(player_rates %||% tibble())
  prior <- as_tibble(crew_prior %||% tibble())
  if (nrow(rates) == 0L || nrow(prior) == 0L || !"mu_pts" %in% names(rates)) {
    if (!"ref_ft_multiplier_applied" %in% names(rates)) rates$ref_ft_multiplier_applied <- 0
    return(rates)
  }
  ng <- suppressWarnings(as.integer(prior$n_games_sample[1] %||% NA_integer_))
  mult <- suppressWarnings(as.numeric(prior$ft_rate_multiplier[1] %||% 0))
  if (is.na(ng) || ng < as.integer(min_games) || !is.finite(mult)) mult <- 0
  mult <- .ref_cap(mult)
  if (!"fta_per_36" %in% names(rates)) rates$fta_per_36 <- NA_real_
  if (!"pts_per_36" %in% names(rates)) rates$pts_per_36 <- NA_real_
  fta <- suppressWarnings(as.numeric(rates$fta_per_36))
  pts <- suppressWarnings(as.numeric(rates$pts_per_36))
  weight <- ifelse(is.finite(fta) & is.finite(pts) & pts > 0, (fta * 0.76) / pts, 0)
  weight <- pmax(pmin(weight, 1), 0)
  eligible <- is.finite(fta) & fta > as.numeric(threshold)
  rates$ref_ft_sensitivity_weight <- weight
  rates$ref_ft_multiplier_applied <- ifelse(eligible, mult * weight, 0)
  rates$mu_pts <- suppressWarnings(as.numeric(rates$mu_pts)) * (1 + rates$ref_ft_multiplier_applied)
  rates
}
