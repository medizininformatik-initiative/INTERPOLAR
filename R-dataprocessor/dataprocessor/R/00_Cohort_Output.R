# Publish the completed sources together, with manifest paths relative to each source.
archiveCohortManualOutput <- function(module_dirs, sources, output_context) {
  member_directory <- file.path("reports", "cohort_description")
  cohort_dir <- file.path(module_dirs$global_dir, member_directory)
  local_dir <- file.path(module_dirs$local_dir, member_directory)
  source_dirs <- file.path(cohort_dir, sources)
  for (source in sources) {
    metrics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", source, "cohort_run_metrics.csv")
    if (!file.exists(metrics) || !identical(data.table::fread(metrics, select = "status")$status, "completed")) {
      stop("Cannot archive an incomplete cohort source: ", source, call. = FALSE)
    }
  }

  renderer <- new.env(parent = baseenv())
  sys.source(system.file("extdata", "render-cohort-html.R", package = "dataprocessor", mustWork = TRUE), renderer)
  cohort <- renderer$readCohortTables(source_dirs)
  members <- cohort$members
  hashes <- vapply(members, function(path) digest::digest(file = path, algo = "sha256"), character(1))
  checksum_path <- file.path(cohort_dir, "SHA256SUMS")
  writeLines(paste(hashes, substring(members, nchar(cohort_dir) + 2L), sep = "  "), checksum_path)

  name <- "Cohort_Description"
  dir.create(local_dir, recursive = TRUE, showWarnings = FALSE)
  html_file <- paste0(name, "_", output_context, ".html")
  html_path <- file.path(local_dir, html_file)
  if (file.exists(html_path)) stop("Cohort HTML filename collision: ", html_path, call. = FALSE)
  temporary_html <- tempfile(".cohort-", tmpdir = local_dir)
  on.exit(unlink(temporary_html), add = TRUE)
  renderer$writeCohortHTML(cohort$views, output_context, temporary_html)

  archiveManualOutputs(
    c(members, checksum_path), module_dirs, name, output_context, member_directory,
    keep_files = TRUE
  )
  if (!file.rename(temporary_html, html_path)) {
    stop("Could not publish the local cohort HTML: ", html_path, call. = FALSE)
  }
  obsolete_hint <- file.path(cohort_dir, "Kohortenbeschreibung.txt")
  loose_files <- c(members, checksum_path, obsolete_hint[file.exists(obsolete_hint)])
  if (!all(file.remove(loose_files))) {
    stop("Could not remove the loose cohort output files.", call. = FALSE)
  }

  # Only descend into real directories of the current run.
  removeEmptyChildren <- function(directory) {
    for (child in list.dirs(directory, full.names = TRUE, recursive = FALSE)) {
      if (!identical(Sys.readlink(child), "")) next
      removeEmptyChildren(child)
      if (
        !length(list.files(child, all.files = TRUE, no.. = TRUE)) &&
        unlink(child, recursive = TRUE) != 0L
      ) {
        stop("Could not remove empty cohort output directory: ", child, call. = FALSE)
      }
    }
  }
  removeEmptyChildren(module_dirs$global_dir)
  invisible(html_path)
}
