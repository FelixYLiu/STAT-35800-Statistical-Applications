# Run from any working directory. Use --offline after inputs have been downloaded.
args <- commandArgs(trailingOnly = TRUE)
script_arg <- grep("^--file=", commandArgs(), value = TRUE)
root <- if (length(script_arg)) dirname(dirname(normalizePath(sub("^--file=", "", script_arg[1]), winslash = "/"))) else getwd()
setwd(root)
source("code/00_setup.R")
if (!"--offline" %in% args) {
  candidates <- c(Sys.getenv("STAT35800_PYTHON"),
    file.path(Sys.getenv("LOCALAPPDATA"), "Programs", "Python", "Python313", "python.exe"),
    file.path(Sys.getenv("LOCALAPPDATA"), "Programs", "Python", "Python312", "python.exe"),
    "C:/Program Files/WindowsApps/OpenAI.CodexPrimaryRuntime.v26-1112-737-0_26.1112.737.0_x64__3k8sg7r9htsxt/dependencies/python/python.exe")
  candidates <- candidates[nzchar(candidates) & file.exists(candidates)]
  if (!length(candidates)) stop("Set STAT35800_PYTHON to a Python 3 executable, or download the cached inputs first and use --offline.")
  status <- system2(candidates[1], c(shQuote("code/01_download_data.py"), "--workers", "2"))
  if (status != 0) stop("Source download did not complete; see its error messages and rerun to resume.")
}
source("code/03_source_inventory.R")
source("code/02_prepare_data.R")
if ("--prepare-only" %in% args) quit(save = "no", status = 0)
if (!rmarkdown::pandoc_available()) {
  possible <- c("C:/Program Files/RStudio/resources/app/bin/quarto/bin/tools",
                file.path(Sys.getenv("LOCALAPPDATA"), "Pandoc"))
  possible <- possible[file.exists(file.path(possible, "pandoc.exe"))]
  if (length(possible)) Sys.setenv(RSTUDIO_PANDOC = possible[1])
}
check(rmarkdown::pandoc_available(), "Pandoc is required to render the report.")
formats <- if ("--html-only" %in% args) "html_document" else c("pdf_document", "html_document")
for (format in formats) {
  rendered <- rmarkdown::render("code/analysis.Rmd", output_format = format,
                                envir = new.env(parent = globalenv()), clean = TRUE)
  destination <- file.path(project_root, "output", basename(rendered))
  check(file.copy(rendered, destination, overwrite = TRUE), "Could not copy the rendered report to output.")
  # Only remove the generated duplicate beside the Rmd after a successful copy.
  check(normalizePath(dirname(rendered), winslash = "/") == file.path(project_root, "code"),
        "Unexpected generated report location.")
  unlink(rendered)
}
cat("Report outputs are in", normalizePath("output", winslash = "/"), "\n")
