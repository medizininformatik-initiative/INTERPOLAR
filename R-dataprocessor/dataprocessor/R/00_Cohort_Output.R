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

  views <- list()
  members <- character()
  for (directory in source_dirs) {
    manifest_path <- file.path(directory, "cohort_manifest.csv")
    manifest <- data.table::fread(manifest_path, colClasses = "character")
    if (
      !nrow(manifest) || anyNA(manifest$file) || anyDuplicated(manifest$file) ||
      any(basename(manifest$file) != manifest$file | !endsWith(manifest$file, ".csv"))
    ) {
      stop("Invalid cohort manifest: ", manifest_path, call. = FALSE)
    }
    tables <- file.path(directory, manifest$file)
    members <- c(members, manifest_path, tables, file.path(directory, "cohort_quality.csv"))
    for (index in seq_len(nrow(manifest))) {
      table <- data.table::fread(tables[index], colClasses = "character", na.strings = NULL)
      rows <- jsonlite::toJSON(as.matrix(table), na = "null")
      views[[length(views) + 1L]] <- list(
        selection = as.list(manifest[index, .(source, ward, phase, fas, title, period, ward_description)]),
        headers = names(table),
        rows = base64enc::base64encode(memCompress(charToRaw(enc2utf8(rows)), type = "gzip"))
      )
    }
  }
  hashes <- vapply(members, function(path) digest::digest(file = path, algo = "sha256"), character(1))
  checksum_path <- file.path(cohort_dir, "SHA256SUMS")
  writeLines(paste(hashes, substring(members, nchar(cohort_dir) + 2L), sep = "  "), checksum_path)

  name <- paste0("Cohort_Description_", if (length(sources) > 1L) "both" else sources)
  dir.create(local_dir, recursive = TRUE, showWarnings = FALSE)
  html_file <- paste0(name, "_", output_context, ".html")
  html_path <- file.path(local_dir, html_file)
  if (file.exists(html_path)) stop("Cohort HTML filename collision: ", html_path, call. = FALSE)
  template <- system.file("extdata", "cohort-description.html", package = "dataprocessor", mustWork = TRUE)
  html <- readLines(template, encoding = "UTF-8")
  # Escape markup inside the JSON script element, including any closing script tag.
  data <- jsonlite::toJSON(list(run = output_context, views = views), auto_unbox = TRUE)
  data <- gsub("<", "\\\\u003c", data)
  html[html == "__COHORT_DATA__"] <- data
  temporary_html <- tempfile(".cohort-", tmpdir = local_dir)
  on.exit(unlink(temporary_html), add = TRUE)
  writeLines(enc2utf8(html), temporary_html, useBytes = TRUE)

  archiveManualOutputs(
    c(members, checksum_path), module_dirs, name, output_context, member_directory,
    keep_files = TRUE
  )
  if (!file.rename(temporary_html, html_path)) {
    stop("Could not publish the local cohort HTML: ", html_path, call. = FALSE)
  }
  writeLines(
    paste("Lokale HTML-Ansicht im DIZ unter", file.path("outputLocal", "dataprocessor", member_directory, html_file)),
    file.path(cohort_dir, "Kohortenbeschreibung.txt")
  )
  invisible(html_path)
}
