checkCohortRenderer <- function(root, extracted, archive, script_copy, standalone_html) {
  # The extracted result takes precedence even when a matching ZIP is present.
  mixed_zip <- file.path(extracted, "Cohort_Description_mixed.zip")
  expect_true(file.copy(archive, mixed_zip))
  renderer <- new.env(parent = globalenv())
  sys.source(file.path(extracted, "report-inputs.R"), renderer)
  sys.source(script_copy, renderer)
  renderer$renderCohortInput(extracted)
  expect_false(file.exists(file.path(extracted, "Cohort_Description_mixed.html")))

  sibling <- file.path(dirname(archive), "Cohort_Description_second.zip")
  expect_true(file.copy(archive, sibling))
  renderer$renderCohortInput(archive)
  expect_identical(readLines(sub("[.]zip$", ".html", archive), encoding = "UTF-8"), standalone_html)
  expect_false(file.exists(file.path(dirname(archive), "Standortvergleich.html")))
  sibling_html <- sub("[.]zip$", ".html", sibling)
  expect_false(file.exists(sibling_html))
  broken_html <- file.path(dirname(archive), "Cohort_Description_broken.html")
  writeLines("previous report", broken_html)
  writeLines("invalid ZIP", file.path(dirname(archive), "Cohort_Description_broken.zip"))
  writeLines("ignored", file.path(dirname(archive), "unrelated.zip"))
  expect_error(renderer$renderCohortInput(dirname(archive), mode = "--all"), "Could not render all")
  expect_identical(readLines(broken_html), "previous report")
  expect_true(file.exists(sibling_html))
  expect_false(file.exists(file.path(dirname(archive), "unrelated.html")))
  # Exercise the standalone script with a nested, synthetic collection.
  collection <- file.path(root, "Site exports")
  target <- file.path(root, "HTML reports")
  relative <- c(
    "A/Archive/Cohort_Description_2026-12-08_12-00-00.zip",
    "A/Current/More/Cohort_Description_2026-12-10_12-00-00.zip",
    "B/Cohort_Description_2026-12-08_12-00-00.zip",
    "Cohort_Description_2026-12-09_12-00-00.zip",
    "Cohort_Description_2026-12-09_11-00-00.zip"
  )
  for (path in file.path(collection, relative)) {
    dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
    expect_true(file.copy(archive, path))
  }
  Sys.setFileTime(file.path(collection, relative[1L]), Sys.time() + 3600)
  run_renderer <- function(...) {
    system2(file.path(R.home("bin"), "Rscript"), shQuote(c(script_copy, collection, target, ...)))
  }
  outputs <- sub("[.]zip$", ".html", relative)
  expect_identical(run_renderer("--latest"), 0L)
  expect_equal(list.files(target, recursive = TRUE), outputs[2L])
  writeLines("obsolete", file.path(target, outputs[2L]))
  expect_identical(run_renderer(), 0L)
  expect_setequal(list.files(target, recursive = TRUE), c(outputs[c(2L, 3L, 4L)], "Standortvergleich.html"))
  joint <- readLines(file.path(target, "Standortvergleich.html"), encoding = "UTF-8")
  comparison <- jsonlite::fromJSON(joint[startsWith(joint, '{"run":')], simplifyVector = FALSE)
  expect_setequal(names(comparison$deliveries), c("A", "B", "."))
  expect_identical(comparison$deliveries$A$path, relative[2])
  expect_identical(comparison$deliveries$A$exclusions$regular$overlap_excluded_patients, "<5")
  expect_identical(comparison$views[[1]]$rows, comparison$views[[3]]$rows)
  nested <- readLines(file.path(target, outputs[2L]), encoding = "UTF-8")
  report <- jsonlite::fromJSON(nested[startsWith(nested, '{"run":')], simplifyVector = FALSE)
  expect_identical(report$origin, list(group = "A", path = relative[2L]))
  expect_identical(report$run, "2026-12-10_12-00-00")
  expect_identical(comparison$views[[1]]$rows, report$views[[1]]$rows)
  expect_identical(run_renderer("--all"), 0L)
  expect_setequal(list.files(target, recursive = TRUE), c(outputs, "Standortvergleich.html"))
  expect_equal(unname(tools::md5sum(file.path(collection, relative))), rep(unname(tools::md5sum(archive)), length(relative)))
}

