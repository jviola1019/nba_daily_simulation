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
  t <- as.character(team)
  if (length(t) == 0) return(character())
  t[!nzchar(trimws(t))] <- NA_character_
  if (exists("nba_team_to_abbrev", mode = "function")) {
    t <- nba_team_to_abbrev(t)
  }
  as.character(t)
}

.deterministic_player_hash <- function(name, team) {
  nm <- .normalize_registry_name(name)
  tm <- toupper(.normalize_team_abbrev(team))
  len <- max(length(nm), length(tm))
  if (len == 0) return(character())
  if (length(nm) != len) nm <- rep_len(nm, len)
  if (length(tm) != len) tm <- rep_len(tm, len)
  tm[is.na(tm) | !nzchar(tm)] <- "UNK"
  key <- paste0(nm, "|", tm)
  if (requireNamespace("digest", quietly = TRUE)) {
    return(vapply(
      key,
      function(k) paste0("ply_", substr(digest::digest(k, algo = "sha1"), 1, 12)),
      character(1)
    ))
  }
  paste0("ply_", gsub("[^a-z0-9]", "", key))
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
  out %>%
    mutate(
      player_name = as.character(player_name),
      player_name_norm = .normalize_registry_name(player_name),
      team = toupper(.normalize_team_abbrev(team)),
      team = ifelse(is.na(team) | !nzchar(team), "UNK", team),
      source_player_id = ifelse(is.na(source_player_id), "", source_player_id),
      first_seen_utc = ifelse(is.na(first_seen_utc), "", first_seen_utc),
      last_seen_utc = ifelse(is.na(last_seen_utc), "", last_seen_utc)
    ) %>%
    dplyr::select(names(empty_registry))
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
      .team_norm = toupper(.normalize_team_abbrev(if (team_col %in% names(df)) .data[[team_col]] else NA_character_)),
      .team_norm = ifelse(is.na(.team_norm) | !nzchar(.team_norm), "UNK", .team_norm),
      .source_pid = if (source_player_id_col %in% names(df)) as.character(.data[[source_player_id_col]]) else NA_character_,
      ## Internal deterministic IDs are not authoritative upstream IDs.
      .source_pid = ifelse(grepl("^ply_[a-f0-9]{12}$", .source_pid), NA_character_, .source_pid)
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

  hash_ids <- .deterministic_player_hash(work$.name_raw, work$.team_norm)
  work <- work %>%
    left_join(key_map, by = c(".name_norm", ".team_norm")) %>%
    mutate(
      resolved_player_id = coalesce(reg_player_id, reg_player_id_key),
      resolved_player_id = if_else(
        is.na(resolved_player_id) | !nzchar(resolved_player_id),
        if_else(!is.na(.source_pid) & nzchar(.source_pid), .source_pid, hash_ids),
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

  combined <- bind_rows(reg, new_rows) %>%
    mutate(
      player_name = as.character(player_name),
      player_name_norm = .normalize_registry_name(player_name),
      team = toupper(.normalize_team_abbrev(team)),
      team = ifelse(is.na(team) | !nzchar(team), "UNK", team),
      source_player_id = ifelse(is.na(source_player_id), "", as.character(source_player_id)),
      first_seen_utc = ifelse(is.na(first_seen_utc), now_utc, as.character(first_seen_utc)),
      last_seen_utc = ifelse(is.na(last_seen_utc), now_utc, as.character(last_seen_utc)),
      .seen_time = suppressWarnings(as.POSIXct(last_seen_utc, tz = "UTC")),
      .seen_time = ifelse(is.na(.seen_time), as.POSIXct(now_utc, tz = "UTC"), .seen_time)
    )

  canon <- combined %>%
    arrange(desc(.seen_time), desc(nchar(player_name))) %>%
    group_by(player_id) %>%
    slice(1) %>%
    ungroup() %>%
    transmute(
      player_id,
      player_name,
      player_name_norm = .normalize_registry_name(player_name),
      team,
      id_source
    )

  source_map <- combined %>%
    group_by(player_id) %>%
    summarise(
      source_player_id = {
        vals <- source_player_id[!is.na(source_player_id) & nzchar(source_player_id)]
        if (length(vals) == 0) "" else vals[[1]]
      },
      .groups = "drop"
    )

  seen_map <- combined %>%
    group_by(player_id) %>%
    summarise(
      first_seen_utc = {
        vals <- first_seen_utc[!is.na(first_seen_utc) & nzchar(first_seen_utc)]
        if (length(vals) == 0) now_utc else min(vals)
      },
      last_seen_utc = {
        vals <- last_seen_utc[!is.na(last_seen_utc) & nzchar(last_seen_utc)]
        if (length(vals) == 0) now_utc else max(vals)
      },
      .groups = "drop"
    )

  merged <- canon %>%
    left_join(source_map, by = "player_id") %>%
    left_join(seen_map, by = "player_id") %>%
    dplyr::select(player_id, player_name, player_name_norm, team, source_player_id, id_source, first_seen_utc, last_seen_utc)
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
