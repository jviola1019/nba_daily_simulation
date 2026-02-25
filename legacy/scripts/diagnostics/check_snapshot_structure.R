## Check snapshot structure
f <- "data/snapshots/simulation_results_2026-01-10.rds"
obj <- readRDS(f)
cat("Class:", class(obj), "\n")
if (is.list(obj) && !is.data.frame(obj)) {
  cat("List names:", paste(names(obj), collapse = ", "), "\n\n")
  for (nm in names(obj)) {
    x <- obj[[nm]]
    cat(nm, ": class=", class(x)[1])
    if (is.data.frame(x)) {
      cat(", rows=", nrow(x), ", cols=", paste(head(names(x), 10), collapse = ","))
      if ("source" %in% names(x)) cat(", sources=", paste(unique(x$source), collapse = ","))
    }
    cat("\n")
  }
} else if (is.data.frame(obj)) {
  cat("Rows:", nrow(obj), "\n")
  cat("Cols:", paste(names(obj), collapse = ", "), "\n")
  if ("source" %in% names(obj)) cat("Sources:", paste(unique(obj$source), collapse = ", "), "\n")
}
