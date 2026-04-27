#!/usr/bin/env Rscript

`%||%` <- function(x, y) if (!is.null(x) && length(x) > 0L) x else y

scripts <- c(
  "scripts/audit_clv.R",
  "scripts/audit_sgp_performance.R",
  "scripts/audit_late_news_effectiveness.R",
  "scripts/audit_referee_prior_calibration.R",
  "scripts/audit_blowout_discount_fit.R"
)

dir.create(file.path("docs", "audits"), recursive = TRUE, showWarnings = FALSE)
audit_path <- file.path("docs", "audits", "AUDIT_SPRINT16_EDGE_ENGINE.md")
status <- lapply(scripts, function(s) {
  code <- system2("Rscript", s, stdout = TRUE, stderr = TRUE)
  list(script = s, output = code, status = attr(code, "status") %||% 0L)
})
prefix <- if (file.exists(audit_path)) {
  readLines(audit_path, warn = FALSE)
} else {
  c("# Sprint 16 - Edge Engine Audit", "")
}
lines <- c(
  prefix,
  "",
  sprintf("## Audit Driver Run - %s", format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
  "",
  "## Audit Drivers",
  "",
  "| script | status |",
  "|---|---:|"
)
for (x in status) {
  lines <- c(lines, sprintf("| `%s` | %d |", x$script, as.integer(x$status %||% 0L)))
}
lines <- c(lines, "", "## Statistical Gate Requirements", "",
           "- Promotion p-values must reference BH-adjusted columns.",
           "- Block bootstrap CIs are gate-primary; IID CIs are diagnostic.",
           "- CLV is the primary promotion metric; ROI is secondary.")
writeLines(lines, audit_path)
if (any(vapply(status, function(x) as.integer(x$status %||% 0L) != 0L, logical(1)))) {
  quit(status = 1L)
}
cat("[run_sprint16_audit] DONE\n")
