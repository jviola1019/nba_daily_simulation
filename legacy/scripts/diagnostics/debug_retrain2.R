## Debug why retraining produces no calibration models — step 2
options(nba_sim.show_config = FALSE)

bt <- read.csv("backtest/results/walk_forward_2026-01-04_2026-02-22.csv", stringsAsFactors = FALSE)
cat("Total rows:", nrow(bt), "\n\n")

## Check which pred column would be picked
pred_cols <- c("blended_prob_over", "prob_over_recal", "prob_over_cal", "prob_over")
for (pc in pred_cols) {
  if (pc %in% names(bt)) {
    n_valid <- sum(!is.na(bt[[pc]]))
    cat("Column", pc, ": present,", n_valid, "/", nrow(bt), "non-NA\n")
    if (n_valid > 0) cat("  Range:", range(bt[[pc]], na.rm = TRUE), "\n")
  } else {
    cat("Column", pc, ": MISSING\n")
  }
}

## The first available pred_col
.pick_first <- function(df, cols) {
  for (c in cols) { if (c %in% names(df) && sum(!is.na(df[[c]])) > 0) return(c) }
  NA_character_
}
pred_col <- .pick_first(bt, pred_cols)
cat("\nSelected pred_col:", pred_col, "\n\n")

## Build pred_df exactly as run_day.R does
stat_col <- .pick_first(bt, c("stat", "stat_type"))
date_col <- .pick_first(bt, c("game_date", "date"))
cat("stat_col:", stat_col, " date_col:", date_col, "\n")

pred_df <- data.frame(
  game_date = as.Date(bt[[date_col]]),
  stat_type = tolower(as.character(bt[[stat_col]])),
  pred = suppressWarnings(as.numeric(bt[[pred_col]])),
  actual = suppressWarnings(as.numeric(bt$actual_over)),
  stringsAsFactors = FALSE
)
source_col <- .pick_first(bt, c("source", "prop_source", "line_source"))
if (!is.na(source_col)) {
  pred_df$source <- tolower(trimws(as.character(bt[[source_col]])))
}

cat("pred_df before filter:", nrow(pred_df), "\n")

## Row 486 filter
pred_df <- pred_df[!is.na(pred_df$game_date) & !is.na(pred_df$pred) &
                   !is.na(pred_df$actual) & pred_df$actual %in% c(0, 1) &
                   !is.na(pred_df$stat_type) & nzchar(pred_df$stat_type), , drop = FALSE]
cat("pred_df after NA filter:", nrow(pred_df), "\n")

## Source distribution after NA filter
if ("source" %in% names(pred_df)) {
  cat("\nSource distribution after NA filter:\n")
  print(table(pred_df$source, useNA = "always"))
}

## Source exclusion
exclude_src <- c("synthetic_historical", "synthetic", "snapshot_archive")
if ("source" %in% names(pred_df)) {
  src_col <- tolower(trimws(as.character(pred_df$source)))
  keep_mask <- is.na(src_col) | !(src_col %in% exclude_src)
  cat("\nRows to keep:", sum(keep_mask), " rows to exclude:", sum(!keep_mask), "\n")
  pred_df <- pred_df[keep_mask, , drop = FALSE]
}
cat("pred_df after source exclusion:", nrow(pred_df), "\n")

## Check stat distribution
cat("\nStat distribution in final pred_df:\n")
print(table(pred_df$stat_type))

## Check per-stat sample sizes
for (st in unique(pred_df$stat_type)) {
  sub <- pred_df[pred_df$stat_type == st, ]
  cat(sprintf("\n%s: %d rows, actual: %d ones / %d zeros, pred range: [%.3f, %.3f]\n",
              st, nrow(sub), sum(sub$actual == 1), sum(sub$actual == 0),
              min(sub$pred), max(sub$pred)))
}
