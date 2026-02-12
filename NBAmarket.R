## =============================================================================
## NBAmarket.R
##
## PURPOSE:  Market comparison and betting analytics for NBA player props.
## Builds prop comparison tables and renders HTML reports.
##
## VERSION: 1.0.0
## LAST UPDATED: 2026-02-10
##
## DEPENDENCIES:
##   tidyverse, gt, R/nba_utils.R, NBAmetrics.R
## =============================================================================

suppressPackageStartupMessages({
  library(tidyverse)
  library(gt)
})

`%||%` <- function(x, y) if (!is.null(x)) x else y

## Source utilities and metrics
local({
  base_dir <- dirname(sys.frame(1)$ofile %||% getwd())
  for (src in c(file.path(base_dir, "R", "nba_utils.R"),
                file.path(base_dir, "NBAmetrics.R"))) {
    if (file.exists(src)) {
      tryCatch(source(src), error = function(e) {
        message(sprintf("Note: Could not source %s: %s", basename(src), conditionMessage(e)))
      })
    }
  }
})

## =============================================================================
## TABLE CONSTRUCTION
## =============================================================================

## Build a display table from simulate_game_nb()$prop_probs.
## NOTE: Shrinkage is already applied in simulate_game_nb(). This function
## uses the pre-blended probabilities directly to avoid double-shrinkage.
build_player_prop_table <- function(prop_probs) {
  if (is.null(prop_probs) || !nrow(prop_probs)) return(tibble())

  ## Use pre-computed blended probabilities from simulation (no re-application)
  display_cols <- c("player_id", "player_name", "stat", "line",
                    "prob_over", "prob_over_cal", "market_prob_over", "blended_prob_over",
                    "ev_over", "edge_over_class", "stake_over",
                    "prob_under", "market_prob_under", "blended_prob_under",
                    "ev_under", "edge_under_class", "stake_under",
                    "over_odds", "under_odds")

  ## Select only columns that exist
  available <- intersect(display_cols, names(prop_probs))
  prop_probs %>% dplyr::select(all_of(available))
}

## =============================================================================
## RENDERING
## =============================================================================

## Render a prop comparison table as HTML using gt.
render_player_prop_table <- function(prop_table) {
  if (nrow(prop_table) == 0) {
    return(gt::gt(data.frame(Message = "No props available")))
  }

  ## Determine which columns exist for dynamic formatting
  prob_cols   <- names(prop_table)[grepl("prob_", names(prop_table))]
  ev_cols     <- names(prop_table)[grepl("^ev_", names(prop_table))]
  stake_cols  <- names(prop_table)[grepl("stake_", names(prop_table))]

  tbl <- gt(prop_table)

  if (length(prob_cols) > 0) {
    tbl <- tbl %>% fmt_percent(columns = all_of(prob_cols), decimals = 1)
  }
  if (length(ev_cols) > 0) {
    tbl <- tbl %>% fmt_number(columns = all_of(ev_cols), decimals = 3)
  }
  if (length(stake_cols) > 0) {
    tbl <- tbl %>% fmt_number(columns = all_of(stake_cols), decimals = 4)
  }

  ## Labels for common columns
  label_map <- c(
    player_id          = "Player ID",
    player_name        = "Player",
    stat               = "Stat",
    line               = "Line",
    prob_over          = "Raw P(Over)",
    prob_over_cal      = "Cal P(Over)",
    market_prob_over   = "Market P(Over)",
    blended_prob_over  = "Blended P(Over)",
    ev_over            = "EV Over",
    edge_over_class    = "Edge Over",
    stake_over         = "Stake Over",
    prob_under         = "Raw P(Under)",
    market_prob_under  = "Market P(Under)",
    blended_prob_under = "Blended P(Under)",
    ev_under           = "EV Under",
    edge_under_class   = "Edge Under",
    stake_under        = "Stake Under",
    over_odds          = "Over Odds",
    under_odds         = "Under Odds"
  )
  existing_labels <- label_map[names(label_map) %in% names(prop_table)]
  if (length(existing_labels) > 0) {
    tbl <- tbl %>% cols_label(.list = as.list(existing_labels))
  }

  tbl <- tbl %>%
    tab_header(
      title = "NBA Player Prop Comparison",
      subtitle = paste0("Generated on ", format(Sys.time(), "%Y-%m-%d %H:%M %Z"))
    )

  ## Highlight positive EV cells
  if ("ev_over" %in% names(prop_table)) {
    tbl <- tbl %>%
      tab_style(
        style = list(cell_fill(color = "#d4edda")),
        locations = cells_body(columns = "ev_over", rows = ev_over > 0)
      )
  }
  if ("ev_under" %in% names(prop_table)) {
    tbl <- tbl %>%
      tab_style(
        style = list(cell_fill(color = "#d4edda")),
        locations = cells_body(columns = "ev_under", rows = ev_under > 0)
      )
  }

  tbl
}

