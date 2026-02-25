## Debug why retraining produces no calibration models
options(nba_sim.show_config = FALSE)
source("config.R")

## Load backtest data
bt_file <- "backtest/results/walk_forward_2026-01-04_2026-02-22.csv"
df <- read.csv(bt_file, stringsAsFactors = FALSE)
cat("Backtest rows:", nrow(df), "\n")
cat("Columns:", paste(names(df), collapse = ", "), "\n\n")

## Check key columns
for (col in c("source", "sim_prob_over", "actual_over", "stat_type", "game_date")) {
  if (col %in% names(df)) {
    cat(col, ":\n")
    if (is.character(df[[col]]) || is.factor(df[[col]])) {
      print(table(df[[col]], useNA = "always"))
    } else {
      cat("  range:", range(df[[col]], na.rm = TRUE), "\n")
      cat("  NAs:", sum(is.na(df[[col]])), "\n")
    }
    cat("\n")
  } else {
    cat(col, ": NOT PRESENT\n\n")
  }
}

## Check resolved rows
if ("actual_over" %in% names(df)) {
  resolved <- df[!is.na(df$actual_over), ]
  cat("Resolved rows:", nrow(resolved), "\n")
  cat("Resolved date range:", min(resolved$game_date), "to", max(resolved$game_date), "\n\n")

  ## Check if sim_prob_over has actual predictions
  if ("sim_prob_over" %in% names(resolved)) {
    cat("sim_prob_over range:", range(resolved$sim_prob_over, na.rm = TRUE), "\n")
    cat("sim_prob_over NAs:", sum(is.na(resolved$sim_prob_over)), "\n\n")
  }
}

## Try source filtering
exclude_src <- c("synthetic_historical", "synthetic", "snapshot_archive")
if ("source" %in% names(df)) {
  src_col <- tolower(trimws(as.character(df$source)))
  keep_mask <- is.na(src_col) | !(src_col %in% exclude_src)
  filtered <- df[keep_mask, , drop = FALSE]
  cat("After source exclusion:", nrow(filtered), "rows (removed", nrow(df) - nrow(filtered), ")\n")

  ## Check resolved in filtered
  if ("actual_over" %in% names(filtered)) {
    filt_resolved <- filtered[!is.na(filtered$actual_over), ]
    cat("Filtered resolved:", nrow(filt_resolved), "\n\n")
  }
}

## Try the actual calibration fit
cat("=== Attempting calibration fit ===\n")
for (f in list.files("R", full.names = TRUE, pattern = "\\.R$")) {
  tryCatch(source(f, local = TRUE), error = function(e) NULL)
}
for (f in list.files("R/providers", full.names = TRUE, pattern = "\\.R$")) {
  tryCatch(source(f, local = TRUE), error = function(e) NULL)
}

## Check if fit function exists
if (exists("fit_gating_calibration_models", mode = "function")) {
  cat("fit_gating_calibration_models exists\n")

  ## Try fitting with the backtest data
  result <- tryCatch({
    fit_gating_calibration_models(bt_file)
  }, error = function(e) {
    cat("ERROR:", conditionMessage(e), "\n")
    NULL
  })

  if (!is.null(result)) {
    cat("Result:", str(result), "\n")
  }
} else {
  cat("fit_gating_calibration_models NOT found\n")
}