test_that("cohort archive publishes both completed sources with CSV checksums", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  hooks <- loadManualSubmodule(project)
  root <- tempfile("cohort-archive-")
  on.exit(unlink(root, recursive = TRUE))
  module_dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  cohort_dir <- file.path(module_dirs$global_dir, "reports", "cohort_description")
  sources <- c("regular", "broad_consent")
  for (source in sources) {
    directory <- file.path(cohort_dir, source)
    diagnostics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", source)
    dir.create(directory, recursive = TRUE)
    dir.create(diagnostics, recursive = TRUE)
    writeLines(c("Characteristic,N", "Cases,<5"), file.path(directory, "example.csv"))
    writeLines(c(
      "check,count", "example,0",
      if (source == "regular") "overlap_excluded_patients,<5" else "overlap_excluded_patients,10"
    ), file.path(directory, "cohort_quality.csv"))
    data.table::fwrite(data.table::data.table(
      file = "example.csv", source = source, ward = "A", phase = "BS", fas = "FAS 1",
      title = "</script>", period = "period", ward_description = "ward"
    ), file.path(directory, "cohort_manifest.csv"))
    writeLines(c("status", "completed"), file.path(diagnostics, "cohort_run_metrics.csv"))
    writeLines("local-only", file.path(diagnostics, "unlinked_station_contacts.csv"))
    writeLines("local-only", file.path(diagnostics, "private-notes.csv"))
    writeLines("local-only", file.path(diagnostics, "overlapping_hospital_cases.csv"))
    if (source == "broad_consent") {
      writeLines("local-only", file.path(diagnostics, "unavailable_patients.csv"))
    }
  }
  empty_tables <- file.path(module_dirs$global_dir, "tables", "empty")
  dir.create(empty_tables, recursive = TRUE)
  unrelated <- file.path(module_dirs$global_dir, "data", "other.txt")
  dir.create(dirname(unrelated))
  writeLines("keep", unrelated)
  writeLines("obsolete", file.path(cohort_dir, "Kohortenbeschreibung.txt"))
  metrics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", "regular", "cohort_run_metrics.csv")
  writeLines(c("status", "running"), metrics)
  expect_error(hooks$publish(module_dirs, sources, "context"), "incomplete")
  writeLines(c("status", "completed"), metrics)
  html <- hooks$publish(module_dirs, sources, "context")
  archive <- file.path(module_dirs$global_dir, "Cohort_Description_context.zip")
  members <- as.vector(outer(sources, c("example.csv", "cohort_manifest.csv", "cohort_quality.csv"), file.path))
  expect_setequal(utils::unzip(archive, list = TRUE)$Name, c(members, "count_rules.json", "README.txt", "run_summary.csv", "SHA256SUMS"))
  expect_true(file.exists(html))
  expect_false(dir.exists(cohort_dir))
  expect_false(dir.exists(dirname(empty_tables)))
  expect_true(file.exists(unrelated))
  extracted <- file.path(root, tools::file_path_sans_ext(basename(archive)))
  utils::unzip(archive, exdir = extracted)
  readme <- readLines(file.path(extracted, "README.txt"), encoding = "UTF-8")
  expect_identical(trimws(grep("outputLocal/", readme, value = TRUE)), paste0(
    "outputLocal/dataprocessor/diagnostics/cohort_description/", sources, "/"
  ))
  expect_equal(sum(grepl("unlinked_station_contacts.csv", readme, fixed = TRUE)), 2L)
  expect_equal(sum(grepl("overlapping_hospital_cases.csv", readme, fixed = TRUE)), 2L)
  expect_equal(sum(grepl("unavailable_patients.csv", readme, fixed = TRUE)), 1L)
  expect_false(any(grepl("private-notes|local-only|ambiguous_first_medas", readme)))
  expect_false(any(grepl(root, readme, fixed = TRUE)))
  sums <- readLines(file.path(extracted, "SHA256SUMS"))
  expect_identical(substr(sums[endsWith(sums, "  README.txt")], 1L, 64L), digest::digest(
    file = file.path(extracted, "README.txt"), algo = "sha256"
  ))
  expect_setequal(substring(sums, 67L), c(members, "count_rules.json", "README.txt", "run_summary.csv"))
  expect_identical(substr(sums[1L], 1L, 64L), digest::digest(
    file = file.path(extracted, substring(sums[1L], 67L)),
    algo = "sha256"
  ))
  data <- readLines(html, encoding = "UTF-8")
  data <- jsonlite::fromJSON(data[startsWith(data, '{"run":')], simplifyVector = FALSE)
  expect_identical(data$exclusions$regular, list(overlap_excluded_patients = "<5"))
  expect_identical(data$exclusions$broad_consent, list(overlap_excluded_patients = "10"))
  workbook <- sub("[.]html$", ".xlsx", html)
  expect_true(file.exists(workbook))
  expect_identical(names(data$tables), openxlsx::getSheetNames(workbook))
  measure <- "Number of completed medication analyses per case [during hospital stay]"
  expect_identical(unlist(data$sections[["2375"]]), c(measure, "Overall"))
  expect_identical(unlist(data$sections[["2380"]]), c(measure, "Overall", "Cases with male gender"))
  expect_identical(unlist(data$sections[["2395"]]), c(measure, "On first INTERPOLAR ward"))
  expect_length(data$views, 2L)
  expect_identical(data$views[[1L]]$selection$title, "</script>")
  rows <- memDecompress(base64enc::base64decode(data$views[[1L]]$rows), type = "gzip", asChar = TRUE)
  expect_identical(jsonlite::fromJSON(rows)[1L, 2L], "<5")

  script <- file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R")
  script_copy <- file.path(extracted, basename(script))
  expect_true(file.copy(script, script_copy))
  expect_true(file.copy(file.path(dirname(project), "report-inputs.R"), extracted))
  expect_true(file.copy(file.path(dirname(script), "select-cohort-template.R"), extracted))
  newer <- openxlsx::loadWorkbook(file.path(dirname(script), data$countRules$template))
  openxlsx::writeData(newer, "IP-weite Population (lokal)", "Different denominator\n---\nNew rule.",
    startCol = "R", startRow = 31, colNames = FALSE
  )
  openxlsx::saveWorkbook(newer, file.path(extracted, "z-newer.xlsx"))
  withr::with_dir(extracted, {
    expect_identical(system2(file.path(R.home("bin"), "Rscript"), basename(script_copy)), 0L)
  })
  standalone_html <- readLines(file.path(extracted, "Kohortenbeschreibung.html"), encoding = "UTF-8")
  # A ZIP yields only its own reports. A single folder is also a complete comparison. The short fixture has
  # no approved totals, so both formats must show the same reason.
  target <- file.path(root, "summary")
  single <- file.path(root, "single")
  dir.create(single)
  expect_true(file.copy(archive, single))
  expect_identical(system2(file.path(R.home("bin"), "Rscript"), shQuote(c(script, single, target))), 0L)
  joint <- readLines(file.path(target, "Standortvergleich.html"), encoding = "UTF-8")
  expect_true(any(grepl("cohort-tabs", joint, fixed = TRUE)))
  summary <- jsonlite::fromJSON(joint[startsWith(joint, '{"run":')], simplifyVector = FALSE)
  excel <- file.path(target, "outputGlobal_Gesamt.xlsx")
  expect_identical(names(summary$tables), openxlsx::getSheetNames(excel))
  for (sheet in names(summary$tables)) {
    embedded <- memDecompress(base64enc::base64decode(summary$tables[[sheet]]$rows), type = "gzip", asChar = TRUE)
    expect_equal(jsonlite::fromJSON(embedded), as.list(openxlsx::read.xlsx(excel, sheet)))
  }
  checkCohortRenderer(root, extracted, archive, script_copy, standalone_html)
  standalone <- jsonlite::fromJSON(standalone_html[startsWith(standalone_html, '{"run":')], simplifyVector = FALSE)
  expect_identical(standalone$run, data$run)
  expect_identical(standalone$views, data$views)
  expect_identical(standalone$countRules, data$countRules)
  expect_identical(data$countRules$template, "Tabelle_INTERPOLARweite_Kohortenbeschreibung_2.4.0_v21.xlsx")
  gender <- data$countRules$texts[["31"]]
  expect_match(gender[["Missing Information"]], "within the selected cohort", ignore.case = TRUE)
  expect_false(grepl("Count cases with pat_gender = female", gender$N, fixed = TRUE))
  expect_match(gender$n, "Count cases with pat_gender = female", fixed = TRUE)
  expect_equal(data$countRules$rows[[227L]], 82)
  expect_equal(data$countRules$rows[[2581L]], 367)
  expect_match(data$countRules$texts[["82"]]$N, "enc_period_start", fixed = TRUE)
  # Excel comparison operators must survive both workbook parsing and HTML embedding.
  expect_match(data$countRules$texts[["82"]]$N, "enc_period_start <= meda_dat < enc_period_end", fixed = TRUE)
  expect_match(data$countRules$texts[["367"]]$n, "ret_id", fixed = TRUE)

  # A legacy archive has neither saved rules nor a corresponding checksum.
  unlink(file.path(extracted, "count_rules.json"))
  writeLines(sums[!endsWith(sums, "  count_rules.json")], file.path(extracted, "SHA256SUMS"))
  writeLines(c("Characteristic,N", "Cases,999"), file.path(extracted, "regular", "example.csv"))
  unlink(file.path(extracted, "broad_consent", "example.csv"))
  withr::with_dir(extracted, {
    expect_identical(system2(file.path(R.home("bin"), "Rscript"), basename(script_copy)), 0L)
  })
  standalone_html <- readLines(file.path(extracted, "Kohortenbeschreibung.html"), encoding = "UTF-8")
  standalone <- jsonlite::fromJSON(standalone_html[startsWith(standalone_html, '{"run":')], simplifyVector = FALSE)
  expect_null(standalone$countRules)
  expect_identical(standalone$checks[["regular/example.csv"]], "Prüfsumme weicht ab")
  expect_identical(standalone$checks[["broad_consent/example.csv"]], "Datei fehlt")
  changed <- memDecompress(base64enc::base64decode(standalone$views[[1L]]$rows), type = "gzip", asChar = TRUE)
  expect_identical(jsonlite::fromJSON(changed)[1L, 2L], "999")
})

