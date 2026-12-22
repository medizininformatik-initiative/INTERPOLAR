# Current exports use Berlin time. Older runs can include a source prefix and UTC suffix.
reportRunTimes <- function(names) {
  pattern <- "[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}Z?(?=_|[.]zip$|$)"
  stamps <- regmatches(names, regexec(pattern, names, perl = TRUE))
  vapply(stamps, function(stamp) {
    if (!length(stamp)) return(NA_real_)
    timezone <- if (endsWith(stamp, "Z")) "UTC" else "Europe/Berlin"
    stamp <- sub("Z$", "", stamp)
    format_string <- "%Y-%m-%d_%H-%M-%S"
    time <- as.POSIXct(stamp, format = format_string, tz = timezone)
    if (is.na(time) || format(time, format_string, tz = timezone) != stamp) return(NA_real_)
    as.numeric(time)
  }, numeric(1))
}

selectReportArchives <- function(directory, pattern, mode = "grouped", paths = NULL) {
  if (is.null(paths)) paths <- list.files(directory, pattern = pattern, recursive = TRUE)
  paths <- sort(paths, method = "radix")
  if (!length(paths)) stop("No matching result ZIPs in ", directory, " (", pattern, ")", call. = FALSE)
  groups <- ifelse(dirname(paths) == ".", ".", sub("/.*", "", paths))
  results <- data.frame(path = paths, group = groups, stringsAsFactors = FALSE)
  if (mode == "--all") return(results)

  keys <- if (mode == "--latest") rep(".", length(paths)) else groups
  times <- reportRunTimes(basename(paths))
  # A single archive needs no timestamp. Never infer the run time from a sync date.
  ambiguous <- is.na(times) & (duplicated(keys) | duplicated(keys, fromLast = TRUE))
  if (any(ambiguous)) {
    stop("Cannot determine latest run for ", paths[which(ambiguous)[1L]], ". Select a ZIP or use --all.", call. = FALSE)
  }
  ordered <- order(times, paths, decreasing = TRUE, method = "radix")
  selected <- ordered[!duplicated(keys[ordered])]
  results[sort(selected), , drop = FALSE]
}

reportHtmlPaths <- function(paths, target) {
  stems <- tools::file_path_sans_ext(file.path(target, paths))
  # Reserve original names before numbering any collisions within this invocation.
  used <- stems
  for (index in which(duplicated(stems))) {
    suffix <- 2L
    while (paste0(stems[index], "_", suffix) %in% used) suffix <- suffix + 1L
    stems[index] <- paste0(stems[index], "_", suffix)
    used <- c(used, stems[index])
  }
  paste0(stems, ".html")
}

reportZipMembers <- function(archive) {
  if (!grepl("[.]zip$", archive, ignore.case = TRUE)) stop("Expected a ZIP file", call. = FALSE)
  members <- utils::unzip(archive, list = TRUE)$Name
  if (any(grepl("(^/|^[A-Za-z]:|(^|/)[.][.](/|$))", chartr("\\", "/", members)))) {
    stop("Unsafe path in ZIP archive", call. = FALSE)
  }
  if (anyDuplicated(members)) stop("Duplicate ZIP entries", call. = FALSE)
  members
}

reportInputs <- function(input, target, pattern, mode = "grouped", extracted = NULL, paths = NULL) {
  input <- normalizePath(input, mustWork = TRUE)
  if (dir.exists(input)) {
    if (is.null(target)) target <- input
    if (mode == "grouped" && !is.null(extracted)) {
      return(data.frame(path = basename(input), group = ".", archive = input, output = file.path(target, extracted)))
    }
    results <- selectReportArchives(input, pattern, mode, paths)
    archives <- file.path(input, results$path)
  } else {
    if (is.null(target)) target <- dirname(input)
    results <- data.frame(path = basename(input), group = ".")
    archives <- input
  }

  outputs <- reportHtmlPaths(results$path, target)
  results$archive <- archives
  results$output <- outputs
  results
}