## =============================================================================
## REPORT GENERATION
## =============================================================================

## Generate and save a combined tabbed HTML prop report.
## Produces a single HTML file with 3 tabs: Game Summary, All Props,
## Recommendations (+EV only). All CSS/JS is inlined for offline use.
generate_prop_report <- function(results, output_dir = OUTPUT_DIR, date = Sys.Date()) {
  dir.create(output_dir, showWarnings = FALSE, recursive = TRUE)

  ## Collect all prop_probs across games
  all_props <- map_dfr(results$results, function(game) {
    if (!is.null(game$prop_probs) && nrow(game$prop_probs) > 0) {
      game$prop_probs %>%
        mutate(game_id = game$game_id %||% NA_character_,
               matchup = paste(game$away_team %||% "?", "@", game$home_team %||% "?"))
    }
  })

  date_str <- format(as.Date(date), "%Y-%m-%d")

  ## Build game summary data
  game_summary <- map_dfr(results$results, function(game) {
    n_props <- if (!is.null(game$prop_probs)) nrow(game$prop_probs) else 0
    n_pos_ev <- if (!is.null(game$prop_probs)) {
      sum(game$prop_probs$ev_over > 0, na.rm = TRUE) +
        sum(game$prop_probs$ev_under > 0, na.rm = TRUE)
    } else 0
    n_players <- if (!is.null(game$summaries)) length(unique(game$summaries$player_id)) else 0
    tibble(
      Matchup = paste(game$away_team %||% "?", "@", game$home_team %||% "?"),
      Players = n_players,
      Props = n_props,
      `+EV Props` = n_pos_ev
    )
  })

  if (nrow(all_props) == 0 && nrow(game_summary) == 0) {
    message("No props to report")
    return(invisible(NULL))
  }

  ## Build display table and recommendations
  display_table <- if (nrow(all_props) > 0) build_player_prop_table(all_props) else tibble()
  positive_ev <- if (nrow(display_table) > 0 &&
                     "ev_over" %in% names(display_table)) {
    display_table %>%
      filter((ev_over > 0 & !is.na(ev_over)) |
             (ev_under > 0 & !is.na(ev_under)))
  } else {
    tibble()
  }

  ## Render gt tables as HTML strings
  game_gt <- if (nrow(game_summary) > 0) {
    gt(game_summary) %>%
      tab_header(title = sprintf("NBA Games - %s", date_str))
  } else {
    gt(data.frame(Message = "No games available"))
  }

  full_gt <- if (nrow(display_table) > 0) {
    render_player_prop_table(display_table)
  } else {
    gt(data.frame(Message = "No props available"))
  }

  rec_gt <- if (nrow(positive_ev) > 0) {
    render_player_prop_table(positive_ev)
  } else {
    gt(data.frame(Message = "No positive EV props found"))
  }

  ## Convert gt objects to HTML
  game_html <- tryCatch(as_raw_html(game_gt), error = function(e) "<p>Game summary unavailable</p>")
  full_html <- tryCatch(as_raw_html(full_gt), error = function(e) "<p>Props table unavailable</p>")
  rec_html  <- tryCatch(as_raw_html(rec_gt), error = function(e) "<p>Recommendations unavailable</p>")

  ## Build combined tabbed HTML
  combined_html <- .build_tabbed_html(
    date_str   = date_str,
    game_html  = game_html,
    full_html  = full_html,
    rec_html   = rec_html,
    n_games    = nrow(game_summary),
    n_props    = nrow(display_table),
    n_pos_ev   = nrow(positive_ev)
  )

  ## Save combined report
  out_file <- file.path(output_dir, sprintf("nba_props_%s.html", date_str))
  writeLines(combined_html, out_file)

  ## Also save individual gt tables for backward compatibility
  full_file <- file.path(output_dir, sprintf("nba_props_full_%s.html", date_str))
  rec_file  <- file.path(output_dir, sprintf("nba_props_recommendations_%s.html", date_str))
  tryCatch(gtsave(full_gt, filename = full_file), error = function(e) NULL)
  tryCatch(gtsave(rec_gt, filename = rec_file), error = function(e) NULL)

  message(sprintf("Report saved to: %s", out_file))
  invisible(list(full = out_file, recommendations = rec_file))
}