test_that("report selection compares local and UTC runs and reserves original target names", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  renderer <- new.env(parent = baseenv())
  sys.source(file.path(dirname(project), "report-inputs.R"), renderer)
  root <- tempfile()
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  expect_identical(renderer$reportArguments(character()), list(input = ".", target = NULL, mode = "grouped"))
  expect_error(renderer$reportArguments(c("--all", "--latest")), "Usage")
  expect_error(renderer$reportArguments("--unknown"), "Usage")
  select <- function() renderer$selectReportArchives(root, "[.]zip$", "--latest")$path
  expect_error(select(), "No matching")
  local <- "Cohort_Description_2026-12-10_12-30-00.zip"
  utc <- "Cohort_Description_both_2026-12-10_12-00-00Z.zip"
  file.create(file.path(root, c(local, utc)))
  expect_identical(select(), utc)
  tied <- "Cohort_Description_both_2026-12-10_12-00-00Z_z.zip"
  file.create(file.path(root, tied))
  expect_identical(select(), tied)
  file.create(file.path(root, "unknown.zip"))
  expect_error(select(), "Cannot determine latest")
  paths <- c("a.zip", "a.zip", "a_2.zip", "a.zip")
  expect_identical(renderer$reportHtmlPaths(paths, root), file.path(root, c("a.html", "a_3.html", "a_2.html", "a_4.html")))
})

