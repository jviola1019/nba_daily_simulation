## Check snapshot deep structure
f <- "data/snapshots/simulation_results_2026-01-10.rds"
obj <- readRDS(f)
## Look at first game
g1 <- obj[[1]]
cat("First game names:", paste(names(g1), collapse = ", "), "\n\n")
for (nm in names(g1)) {
  x <- g1[[nm]]
  cat(nm, ": class=", class(x)[1])
  if (is.data.frame(x)) {
    cat(", rows=", nrow(x))
    cat(", cols=", paste(head(names(x), 15), collapse = ","))
    if ("source" %in% names(x)) cat("\n  sources=", paste(unique(x$source), collapse = ","))
  } else if (is.character(x) || is.numeric(x) || is.logical(x)) {
    cat(", value=", head(x, 3))
  }
  cat("\n")
}