## Build a single HTML string with tabbed interface and inline CSS/JS.
## Uses paste-based template to avoid sprintf escaping issues with CSS %.
.build_tabbed_html <- function(date_str, game_html, full_html, rec_html,
                               n_games = 0, n_props = 0, n_pos_ev = 0) {
  shrink_str <- paste0(round(SHRINKAGE * 100), "%")
  kelly_str  <- round(1 / KELLY_FRACTION)
  stake_str  <- paste0(round(MAX_STAKE * 100, 1), "%")
  gen_time   <- format(Sys.time(), "%Y-%m-%d %H:%M %Z")

  paste0('<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>NBA Player Props - ', date_str, '</title>
<style>
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
         background: #1a1a2e; color: #e0e0e0; }
  .header { background: #16213e; padding: 20px 30px; border-bottom: 2px solid #0f3460; }
  .header h1 { color: #e94560; font-size: 1.5em; }
  .header .meta { color: #999; margin-top: 5px; font-size: 0.9em; }
  .summary-bar { display: flex; gap: 30px; padding: 15px 30px; background: #0f3460;
                 font-size: 0.95em; }
  .summary-bar .stat { color: #e94560; font-weight: bold; }
  .tabs { display: flex; background: #16213e; border-bottom: 2px solid #0f3460; }
  .tab { padding: 12px 24px; cursor: pointer; color: #999; border-bottom: 3px solid transparent;
         transition: all 0.2s; }
  .tab:hover { color: #e0e0e0; background: #1a1a3e; }
  .tab.active { color: #e94560; border-bottom-color: #e94560; }
  .tab-content { display: none; padding: 20px 30px; }
  .tab-content.active { display: block; }
  .search-bar { padding: 15px 30px; background: #16213e; }
  .search-bar input { width: 300px; padding: 8px 12px; border: 1px solid #333;
                      border-radius: 4px; background: #1a1a2e; color: #e0e0e0;
                      font-size: 0.9em; }
  .search-bar .filters { display: inline-flex; gap: 8px; margin-left: 15px; }
  .search-bar .filter-btn { padding: 6px 12px; border: 1px solid #333; border-radius: 4px;
                            background: #1a1a2e; color: #999; cursor: pointer; font-size: 0.85em; }
  .search-bar .filter-btn:hover, .search-bar .filter-btn.active { color: #e94560; border-color: #e94560; }
  table { border-collapse: collapse; width: 100%; }
  th { background: #16213e; color: #e94560; padding: 8px; text-align: left;
       font-size: 0.85em; border-bottom: 2px solid #0f3460; }
  td { padding: 8px; border-bottom: 1px solid #222; font-size: 0.9em; }
  tr:hover { background: #1a1a3e; }
  .disclaimer { padding: 20px 30px; color: #666; font-size: 0.8em; border-top: 1px solid #222; }
</style>
</head>
<body>
<div class="header">
  <h1>NBA Player Prop Analysis</h1>
  <div class="meta">', date_str, ' | Generated ', gen_time, '</div>
</div>
<div class="summary-bar">
  <div>Games: <span class="stat">', n_games, '</span></div>
  <div>Props Analyzed: <span class="stat">', n_props, '</span></div>
  <div>Positive EV: <span class="stat">', n_pos_ev, '</span></div>
</div>
<div class="tabs">
  <div class="tab active" onclick="showTab(\'games\')">Game Summary</div>
  <div class="tab" onclick="showTab(\'props\')">All Props</div>
  <div class="tab" onclick="showTab(\'recs\')">Recommendations</div>
</div>
<div class="search-bar">
  <input type="text" id="searchInput" placeholder="Search player or team..." oninput="filterTable()">
  <span class="filters">
    <span class="filter-btn" onclick="toggleFilter(this, \'+ev\')">+EV Only</span>
    <span class="filter-btn" onclick="toggleFilter(this, \'pts\')">PTS</span>
    <span class="filter-btn" onclick="toggleFilter(this, \'reb\')">REB</span>
    <span class="filter-btn" onclick="toggleFilter(this, \'ast\')">AST</span>
    <span class="filter-btn" onclick="toggleFilter(this, \'pra\')">PRA</span>
  </span>
</div>
<div id="games" class="tab-content active">', game_html, '</div>
<div id="props" class="tab-content">', full_html, '</div>
<div id="recs" class="tab-content">', rec_html, '</div>
<div class="disclaimer">
  <p>This analysis is for research purposes only. Betting involves risk.
  Model uses ', shrink_str, ' shrinkage toward market, 1/', kelly_str, ' Kelly criterion, max ', stake_str, ' stake per prop.
  Always gamble responsibly.</p>
</div>
<script>
function showTab(id) {
  document.querySelectorAll(".tab-content").forEach(function(el) { el.classList.remove("active"); });
  document.querySelectorAll(".tab").forEach(function(el) { el.classList.remove("active"); });
  document.getElementById(id).classList.add("active");
  var tabs = document.querySelectorAll(".tab");
  var names = ["games","props","recs"];
  for (var i = 0; i < names.length; i++) { if (names[i] === id) tabs[i].classList.add("active"); }
}
function filterTable() {
  var q = document.getElementById("searchInput").value.toLowerCase();
  var rows = document.querySelectorAll("#props table tr, #recs table tr");
  rows.forEach(function(r) {
    if (r.querySelector("th")) return;
    r.style.display = r.textContent.toLowerCase().indexOf(q) >= 0 ? "" : "none";
  });
}
function toggleFilter(btn, type) {
  btn.classList.toggle("active");
}
</script>
</body>
</html>')
}