test_that("cohort findings link to Excel rows and respect suppressed counts and MRP totals", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  env <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R"), env)
  table <- data.table::data.table(
    Characteristic = c("Population size", "Number of cases", "Number of patients", "Male gender", "MRP", "Incomplete"),
    N = c("", "20", "25", "10", "15", "<5"), n = c("", "", "", "12", "30", "7"),
    Q1 = c("", "", "", "", "", "8"), Median = c("", "", "", "", "", "6")
  )
  table[["Missing Information"]] <- c("", "", "", "5", "", "")
  table[["Proportion (estimate)"]] <- c("", "", "", "1.2", "", "NA")
  findings <- env$cohortFindings(table)
  expect_equal(sort(vapply(findings, function(x) x$row, integer(1))), c(7, 8, 8, 8, 10))
  expect_false(any(vapply(findings, function(x) grepl("<5", x$observed), logical(1))))
})

test_that("V20 category sums use the age-specific denominator and require visible counts", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  env <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R"), env)
  rules <- list(template = "test_v20.xlsx", rows = c(rep(0, 4), 28, 33, 38), filters = rep("", 7))
  table <- data.table::data.table(Characteristic = rep("Cases aged 18-40 years", 3), N = "20", n = c("5", "5", "9"))
  expect_match(env$cohortFindings(table, rules)[[1]]$rule, "Summe der Kategorien")
  table$n[1] <- "<5"
  expect_length(env$cohortFindings(table, rules), 0)
})

