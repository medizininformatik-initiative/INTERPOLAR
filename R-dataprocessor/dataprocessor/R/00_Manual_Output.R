manualRunTime <- function() {
  seconds <- suppressWarnings(as.numeric(Sys.getenv("INTERPOLAR_DATAPROCESSOR_RUN_TIME")))
  if (is.finite(seconds)) as.POSIXct(seconds, origin = "1970-01-01", tz = "UTC") else Sys.time()
}

#' Read provenance for a manual analysis run
#'
#' Uses the running toolchain version, rather than the source database version.
#' Snapshot names follow ip-snapshot.sh's activated database-name convention.
getManualOutputContext <- function() {
  metadata <- etlutils::dbGetReadOnlyQuery(
    paste0(
      "SELECT current_database() AS database_name, ",
      "(SELECT parameter_value FROM v_db_parameter ",
      "WHERE parameter_name = 'database_content_type') AS database_content_type"
    ),
    lock_id = NULL
  )
  buildManualOutputContext(
    database_name = metadata$database_name[[1]],
    database_content_type = metadata$database_content_type[[1]],
    release_version = etlutils::getReleaseVersion(),
    run_time = manualRunTime()
  )
}

#' Build a common filename context for one or more data sources
buildManualOutputContext <- function(database_name, database_content_type, release_version, run_time,
                                     timezone = etlutils::GLOBAL_TIMEZONE) {
  if (!grepl("^[[:alnum:]][[:alnum:].+-]*$", release_version)) {
    stop("Invalid toolchain release version for output naming.", call. = FALSE)
  }
  live <- database_content_type %in% "live" |
    ((is.na(database_content_type) | !nzchar(database_content_type)) & database_name == "cds_hub_db")
  snapshot_names <- sub("^ip_", "", database_name)
  snapshot_names[live] <- "live"
  if (anyNA(snapshot_names) || any(!grepl("^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$", snapshot_names))) {
    stop("Database name cannot be used in a manual output filename.", call. = FALSE)
  }
  paste(
    format(run_time, "%Y-%m-%d_%H-%M-%S", tz = timezone),
    paste0("toolchain-", release_version),
    paste(snapshot_names, collapse = "_"),
    sep = "_"
  )
}

#' Record report files without reading potentially large exports
#'
#' Logs, caches and performance measurements are not release reports. The existing
#' writers place reports in reports/tables and WP8's local mapping in data.
getManualOutputFiles <- function(module_dirs) {
  output_dirs <- as.vector(outer(
    c(module_dirs$global_dir, module_dirs$local_dir),
    c("reports", "tables", "data"), file.path
  ))
  files <- unlist(lapply(output_dirs, list.files,
    pattern = "\\.(xlsx|html|csv|zip)$", full.names = TRUE, recursive = TRUE
  ), use.names = FALSE)
  file.info(files)[, c("size", "mtime", "ctime"), drop = FALSE]
}

#' Find reports produced by the current manual analysis
getChangedManualOutputFiles <- function(previous_outputs, module_dirs) {
  current_outputs <- getManualOutputFiles(module_dirs)
  changed <- vapply(rownames(current_outputs), function(path) {
    !path %in% rownames(previous_outputs) ||
      !identical(current_outputs[path, ], previous_outputs[path, ])
  }, logical(1))
  rownames(current_outputs)[changed]
}

# The archive carries the full run context. Loose report names only need its source suffix.
manualOutputSource <- function(output_context) {
  sub("^[0-9-]+_[0-9-]+Z?_toolchain-[^_]+_", "", output_context)
}

nameManualOutputs <- function(previous_outputs, module_dirs, output_context) {
  paths <- getChangedManualOutputFiles(previous_outputs, module_dirs)
  if (!length(paths)) {
    return(invisible(character()))
  }
  extensions <- tools::file_ext(paths)
  destinations <- file.path(dirname(paths), paste0(
    tools::file_path_sans_ext(basename(paths)), "_", manualOutputSource(output_context), ".", extensions
  ))
  # Check the entire batch first: never silently overwrite an earlier run.
  if (any(file.exists(destinations)) || anyDuplicated(destinations)) {
    stop("Manual output filename collision; reports retain their original names.", call. = FALSE)
  }
  for (index in seq_along(paths)) {
    if (!file.rename(paths[[index]], destinations[[index]])) {
      stop("Could not name manual output: ", paths[[index]], call. = FALSE)
    }
    message("Manual output: ", destinations[[index]])
  }
  invisible(destinations)
}

