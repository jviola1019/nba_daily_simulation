## =============================================================================
## Canonical Player/Team Registry
## =============================================================================
## Maintains deterministic, persistent IDs across runs.
##
## Priority for player_id:
##   1) Upstream numeric NBA player_id (from provider data)
##   2) Existing registry match by normalized name + team
##   3) Deterministic hash of normalized name + team abbreviation
## =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

.registry_players_path <- file.path("data", "registry_players.csv")
.registry_teams_path <- file.path("data", "registry_teams.csv")

.normalize_registry_name <- function(x) {
  x <- tolower(trimws(as.character(x)))
  x <- gsub("[^a-z ]", "", x)
  x <- gsub("\\s+", " ", x)
  x
}

.normalize_team_abbrev <- function(team) {
  t <- as.character(team %||% NA_character_)
  if (length(t) == 0) return(NA_character_)
  if (exists("nba_team_to_abbrev", mode = "function")) {
    return(nba_team_to_abbrev(t))
  }
  t
}

.deterministic_player_hash <- function(name, team) {
  key <- paste0(.normalize_registry_name(name), "|", toupper(.normalize_team_abbrev(team %||% "UNK")))
  if (requireNamespace("digest", quietly = TRUE)) {
    paste0("ply_", substr(digest::digest(key, algo = "sha1"), 1, 12))
  } else {
    paste0("ply_", gsub("[^a-z0-9]", "", key))
  }
}

load_player_registry <- function() {
  empty_registry <- tibble(
    player_id = character(),
    player_name = character(),
    player_name_norm = character(),
    team = character(),
    source_player_id = character(),
    id_source = character(),
    first_seen_utc = character(),
    last_seen_utc = character()
  )
  if (!file.exists(.registry_players_path)) {
    return(empty_registry)
  }
  out <- tryCatch(
    utils::read.csv(.registry_players_path, stringsAsFactors = FALSE),
    error = function(e) NULL
  )
  if (is.null(out)) {
    return(empty_registry)
  }
  out <- as_tibble(out)
  for (nm in names(empty_registry)) {
    if (!nm %in% names(out)) out[[nm]] <- character(nrow(out))
    out[[nm]] <- as.character(out[[nm]])
  }
  out %>% dplyr::select(names(empty_registry))
}

save_player_registry <- function(registry) {
  dir.create(dirname(.registry_players_path), showWarnings = FALSE, recursive = TRUE)
  registry <- registry %>%
    distinct(player_id, .keep_all = TRUE) %>%
    arrange(player_name_norm, team)
  utils::write.csv(registry, .registry_players_path, row.names = FALSE)
  invisible(TRUE)
}

ensure_team_registry <- function() {
  if (file.exists(.registry_teams_path)) return(invisible(TRUE))
  dir.create(dirname(.registry_teams_path), showWarnings = FALSE, recursive = TRUE)

  if (exists(".nba_team_abbrev", inherits = TRUE)) {
    teams <- tibble(
      team_name = names(.nba_team_abbrev),
      team_abbrev = unname(.nba_team_abbrev)
    )
  } else {
    teams <- tibble(team_name = character(), team_abbrev = character())
  }
  utils::write.csv(teams, .registry_teams_path, row.names = FALSE)
  invisible(TRUE)
}

resolve_player_ids <- function(df,
                               player_name_col = "player_name",
                               team_col = "team",
                               source_player_id_col = "player_id") {
  if (is.null(df) || nrow(df) == 0) return(df)
  if (!player_name_col %in% names(df)) return(df)

  ensure_team_registry()
  reg <- load_player_registry()
  now_utc <- format(as.POSIXct(Sys.time(), tz = "UTC"), "%Y-%m-%dT%H:%M:%SZ")

  work <- df %>%
    mutate(
      .row_id = row_number(),
      .name_raw = as.character(.data[[player_name_col]]),
      .name_norm = .normalize_registry_name(.name_raw),
      .team_norm = toupper(.normalize_team_abbrev(.data[[team_col]] %||% NA_character_)),
      .team_norm = ifelse(is.na(.team_norm) | !nzchar(.team_norm), "UNK", .team_norm),
      .source_pid = if (source_player_id_col %in% names(df)) as.character(.data[[source_player_id_col]]) else NA_character_
    )

  ## Match by upstream source id first (NBA provider player_id)
  source_ids <- unique(work$.source_pid[!is.na(work$.source_pid) & nzchar(work$.source_pid)])
  if (length(source_ids) > 0) {
    known_by_source <- reg %>% filter(source_player_id %in% source_ids)
    if (nrow(known_by_source) > 0) {
      work <- work %>%
        left_join(
          known_by_source %>% dplyr::select(source_player_id, reg_player_id = player_id),
          by = c(".source_pid" = "source_player_id")
        )
    } else {
      work$reg_player_id <- NA_character_
    }
  } else {
    work$reg_player_id <- NA_character_
  }

  ## Secondary match by normalized name + team
  key_map <- reg %>%
    transmute(
      .name_norm = as.character(player_name_norm),
      .team_norm = toupper(as.character(team)),
      reg_player_id_key = as.character(player_id)
    ) %>%
    distinct(.name_norm, .team_norm, .keep_all = TRUE)

  work <- work %>%
    left_join(key_map, by = c(".name_norm", ".team_norm")) %>%
    mutate(
      resolved_player_id = coalesce(reg_player_id, reg_player_id_key),
      resolved_player_id = if_else(
        is.na(resolved_player_id) | !nzchar(resolved_player_id),
        if_else(!is.na(.source_pid) & nzchar(.source_pid), .source_pid, .deterministic_player_hash(.name_raw, .team_norm)),
        resolved_player_id
      ),
      id_source = case_when(
        !is.na(reg_player_id) ~ "registry_source_id",
        !is.na(reg_player_id_key) ~ "registry_name_team",
        !is.na(.source_pid) & nzchar(.source_pid) ~ "upstream_source_id",
        TRUE ~ "hash_name_team"
      )
    )

  ## Upsert registry
  new_rows <- work %>%
    transmute(
      player_id = resolved_player_id,
      player_name = .name_raw,
      player_name_norm = .name_norm,
      team = .team_norm,
      source_player_id = ifelse(is.na(.source_pid), "", .source_pid),
      id_source = id_source,
      first_seen_utc = now_utc,
      last_seen_utc = now_utc
    )

  if (nrow(reg) > 0) {
    reg <- reg %>%
      mutate(
        source_player_id = as.character(source_player_id %||% ""),
        first_seen_utc = as.character(first_seen_utc %||% now_utc),
        last_seen_utc = as.character(last_seen_utc %||% now_utc)
      )
  }

  merged <- bind_rows(reg, new_rows) %>%
    group_by(player_id) %>%
    summarise(
      player_name = first(player_name[order(nchar(player_name), decreasing = TRUE)]),
      player_name_norm = first(player_name_norm),
      team = first(team),
      source_player_id = first(source_player_id[source_player_id != ""] %||% ""),
      id_source = first(id_source),
      first_seen_utc = min(first_seen_utc),
      last_seen_utc = max(last_seen_utc),
      .groups = "drop"
    )
  save_player_registry(merged)

  work <- work %>%
    arrange(.row_id)

  ## Apply resolved IDs and normalized team
  df[[source_player_id_col]] <- work$resolved_player_id
  if (team_col %in% names(df)) {
    df[[team_col]] <- work$.team_norm
  }
  df
}