test_that("three-character ICD coverage can be lower than the number of evaluable stays", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  env <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R"), env)
  rules <- list(
    template = "test_v19.xlsx", rows = c(rep(0, 4), 71, 71, 73, 73),
    filters = c(rep("", 4), "", "male", "", "male")
  )
  table <- data.table::data.table(
    Characteristic = rep("Overall", 4), N = c("100", "40", "100", "40"), n = c("80", "40", "", "")
  )
  expect_length(env$cohortFindings(table, rules), 0L)
  table$n[2] <- "<5"
  expect_length(env$cohortFindings(table, rules), 0L)
  table$n[2] <- "41"
  finding <- env$cohortFindings(table, rules)
  expect_length(finding, 1L)
  expect_equal(finding[[1]]$row, 8L)
  expect_identical(finding[[1]]$column, "N")
  expect_match(finding[[1]]$observed, "N = 40 · Zeile 6 n = 41")
})

test_that("v19 diagnosis checks distinguish evaluable cases, positive findings and Charlson scores", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  env <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R"), env)
  rules <- list(template = "test_v19.xlsx", rows = c(rep(0, 4), 67, 69, 71, 73, 78), filters = rep("", 9))
  table <- data.table::data.table(
    Characteristic = "Overall", N = c("15", "15", "20", "20", "15"), n = c("10", "", "15", "", ""),
    Mean = c("", "0.66", "", "0.75", "0"), Q1 = c("", "0", "", "1", "0")
  )
  expect_length(env$cohortFindings(table, rules), 0L)
  table$N[5] <- "12"
  expect_length(env$cohortFindings(table, rules), 0L)
  table$N[c(2, 5)] <- c("10", "16")
  issues <- env$cohortFindings(table, rules)
  expect_equal(vapply(issues, function(x) x$row, integer(1)), c(6, 9))
  expect_match(issues[[1]]$observed, "Zeile 5 N = 15")
  expect_match(issues[[2]]$observed, "Zeile 7 n = 15")
  table$N[1] <- "<5"
  table$n[3] <- "<5"
  expect_length(env$cohortFindings(table, rules), 0L)
})

test_that("time comparisons require complete matching cases in each v19 stratum", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  env <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R"), env)
  rules <- list(
    template = "test_v19.xlsx", rows = c(rep(0, 4), 9, 12, 10, 13, 43, 44, 62, 62),
    filters = c(rep("", 9), "young", "", "young")
  )
  table <- data.table::data.table(
    Characteristic = "Overall", N = rep("20", 8),
    Mean = c("2025-02-02 00:00:00", "2025-02-01 00:00:00", "3", "2", "6", "3", "5", "4")
  )
  table$N[c(6, 8)] <- "10"
  table[["Missing Information"]] <- "0"
  issues <- env$cohortFindings(table, rules)
  expect_equal(vapply(issues, function(x) x$row, integer(1)), c(5, 7, 12))
  expect_match(issues[[3]]$observed, "Zeile 10 Mean = 3")
  table$N[2] <- "19"
  table[["Missing Information"]][3:4] <- "1"
  table[["Missing Information"]][6] <- "<5"
  expect_length(env$cohortFindings(table, rules), 0L)
  table$N[1:4] <- "<5"
  table[["Missing Information"]] <- "0"
  table$N[c(6, 8)] <- "0"
  expect_length(env$cohortFindings(table, rules), 0L)
})

test_that("cohort tooltips retain each measure across the expanded worksheet", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  assets <- file.path(project, "R-Cohort_Description", "inst", "extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-cohort-html.R"), env)
  context <- env$loadCohortAggregation(assets, env)
  template <- context$template
  paths <- context$sections
  rows <- which(!is.na(template$metric))
  expect_identical(
    vapply(paths[as.character(rows)], function(path) path[length(path)], character(1), USE.NAMES = FALSE),
    trimws(template$label[rows])
  )
  # All age and gender strata of an expanded metric must share its full heading.
  for (block in split(rows, template$metric[rows])) {
    if (length(block) == 1L) next
    parent <- paths[[as.character(block[1L] - 1L)]]
    expect_true(length(parent) > 0L && all(vapply(paths[as.character(block)], function(path) {
      identical(path[seq_along(parent)], parent)
    }, logical(1))), info = paste("Row", block[1L]))
  }
  expect_identical(paths[["351"]][2:4], c("B: blood and blood forming organs", "any", "Overall"))
  expect_identical(paths[["356"]][3:4], c("any", "Cases with male gender"))
  expect_identical(paths[["376"]][3], "at least one 7-digit ATC classification")
  expect_true("Cases with normal values" %in% paths[["981"]])
  expect_identical(paths[["28"]][2], "Male gender")
  # The operation measure starts a new section after the duration measures.
  expect_identical(paths[["2557"]], template$label[2557L])
  expect_identical(paths[["2558"]], template$label[2557:2558])
  expect_length(paths[["2577"]], 1L)
  expect_length(paths[["2606"]], 1L)
})

