#!/usr/bin/env Rscript

statisticalFiles <- c("hospital.csv", "hospital_weekly.csv", "ward.csv", "ward_weekly.csv", "first.csv", "first_weekly.csv")

readStatisticalTables <- function(directory, members) {
  if (!all(c("report.csv", statisticalFiles) %in% members)) stop("Incomplete Statistical Reports export")
  manifest <- utils::read.csv(file.path(directory, "report.csv"), colClasses = "character", na.strings = NULL)
  if (!identical(manifest$file, statisticalFiles)) stop("Unexpected statistical report manifest")
  lapply(seq_along(statisticalFiles), function(index) {
    table <- data.table::fread(file.path(directory, statisticalFiles[index]), colClasses = list(character = "ward_name"))
    labels <- jsonlite::parse_json(manifest$headers_json[index], simplifyVector = TRUE)
    if (!is.character(labels) || length(labels) != ncol(table)) stop("Unexpected summary columns")
    list(table = table, labels = labels, caption = manifest$caption[index], footnote = manifest$footnote[index])
  })
}

writeStatisticalHtml <- function(reports, path) {
  page <- htmltools::tagList()
  for (site in names(reports)) {
    if (site != ".") page <- htmltools::tagAppendChildren(page, htmltools::tags$h2(site))
    if (is.null(reports[[site]])) {
      page <- htmltools::tagAppendChildren(page, htmltools::tags$p("Lieferung nicht lesbar"))
      next
    }
    origin <- attr(reports[[site]], "origin", exact = TRUE)
    if (length(origin)) page <- htmltools::tagAppendChildren(page, htmltools::tags$p(origin))
    for (index in seq_along(statisticalFiles)) {
      item <- reports[[site]][[index]]
      table <- as.data.frame(item$table)
      # buildHtmlTable accepts HTML. Treat all archive text as plain text.
      for (column in names(table)) {
        if (is.character(table[[column]])) table[[column]] <- htmltools::htmlEscape(table[[column]])
      }
      names(table) <- htmltools::htmlEscape(names(table))
      widget <- etlutils::buildHtmlTable(
        table,
        caption = htmltools::htmlEscape(item$caption), footnote = htmltools::htmlEscape(item$footnote),
        colnames = htmltools::htmlEscape(item$labels),
        filename_without_extension = tools::file_path_sans_ext(statisticalFiles[index])
      )
      page <- htmltools::tagAppendChildren(page, widget, htmltools::tags$hr())
    }
  }
  report <- htmlwidgets::createWidget("INTERPOLAR-Reporting", list(), package = "htmlwidgets")
  report <- htmlwidgets::prependContent(report, page)
  temporary <- tempfile(tmpdir = dirname(path), fileext = ".html")
  on.exit(unlink(temporary))
  htmlwidgets::saveWidget(report, temporary,
    selfcontained = TRUE, title = "INTERPOLAR-Reporting",
    libdir = basename(tempfile("report-assets-"))
  )
  if (!file.rename(temporary, path)) stop("Cannot write ", path)
}

renderStatisticalReports <- function(input, target = NULL, mode = "grouped") {
  extracted <- if (file.exists(file.path(input, "report.csv"))) "Statistical_Reports.html"
  runs <- reportInputs(input, target, "^Statistical_Reports_.*[.]zip$", mode, extracted)
  read <- function(archive) readReportArchive(archive, "^(report|hospital|ward|first|hospital_weekly|ward_weekly|first_weekly)[.]csv$", readStatisticalTables)
  destination <- if (is.null(target)) input else target
  renderReportRuns(runs, mode, destination, function(run) {
    tables <- read(run$archive)
    attr(tables, "origin") <- run$path
    reports <- stats::setNames(list(tables), run$group)
    publishReport(run$output, function(path) writeStatisticalHtml(reports, path))
    tables
  }, function(runs, reports, destination) {
    names(reports) <- runs$group
    publishReport(file.path(destination, "Statistical_Reports.html"), function(path) writeStatisticalHtml(reports, path))
  })
}

if (sys.nframe() == 0L) {
  script <- normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L]))
  sys.source(file.path(dirname(script), "../../../..", "report-inputs.R"), envir = environment())
  do.call(renderStatisticalReports, reportArguments())
}
