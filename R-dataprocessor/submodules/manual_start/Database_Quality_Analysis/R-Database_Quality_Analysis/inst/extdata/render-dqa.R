#!/usr/bin/env Rscript

loadDqaRenderer <- function(directory, env = parent.frame()) {
  for (file in c("../../../../report-inputs.R", "dqa-input.R", "dqa-review.R", "dqa-pooling.R", "dqa-reference.R", "dqa-data.R")) {
    sys.source(file.path(directory, file), env)
  }
  env$dqaAssets <- directory
}

dqaPayload <- function(data) {
  path <- tempfile()
  on.exit(unlink(path))
  json <- jsonlite::toJSON(data, auto_unbox = TRUE, na = "null", null = "null", digits = NA)
  con <- gzfile(path, "wb")
  tryCatch(writeBin(charToRaw(enc2utf8(as.character(json))), con), finally = close(con))
  base64enc::base64encode(path)
}

writeDqaPages <- function(data, path) {
  library_path <- file.path(dqaAssets, "plotly.min.js.gz")
  con <- gzfile(library_path, "rb")
  library_text <- tryCatch(base64enc::base64encode(readBin(con, "raw", 20000000L)), finally = close(con))
  intervals <- paste(readLines(file.path(dqaAssets, "dqa-intervals.js"), encoding = "UTF-8"), collapse = "\n")
  for (view in names(data)) {
    output <- if (view == "descriptive") path else paste0(tools::file_path_sans_ext(path), "_statistics.html")
    publishReport(output, function(temporary) {
      template <- paste(readLines(file.path(dqaAssets, paste0(view, ".html")), encoding = "UTF-8", warn = FALSE), collapse = "\n")
      template <- sub("__INTERVALS__", intervals, template, fixed = TRUE)
      page <- sub("__DATA__", dqaPayload(data[[view]]), template, fixed = TRUE)
      writeLines(sub("__LIBRARY__", library_text, page, fixed = TRUE), temporary, useBytes = TRUE)
    })
  }
}

renderDqa <- function(input, target = NULL, mode = "grouped") {
  extracted <- if (dir.exists(input) && (
    length(list.files(input, pattern = paste0("^", dqaSummaryPattern))) ||
      length(Sys.glob(file.path(input, "Value_Summary", "*", "*.csv")))
  )) "DQA.html"
  runs <- reportInputs(input, target, "^(DQA|Database_Quality_Analysis)_.*[.]zip$", mode, extracted)
  ref <- dqaReference(dqaAssets)
  destination <- if (is.null(target)) input else target
  renderReportRuns(runs, mode, destination, function(run) {
    delivery <- readDqaRun(run)
    writeDqaPages(buildDqaData(run, ref, list(delivery)), run$output)
    delivery
  }, function(runs, reports, destination) {
    writeDqaPages(buildDqaData(runs, ref, reports), file.path(destination, "DQA.html"))
  })
}

if (sys.nframe() == 0L) {
  script <- normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L]))
  loadDqaRenderer(dirname(script))
  do.call(renderDqa, reportArguments())
}