test_that("V21 compares count denominators within the same assessment period", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  env <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R"), env)
  rules <- list(template = "test_v21.xlsx", rows = c(rep(0, 4), 67, 69, 71, 73, 84, 87, 89), filters = rep("", 11))
  table <- data.table::data.table(
    Characteristic = rep("Overall", 7), N = c("12", rep("20", 6)),
    n = c("9", "", "11", "", "10", "", "")
  )
  expect_length(env$cohortFindings(table, rules), 0L)
  table$N[6:7] <- "15"
  expect_length(env$cohortFindings(table, rules), 0L)
  table$N[6] <- "10"
  expect_match(env$cohortFindings(table, rules)[[1]]$rule, "Zählmerkmalen")
})

test_that("local cohort checks and station medians match the published archive", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  assets <- file.path(project, "R-Cohort_Description", "inst", "extdata")
  renderer <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-cohort-html.R"), renderer)
  context <- renderer$loadCohortAggregation(assets, renderer)
  root <- tempfile("cohort-checks-")
  on.exit(unlink(root, recursive = TRUE))
  dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  directory <- file.path(dirs$global_dir, "reports", "cohort_description", "regular")
  diagnostics <- file.path(dirs$local_dir, "diagnostics", "cohort_description", "regular")
  dir.create(directory, recursive = TRUE)
  dir.create(diagnostics, recursive = TRUE)
  writeLines(c("status", "completed"), file.path(diagnostics, "cohort_run_metrics.csv"))
  writeLines(c("check,count", "patients_before_overlap_check,12"), file.path(directory, "cohort_quality.csv"))
  data.table::fwrite(data.frame(
    file = "ward.csv", source = "regular", ward = "A", phase = "BS", fas = "FAS 1",
    title = "Test", period = "2026", ward_description = "Ward A", definition_status = "agreed"
  ), file.path(directory, "cohort_manifest.csv"))
  table <- context$expanded[-(1:4), 1:14]
  for (field in names(table)[-1]) table[[field]] <- ""
  table[15 - 4, c("N", "Q1", "Median", "Q3")] <- c("12", "2", "3", "7")
  data.table::fwrite(table, file.path(directory, "ward.csv"))

  html <- loadManualSubmodule(project)$publish(dirs, "regular", "test")
  archive <- file.path(dirs$global_dir, "Cohort_Description_test.zip")
  extracted <- file.path(root, "delivery")
  utils::unzip(archive, exdir = extracted)
  run <- data.frame(archive = archive, path = "test", group = ".")
  delivery <- renderer$cohortDelivery(extracted, run, context)
  expected <- renderer$singleCohortTables(run, context, delivery)
  expect_identical(expected$SAP_Medianen_MA$Median, "3")
  report <- readLines(html, encoding = "UTF-8")
  tables <- jsonlite::fromJSON(report[startsWith(report, '{"run":')], simplifyVector = FALSE)$tables
  workbook <- sub("[.]html$", ".xlsx", html)
  for (sheet in c("Lieferumfang_Pruefung", "SAP_Medianen_MA")) {
    field <- if (sheet == "Lieferumfang_Pruefung") "status" else "Median"
    embedded <- memDecompress(base64enc::base64decode(tables[[sheet]]$rows), type = "gzip", asChar = TRUE)
    expect_equal(jsonlite::fromJSON(embedded)[[field]], expected[[sheet]][[field]])
    expect_equal(as.character(openxlsx::read.xlsx(workbook, sheet)[[field]]), expected[[sheet]][[field]])
  }
})

test_that("shared cohort tooltips accept pointer input and keep scrolling local", {
  assets <- testthat::test_path("../../../submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata")
  env <- new.env(parent = globalenv())
  sys.source(file.path(assets, "render-cohort-html.R"), env)
  html <- paste(env$cohortHTMLTemplate, collapse = "\n")
  style <- regmatches(html, regexpr("#tooltip[{][^}]+[}]", html))
  expect_match(style, "overflow:auto", fixed = TRUE)
  expect_match(style, "overscroll-behavior:contain", fixed = TRUE)
  expect_false(grepl("pointer-events:none", style, fixed = TRUE))
  expect_match(html, "tooltip.contains(event.relatedTarget)", fixed = TRUE)
  expect_match(html, "if (event.target !== tooltip) hideTooltip()", fixed = TRUE)
})
