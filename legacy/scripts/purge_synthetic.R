## Purge ALL synthetic data from cache and snapshots
## Only keep files sourced from real API/scraping data

cache_dir <- "data/cache"
files <- list.files(cache_dir, pattern = "prop_lines_.*\\.rds$", full.names = TRUE)
cat("Scanning", length(files), "cache files...\n")

removed <- 0L
kept <- 0L

for (f in sort(files)) {
  df <- tryCatch(readRDS(f), error = function(e) NULL)
  if (is.null(df) || !is.data.frame(df)) next
  dt <- sub(".*prop_lines_(\\d{4}-\\d{2}-\\d{2})\\.rds$", "\\1", basename(f))

  sources <- if ("source" %in% names(df)) unique(tolower(trimws(df$source))) else character()
  bookmakers <- if ("bookmaker" %in% names(df)) unique(tolower(trimws(df$bookmaker))) else character()

  is_synth <- any(sources %in% c("synthetic_historical", "synthetic", "snapshot_archive")) ||
              any(bookmakers %in% c("synthetic"))

  if (is_synth) {
    file.remove(f)
    removed <- removed + 1L
    cat("  REMOVED:", basename(f), "(sources:", paste(sources, collapse = ","),
        " bookmakers:", paste(bookmakers, collapse = ","), ")\n")
  } else {
    kept <- kept + 1L
    cat("  KEPT:   ", basename(f), "(sources:", paste(sources, collapse = ","),
        " bookmakers:", paste(bookmakers, collapse = ","), ")\n")
  }
}

## Also purge synthetic snapshots
snap_dir <- "data/snapshots"
if (dir.exists(snap_dir)) {
  snap_files <- list.files(snap_dir, pattern = "\\.rds$", full.names = TRUE)
  synth_snaps <- 0L
  for (sf in snap_files) {
    snap <- tryCatch(readRDS(sf), error = function(e) NULL)
    if (is.null(snap)) next
    ## Check if snapshot contains synthetic source markers
    has_synth <- FALSE
    if (is.data.frame(snap) && "source" %in% names(snap)) {
      has_synth <- any(tolower(trimws(snap$source)) %in% c("synthetic_historical", "synthetic", "snapshot_archive"))
    } else if (is.list(snap)) {
      for (nm in names(snap)) {
        sub <- snap[[nm]]
        if (is.data.frame(sub) && "source" %in% names(sub)) {
          if (any(tolower(trimws(sub$source)) %in% c("synthetic_historical", "synthetic", "snapshot_archive"))) {
            has_synth <- TRUE
            break
          }
        }
      }
    }
    if (has_synth) {
      file.remove(sf)
      synth_snaps <- synth_snaps + 1L
      cat("  REMOVED snapshot:", basename(sf), "\n")
    }
  }
  cat("Removed", synth_snaps, "synthetic snapshots\n")
}

## Purge synthetic-trained calibration models
cal_dir <- "calibration/calibration_models/gating"
if (dir.exists(cal_dir)) {
  cal_files <- list.files(cal_dir, full.names = TRUE)
  for (cf in cal_files) {
    file.remove(cf)
    cat("  REMOVED calibration model:", basename(cf), "\n")
  }
  cat("Purged all gating calibration models (will retrain on real data)\n")
}

## Purge backtests that contain synthetic data
bt_dir <- "data/backtests"
if (dir.exists(bt_dir)) {
  bt_files <- list.files(bt_dir, pattern = "\\.csv$", full.names = TRUE)
  for (bf in bt_files) {
    df <- tryCatch(read.csv(bf, stringsAsFactors = FALSE, nrows = 100), error = function(e) NULL)
    if (!is.null(df) && "source" %in% names(df)) {
      if (any(tolower(trimws(df$source)) %in% c("synthetic_historical", "synthetic"))) {
        file.remove(bf)
        cat("  REMOVED backtest:", basename(bf), "\n")
      }
    }
  }
}

cat("\n=== PURGE COMPLETE ===\n")
cat("Removed:", removed, "synthetic cache files\n")
cat("Kept:", kept, "real cache files\n")
remaining <- list.files(cache_dir, pattern = "prop_lines_.*\\.rds$")
cat("Remaining cache files:", length(remaining), "\n")