#' Bundle each audience's reports
archiveManualOutputs <- function(paths, module_dirs, submodule_name, output_context, member_directory = NULL,
                                 keep_files = FALSE, descriptions = character()) {
  if (!length(paths)) {
    return(invisible(NULL))
  }
  paths <- normalizePath(paths, mustWork = TRUE)
  summary <- manualRunSummary(submodule_name)
  for (target in c("global", "local")) {
    output_dir <- module_dirs[[paste0(target, "_dir")]]
    if (!dir.exists(output_dir)) {
      next
    }
    output_dir <- normalizePath(output_dir, mustWork = TRUE)
    member_root <- if (is.null(member_directory)) output_dir else file.path(output_dir, member_directory)
    prefix <- paste0(member_root, "/")
    members <- substring(paths[startsWith(paths, prefix)], nchar(prefix) + 1L)
    if (!length(members)) {
      next
    }
    report_dir <- if (target == "global") output_dir else file.path(output_dir, "reports")
    dir.create(report_dir, recursive = TRUE, showWarnings = FALSE)
    destination <- file.path(report_dir, paste0(submodule_name, "_", output_context, ".zip"))
    writeCheckedManualZip(
      destination, member_root, members,
      flatten = is.null(member_directory),
      summary = summary, audience = target, descriptions = descriptions
    )
    # ZIP has passed its integrity test and is in place before removing the inputs.
    if (!keep_files && !all(file.remove(file.path(member_root, members)))) {
      stop("Could not remove all files included in ", destination, call. = FALSE)
    }
    message("Manual output archive: ", destination)
  }
  invisible(NULL)
}

# Publish a local view and a checked archive of the submodule's CSV files.
publishManualCsvOutput <- function(module_dirs, name, output_context, member_directory,
                                   members, render_html = NULL, obsolete_files = character(),
                                   descriptions = character()) {
  html_path <- NULL
  if (!is.null(render_html)) {
    local_dir <- file.path(module_dirs$local_dir, member_directory)
    dir.create(local_dir, recursive = TRUE, showWarnings = FALSE)
    html_file <- paste0(name, "_", output_context, ".html")
    html_path <- file.path(local_dir, html_file)
    if (file.exists(html_path)) stop("Manual HTML filename collision: ", html_path, call. = FALSE)
    temporary_html <- tempfile(".manual-", tmpdir = local_dir)
    on.exit(unlink(temporary_html), add = TRUE)
    measureManualPhase("render", render_html(temporary_html))
  }

  archiveManualOutputs(
    members, module_dirs, name, output_context, member_directory,
    keep_files = TRUE, descriptions = descriptions
  )
  if (!is.null(html_path) && !file.rename(temporary_html, html_path)) {
    stop("Could not publish the local manual HTML: ", html_path, call. = FALSE)
  }
  loose_files <- c(members, obsolete_files[file.exists(obsolete_files)])
  if (!all(file.remove(loose_files))) {
    stop("Could not remove the loose manual output files.", call. = FALSE)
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
        stop("Could not remove empty manual output directory: ", child, call. = FALSE)
      }
    }
  }
  removeEmptyChildren(module_dirs$global_dir)
  invisible(html_path)
}

# Only these phase identifiers are accepted for external release.
manualRunPhases <- c("prepare", "analysis", "render")

manualStepsPath <- function() {
  job <- Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_JOB")
  if (!grepl("^[a-z][a-z0-9-]*$", job)) return(NULL)
  file.path("outputLocal", "dataprocessor", ".work", job, "steps.csv")
}

measureManualPhase <- function(phase, code) {
  path <- manualStepsPath()
  if (is.null(path) || !dir.exists(dirname(path))) return(force(code))
  path <- file.path(normalizePath(dirname(path), mustWork = TRUE), basename(path))
  stopifnot(phase %in% manualRunPhases)
  started <- Sys.time()
  status <- "failed"
  on.exit(
    {
      tryCatch(
        data.table::fwrite(
          data.table::data.table(
            phase = phase, start = as.numeric(started),
            end = as.numeric(Sys.time()), status = status
          ),
          path,
          append = file.exists(path)
        ),
        error = function(error) warning("Could not save manual step timing.", call. = FALSE)
      )
    },
    add = TRUE
  )
  result <- force(code)
  status <- "completed"
  result
}

manualRunSummary <- function(name, started = manualAnalysisStart(), status = "completed",
                             exit_code = 0L, error_category = "", steps_path = manualStepsPath()) {
  finished <- Sys.time()
  timestamp <- function(time) {
    stamp <- format(as.POSIXct(time, origin = "1970-01-01"), "%Y-%m-%dT%H:%M:%OS3%z", tz = etlutils::GLOBAL_TIMEZONE)
    sub("([+-][0-9]{2})([0-9]{2})$", "\\1:\\2", stamp)
  }
  total <- data.table::data.table(
    analysis = name, record_type = "run", phase = "", started_at = timestamp(started),
    finished_at = timestamp(finished),
    elapsed_seconds = round(as.numeric(difftime(finished, started, units = "secs")), 3L),
    status = status, exit_code = exit_code, error_category = error_category
  )
  if (is.null(steps_path) || !file.exists(steps_path)) return(total)
  steps <- tryCatch(
    data.table::fread(steps_path, colClasses = c(
      phase = "character", start = "numeric",
      end = "numeric", status = "character"
    )),
    error = function(error) NULL
  )
  if (!all(c("phase", "start", "end", "status") %in% names(steps))) return(total)
  steps <- steps[
    phase %in% manualRunPhases & status %in% c("completed", "failed") &
      is.finite(start) & is.finite(end) & end >= start
  ]
  if (!nrow(steps)) return(total)
  data.table::rbindlist(list(
    steps[, .(
      analysis = name, record_type = "step", phase, started_at = timestamp(start),
      finished_at = timestamp(end), elapsed_seconds = round(end - start, 3L),
      status, exit_code = NA_integer_, error_category = ""
    )],
    total
  ))
}