reportArguments <- function(args = commandArgs(trailingOnly = TRUE)) {
  flags <- args[startsWith(args, "-")]
  paths <- args[!startsWith(args, "-")]
  if (length(paths) > 2L || length(flags) > 1L || any(!flags %in% c("--all", "--latest"))) {
    stop("Usage: Rscript <renderer.R> [directory-or-zip] [output-directory] [--latest | --all]", call. = FALSE)
  }
  list(
    input = if (length(paths)) paths[[1L]] else ".",
    target = if (length(paths) == 2L) paths[[2L]] else NULL,
    mode = if (length(flags)) flags[[1L]] else "grouped"
  )
}

# Stage next to the destination so a failed run leaves the previous report intact.
publishReport <- function(path, render) {
  directory <- dirname(path)
  if (!dir.exists(directory) && !dir.create(directory, recursive = TRUE)) stop("Cannot create ", directory)
  temporary <- tempfile(".report-", tmpdir = directory, fileext = ".html")
  on.exit(unlink(temporary))
  render(temporary)
  if (!file.rename(temporary, path)) stop("Could not publish ", path, call. = FALSE)
  cat(path, "\n", sep = "")
  invisible(path)
}

# Extract only requested members to known paths.
extractReportFiles <- function(archive, files, directory) {
  if (any(grepl("(^/|:|\\\\|(^|/)[.][.]?(/|$)|//)", files))) stop("Unsafe report path", call. = FALSE)
  for (folder in unique(dirname(files))) {
    destination <- file.path(directory, folder)
    if (!dir.exists(destination) && !dir.create(destination, recursive = TRUE)) stop("Cannot create ", destination)
    selected <- files[dirname(files) == folder]
    withCallingHandlers(
      utils::unzip(archive, files = selected, exdir = destination, junkpaths = TRUE, unzip = "internal"),
      warning = function(w) stop(conditionMessage(w), call. = FALSE)
    )
  }
  invisible(NULL)
}

# Pass only the requested members to the reader and clean up even on a parse error.
readReportArchive <- function(archive, pattern, read) {
  extracted <- dir.exists(archive)
  members <- if (extracted) list.files(archive, recursive = TRUE) else reportZipMembers(archive)
  selected <- grep(pattern, members, value = TRUE)
  if (!length(selected)) stop("Missing report files in ", archive, call. = FALSE)
  directory <- archive
  if (!extracted) {
    directory <- tempfile("report-input-")
    if (!dir.create(directory, mode = "0700")) stop("Cannot create report directory")
    on.exit(unlink(directory, recursive = TRUE))
    extractReportFiles(archive, c(selected, intersect(members, "SHA256SUMS")), directory)
  }
  if ("SHA256SUMS" %in% members) {
    sums <- readLines(file.path(directory, "SHA256SUMS"), warn = FALSE)
    keys <- substring(sums, 67L)
    if (anyDuplicated(keys)) stop("Duplicate checksum entry in ", archive)
    for (member in selected) {
      expected <- substr(sums[match(member, keys)], 1L, 64L)
      if (!identical(expected, digest::digest(file = file.path(directory, member), algo = "sha256"))) {
        stop("Invalid or missing checksum for ", member, " in ", archive, call. = FALSE)
      }
    }
  }
  read(directory, selected)
}

# A damaged archive should not prevent independent reports. The joint view
# receives the same data as each individual report, never a second read of a
# potentially changing synced file.
renderReportRuns <- function(runs, mode, destination, render, combine) {
  joint <- mode == "grouped" && nrow(runs) > 1L
  reports <- vector("list", nrow(runs))
  failed <- logical(nrow(runs))
  for (i in seq_len(nrow(runs))) {
    result <- tryCatch(render(runs[i, ]), error = function(e) {
      message(runs$path[i], ": ", conditionMessage(e))
      NULL
    })
    failed[i] <- is.null(result)
    if (joint) reports[i] <- list(result)
  }
  if (joint && any(!failed)) combine(runs, reports, destination)
  if (any(failed)) stop("Could not render all requested reports: ", paste(runs$path[failed], collapse = ", "), call. = FALSE)
  invisible(NULL)
}
