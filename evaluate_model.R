#!/usr/bin/env Rscript

# Thin repo-root wrapper so mandatory commands can call:
# Rscript evaluate_model.R --start=... --end=... --domain=...
source(file.path("scripts", "evaluate_model.R"))