manualAnalysisStart <- function() {
  seconds <- suppressWarnings(as.numeric(Sys.getenv("INTERPOLAR_DATAPROCESSOR_ANALYSIS_START")))
  if (is.finite(seconds)) as.POSIXct(seconds, origin = "1970-01-01", tz = "UTC") else manualRunTime()
}

writeManualChecksums <- function(paths, member_names, destination) {
  hashes <- vapply(paths, function(path) digest::digest(file = path, algo = "sha256"), character(1))
  writeLines(paste(hashes, member_names, sep = "  "), destination)
}

writeCheckedManualZip <- function(destination, member_root, members, flatten, summary, audience = "global", descriptions = character()) {
  destination <- file.path(normalizePath(dirname(destination), mustWork = TRUE), basename(destination))
  if (file.exists(destination)) {
    stop("Manual archive filename collision: ", destination, call. = FALSE)
  }
  member_root <- normalizePath(member_root, mustWork = TRUE)
  zip_paths <- if (flatten) basename(members) else members
  if (any(grepl("[.]zip$", zip_paths, ignore.case = TRUE))) {
    stop("Manual output must supply individual reports for archiving.", call. = FALSE)
  }
  reserved <- c("README.txt", "run_summary.csv", "SHA256SUMS")
  if (anyDuplicated(tolower(zip_paths)) || any(tolower(zip_paths) %in% tolower(reserved))) {
    stop("Manual archive member filename collision.", call. = FALSE)
  }
  readme_path <- file.path(member_root, "README.txt")
  if (file.exists(readme_path)) stop("Reserved archive member: README.txt", call. = FALSE)
  summary_path <- file.path(member_root, "run_summary.csv")
  checksum_path <- file.path(member_root, "SHA256SUMS")
  if (file.exists(summary_path)) stop("Reserved archive member: run_summary.csv", call. = FALSE)
  if (file.exists(checksum_path)) {
    stop("Reserved archive member: SHA256SUMS", call. = FALSE)
  }
  temporary_zip <- tempfile(".manual-", tmpdir = dirname(destination), fileext = ".zip")
  original_dir <- getwd()
  on.exit(
    {
      setwd(original_dir)
      unlink(c(temporary_zip, readme_path, summary_path, checksum_path))
    },
    add = TRUE
  )
  data.table::fwrite(summary, summary_path, na = "")
  # List only files and directories that actually made it into this archive.
  contents <- unique(sub("/.*", "/", zip_paths))
  descriptions <- descriptions[intersect(names(descriptions), contents)]
  entry <- c(
    intersect(names(descriptions), zip_paths),
    grep("[.]html$|cohort_manifest[.]csv$|/README[.]txt$", zip_paths, value = TRUE),
    zip_paths, "run_summary.csv"
  )[1L]
  writeLines(c(
    paste(unique(summary$analysis), if (audience == "local") "(Standortausgabe)" else "(globale Ausgabe)"),
    paste("Zuerst öffnen:", entry),
    paste(names(descriptions), unname(descriptions)),
    setdiff(contents, names(descriptions)),
    if (!length(members)) "Die Analyse konnte keine Ergebnisse veröffentlichen.",
    "run_summary.csv enthält Laufstatus, Schrittzeiten und Gesamtdauer.",
    "SHA256SUMS enthält die SHA-256-Prüfsumme jeder Ergebnis- und Begleitdatei."
  ), readme_path, useBytes = TRUE)
  members <- c(members, "README.txt", "run_summary.csv")
  zip_paths <- if (flatten) basename(members) else members
  writeManualChecksums(file.path(member_root, members), zip_paths, checksum_path)
  setwd(member_root)
  flags <- if (flatten) "-qjT" else "-qT"
  status <- utils::zip(temporary_zip, files = paste0("./", c(members, "SHA256SUMS")), flags = flags)
  if (!identical(status, 0L) || !file.rename(temporary_zip, destination)) {
    stop("Could not create manual output archive: ", destination, call. = FALSE)
  }
}
