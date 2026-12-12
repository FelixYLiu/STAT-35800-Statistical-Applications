options(stringsAsFactors = FALSE, timeout = 180, scipen = 6)
find_project_root <- function(start = getwd()) {
  path <- normalizePath(start, winslash = "/", mustWork = TRUE)
  for (i in 1:5) {
    if (file.exists(file.path(path, "code", "00_setup.R"))) return(path)
    path <- dirname(path)
  }
  stop("Cannot locate the county-election project root.")
}
project_root <- find_project_root()
r_minor <- paste(R.version$major, strsplit(R.version$minor, "[.]")[[1]][1], sep = ".")
.libPaths(c(file.path(Sys.getenv("LOCALAPPDATA"), "R", "win-library", r_minor),
            file.path(Sys.getenv("USERPROFILE"), "AppData", "Local", "R", "win-library", r_minor),
            .libPaths()))
required <- c("data.table", "jsonlite", "readxl", "dplyr", "tidyr", "ggplot2",
              "lme4", "knitr", "rmarkdown", "kableExtra", "digest")
missing <- required[!vapply(required, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing)) stop("Install the required R packages: ", paste(missing, collapse = ", "))
library(data.table)
setDTthreads(2L)
for (directory in c("data/processed", "output", "output/audit", "output/models", "output/logs")) {
  dir.create(file.path(project_root, directory), recursive = TRUE, showWarnings = FALSE)
}
study_years <- c(2012L, 2016L, 2020L, 2024L)
acs_years <- c(2010L, 2014L, 2018L, 2022L)
unemployment_years <- c(2011L, 2015L, 2019L, 2023L)
check <- function(ok, message) if (!isTRUE(ok)) stop(message, call. = FALSE)
`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x
write_audit <- function(x, name) fwrite(x, file.path(project_root, "output/audit", paste0(name, ".csv")), na = "")
set.seed(35800)
