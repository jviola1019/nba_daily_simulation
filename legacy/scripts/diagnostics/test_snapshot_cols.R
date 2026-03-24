## Inspect snapshot column names and team markets
snap <- readRDS("output/latest_snapshot.rds")

## Check all top-level elements
for (nm in names(snap)) {
  el <- snap[[nm]]
  if (is.data.frame(el)) {
    cat(sprintf("$%s: data.frame %d rows, cols: %s\n", nm, nrow(el), paste(names(el), collapse=", ")))
  } else if (is.list(el)) {
    cat(sprintf("$%s: list with names: %s\n", nm, paste(names(el), collapse=", ")))
    for (sub in names(el)) {
      s <- el[[sub]]
      if (is.data.frame(s)) {
        cat(sprintf("  $%s$%s: data.frame %d rows, cols: %s\n", nm, sub, nrow(s), paste(names(s), collapse=", ")))
      } else {
        cat(sprintf("  $%s$%s: %s\n", nm, sub, class(s)[1]))
      }
    }
  } else {
    cat(sprintf("$%s: %s\n", nm, class(el)[1]))
  }
}

## Props columns
pp <- snap$props
if (is.list(pp) && !is.data.frame(pp)) pp <- pp$rows
if (is.data.frame(pp)) {
  cat("\n=== All prop columns ===\n")
  cat(paste(names(pp), collapse="\n"), "\n")

  ## Check for sim values
  pts <- pp[pp$stat_type == "points", ]
  if (nrow(pts) > 0) {
    cat("\n=== Points prop sample (first row all values) ===\n")
    for (col in names(pts)) {
      cat(sprintf("  %s = %s\n", col, as.character(pts[[col]][1])))
    }
  }
}

## Team markets
cat("\n=== Team markets structure ===\n")
cat("snap$teams type:", class(snap$teams)[1], "\n")
if (is.list(snap$teams) && !is.null(snap$teams)) {
  for (nm in names(snap$teams)) {
    cat(sprintf("  $teams$%s: %s\n", nm, class(snap$teams[[nm]])[1]))
    if (is.data.frame(snap$teams[[nm]])) {
      cat(sprintf("    %d rows, cols: %s\n", nrow(snap$teams[[nm]]), paste(names(snap$teams[[nm]]), collapse=", ")))
      if (nrow(snap$teams[[nm]]) > 0) print(head(snap$teams[[nm]], 3))
    }
  }
}
